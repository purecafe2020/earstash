import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/ai.dart';
import '../core/chapter_split.dart';
import '../core/dialogue.dart';
import '../core/feed_labels.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/export.dart';
import '../core/rss.dart';
import '../core/sub_updates.dart';
import '../main.dart';
import 'cache_actions.dart';
import 'player_page.dart';
import 'share_actions.dart';

class PodcastPage extends StatefulWidget {
  final Subscription sub;
  const PodcastPage({super.key, required this.sub});
  @override
  State<PodcastPage> createState() => _PodcastPageState();
}

class _PodcastPageState extends State<PodcastPage> {
  bool _busy = false;
  bool _playBusy = false;

  /// Episode list pagination: render a page at a time (feeds run to
  /// thousands of episodes); scrolling near the bottom or tapping
  /// 加载更多 extends it. Playback queue is independent and dynamic.
  static const _pageSize = 50;
  int _shown = _pageSize;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels >
              _scroll.position.maxScrollExtent - 600 &&
          _shown < widget.sub.episodes.length) {
        setState(() => _shown += _pageSize);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<Track> _tracksFor(List<Episode> episodes) => episodes.map((e) {
        final tr = TranscriptRef.pick(e.transcripts, preferLang: L.lang);
        return Track(
          id: 'pod:${e.guid}',
          title: e.title,
          subtitle: widget.sub.title,
          uri: e.audioUrl,
          artwork: e.artwork ?? widget.sub.artwork,
          source: TrackSource.podcast,
          durationSec: e.durationSec,
          transcriptUrl: tr?.url,
          transcriptType: tr?.type,
          published: e.published,
        );
      }).toList();

  /// Returns true when the feed was refreshed. [silent] suppresses
  /// the error snack (play-retry path reports the play error instead).
  Future<bool> _refresh({bool silent = false}) async {
    setState(() => _busy = true);
    try {
      final fresh = await Rss.fetch(widget.sub.feedUrl);
      SubUpdates.applyFresh(widget.sub, fresh, DateTime.now());
      await store.save();
      return true;
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Play episode [i]. Signed enclosure URLs expire, so on failure
  /// refresh the feed ONCE and retry the same episode (matched by
  /// guid, else title) with its fresh enclosure before giving up.
  Future<void> _play(Episode ep) async {
    if (_playBusy) return;
    _playBusy = true;
    try {
      // Queue oldest-first so 下一集 is chronologically next for
      // both newest-first podcasts and chapter-first audiobooks,
      // whatever order the list is displayed in （正序/倒序）.
      final q = EpisodeSort.queueFor(widget.sub.episodes, ep);
      var ok = await player.playTracks(_tracksFor(q.episodes), q.index);
      if (!ok && mounted) {
        final firstError = player.lastError;
        if (await _refresh(silent: true) && mounted) {
          final fresh = Rss.matchEpisode(widget.sub.episodes,
              guid: ep.guid, title: ep.title);
          if (fresh != null) {
            final fq = EpisodeSort.queueFor(widget.sub.episodes, fresh);
            ok = await player.playTracks(_tracksFor(fq.episodes), fq.index);
          } else {
            player.lastError = firstError;
          }
        } else {
          player.lastError = firstError;
        }
      }
      if (!mounted) return;
      if (ok) {
        if (SubUpdates.markSeen(widget.sub, ep.guid)) {
          store.save();
          setState(() {});
        }
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const PlayerPage()));
      } else {
        snack(context, '${L.t('play_failed')}: ${player.lastError ?? ''}');
      }
    } finally {
      _playBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = widget.sub;
    final displayed = EpisodeSort.displayed(sub);
    final ascending = EpisodeSort.effectiveAscending(sub);
    return Scaffold(
      appBar: AppBar(
        title: Text(sub.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton.icon(
            icon: Icon(ascending
                ? Icons.arrow_upward
                : Icons.arrow_downward),
            label: Text(L.t(ascending ? 'sort_asc' : 'sort_desc')),
            onPressed: () {
              sub.sortAscending = !ascending;
              _shown = _pageSize;
              store.save();
              setState(() {});
            },
          ),
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: L.t('refresh'),
              onPressed: _busy ? null : _refresh),
          PopupMenuButton<String>(
            icon: const Icon(Icons.ios_share_outlined),
            tooltip: L.t('export_share'),
            onSelected: (v) async {
              if (!context.mounted) return;
              if (v == 'copy_url') await copyText(context, sub.feedUrl);
              if (v == 'copy_rss' && context.mounted) {
                await copyText(
                    context, RssFeedGen.fromSubscription(sub).content);
              }
              if (v == 'save_rss' && context.mounted) {
                await saveTextFile(context, '${sub.title}.rss.xml',
                    RssFeedGen.fromSubscription(sub).content);
              }
              if (v == 'latest' && context.mounted) {
                final latest = sub.episodes
                    .take(10)
                    .map((e) => episodeTrack(sub, e))
                    .toList();
                await addTracksToPlaylist(context, latest);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'copy_url', child: Text(L.t('copy_feed_url'))),
              PopupMenuItem(value: 'copy_rss', child: Text(L.t('copy_rss'))),
              PopupMenuItem(value: 'save_rss', child: Text(L.t('save_rss'))),
              PopupMenuItem(
                  value: 'latest', child: Text(L.t('add_to_playlist'))),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: L.t('delete'),
            onPressed: () async {
              store.subscriptions.remove(sub);
              await store.save();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: ListView.builder(
        controller: _scroll,
        itemCount: (_shown < sub.episodes.length
                ? _shown
                : sub.episodes.length) +
            2,
        itemBuilder: (_, idx) {
          if (idx == 0) {
            // Human-readable feed card: what/where/type/freshness,
            // never the raw RSS URL as the main information.
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final label in feedLabelLine(
                      zh: L.isZh,
                      feedUrl: sub.feedUrl,
                      title: sub.title,
                      genre: sub.category,
                      lang: sub.language,
                      episodeCount: sub.episodes.length,
                      updated: sub.updated,
                    ).split(' · '))
                      Chip(
                        label: Text(label),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                      ),
                  ]),
                  if ((sub.author ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(sub.author!,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                  if ((sub.description ?? '').isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(sub.description!,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            );
          }
          final shownCount =
              _shown < sub.episodes.length ? _shown : sub.episodes.length;
          if (idx == shownCount + 1) {
            if (shownCount >= sub.episodes.length) {
              return const SizedBox(height: 24);
            }
            return Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton(
                onPressed: () => setState(() => _shown += _pageSize),
                child: Text(
                    '${L.t('load_more')} · $shownCount/${sub.episodes.length}'),
              ),
            );
          }
          final i = idx - 1;
          final e = displayed[i];
          final p = store.progress['pod:${e.guid}'];
          final isNew = sub.newGuids.contains(e.guid);
          return ListTile(
            title: Row(
              children: [
                if (isNew) ...[
                  Chip(
                    label: Text(L.t('new_episode')),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(e.title,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            subtitle: Text([
              if (e.published != null)
                e.published!.toIso8601String().substring(0, 10),
              if (e.durationSec != null)
                '${(e.durationSec! / 60).round()} ${L.t('minutes')}',
              if (p != null && !p.finished && p.durationSec != null)
                '${((p.durationSec! - p.positionSec) / 60).ceil()} ${L.t('minutes')} ${L.t('left')}',
            ].join(' · ')),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.download_for_offline_outlined),
                  tooltip: L.t('cache_now'),
                  onPressed: () => cacheTrackWithFeedback(
                    context,
                    _tracksFor([e]).single,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.playlist_add),
                  tooltip: L.t('add_to_playlist'),
                  onPressed: () =>
                      addTracksToPlaylist(context, [_tracksFor([e]).single]),
                ),
                const Icon(Icons.play_arrow),
              ],
            ),
            onTap: () => _play(e),
          );
        },
      ),
    );
  }
}

class TextBookPage extends StatefulWidget {
  const TextBookPage({super.key});
  @override
  State<TextBookPage> createState() => _TextBookPageState();
}

class _TextBookPageState extends State<TextBookPage> {
  final _title = TextEditingController();
  final _text = TextEditingController();
  bool _dialogueBusy = false;

  ({List<String> titles, List<String> texts}) get _split =>
      ChapterSplit.split(_text.text);

  Future<void> _importTxt() async {
    final res = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: ['txt', 'md']);
    final path = res?.path;
    if (path == null) return;
    _text.text = await File(path).readAsString();
    if (_title.text.isEmpty) {
      _title.text = res!.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    }
    setState(() {});
  }

  Future<void> _generate() async {
    final s = _split;
    if (s.texts.isEmpty) return;
    final book = TextBook(
      id: 'book:${DateTime.now().millisecondsSinceEpoch}',
      title: _title.text.trim().isEmpty ? L.t('text_listen') : _title.text.trim(),
      chapterTitles: s.titles,
      chapterTexts: s.texts,
    );
    store.books.insert(0, book);
    await store.save();
    if (mounted) {
      Navigator.pushReplacement(
          context, MaterialPageRoute(builder: (_) => BookPage(book: book)));
    }
  }

  /// NotebookLM-style: AI rewrites text as A/B dialogue, dual-voice
  /// TTS. No key -> honest fallback to single-voice book.
  Future<void> _generateDialogue() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    if (!store.ai.configured) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L.t('dialogue_no_key'))));
      await _generate();
      return;
    }
    if (text.length > Dialogue.maxInputChars) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(L.t('dialogue_too_long'))));
      return;
    }
    setState(() => _dialogueBusy = true);
    try {
      final lines =
          await Ai.generateDialogue(store.ai, text, zh: L.isZh);
      final book = TextBook(
        id: 'book:${DateTime.now().millisecondsSinceEpoch}',
        title: _title.text.trim().isEmpty
            ? L.t('dialogue_podcast')
            : _title.text.trim(),
        chapterTitles: [L.t('dialogue_podcast')],
        chapterTexts: [Dialogue.serialize(lines)],
      );
      store.books.insert(0, book);
      await store.save();
      if (mounted) {
        Navigator.pushReplacement(
            context, MaterialPageRoute(builder: (_) => BookPage(book: book)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _dialogueBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _split;
    return Scaffold(
      appBar: AppBar(title: Text(L.t('text_listen'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(L.t('text_listen_sub'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          TextField(
              controller: _title,
              decoration: InputDecoration(hintText: L.t('title_hint'))),
          const SizedBox(height: 8),
          TextField(
            controller: _text,
            maxLines: 10,
            decoration: InputDecoration(hintText: L.t('paste_text')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _importTxt,
            icon: const Icon(Icons.upload_file_outlined),
            label: Text(L.t('import_txt')),
          ),
          if (s.texts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('${L.t('chapters')} · ${s.texts.length}',
                style: Theme.of(context).textTheme.titleMedium),
            for (var i = 0; i < s.titles.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.titles[i],
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '${s.texts[i].length} ${L.t('chars')} · ${L.t('est_min').replaceAll('{n}', '${ChapterSplit.estMinutes(s.texts[i])}')}'),
              ),
          ],
          const SizedBox(height: 16),
          Text(L.t('voice'),
              style: Theme.of(context).textTheme.titleMedium),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.record_voice_over_outlined),
            title: Text(L.t('system_voice')),
            subtitle: Text(L.t('system_voice_sub')),
            trailing: Chip(label: Text(L.t('free'))),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.auto_awesome_outlined),
            title: Text(L.t('byo_voice')),
            subtitle: Text(L.t('byo_voice_sub')),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(L.t('tts_cost'),
                style: Theme.of(context).textTheme.bodySmall),
          ),
          FilledButton(
            onPressed: s.texts.isEmpty ? null : _generate,
            child: Text(L.t('generate')),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.forum_outlined),
              title: Text(L.t('dialogue_podcast')),
              subtitle: Text(_dialogueBusy
                  ? L.t('dialogue_busy')
                  : L.t('dialogue_sub')),
              trailing: _dialogueBusy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : FilledButton.tonal(
                      onPressed:
                          _text.text.trim().isEmpty ? null : _generateDialogue,
                      child: Text(L.t('dialogue_generate')),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class BookPage extends StatelessWidget {
  final TextBook book;
  const BookPage({super.key, required this.book});

  @override
  Widget build(BuildContext context) {
    final tracks = [
      for (var i = 0; i < book.chapterTitles.length; i++)
        Track(
          id: '${book.id}:$i',
          title: book.chapterTitles[i],
          subtitle: book.title,
          uri: '',
          source: TrackSource.text,
          bookId: book.id,
          chapterIndex: i,
        )
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              store.books.remove(book);
              await store.save();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: ListView.builder(
        itemCount: tracks.length,
        itemBuilder: (_, i) => ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: Text(tracks[i].title,
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
              '${book.chapterTexts[i].length} ${L.t('chars')} · ${L.t('est_min').replaceAll('{n}', '${ChapterSplit.estMinutes(book.chapterTexts[i])}')}'),
          trailing: const Icon(Icons.play_arrow),
          onTap: () async {
            final ok = await player.playTracks(tracks, i);
            if (ok && context.mounted) {
              Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const PlayerPage()));
            } else if (context.mounted) {
              snack(context,
                  '${L.t('play_failed')}: ${player.lastError ?? ''}');
            }
          },
        ),
      ),
    );
  }
}


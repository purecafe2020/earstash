import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/chapter_split.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/rss.dart';
import '../main.dart';
import 'player_page.dart';

class PodcastPage extends StatefulWidget {
  final Subscription sub;
  const PodcastPage({super.key, required this.sub});
  @override
  State<PodcastPage> createState() => _PodcastPageState();
}

class _PodcastPageState extends State<PodcastPage> {
  bool _busy = false;

  List<Track> get _tracks => widget.sub.episodes.map((e) {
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
        );
      }).toList();

  Future<void> _refresh() async {
    setState(() => _busy = true);
    try {
      final fresh = await Rss.fetch(widget.sub.feedUrl);
      widget.sub.title = fresh.title;
      widget.sub.artwork = fresh.artwork;
      widget.sub.episodes = fresh.episodes;
      await store.save();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = widget.sub;
    return Scaffold(
      appBar: AppBar(
        title: Text(sub.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: L.t('refresh'),
              onPressed: _busy ? null : _refresh),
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
        itemCount: sub.episodes.length,
        itemBuilder: (_, i) {
          final e = sub.episodes[i];
          final p = store.progress['pod:${e.guid}'];
          return ListTile(
            title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text([
              if (e.published != null)
                e.published!.toIso8601String().substring(0, 10),
              if (e.durationSec != null)
                '${(e.durationSec! / 60).round()} ${L.t('minutes')}',
              if (p != null && !p.finished && p.durationSec != null)
                '${((p.durationSec! - p.positionSec) / 60).ceil()} ${L.t('minutes')} ${L.t('left')}',
            ].join(' · ')),
            trailing: const Icon(Icons.play_arrow),
            onTap: () async {
              await player.playTracks(_tracks, i);
              if (context.mounted) {
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const PlayerPage()));
              }
            },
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
            title: Text(L.t('premium_voice')),
            subtitle: Text(L.t('premium_voice_sub')),
            trailing: const Chip(label: Text('Pro')),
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
            await player.playTracks(tracks, i);
            if (context.mounted) {
              Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const PlayerPage()));
            }
          },
        ),
      ),
    );
  }
}

class ProPage extends StatelessWidget {
  const ProPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L.t('pro'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(L.t('pro_sub'),
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          for (final f in L.isZh
              ? const [
                  '链接解析：Bilibili / YouTube 公开链接 → 纯音频熄屏听',
                  '自有书库聚合：本地文件 + 文字转听书统一队列',
                  '高品质 TTS 声音（自备 API 密钥，即将推出）',
                  '一次买断，一码两台，无订阅',
                ]
              : const [
                  'Link parsing: public Bilibili/YouTube links → audio, screen off',
                  'Your library: local files + text-to-audiobook, one queue',
                  'Premium TTS voices (bring your own API key, coming soon)',
                  'Buy once, 2 devices, no subscription',
                ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check),
              title: Text(f),
            ),
          const SizedBox(height: 16),
          FilledButton(onPressed: null, child: Text(L.t('buy'))),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: null, child: Text(L.t('restore'))),
          const SizedBox(height: 12),
          Text(L.t('price_note'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Text(
            L.isZh
                ? '购买入口即将开放（MVP 骨架阶段，功能先行验证）。'
                : 'Purchase opens soon (MVP skeleton; validating features first).',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

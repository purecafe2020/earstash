import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/feed_labels.dart';
import '../core/discovery.dart';
import '../core/open_library.dart';
import '../core/hub.dart';
import '../core/link_resolver.dart';
import '../core/podcast_search.dart';
import '../core/models.dart';
import '../core/video_search.dart';
import '../main.dart';
import 'player_page.dart';
import 'pages.dart';
import 'share_actions.dart';

/// Discovery: online podcast search (Apple public catalog) +
/// curated platform picks + how to find/configure sources.
/// Parsing stays for links; discovery is no longer parse-only.
enum DiscoverSource { all, bilibili, youtube }

typedef PodcastFetcher = Future<List<PodcastSearchResult>> Function(String q);
typedef VideoFetcher = Future<List<VideoResult>> Function(String q);
typedef BookFetcher = Future<List<OpenBook>> Function(String q);

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.initialQuery,
    this.initialSource = DiscoverSource.all,
    this.podcastFetcher,
    this.bilibiliFetcher,
    this.youtubeFetcher,
    this.bookFetcher,
    this.onVideoTap,
  });
  final String initialQuery;
  final DiscoverSource initialSource;
  final PodcastFetcher? podcastFetcher;
  final VideoFetcher? bilibiliFetcher;
  final VideoFetcher? youtubeFetcher;
  final BookFetcher? bookFetcher;
  final Future<void> Function(VideoResult v)? onVideoTap;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final _ctrl = TextEditingController(text: widget.initialQuery);
  List<PodcastSearchResult> _results = const [];
  bool _busy = false;
  String? _error;
  String? _busyFeed;
  String? _type; // null=all, podcast|audiobook|novel
  int _shown = PodcastSearch.pageSize;
  List<OpenBook> _books = const [];
  String? _busyBook;
  List<VideoResult> _bili = const [];
  List<VideoResult> _yt = const [];
  String? _busyVideo;
  late DiscoverSource _source = widget.initialSource;
  int _biliPage = 1;
  bool _biliHasMore = false;
  String? _ytNext;
  bool _loadingMore = false;
  bool _biliBusy = false;
  bool _ytBusy = false;
  String? _biliError;
  String? _ytError;
  bool _searched = false;
  int _gen = 0; // drops stale async results after a newer search
  List<String> get _history {
    try {
      return store.searchHistory[_historyTab] ?? const [];
    } catch (_) {
      return const []; // store not initialized (widget tests)
    }
  }

  String get _historyTab => switch (_source) {
        DiscoverSource.bilibili => 'bili',
        DiscoverSource.youtube => 'yt',
        DiscoverSource.all => 'want',
      };

  @override
  void initState() {
    super.initState();
    _search(sourceArg: widget.initialSource);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search({DiscoverSource? sourceArg}) async {
    // Manual submit/button keeps the CURRENT tab: defaulting to
    // all recorded history under 想听 while the user searched
    // B站/YouTube, so home showed no history (2026-12-18).
    final source = sourceArg ?? _source;
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    try {
      store.addSearchHistory(
          switch (source) {
            DiscoverSource.bilibili => 'bili',
            DiscoverSource.youtube => 'yt',
            DiscoverSource.all => 'want',
          },
          q);
      store.save();
    } catch (_) {
      // History is best-effort; never block a search.
    }
    final gen = ++_gen;
    bool live() => mounted && gen == _gen;
    setState(() {
      _source = source;
      _searched = true;
      _error = null;
      _biliError = null;
      _ytError = null;
      _shown = PodcastSearch.pageSize;
      // Dedicated platform chips must never show another
      // platform's (Apple) results underneath.
      if (source != DiscoverSource.all) {
        _results = const [];
        _books = const [];
        _busy = false;
      }
      if (source == DiscoverSource.bilibili) _yt = const [];
      if (source == DiscoverSource.youtube) _bili = const [];
      _biliBusy = source != DiscoverSource.youtube;
      _ytBusy = source != DiscoverSource.bilibili;
      if (_biliBusy) _bili = const [];
      if (_ytBusy) _yt = const [];
      _busy = source == DiscoverSource.all;
    });

    Future<void> bili() async {
      try {
        if (widget.bilibiliFetcher != null) {
          final v = await widget.bilibiliFetcher!(q);
          if (live()) setState(() => _bili = v);
        } else {
          final r = await VideoSearch.bilibiliPage(q, 1);
          if (live()) {
            setState(() {
              _bili = r.results;
              _biliPage = 1;
              _biliHasMore = r.hasMore;
            });
          }
        }
      } catch (e) {
        if (live()) setState(() => _biliError = '$e');
      } finally {
        if (live()) setState(() => _biliBusy = false);
      }
    }

    Future<void> yt() async {
      try {
        if (widget.youtubeFetcher != null) {
          final v = await widget.youtubeFetcher!(q);
          if (live()) setState(() => _yt = v);
        } else {
          final r = await VideoSearch.youtubePage(q);
          if (live()) {
            setState(() {
              _yt = r.results;
              _ytNext = r.next;
            });
          }
        }
      } catch (e) {
        if (live()) setState(() => _ytError = '$e');
      } finally {
        if (live()) setState(() => _ytBusy = false);
      }
    }

    // All sources run in parallel: Bilibili/YouTube no longer
    // wait for the Apple catalog search to finish first.
    final jobs = <Future<void>>[
      if (source != DiscoverSource.youtube) bili(),
      if (source != DiscoverSource.bilibili) yt(),
    ];
    if (source == DiscoverSource.all) {
      jobs.add(() async {
        try {
          final r = await (widget.podcastFetcher ??
              ((q) => PodcastSearch.search(q, zh: L.isZh)))(q);
          if (live()) setState(() => _results = r);
        } catch (e) {
          if (live()) setState(() => _error = '$e');
        } finally {
          if (live()) setState(() => _busy = false);
        }
      }());
      jobs.add(() async {
        try {
          final b = await (widget.bookFetcher ?? OpenLibrary.search)(q);
          if (live()) setState(() => _books = b);
        } catch (_) {
          if (live()) setState(() => _books = const []);
        }
      }());
    }
    await Future.wait(jobs);
  }

  Future<void> _loadMore(DiscoverSource source) async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      if (source == DiscoverSource.bilibili && _biliHasMore) {
        final r = await VideoSearch.bilibiliPage(
            _ctrl.text.trim(), _biliPage + 1);
        if (mounted) {
          setState(() {
            final seen = {for (final v in _bili) v.url};
            _bili = [..._bili, ...r.results.where((v) => seen.add(v.url))];
            _biliPage++;
            _biliHasMore = r.hasMore;
          });
        }
      } else if (source == DiscoverSource.youtube && _ytNext != null) {
        final r = await VideoSearch.youtubePage(_ctrl.text.trim(),
            continuation: _ytNext);
        if (mounted) {
          setState(() {
            final seen = {for (final v in _yt) v.url};
            _yt = [..._yt, ...r.results.where((v) => seen.add(v.url))];
            _ytNext = r.next;
          });
        }
      }
    } catch (e) {
      if (mounted) snack(context, L.t('discover_video_failed'));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _open(String feedUrl) async {
    setState(() => _busyFeed = feedUrl);
    try {
      final sub = await subscribeFeed(feedUrl);
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
        );
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyFeed = null);
    }
  }

  void _guide() => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(L.t('source_guide')),
      content: SingleChildScrollView(child: Text(L.t('source_guide_body'))),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(c),
          child: Text(L.t('confirm')),
        ),
      ],
    ),
  );

  List<Widget> _videoSections(BuildContext context) {
    final sections = <Widget>[];
    for (final (source, label, vids, busy, error) in [
      (DiscoverSource.bilibili, L.t('discover_bili'), _bili, _biliBusy,
          _biliError),
      (DiscoverSource.youtube, L.t('discover_yt'), _yt, _ytBusy, _ytError),
    ]) {
      if (_source != DiscoverSource.all && _source != source) continue;
      if (!_searched) continue;
      sections.addAll([
        const SizedBox(height: 20),
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (busy)
          Row(children: [
            const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(child: Text(L.t('discover_video_loading'))),
          ])
        else if (error != null)
          Row(children: [
            Expanded(child: Text(L.t('discover_video_failed'))),
            TextButton(
              onPressed: () => _search(sourceArg: source),
              child: Text(L.t('retry')),
            ),
          ])
        else if (vids.isEmpty)
          Text(L.t('discover_video_empty'),
              style: Theme.of(context).textTheme.bodySmall),
      ]);
      if (!busy && error == null) {
        sections.addAll([
              for (final v in vids)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: v.cover == null
                      ? const Icon(Icons.play_circle_outline, size: 40)
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(v.cover!,
                              width: 64,
                              height: 40,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Icon(
                                  Icons.play_circle_outline, size: 40)),
                        ),
                  title: Text(v.title,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      '${v.platform} · ${v.author}${v.duration.isEmpty ? '' : ' · ${v.duration}'}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: _busyVideo == v.url
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            icon: const Icon(Icons.bookmark_add_outlined),
                            tooltip: L.t('hub_collect'),
                            onPressed: () async {
                              store.collections
                                  .removeWhere((e) => e.url == v.url);
                              store.collections.insert(
                                  0,
                                  CollectionItem(
                                      id: 'col:${v.url}',
                                      title: v.title,
                                      url: v.url,
                                      platform: classifyHubUrl(v.url),
                                      addedAt: DateTime.now()));
                              await store.save();
                              if (context.mounted) snack(context, L.t('hub_added'));
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.playlist_add),
                            tooltip: L.t('add_to_playlist'),
                            onPressed: () async {
                              try {
                                final all =
                                    await LinkResolver.resolveAll(v.url);
                                if (context.mounted) {
                                  await addTracksToPlaylist(
                                      context, all.tracks);
                                }
                              } catch (e) {
                                if (context.mounted) snack(context, '$e');
                              }
                            },
                          ),
                        ]),
                  onTap: _busyVideo == null
                      ? () async {
                          setState(() => _busyVideo = v.url);
                          try {
                            if (widget.onVideoTap != null) {
                              await widget.onVideoTap!(v);
                              return;
                            }
                            // YouTube: queue is the search-results
                            // list itself (lazy resolve per item),
                            // so next = next YouTube result, not
                            // an unrelated featured continuation.
                            // Bilibili keeps collection expansion.
                            final isYt = v.platform == 'YouTube';
                            final ytQueue =
                                isYt ? youtubeQueueTracks(_yt) : null;
                            final all = isYt
                                ? null
                                : await LinkResolver.resolveAll(v.url);
                            final ok = isYt
                                ? await player.playTracks(ytQueue!,
                                    _yt.indexWhere((e) => e.url == v.url))
                                : await player.playTracks(
                                    all!.tracks, all.start);
                            if (ok && context.mounted) {
                              Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const PlayerPage()));
                            } else if (context.mounted) {
                              snack(context,
                                  '${L.t('play_failed')}: ${player.lastError ?? ''}');
                            }
                          } catch (e) {
                            if (context.mounted) snack(context, '$e');
                          } finally {
                            if (mounted) setState(() => _busyVideo = null);
                          }
                        }
                      : null,
                ),
            
        ]);
        final hasMore = source == DiscoverSource.bilibili
            ? _biliHasMore
            : _ytNext != null;
        if (hasMore && vids.isNotEmpty) {
          sections.add(Center(
            child: OutlinedButton(
              onPressed: _loadingMore ? null : () => _loadMore(source),
              child: Text(_loadingMore
                  ? '…'
                  : '${L.t('load_more')} (${vids.length})'),
            ),
          ));
        }
      }
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    final results = _type == null
        ? _results
        : _results
            .where((r) =>
                typeKeyOf(title: r.title, genre: r.genre) == _type)
            .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(L.t('discover')),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: L.t('source_guide'),
            onPressed: _guide,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  decoration: InputDecoration(
                    hintText: L.t('search_hint'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: (_busy || _biliBusy || _ytBusy) ? null : _search,
                child: Text((_busy || _biliBusy || _ytBusy) ? '…' : L.t('discover')),
              ),
            ],
          ),
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              const Icon(Icons.history, size: 16),
              const SizedBox(width: 6),
              Text(L.t('search_history'),
                  style: Theme.of(context).textTheme.labelMedium),
              const Spacer(),
              TextButton(
                onPressed: () {
                  store.clearSearchHistory(_historyTab);
                  store.save();
                  setState(() {});
                },
                child: Text(L.t('clear_history')),
              ),
            ]),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final q in _history)
                ActionChip(
                  label: Text(q),
                  onPressed: () {
                    _ctrl.text = q;
                    _search();
                  },
                ),
            ]),
          ],
          const SizedBox(height: 16),
          Text(L.t('discover_bili'),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in bilibiliCategories)
              ChoiceChip(
                label: Text(q),
                selected: _source == DiscoverSource.bilibili &&
                    _ctrl.text.trim() == q,
                onSelected: (_) {
                  _ctrl.text = q;
                  _search(sourceArg: DiscoverSource.bilibili);
                },
              ),
          ]),
          const SizedBox(height: 12),
          Text(L.t('discover_yt'),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in youtubeCategories)
              ChoiceChip(
                label: Text(q),
                selected: _source == DiscoverSource.youtube &&
                    _ctrl.text.trim() == q,
                onSelected: (_) {
                  _ctrl.text = q;
                  _search(sourceArg: DiscoverSource.youtube);
                },
              ),
          ]),
          if (_source != DiscoverSource.all) ..._videoSections(context),
          if (_source == DiscoverSource.all) ...[
          const SizedBox(height: 16),
          Wrap(spacing: 8, children: [
            for (final (key, label) in [
              (null, L.t('type_all')),
              ('podcast', typeLabel('podcast', L.isZh)),
              ('audiobook', typeLabel('audiobook', L.isZh)),
              ('novel', typeLabel('novel', L.isZh)),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _type == key,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _type = key),
              ),
          ]),
          const SizedBox(height: 16),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_error != null)
            Text(_error!, style: Theme.of(context).textTheme.bodySmall),
          if (!_busy && _error == null && results.isEmpty)
            Text(
              L.t('search_empty'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          for (final r in results.take(_shown))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: r.artwork == null
                  ? const Icon(Icons.podcasts_outlined, size: 40)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        r.artwork!,
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.podcasts_outlined, size: 40),
                      ),
                    ),
              title: Text(
                r.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (r.author.isNotEmpty) r.author,
                  feedLabelLine(
                    zh: L.isZh,
                    feedUrl: r.feedUrl,
                    title: r.title,
                    genre: r.genre,
                    lang: r.language,
                    episodeCount: r.episodeCount,
                    updated: r.updated,
                    source: r.source,
                  ),
                ].join('\n'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: _busyFeed == r.feedUrl
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right),
              onTap: _busyFeed == null ? () => _open(r.feedUrl) : null,
            ),
          if (results.length > _shown)
            Center(
              child: OutlinedButton(
                onPressed: () =>
                    setState(() => _shown += PodcastSearch.pageSize),
                child: Text(
                    '${L.t('load_more')} (${results.length - _shown})'),
              ),
            ),
          if (_books.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(L.t('open_library'),
                style: Theme.of(context).textTheme.titleMedium),
            for (final b in _books)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.menu_book_outlined, size: 40),
                title: Text(b.title,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '${b.creator} · LibriVox / Internet Archive · ${L.isZh ? '有声书' : 'Audiobook'}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: _busyBook == b.identifier
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_circle_outline),
                onTap: _busyBook == null
                    ? () async {
                        setState(() => _busyBook = b.identifier);
                        try {
                          final tracks = await OpenLibrary.tracks(b);
                          final ok = await player.playTracks(tracks, 0);
                          if (ok && context.mounted) {
                            Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const PlayerPage()));
                          } else if (context.mounted) {
                            snack(context,
                                '${L.t('play_failed')}: ${player.lastError ?? ''}');
                          }
                        } catch (e) {
                          if (context.mounted) snack(context, '$e');
                        } finally {
                          if (mounted) setState(() => _busyBook = null);
                        }
                      }
                    : null,
              ),
          ],
          ..._videoSections(context),
          ],
        ],
      ),
    );
  }
}

/// YouTube search results as a lazy queue: empty uri + sourceUrl,
/// resolved only when each item plays. Subtitle labels the queue
/// source honestly in the queue sheet.
List<Track> youtubeQueueTracks(List<VideoResult> results) => [
      for (final v in results)
        Track(
          id: 'yt:${v.url}',
          title: v.title,
          subtitle: 'YouTube · ${v.author}',
          uri: '',
          artwork: v.cover,
          source: TrackSource.link,
          sourceUrl: v.url,
        ),
    ];

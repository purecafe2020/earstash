import 'package:flutter/material.dart';

import '../core/aggregate.dart';
import '../core/discovery.dart';
import '../core/feed_labels.dart';
import '../core/hub.dart';
import '../core/i18n.dart';
import '../core/link_resolver.dart';
import '../core/models.dart';
import '../core/open_library.dart';
import '../core/podcast_search.dart';
import '../core/video_search.dart';
import '../main.dart';
import 'cache_actions.dart';
import 'pages.dart';
import 'player_page.dart';
import 'share_actions.dart';

/// Aggregate search: ONE box for keyword / link / RSS. Keywords
/// search every audio source in parallel; section order follows
/// the manual domestic/overseas logic. Chips only filter the
/// already-fetched aggregate results — the user never has to pick
/// a platform before searching. Links resolve, feeds subscribe,
/// collect-only platforms （番茄畅听/抖音精选/…) collect + jump.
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

  /// Legacy entry hint, now only the initial result filter.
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
  String? _busyCache;
  late AggregateSection? _filter = switch (widget.initialSource) {
    DiscoverSource.bilibili => AggregateSection.bilibili,
    DiscoverSource.youtube => AggregateSection.youtube,
    DiscoverSource.all => null,
  };
  int _biliPage = 1;
  bool _biliHasMore = false;
  String? _ytNext;
  bool _loadingMore = false;
  bool _biliBusy = false;
  bool _ytBusy = false;
  String? _biliError;
  String? _ytError;
  bool _searched = false;
  int _gen = 0;

  List<String> get _history {
    try {
      return store.searchHistory['all'] ?? const [];
    } catch (_) {
      return const [];
    }
  }

  RegionMode get _region {
    try {
      return store.regionMode;
    } catch (_) {
      return RegionMode.domestic;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().isNotEmpty) _search();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _handleNonKeyword(AggregateInput classified) async {
    switch (classified.kind) {
      case AggregateInputKind.rejected:
        snack(context, rejectReasonText(classified.reason));
      case AggregateInputKind.collectOnly:
        final url = classified.url!;
        store.collections.removeWhere((e) => e.url == url);
        store.collections.insert(
          0,
          CollectionItem(
            id: 'col:$url',
            title: classified.platform?.name ?? url,
            url: url,
            platform: classified.platform ?? HubPlatform.other,
            addedAt: DateTime.now(),
          ),
        );
        await store.save();
        if (mounted) snack(context, L.t('collected_official'));
      case AggregateInputKind.feed:
        setState(() => _busy = true);
        try {
          final sub = await subscribeFeed(classified.url!);
          if (mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
            );
          }
        } catch (e) {
          if (mounted) snack(context, '$e');
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      case AggregateInputKind.link:
        setState(() => _busy = true);
        try {
          final all = await LinkResolver.resolveAll(classified.url!);
          final ok = await player.playTracks(all.tracks, all.start);
          if (ok && mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PlayerPage()),
            );
          } else if (mounted) {
            snack(context, '${L.t('play_failed')}: ${player.lastError ?? ''}');
          }
        } catch (e) {
          if (mounted) snack(context, '$e');
        } finally {
          if (mounted) setState(() => _busy = false);
        }
      case AggregateInputKind.keyword:
        break;
    }
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    final classified = classifyAggregateInput(q);
    if (classified.kind != AggregateInputKind.keyword) {
      await _handleNonKeyword(classified);
      return;
    }
    try {
      store.addSearchHistory('all', q);
      store.save();
    } catch (_) {}
    final gen = ++_gen;
    bool live() => mounted && gen == _gen;
    setState(() {
      _searched = true;
      _error = null;
      _biliError = null;
      _ytError = null;
      _shown = PodcastSearch.pageSize;
      _results = const [];
      _books = const [];
      _bili = const [];
      _yt = const [];
      _busy = true;
      _biliBusy = true;
      _ytBusy = true;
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

    await Future.wait([
      bili(),
      yt(),
      () async {
        try {
          final r =
              await (widget.podcastFetcher ??
                  ((q) => PodcastSearch.search(q, zh: L.isZh)))(q);
          if (live()) setState(() => _results = r);
        } catch (e) {
          if (live()) setState(() => _error = '$e');
        } finally {
          if (live()) setState(() => _busy = false);
        }
      }(),
      () async {
        try {
          final b = await (widget.bookFetcher ?? OpenLibrary.search)(q);
          if (live()) setState(() => _books = b);
        } catch (_) {
          if (live()) setState(() => _books = const []);
        }
      }(),
    ]);
  }

  Future<void> _loadMore(AggregateSection section) async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      if (section == AggregateSection.bilibili && _biliHasMore) {
        final r = await VideoSearch.bilibiliPage(
          _ctrl.text.trim(),
          _biliPage + 1,
        );
        if (mounted) {
          setState(() {
            final seen = {for (final v in _bili) v.url};
            _bili = [..._bili, ...r.results.where((v) => seen.add(v.url))];
            _biliPage++;
            _biliHasMore = r.hasMore;
          });
        }
      } else if (section == AggregateSection.youtube && _ytNext != null) {
        final r = await VideoSearch.youtubePage(
          _ctrl.text.trim(),
          continuation: _ytNext,
        );
        if (mounted) {
          setState(() {
            final seen = {for (final v in _yt) v.url};
            _yt = [..._yt, ...r.results.where((v) => seen.add(v.url))];
            _ytNext = r.next;
          });
        }
      }
    } catch (_) {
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

  List<Widget> _videoSection(AggregateSection section) {
    final isBili = section == AggregateSection.bilibili;
    final label = isBili ? L.t('discover_bili') : L.t('discover_yt');
    final vids = isBili ? _bili : _yt;
    final busy = isBili ? _biliBusy : _ytBusy;
    final error = isBili ? _biliError : _ytError;
    final hasMore = isBili ? _biliHasMore : _ytNext != null;
    return [
      const SizedBox(height: 20),
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (busy)
        Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(L.t('discover_video_loading'))),
          ],
        )
      else if (error != null)
        Row(
          children: [
            Expanded(child: Text(L.t('discover_video_failed'))),
            TextButton(onPressed: _search, child: Text(L.t('retry'))),
          ],
        )
      else if (vids.isEmpty)
        Text(
          L.t('discover_video_empty'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      if (!busy && error == null)
        for (final v in vids)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: v.cover == null
                ? const Icon(Icons.play_circle_outline, size: 40)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      v.cover!,
                      width: 64,
                      height: 40,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.play_circle_outline, size: 40),
                    ),
                  ),
            title: Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${v.platform} · ${v.author}${v.duration.isEmpty ? '' : ' · ${v.duration}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: _busyCache == v.url
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_for_offline_outlined),
                  tooltip: L.t('cache_now'),
                  onPressed: _busyCache == null
                      ? () async {
                          setState(() => _busyCache = v.url);
                          await cacheUrlWithFeedback(context, v.url);
                          if (mounted) setState(() => _busyCache = null);
                        }
                      : null,
                ),
                IconButton(
                  icon: const Icon(Icons.bookmark_add_outlined),
                  tooltip: L.t('hub_collect'),
                  onPressed: () async {
                    store.collections.removeWhere((e) => e.url == v.url);
                    store.collections.insert(
                      0,
                      CollectionItem(
                        id: 'col:${v.url}',
                        title: v.title,
                        url: v.url,
                        platform: classifyHubUrl(v.url),
                        addedAt: DateTime.now(),
                      ),
                    );
                    await store.save();
                    if (mounted) snack(context, L.t('hub_added'));
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.playlist_add),
                  tooltip: L.t('add_to_playlist'),
                  onPressed: () async {
                    try {
                      final all = await LinkResolver.resolveAll(v.url);
                      if (mounted) {
                        await addTracksToPlaylist(context, all.tracks);
                      }
                    } catch (e) {
                      if (mounted) snack(context, '$e');
                    }
                  },
                ),
                if (_busyVideo == v.url)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            onTap: _busyVideo == null
                ? () async {
                    setState(() => _busyVideo = v.url);
                    try {
                      if (widget.onVideoTap != null) {
                        await widget.onVideoTap!(v);
                        return;
                      }
                      final isYt = v.platform == 'YouTube';
                      final ytQueue = isYt ? youtubeQueueTracks(_yt) : null;
                      final all = isYt
                          ? null
                          : await LinkResolver.resolveAll(v.url);
                      final ok = isYt
                          ? await player.playTracks(
                              ytQueue!,
                              _yt.indexWhere((e) => e.url == v.url),
                            )
                          : await player.playTracks(all!.tracks, all.start);
                      if (ok && mounted) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const PlayerPage()),
                        );
                      } else if (mounted) {
                        snack(
                          context,
                          '${L.t('play_failed')}: ${player.lastError ?? ''}',
                        );
                      }
                    } catch (e) {
                      if (mounted) snack(context, '$e');
                    } finally {
                      if (mounted) setState(() => _busyVideo = null);
                    }
                  }
                : null,
          ),
      if (!busy && error == null && hasMore && vids.isNotEmpty)
        Center(
          child: OutlinedButton(
            onPressed: _loadingMore ? null : () => _loadMore(section),
            child: Text(
              _loadingMore ? '…' : '${L.t('load_more')} (${vids.length})',
            ),
          ),
        ),
    ];
  }

  List<Widget> _podcastSection() {
    final results = _type == null
        ? _results
        : _results
              .where((r) => typeKeyOf(title: r.title, genre: r.genre) == _type)
              .toList();
    return [
      const SizedBox(height: 20),
      Text(
        L.t('filter_podcast'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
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
        ],
      ),
      const SizedBox(height: 12),
      if (_busy) const Center(child: CircularProgressIndicator()),
      if (_error != null)
        Text(_error!, style: Theme.of(context).textTheme.bodySmall),
      if (!_busy && _error == null && results.isEmpty)
        Text(L.t('search_empty'), style: Theme.of(context).textTheme.bodySmall),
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
          title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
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
            onPressed: () => setState(() => _shown += PodcastSearch.pageSize),
            child: Text('${L.t('load_more')} (${results.length - _shown})'),
          ),
        ),
    ];
  }

  List<Widget> _bookSection() {
    if (_books.isEmpty) return const [];
    return [
      const SizedBox(height: 20),
      Text(L.t('open_library'), style: Theme.of(context).textTheme.titleMedium),
      for (final b in _books)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.menu_book_outlined, size: 40),
          title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${b.creator} · LibriVox / Internet Archive · ${L.isZh ? '有声书' : 'Audiobook'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.download_for_offline_outlined),
                tooltip: L.t('cache_now'),
                onPressed: () async {
                  try {
                    final tracks = await OpenLibrary.tracks(b);
                    if (mounted && tracks.isNotEmpty) {
                      await cacheTrackWithFeedback(context, tracks.first);
                    }
                  } catch (e) {
                    if (mounted) snack(context, '$e');
                  }
                },
              ),
              if (_busyBook == b.identifier)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(Icons.play_circle_outline),
            ],
          ),
          onTap: _busyBook == null
              ? () async {
                  setState(() => _busyBook = b.identifier);
                  try {
                    final tracks = await OpenLibrary.tracks(b);
                    final ok = await player.playTracks(tracks, 0);
                    if (ok && mounted) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const PlayerPage()),
                      );
                    } else if (mounted) {
                      snack(
                        context,
                        '${L.t('play_failed')}: ${player.lastError ?? ''}',
                      );
                    }
                  } catch (e) {
                    if (mounted) snack(context, '$e');
                  } finally {
                    if (mounted) setState(() => _busyBook = null);
                  }
                }
              : null,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final anyBusy = _busy || _biliBusy || _ytBusy;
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
                    hintText: L.t('aggregate_hint'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: anyBusy ? null : _search,
                child: Text(anyBusy ? '…' : L.t('go')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SegmentedButton<RegionMode>(
            segments: [
              ButtonSegment(
                value: RegionMode.domestic,
                label: Text(L.t('region_domestic')),
              ),
              ButtonSegment(
                value: RegionMode.overseas,
                label: Text(L.t('region_overseas')),
              ),
            ],
            selected: {_region},
            onSelectionChanged: (v) {
              setState(() => store.regionMode = v.first);
              store.save();
            },
          ),
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.history, size: 16),
                const SizedBox(width: 6),
                Text(
                  L.t('search_history'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    store.clearSearchHistory('all');
                    store.save();
                    setState(() {});
                  },
                  child: Text(L.t('clear_history')),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in _history)
                  ActionChip(
                    label: Text(q),
                    onPressed: () {
                      _ctrl.text = q;
                      _search();
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (section, label) in <(AggregateSection?, String)>[
                (null, L.t('filter_all')),
                (AggregateSection.bilibili, 'B站'),
                (AggregateSection.youtube, 'YouTube'),
                (AggregateSection.podcast, L.t('filter_podcast')),
                (AggregateSection.openLibrary, L.t('filter_books')),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _filter == section,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _filter = section),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q
                  in (_region == RegionMode.domestic
                      ? bilibiliCategories
                      : youtubeCategories))
                ActionChip(
                  label: Text(q),
                  onPressed: () {
                    _ctrl.text = q;
                    _search();
                  },
                ),
            ],
          ),
          if (_searched)
            for (final section in aggregateSectionOrder(_region))
              if (_filter == null || _filter == section)
                ...switch (section) {
                  AggregateSection.bilibili ||
                  AggregateSection.youtube => _videoSection(section),
                  AggregateSection.podcast => _podcastSection(),
                  AggregateSection.openLibrary => _bookSection(),
                },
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

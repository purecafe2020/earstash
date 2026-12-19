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
import '../core/web_audio_search.dart';
import '../main.dart';
import 'cache_actions.dart';
import 'pages.dart';
import 'player_page.dart';
import 'search_source_dropdown.dart';
import 'share_actions.dart';

/// Aggregate search: ONE box for keyword / link / RSS, with a
/// source dropdown at its right end holding only directly
/// searchable sources （聚合/B站/小宇宙/喜马拉雅 domestic;
/// All/YouTube/Apple Podcasts… overseas). 聚合 searches every
/// direct source in parallel with region ordering AND folds in
/// DuckDuckGo results for closed platforms （云听/抖音精选
/// domestic, Spotify overseas — official pages only, tap to
/// collect); they get no dropdown entry of their own. Links
/// resolve, feeds subscribe, collect-only platforms collect.
enum DiscoverSource { all, bilibili, youtube }

typedef PodcastFetcher = Future<List<PodcastSearchResult>> Function(String q);
typedef VideoFetcher = Future<List<VideoResult>> Function(String q);
typedef BookFetcher = Future<List<OpenBook>> Function(String q);

class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.initialQuery,
    this.initialSource = DiscoverSource.all,
    this.initialSearchSource,
    this.podcastFetcher,
    this.bilibiliFetcher,
    this.youtubeFetcher,
    this.bookFetcher,
    this.onVideoTap,
  });
  final String initialQuery;

  /// Legacy entry hint, now only the initial result filter.
  final DiscoverSource initialSource;

  /// Source picked in the home search-box dropdown; null = the
  /// remembered source for the current region.
  final SearchSource? initialSearchSource;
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
  late SearchSource _source = _normalizeSource(
    widget.initialSearchSource ??
        switch (widget.initialSource) {
          DiscoverSource.bilibili => SearchSource.bilibili,
          DiscoverSource.youtube => SearchSource.youtube,
          DiscoverSource.all => _storedSource(),
        },
  );

  /// Removed dropdown sources （云听/抖音精选/Spotify/番茄畅听）
  /// fall back to 聚合， which already includes their web results.
  /// Direct sources from the other region stay scoped (legacy
  /// entry hints), only the dropdown display falls back.
  SearchSource _normalizeSource(SearchSource source) =>
      searchSourceCollectOnly(source) || source == SearchSource.fanqie
      ? SearchSource.aggregate
      : source;

  SearchSource _storedSource() {
    try {
      return store.searchSourceFor(store.regionMode);
    } catch (_) {
      return SearchSource.aggregate;
    }
  }

  void _setSource(SearchSource source) {
    setState(() => _source = source);
    try {
      store.setSearchSource(_region, source);
      store.save();
    } catch (_) {}
    if (_ctrl.text.trim().isNotEmpty) _search();
  }

  int _biliPage = 1;
  bool _biliHasMore = false;
  String? _ytNext;
  bool _loadingMore = false;
  bool _biliBusy = false;
  bool _ytBusy = false;
  String? _biliError;
  String? _ytError;
  bool _searched = false;
  List<WebAudioResult> _web = const [];
  bool _webBusy = false;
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
    final classified = classifyAggregateInput(
      q,
      intendedPlatform: searchSourceIntendedPlatform(_source),
    );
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
    // A picked source fetches only its own section; 聚合 fetches
    // all direct sections plus DuckDuckGo web results.
    final section = searchSourceSection(_source);
    bool wants(AggregateSection s) =>
        _source == SearchSource.aggregate || section == s;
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
      _busy = wants(AggregateSection.podcast);
      _web = const [];
      _webBusy = _source == SearchSource.aggregate;
      _biliBusy = wants(AggregateSection.bilibili);
      _ytBusy = wants(AggregateSection.youtube);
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
      if (wants(AggregateSection.bilibili)) bili(),
      if (wants(AggregateSection.youtube)) yt(),
      if (wants(AggregateSection.podcast))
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
      if (_source == SearchSource.aggregate)
        () async {
          // DuckDuckGo folded into 聚合： closed platforms' official
          // pages, collect-only. Failures never block direct results.
          try {
            final lists = await Future.wait([
              for (final src in aggregateWebSources(_region))
                WebAudioSearch.search(q, src)
                    .then((r) => r.take(10).toList())
                    .catchError((_) => const <WebAudioResult>[]),
            ]);
            if (live()) {
              setState(() => _web = [for (final l in lists) ...l]);
            }
          } catch (_) {
            if (live()) setState(() => _web = const []);
          } finally {
            if (live()) setState(() => _webBusy = false);
          }
        }(),
      if (wants(AggregateSection.openLibrary))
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
    final scoped = _results
        .where(
          (r) => podcastResultMatchesSource(
            _source,
            feedUrl: r.feedUrl,
            resultSource: r.source,
          ),
        )
        .toList();
    final results = _type == null
        ? scoped
        : scoped
              .where((r) => typeKeyOf(title: r.title, genre: r.genre) == _type)
              .toList();
    return [
      const SizedBox(height: 20),
      Text(
        _source == SearchSource.aggregate
            ? L.t('filter_podcast')
            : searchSourceLabel(_source, zh: L.isZh),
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

  List<Widget> _webSection() {
    if (!_webBusy && _web.isEmpty) return const [];
    final labels = aggregateWebSources(_region)
        .map((src) => searchSourceLabel(src, zh: L.isZh))
        .join(' / ');
    return [
      const SizedBox(height: 20),
      Text(
        '$labels · DuckDuckGo',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      Text(
        L.t('source_collect_note').replaceAll('{source}', labels),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
      if (_webBusy) const LinearProgressIndicator(),
      for (final r in _web)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bookmark_add_outlined),
          title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${searchSourceLabel(r.source, zh: L.isZh)} · DuckDuckGo',
          ),
          onTap: () async {
            final platform = searchSourceIntendedPlatform(r.source);
            store.collections.removeWhere((e) => e.url == r.url);
            store.collections.insert(
              0,
              CollectionItem(
                id: 'col:${r.url}',
                title: r.title,
                url: r.url,
                platform: platform ?? HubPlatform.other,
                addedAt: DateTime.now(),
              ),
            );
            await store.save();
            if (mounted) snack(context, L.t('collected_official'));
          },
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
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SearchSourceDropdown(
                          region: _region,
                          value: _source,
                          onChanged: _setSource,
                        ),
                        const SizedBox(width: 6),
                      ],
                    ),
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
              setState(() {
                store.regionMode = v.first;
                _source = store.searchSourceFor(v.first);
              });
              store.save();
              if (_ctrl.text.trim().isNotEmpty) _search();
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
              for (final q
                  in (_region == RegionMode.domestic
                      ? bilibiliCategories
                      : youtubeCategories))
                ActionChip(
                  label: Text(q),
                  onPressed: () {
                    _ctrl.text = q;
                    _setSource(
                      _region == RegionMode.domestic
                          ? SearchSource.bilibili
                          : SearchSource.youtube,
                    );
                  },
                ),
            ],
          ),
          if (_searched)
            for (final section in aggregateSectionOrder(_region))
              if (_source == SearchSource.aggregate ||
                  searchSourceSection(_source) == section)
                ...switch (section) {
                  AggregateSection.bilibili ||
                  AggregateSection.youtube => _videoSection(section),
                  AggregateSection.podcast => _podcastSection(),
                  AggregateSection.openLibrary => _bookSection(),
                },
          if (_searched && _source == SearchSource.aggregate) ..._webSection(),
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

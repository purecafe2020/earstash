import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/aggregate.dart';
import '../core/ai.dart';
import '../core/hub.dart';
import '../core/offline_cache.dart';
import '../core/i18n.dart';
import '../core/link_resolver.dart';
import '../core/models.dart';
import '../core/often_listened.dart';
import '../core/export.dart';
import '../core/feed_labels.dart';
import '../core/discovery.dart';
import '../core/home_layout.dart';
import '../core/large_screen.dart';
import '../core/presets.dart';
import '../core/updater.dart';
import '../core/rss.dart';
import '../core/sub_updates.dart';
import '../core/sync.dart';
import '../core/account_sync.dart';
import '../core/yt_sync.dart';
import '../main.dart';
import 'cache_actions.dart';
import 'catalog_page.dart';
import 'pages.dart';
import 'playlist_page.dart';
import 'share_actions.dart';
import 'player_page.dart';
import 'search_page.dart';
import 'search_source_dropdown.dart';
import 'web_login_page.dart';
import 'yt_login_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Updater.checkAndPrompt(
        context,
        lastCheckMs: store.lastUpdateCheckMs,
        saveCheck: (ms) async {
          store.lastUpdateCheckMs = ms;
          await store.save();
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    // HomeShell itself must listen: it is const under MaterialApp,
    // so the root AnimatedBuilder rebuilding does NOT rerun this
    // build (identical const widget short-circuits) — the
    // large-screen toggle changed the store but the rail/bottom
    // bar never swapped until restart.
    return AnimatedBuilder(
      animation: Listenable.merge([store, LargeScreen.detected]),
      builder: (context, _) => _buildShell(context),
    );
  }

  Widget _buildShell(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final large = LargeScreen.resolve(
        store.largeScreenMode, LargeScreen.detected.value);
    // No aggregate/hub tab: account sync lives in Settings and
    // the collection queue in My library. Only useful entries
    // stay visible.
    final destinations = <(IconData, String)>[
      (Icons.home_outlined, L.t('home')),
      (Icons.library_music_outlined, L.t('library')),
      (Icons.settings_outlined, L.t('settings')),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Earstash'),
        actions: [
          // Visible on home (not buried in Settings) so overseas
          // users can switch immediately: 中文 <-> English.
          TextButton.icon(
            icon: const Icon(Icons.language, size: 20),
            label: Text(store.language == 'zh' ? 'EN' : '中文'),
            onPressed: () {
              // Same-frame feedback: flip label + language now,
              // persistence happens in the background (Store.save).
              setState(() {
                store.language = store.language == 'zh' ? 'en' : 'zh';
                L.lang = store.language;
              });
              store.save();
            },
          ),
          IconButton(
            icon: Icon(
              dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            ),
            onPressed: () {
              store.themeMode = dark ? 'light' : 'dark';
              store.save();
            },
          ),
        ],
      ),
      body: Row(children: [
        // TV/car: side rail (D-pad friendly, no bottom bar to reach
        // past the mini player); phone/tablet keep bottom bar.
        if (large)
          NavigationRail(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            labelType: NavigationRailLabelType.all,
            minWidth: 92,
            destinations: [
              for (final d in destinations)
                NavigationRailDestination(
                    icon: Icon(d.$1, size: 30), label: Text(d.$2)),
            ],
          ),
        if (large) const VerticalDivider(width: 1),
        Expanded(
            child: AnimatedBuilder(
        animation: Listenable.merge([store, player]),
        builder: (context, _) => Column(
          children: [
            if (player.initError != null)
              MaterialBanner(
                content: Text(
                  '${L.t('audio_init_failed')}\n${player.initError}',
                ),
                actions: [
                  TextButton(
                    onPressed: player.retryInit,
                    child: Text(L.t('retry')),
                  ),
                ],
              ),
            if (player.lastError != null)
              MaterialBanner(
                content: Text('${L.t('play_failed')}: ${player.lastError}'),
                actions: [
                  TextButton(
                    onPressed: player.clearLastError,
                    child: Text(L.t('confirm')),
                  ),
                ],
              ),
            Expanded(
              child: switch (_tab) {
                0 => const _HomeTab(),
                1 => const _LibraryTab(),
                _ => const _SettingsTab(),
              },
            ),
            if (player.current != null) const MiniPlayer(),
          ],
        ),
            )),
      ]),
      bottomNavigationBar: large
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: [
                for (final d in destinations)
                  NavigationDestination(icon: Icon(d.$1), label: d.$2),
              ],
            ),
    );
  }
}

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: player,
      builder: (context, _) {
        final t = player.current;
        if (t == null) return const SizedBox.shrink();
        return _bar(context, t);
      },
    );
  }

  Widget _bar(BuildContext context, Track t) {
    return Material(
      color: Theme.of(context).cardColor,
      child: ListTile(
        leading: _art(t.artwork),
        title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          t.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.download_for_offline_outlined),
              tooltip: L.t('cache_now'),
              onPressed: () => cacheTrackWithFeedback(context, t),
            ),
            IconButton(
              icon: const Icon(Icons.queue_music_outlined),
              tooltip: L.t('queue'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PlayerPage()),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.skip_previous),
              onPressed: player.previous,
            ),
            IconButton(
              icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
              onPressed: player.toggle,
            ),
            IconButton(
              icon: const Icon(Icons.skip_next),
              onPressed: player.next,
            ),
          ],
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PlayerPage()),
        ),
      ),
    );
  }
}

class _HomeTab extends StatefulWidget {
  const _HomeTab();
  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  bool _checkingUpdates = false;

  /// Subscription new-episode check: sequential, throttled to once
  /// per 6h per subscription on app start; manual button forces.
  /// In-app badge only (no OS notification plugin bundled).
  Future<void> _checkSubUpdates({bool force = false}) async {
    if (_checkingUpdates || store.subscriptions.isEmpty) return;
    _checkingUpdates = true;
    if (mounted) setState(() {});
    try {
      final r =
          await SubUpdates.checkAll(store.subscriptions, force: force);
      if (r.checked > 0) await store.save();
      if (force && mounted) {
        snack(
            context,
            r.newEpisodes > 0
                ? L.t('updates_found')
                    .replaceAll('{n}', '${r.newEpisodes}')
                : L.t('updates_none'));
      }
    } finally {
      _checkingUpdates = false;
      if (mounted) setState(() {});
    }
  }
  // One aggregate box (keyword/link/RSS auto-detected) + manual
  // domestic/overseas logic switch. No per-platform search tabs:
  // the user should not have to choose a source before searching.
  String get _historyTab => 'all';

  void _recordSearch(String q) {
    store.addSearchHistory(_historyTab, q);
    store.save();
  }

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkSubUpdates();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final input = _ctrl.text.trim();
    if (input.isEmpty) return;
    final source = store.searchSourceFor(store.regionMode);
    final classified = classifyAggregateInput(
      input,
      intendedPlatform: searchSourceIntendedPlatform(source),
    );
    switch (classified.kind) {
      case AggregateInputKind.keyword:
        _recordSearch(input);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                SearchPage(initialQuery: input, initialSearchSource: source),
          ),
        );
        return;
      case AggregateInputKind.rejected:
        snack(context, rejectReasonText(classified.reason));
        return;
      case AggregateInputKind.collectOnly:
        // 番茄畅听/抖音精选/Spotify/云听/央视频: collect + official
        // jump only, never parsed.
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
        _ctrl.clear();
        if (mounted) snack(context, L.t('collected_official'));
        return;
      case AggregateInputKind.feed:
      case AggregateInputKind.link:
        break;
    }
    setState(() => _busy = true);
    try {
      if (classified.kind == AggregateInputKind.feed) {
        final sub = await Rss.fetch(classified.url!);
        store.subscriptions.removeWhere((s) => s.feedUrl == sub.feedUrl);
        store.subscriptions.insert(0, sub);
        await store.save();
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
          );
        }
      } else {
        final all = await LinkResolver.resolveAll(classified.url!);
        if (mounted) await _linkActions(all.tracks, all.start);
      }
      _ctrl.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Parsed link: play, add to a playlist, or convert to RSS.
  Future<void> _linkActions(List<Track> tracks, int start) async {
    final track = tracks[start];
    await showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            ListTile(
              title: Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                tracks.length > 1
                    ? '${track.subtitle} · ${tracks.length} ${L.t('tracks')}'
                    : track.subtitle,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.play_arrow),
              title: Text(L.t('play_now')),
              onTap: () async {
                Navigator.pop(c);
                final ok = await player.playTracks(tracks, start);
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
              },
            ),
            ListTile(
              leading: const Icon(Icons.download_for_offline_outlined),
              title: Text(L.t('cache_now')),
              onTap: () {
                Navigator.pop(c);
                cacheTrackWithFeedback(context, track);
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add),
              title: Text(L.t('add_to_playlist')),
              onTap: () {
                Navigator.pop(c);
                addTracksToPlaylist(context, tracks);
              },
            ),
            ListTile(
              leading: const Icon(Icons.rss_feed_outlined),
              title: Text('${L.t('copy_rss')} / ${L.t('save_rss')}'),
              subtitle: Text(L.t('rss_expiry_note')),
              onTap: () {
                Navigator.pop(c);
                showTrackRssExport(context, track);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _importPlaylist() async {
    final res = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['opml', 'xml'],
    );
    final path = res?.path;
    if (path == null) return;
    try {
      final playlist = PlaylistExport.parseOpml(
        await File(path).readAsString(),
      );
      if (playlist == null) {
        if (mounted) snack(context, L.t('empty_playlist'));
        return;
      }
      store.playlists.insert(0, playlist);
      await store.save();
      if (mounted) {
        snack(
          context,
          '${playlist.name} · ${playlist.tracks.length} ${L.t('tracks')}',
        );
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    }
  }

  String? _busyFeed;

  Future<void> _openPreset(PresetFeed preset) async {
    setState(() => _busyFeed = preset.feedUrl);
    try {
      final sub = await subscribeFeed(preset.feedUrl);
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

  Future<void> _playLatest(PresetFeed preset) async {
    setState(() => _busyFeed = preset.feedUrl);
    try {
      final sub = await subscribeFeed(preset.feedUrl);
      if (sub.episodes.isEmpty) {
        if (mounted) snack(context, L.t('empty_catalog'));
        return;
      }
      final tracks = sub.episodes
          .take(20)
          .map((e) => episodeTrack(sub, e))
          .toList();
      final ok = await player.playTracks(tracks, 0);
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
      if (mounted) setState(() => _busyFeed = null);
    }
  }

  Future<void> _addLatest(PresetFeed preset) async {
    setState(() => _busyFeed = preset.feedUrl);
    try {
      final sub = await subscribeFeed(preset.feedUrl);
      final latest = sub.episodes
          .take(10)
          .map((e) => episodeTrack(sub, e))
          .toList();
      if (mounted && latest.isNotEmpty) {
        final added = await addTracksToPlaylist(context, latest);
        if (mounted && added > 0) {
          snack(context, L.t('latest_added').replaceAll('{n}', '$added'));
        }
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyFeed = null);
    }
  }

  bool _subscribed(PresetFeed p) =>
      store.subscriptions.any((s) => s.feedUrl == p.feedUrl);

  String? _filter; // null=all, 'zh'/'en', or categoryKey

  /// Small real logo (RSS itunes:image), X follow-row size,
  /// with color-block fallback.
  Widget _avatar(PresetFeed p) {
    final hue = (p.title.hashCode.abs() % 360).toDouble();
    final fallback = Container(
      width: homeRowAvatarSize,
      height: homeRowAvatarSize,
      color: HSLColor.fromAHSL(1, hue, 0.45, 0.42).toColor(),
      alignment: Alignment.center,
      child: Text(
        p.title.characters.first,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: p.artworkUrl == null
          ? fallback
          : Image.network(
              p.artworkUrl!,
              width: homeRowAvatarSize,
              height: homeRowAvatarSize,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
              loadingBuilder: (_, child, progress) =>
                  progress == null ? child : fallback,
            ),
    );
  }

  /// Compact recommendation row: avatar + title/desc + actions.
  Widget _recommendRow(PresetFeed p, Set<String> listenedUrls) {
    final busy = _busyFeed == p.feedUrl;
    final subbed = _subscribed(p);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: busy ? null : () => _openPreset(p),
      onLongPress: busy ? null : () => _addLatest(p),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            _avatar(p),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    [
                      p.desc(L.isZh),
                      feedLabelLine(
                        zh: L.isZh,
                        feedUrl: p.feedUrl,
                        title: p.title,
                        categoryKey: p.categoryKey,
                        categoryLabel: p.category(L.isZh),
                        lang: p.lang,
                      ),
                      pickReason(
                        p,
                        zh: L.isZh,
                        listenedFeedUrls: listenedUrls,
                        subscribedFeedUrls: {
                          for (final e in store.subscriptions) e.feedUrl,
                        },
                      ),
                    ].where((e) => e.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.play_circle_outline, size: 22),
              tooltip: L.t('play_latest'),
              onPressed: busy ? null : () => _playLatest(p),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: const TextStyle(fontSize: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              onPressed: busy ? null : () => _openPreset(p),
              child: Text(
                busy
                    ? '…'
                    : subbed
                    ? L.t('subscribed')
                    : L.t('subscribe'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, String? value) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      visualDensity: VisualDensity.compact,
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      onSelected: (_) => setState(() => _filter = value),
    ),
  );

  List<PresetFeed> _filtered(String lang, Set<String> listenedUrls) =>
      homeFilteredRecommendations(
        lang,
        _filter,
        listenedFeedUrls: listenedUrls,
        subscribedFeedUrls: {for (final e in store.subscriptions) e.feedUrl},
      );

  /// 最近在听 tap: subscription opens its show page; a loose
  /// collection/channel resumes its most recent track.
  Future<void> _openOften(OftenEntry e) async {
    final sub = e.subscription;
    if (sub != null) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
      );
      return;
    }
    final t = e.track;
    if (t == null) return;
    final ok = await player.playTracks([t], 0);
    if (ok && mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const PlayerPage()),
      );
    } else if (mounted) {
      snack(context, '${L.t('play_failed')}: ${player.lastError ?? ''}');
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    return L.t(
      h < 12
          ? 'greet_morning'
          : h < 18
          ? 'greet_afternoon'
          : 'greet_evening',
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = L.isZh ? 'zh' : 'en';
    final often = oftenListened(
      recent: store.recent,
      progress: store.progress,
      subscriptions: store.subscriptions,
    );
    final listenedUrls = {
      for (final e in often)
        if (e.played && e.subscription != null) e.subscription!.feedUrl,
    };
    final featured = _filtered(lang, listenedUrls);
    final width = MediaQuery.sizeOf(context).width;
    final cols = homeRowColumns(width);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Text(_greeting(), style: Theme.of(context).textTheme.headlineSmall),
        Text(L.t('greet_sub'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 14),
        // Manual region logic: domestic = Bilibili-first,
        // overseas = YouTube-first. One box either way.
        Row(
          children: [
            Expanded(
              child: SegmentedButton<RegionMode>(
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
                selected: {store.regionMode},
                onSelectionChanged: (v) {
                  setState(() => store.regionMode = v.first);
                  store.save();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final q
                in (store.regionMode == RegionMode.domestic
                    ? bilibiliCategories
                    : youtubeCategories))
              ActionChip(
                label: Text(q),
                onPressed: () {
                  _recordSearch(q);
                  final chipSource = store.regionMode == RegionMode.domestic
                      ? SearchSource.bilibili
                      : SearchSource.youtube;
                  store.setSearchSource(store.regionMode, chipSource);
                  store.save();
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SearchPage(
                        initialQuery: q,
                        initialSearchSource: chipSource,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        // Compact listen/search row (prototype pill).
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                decoration: InputDecoration(
                  hintText: L.t('aggregate_hint'),
                  isDense: true,
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_ctrl.text.isNotEmpty)
                        IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          tooltip: L.t('clear'),
                          onPressed: () => _ctrl.clear(),
                        ),
                      SearchSourceDropdown(
                        region: store.regionMode,
                        value: store.searchSourceFor(store.regionMode),
                        onChanged: (v) {
                          setState(
                            () => store.setSearchSource(store.regionMode, v),
                          );
                          store.save();
                        },
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                onSubmitted: (_) => _go(),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.content_paste),
              tooltip: L.t('paste'),
              onPressed: () async {
                final d = await Clipboard.getData(Clipboard.kTextPlain);
                if (d?.text != null) _ctrl.text = d!.text!;
              },
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              onPressed: _busy ? null : _go,
              child: Text(_busy ? '…' : L.t('go')),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            L.t('search_note'),
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
        if ((store.searchHistory[_historyTab] ?? const []).isNotEmpty) ...[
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
                  store.clearSearchHistory(_historyTab);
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
              for (final q in store.searchHistory[_historyTab]!)
                ActionChip(
                  label: Text(q),
                  onPressed: () {
                    _ctrl.text = q;
                    _go();
                  },
                ),
            ],
          ),
        ],
        if (store.recent.isNotEmpty) ...[
          const SizedBox(height: 22),
          _section(context, L.t('continue')),
          const SizedBox(height: 8),
          SizedBox(
            height: homeContinueRailHeight,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: store.recent.take(8).length,
              itemBuilder: (_, i) {
                final t = store.recent[i];
                final p = store.progress[t.id];
                return SizedBox(
                  width: 248,
                  child: Card(
                    margin: const EdgeInsets.only(right: 12),
                    child: InkWell(
                      onTap: () => player.playTracks([t], 0),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            _art(t.artwork),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    t.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall,
                                  ),
                                  Text(
                                    _progressLabel(t),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall,
                                  ),
                                  if (p != null) ...[
                                    const SizedBox(height: 6),
                                    LinearProgressIndicator(
                                      value: p.fraction,
                                      minHeight: 3,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (often.isNotEmpty) ...[
          const SizedBox(height: 22),
          _section(context, L.t('often_title')),
          for (final e in often) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: _art(e.artwork),
              title: Text(
                e.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                oftenSubtitle(e, zh: L.isZh),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.play_circle_outline),
              onTap: () => _openOften(e),
            ),
            const Divider(height: 1),
          ],
        ],
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(child: _section(context, L.t('recommendations'))),
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CatalogPage()),
              ),
              child: Text('${L.t('view_all')} ${presetFeeds.length} ›'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _chip(L.t('featured'), null),
              _chip(
                '中文 ${presetFeeds.where((p) => p.lang == 'zh').length}',
                'zh',
              ),
              _chip(
                'English ${presetFeeds.where((p) => p.lang == 'en').length}',
                'en',
              ),
              for (final e in catalogCategories.entries)
                _chip(L.isZh ? e.value.$1 : e.value.$2, e.key),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 24,
            mainAxisSpacing: homeRowSpacing,
            // Scale with text (large-screen 1.3x) or rows overflow.
            mainAxisExtent:
                MediaQuery.textScalerOf(context).scale(homeRowHeight),
          ),
          itemCount: featured.length,
          itemBuilder: (_, i) => _recommendRow(featured[i], listenedUrls),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: _section(context, L.t('subs_updates'))),
            IconButton(
              icon: _checkingUpdates
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh),
              tooltip: L.t('check_updates'),
              onPressed: _checkingUpdates
                  ? null
                  : () => _checkSubUpdates(force: true),
            ),
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: L.t('add_feed'),
              onPressed: () => _addFeed(context),
            ),
          ],
        ),
        if (store.subscriptions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              L.t('empty_subs'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final s in store.subscriptions) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _art(s.artwork),
            title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [
                feedLabelLine(
                  zh: L.isZh,
                  feedUrl: s.feedUrl,
                  title: s.title,
                  genre: s.category,
                  lang: s.language,
                  episodeCount: s.episodes.length,
                  updated: s.updated,
                ),
                if (s.episodes.isNotEmpty) s.episodes.first.title,
              ].where((e) => e.isNotEmpty).join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s.newCount > 0)
                  Badge(
                    label: Text('${s.newCount}'),
                    child: const Icon(Icons.fiber_new_outlined),
                  ),
                if (s.episodes.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.play_circle_outline),
                    tooltip: L.t('play_latest'),
                    onPressed: () async {
                      final ok = await player.playTracks(
                        s.episodes
                            .take(20)
                            .map((e) => episodeTrack(s, e))
                            .toList(),
                        0,
                      );
                      if (ok &&
                          SubUpdates.markSeen(s, s.episodes.first.guid)) {
                        store.save();
                      }
                    },
                  ),
              ],
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => PodcastPage(sub: s)),
            ),
          ),
          const Divider(height: 1),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: _section(context, L.t('playlists'))),
            IconButton(
              icon: const Icon(Icons.upload_file_outlined),
              tooltip: L.t('import_playlist'),
              onPressed: _importPlaylist,
            ),
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: L.t('create_playlist'),
              onPressed: () => createPlaylistDialog(context),
            ),
          ],
        ),
        if (store.playlists.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              L.t('empty_playlist'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final p in store.playlists)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.queue_music),
            title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${p.tracks.length} ${L.t('tracks')}'),
            trailing: IconButton(
              icon: const Icon(Icons.ios_share_outlined),
              tooltip: L.t('export_share'),
              onPressed: () => showPlaylistExport(context, p),
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => PlaylistPage(playlist: p)),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(L.t('text_listen')),
            subtitle: Text(L.t('text_listen_sub')),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TextBookPage()),
            ),
          ),
        ),
      ],
    );
  }

  String _progressLabel(Track t) {
    final p = store.progress[t.id];
    if (p == null || p.durationSec == null) return t.subtitle;
    final left = ((p.durationSec! - p.positionSec) / 60).ceil();
    return '${t.subtitle} · $left ${L.t('minutes')} ${L.t('left')}';
  }

  Future<void> _addFeed(BuildContext context) async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L.t('add_feed')),
        content: TextField(
          controller: ctrl,
          decoration: InputDecoration(hintText: L.t('feed_hint')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctrl.text.trim()),
            child: Text(L.t('subscribe')),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    try {
      final sub = await Rss.fetch(url);
      store.subscriptions.removeWhere((s) => s.feedUrl == sub.feedUrl);
      store.subscriptions.insert(0, sub);
      await store.save();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

Widget _section(BuildContext context, String s) => Padding(
  padding: const EdgeInsets.only(bottom: 4),
  child: Text(s, style: Theme.of(context).textTheme.titleMedium),
);

Widget _art(String? url) {
  if (url == null || url.isEmpty) {
    return const CircleAvatar(child: Icon(Icons.podcasts, size: 18));
  }
  return ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: Image.network(
      url,
      width: 44,
      height: 44,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) =>
          const CircleAvatar(child: Icon(Icons.podcasts, size: 18)),
    ),
  );
}

class _LibraryTab extends StatelessWidget {
  const _LibraryTab();

  static const _audioExt = {
    'mp3',
    'm4a',
    'aac',
    'flac',
    'ogg',
    'opus',
    'wav',
    'm4b',
  };

  Future<void> _importFiles(BuildContext context) async {
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _audioExt.toList(),
    );
    for (final f in res) {
      if (f.path == null) continue;
      store.localTracks.add(
        Track(
          id: 'local:${f.path}',
          title: f.name.replaceAll(RegExp(r'\.[^.]+$'), ''),
          subtitle: L.t('local_files'),
          uri: f.path!,
          source: TrackSource.local,
        ),
      );
    }
    await store.save();
  }

  Future<void> _importFolder(BuildContext context) async {
    final dirUri = await FilePicker.pickDirectory();
    if (dirUri == null || dirUri.scheme != 'file') return;
    final dir = dirUri.toFilePath();
    final files =
        Directory(dir)
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) => _audioExt.contains(f.path.split('.').last.toLowerCase()),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      store.localTracks.add(
        Track(
          id: 'local:${f.path}',
          title: name.replaceAll(RegExp(r'\.[^.]+$'), ''),
          subtitle: dir.split(Platform.pathSeparator).last,
          uri: f.path,
          source: TrackSource.local,
        ),
      );
    }
    await store.save();
  }

  Future<void> _playCollection(
      BuildContext context, CollectionItem item) async {
    if (!hubInAppPlayable(item.url)) {
      final ok = await launchUrl(Uri.parse(item.url),
          mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) snack(context, item.url);
      return;
    }
    try {
      if (LinkResolver.classify(item.url) == LinkKind.feed) {
        final sub = await subscribeFeed(item.url);
        if (context.mounted) {
          Navigator.push(context,
              MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)));
        }
        return;
      }
      final all = await LinkResolver.resolveAll(item.url);
      final ok = await player.playTracks(all.tracks, all.start);
      if (ok && context.mounted) {
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const PlayerPage()));
      } else if (context.mounted) {
        snack(context, '${L.t('play_failed')}: ${player.lastError ?? ''}');
      }
    } catch (e) {
      if (context.mounted) snack(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _importFiles(context),
                icon: const Icon(Icons.audio_file_outlined),
                label: Text(L.t('import_files')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _importFolder(context),
                icon: const Icon(Icons.folder_open_outlined),
                label: Text(L.t('import_folder')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const _OfflineCacheSection(),
        if (store.collections.isNotEmpty) ...[
          const SizedBox(height: 16),
          _section(
              context, '${L.t('collection_queue')} (${store.collections.length})'),
          for (final item in store.collections)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                hubInAppPlayable(item.url)
                    ? Icons.play_circle_outline
                    : Icons.open_in_new,
              ),
              title: Text(item.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                '${hubPlatformDisplayName(item.platform)} · ${item.url}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: L.t('remove'),
                onPressed: () async {
                  store.collections.removeWhere((e) => e.id == item.id);
                  await store.save();
                },
              ),
              onTap: () => _playCollection(context, item),
            ),
        ],
        const SizedBox(height: 16),
        _section(context, L.t('local_files')),
        if (store.localTracks.isEmpty && store.books.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              L.t('empty_library'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (var i = 0; i < store.localTracks.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.music_note_outlined),
            title: Text(
              store.localTracks[i].title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(store.localTracks[i].subtitle),
            onTap: () => player.playTracks(store.localTracks, i),
          ),
        if (store.books.isNotEmpty) ...[
          const SizedBox(height: 16),
          _section(context, L.t('text_listen')),
          for (final b in store.books)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(
                b.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('${b.chapterTitles.length} ${L.t('chapters')}'),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => BookPage(book: b)),
              ),
            ),
        ],
      ],
    );
  }
}

class _SettingsTab extends StatelessWidget {
  const _SettingsTab();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.volunteer_activism_outlined),
            title: Text(L.t('free_title')),
            subtitle: Text(L.t('free_sub')),
          ),
        ),
        const SizedBox(height: 16),
        _section(context, L.t('appearance')),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'system', label: Text(L.t('theme_system'))),
            ButtonSegment(value: 'light', label: Text(L.t('theme_light'))),
            ButtonSegment(value: 'dark', label: Text(L.t('theme_dark'))),
          ],
          selected: {store.themeMode},
          onSelectionChanged: (s) {
            store.themeMode = s.first;
            store.save();
          },
        ),
        const SizedBox(height: 16),
        _section(context, L.t('large_screen')),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'auto', label: Text(L.t('large_auto'))),
            ButtonSegment(value: 'on', label: Text(L.t('large_on'))),
            ButtonSegment(value: 'off', label: Text(L.t('large_off'))),
          ],
          selected: {store.largeScreenMode},
          onSelectionChanged: (v) {
            store.largeScreenMode = v.first;
            store.save();
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(L.t('large_note'),
              style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(height: 16),
        _section(context, L.t('language')),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'zh', label: Text('中文')),
            ButtonSegment(value: 'en', label: Text('English')),
          ],
          selected: {store.language},
          onSelectionChanged: (s) {
            store.language = s.first;
            L.lang = s.first;
            store.save();
          },
        ),
        const SizedBox(height: 16),
        _section(context, L.t('region_mode')),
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
          selected: {store.regionMode},
          onSelectionChanged: (v) {
            store.regionMode = v.first;
            store.save();
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            store.regionMode == RegionMode.domestic
                ? L.t('region_note_domestic')
                : L.t('region_note_overseas'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 16),
        const _CacheFolderSettings(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(L.t('auto_continue')),
          subtitle: Text(L.t('auto_continue_sub')),
          value: store.autoContinueFeatured,
          onChanged: (v) {
            store.autoContinueFeatured = v;
            store.save();
          },
        ),
        const SizedBox(height: 16),
        _section(context, L.t('account_sync')),
        const _AccountSyncSection(),
        const SizedBox(height: 16),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.upload_file_outlined),
          title: Text(L.t('opml_import')),
          onTap: () => _importOpml(context),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.download_outlined),
          title: Text(L.t('opml_export')),
          onTap: () => _exportOpml(context),
        ),
        const Divider(),
        const _SyncSettings(),
        const Divider(),
        const _AiSettings(),
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.system_update_outlined),
          title: Text(L.t('check_update')),
          subtitle: const Text('Earstash $appVersion'),
          onTap: () => Updater.checkManually(context),
        ),
        // Always-visible manual download link: update push can miss
        // (24h throttle / network), this never does.
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.open_in_browser_outlined),
          title: Text(L.t('update_page')),
          subtitle: const SelectableText(Updater.latestReleaseUrl),
          trailing: IconButton(
            icon: const Icon(Icons.copy_outlined),
            tooltip: L.t('update_copy_link'),
            onPressed: () => Updater.copyLatestReleaseUrl(context),
          ),
          onTap: () => Updater.openLatestRelease(context),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(L.t('about')),
          subtitle: const Text('Earstash $appVersion · lnjianlong.com'),
        ),
      ],
    );
  }

  Future<void> _importOpml(BuildContext context) async {
    final res = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['opml', 'xml'],
    );
    final path = res?.path;
    if (path == null) return;
    try {
      final entries = Opml.parse(await File(path).readAsString());
      var added = 0;
      for (final e in entries) {
        if (store.subscriptions.any((s) => s.feedUrl == e.feedUrl)) continue;
        store.subscriptions.add(
          Subscription(feedUrl: e.feedUrl, title: e.title),
        );
        added++;
      }
      await store.save();
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('OPML: +$added')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _exportOpml(BuildContext context) async {
    final path = await FilePicker.saveFile(
      dialogTitle: L.t('opml_export'),
      fileName: 'earstash-subscriptions.opml',
      bytes: Uint8List.fromList(utf8.encode(Opml.export(store.subscriptions))),
    );
    if (path != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$path')));
    }
  }
}

/// Offline cache in My Library: cached episodes play locally,
/// no network. Index lives in the cache folder itself.
class _OfflineCacheSection extends StatefulWidget {
  const _OfflineCacheSection();
  @override
  State<_OfflineCacheSection> createState() => _OfflineCacheSectionState();
}

class _OfflineCacheSectionState extends State<_OfflineCacheSection> {
  late Future<List<CachedTrack>> _future = offlineCache().list();

  void _reload() => setState(() => _future = offlineCache().list());

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _section(context, L.t('offline_cache'))),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: L.t('refresh'),
              onPressed: _reload,
            ),
          ],
        ),
        FutureBuilder<List<CachedTrack>>(
          future: _future,
          builder: (context, snap) {
            final items = snap.data ?? const <CachedTrack>[];
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(minHeight: 2),
              );
            }
            if (items.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  L.t('cache_empty'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              );
            }
            final tracks = [
              for (final item in items)
                Track(
                  id: item.track.id,
                  title: item.track.title,
                  subtitle: '${item.track.subtitle} · ${L.t('offline_cache')}',
                  uri: item.track.uri,
                  artwork: item.track.artwork,
                  source: item.track.source,
                  durationSec: item.track.durationSec,
                  sourceUrl: item.track.sourceUrl,
                ),
            ];
            return Column(
              children: [
                for (var i = 0; i < items.length; i++)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.download_done_outlined),
                    title: Text(
                      items[i].track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${items[i].track.subtitle} · ${formatCacheBytes(items[i].bytes)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: L.t('delete'),
                      onPressed: () async {
                        await offlineCache().remove(items[i]);
                        _reload();
                      },
                    ),
                    onTap: () => player.playTracks(tracks, i),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Cache folder picker: user-chosen folder (index inside it), or
/// the default app-documents folder. Changing folder does not
/// delete the old one; new caches land in the new folder.
class _CacheFolderSettings extends StatefulWidget {
  const _CacheFolderSettings();
  @override
  State<_CacheFolderSettings> createState() => _CacheFolderSettingsState();
}

class _CacheFolderSettingsState extends State<_CacheFolderSettings> {
  late Future<({int count, int bytes, String path})> _stats = offlineCache()
      .stats();

  void _reload() => setState(() => _stats = offlineCache().stats());

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _section(context, L.t('cache_folder')),
        FutureBuilder<({int count, int bytes, String path})>(
          future: _stats,
          builder: (context, snap) {
            final stats = snap.data;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(
                store.cacheDir == null || store.cacheDir!.isEmpty
                    ? L.t('cache_default')
                    : store.cacheDir!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                stats == null
                    ? '…'
                    : '${L.t('cache_stats').replaceAll('{n}', '${stats.count}').replaceAll('{size}', formatCacheBytes(stats.bytes))}\n${stats.path}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            );
          },
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.folder_open_outlined),
              label: Text(L.t('cache_choose')),
              onPressed: () async {
                final uri = await FilePicker.pickDirectory();
                if (uri == null || uri.scheme != 'file') return;
                store.cacheDir = uri.toFilePath();
                await store.save();
                _reload();
              },
            ),
            if (store.cacheDir != null && store.cacheDir!.isNotEmpty)
              TextButton(
                onPressed: () async {
                  store.cacheDir = null;
                  await store.save();
                  _reload();
                },
                child: Text(L.t('cache_reset')),
              ),
          ],
        ),
      ],
    );
  }
}

/// BYO-key AI subtitle settings. Key/endpoint stored locally only.
class _AiSettings extends StatefulWidget {
  const _AiSettings();
  @override
  State<_AiSettings> createState() => _AiSettingsState();
}

class _AiSettingsState extends State<_AiSettings> {
  AiProviderPreset? _preset;
  late final _endpoint = TextEditingController(text: store.ai.endpoint);
  late final _key = TextEditingController(text: store.ai.apiKey);
  late final _whisper = TextEditingController(text: store.ai.whisperModel);
  late final _chat = TextEditingController(text: store.ai.chatModel);
  bool _showKey = false;

  @override
  void dispose() {
    _endpoint.dispose();
    _key.dispose();
    _whisper.dispose();
    _chat.dispose();
    super.dispose();
  }

  Widget _fieldLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.labelSmall),
  );

  Future<void> _save() async {
    store.ai
      ..endpoint = _endpoint.text.trim()
      ..apiKey = _key.text.trim()
      ..whisperModel = _whisper.text.trim()
      ..chatModel = _chat.text.trim();
    await store.save();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L.t('save'))));
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.subtitles_outlined),
          title: Text(L.t('ai_settings')),
          subtitle: Text(
            store.ai.configured ? store.ai.base : L.t('ai_not_configured'),
          ),
        ),
        _fieldLabel(L.t('ai_free_presets')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in aiProviderPresets)
              ActionChip(
                label: Text(preset.name(L.isZh)),
                onPressed: () => setState(() {
                  preset.applyTo(store.ai);
                  _endpoint.text = store.ai.endpoint;
                  _whisper.text = store.ai.whisperModel;
                  _chat.text = store.ai.chatModel;
                  _preset = preset;
                }),
              ),
          ],
        ),
        if (_preset != null) ...[
          const SizedBox(height: 6),
          Text(
            _preset!.note(L.isZh),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          TextButton.icon(
            icon: const Icon(Icons.open_in_browser_outlined, size: 18),
            label: Text(L.t('ai_get_key')),
            onPressed: () => launchUrl(
              Uri.parse(_preset!.signupUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            L.t('ai_free_note'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        _fieldLabel(L.t('ai_endpoint')),
        TextField(controller: _endpoint, keyboardType: TextInputType.url),
        const SizedBox(height: 12),
        _fieldLabel(L.t('ai_key')),
        TextField(
          controller: _key,
          obscureText: !_showKey,
          decoration: InputDecoration(
            suffixIcon: IconButton(
              icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _fieldLabel(L.t('ai_whisper_model')),
                  TextField(controller: _whisper),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _fieldLabel(L.t('ai_chat_model')),
                  TextField(controller: _chat),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(L.t('ai_target_lang')),
            const SizedBox(width: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'zh', label: Text('中文')),
                ButtonSegment(value: 'en', label: Text('EN')),
                ButtonSegment(value: 'ja', label: Text('日本語')),
                ButtonSegment(value: 'ko', label: Text('한국어')),
              ],
              selected: {store.ai.targetLang},
              onSelectionChanged: (s) async {
                store.ai.targetLang = s.first;
                await store.save();
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            L.t('ai_cost'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        FilledButton.tonal(onPressed: _save, child: Text(L.t('save'))),
      ],
    );
  }
}

/// No-account phone-PC sync via copyable sync code (merge import).
class _SyncSettings extends StatelessWidget {
  const _SyncSettings();
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.sync_outlined),
          title: Text(L.t('sync')),
          subtitle: Text(L.t('sync_sub')),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.copy_outlined),
              label: Text(L.t('sync_export')),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: SyncBundle.encode(store)),
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(L.t('sync_copied'))));
                }
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.content_paste_outlined),
              label: Text(L.t('sync_import')),
              onPressed: () => _import(context),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _import(BuildContext context) async {
    final ctrl = TextEditingController();
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null && d!.text!.contains(SyncBundle.prefix)) {
      ctrl.text = d.text!;
    }
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L.t('sync_import')),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: InputDecoration(hintText: L.t('sync_hint')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(L.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(L.t('confirm')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final counts = SyncBundle.mergeInto(store, SyncBundle.decode(ctrl.text));
      await store.save();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${L.t('sync_done')}: +${counts['subscriptions']} ${L.t('subscriptions')} · +${counts['playlists']} ${L.t('playlists')} · +${counts['collections']} ${L.t('collection_queue')} · +${counts['progress']} ${L.t('continue')}',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }
}

/// Account sync, one card per platform: name + status, one
/// button (Log in when signed out, Sync when signed in),
/// long-press for re-login / clear flag. "Sync all" on top
/// runs every signed-in platform and reports a combined count.
/// Adding a platform = one entry in [_platforms].
class _AccountSyncSection extends StatefulWidget {
  const _AccountSyncSection();

  @override
  State<_AccountSyncSection> createState() => _AccountSyncSectionState();
}

class _SyncPlatform {
  const _SyncPlatform({
    required this.id,
    required this.icon,
    required this.nameKey,
    required this.descKey,
    required this.loggedIn,
    required this.login,
    required this.run,
    required this.logout,
  });
  final String id;
  final IconData icon;
  final String nameKey;
  final String descKey;
  final bool Function() loggedIn;
  final Future<bool> Function(BuildContext) login;
  final Future<String> Function() run; // returns summary
  final void Function() logout;
}

class _AccountSyncSectionState extends State<_AccountSyncSection> {
  final Set<String> _busy = {};

  List<_SyncPlatform> get _platforms => [
        _SyncPlatform(
          id: 'youtube',
          icon: Icons.play_circle_outline,
          nameKey: 'sync_yt_name',
          descKey: 'sync_yt_desc',
          loggedIn: () => store.ytLoginDone,
          login: _loginYouTube,
          run: () async => (await syncYouTube(store)).summary(),
          logout: () => store.setYtLoginDone(false),
        ),
        _SyncPlatform(
          id: 'bilibili',
          icon: Icons.tv_outlined,
          nameKey: 'sync_bili_name',
          descKey: 'sync_bili_desc',
          loggedIn: () => store.biliLoginDone,
          login: _loginBilibili,
          run: () async => (await syncBilibili(store)).summary(),
          logout: () => store.setBiliLoginDone(false),
        ),
        _SyncPlatform(
          id: 'xiaoyuzhou',
          icon: Icons.podcasts_outlined,
          nameKey: 'sync_xyz_name',
          descKey: 'sync_xyz_desc',
          loggedIn: () => store.xyzLoginDone,
          login: _loginXiaoyuzhou,
          run: () async => (await syncXiaoyuzhou(store)).summary(),
          logout: () => store.setXyzLoginDone(false),
        ),
      ];

  String _status(_SyncPlatform p) {
    if (!p.loggedIn()) {
      return '${L.t('sync_not_logged_in')} · ${L.t(p.descKey)}';
    }
    final ms = store.lastSyncMs[p.id] ?? 0;
    final summary = store.lastSyncSummary[p.id];
    if (ms == 0 || summary == null) return L.t('sync_logged_in_never');
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    final when =
        '${t.month}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
    return '${L.t('sync_last')} $when · $summary';
  }

  Future<void> _tap(_SyncPlatform p) async {
    if (_busy.isNotEmpty) return;
    if (!p.loggedIn()) {
      await p.login(context);
      if (mounted) setState(() {});
      return;
    }
    await _syncOne(p, report: true);
  }

  Future<String?> _syncOne(_SyncPlatform p,
      {required bool report}) async {
    setState(() => _busy.add(p.id));
    try {
      final summary = await p.run();
      store.recordSync(p.id, summary);
      if (report && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('${L.t(p.nameKey)} ${L.t('yt_sync_done')}$summary'),
          duration: const Duration(seconds: 8),
        ));
      }
      return summary;
    } catch (e) {
      // Flag says signed in but the WebView session is gone
      // (expired, or Done tapped without logging in): clear the
      // stale flag so the card offers Log in again instead of
      // looping on Sync -> NOT_SIGNED_IN forever.
      final expired = '$e'.contains('NOT_SIGNED_IN');
      if (expired) p.logout();
      if (report && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(expired
              ? '${L.t(p.nameKey)} ${L.t('sync_session_expired')}'
              : '${L.t(p.nameKey)} ${L.t('yt_sync_failed')}$e'),
          duration: const Duration(seconds: 8),
        ));
      }
      return null;
    } finally {
      if (mounted) setState(() => _busy.remove(p.id));
    }
  }

  Future<void> _syncAll() async {
    if (_busy.isNotEmpty) return;
    final ready = _platforms.where((p) => p.loggedIn()).toList();
    if (ready.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L.t('sync_all_none'))));
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(L.t('sync_all_running'))));
    final parts = <String>[];
    for (final p in ready) {
      final s = await _syncOne(p, report: false);
      parts.add('${L.t(p.nameKey)}: ${s ?? L.t('yt_sync_failed')}');
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${L.t('yt_sync_done')}${parts.join('；')}'),
      duration: const Duration(seconds: 10),
    ));
  }

  Future<void> _menu(_SyncPlatform p) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.login_outlined),
            title: Text(L.t('sync_relogin')),
            onTap: () => Navigator.pop(ctx, 'relogin'),
          ),
          if (p.loggedIn())
            ListTile(
              leading: const Icon(Icons.logout_outlined),
              title: Text(L.t('sync_logout')),
              onTap: () => Navigator.pop(ctx, 'logout'),
            ),
        ]),
      ),
    );
    if (!mounted) return;
    if (choice == 'relogin') {
      await p.login(context);
    } else if (choice == 'logout') {
      p.logout();
    }
    if (mounted) setState(() {});
  }

  Future<bool> _loginYouTube(BuildContext context) async {
    final ok = await YtLoginPage.show(context);
    if (!ok || !context.mounted) return false;
    store.setYtLoginDone(true);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(L.t('yt_login_saved'))));
    return true;
  }

  Future<bool> _loginBilibili(BuildContext context) async {
    final ok = await WebLoginPage.show(
      context,
      title: L.t('bili_login_title'),
      url: 'https://passport.bilibili.com/login',
      dialog: L.t('bili_login_dialog'),
      hint: L.t('bili_login_hint'),
    );
    if (!ok || !context.mounted) return false;
    store.setBiliLoginDone(true);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(L.t('login_saved'))));
    return true;
  }

  Future<bool> _loginXiaoyuzhou(BuildContext context) async {
    final ok = await WebLoginPage.show(
      context,
      title: L.t('xyz_login_title'),
      url: 'https://www.xiaoyuzhoufm.com/',
      dialog: L.t('xyz_login_dialog'),
      hint: L.t('xyz_login_hint'),
    );
    if (!ok || !context.mounted) return false;
    store.setXyzLoginDone(true);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(L.t('login_saved'))));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _busy.isEmpty ? _syncAll : null,
          icon: const Icon(Icons.sync),
          label: Text(
              '${L.t('sync_all')} · ${L.t('sync_all_sub')}'),
        ),
        const SizedBox(height: 8),
        for (final p in _platforms)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(p.icon),
              title: Text(L.t(p.nameKey)),
              subtitle: Text(_status(p)),
              trailing: _busy.contains(p.id)
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FilledButton.tonal(
                      onPressed:
                          _busy.isEmpty ? () => _tap(p) : null,
                      child: Text(p.loggedIn()
                          ? L.t('sync_btn_now')
                          : L.t('sync_btn_login')),
                    ),
              onTap: () => _tap(p),
              onLongPress: () => _menu(p),
            ),
          ),
      ],
    );
  }
}

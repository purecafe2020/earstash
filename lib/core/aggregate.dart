import 'hub.dart';
import 'link_resolver.dart';

/// One aggregate search box: the user types once and Earstash
/// decides whether it is a keyword, a public link, or an RSS feed.
/// Domestic/overseas is a manual logic switch (source priority),
/// never an IP guess: travel and proxies would misclassify people.
enum RegionMode { domestic, overseas }

RegionMode regionModeFrom(String? value, {required bool zh}) => switch (value) {
  'domestic' => RegionMode.domestic,
  'overseas' => RegionMode.overseas,
  _ => zh ? RegionMode.domestic : RegionMode.overseas,
};

enum AggregateSection { bilibili, podcast, openLibrary, youtube }

/// Result-section order for the single aggregate search.
/// Domestic: Bilibili first (fullest Chinese audio), then podcast
/// directories / open audiobooks, YouTube last. Overseas reverses
/// the video priority and keeps the full podcast stack near top.
List<AggregateSection> aggregateSectionOrder(RegionMode mode) => switch (mode) {
  RegionMode.domestic => const [
    AggregateSection.bilibili,
    AggregateSection.podcast,
    AggregateSection.openLibrary,
    AggregateSection.youtube,
  ],
  RegionMode.overseas => const [
    AggregateSection.youtube,
    AggregateSection.podcast,
    AggregateSection.openLibrary,
    AggregateSection.bilibili,
  ],
};

enum AggregateInputKind { keyword, link, feed, collectOnly, rejected }

class AggregateInput {
  const AggregateInput(this.kind, {this.url, this.platform, this.reason});
  final AggregateInputKind kind;
  final String? url;
  final HubPlatform? platform;

  /// Machine-readable rejection reason for audio-only filtering:
  /// novel | general_douyin | non_audio.
  final String? reason;
}

/// Classify the single-box input. Keywords search everywhere;
/// feeds subscribe; public audio links resolve; collect-only
/// platforms （番茄畅听/抖音精选/Spotify/云听/央视频） are collected
/// and opened officially; reading-only or general short-video
/// favorites are rejected because Earstash is listening-first.
AggregateInput classifyAggregateInput(
  String input, {
  HubPlatform? intendedPlatform,
}) {
  final text = input.trim();
  if (text.isEmpty) return const AggregateInput(AggregateInputKind.keyword);
  final url = LinkResolver.extractUrl(text);
  final hasBv = RegExp(r'BV[0-9A-Za-z]{10}').hasMatch(text);
  if (url == null && !hasBv) {
    // A bare domain/feed host is still a link, not a keyword.
    if (RegExp(r'^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(text)) {
      final asUrl = 'https://$text';
      return classifyAggregateInput(asUrl, intendedPlatform: intendedPlatform);
    }
    return const AggregateInput(AggregateInputKind.keyword);
  }
  final link = url ?? text;
  final decision = hubImportDecision(
    link,
    contextText: text,
    intendedPlatform: intendedPlatform,
  );
  if (!decision.accepted) {
    return AggregateInput(
      AggregateInputKind.rejected,
      url: link,
      platform: decision.platform,
      reason: decision.reason,
    );
  }
  if (LinkResolver.classify(link) == LinkKind.feed) {
    return AggregateInput(
      AggregateInputKind.feed,
      url: link,
      platform: decision.platform,
    );
  }
  if (!hubInAppPlayable(
    link,
    contextText: text,
    intendedPlatform: intendedPlatform,
  )) {
    return AggregateInput(
      AggregateInputKind.collectOnly,
      url: link,
      platform: decision.platform,
    );
  }
  return AggregateInput(
    AggregateInputKind.link,
    url: link,
    platform: decision.platform,
  );
}

/// Source chosen in the dropdown at the right end of the search
/// box. Default is [aggregate] (search everything, region order);
/// picking a source scopes the search so the user can see exactly
/// where results come from — no vague "想听" guessing.
enum SearchSource {
  aggregate,
  bilibili,
  xiaoyuzhou,
  ximalaya,
  yunting,
  fanqie,
  douyinJingxuan,
  youtube,
  spotify,
  applePodcasts,
  podcast,
  openLibrary,
}

/// Dropdown options per region logic. Domestic leads with the
/// Chinese audio platforms; overseas with the full stack.
///
/// Only sources with a DIRECT search route belong here (public
/// API / directory). Platforms searchable only indirectly via
/// DuckDuckGo-indexed official pages （云听/抖音精选/Spotify)
/// are NOT dropdown entries — hanging them there is useless
/// because 聚合 already includes their DuckDuckGo results (see
/// [aggregateWebSources]). 番茄畅听 likewise stays out: no
/// compliant public search route and DuckDuckGo barely indexes
/// its content pages. Hub paste-collect + official playback
/// remains for all of them. NOTE (2026-12-20): revisit and
/// re-add a removed source only when an official public
/// search/API appears (direct search), verified with real
/// queries first; apply the same rule to any future source in
/// either region.
List<SearchSource> searchSourceOptions(RegionMode mode) => switch (mode) {
  RegionMode.domestic => const [
    SearchSource.aggregate,
    SearchSource.bilibili,
    SearchSource.xiaoyuzhou,
    SearchSource.ximalaya,
  ],
  RegionMode.overseas => const [
    SearchSource.aggregate,
    SearchSource.youtube,
    SearchSource.applePodcasts,
    SearchSource.podcast,
    SearchSource.openLibrary,
  ],
};

/// Closed platforms folded into 聚合 search via DuckDuckGo
/// (official content pages only, collect + official playback,
/// never parsed). They get no dropdown entry of their own.
List<SearchSource> aggregateWebSources(RegionMode mode) => switch (mode) {
  RegionMode.domestic => const [
    SearchSource.yunting,
    SearchSource.douyinJingxuan,
  ],
  RegionMode.overseas => const [SearchSource.spotify],
};

SearchSource searchSourceFrom(String? value, RegionMode mode) {
  for (final s in searchSourceOptions(mode)) {
    if (s.name == value) return s;
  }
  return SearchSource.aggregate;
}

String searchSourceLabel(SearchSource source, {required bool zh}) =>
    switch (source) {
      SearchSource.aggregate => zh ? '聚合' : 'All',
      SearchSource.bilibili => zh ? 'B站' : 'Bilibili',
      SearchSource.xiaoyuzhou => '小宇宙',
      SearchSource.ximalaya => '喜马拉雅',
      SearchSource.yunting => '云听',
      SearchSource.fanqie => '番茄畅听',
      SearchSource.douyinJingxuan => '抖音精选',
      SearchSource.youtube => 'YouTube',
      SearchSource.spotify => 'Spotify',
      SearchSource.applePodcasts => 'Apple Podcasts',
      SearchSource.podcast => zh ? '播客目录' : 'Podcasts',
      SearchSource.openLibrary => zh ? '有声书库' : 'Audiobooks',
    };

/// In-app result section for a source; null for aggregate (all
/// sections) and for collect-only sources.
AggregateSection? searchSourceSection(SearchSource source) => switch (source) {
  SearchSource.bilibili => AggregateSection.bilibili,
  SearchSource.youtube => AggregateSection.youtube,
  SearchSource.xiaoyuzhou ||
  SearchSource.ximalaya ||
  SearchSource.applePodcasts ||
  SearchSource.podcast => AggregateSection.podcast,
  SearchSource.openLibrary => AggregateSection.openLibrary,
  _ => null,
};

/// Closed platforms with no compliant public search API
/// （云听/抖音精选/Spotify: signed/private APIs or
/// credential-gated catalogs only). Not dropdown sources;
/// their DuckDuckGo-indexed official pages are searched as
/// part of 聚合 (see [aggregateWebSources]), results collect
/// and open officially, never parsed, no official-search jump.
/// 番茄畅听 is intentionally absent even there (see
/// searchSourceOptions note): barely indexed, paste-collect
/// only until that changes.
bool searchSourceCollectOnly(SearchSource source) => switch (source) {
  SearchSource.yunting ||
  SearchSource.douyinJingxuan ||
  SearchSource.spotify => true,
  _ => false,
};

/// Hub platform a pasted link belongs to when this source is
/// selected, so e.g. a Douyin link pasted under 抖音精选 collects
/// as 精选 while the same link under 聚合 is rejected as general.
HubPlatform? searchSourceIntendedPlatform(SearchSource source) =>
    switch (source) {
      SearchSource.bilibili => HubPlatform.bilibili,
      SearchSource.xiaoyuzhou => HubPlatform.xiaoyuzhou,
      SearchSource.ximalaya => HubPlatform.ximalaya,
      SearchSource.yunting => HubPlatform.yunting,
      SearchSource.fanqie => HubPlatform.fanqie,
      SearchSource.douyinJingxuan => HubPlatform.douyinJingxuan,
      SearchSource.youtube => HubPlatform.youtube,
      SearchSource.spotify => HubPlatform.spotify,
      SearchSource.applePodcasts => HubPlatform.apple,
      _ => null,
    };

/// Podcast-directory rows are narrowed to the picked source by
/// feed host / directory name.
bool podcastResultMatchesSource(
  SearchSource source, {
  required String feedUrl,
  required String resultSource,
}) {
  final host = Uri.tryParse(feedUrl)?.host.toLowerCase() ?? '';
  return switch (source) {
    SearchSource.xiaoyuzhou =>
      host.contains('xyzfm') || host.contains('xiaoyuzhoufm'),
    SearchSource.ximalaya =>
      host.contains('ximalaya') || host.contains('xmcdn'),
    SearchSource.applePodcasts => resultSource == 'Apple Podcasts',
    _ => true,
  };
}

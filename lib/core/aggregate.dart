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

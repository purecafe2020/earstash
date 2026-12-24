import 'link_resolver.dart';

/// Aggregation hub platforms. Listening-first: only audio (or
/// screen-off-listenable long content) enters. Compliant routes
/// only: public RSS / OPML / public pages play in-app; 番茄畅听, 抖音精选 favorites, Spotify, 云听 and
/// 央视频 are collect + official jump (no parsing, no paywall/ad
/// bypass, no login). 番茄小说 (reading) and general 抖音
/// favorites (short video) are rejected, not collected.
enum HubPlatform {
  bilibili,
  xiaoyuzhou,
  youtube,
  spotify,
  apple,
  ximalaya,
  fanqie,
  douyinJingxuan,
  yunting,
  yangshipin,
  rss,
  other,
}

class HubPlatformInfo {
  const HubPlatformInfo(
    this.platform,
    this.name,
    this.routeZh,
    this.routeEn,
    this.officialUrl,
    this.inAppPlay,
  );
  final HubPlatform platform;
  final String name;
  final String routeZh;
  final String routeEn;
  final String officialUrl;
  final bool inAppPlay;
}

/// Only platforms that can really sync an account keep an
/// entry (2026-12-22 定调：能做的全做，不能做的先不出现，
/// 留着的都必须有用). Spotify needs a registered OAuth
/// client id that cannot be bundled, and Apple/喜马拉雅/
/// 云听/央视频/抖音精选/番茄畅听 have no account-sync
/// route — their cards are gone; public search and link
/// collect/jump for them still work via the search box and
/// aggregate sources, which are directly usable. YouTube
/// joined them 2026-12-24: Google blocks sign-in inside
/// embedded WebViews, so its login/sync entry was removed;
/// guest search, public-link parsing and collect stay.
const hubPlatforms = <HubPlatformInfo>[
  HubPlatformInfo(
    HubPlatform.bilibili,
    '哔哩哔哩 B站',
    '短信/密码登录同步收藏夹与关注UP，公开视频熄屏听',
    'SMS/password login syncs favorites & followings; public videos listen screen-off',
    'https://www.bilibili.com/',
    true,
  ),
  HubPlatformInfo(
    HubPlatform.xiaoyuzhou,
    '小宇宙',
    '手机号验证码登录同步订阅播客，公开单集原生播放',
    'Phone-code login syncs subscribed podcasts; public episodes play in-app',
    'https://www.xiaoyuzhoufm.com/',
    true,
  ),
];

/// Public demo for one-tap import: a real, verified public RSS
/// (故事FM). Tapping the demo button fills + imports this share
/// text so new users see the whole flow without hunting a link.
const hubDemoShareText =
    '故事FM｜用你的声音，讲述你的故事 https://feeds.storyfm.cn/storyfm.xml';
const hubDemoUrl = 'https://feeds.storyfm.cn/storyfm.xml';

bool _isDouyinHost(String host) =>
    host.contains('douyin.com') || host == 'v.douyin.com';

bool _mentionsJingxuan(String text, String url) =>
    text.contains('抖音精选') ||
    text.contains('精选') && _isDouyinHost(Uri.tryParse(url)?.host ?? '') ||
    url.toLowerCase().contains('jingxuan');

HubPlatform classifyHubUrl(
  String url, {
  String contextText = '',
  HubPlatform? intendedPlatform,
}) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.contains('bilibili.com') || host == 'b23.tv') {
    return HubPlatform.bilibili;
  }
  if (host.contains('xiaoyuzhoufm.com') || host.contains('xyzfm')) {
    return HubPlatform.xiaoyuzhou;
  }
  if (host.contains('youtube.com') || host == 'youtu.be') {
    return HubPlatform.youtube;
  }
  if (host.contains('spotify.com')) return HubPlatform.spotify;
  if (host.contains('podcasts.apple.com') ||
      host.contains('itunes.apple.com')) {
    return HubPlatform.apple;
  }
  if (host.contains('ximalaya.com') || host.contains('xmcdn.com')) {
    return HubPlatform.ximalaya;
  }
  if (host.contains('fanqie') || host.contains('fqnovel')) {
    return HubPlatform.fanqie;
  }
  if (_isDouyinHost(host)) {
    // Only 抖音精选 favorites belong in a listening app. A bare
    // Douyin link is general short-video unless the share text
    // or the card the user tapped says 精选.
    if (intendedPlatform == HubPlatform.douyinJingxuan ||
        _mentionsJingxuan(contextText, url)) {
      return HubPlatform.douyinJingxuan;
    }
    return HubPlatform.other;
  }
  if (host.contains('radio.cn') || host.contains('yunting')) {
    return HubPlatform.yunting;
  }
  if (host.contains('yangshipin.cn')) return HubPlatform.yangshipin;
  if (LinkResolver.classify(url) == LinkKind.feed) return HubPlatform.rss;
  return HubPlatform.other;
}

class HubImportDecision {
  const HubImportDecision(this.accepted, this.platform, [this.reason]);
  final bool accepted;
  final HubPlatform platform;

  /// novel | general_douyin | non_audio when rejected.
  final String? reason;
}

/// Audio-only gate for every import path (paste, card, search box).
/// Reading-only and general short-video favorites never enter the
/// collection, so every collected row is something you can hear.
HubImportDecision hubImportDecision(
  String url, {
  String contextText = '',
  HubPlatform? intendedPlatform,
}) {
  final platform = classifyHubUrl(
    url,
    contextText: contextText,
    intendedPlatform: intendedPlatform,
  );
  final text = contextText;
  final lowerUrl = url.toLowerCase();
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  // 番茄小说 is reading; 番茄畅听 is listening. A novel share
  // is rejected unless it clearly is the audiobook product or the
  // user explicitly collected through the 番茄畅听 card.
  if (platform == HubPlatform.fanqie &&
      intendedPlatform != HubPlatform.fanqie &&
      (text.contains('番茄小说') ||
          (text.contains('小说') &&
              !text.contains('听书') &&
              !text.contains('畅听') &&
              !text.contains('有声')))) {
    return HubImportDecision(false, platform, 'novel');
  }
  if (_isDouyinHost(host) && platform != HubPlatform.douyinJingxuan) {
    return HubImportDecision(false, platform, 'general_douyin');
  }
  // Direct non-audio files / reading sites are not listening.
  if (RegExp(r'\.(txt|epub|pdf|jpg|jpeg|png|gif|webp)(\?|$)')
          .hasMatch(lowerUrl) ||
      host.contains('qidian') ||
      host.contains('jjwxc')) {
    return HubImportDecision(false, platform, 'non_audio');
  }
  return HubImportDecision(true, platform);
}

/// True when the collected link can resolve/play inside Earstash.
bool hubInAppPlayable(
  String url, {
  String contextText = '',
  HubPlatform? intendedPlatform,
}) {
  final p = classifyHubUrl(
    url,
    contextText: contextText,
    intendedPlatform: intendedPlatform,
  );
  if (p == HubPlatform.spotify ||
      p == HubPlatform.fanqie ||
      p == HubPlatform.douyinJingxuan ||
      p == HubPlatform.yunting ||
      p == HubPlatform.yangshipin) {
    return false;
  }
  // UP space / favlist pages are not playable links themselves;
  // synced videos live in playlists as lazy tracks.
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host == 'space.bilibili.com') return false;
  final k = LinkResolver.classify(url);
  return k != LinkKind.closed && k != LinkKind.unsupported;
}

String hubPlatformDisplayName(HubPlatform platform) {
  for (final info in hubPlatforms) {
    if (info.platform == platform) return info.name;
  }
  return switch (platform) {
    HubPlatform.youtube => 'YouTube',
    HubPlatform.spotify => 'Spotify',
    HubPlatform.apple => 'Apple Podcast',
    HubPlatform.ximalaya => '喜马拉雅',
    HubPlatform.fanqie => '番茄畅听',
    HubPlatform.douyinJingxuan => '抖音精选',
    HubPlatform.yunting => '云听',
    HubPlatform.yangshipin => '央视频',
    HubPlatform.rss => 'RSS',
    _ => '其他',
  };
}

class CollectionItem {
  final String id;
  final String title;
  final String url;
  final HubPlatform platform;
  final DateTime addedAt;
  const CollectionItem({
    required this.id,
    required this.title,
    required this.url,
    required this.platform,
    required this.addedAt,
  });
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'platform': platform.name,
    'addedAt': addedAt.toIso8601String(),
  };
  factory CollectionItem.fromJson(Map<String, dynamic> j) => CollectionItem(
    id: j['id'] as String,
    title: (j['title'] as String?) ?? '',
    url: j['url'] as String,
    platform: HubPlatform.values.firstWhere(
      (e) => e.name == j['platform'],
      orElse: () => HubPlatform.other,
    ),
    addedAt: DateTime.tryParse(j['addedAt'] as String? ?? '') ?? DateTime.now(),
  );
}

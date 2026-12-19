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

const hubPlatforms = <HubPlatformInfo>[
  HubPlatformInfo(
    HubPlatform.bilibili,
    '哔哩哔哩 B站',
    '中文内容最全：发现页分类搜有声小说，复制公开视频链接回来熄屏听',
    'Fullest Chinese audio: search categories, paste public links to listen',
    'https://search.bilibili.com/all?keyword=%E6%9C%89%E5%A3%B0%E5%B0%8F%E8%AF%B4',
    true,
  ),
  HubPlatformInfo(
    HubPlatform.xiaoyuzhou,
    '小宇宙',
    '公开单集/RSS 原生播放，OPML 导入订阅',
    'Public episodes/RSS play in-app; OPML import',
    'https://www.xiaoyuzhoufm.com/',
    true,
  ),
  HubPlatformInfo(
    HubPlatform.youtube,
    'YouTube',
    '英文内容最全：发现页分类搜 audiobook，复制公开链接回来熄屏听',
    'Public video links, screen-off listening',
    'https://www.youtube.com/',
    true,
  ),
  HubPlatformInfo(
    HubPlatform.spotify,
    'Spotify',
    '收藏链接，官方 App 打开（不解析）',
    'Collect links, open in official app',
    'https://open.spotify.com/',
    false,
  ),
  HubPlatformInfo(
    HubPlatform.apple,
    'Apple Podcast',
    '公开目录搜索 + RSS 订阅播放',
    'Public catalog search + RSS playback',
    'https://podcasts.apple.com/',
    true,
  ),
  HubPlatformInfo(
    HubPlatform.ximalaya,
    '喜马拉雅',
    '公开 RSS/免费单集播放；专辑付费走官方',
    'Public RSS/free episodes; paid via official',
    'https://www.ximalaya.com/',
    true,
  ),
  HubPlatformInfo(
    HubPlatform.yunting,
    '云听',
    '收藏链接，官方打开（无公开 RSS/API，不解析直播流）',
    'Collect links, open officially (no public RSS/API)',
    'https://www.radio.cn/',
    false,
  ),
  HubPlatformInfo(
    HubPlatform.yangshipin,
    '央视频',
    '收藏链接，官方打开（无公开 RSS/API，不解析视频）',
    'Collect links, open officially (no public RSS/API)',
    'https://www.yangshipin.cn/',
    false,
  ),
  HubPlatformInfo(
    HubPlatform.douyinJingxuan,
    '抖音精选',
    '只导入抖音精选收藏（长内容熄屏听）；普通抖音收藏不导入，官方打开',
    'Douyin Jingxuan favorites only; open officially',
    'https://www.douyin.com/',
    false,
  ),
  HubPlatformInfo(
    HubPlatform.fanqie,
    '番茄畅听',
    '番茄畅听收藏，官方 App 打开（不解析、不绕广告）',
    'Fanqie audiobooks, open in official app',
    'https://fanqienovel.com/',
    false,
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
  final k = LinkResolver.classify(url);
  return k != LinkKind.closed && k != LinkKind.unsupported;
}

String hubPlatformDisplayName(HubPlatform platform) {
  for (final info in hubPlatforms) {
    if (info.platform == platform) return info.name;
  }
  return switch (platform) {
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

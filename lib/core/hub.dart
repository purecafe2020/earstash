import 'link_resolver.dart';

/// Aggregation hub platforms. Compliant routes only: public RSS /
/// OPML / public pages play in-app; Spotify & 番茄 are collect +
/// official jump (no parsing, no paywall/ad bypass, no login).
enum HubPlatform {
  bilibili,
  xiaoyuzhou,
  youtube,
  spotify,
  apple,
  ximalaya,
  fanqie,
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
    HubPlatform.fanqie,
    '番茄',
    '收藏链接，官方 App 打开（不绕广告）',
    'Collect links, open in official app',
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

HubPlatform classifyHubUrl(String url) {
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
  if (host.contains('radio.cn') || host.contains('yunting')) {
    return HubPlatform.yunting;
  }
  if (host.contains('yangshipin.cn')) return HubPlatform.yangshipin;
  if (LinkResolver.classify(url) == LinkKind.feed) return HubPlatform.rss;
  return HubPlatform.other;
}

/// True when the collected link can resolve/play inside Earstash.
bool hubInAppPlayable(String url) {
  final p = classifyHubUrl(url);
  if (p == HubPlatform.spotify ||
      p == HubPlatform.fanqie ||
      p == HubPlatform.yunting ||
      p == HubPlatform.yangshipin) {
    return false;
  }
  final k = LinkResolver.classify(url);
  return k != LinkKind.closed && k != LinkKind.unsupported;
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

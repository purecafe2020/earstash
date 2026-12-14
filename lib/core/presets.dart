/// Curated common podcast feeds, one-tap subscribe.
/// Every URL was verified live (HTTP 200 + RSS XML) on 2026-12-14.
/// Xiaoyuzhou shows have no stable public directory feed URL we can
/// hardcode per-show; users paste their Xiaoyuzhou RSS/share link in
/// the box above — open feeds subscribe the same way.
class PresetFeed {
  const PresetFeed({
    required this.title,
    required this.feedUrl,
    required this.lang, // zh | en
    required this.categoryZh,
    required this.categoryEn,
  });
  final String title;
  final String feedUrl;
  final String lang;
  final String categoryZh;
  final String categoryEn;
  String category(bool zh) => zh ? categoryZh : categoryEn;
}

const presetFeeds = <PresetFeed>[
  PresetFeed(
    title: '晚点聊 LateTalk',
    feedUrl: 'https://feeds.fireside.fm/latetalk/rss',
    lang: 'zh',
    categoryZh: '科技 · 商业',
    categoryEn: 'Tech · Business',
  ),
  PresetFeed(
    title: 'The Daily',
    feedUrl: 'https://rss.art19.com/the-daily',
    lang: 'en',
    categoryZh: '新闻',
    categoryEn: 'News',
  ),
  PresetFeed(
    title: 'Up First (NPR)',
    feedUrl: 'https://feeds.npr.org/510318/podcast.xml',
    lang: 'en',
    categoryZh: '新闻',
    categoryEn: 'News',
  ),
  PresetFeed(
    title: 'The Vergecast',
    feedUrl: 'https://feeds.megaphone.fm/vergecast',
    lang: 'en',
    categoryZh: '科技',
    categoryEn: 'Tech',
  ),
  PresetFeed(
    title: 'Huberman Lab',
    feedUrl: 'https://feeds.megaphone.fm/hubermanlab',
    lang: 'en',
    categoryZh: '健康 · 科学',
    categoryEn: 'Health · Science',
  ),
  PresetFeed(
    title: 'The Ezra Klein Show',
    feedUrl: 'https://feeds.simplecast.com/82FI35Px',
    lang: 'en',
    categoryZh: '访谈 · 社会',
    categoryEn: 'Interview · Society',
  ),
  PresetFeed(
    title: "Conan O'Brien Needs A Friend",
    feedUrl: 'https://feeds.simplecast.com/dHoohVNH',
    lang: 'en',
    categoryZh: '喜剧 · 访谈',
    categoryEn: 'Comedy · Interview',
  ),
  PresetFeed(
    title: 'Learning English Grammar (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02pc9wq.rss',
    lang: 'en',
    categoryZh: '英语学习',
    categoryEn: 'English learning',
  ),
];

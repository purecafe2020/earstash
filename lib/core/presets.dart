/// Curated catalog: excellent public podcast RSS feeds, zh + en.
///
/// Earstash is a free aggregation platform: we recommend, the user
/// picks and builds their own playlist. Every feed URL below was
/// verified live on 2026-12-16 (HTTP 200 + RSS XML + audio
/// enclosures) before inclusion; feeds that failed verification
/// (dead slugs, egress-blocked hosts, closed-platform album feeds)
/// were deliberately left out — users can still paste any open RSS
/// URL themselves (e.g. a Xiaoyuzhou feed link).
class PresetFeed {
  const PresetFeed({
    required this.title,
    required this.feedUrl,
    required this.lang, // zh | en
    required this.categoryKey,
    required this.descZh,
    required this.descEn,
  });
  final String title;
  final String feedUrl;
  final String lang;
  final String categoryKey;
  final String descZh;
  final String descEn;

  String category(bool zh) {
    final c = catalogCategories[categoryKey];
    if (c == null) return categoryKey;
    return zh ? c.$1 : c.$2;
  }

  String desc(bool zh) => zh ? descZh : descEn;
}

/// categoryKey -> (zh label, en label)
const catalogCategories = <String, (String, String)>{
  'news': ('新闻', 'News'),
  'tech': ('科技', 'Tech'),
  'business': ('商业财经', 'Business'),
  'interview': ('访谈社会', 'Interview & Society'),
  'culture': ('历史文化', 'History & Culture'),
  'story': ('故事', 'Stories'),
  'comedy': ('喜剧', 'Comedy'),
  'health': ('健康科学', 'Health & Science'),
  'game': ('游戏', 'Games'),
  'learning': ('英语学习', 'English learning'),
};

/// Pure catalog filter (unit-tested): language, category, free text.
List<PresetFeed> filterCatalog({
  String? lang,
  String? categoryKey,
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  return presetFeeds.where((p) {
    if (lang != null && p.lang != lang) return false;
    if (categoryKey != null && p.categoryKey != categoryKey) return false;
    if (q.isNotEmpty &&
        !p.title.toLowerCase().contains(q) &&
        !p.descZh.contains(q) &&
        !p.descEn.toLowerCase().contains(q) &&
        !p.category(true).contains(q) &&
        !p.category(false).toLowerCase().contains(q)) {
      return false;
    }
    return true;
  }).toList();
}

/// Home recommendations: the user's language first (zh UI sees the
/// 13 zh feeds before en, and vice versa), catalog order preserved.
List<PresetFeed> homeRecommendations(String preferredLang) => [
      ...presetFeeds.where((p) => p.lang == preferredLang),
      ...presetFeeds.where((p) => p.lang != preferredLang),
    ];

/// Catalog grouped by category for the home rails, in
/// [catalogCategories] order, preferred language first per rail.
Map<String, List<PresetFeed>> catalogByCategory(String preferredLang) {
  final out = <String, List<PresetFeed>>{};
  for (final key in catalogCategories.keys) {
    final items = presetFeeds.where((p) => p.categoryKey == key).toList()
      ..sort((a, b) {
        int rank(PresetFeed p) => p.lang == preferredLang ? 0 : 1;
        return rank(a).compareTo(rank(b));
      });
    if (items.isNotEmpty) out[key] = items;
  }
  return out;
}

const presetFeeds = <PresetFeed>[
  PresetFeed(
    title: '晚点聊 LateTalk',
    feedUrl: 'https://feeds.fireside.fm/latetalk/rss',
    lang: 'zh',
    categoryKey: 'tech',
    descZh: '晚点团队的科技与商业深度访谈',
    descEn: 'Tech & business interviews from LatePost',
  ),
  PresetFeed(
    title: '硅谷101',
    feedUrl: 'https://feeds.fireside.fm/sv101/rss',
    lang: 'zh',
    categoryKey: 'tech',
    descZh: '硅谷科技、创业与投资一线观察',
    descEn: 'Silicon Valley tech and startups, up close',
  ),
  PresetFeed(
    title: 'What\'s Next｜科技早知道',
    feedUrl: 'https://feeds.fireside.fm/guiguzaozhidao/rss',
    lang: 'zh',
    categoryKey: 'tech',
    descZh: '声动活泼出品，科技行业深度报道',
    descEn: 'In-depth tech industry reporting',
  ),
  PresetFeed(
    title: '声东击西',
    feedUrl: 'https://feeds.fireside.fm/shengdongjixi/rss',
    lang: 'zh',
    categoryKey: 'interview',
    descZh: '国际新闻与社会议题的对谈',
    descEn: 'Conversations on world news and society',
  ),
  PresetFeed(
    title: '史蒂夫说',
    feedUrl: 'https://feeds.fireside.fm/steve/rss',
    lang: 'zh',
    categoryKey: 'interview',
    descZh: '心理咨询师 Steve 的成长与关系对谈',
    descEn: 'Psychology, growth and relationships',
  ),
  PresetFeed(
    title: '故事FM',
    feedUrl: 'https://feeds.storyfm.cn/storyfm.xml',
    lang: 'zh',
    categoryKey: 'story',
    descZh: '用你的声音，讲述你的故事',
    descEn: 'Real people telling their own stories',
  ),
  PresetFeed(
    title: '文化有限',
    feedUrl: 'https://s1.proxy.wavpub.com/weknownothing.xml',
    lang: 'zh',
    categoryKey: 'culture',
    descZh: '三位主播一起读一本书、聊一本书',
    descEn: 'Three hosts read and discuss one book',
  ),
  PresetFeed(
    title: '谐星聊天会',
    feedUrl: 'https://feeds.danlirencomedy.com/xxlth.xml',
    lang: 'zh',
    categoryKey: 'comedy',
    descZh: '单立人喜剧的聊天式脱口秀播客',
    descEn: 'Comedy chat show from Danliren',
  ),
  PresetFeed(
    title: '半拿铁｜商业沉浮录',
    feedUrl: 'https://proxy.wavpub.com/caffebreve.xml',
    lang: 'zh',
    categoryKey: 'business',
    descZh: '一杯咖啡的时间，讲透一家公司的沉浮',
    descEn: 'One company saga per coffee',
  ),
  PresetFeed(
    title: '机核游戏频道',
    feedUrl: 'https://alioss.gcores.com/feeds/apple_podcast_v1.xml',
    lang: 'zh',
    categoryKey: 'game',
    descZh: '机核网的游戏文化与电台节目',
    descEn: 'Games culture radio from GCORES',
  ),
  PresetFeed(
    title: '博物志',
    feedUrl: 'https://bowuzhi.typlog.io/feed/audio.xml',
    lang: 'zh',
    categoryKey: 'culture',
    descZh: '自然、博物与科学史的趣味讲述',
    descEn: 'Natural history and science stories',
  ),
  PresetFeed(
    title: '潘吉Jenny告诉你',
    feedUrl: 'https://media.pjjenny.com/rss.xml',
    lang: 'zh',
    categoryKey: 'learning',
    descZh: '学英语、聊美国，中英双语轻松听',
    descEn: 'Learn English, talk about America',
  ),
  PresetFeed(
    title: '听故事学英文',
    feedUrl: 'https://feed.firstory.me/rss/user/ckmhws7ybbkfv0822cjr5wbb4',
    lang: 'zh',
    categoryKey: 'learning',
    descZh: '用英文故事练听力，附中文讲解',
    descEn: 'English stories with Chinese explanations',
  ),
  PresetFeed(
    title: 'The Daily',
    feedUrl: 'https://rss.art19.com/the-daily',
    lang: 'en',
    categoryKey: 'news',
    descZh: '纽约时报每日新闻深度报道',
    descEn: 'The New York Times daily news show',
  ),
  PresetFeed(
    title: 'Up First (NPR)',
    feedUrl: 'https://feeds.npr.org/510318/podcast.xml',
    lang: 'en',
    categoryKey: 'news',
    descZh: 'NPR 清晨新闻速览',
    descEn: 'NPR morning news briefing',
  ),
  PresetFeed(
    title: 'Global News Podcast (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02nq0gn.rss',
    lang: 'en',
    categoryKey: 'news',
    descZh: 'BBC 世界新闻播客',
    descEn: 'BBC world news, twice daily',
  ),
  PresetFeed(
    title: 'The Vergecast',
    feedUrl: 'https://feeds.megaphone.fm/vergecast',
    lang: 'en',
    categoryKey: 'tech',
    descZh: 'The Verge 的科技周谈',
    descEn: 'The Verge flagship tech podcast',
  ),
  PresetFeed(
    title: 'Darknet Diaries',
    feedUrl: 'https://feeds.megaphone.fm/darknetdiaries',
    lang: 'en',
    categoryKey: 'tech',
    descZh: '黑客与网络安全的真实故事',
    descEn: 'True stories from the dark side of the internet',
  ),
  PresetFeed(
    title: 'Acquired',
    feedUrl: 'https://feeds.transistor.fm/acquired',
    lang: 'en',
    categoryKey: 'business',
    descZh: '伟大公司如何被建立的长篇拆解',
    descEn: 'How great companies were built',
  ),
  PresetFeed(
    title: 'Planet Money (NPR)',
    feedUrl: 'https://feeds.npr.org/510289/podcast.xml',
    lang: 'en',
    categoryKey: 'business',
    descZh: '用故事讲清经济是怎么运转的',
    descEn: 'The economy, explained with stories',
  ),
  PresetFeed(
    title: 'How I Built This (NPR)',
    feedUrl: 'https://feeds.npr.org/510313/podcast.xml',
    lang: 'en',
    categoryKey: 'business',
    descZh: '创始人亲述品牌从 0 到 1',
    descEn: 'Founders on building their brands',
  ),
  PresetFeed(
    title: 'Freakonomics Radio',
    feedUrl: 'https://feeds.simplecast.com/Y8lFbOT4',
    lang: 'en',
    categoryKey: 'business',
    descZh: '经济学视角看隐藏的一面',
    descEn: 'The hidden side of everything',
  ),
  PresetFeed(
    title: 'Huberman Lab',
    feedUrl: 'https://feeds.megaphone.fm/hubermanlab',
    lang: 'en',
    categoryKey: 'health',
    descZh: '神经科学与健康习惯的硬核长谈',
    descEn: 'Neuroscience and health protocols',
  ),
  PresetFeed(
    title: 'Hidden Brain',
    feedUrl: 'https://feeds.npr.org/510308/podcast.xml',
    lang: 'en',
    categoryKey: 'health',
    descZh: '心理学与行为科学的故事',
    descEn: 'Psychology and behavioral science',
  ),
  PresetFeed(
    title: 'Radiolab',
    feedUrl: 'https://feeds.feedburner.com/radiolab',
    lang: 'en',
    categoryKey: 'health',
    descZh: '科学叙事的标杆之作',
    descEn: 'Science storytelling at its best',
  ),
  PresetFeed(
    title: 'The Ezra Klein Show',
    feedUrl: 'https://feeds.simplecast.com/82FI35Px',
    lang: 'en',
    categoryKey: 'interview',
    descZh: '政治、文化与思想的深度访谈',
    descEn: 'Deep interviews on politics and ideas',
  ),
  PresetFeed(
    title: 'Lex Fridman Podcast',
    feedUrl: 'https://lexfridman.com/feed/podcast/',
    lang: 'en',
    categoryKey: 'interview',
    descZh: '与科学家、工程师的超长对谈',
    descEn: 'Long-form talks with scientists and engineers',
  ),
  PresetFeed(
    title: 'Conan O\'Brien Needs A Friend',
    feedUrl: 'https://feeds.simplecast.com/dHoohVNH',
    lang: 'en',
    categoryKey: 'comedy',
    descZh: 'Conan 与朋友们的爆笑聊天',
    descEn: 'Conan chats with funny friends',
  ),
  PresetFeed(
    title: '99% Invisible',
    feedUrl: 'https://feeds.simplecast.com/BqbsxVfO',
    lang: 'en',
    categoryKey: 'culture',
    descZh: '设计与建筑背后看不见的故事',
    descEn: 'The unnoticed architecture of everything',
  ),
  PresetFeed(
    title: 'Dan Carlin\'s Hardcore History',
    feedUrl: 'https://feeds.feedburner.com/dancarlin/history?format=xml',
    lang: 'en',
    categoryKey: 'culture',
    descZh: '史诗级历史长篇叙事',
    descEn: 'Epic long-form history',
  ),
  PresetFeed(
    title: 'TED Talks Daily',
    feedUrl: 'https://feeds.feedburner.com/TEDTalks_audio',
    lang: 'en',
    categoryKey: 'culture',
    descZh: '每日一场 TED 演讲音频版',
    descEn: 'A TED Talk every day, audio only',
  ),
  PresetFeed(
    title: 'Learning English Grammar (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02pc9wq.rss',
    lang: 'en',
    categoryKey: 'learning',
    descZh: 'BBC 英语语法小课堂',
    descEn: 'BBC grammar lessons in short episodes',
  ),
  PresetFeed(
    title: 'Learning English Conversations (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02pc9zn.rss',
    lang: 'en',
    categoryKey: 'learning',
    descZh: 'BBC 六分钟英语对话',
    descEn: 'Six-minute English conversations',
  ),
  PresetFeed(
    title: 'All Ears English',
    feedUrl: 'https://feeds.megaphone.fm/allearsenglish',
    lang: 'en',
    categoryKey: 'learning',
    descZh: '美式英语口语与文化',
    descEn: 'American English and culture',
  ),
];

/// Curated catalog: excellent public podcast RSS feeds, zh + en.
///
/// Earstash is a free aggregation platform: we recommend, the user
/// picks and builds their own playlist. Every feed URL below was
/// verified live on 2026-12-16/18 (first enclosure Range-probed 206) (HTTP 200 + RSS XML + audio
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
    this.artworkUrl,
  });
  final String title;
  final String feedUrl;
  final String lang;
  final String categoryKey;
  final String descZh;
  final String descEn;
  final String? artworkUrl; // real RSS itunes:image logo, verified 2026-12-16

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

/// Home chip filter: null = ALL feeds (50), 'zh'/'en' = language,
/// otherwise a categoryKey. All must never show fewer than a
/// language subset (regression: all was capped at 12 < zh 13).
List<PresetFeed> homeFilteredRecommendations(
    String preferredLang, String? filter) {
  final all = homeRecommendations(preferredLang);
  if (filter == null) return all;
  if (filter == 'zh' || filter == 'en') {
    return all.where((p) => p.lang == filter).toList();
  }
  return all.where((p) => p.categoryKey == filter).toList();
}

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
    artworkUrl: 'https://cdn.fireside.fm/file/fireside-images-2024/podcasts/images/1/19a49f52-28ee-4e25-b8e9-4f0ee70917e0/cover.jpg?v=7',
    lang: 'zh',
    categoryKey: 'tech',
    descZh: '晚点团队的科技与商业深度访谈',
    descEn: 'Tech & business interviews from LatePost',
  ),
  PresetFeed(
    title: '硅谷101',
    feedUrl: 'https://feeds.fireside.fm/sv101/rss',
    artworkUrl: 'https://cdn.fireside.fm/file/fireside-images-2024/podcasts/images/f/f0f20376-8faf-4940-b920-84af6c734e2d/cover.jpg?v=6',
    lang: 'zh',
    categoryKey: 'tech',
    descZh: '硅谷科技、创业与投资一线观察',
    descEn: 'Silicon Valley tech and startups, up close',
  ),
  PresetFeed(
    title: 'What\'s Next｜科技早知道',
    feedUrl: 'https://feeds.fireside.fm/guiguzaozhidao/rss',
    artworkUrl: 'https://cdn.fireside.fm/file/fireside-images-2024/podcasts/images/4/4931937e-0184-4c61-a658-6b03c254754d/cover.jpg?v=10',
    lang: 'zh',
    categoryKey: 'tech',
    descZh: '声动活泼出品，科技行业深度报道',
    descEn: 'In-depth tech industry reporting',
  ),
  PresetFeed(
    title: '声东击西',
    feedUrl: 'https://feeds.fireside.fm/shengdongjixi/rss',
    artworkUrl: 'https://cdn.fireside.fm/file/fireside-images-2024/podcasts/images/8/8dd8a56f-9636-415a-8c00-f9ca6778e511/cover.jpg?v=4',
    lang: 'zh',
    categoryKey: 'interview',
    descZh: '国际新闻与社会议题的对谈',
    descEn: 'Conversations on world news and society',
  ),
  PresetFeed(
    title: '史蒂夫说',
    feedUrl: 'https://feeds.fireside.fm/steve/rss',
    artworkUrl: 'https://cdn.fireside.fm/file/fireside-images-2024/podcasts/images/b/b25803c6-0112-476c-9dbf-3e0f961a0e9d/cover.jpg?v=2',
    lang: 'zh',
    categoryKey: 'interview',
    descZh: '心理咨询师 Steve 的成长与关系对谈',
    descEn: 'Psychology, growth and relationships',
  ),
  PresetFeed(
    title: '故事FM',
    feedUrl: 'https://feeds.storyfm.cn/storyfm.xml',
    artworkUrl: 'https://media-one.wavpub.com/covers/1ebcbf5d-9dd2-4b69-b681-b54c22541cf2/977035cf6ab63b6e.png',
    lang: 'zh',
    categoryKey: 'story',
    descZh: '用你的声音，讲述你的故事',
    descEn: 'Real people telling their own stories',
  ),
  PresetFeed(
    title: '文化有限',
    feedUrl: 'https://s1.proxy.wavpub.com/weknownothing.xml',
    artworkUrl: 'https://fdfs.xmcdn.com/group86/M09/93/15/wKg5Jl7oVC7jwzOyAAKPBjf4fAA078.jpg',
    lang: 'zh',
    categoryKey: 'culture',
    descZh: '三位主播一起读一本书、聊一本书',
    descEn: 'Three hosts read and discuss one book',
  ),
  PresetFeed(
    title: '谐星聊天会',
    feedUrl: 'https://feeds.danlirencomedy.com/xxlth.xml',
    artworkUrl: 'https://media-one.wavpub.com/covers/be42b6bc-6b73-4e8f-b3b7-e1bacf3c4f3f/a6047b5e4b7a1357.jpg',
    lang: 'zh',
    categoryKey: 'comedy',
    descZh: '单立人喜剧的聊天式脱口秀播客',
    descEn: 'Comedy chat show from Danliren',
  ),
  PresetFeed(
    title: '半拿铁｜商业沉浮录',
    feedUrl: 'https://proxy.wavpub.com/caffebreve.xml',
    artworkUrl: 'https://fdfs.xmcdn.com/storages/ac27-audiofreehighqps/71/C8/GMCoOSIHcO5qAAE-OQHg-X-n.jpeg',
    lang: 'zh',
    categoryKey: 'business',
    descZh: '一杯咖啡的时间，讲透一家公司的沉浮',
    descEn: 'One company saga per coffee',
  ),
  PresetFeed(
    title: '机核游戏频道',
    feedUrl: 'https://alioss.gcores.com/feeds/apple_podcast_v1.xml',
    artworkUrl: 'https://alioss.gcores.com/download/podcast/gadio.png?v=1',
    lang: 'zh',
    categoryKey: 'game',
    descZh: '机核网的游戏文化与电台节目',
    descEn: 'Games culture radio from GCORES',
  ),
  PresetFeed(
    title: '博物志',
    feedUrl: 'https://bowuzhi.typlog.io/feed/audio.xml',
    artworkUrl: 'https://i.typlog.com/bowuzhi/8265386531_995896.png?x-oss-process=style/sl',
    lang: 'zh',
    categoryKey: 'culture',
    descZh: '自然、博物与科学史的趣味讲述',
    descEn: 'Natural history and science stories',
  ),
  PresetFeed(
    title: '潘吉Jenny告诉你',
    feedUrl: 'https://media.pjjenny.com/rss.xml',
    artworkUrl: 'https://media.pjjenny.com/img/cover_3000_v2.jpg',
    lang: 'zh',
    categoryKey: 'learning',
    descZh: '学英语、聊美国，中英双语轻松听',
    descEn: 'Learn English, talk about America',
  ),
  PresetFeed(
    title: '听故事学英文',
    feedUrl: 'https://feed.firstory.me/rss/user/ckmhws7ybbkfv0822cjr5wbb4',
    artworkUrl: 'https://image.firstory-cdn.me/Avatar/ckmhws7ybbkfv0822cjr5wbb4/1779209717079.jpg',
    lang: 'zh',
    categoryKey: 'learning',
    descZh: '用英文故事练听力，附中文讲解',
    descEn: 'English stories with Chinese explanations',
  ),
  PresetFeed(
    title: 'The Daily',
    feedUrl: 'https://rss.art19.com/the-daily',
    artworkUrl: 'https://image.simplecastcdn.com/images/7f2f4c05-9c2f-4deb-82b7-b538062bc22d/73549bf1-94b3-40ff-8aeb-b4054848ec1b/3000x3000/the-daily-album-art-original.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'news',
    descZh: '纽约时报每日新闻深度报道',
    descEn: 'The New York Times daily news show',
  ),
  PresetFeed(
    title: 'Up First (NPR)',
    feedUrl: 'https://feeds.npr.org/510318/podcast.xml',
    artworkUrl: 'https://npr.brightspotcdn.com/dims3/default/strip/false/crop/3000x3000+0+0/resize/1400/quality/66/format/jpg/?url=http%3A%2F%2Fnpr-brightspot.s3.amazonaws.com%2Fe0%2F7a%2Ffe9d16a44fbf9dd2d9932ffe799b%2F510318.png',
    lang: 'en',
    categoryKey: 'news',
    descZh: 'NPR 清晨新闻速览',
    descEn: 'NPR morning news briefing',
  ),
  PresetFeed(
    title: 'Global News Podcast (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02nq0gn.rss',
    artworkUrl: 'https://ichef.bbci.co.uk/images/ic/3000x3000/p0pc2j9y.jpg',
    lang: 'en',
    categoryKey: 'news',
    descZh: 'BBC 世界新闻播客',
    descEn: 'BBC world news, twice daily',
  ),
  PresetFeed(
    title: 'The Vergecast',
    feedUrl: 'https://feeds.megaphone.fm/vergecast',
    artworkUrl: 'https://megaphone-images.spotifycdn.com/podcasts/e4c412e6-e1f0-11e8-9bde-83f9d376f059/image/fa367fa8b1b6ca01fc4b8c34d83ba4d8.jpg?max-w=3000&max-h=3000&fit=crop&auto=format,compress',
    lang: 'en',
    categoryKey: 'tech',
    descZh: 'The Verge 的科技周谈',
    descEn: 'The Verge flagship tech podcast',
  ),
  PresetFeed(
    title: 'Darknet Diaries',
    feedUrl: 'https://feeds.megaphone.fm/darknetdiaries',
    artworkUrl: 'https://f.prxu.org/7057/images/68ff605a-20f3-437f-9ba9-2d17316724b1/uploads_2F1562951997273-pdd2keiryql-99f75240ab90a579e25720d85d3057b2_2Fdarknet-diaries-rss.jpg',
    lang: 'en',
    categoryKey: 'tech',
    descZh: '黑客与网络安全的真实故事',
    descEn: 'True stories from the dark side of the internet',
  ),
  PresetFeed(
    title: 'Acquired',
    feedUrl: 'https://feeds.transistor.fm/acquired',
    artworkUrl: 'https://img.transistorcdn.com/SYy-ia3mZbFnUAhbvsUEVW0EZyOaJlbF1tNaO9_3qEw/rs:fill:0:0:1/w:1400/h:1400/q:60/mb:500000/aHR0cHM6Ly9pbWct/dXBsb2FkLXByb2R1/Y3Rpb24udHJhbnNp/c3Rvci5mbS8zNjQx/ZWZhM2YzZTI3YjA5/MDZhYmE3ZWUzNzU2/ZWYzMy5qcGc.jpg',
    lang: 'en',
    categoryKey: 'business',
    descZh: '伟大公司如何被建立的长篇拆解',
    descEn: 'How great companies were built',
  ),
  PresetFeed(
    title: 'Planet Money (NPR)',
    feedUrl: 'https://feeds.npr.org/510289/podcast.xml',
    artworkUrl: 'https://media.npr.org/assets/img/2022/10/24/pm_new_tile_2022_sq-e543deddd0a46a98be481b46e6a72efa6b52236f.jpg?s=1400&c=66&f=jpg',
    lang: 'en',
    categoryKey: 'business',
    descZh: '用故事讲清经济是怎么运转的',
    descEn: 'The economy, explained with stories',
  ),
  PresetFeed(
    title: 'How I Built This (NPR)',
    feedUrl: 'https://feeds.npr.org/510313/podcast.xml',
    artworkUrl: 'https://megaphone-images.spotifycdn.com/podcasts/0c36921a-c8b9-11f1-9bb5-c3ba2f4daa29/image/208e047865f4a69316c33e1fc4b6fd1b.png?max-w=3000&max-h=3000&fit=crop&auto=format,compress',
    lang: 'en',
    categoryKey: 'business',
    descZh: '创始人亲述品牌从 0 到 1',
    descEn: 'Founders on building their brands',
  ),
  PresetFeed(
    title: 'Freakonomics Radio',
    feedUrl: 'https://feeds.simplecast.com/Y8lFbOT4',
    artworkUrl: 'https://image.simplecastcdn.com/images/2be48404-a43c-4fa8-a32c-760a3216272e/fab1584e-8ea9-4efa-9650-5e595861b2cd/3000x3000/image.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'business',
    descZh: '经济学视角看隐藏的一面',
    descEn: 'The hidden side of everything',
  ),
  PresetFeed(
    title: 'Huberman Lab',
    feedUrl: 'https://feeds.megaphone.fm/hubermanlab',
    artworkUrl: 'https://megaphone-images.spotifycdn.com/podcasts/042e6144-725e-11ec-a75d-c38f702aecad/image/ee4f0b7b466ca35620792970d9bce2d2.jpg?max-w=3000&max-h=3000&fit=crop&auto=format,compress',
    lang: 'en',
    categoryKey: 'health',
    descZh: '神经科学与健康习惯的硬核长谈',
    descEn: 'Neuroscience and health protocols',
  ),
  PresetFeed(
    title: 'Hidden Brain',
    feedUrl: 'https://feeds.npr.org/510308/podcast.xml',
    artworkUrl: 'https://image.simplecastcdn.com/images/5982e1b7-239c-4b89-81f9-49df1f33fdae/dd71b17c-82bb-441d-a979-e16975aebc1c/3000x3000/hbtilewshankarfinal_rgbsimplecast.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'health',
    descZh: '心理学与行为科学的故事',
    descEn: 'Psychology and behavioral science',
  ),
  PresetFeed(
    title: 'Radiolab',
    feedUrl: 'https://feeds.feedburner.com/radiolab',
    artworkUrl: 'https://image.simplecastcdn.com/images/2c9187d6-9dff-4257-bc55-469cf13afd48/60a2cfed-b8ca-460b-abb8-8ab0afb3fa8c/3000x3000/radiolab-showsquare-3000x3000.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'health',
    descZh: '科学叙事的标杆之作',
    descEn: 'Science storytelling at its best',
  ),
  PresetFeed(
    title: 'The Ezra Klein Show',
    feedUrl: 'https://feeds.simplecast.com/82FI35Px',
    artworkUrl: 'https://image.simplecastcdn.com/images/47913775-afcf-4643-935f-31f1dcc86cfb/6a0e5e15-04a3-47c8-9c50-2f2fe8e84437/3000x3000/teks-album-20art-3000px.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'interview',
    descZh: '政治、文化与思想的深度访谈',
    descEn: 'Deep interviews on politics and ideas',
  ),
  PresetFeed(
    title: 'Lex Fridman Podcast',
    feedUrl: 'https://lexfridman.com/feed/podcast/',
    artworkUrl: 'https://lexfridman.com/wordpress/wp-content/uploads/powerpress/lex_fridman_podcast_cover_3000.jpg',
    lang: 'en',
    categoryKey: 'interview',
    descZh: '与科学家、工程师的超长对谈',
    descEn: 'Long-form talks with scientists and engineers',
  ),
  PresetFeed(
    title: 'Conan O\'Brien Needs A Friend',
    feedUrl: 'https://feeds.simplecast.com/dHoohVNH',
    artworkUrl: 'https://image.simplecastcdn.com/images/8436e3c1-2479-4466-ac48-fa58259960bb/371e5714-91ee-4e31-9ef3-cdd31ebfb9f5/3000x3000/conanobrienneedsafriend-keyart-sxm-3000x3000.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'comedy',
    descZh: 'Conan 与朋友们的爆笑聊天',
    descEn: 'Conan chats with funny friends',
  ),
  PresetFeed(
    title: '99% Invisible',
    feedUrl: 'https://feeds.simplecast.com/BqbsxVfO',
    artworkUrl: 'https://image.simplecastcdn.com/images/8436e3c1-2479-4466-ac48-fa58259960bb/a6d5b177-ab5d-430d-b3f2-b393a09d8101/3000x3000/sxm-cover-99percentinvisible-r2025-3000x3000-final.jpg?aid=rss_feed',
    lang: 'en',
    categoryKey: 'culture',
    descZh: '设计与建筑背后看不见的故事',
    descEn: 'The unnoticed architecture of everything',
  ),
  PresetFeed(
    title: 'Dan Carlin\'s Hardcore History',
    feedUrl: 'https://feeds.feedburner.com/dancarlin/history?format=xml',
    artworkUrl: 'https://www.dancarlin.com/graphics/DC_HH_iTunes.jpg',
    lang: 'en',
    categoryKey: 'culture',
    descZh: '史诗级历史长篇叙事',
    descEn: 'Epic long-form history',
  ),
  PresetFeed(
    title: 'TED Talks Daily',
    feedUrl: 'https://feeds.feedburner.com/TEDTalks_audio',
    artworkUrl: 'https://assets.pippa.io/shows/67587e77c705e441797aff96/show-cover.png',
    lang: 'en',
    categoryKey: 'culture',
    descZh: '每日一场 TED 演讲音频版',
    descEn: 'A TED Talk every day, audio only',
  ),
  PresetFeed(
    title: 'Learning English Grammar (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02pc9wq.rss',
    artworkUrl: 'https://ichef.bbci.co.uk/images/ic/3000x3000/p0hxqkgj.jpg',
    lang: 'en',
    categoryKey: 'learning',
    descZh: 'BBC 英语语法小课堂',
    descEn: 'BBC grammar lessons in short episodes',
  ),
  PresetFeed(
    title: 'Learning English Conversations (BBC)',
    feedUrl: 'https://podcasts.files.bbci.co.uk/p02pc9zn.rss',
    artworkUrl: 'https://ichef.bbci.co.uk/images/ic/3000x3000/p0hxql2c.jpg',
    lang: 'en',
    categoryKey: 'learning',
    descZh: 'BBC 六分钟英语对话',
    descEn: 'Six-minute English conversations',
  ),
  PresetFeed(
    title: 'All Ears English',
    feedUrl: 'https://feeds.megaphone.fm/allearsenglish',
    artworkUrl: 'https://megaphone-images.spotifycdn.com/podcasts/88b85f10-a0c0-11ec-9e52-bfcf9441f742/image/All_Ears_English_New_Cover_with_Michelle_Under_500_KB.jpg?max-w=3000&max-h=3000&fit=crop&auto=format,compress',
    lang: 'en',
    categoryKey: 'learning',
    descZh: '美式英语口语与文化',
    descEn: 'American English and culture',
  ),
  PresetFeed(title: '黑猫侦探社', feedUrl: 'https://feeds.heymeowfm.com/heymeow.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/e4/fe/2a/e4fe2acf-d199-83ef-6841-08f58c2e9680/mza_15110255706521741706.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'story', descZh: '真实案件与悬疑故事', descEn: 'True crime and mystery stories'),
  PresetFeed(title: '梁文道·八分', feedUrl: 'https://api.vistopia.com.cn/rss/program/11.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts113/v4/42/49/57/424957e1-4063-2049-b319-ce161e503474/mza_15175642067007032999.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'culture', descZh: '梁文道谈文化、阅读与时代', descEn: 'Culture and reading with Leung Man-tao'),
  PresetFeed(title: '看理想圆桌', feedUrl: 'https://api.vistopia.com.cn/rss/program/13.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/da/78/b5/da78b512-2cc8-b1c4-72d5-bd662eee56eb/mza_11522024847893340272.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'interview', descZh: '文化人的圆桌对谈', descEn: 'Roundtable talks on culture'),
  PresetFeed(title: 'This American Life', feedUrl: 'https://www.thisamericanlife.org/podcast/rss.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/b7/73/47/b773474c-0534-4e80-480c-b00aa32f25d4/mza_3756570108403768713.png/600x600bb.jpg', lang: 'en', categoryKey: 'story', descZh: '美国叙事播客标杆', descEn: 'Iconic American storytelling'),
  PresetFeed(title: 'Serial', feedUrl: 'https://feeds.simplecast.com/PpzWFGhg', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/9a/fb/87/9afb8760-0e05-2b3e-24a2-7e14cce74570/mza_14816055607064169808.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'story', descZh: '连载式真实故事调查', descEn: 'Serialized true stories'),
  PresetFeed(title: 'Stuff You Should Know', feedUrl: 'https://www.omnycontent.com/d/playlist/e73c998e-6e60-432f-8610-ae210140c5b1/a91018a4-ea4f-4130-bf55-ae270180c327/44710ecc-10bb-48d1-93c7-ae270180c33e/podcast.rss', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/aa/82/91/aa82912f-23ee-6f6a-583c-a4e993164d0e/mza_12111158076643383507.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'health', descZh: '万物原理通俗讲', descEn: 'How everything works'),
  PresetFeed(title: 'The Moth', feedUrl: 'https://rss.amperwave.net/v2/feed/audacynetwork/the-moth', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/95/54/a4/9554a432-5a6b-df79-60d2-2ac42dd09c63/mza_486113793559423893.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'story', descZh: '真人现场讲自己的故事', descEn: 'True stories told live'),
  PresetFeed(title: 'Criminal', feedUrl: 'https://feeds.megaphone.fm/VMP7924981569', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/bd/98/22/bd9822cc-b8e0-59de-5809-45926a0ee5f3/mza_2331604259390110897.jpeg/600x600bb.jpg', lang: 'en', categoryKey: 'story', descZh: '犯罪与人性的故事', descEn: 'Stories of crime and people'),
  PresetFeed(title: 'Science Vs', feedUrl: 'https://feeds.megaphone.fm/sciencevs', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/62/15/18/621518e5-8eb3-392b-25a7-e7444aab86b6/mza_815589518502039493.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'health', descZh: '用科学检验流行说法', descEn: 'Science tests popular claims'),
  PresetFeed(title: 'Twenty Thousand Hertz', feedUrl: 'https://feed.20k.org', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/ad/dd/64/addd64d2-c2b1-4ff2-aa5f-0f5cc723f92b/mza_10710679716941336906.jpeg/600x600bb.jpg', lang: 'en', categoryKey: 'culture', descZh: '声音背后的故事', descEn: 'Stories behind sound'),
  PresetFeed(title: 'Modern Love', feedUrl: 'https://feeds.simplecast.com/eHEJ08b1', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/08/87/de/0887de16-2eb2-b99b-78b9-ca12fce8cf5d/mza_2798548197053957784.jpeg/600x600bb.jpg', lang: 'en', categoryKey: 'interview', descZh: '纽约时报现代爱情专栏', descEn: 'NYT Modern Love essays'),
  PresetFeed(title: 'Snap Judgment', feedUrl: 'https://rss.pdrl.fm/9ba5b0/snap.feed.snapjudgment.org', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/5b/64/7e/5b647e12-a083-124d-1c06-915a7cff6aee/mza_10442953078028619937.png/600x600bb.jpg', lang: 'en', categoryKey: 'story', descZh: '电影感叙事播客', descEn: 'Cinematic storytelling'),
  PresetFeed(title: 'On the Media', feedUrl: 'https://feeds.simplecast.com/o4jAFXaw', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/5e/ba/12/5eba1288-e5e1-62f5-59df-4b36cb5fc5df/mza_3713685845546915811.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'news', descZh: '审视媒体如何塑造新闻', descEn: 'How media shapes the news'),
  PresetFeed(title: 'Fresh Air', feedUrl: 'https://feeds.npr.org/381444908/podcast.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/68/35/32/683532c0-dd91-676a-eeef-3ace951cd6e9/mza_6896198885971355473.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'interview', descZh: 'NPR 经典人物访谈', descEn: 'Classic NPR interviews'),
  PresetFeed(title: 'SmartLess', feedUrl: 'https://feeds.simplecast.com/hNaFxXpO', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/b1/93/5f/b1935f9f-35be-9144-e813-626bd8dabfb4/mza_4132654708551836825.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'comedy', descZh: '三位喜剧演员的访谈秀', descEn: 'Comedy interview show'),
  PresetFeed(title: 'Armchair Expert', feedUrl: 'https://rss.art19.com/armchair-expert', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/f0/13/8f/f0138f4b-8bc3-0a64-2c11-ef566840f60f/mza_3062409012210474882.jpeg/600x600bb.jpg', lang: 'en', categoryKey: 'interview', descZh: '名人与专家的深度对谈', descEn: 'Celebrity and expert conversations'),
];

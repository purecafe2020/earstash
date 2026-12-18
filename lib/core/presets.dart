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
  'novel': ('有声小说', 'Audio novels'),
  'audiobook': ('有声书', 'Audiobooks'),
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
  'kids': ('儿童故事', 'Kids stories'),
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

/// Home is a 精选 (curated subset), never the whole catalog: at most
/// [homePickLimit] rows. Personalization comes from actual
/// listening, not a preference questionnaire: categories of shows
/// the user really plays lead, then categories they subscribe to,
/// then preferred language; catalog order breaks
/// ties and no category may flood the rail (>3 in first pass).
/// Already-subscribed shows are excluded — home recommends new
/// listening; subscriptions have their own section below.
const homePickLimit = 12;

List<PresetFeed> featuredPicks(
  String preferredLang, {
  Set<String> listenedFeedUrls = const {},
  Set<String> subscribedFeedUrls = const {},
  int limit = homePickLimit,
}) {
  final listenedCats = <String>{
    for (final p in presetFeeds)
      if (listenedFeedUrls.contains(p.feedUrl)) p.categoryKey,
  };
  final likedCats = <String>{
    for (final p in presetFeeds)
      if (subscribedFeedUrls.contains(p.feedUrl)) p.categoryKey,
  };
  final scored = <(int, int, PresetFeed)>[];
  for (var i = 0; i < presetFeeds.length; i++) {
    final p = presetFeeds[i];
    if (subscribedFeedUrls.contains(p.feedUrl)) continue;
    var score = 0;
    if (listenedCats.contains(p.categoryKey)) score += 5;
    if (likedCats.contains(p.categoryKey)) score += 3;
    if (p.lang == preferredLang) score += 2;
    scored.add((score, i, p));
  }
  scored.sort((a, b) {
    final byScore = b.$1.compareTo(a.$1);
    return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
  });
  final out = <PresetFeed>[];
  final perCat = <String, int>{};
  for (final e in scored) {
    if (out.length >= limit) break;
    if ((perCat[e.$3.categoryKey] ?? 0) >= 3) continue;
    perCat[e.$3.categoryKey] = (perCat[e.$3.categoryKey] ?? 0) + 1;
    out.add(e.$3);
  }
  if (out.length < limit) {
    for (final e in scored) {
      if (out.length >= limit) break;
      if (!out.contains(e.$3)) out.add(e.$3);
    }
  }
  return out;
}

/// Why a pick is on home, in user words ('' = plain精选).
String pickReason(
  PresetFeed p, {
  required bool zh,
  Set<String> listenedFeedUrls = const {},
  Set<String> subscribedFeedUrls = const {},
}) {
  final listened = presetFeeds.any((e) =>
      listenedFeedUrls.contains(e.feedUrl) &&
      e.categoryKey == p.categoryKey);
  if (listened) {
    return zh ? '与最近在听同类' : 'Like your recent listening';
  }
  final liked = presetFeeds.any((e) =>
      subscribedFeedUrls.contains(e.feedUrl) &&
      e.categoryKey == p.categoryKey);
  if (liked) return zh ? '与订阅同类' : 'Like your subscriptions';
  return '';
}

/// Home chip filter: null = personalized精选 (<=12), 'zh'/'en' =
/// language精选 (<=12), otherwise that category. The full catalog
/// lives behind 查看全部 — home never dumps every feed.
List<PresetFeed> homeFilteredRecommendations(
  String preferredLang,
  String? filter, {
  Set<String> listenedFeedUrls = const {},
  Set<String> subscribedFeedUrls = const {},
}) {
  if (filter == null) {
    return featuredPicks(preferredLang,
        listenedFeedUrls: listenedFeedUrls,
        subscribedFeedUrls: subscribedFeedUrls);
  }
  final all = homeRecommendations(preferredLang);
  if (filter == 'zh' || filter == 'en') {
    return all.where((p) => p.lang == filter).take(homePickLimit).toList();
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
  // 有声小说/有声书 (verified 2026-12-18: feed 200 + first enclosure
  // Range 206 + artwork 206; classics/public-domain leaning).
  PresetFeed(title: '红楼梦', feedUrl: 'https://papi.qingting.fm/podcast/channels/12132', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/08/f6/ef/08f6efa2-677b-c1c6-4cb8-7d45480bbda5/mza_8467103556212926163.png/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '四大名著之首，120 回全本朗读', descEn: 'Dream of the Red Chamber, full 120-chapter reading'),
  PresetFeed(title: '三国演义-原著朗读', feedUrl: 'https://papi.qingting.fm/podcast/channels/10845', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts115/v4/4b/06/44/4b064412-e24b-46e1-02a5-2d5e616c70da/mza_11206474640318097558.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '罗贯中原著朗读，324 集', descEn: 'Romance of the Three Kingdoms, original-text reading'),
  PresetFeed(title: '水浒传', feedUrl: 'https://papi.qingting.fm/podcast/channels/12133', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/13/d3/cb/13d3cba4-85b5-6c3c-61e2-8a6534ec97b3/mza_11245700471692381994.png/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '梁山好汉 120 回全本', descEn: 'Water Margin, complete 120 chapters'),
  PresetFeed(title: '聊斋志异 全本有声书', feedUrl: 'https://www.ximalaya.com/album/132207461.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/e0/af/93/e0af9356-ab85-e8d3-74d6-3831ec9502db/mza_17379941415211275179.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '蒲松龄聊斋全本，433 集', descEn: 'Strange Tales from a Chinese Studio, complete'),
  PresetFeed(title: '世界经典侦探推理悬疑小说大全集', feedUrl: 'https://www.ximalaya.com/album/76421143.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts126/v4/e7/94/5c/e7945cb0-ce29-0386-5388-73f1e498f783/mza_10034419556934478802.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '世界经典侦探悬疑小说合集', descEn: 'Classic detective and mystery stories collection'),
  PresetFeed(title: '黑森林|经典武侠|多人有声剧|多播', feedUrl: 'https://www.ximalaya.com/album/84479312.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/ec/1b/d6/ec1bd6e6-749c-372d-e93e-573b0383ee8a/mza_6365227128666120737.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '经典武侠多人有声剧', descEn: 'Classic wuxia, full-cast audio drama'),
  PresetFeed(title: '江户川乱步|推理悬疑奇幻小说集', feedUrl: 'https://www.ximalaya.com/album/16071395.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts125/v4/de/07/a6/de07a6c7-1151-f916-99bc-39b40ce3dffb/mza_1120623021529277068.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '江户川乱步推理悬疑奇幻集', descEn: 'Edogawa Ranpo mystery and fantasy stories'),
  PresetFeed(title: '有声书｜骆驼祥子 (老舍)', feedUrl: 'https://www.ximalaya.com/album/18622568.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/c8/35/10/c83510be-d0a9-f477-495a-c63e93482b30/mza_15004993460622031260.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'audiobook', descZh: '老舍《骆驼祥子》有声书', descEn: 'Rickshaw Boy by Lao She'),
  PresetFeed(title: '简爱|世界名著|多播|多人有声书', feedUrl: 'https://www.ximalaya.com/album/84405485.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/b9/70/d3/b970d3a0-43b6-0870-e74e-bd997c5fa146/mza_4778884053343442942.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'audiobook', descZh: '夏洛蒂·勃朗特《简爱》多播版', descEn: 'Jane Eyre, multi-narrator edition'),
  PresetFeed(title: 'Adventures of Sherlock Holmes (LibriVox)', feedUrl: 'https://librivox.org/rss/4469', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Features/v4/5f/88/96/5f8896e9-9be5-529a-af14-cc807367568a/mza_1382744875394257421.png/600x600bb.jpg', lang: 'en', categoryKey: 'audiobook', descZh: '福尔摩斯探案集，LibriVox 公版朗读', descEn: 'Sherlock Holmes, LibriVox public-domain reading'),
  PresetFeed(title: 'Sense and Sensibility (LibriVox)', feedUrl: 'https://librivox.org/rss/4358', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Features/v4/5f/88/96/5f8896e9-9be5-529a-af14-cc807367568a/mza_1382744875394257421.png/600x600bb.jpg', lang: 'en', categoryKey: 'audiobook', descZh: '简·奥斯汀《理智与情感》', descEn: 'Sense and Sensibility by Jane Austen (LibriVox)'),
  PresetFeed(title: 'Anne of Green Gables (LibriVox)', feedUrl: 'https://librivox.org/rss/5009', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Features/v4/5f/88/96/5f8896e9-9be5-529a-af14-cc807367568a/mza_1382744875394257421.png/600x600bb.jpg', lang: 'en', categoryKey: 'audiobook', descZh: '《绿山墙的安妮》广播剧版', descEn: 'Anne of Green Gables, dramatic reading (LibriVox)'),
  PresetFeed(title: 'The Secret Garden (LibriVox)', feedUrl: 'https://librivox.org/rss/7059', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Features/v4/5f/88/96/5f8896e9-9be5-529a-af14-cc807367568a/mza_1382744875394257421.png/600x600bb.jpg', lang: 'en', categoryKey: 'audiobook', descZh: '《秘密花园》广播剧版', descEn: 'The Secret Garden, dramatic reading (LibriVox)'),
  PresetFeed(title: 'The Odyssey (LibriVox)', feedUrl: 'https://librivox.org/rss/65', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Features/v4/5f/88/96/5f8896e9-9be5-529a-af14-cc807367568a/mza_1382744875394257421.png/600x600bb.jpg', lang: 'en', categoryKey: 'audiobook', descZh: '荷马《奥德赛》英文朗读', descEn: 'Homer\'s Odyssey in English (LibriVox)'),
  PresetFeed(title: 'Classic Ghost Stories', feedUrl: 'https://feeds.megaphone.fm/CGS4976092693', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/0e/72/9f/0e729f6e-f753-e1ff-5d83-f0113487874d/mza_17964081036420499629.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'novel', descZh: '经典恐怖文学朗读，404 集', descEn: 'Classic horror literature readings'),
  PresetFeed(title: 'Classic Detective Stories', feedUrl: 'https://feeds.megaphone.fm/classicdetectivestoriespodcast', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts112/v4/a0/a8/7f/a0a87f85-66b8-1391-e295-55301d1d3a10/mza_12323773536677760912.jpg/600x600bb.jpg', lang: 'en', categoryKey: 'novel', descZh: '经典侦探小说朗读', descEn: 'Classic detective story readings'),
  // More playable sources (verified 2026-12-18: feed 200 + first
  // enclosure Range 206 + artwork 206).
  PresetFeed(title: '西游记 原文朗读', feedUrl: 'https://www.ximalaya.com/album/78633443.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/1f/8a/6e/1f8a6eae-7ea8-8dcc-4bc2-da57fc8a2dd5/mza_9832274745394698870.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '吴承恩原著全文朗读，100 集', descEn: 'Journey to the West, full original text'),
  PresetFeed(title: '妖精说聊斋', feedUrl: 'https://www.ximalaya.com/album/76619097.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/58/01/5b/58015b9c-4d1d-e379-8677-d7ac83231d5b/mza_611567541420250580.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '聊斋志异白话精选', descEn: 'Strange Tales, vernacular selection'),
  PresetFeed(title: '世界经典推理小说大全集', feedUrl: 'https://www.ximalaya.com/album/76405683.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts126/v4/88/aa/84/88aa8428-c25a-6313-7fbc-a706ad3b7a8b/mza_10532973286734853574.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '世界经典推理小说合集，235 集', descEn: 'Classic mystery novels collection'),
  PresetFeed(title: '还珠楼主武侠小说', feedUrl: 'https://www.ximalaya.com/album/84109576.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/89/7a/e6/897ae688-9e89-e5d6-03bc-66f245a54bc2/mza_10310084112942696954.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '民国武侠大家还珠楼主作品', descEn: 'Wuxia classics by Huanzhulouzhu'),
  PresetFeed(title: '官场现形记｜京味评书', feedUrl: 'https://www.ximalaya.com/album/74803384.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts116/v4/e8/24/e7/e824e727-ae43-b90f-ece4-512b7c9b704e/mza_5925782608120218334.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'novel', descZh: '晚清谴责小说京味评书', descEn: 'Officialdom Unmasked, pingshu storytelling'),
  PresetFeed(title: '吕著《中国通史》', feedUrl: 'https://www.ximalaya.com/album/83619287.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/42/ed/08/42ed087d-0f86-fe1d-9869-289b966d447c/mza_792640059581383450.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'audiobook', descZh: '吕思勉中国通史有声书', descEn: 'A General History of China by Lü Simian'),
  PresetFeed(title: '明清小人物', feedUrl: 'https://www.ximalaya.com/album/127830206.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts221/v4/74/bf/07/74bf07b9-2de2-e777-ca4b-d733061c734a/mza_7006083872194876030.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'culture', descZh: '比明朝那些事儿更真实的历史', descEn: 'Ming/Qing history through small lives'),
  PresetFeed(title: '唐诗三百首', feedUrl: 'https://www.ximalaya.com/album/68445115.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts126/v4/b1/e7/6c/b1e76c8b-839a-013e-6c3e-37402e353b49/mza_16476099692651706115.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'audiobook', descZh: '唐诗宋词朗读，亲子共听', descEn: '300 Tang poems, read aloud'),
  PresetFeed(title: '爆笑经典相声', feedUrl: 'https://www.ximalaya.com/album/84838592.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/e7/97/34/e7973462-75c0-495d-47ef-cf4bfce4ccbb/mza_11664604868831402027.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'comedy', descZh: '经典相声精选', descEn: 'Classic xiangsheng comedy'),
  PresetFeed(title: '助眠相声精选', feedUrl: 'https://feed.firstory.me/rss/user/ckotfh6eqeyzq0831l6nk9y9w', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts125/v4/75/48/c1/7548c11b-4969-da69-0171-34fb1174291f/mza_10734290979492854286.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'comedy', descZh: '睡前听相声，助眠放松', descEn: 'Xiangsheng for sleep'),
  PresetFeed(title: '儿童睡前故事：一千零一夜', feedUrl: 'https://www.ximalaya.com/album/257813.xml', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts115/v4/fb/7e/ed/fb7eed47-bdaa-28bd-4354-cf6cdb14d503/mza_5545102234730779422.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'kids', descZh: '一千零一夜合集，睡前故事', descEn: 'Arabian Nights bedtime stories'),
  // Pre-release audit 2026-12-18: Lizhi feed returned HTTP 522 on
  // repeated probes; replaced with the same creator's QingtingFM
  // channel (feed 200 + first-episode Range 206 verified).
  PresetFeed(title: '豆豆爸讲故事童书绘本', feedUrl: 'https://papi.qingting.fm/podcast/channels/10624', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts125/v4/a0/da/61/a0da61c9-5a57-27be-0821-f5af5dd01d00/mza_15939793022275393332.jpeg/600x600bb.jpg', lang: 'zh', categoryKey: 'kids', descZh: '儿童绘本故事朗读，41 集', descEn: 'Picture-book stories for kids'),
  PresetFeed(title: '少儿英语睡前故事', feedUrl: 'https://papi.qingting.fm/podcast/channels/10354', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts115/v4/2d/25/d1/2d25d1d6-9a9f-df8b-ae0e-cfee0d522150/mza_12520334054602158824.png/600x600bb.jpg', lang: 'zh', categoryKey: 'kids', descZh: '少儿英语睡前故事，46 集', descEn: 'English bedtime stories for kids'),
  PresetFeed(title: '通勤學英語 15Mins Today', feedUrl: 'https://feed.firstory.me/rss/user/cl81kivnk00dn01wffhwxdg2s', artworkUrl: 'https://is1-ssl.mzstatic.com/image/thumb/Podcasts112/v4/4f/46/9e/4f469ed2-2e2f-44bf-a1b4-3a86cec3e340/mza_14957596352659226115.jpg/600x600bb.jpg', lang: 'zh', categoryKey: 'learning', descZh: '每天 15 分钟通勤学英语', descEn: '15 minutes of English for your commute'),
  // HK/TW expansion (verified 2026-12-18: feed 200 + first
  // enclosure Range 206; entertainment/culture/language/kids
  // only - politics/religion/news deliberately excluded).
  PresetFeed(title: '台灣通勤第一品牌', feedUrl: 'https://anchor.fm/s/1ea77470/podcast/rss', artworkUrl: 'https://d3t3ozftmdmh3i.cloudfront.net/production/podcast_uploaded/5042908/5042908-1587973414327-b05dc3900bb48.jpg', lang: 'zh', categoryKey: 'comedy', descZh: '台湾·头部闲聊播客，通勤日常笑谈', descEn: 'Taiwan top commute chat/comedy podcast'),
  PresetFeed(title: '好味小姐開束縛我還你原形', feedUrl: 'https://feeds.soundon.fm/podcasts/adf29720-e93b-4856-a09e-b73544147ec4.xml', artworkUrl: 'https://files.soundon.fm/1594240921971-081d79d2-afb2-4937-8236-3e6220dab1da.jpeg', lang: 'zh', categoryKey: 'comedy', descZh: '台湾·美食创作者的生活搞笑闲聊', descEn: 'Taiwan food creator funny everyday-life chat'),
  PresetFeed(title: '旅行熱炒店', feedUrl: 'https://ltsoj.com/podcast.xml', artworkUrl: 'https://ik.imagekit.io/bg6mlrw7i/tr:f-jpg,q-85/travelwok/show-cover.jpg', lang: 'zh', categoryKey: 'culture', descZh: '台湾·冷门路线与城市人文深度旅行', descEn: 'Taiwan deep travel: geography, cities, local culture'),
  PresetFeed(title: 'B面旅遊', feedUrl: 'https://feed.firstory.me/rss/user/ckie5fyeu0qyx09922pp3iabv', artworkUrl: 'https://file.cdn.firstory.me/Avatar/ckie5fyeu0qyx09922pp3iabv/1607968374866.png', lang: 'zh', categoryKey: 'culture', descZh: '台湾·前旅游记者聊景点之外的见闻', descEn: 'Taiwan ex-travel-journalists on travel B-side'),
  PresetFeed(title: '那些電影教我的事', feedUrl: 'https://feeds.soundcloud.com/users/soundcloud:users:366689468/sounds.rss', artworkUrl: 'https://i1.sndcdn.com/avatars-wxtpm6p1tzpi4WTj-yNiVZQ-original.jpg', lang: 'zh', categoryKey: 'culture', descZh: '台湾·夫妻档聊电影影集动画的启发', descEn: 'Taiwan couple film/TV/anime lessons'),
  PresetFeed(title: '華倫老爹說歷史', feedUrl: 'https://feed.firstory.me/rss/user/ckr7afj5fnyar08016jqbzmqv', artworkUrl: 'https://image.firstory-cdn.me/Avatar/ckr7afj5fnyar08016jqbzmqv/1749748666924.jpg', lang: 'zh', categoryKey: 'culture', descZh: '台湾·白话讲中国古代史故事', descEn: 'Ancient Chinese history in plain storytelling (Taiwan)'),
  PresetFeed(title: '口說英語通', feedUrl: 'https://feed.firstory.me/rss/user/ckniitkae4hr608167r71bdr8', artworkUrl: 'https://image.firstory-cdn.me/Avatar/ckniitkae4hr608167r71bdr8/1784794686499.jpg', lang: 'zh', categoryKey: 'learning', descZh: '台湾·每天10分钟生活英语口语听力', descEn: 'Daily 10-min spoken English (Taiwan)'),
  PresetFeed(title: 'GK爸爸原創故事繪本', feedUrl: 'https://feed.firstory.me/rss/user/cke9o73prwmij0839gmffmzhj', artworkUrl: 'https://image.firstory-cdn.me/Avatar/cke9o73prwmij0839gmffmzhj/1738586553503.jpg', lang: 'zh', categoryKey: 'kids', descZh: '台湾·原创儿童故事+歌曲', descEn: 'Original kids stories with songs (Taiwan)'),
  PresetFeed(title: '維多叔叔的故事歡樂車', feedUrl: 'https://feeds.soundon.fm/podcasts/38cf0c12-46f7-4012-bcfb-34d85c98ab77.xml', artworkUrl: 'https://files.soundon.fm/1780935384137-4531da30-b7b4-415b-8f45-d457ccd7c160.jpeg', lang: 'zh', categoryKey: 'kids', descZh: '台湾·儿童故事广播剧，亲子睡前听', descEn: 'Kids audio dramas (Taiwan)'),
  PresetFeed(title: '勵志鷹', feedUrl: 'https://feeds.soundon.fm/podcasts/83838d49-9f4f-43a8-95e9-921174e2730c.xml', artworkUrl: 'https://files.soundon.fm/1636937182912-a03ed858-fd1b-4a2d-ac59-e29596383298.jpeg', lang: 'zh', categoryKey: 'comedy', descZh: '香港粤语·搞笑心事信箱节目', descEn: 'Popular HK Cantonese comedy/advice show'),
  PresetFeed(title: '文哥說書', feedUrl: 'https://anchor.fm/s/e78559e8/podcast/rss', artworkUrl: 'https://d3t3ozftmdmh3i.cloudfront.net/production/podcast_uploaded_nologo/38742762/38742762-1712825551046-5b062778bab3a.jpg', lang: 'zh', categoryKey: 'culture', descZh: '香港粤语·讲书，文学与实用知识', descEn: 'Cantonese book talks & knowledge'),
  PresetFeed(title: '啤啤說書', feedUrl: 'https://anchor.fm/s/edbfc438/podcast/rss', artworkUrl: 'https://d3t3ozftmdmh3i.cloudfront.net/staging/podcast_uploaded_nologo/39787678/39787678-1713585639587-bab58c127cd3e.jpg', lang: 'zh', categoryKey: 'culture', descZh: '香港粤语·导读心理学与自我成长好书', descEn: 'Cantonese guided reading, self-growth'),
  PresetFeed(title: '美食煮意 Gourmet Express', feedUrl: 'https://sbs-ondemand.streamguys1.com/gourmet-express/', artworkUrl: 'https://sbs-rss.streamguys1.com/gourmet-express/20221031104009-104009-1064011361-90.jpg', lang: 'zh', categoryKey: 'culture', descZh: '粤语·教做传统菜与融合菜甜品', descEn: 'Cantonese cooking: traditional & fusion'),
  PresetFeed(title: 'Michael媽媽講成語故事', feedUrl: 'https://anchor.fm/s/100dafe84/podcast/rss', artworkUrl: 'https://d3t3ozftmdmh3i.cloudfront.net/staging/podcast_uploaded_nologo/42993193/42993193-1738786175765-fa895426889cb.jpg', lang: 'zh', categoryKey: 'kids', descZh: '香港粤语·成语故事兼唐诗童话', descEn: 'Cantonese idiom stories for kids'),
  PresetFeed(title: '乜東東．豎起耳仔窿', feedUrl: 'https://anchor.fm/s/f767b374/podcast/rss', artworkUrl: 'https://d3t3ozftmdmh3i.cloudfront.net/staging/podcast_uploaded_nologo/41407685/41407685-1719050772493-d24ea8eaa1847.jpg', lang: 'zh', categoryKey: 'kids', descZh: '香港粤语·6-12岁儿童故事剧场', descEn: 'Cantonese kids show, ages 6-12'),
  // CGTN/China Plus official public RSS (verified 2026-12-18).
  // 云听/央视频 themselves publish no public RSS/API: hub official
  // jump only. News/politics CGTN shows deliberately not added.
  PresetFeed(title: 'Takeaway Chinese (China Plus)', feedUrl: 'https://cgtn-radio-data.cgtn.com/rss/programother/54', artworkUrl: 'https://radio-res.cgtn.com/image/2112/1640241129479.png', lang: 'en', categoryKey: 'learning', descZh: '总台国际线官方播客·学中文（非云听/央视频）', descEn: 'Learn Chinese, official CGTN/China Plus podcast'),
  PresetFeed(title: 'The Bridge (CGTN)', feedUrl: 'https://cgtn-radio-data.cgtn.com/rss/programother/520', artworkUrl: 'https://radio-res.cgtn.com/image/2205/1651811740126.jpg', lang: 'en', categoryKey: 'interview', descZh: '总台国际线 CGTN 英文访谈（非云听/央视频）', descEn: 'CGTN English interview show'),
];

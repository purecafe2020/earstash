/// Human-readable source labels: users should never have to read a
/// raw RSS URL to decide. Every feed/result gets platform + type +
/// language (+ category/update where known) in plain words.
library;

/// Where a feed lives, from its host. Unknown hosts show the bare
/// domain (still more readable than a full URL).
String platformOf(String feedUrl) {
  final host = Uri.tryParse(feedUrl)?.host.toLowerCase() ?? '';
  const known = <String, String>{
    'ximalaya.com': '喜马拉雅',
    'qingting.fm': '蜻蜓FM',
    'qtfm.cn': '蜻蜓FM',
    'lizhi.fm': '荔枝FM',
    'xmcdn.com': '喜马拉雅',
    'xyzfm.space': '小宇宙',
    'xiaoyuzhoufm.com': '小宇宙',
    'fireside.fm': 'Fireside',
    'wavpub.com': '声动活泼',
    'typlog.io': 'Typlog',
    'firstory.me': 'Firstory',
    'megaphone.fm': 'Megaphone',
    'simplecast.com': 'Simplecast',
    'art19.com': 'ART19',
    'transistor.fm': 'Transistor',
    'feedburner.com': 'FeedBurner',
    'npr.org': 'NPR',
    'bbci.co.uk': 'BBC',
    'archive.org': 'Internet Archive',
    'librivox.org': 'LibriVox',
    'vistopia.com.cn': '看理想',
    'gcores.com': '机核',
    'danlirencomedy.com': '单立人',
    'heymeowfm.com': '黑猫侦探社',
    'omnycontent.com': 'Omny',
    'amperwave.net': 'Audacy',
    'pdrl.fm': 'Panoply',
    '20k.org': 'Twenty Thousand Hertz',
  };
  for (final e in known.entries) {
    if (host == e.key || host.endsWith('.${e.key}')) return e.value;
  }
  return host.replaceFirst(
    RegExp(r'^(www|feeds?|rss|api|proxy|s1\.proxy)\.'),
    '',
  );
}

/// Content type key: podcast | audiobook | novel. Inferred from
/// title/genre/category words; catalog presets pass their category.
String typeKeyOf({String title = '', String? genre, String? categoryKey}) {
  if (categoryKey == 'audiobook') return 'audiobook';
  if (categoryKey == 'novel') return 'novel';
  final s = '$title ${genre ?? ''}'.toLowerCase();
  const novelWords = [
    '有声小说',
    '小说',
    '爽文',
    '玄幻',
    '武侠',
    '仙侠',
    '言情',
    '悬疑小说',
    'audio novel',
    'web novel',
  ];
  const bookWords = [
    '有声书',
    '听书',
    '名著',
    'audiobook',
    'audio book',
    'librivox',
    'classic literature',
    'classics',
  ];
  if (novelWords.any(s.contains)) return 'novel';
  if (bookWords.any(s.contains)) return 'audiobook';
  return 'podcast';
}

String typeLabel(String typeKey, bool zh) => switch (typeKey) {
  'audiobook' => zh ? '有声书' : 'Audiobook',
  'novel' => zh ? '有声小说' : 'Audio novel',
  _ => zh ? '播客' : 'Podcast',
};

String langLabel(String? lang, bool zh) {
  final l = (lang ?? '').toLowerCase();
  if (l.startsWith('zh') || l == 'cn' || l.contains('chinese')) {
    return zh ? '中文' : 'Chinese';
  }
  if (l.startsWith('en') || l.contains('english')) return 'EN';
  if (l.isEmpty) return '';
  return lang!;
}

/// Guess language from title script when the source gives none.
String guessLang(String title) =>
    RegExp(r'[一-鿿]').hasMatch(title) ? 'zh' : 'en';

/// "今天更新 / 3 天前更新 / 2026-12-01 更新" — freshness at a glance.
String updatedLabel(DateTime? when, bool zh, {DateTime? now}) {
  if (when == null) return '';
  final n = now ?? DateTime.now();
  final days = DateTime(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime(when.year, when.month, when.day)).inDays;
  if (days <= 0) return zh ? '今天更新' : 'Updated today';
  if (days == 1) return zh ? '昨天更新' : 'Updated yesterday';
  if (days < 30) return zh ? '$days 天前更新' : 'Updated ${days}d ago';
  final d = when.toIso8601String().substring(0, 10);
  return zh ? '$d 更新' : 'Updated $d';
}

/// One readable line: 类型 · 平台 · 语言 · 分类 · N 集 · 更新.
String feedLabelLine({
  required bool zh,
  required String feedUrl,
  String title = '',
  String? genre,
  String? categoryKey,
  String? categoryLabel,
  String? lang,
  int? episodeCount,
  DateTime? updated,
  String? source,
}) {
  final parts = <String>[
    typeLabel(
      typeKeyOf(title: title, genre: genre, categoryKey: categoryKey),
      zh,
    ),
    platformOf(feedUrl),
    if (source != null && source.isNotEmpty) source,
    langLabel(lang ?? guessLang(title), zh),
    if (categoryLabel != null && categoryLabel.isNotEmpty)
      categoryLabel
    else if (genre != null && genre.isNotEmpty)
      genre,
    if (episodeCount != null && episodeCount > 0)
      zh ? '$episodeCount 集' : '$episodeCount eps',
    updatedLabel(updated, zh),
  ]..removeWhere((p) => p.isEmpty);
  // Dedupe keeping order (platform may equal source, etc.).
  final seen = <String>{};
  return parts.where(seen.add).join(' · ');
}

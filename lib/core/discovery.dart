/// Discovery shortcuts: Bilibili is the fullest Chinese audio
/// source, YouTube the fullest English one. We do not scrape
/// their search (no official public search API without key /
/// risk-control); instead category chips open the official
/// search page, user copies a public video link back and pastes
/// it here to play screen-off. Public links only.
const bilibiliCategories = <String>[
  '有声小说', '有声书', '评书相声', '悬疑故事', '武侠小说', '历史故事',
  '儿童故事', '助眠故事',
];
const youtubeCategories = <String>[
  'full audiobook', 'classic literature audiobook',
  'mystery audiobook full', 'history podcast',
  'science podcast', 'sleep stories audiobook',
];

String bilibiliSearchUrl(String keyword) =>
    'https://search.bilibili.com/all?keyword=${Uri.encodeQueryComponent(keyword)}';
String youtubeSearchUrl(String keyword) =>
    'https://www.youtube.com/results?search_query=${Uri.encodeQueryComponent(keyword)}';

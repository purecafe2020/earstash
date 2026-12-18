import 'package:earstash/core/player.dart' show parseSleepMinutes;
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sleep custom minutes parse 1..720', () {
    expect(parseSleepMinutes('25'), 25);
    expect(parseSleepMinutes(' 90 '), 90);
    expect(parseSleepMinutes('0'), isNull);
    expect(parseSleepMinutes('721'), isNull);
    expect(parseSleepMinutes('abc'), isNull);
    expect(parseSleepMinutes(''), isNull);
  });

  test('dark theme softened (not near-black)', () {
    expect(
      AppTheme.darkBg.computeLuminance(),
      greaterThan(0.02), // #2C2E35, ~2x old #1E1F22 luminance
    );
    expect(AppTheme.dark().scaffoldBackgroundColor, AppTheme.darkBg);
  });

  test('itunes search parse keeps feedUrl rows, dedupes', () {
    final r = PodcastSearch.parseResults('''
{"resultCount":3,"results":[
 {"collectionName":"晚点聊","artistName":"晚点","feedUrl":"https://feeds.fireside.fm/latetalk/rss","artworkUrl600":"https://x/a.jpg","primaryGenreName":"科技"},
 {"collectionName":"dup","feedUrl":"https://feeds.fireside.fm/latetalk/rss"},
 {"collectionName":"nofeed"}
]}''');
    expect(r.length, 1);
    expect(r.first.title, '晚点聊');
    expect(r.first.feedUrl, contains('latetalk'));
  });

  test('search uri is itunes public api', () {
    final u = PodcastSearch.searchUri('晚点聊', zh: true);
    expect(u.host, 'itunes.apple.com');
    expect(u.queryParameters['media'], 'podcast');
    expect(u.queryParameters['country'], 'CN');
  });

  test('phrase vs link routing', () {
    expect(looksLikeSearchPhrase('晚点聊'), isTrue);
    expect(looksLikeSearchPhrase('history podcast'), isTrue);
    expect(looksLikeSearchPhrase('https://youtu.be/abc'), isFalse);
    expect(looksLikeSearchPhrase('feeds.fireside.fm/latetalk/rss'), isFalse);
    expect(looksLikeSearchPhrase(''), isFalse);
  });
}

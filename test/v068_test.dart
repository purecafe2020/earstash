import 'package:earstash/core/aggregate.dart';
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/web_audio_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('duckduckgo parse keeps only platform content pages', () {
    const html = '''
<a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fopen.spotify.com%2Fshow%2Fabc&amp;rut=x" class='result-link'>History Show</a>
<a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fshow%2Fabc" class='result-link'>Blog</a>
<a href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fjingxuan.douyin.com%2Fm%2Fvideo%2F123" class='result-link'>精选视频</a>
''';
    final sp = WebAudioSearch.parse(html, SearchSource.spotify);
    expect(sp.length, 1);
    expect(sp.first.url, 'https://open.spotify.com/show/abc');
    final dy = WebAudioSearch.parse(html, SearchSource.douyinJingxuan);
    expect(dy.length, 1);
    expect(dy.first.title, '精选视频');
    expect(WebAudioSearch.supports(SearchSource.fanqie), isFalse);
    expect(WebAudioSearch.supports(SearchSource.bilibili), isFalse);
  });
  test('librivox parse carries rss feed', () {
    const body =
        '{"books":[{"title":"Pride and Prejudice",'
        '"url_rss":"https://librivox.org/rss/253","num_sections":"37",'
        '"language":"English","authors":[{"first_name":"Jane","last_name":"Austen"}]}]}';
    final r = PodcastSearch.parseLibrivox(body);
    expect(r.length, 1);
    expect(r.first.feedUrl, 'https://librivox.org/rss/253');
    expect(r.first.author, 'Jane Austen');
    expect(r.first.source, 'LibriVox');
  });
}

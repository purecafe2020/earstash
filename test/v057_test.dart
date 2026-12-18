import 'package:earstash/core/discovery.dart';
import 'package:earstash/core/hub.dart';
import 'package:earstash/core/open_library.dart';
import 'package:earstash/core/video_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bilibili/youtube discovery urls', () {
    expect(bilibiliSearchUrl('有声小说'),
        contains('search.bilibili.com/all?keyword='));
    expect(youtubeSearchUrl('full audiobook'),
        contains('youtube.com/results?search_query=full'));
    expect(bilibiliCategories, contains('有声小说'));
    expect(youtubeCategories, contains('full audiobook'));
  });
  test('bilibili hub classify + playable', () {
    expect(classifyHubUrl('https://www.bilibili.com/video/BV1GJ411x7h7'),
        HubPlatform.bilibili);
    expect(classifyHubUrl('https://b23.tv/abc'), HubPlatform.bilibili);
    expect(hubInAppPlayable('https://www.bilibili.com/video/BV1GJ411x7h7'),
        isTrue);
  });
  test('open library tracks dedupe 64kb', () {
    final t = OpenLibrary.tracksFromFiles(
        const OpenBook('id1', 'Book', 'Author'),
        ['b_02.mp3', 'b_01_64kb.mp3', 'b_01.mp3', 'cover.jpg']);
    expect(t.length, 2);
    expect(t.first.uri, contains('archive.org/download/id1/b_01.mp3'));
  });

  test('parse bilibili + youtube search', () {
    final b = VideoSearch.parseBilibili({'code':0,'data':{'result':[
      {'result_type':'video','data':[
        {'bvid':'BV1GJ411x7h7','title':'<em>有声</em>小说','author':'up','duration':'10:00','pic':'//i0.hdslb.com/x.jpg'},
        {'bvid':'','title':'live'}]}]}});
    expect(b.single.url, contains('BV1GJ411x7h7'));
    expect(b.single.title, '有声小说');
    final y = VideoSearch.parseYoutube({'a':{'videoRenderer':{
      'videoId':'abc','title':{'runs':[{'text':'Audiobook'}]},
      'ownerText':{'runs':[{'text':'Chan'}]},
      'lengthText':{'simpleText':'1:00:00'}}}});
    expect(y.single.url, contains('watch?v=abc'));
  });
}

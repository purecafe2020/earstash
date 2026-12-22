import 'dart:convert';

import 'package:earstash/core/store.dart';
import 'package:earstash/core/yt_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ytSyncJs', () {
    test('browse sections + session in-page, no cookie export', () {
      final js = ytSyncJs();
      expect(js, contains('FEchannels'));
      expect(js, contains('FEplaylist_aggregation'));
      expect(js, contains('VLLL'));
      expect(js, contains('/youtubei/v1/browse'));
      expect(js, contains("credentials:'include'"));
      expect(js, contains('SAPISIDHASH'));
      expect(js, contains('continuation'));
      expect(js, contains('NOT_SIGNED_IN'));
    });

    test('playlist tracks js carries ids', () {
      final js = ytPlaylistsJs(['PLabc', 'PLdef']);
      expect(js, contains('PLabc'));
      expect(js, contains("'VL'+ids[i]"));
    });
  });

  group('parsers', () {
    test('channels, playlists (incl lockup), liked videos', () {
      final data = parseYtSync(jsonEncode({
        'channels': {
          'pages': [
            {
              'x': {
                'channelRenderer': {
                  'channelId': 'UC1234567890123456789012',
                  'title': {'simpleText': '频道甲'},
                  'thumbnail': {
                    'thumbnails': [
                      {'url': '//yt3.example/a.jpg'}
                    ]
                  },
                }
              }
            }
          ]
        },
        'playlists': {
          'pages': [
            {
              'a': {
                'playlistRenderer': {
                  'playlistId': 'PLabc',
                  'title': {
                    'runs': [
                      {'text': '我的列表'}
                    ]
                  },
                }
              },
              'b': {
                'lockupViewModel': {
                  'contentId': 'PLdef',
                  'contentType': 'LOCKUP_CONTENT_TYPE_PLAYLIST',
                  'metadata': {
                    'lockupMetadataViewModel': {
                      'title': {'content': '第二列表'}
                    }
                  },
                }
              },
              'c': {
                'playlistRenderer': {
                  'playlistId': 'LL',
                  'title': {'simpleText': '喜欢'}
                }
              },
            }
          ]
        },
        'liked': {
          'pages': [
            {
              'playlistVideoRenderer': {
                'videoId': 'dQw4w9WgXcQ',
                'title': {'simpleText': '歌'},
                'shortBylineText': {
                  'runs': [
                    {'text': '歌手'}
                  ]
                },
                'lengthText': {'simpleText': '3:33'},
              }
            }
          ]
        },
      }));
      expect(data.channels.single.title, '频道甲');
      expect(data.channels.single.feedUrl, contains('channel_id=UC'));
      expect(data.channels.single.artwork, 'https://yt3.example/a.jpg');
      expect(data.playlists.map((p) => p.id), ['PLabc', 'PLdef']);
      expect(data.liked.single.durationSec, 213);
      expect(data.errors, isEmpty);
    });

    test('section error surfaces, others still parse', () {
      final data = parseYtSync(jsonEncode({
        'channels': {'error': 'HTTP 403'},
        'playlists': {'pages': []},
        'liked': {'pages': []},
      }));
      expect(data.errors['channels'], 'HTTP 403');
      expect(data.channels, isEmpty);
    });

    test('not signed in throws honest error', () {
      expect(() => parseYtSync('{"error":"NOT_SIGNED_IN"}'),
          throwsA(predicate((e) => '$e'.contains('NOT_SIGNED_IN'))));
    });
  });

  group('importYtSync', () {
    test('imports and dedupes on re-sync', () {
      final store = Store();
      final data = YtSyncData(
        [const YtChannel('UC1234567890123456789012', '频道甲', null)],
        [const YtPlaylistMeta('PLabc', '我的列表')],
        [const YtVideo('dQw4w9WgXcQ', '歌', '歌手', null, 213)],
        {},
      );
      final tracks = {
        'PLabc': [const YtVideo('abcdefghijk', '曲', '甲', null, 60)]
      };
      final r1 = importYtSync(store, data, tracks);
      expect(r1.channelsAdded, 1);
      expect(r1.playlistsAdded, 1);
      expect(r1.playlistTracksAdded, 1);
      expect(r1.likedAdded, 1);
      expect(store.subscriptions.single.title, '频道甲');
      expect(store.playlists.map((p) => p.id),
          containsAll(['yt-playlist:PLabc', 'yt-liked']));
      expect(store.collections.single.url, contains('list=PLabc'));
      final liked =
          store.playlists.firstWhere((p) => p.id == 'yt-liked');
      expect(liked.tracks.single.sourceUrl, contains('watch?v=dQw4w9WgXcQ'));
      expect(liked.tracks.single.uri, isEmpty); // lazy resolve on play

      final r2 = importYtSync(store, data, tracks);
      expect(r2.channelsAdded, 0);
      expect(r2.playlistsAdded, 0);
      expect(r2.playlistTracksAdded, 0);
      expect(r2.likedAdded, 0);
      expect(store.subscriptions.length, 1);
      expect(store.collections.length, 1);
    });
  });
}

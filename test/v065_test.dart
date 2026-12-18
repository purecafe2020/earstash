import 'package:earstash/core/video_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseYoutube handles lockupViewModel renderer', () {
    final y = VideoSearch.parseYoutube({
      'a': {
        'lockupViewModel': {
          'contentId': 'xyz12345678',
          'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
          'metadata': {
            'lockupMetadataViewModel': {
              'title': {'content': 'Full Audiobook'},
              'metadata': {
                'contentMetadataViewModel': {
                  'metadataRows': [
                    {
                      'metadataParts': [
                        {
                          'text': {'content': 'Chan'}
                        }
                      ]
                    }
                  ]
                }
              },
            }
          },
          'contentImage': {
            'thumbnailViewModel': {
              'image': {
                'sources': [
                  {'url': 'https://i.ytimg.com/x.jpg'}
                ]
              }
            }
          },
        }
      }
    });
    expect(y.single.title, 'Full Audiobook');
    expect(y.single.author, 'Chan');
    expect(y.single.url, contains('watch?v=xyz12345678'));
    expect(y.single.cover, contains('ytimg'));
  });
}

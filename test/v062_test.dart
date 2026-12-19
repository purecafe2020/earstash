import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/store.dart';

void main() {
  test('aggregate search history: one list, dedupe, cap, clear, no links', () {
    final s = Store();
    s.addSearchHistory('bili', '鬼吹灯');
    s.addSearchHistory('bili', '三国');
    s.addSearchHistory('bili', '鬼吹灯');
    s.addSearchHistory('yt', 'dune');
    s.addSearchHistory('bili', 'https://example.com/x');
    expect(s.searchHistory['all'], ['dune', '鬼吹灯', '三国']);
    for (var i = 0; i < 20; i++) {
      s.addSearchHistory('want', 'q$i');
    }
    expect(s.searchHistory['all']!.length, Store.searchHistoryCap);
    expect(s.searchHistory['all']!.first, 'q19');
    s.clearSearchHistory('bili');
    expect(s.searchHistory.containsKey('all'), isFalse);
  });

  test('bili audio candidates: all tiers + backups, mid first', () {
    final c = LinkResolver.biliAudioCandidates([
      {
        'id': 30280,
        'bandwidth': 120293,
        'baseUrl': 'https://upos-hz-mirrorakam.akamaized.net/a30280.m4s',
        'backupUrl': ['https://upos-sz-mirrorcosov.bilivideo.com/a30280.m4s'],
      },
      {
        'id': 30232,
        'bandwidth': 70290,
        'baseUrl': 'https://upos-sz-mirrorhw.bilivideo.com/a30232.m4s',
        'backupUrl': ['https://upos-hz-mirrorakam.akamaized.net/a30232.m4s'],
      },
      {
        'id': 30216,
        'bandwidth': 65678,
        'baseUrl': 'https://upos-sz-mirrorcosov.bilivideo.com/a30216.m4s',
        'backupUrl': <String>[],
      },
    ]);
    // Mid tier first, its akamai backup second (mirrorhw-403 escape),
    // then high/low tiers — nothing discarded.
    expect(c.first, contains('mirrorhw'));
    expect(c[1], contains('akamaized'));
    expect(c.length, 5);
    expect(c.toSet().length, c.length);
  });
}

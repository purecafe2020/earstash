import 'package:earstash/core/i18n.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home action is 想听/Listen, wording covers search + link/RSS', () {
    L.lang = 'zh';
    expect(L.t('go'), '想听');
    expect(L.t('paste_hint'), contains('关键词'));
    expect(L.t('paste_hint'), contains('链接'));
    expect(L.t('search_note'), isNot(contains('解析')));
    L.lang = 'en';
    expect(L.t('go'), 'Listen');
    expect(L.t('paste_hint'), contains('Keywords'));
    expect(L.t('search_note'), isNot(contains('parse')));
    L.lang = 'zh';
  });
}

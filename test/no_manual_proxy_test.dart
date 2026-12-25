import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String readTree(String dir, String suffix) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith(suffix))
    .map((f) => f.readAsStringSync())
    .join('\n');

void main() {
  // 2026-12-25 本周重点: 简化调优, 不依赖自建, 包括手动代理;
  // 用户在自己合适的网络下点开即用。核实 Earstash 本无手动
  // 代理(无设置入口/存储字段/解析播放路由), 此测试防回归,
  // 同时锁定内部回环 header proxy 不被误伤——它只补签名
  // CDN 的请求头并做 paced pulling, 不是用户要填的代理。
  group('no manual proxy (2026-12-25)', () {
    test('lib/ and android/ carry no manual-proxy surface', () {
      final src = '${readTree('lib', '.dart')}\n'
          '${readTree('android/app/src/main/kotlin', '.kt')}';
      for (final banned in [
        'findProxy',
        'HttpOverrides',
        'proxyHost',
        'proxyPort',
        'manualProxy',
        'httpProxy',
        'httpsProxy',
        'socksProxy',
        'proxyUrl',
        'proxy_url',
        'proxy_settings',
        '手动代理',
        '代理设置',
        'HTTP_PROXY',
        'HTTPS_PROXY',
        'ALL_PROXY',
        'ProxySelector',
        'setProxyOverride',
        'ProxyInfo',
      ]) {
        expect(src, isNot(contains(banned)), reason: banned);
      }
    });

    test('store/sync persist no proxy field; unknown keys drop', () {
      // Store load reads known keys only and _snapshot writes an
      // explicit map, so any orphan key in an old store file is
      // ignored on load and dropped on save; subscriptions and
      // collections are untouched by that.
      final store = File('lib/core/store.dart').readAsStringSync();
      final sync = File('lib/core/sync.dart').readAsStringSync();
      // (store.dart mentions proxy only in a comment: region mode
      // is never inferred from IP, travel/proxy would misclassify)
      expect(store, isNot(contains("'proxy")));
      expect(sync, isNot(contains("'proxy")));
      expect(store, contains("'subscriptions':"));
      expect(store, contains("'collections':"));
    });

    test('loopback header proxy + pacer retained, not manual', () {
      final headerProxy =
          File('lib/core/header_proxy.dart').readAsStringSync();
      expect(headerProxy, contains('class HeaderProxy'));
      expect(headerProxy, contains('InternetAddress.loopbackIPv4'));
      expect(File('lib/core/player.dart').readAsStringSync(),
          contains('headerProxy.wrap'));
      expect(File('lib/core/pacer.dart').existsSync(), isTrue);
    });
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart';

import '../core/i18n.dart';
import '../core/web_bridge.dart';

/// 通用官方账号登录页（B站扫码 / 小宇宙扫码）：用户在官方
/// 页面用自己的账号登录，登录态只留在这台设备的 WebView
/// 会话里，App 不读取、不导出 Cookie/token。返回 true 表示
/// 用户确认登录完成。镜像 yt_login_page.dart 的契约。
class WebLoginPage extends StatefulWidget {
  const WebLoginPage({
    super.key,
    required this.title,
    required this.url,
    required this.hint,
  });
  final String title;
  final String url;
  final String hint;

  /// 弹说明 → 打开登录页 → 返回是否登录完成。
  static Future<bool> show(
    BuildContext context, {
    required String title,
    required String url,
    required String dialog,
    required String hint,
  }) async {
    if (!webBridgeSupported) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L.t('yt_login_unsupported'))));
      return false;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(dialog),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L.t('yt_login_go')),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return false;
    try {
      if (Platform.isWindows) {
        final ok = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => WebLoginPage(title: title, url: url, hint: hint),
          ),
        );
        return ok ?? false;
      }
      return await openWebLoginPage(url, webDesktopUa);
    } on PlatformException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.code == 'WEBVIEW2_MISSING'
                  ? L.t('yt_login_webview2_missing')
                  : '${L.t('yt_login_failed')}${e.message ?? e.code}',
            ),
          ),
        );
      }
      return false;
    }
  }

  @override
  State<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends State<WebLoginPage> {
  final _controller = WebviewController();
  bool _ready = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final version = await WebviewController.getWebViewVersion();
      if (version == null) {
        if (mounted) {
          setState(() => _error = L.t('yt_login_webview2_missing'));
        }
        return;
      }
      await _controller.initialize();
      await _controller.setUserAgent(webDesktopUa);
      await _controller.loadUrl(widget.url);
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = '${L.t('yt_login_failed')}$e');
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(L.t('yt_login_done_btn')),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Text(
              widget.hint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: _error.isNotEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error),
                    ),
                  )
                : _ready
                    ? Webview(_controller)
                    : const Center(child: CircularProgressIndicator()),
          ),
        ],
      ),
    );
  }
}

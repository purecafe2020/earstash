import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart';

import '../core/i18n.dart';
import '../core/web_bridge.dart';

/// YouTube 自己的账号登录页：游客解析被机器人检查拦截
/// （LOGIN_REQUIRED）时，借用用户自己在官方页面登录的会话
/// 重试。登录态只留在这台设备的 WebView 会话里，App 不
/// 读取、不导出 Cookie；付费/私密/年龄限制不绕过。
///
/// Android 走原生可见 WebView Activity（与隐藏解析桥共用
/// Cookie 会话）；Windows 在本页内嵌 WebView2 控件（与隐藏
/// 求值共用同一默认 WebView2 配置）。镜像 ScreenBridge 的
/// yuanbao_login_page.dart。返回 true 表示用户确认登录完成。
class YtLoginPage extends StatefulWidget {
  const YtLoginPage({super.key});

  static const ytHome = 'https://www.youtube.com/';

  /// 弹说明 → 打开登录页 → 返回是否登录完成。
  static Future<bool> show(BuildContext context) async {
    if (!webBridgeSupported) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L.t('yt_login_unsupported'))));
      return false;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.t('yt_login_title')),
        content: Text(L.t('yt_login_dialog')),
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
        final ok = await Navigator.of(context)
            .push<bool>(MaterialPageRoute(builder: (_) => const YtLoginPage()));
        return ok ?? false;
      }
      return await openWebLoginPage(ytHome, webAndroidYtLoginUa);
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
  State<YtLoginPage> createState() => _YtLoginPageState();
}

class _YtLoginPageState extends State<YtLoginPage> {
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
      await _controller.loadUrl(YtLoginPage.ytHome);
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
        title: Text(L.t('yt_login_title')),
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
              L.t('yt_login_hint'),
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

import 'dart:io';

import 'package:flutter/services.dart';

import 'web_bridge_windows.dart';

/// 应用内 WebView 桥：用户用自己的账号在官方页面登录一次，
/// 登录态只留在这台设备的 WebView 会话里（Android 系统
/// WebView / Windows WebView2 默认配置，登录页与隐藏求值
/// 共用同一会话）。App 不读取、不导出、不存储、不记录
/// Cookie；只在页面上下文里以用户自己的登录态发请求。
/// 付费/私密/年龄限制内容不绕过，失败如实报错。
/// 镜像 ScreenBridge 的 web_page.dart 契约，通道名 earstash/web。

/// 桌面 Chrome UA：登录页与隐藏求值共用，避免移动版登录页
/// 在平板/桌面上被降级或拦截。
const webDesktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

/// 纯函数（可单测）：应用内 WebView 登录/求值支持的平台。
bool webBridgeSupportedFor({
  required bool isWindows,
  required bool isAndroid,
}) => isWindows || isAndroid;

bool get webBridgeSupported => webBridgeSupportedFor(
  isWindows: Platform.isWindows,
  isAndroid: Platform.isAndroid,
);

const _channel = MethodChannel('earstash/web');

/// 在页面上下文里执行一段 JS 并取回字符串结果。
/// [jsExpression] 须是返回 string 或 `Promise<String>` 的表达式；
/// 桥把结果存进 window.__earEval 后轮询取回，超时/页面错误抛
/// PlatformException。只用于用户主动触发的单次解析。
Future<String> evalOnWebPage(
  String url,
  String userAgent,
  String jsExpression,
  Duration timeout,
) async {
  if (Platform.isWindows) {
    return WebBridgeWindows.evalOnPage(url, userAgent, jsExpression, timeout);
  }
  if (!Platform.isAndroid) {
    throw PlatformException(
      code: 'UNSUPPORTED',
      message: 'web bridge needs Windows/Android',
    );
  }
  final result = await _channel
      .invokeMethod<String>('evalOnPage', {
        'url': url,
        'timeoutMs': timeout.inMilliseconds,
        'userAgent': userAgent,
        'js': jsExpression,
      })
      .timeout(timeout + const Duration(seconds: 10));
  return result ?? '';
}

/// 打开可见的官方登录页（Android 原生 Activity；Windows 由
/// UI 层 Webview 控件承载，见 web_login_page.dart）。用户在
/// 官方页面里用自己的账号登录，登录态只留在 WebView 会话里，
/// 不回传任何 Cookie。返回 true 表示用户点「登录完成」关闭。
Future<bool> openWebLoginPage(String url, String userAgent) async {
  if (Platform.isWindows) {
    throw PlatformException(
      code: 'USE_UI_LOGIN',
      message: 'Windows login uses UI Webview',
    );
  }
  if (!Platform.isAndroid) return false;
  final ok = await _channel.invokeMethod<bool>('openLoginPage', {
    'url': url,
    'userAgent': userAgent,
  });
  return ok ?? false;
}

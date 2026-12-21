import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart';

/// Windows 端隐藏 WebView2 页面求值（与 Android 桥同契约，
/// 镜像 ScreenBridge web_page_windows.dart 的 evalOnPage）。
///
/// 用隐藏的 WebView2 打开指定页面，在页面上下文执行 JS 表达式
/// （可返回 string 或 `Promise<String>`），结果存 window.__earEval
/// 后轮询取回。登录页与隐藏求值都用默认 WebView2 环境/配置，
/// 因此共用同一登录会话；Cookie 不出 WebView，App 不读取、
/// 不导出、不落盘。控制器用完即销毁。
///
/// WebView2 运行时缺失时抛 PlatformException(WEBVIEW2_MISSING)，
/// 由调用方转成如实提示，绝不崩溃。
class WebBridgeWindows {
  WebBridgeWindows._();

  /// 同一时刻只跑一个求值（与 Android 桥一致）：后到请求排队。
  static Future<void> _queue = Future<void>.value();

  static Future<String> evalOnPage(
    String url,
    String userAgent,
    String jsExpression,
    Duration timeout,
  ) {
    final run = _queue.then(
      (_) => _eval(url, userAgent, jsExpression, timeout),
    );
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  static Future<String> _eval(
    String url,
    String userAgent,
    String jsExpression,
    Duration timeout,
  ) async {
    final version = await WebviewController.getWebViewVersion();
    if (version == null) {
      throw PlatformException(
        code: 'WEBVIEW2_MISSING',
        message: 'WebView2 Runtime is not installed',
      );
    }
    final controller = WebviewController();
    try {
      await controller.initialize();
      await controller.setUserAgent(userAgent);
      await controller.loadUrl(url);
      final deadline = DateTime.now().add(timeout);
      // 等页面就绪（document.readyState 交互/完成）再注入表达式，
      // 跳转中执行会丢上下文。
      var started = false;
      while (true) {
        try {
          if (!started) {
            final state = await controller.executeScript('document.readyState');
            if (state == 'interactive' || state == 'complete') {
              await controller.executeScript(
                'window.__earEval={done:false,text:"",error:""};'
                'Promise.resolve().then(function(){return ($jsExpression);})'
                '.then(function(v){window.__earEval={done:true,'
                'text:String(v==null?"":v),error:""};})'
                '.catch(function(e){window.__earEval={done:true,text:"",'
                'error:String(e&&e.message?e.message:e)};});'
                '"started"',
              );
              started = true;
            }
          } else {
            final raw = await controller.executeScript(
              'JSON.stringify(window.__earEval||null)',
            );
            dynamic obj = raw;
            if (obj is String && obj.isNotEmpty && obj != 'null') {
              try {
                obj = jsonDecode(obj);
              } catch (_) {
                obj = null;
              }
            }
            if (obj is Map && obj['done'] == true) {
              final err = '${obj['error'] ?? ''}';
              if (err.isNotEmpty) {
                throw PlatformException(code: 'EVAL_FAILED', message: err);
              }
              return '${obj['text'] ?? ''}';
            }
          }
        } on PlatformException {
          rethrow;
        } catch (_) {
          // 跳转中执行失败，下一轮再试。
        }
        if (DateTime.now().isAfter(deadline)) {
          throw PlatformException(
            code: 'EVAL_TIMEOUT',
            message: 'page eval timed out',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } finally {
      try {
        await controller.dispose();
      } catch (_) {}
    }
  }
}

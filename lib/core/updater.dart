import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';

/// Current app version. Keep in sync with pubspec.yaml; CI stamps the
/// release from the git tag, this constant drives update comparison.
const String appVersion = '0.4.0';

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.notes,
    required this.url,
    required this.assetName,
    required this.releaseUrl,
  });
  final String version;
  final String notes;
  final String url;
  final String assetName;
  final String releaseUrl;
}

/// GitHub Releases update check (same approach as ScreenBridge).
/// Any failure is silent for auto-check; manual check reports honestly.
class Updater {
  static const String _repo = 'purecafe2020/earstash';
  static const String _api =
      'https://api.github.com/repos/$_repo/releases/latest';

  /// Always-visible manual download page. Shown in Settings/About and on
  /// manual-check failure, so users are never stuck waiting for a push
  /// that may not arrive (throttle, network, GitHub rate limit).
  static const String latestReleaseUrl =
      'https://github.com/$_repo/releases/latest';

  /// Copy [latestReleaseUrl] and confirm.
  static Future<void> copyLatestReleaseUrl(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: latestReleaseUrl));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(L.t('update_link_copied'))));
    }
  }

  /// Open [latestReleaseUrl] in the system browser; if that fails, copy
  /// it instead so the user still has the link.
  static Future<void> openLatestRelease(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(latestReleaseUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && context.mounted) {
      await copyLatestReleaseUrl(context);
    }
  }

  static int versionNumber(String raw) {
    final clean = raw.trim().replaceFirst(RegExp(r'^v'), '').split('+').first;
    final parts = clean.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    int at(int i) => i < parts.length ? parts[i] : 0;
    return at(0) * 10000 + at(1) * 100 + at(2);
  }

  static bool isNewer(String latest, [String current = appVersion]) =>
      versionNumber(latest) > versionNumber(current);

  /// Pure asset picker (unit-testable): platform-appropriate package.
  static Map<String, dynamic>? pickAsset(
      List<dynamic> assets, bool android) {
    for (final a in assets) {
      if (a is! Map) continue;
      final name = ((a['name'] as String?) ?? '').toLowerCase();
      final match = android
          ? name.endsWith('.apk')
          : (name.endsWith('.zip') || name.endsWith('.exe'));
      if (match) return Map<String, dynamic>.from(a);
    }
    return null;
  }

  static Future<UpdateInfo?> check() async {
    final res = await http.get(Uri.parse(_api), headers: {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'Earstash/$appVersion',
    }).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw Exception('GitHub HTTP ${res.statusCode}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = (body['tag_name'] as String?) ?? '';
    if (tag.isEmpty || !isNewer(tag)) return null;
    final asset =
        pickAsset((body['assets'] as List?) ?? const [], Platform.isAndroid);
    return UpdateInfo(
      version: tag,
      notes: (body['body'] as String?) ?? '',
      url: (asset?['browser_download_url'] as String?) ?? '',
      assetName: (asset?['name'] as String?) ?? '',
      releaseUrl: (body['html_url'] as String?) ?? latestReleaseUrl,
    );
  }

  /// Auto-check on launch, throttled to once per 24h by caller storing
  /// [lastCheckMs]. Silent on any failure.
  static Future<void> checkAndPrompt(BuildContext context,
      {required int lastCheckMs,
      required Future<void> Function(int ms) saveCheck}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - lastCheckMs < const Duration(hours: 24).inMilliseconds) return;
    await saveCheck(now);
    try {
      final info = await check();
      if (info != null && context.mounted) await _prompt(context, info);
    } catch (_) {
      // Auto update is a nicety; never disturb the user.
    }
  }

  /// Manual check from Settings: always reports the outcome, and always
  /// leaves the user with the download link — on failure a dialog shows
  /// the error plus [latestReleaseUrl] with copy/open actions, never a
  /// dead-end snackbar. [checker] is injectable for tests.
  static Future<void> checkManually(BuildContext context,
      {Future<UpdateInfo?> Function()? checker}) async {
    try {
      final info = await (checker ?? check)();
      if (!context.mounted) return;
      if (info == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(L.t('update_latest')),
          action: SnackBarAction(
            label: L.t('update_open_page'),
            onPressed: () => openLatestRelease(context),
          ),
        ));
      } else {
        await _prompt(context, info);
      }
    } catch (e) {
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(L.t('update_failed')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$e'),
              const SizedBox(height: 12),
              Text(L.t('update_manual_hint')),
              const SizedBox(height: 8),
              const SelectableText(latestReleaseUrl),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(L.t('update_later')),
            ),
            TextButton(
              onPressed: () => copyLatestReleaseUrl(ctx),
              child: Text(L.t('update_copy_link')),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                openLatestRelease(context);
              },
              child: Text(L.t('update_open_page')),
            ),
          ],
        ),
      );
    }
  }

  static Future<void> _prompt(BuildContext context, UpdateInfo info) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${L.t('update_available')} ${info.version}'),
        content: SingleChildScrollView(
          child: Text(info.notes.isEmpty
              ? '${L.t('update_current')} $appVersion'
              : info.notes),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.t('update_later')),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                  ClipboardData(text: info.url.isEmpty ? info.releaseUrl : info.url));
              if (ctx.mounted) Navigator.pop(ctx, false);
            },
            child: Text(L.t('update_copy_link')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L.t('update_download')),
          ),
        ],
      ),
    );
    if (accepted == true && context.mounted) {
      await _download(context, info);
    }
  }

  static Future<void> _download(
      BuildContext context, UpdateInfo info) async {
    if (info.url.isEmpty) {
      await Clipboard.setData(ClipboardData(text: info.releaseUrl));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(L.t('update_link_copied'))));
      }
      return;
    }
    final progress = ValueNotifier<double>(-1);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text(L.t('update_downloading')),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, v, _) => LinearProgressIndicator(
              value: v < 0 ? null : v),
        ),
      ),
    );
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}updates');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final file =
          File('${dir.path}${Platform.pathSeparator}${info.assetName}');
      final resp = await http.Client()
          .send(http.Request('GET', Uri.parse(info.url)))
          .timeout(const Duration(seconds: 180));
      if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
      final total = resp.contentLength ?? -1;
      var received = 0;
      final sink = file.openWrite();
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) progress.value = (received / total).clamp(0.0, 1.0);
      }
      await sink.close();
      if (!context.mounted) return;
      Navigator.of(context).pop();
      if (Platform.isWindows) {
        await Process.start('explorer', ['/select,', file.path]);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${L.t('update_downloaded')}: ${file.path}'),
          duration: const Duration(seconds: 10),
        ));
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${L.t('update_failed')}: $e')));
      }
    } finally {
      progress.dispose();
    }
  }
}

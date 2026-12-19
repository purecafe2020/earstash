import 'package:flutter/material.dart';

import '../core/hub.dart';
import '../core/i18n.dart';
import '../core/link_resolver.dart';
import '../core/models.dart';
import '../core/offline_cache.dart';
import '../main.dart';
import 'share_actions.dart';

OfflineCache offlineCache() => OfflineCache(folderPath: store.cacheDir);

String rejectReasonText(String? reason) => switch (reason) {
  'novel' => L.t('reject_novel'),
  'general_douyin' => L.t('reject_general_douyin'),
  _ => L.t('reject_non_audio'),
};

/// Cache one track for offline listening. Lazy tracks (empty uri
/// + sourceUrl, e.g. Bilibili parts / YouTube results) are
/// resolved first so the signed audio URL is fresh; collect-only
/// platforms honestly refuse instead of pretending to cache.
Future<bool> cacheTrackWithFeedback(BuildContext context, Track track) async {
  try {
    var resolved = track;
    if (resolved.uri.trim().isEmpty && resolved.sourceUrl != null) {
      final all = await LinkResolver.resolveAll(resolved.sourceUrl!);
      final fresh = all.tracks[all.start];
      resolved = Track(
        id: track.id,
        title: track.title,
        subtitle: track.subtitle,
        uri: fresh.uri,
        artwork: track.artwork ?? fresh.artwork,
        source: track.source,
        durationSec: track.durationSec ?? fresh.durationSec,
        headers: fresh.headers,
        sourceUrl: track.sourceUrl,
        fallbackUris: fresh.fallbackUris,
      );
    }
    await offlineCache().cacheTrack(resolved);
    if (context.mounted) snack(context, L.t('cache_done'));
    return true;
  } catch (e) {
    if (context.mounted) snack(context, '${L.t('cache_failed')}: $e');
    return false;
  }
}

Future<bool> cacheUrlWithFeedback(BuildContext context, String url) async {
  if (!hubInAppPlayable(url)) {
    snack(context, L.t('cache_official_only'));
    return false;
  }
  try {
    final all = await LinkResolver.resolveAll(url);
    if (!context.mounted) return false;
    return await cacheTrackWithFeedback(context, all.tracks[all.start]);
  } catch (e) {
    if (context.mounted) snack(context, '${L.t('cache_failed')}: $e');
    return false;
  }
}

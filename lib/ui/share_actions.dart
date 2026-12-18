import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/export.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/rss.dart';
import '../main.dart';

/// Shared playlist/share actions. No share-sheet plugin (lean
/// build): copy-to-clipboard + save-file cover sharing on
/// Android/Windows; the exported text/OPML/RSS/M3U is the share.

void snack(BuildContext context, String msg) {
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }
}

Future<void> copyText(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) snack(context, L.t('copied'));
}

Future<void> saveTextFile(
  BuildContext context,
  String fileName,
  String content,
) async {
  final path = await FilePicker.saveFile(
    dialogTitle: fileName,
    fileName: fileName,
    bytes: Uint8List.fromList(utf8.encode(content)),
  );
  if (path != null && context.mounted) snack(context, '$path');
}

String _safeName(String name) =>
    name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim().isEmpty
    ? 'earstash'
    : name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

String skippedNote(ExportResult r) => r.skipped == 0
    ? ''
    : L
          .t('export_skipped')
          .replaceAll('{n}', '${r.included}')
          .replaceAll('{s}', '${r.skipped}');

/// Pick an existing playlist or create one. Returns null on cancel.
Future<Playlist?> pickPlaylist(BuildContext context) async {
  final choice = await showModalBottomSheet<Object>(
    context: context,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(L.t('create_playlist')),
            onTap: () => Navigator.pop(c, 'create'),
          ),
          for (final p in store.playlists)
            ListTile(
              leading: const Icon(Icons.queue_music),
              title: Text(p.name),
              subtitle: Text('${p.tracks.length} ${L.t('tracks')}'),
              onTap: () => Navigator.pop(c, p),
            ),
        ],
      ),
    ),
  );
  if (choice is Playlist) return choice;
  if (choice == 'create' && context.mounted) {
    return createPlaylistDialog(context);
  }
  return null;
}

Future<Playlist?> createPlaylistDialog(BuildContext context) async {
  final ctrl = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(L.t('create_playlist')),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: InputDecoration(hintText: L.t('playlist_name')),
        onSubmitted: (v) => Navigator.pop(c, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctrl.text.trim()),
          child: Text(L.t('create_playlist')),
        ),
      ],
    ),
  );
  if (name == null || name.isEmpty) return null;
  final p = Playlist(
    id: 'playlist:${DateTime.now().millisecondsSinceEpoch}',
    name: name,
  );
  store.playlists.insert(0, p);
  await store.save();
  return p;
}

/// Add tracks to a user-picked playlist, de-duplicated by track id.
/// Returns how many were actually added.
Future<int> addTracksToPlaylist(
  BuildContext context,
  List<Track> tracks,
) async {
  final p = await pickPlaylist(context);
  if (p == null) return 0;
  final existing = p.tracks.map((t) => t.id).toSet();
  final fresh = tracks.where((t) => !existing.contains(t.id)).toList();
  p.tracks = [...p.tracks, ...fresh];
  await store.save();
  if (context.mounted) {
    snack(context, '${L.t('added_to_playlist')}: ${p.name} (+${fresh.length})');
  }
  return fresh.length;
}

/// Subscribe to a feed (or return the existing subscription).
Future<Subscription> subscribeFeed(String feedUrl) async {
  final existing = store.subscriptions
      .where((s) => s.feedUrl == feedUrl)
      .firstOrNull;
  if (existing != null &&
      existing.episodes.isNotEmpty &&
      !Rss.needsRefresh(existing)) {
    return existing;
  }
  final Subscription sub;
  try {
    sub = await Rss.fetch(feedUrl);
  } catch (_) {
    // Stale-but-present beats nothing when the network is down;
    // play-retry refresh will try again.
    if (existing != null && existing.episodes.isNotEmpty) return existing;
    rethrow;
  }
  store.subscriptions.removeWhere((s) => s.feedUrl == sub.feedUrl);
  store.subscriptions.insert(0, sub);
  await store.save();
  return sub;
}

Track episodeTrack(Subscription sub, Episode e) => Track(
  id: 'pod:${e.guid}',
  title: e.title,
  subtitle: sub.title,
  uri: e.audioUrl,
  artwork: e.artwork ?? sub.artwork,
  source: TrackSource.podcast,
  durationSec: e.durationSec,
  published: e.published,
);

/// Export/share sheet for a playlist: text, OPML, M3U, RSS.
Future<void> showPlaylistExport(BuildContext context, Playlist playlist) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) {
      Future<void> run(Future<void> Function() action) async {
        Navigator.pop(c);
        await action();
      }

      Widget tile(IconData icon, String label, Future<void> Function() fn) =>
          ListTile(
            leading: Icon(icon),
            title: Text(label),
            onTap: () => run(fn),
          );
      final name = _safeName(playlist.name);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            ListTile(
              title: Text(
                '${L.t('export_share')} · ${playlist.name}',
                style: Theme.of(c).textTheme.titleMedium,
              ),
            ),
            tile(
              Icons.content_copy_outlined,
              L.t('copy_text'),
              () => copyText(context, PlaylistExport.text(playlist).content),
            ),
            tile(
              Icons.content_copy_outlined,
              L.t('copy_opml'),
              () => copyText(context, PlaylistExport.opml(playlist).content),
            ),
            tile(
              Icons.save_alt_outlined,
              L.t('save_opml'),
              () => saveTextFile(
                context,
                '$name.opml',
                PlaylistExport.opml(playlist).content,
              ),
            ),
            tile(Icons.content_copy_outlined, L.t('copy_rss'), () async {
              final r = PlaylistExport.rss(playlist);
              await copyText(context, r.content);
              if (r.skipped > 0 && context.mounted) {
                snack(context, skippedNote(r));
              }
            }),
            tile(Icons.rss_feed_outlined, L.t('save_rss'), () async {
              final r = PlaylistExport.rss(playlist);
              await saveTextFile(context, '$name.rss.xml', r.content);
              if (r.skipped > 0 && context.mounted) {
                snack(context, skippedNote(r));
              }
            }),
            tile(Icons.playlist_play_outlined, L.t('save_m3u'), () async {
              final r = PlaylistExport.m3u(playlist);
              await saveTextFile(context, '$name.m3u', r.content);
              if (r.skipped > 0 && context.mounted) {
                snack(context, skippedNote(r));
              }
            }),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                '${L.t('rss_expiry_note')}\n${L.t('m3u_push_note')}',
                style: Theme.of(c).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Export sheet for a single parsed link -> RSS conversion.
Future<void> showTrackRssExport(BuildContext context, Track track) async {
  final r = RssFeedGen.fromTrack(track);
  await showModalBottomSheet<void>(
    context: context,
    builder: (c) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          ListTile(
            title: Text(
              track.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(L.t('rss_expiry_note')),
          ),
          ListTile(
            leading: const Icon(Icons.content_copy_outlined),
            title: Text(L.t('copy_rss')),
            onTap: () {
              Navigator.pop(c);
              copyText(context, r.content);
            },
          ),
          ListTile(
            leading: const Icon(Icons.rss_feed_outlined),
            title: Text(L.t('save_rss')),
            onTap: () {
              Navigator.pop(c);
              saveTextFile(
                context,
                '${_safeName(track.title)}.rss.xml',
                r.content,
              );
            },
          ),
        ],
      ),
    ),
  );
}

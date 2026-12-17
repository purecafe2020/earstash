import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../main.dart';
import 'player_page.dart';
import 'share_actions.dart';

/// One user-built playlist: play, reorder, remove, export/share.
class PlaylistPage extends StatelessWidget {
  final Playlist playlist;
  const PlaylistPage({super.key, required this.playlist});

  Future<void> _rename(BuildContext context) async {
    final ctrl = TextEditingController(text: playlist.name);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L.t('rename')),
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
            child: Text(L.t('save')),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      playlist.name = name;
      await store.save();
    }
  }

  Future<void> _move(int index, int delta) async {
    final j = index + delta;
    if (j < 0 || j >= playlist.tracks.length) return;
    final tracks = [...playlist.tracks];
    final t = tracks.removeAt(index);
    tracks.insert(j, t);
    playlist.tracks = tracks;
    await store.save();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(
            playlist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.ios_share_outlined),
              tooltip: L.t('export_share'),
              onPressed: () => showPlaylistExport(context, playlist),
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'rename') await _rename(context);
                if (v == 'delete') {
                  store.playlists.remove(playlist);
                  await store.save();
                  if (context.mounted) Navigator.pop(context);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'rename', child: Text(L.t('rename'))),
                PopupMenuItem(value: 'delete', child: Text(L.t('delete'))),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  FilledButton.icon(
                    onPressed: playlist.tracks.isEmpty
                        ? null
                        : () async {
                            final ok = await player.playTracks(playlist.tracks, 0);
                            if (ok && context.mounted) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const PlayerPage(),
                                ),
                              );
                            } else if (context.mounted) {
                              snack(context,
                                  '${L.t('play_failed')}: ${player.lastError ?? ''}');
                            }
                          },
                    icon: const Icon(Icons.play_arrow),
                    label: Text(L.t('play_all')),
                  ),
                  const SizedBox(width: 12),
                  Text('${playlist.tracks.length} ${L.t('tracks')}'),
                ],
              ),
            ),
            Expanded(
              child: playlist.tracks.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(L.t('empty_playlist')),
                      ),
                    )
                  : ListView.builder(
                      itemCount: playlist.tracks.length,
                      itemBuilder: (_, i) {
                        final t = playlist.tracks[i];
                        return ListTile(
                          leading: Text('${i + 1}'),
                          title: Text(
                            t.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            t.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (v) async {
                              if (v == 'up') await _move(i, -1);
                              if (v == 'down') await _move(i, 1);
                              if (v == 'remove') {
                                playlist.tracks = [...playlist.tracks]
                                  ..removeAt(i);
                                await store.save();
                              }
                              if (v == 'rss' && context.mounted) {
                                await showTrackRssExport(context, t);
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'up',
                                child: Text(L.t('move_up')),
                              ),
                              PopupMenuItem(
                                value: 'down',
                                child: Text(L.t('move_down')),
                              ),
                              PopupMenuItem(
                                value: 'rss',
                                child: Text(L.t('copy_rss')),
                              ),
                              PopupMenuItem(
                                value: 'remove',
                                child: Text(L.t('remove')),
                              ),
                            ],
                          ),
                          onTap: () async {
                            final ok = await player.playTracks(playlist.tracks, i);
                            if (ok && context.mounted) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const PlayerPage(),
                                ),
                              );
                            } else if (context.mounted) {
                              snack(context,
                                  '${L.t('play_failed')}: ${player.lastError ?? ''}');
                            }
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

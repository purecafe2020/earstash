import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../main.dart';

class PlayerPage extends StatelessWidget {
  const PlayerPage({super.key});

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L.t('now_playing'))),
      body: AnimatedBuilder(
        animation: player,
        builder: (context, _) {
          final t = player.current;
          if (t == null) return const Center(child: Text('—'));
          final isTts = t.source == TrackSource.text;
          final pos = isTts
              ? Duration.zero
              : (player.handler?.player.position ?? Duration.zero);
          final dur = isTts
              ? null
              : player.handler?.player.duration ??
                  (t.durationSec == null
                      ? null
                      : Duration(seconds: t.durationSec!));
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Spacer(),
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: t.artwork == null
                      ? Container(
                          width: 240,
                          height: 240,
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          child: const Icon(Icons.headphones, size: 72),
                        )
                      : Image.network(t.artwork!,
                          width: 240,
                          height: 240,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                                width: 240,
                                height: 240,
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                                child: const Icon(Icons.headphones, size: 72),
                              )),
                ),
                const SizedBox(height: 24),
                Text(t.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(t.subtitle,
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 24),
                if (!isTts && dur != null) ...[
                  Slider(
                    value: pos.inSeconds
                        .clamp(0, dur.inSeconds)
                        .toDouble(),
                    max: dur.inSeconds.toDouble().clamp(1, double.infinity),
                    onChanged: (v) =>
                        player.seek(Duration(seconds: v.round())),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [Text(_fmt(pos)), Text(_fmt(dur))],
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                        iconSize: 36,
                        icon: const Icon(Icons.skip_previous),
                        onPressed: player.previous),
                    const SizedBox(width: 16),
                    FilledButton(
                      style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(20)),
                      onPressed: player.toggle,
                      child: Icon(
                          player.playing ? Icons.pause : Icons.play_arrow,
                          size: 36),
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                        iconSize: 36,
                        icon: const Icon(Icons.skip_next),
                        onPressed: player.next),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.speed),
                      label: Text('${store.speed}x'),
                      onPressed: () => _speedSheet(context),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.bedtime_outlined),
                      label: Text(player.sleepMinutes == null
                          ? L.t('sleep')
                          : '${player.sleepMinutes} ${L.t('minutes')}'),
                      onPressed: () => _sleepSheet(context),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.queue_music),
                      label: Text('${L.t('queue')} ${player.queue.length}'),
                      onPressed: () => _queueSheet(context),
                    ),
                  ],
                ),
                const Spacer(),
              ],
            ),
          );
        },
      ),
    );
  }

  void _speedSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(
          children: [
            for (final s in [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0])
              ListTile(
                title: Text('${s}x'),
                trailing:
                    store.speed == s ? const Icon(Icons.check) : null,
                onTap: () {
                  player.setSpeed(s);
                  Navigator.pop(c);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _sleepSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              title: Text(L.t('sleep_off')),
              onTap: () {
                player.setSleep(null);
                Navigator.pop(c);
              },
            ),
            for (final m in [15, 30, 45, 60, 90])
              ListTile(
                title: Text('$m ${L.t('minutes')}'),
                trailing: player.sleepMinutes == m
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  player.setSleep(m);
                  Navigator.pop(c);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _queueSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: player.queue.length,
          itemBuilder: (_, i) => ListTile(
            leading: Icon(i == player.index
                ? Icons.graphic_eq
                : Icons.music_note_outlined),
            title: Text(player.queue[i].title,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(player.queue[i].subtitle,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () {
              player.playTracks(player.queue, i, resume: false);
              Navigator.pop(c);
            },
          ),
        ),
      ),
    );
  }
}

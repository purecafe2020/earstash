import 'package:flutter/material.dart';

import '../core/ai.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/subtitles.dart';
import '../main.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  bool _showSubs = false;
  bool _subsBusy = false;
  String? _subsError;
  String? _subsTrackId;
  List<SubtitleLine> _lines = const [];
  final _subsScroll = ScrollController();
  int _lastActive = -1;

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  Future<void> _ensureSubs(Track t) async {
    if (_subsTrackId == t.id || _subsBusy) return;
    _subsTrackId = t.id;
    _lines = const [];
    _subsError = null;
    _lastActive = -1;
    final cached = store.subtitleCache[t.id];
    if (cached != null && cached.isNotEmpty) {
      setState(() => _lines = cached);
      return;
    }
    if (t.transcriptUrl == null) return; // honest empty state + AI button
    setState(() => _subsBusy = true);
    try {
      final lines = await Subtitles.fetch(t.transcriptUrl!, t.transcriptType);
      if (!mounted || _subsTrackId != t.id) return;
      store.cacheSubtitles(t.id, lines);
      await store.save();
      setState(() => _lines = lines);
    } catch (e) {
      if (mounted) setState(() => _subsError = '$e');
    } finally {
      if (mounted) setState(() => _subsBusy = false);
    }
  }

  Future<void> _aiTranscribe(Track t) async {
    if (!store.ai.configured) {
      _snack(L.t('ai_not_configured'));
      return;
    }
    setState(() {
      _subsBusy = true;
      _subsError = null;
    });
    try {
      final lines = await Ai.transcribe(store.ai, t.uri);
      if (!mounted) return;
      store.cacheSubtitles(t.id, lines);
      await store.save();
      setState(() => _lines = lines);
    } catch (e) {
      if (mounted) setState(() => _subsError = '$e');
    } finally {
      if (mounted) setState(() => _subsBusy = false);
    }
  }

  Future<void> _aiTranslate(Track t) async {
    if (!store.ai.configured) {
      _snack(L.t('ai_not_configured'));
      return;
    }
    if (_lines.isEmpty) return;
    setState(() {
      _subsBusy = true;
      _subsError = null;
    });
    try {
      await Ai.translate(store.ai, _lines,
          onProgress: (done, total) {
        if (mounted) setState(() {});
      });
      store.cacheSubtitles(t.id, _lines);
      await store.save();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => _subsError = '$e');
    } finally {
      if (mounted) setState(() => _subsBusy = false);
    }
  }

  void _snack(String s) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(s)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(L.t('now_playing'))),
      body: AnimatedBuilder(
        animation: player,
        builder: (context, _) {
          final t = player.current;
          if (t == null) return const Center(child: Text('—'));
          if (_showSubs && t.source != TrackSource.text) {
            WidgetsBinding.instance
                .addPostFrameCallback((_) => _ensureSubs(t));
          }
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
                if (!_showSubs) const Spacer(),
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: t.artwork == null
                      ? _artPlaceholder(context, _showSubs ? 120 : 240)
                      : Image.network(t.artwork!,
                          width: _showSubs ? 120 : 240,
                          height: _showSubs ? 120 : 240,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              _artPlaceholder(context, _showSubs ? 120 : 240)),
                ),
                const SizedBox(height: 16),
                Text(t.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(t.subtitle,
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 16),
                if (!isTts && dur != null) ...[
                  Slider(
                    value: pos.inSeconds.clamp(0, dur.inSeconds).toDouble(),
                    max: dur.inSeconds.toDouble().clamp(1, double.infinity),
                    onChanged: (v) =>
                        player.seek(Duration(seconds: v.round())),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [Text(_fmt(pos)), Text(_fmt(dur))],
                  ),
                ],
                const SizedBox(height: 8),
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
                const SizedBox(height: 8),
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
                      label: Text(player.queueCapped
                          ? '${L.t('queue')} ${player.queue.length}/${player.queueTotal}'
                          : '${L.t('queue')} ${player.queue.length}'),
                      onPressed: () => _queueSheet(context),
                    ),
                    if (!isTts)
                      TextButton.icon(
                        icon: Icon(_showSubs
                            ? Icons.subtitles
                            : Icons.subtitles_outlined),
                        label: Text(L.t('subtitles')),
                        onPressed: () =>
                            setState(() => _showSubs = !_showSubs),
                      ),
                  ],
                ),
                if (_showSubs && !isTts) ...[
                  const Divider(),
                  _subsToolbar(t),
                  Expanded(child: _subsBody(t, pos)),
                ] else
                  const Spacer(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _artPlaceholder(BuildContext context, double size) => Container(
        width: size,
        height: size,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(Icons.headphones, size: size / 3),
      );

  Widget _subsToolbar(Track t) {
    return Wrap(
      spacing: 8,
      alignment: WrapAlignment.center,
      children: [
        if (_lines.isEmpty)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.auto_awesome_outlined, size: 18),
            label: Text(L.t('ai_transcribe')),
            onPressed: _subsBusy ? null : () => _aiTranscribe(t),
          ),
        if (_lines.isNotEmpty)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.translate_outlined, size: 18),
            label: Text(L.t('ai_translate')),
            onPressed: _subsBusy ? null : () => _aiTranslate(t),
          ),
        FilterChip(
          label: Text(L.t('bilingual')),
          selected: store.bilingualSubtitles,
          onSelected: (v) async {
            store.bilingualSubtitles = v;
            await store.save();
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }

  Widget _subsBody(Track t, Duration pos) {
    if (_subsBusy) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(_lines.isEmpty
              ? L.t('loading_subtitles')
              : L.t('working')),
        ]),
      );
    }
    if (_subsError != null) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(_subsError!, textAlign: TextAlign.center),
      ));
    }
    if (_lines.isEmpty) {
      return Center(child: Text(L.t('no_transcript')));
    }
    final active = Subtitles.activeIndex(_lines, pos);
    if (active != _lastActive && active >= 0) {
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_subsScroll.hasClients) {
          final target = (active * 56.0 - 120)
              .clamp(0.0, _subsScroll.position.maxScrollExtent);
          _subsScroll.animateTo(target,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut);
        }
      });
    }
    return ListView.builder(
      controller: _subsScroll,
      itemCount: _lines.length,
      itemBuilder: (_, i) {
        final line = _lines[i];
        final isActive = i == active;
        return ListTile(
          dense: true,
          selected: isActive,
          leading: Text(_fmt(line.start),
              style: Theme.of(context).textTheme.bodySmall),
          title: Text(line.text,
              style: TextStyle(
                  fontWeight: isActive ? FontWeight.bold : null)),
          subtitle: (store.bilingualSubtitles && line.translation != null)
              ? Text(line.translation!)
              : null,
          onTap: () => player.seek(line.start),
        );
      },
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
                trailing: store.speed == s ? const Icon(Icons.check) : null,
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (player.queueCapped)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(L
                    .t('queue_window')
                    .replaceAll('{n}', '${player.queue.length}')
                    .replaceAll('{total}', '${player.queueTotal}')),
              ),
            Flexible(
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
          ],
        ),
      ),
    );
  }
}

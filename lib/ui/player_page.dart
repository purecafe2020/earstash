import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/ai.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/player.dart' show formatCountdown, parseSleepMinutes;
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
  int _subsMode = 0; // 0 bilingual, 1 original, 2 translation
  final _lineKeys = <int, GlobalKey>{};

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
    if (!store.ai.configured) _snack(L.t('ai_free_translate'));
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
          if (t == null) return _emptyOrLoading(context);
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
          return LayoutBuilder(builder: (context, constraints) {
            final artSize = _showSubs
                ? 120.0
                : (constraints.maxHeight * 0.34).clamp(140.0, 280.0);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
              children: [
                if (!_showSubs) const Spacer(),
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: t.artwork == null
                      ? _artPlaceholder(context, artSize)
                      : Image.network(t.artwork!,
                          width: artSize,
                          height: artSize,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              _artPlaceholder(context, artSize)),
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
                if (player.lastError != null && !player.loading) ...[
                  const SizedBox(height: 12),
                  MaterialBanner(
                    content: Text(
                        '${L.t('play_failed')}: ${player.lastError}'),
                    actions: [
                      TextButton(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(
                              text: player.diagnostics.join('\n')));
                          _snack(L.t('copy_diag'));
                        },
                        child: Text(L.t('copy_diag')),
                      ),
                      TextButton(
                        onPressed: () {
                          player.clearLastError();
                          player.next();
                        },
                        child: Text(L.t('retry_next')),
                      ),
                    ],
                  ),
                ],
                if (player.loading) ...[
                  const SizedBox(height: 12),
                  const SizedBox(
                      width: 180, child: LinearProgressIndicator()),
                  const SizedBox(height: 6),
                  Text(L.t('loading_track'),
                      style: Theme.of(context).textTheme.bodySmall),
                ],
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
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 2,
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                      icon: const Icon(Icons.speed, size: 18),
                      label: Text('${store.speed}x'),
                      onPressed: () => _speedSheet(context),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                      icon: const Icon(Icons.bedtime_outlined, size: 18),
                      label: Text(_sleepLabel()),
                      onPressed: () => _sleepSheet(context),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                      icon: const Icon(Icons.queue_music, size: 18),
                      label: Text(player.queueCapped
                          ? '${L.t('queue')} ${player.globalIndex + 1}/${player.queueTotal}'
                          : '${L.t('queue')} ${player.queue.length}'),
                      onPressed: () => _queueSheet(context),
                    ),
                    if (!isTts)
                      TextButton.icon(
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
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
                ),
              ),
            );
          });
        },
      ),
    );
  }

  /// No current track: either a load is in flight (show which track
  /// + spinner) or playback failed / nothing was ever started (show
  /// the error honestly + a way back). Never a bare blank page.
  Widget _emptyOrLoading(BuildContext context) {
    final pending = player.loadingTrack;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (player.loading) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(pending?.title ?? L.t('loading_track'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(L.t('loading_track'),
                  style: Theme.of(context).textTheme.bodySmall),
            ] else ...[
              const Icon(Icons.headphones_outlined, size: 48),
              const SizedBox(height: 16),
              Text(
                  player.lastError == null
                      ? L.t('no_track')
                      : '${L.t('play_failed')}: ${player.lastError}',
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: () => Navigator.maybePop(context),
                child: Text(L.t('back')),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _artPlaceholder(BuildContext context, double size) => Container(
        width: size,
        height: size,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(Icons.headphones, size: size / 3),
      );

  // Lyric-style AI subtitles (prototype): badge + bilingual/original/
  // translation segmented toggle, current line enlarged, tap to seek.
  Widget _subsToolbar(Track t) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Chip(
            avatar: const Icon(Icons.auto_awesome, size: 14),
            label: Text(L.t('ai_subs_badge')),
            visualDensity: VisualDensity.compact,
          ),
          const Spacer(),
          SegmentedButton<int>(
            style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11))),
            segments: [
              ButtonSegment(value: 0, label: Text(L.t('bilingual'))),
              ButtonSegment(value: 1, label: Text(L.t('subs_original'))),
              ButtonSegment(value: 2, label: Text(L.t('subs_translation'))),
            ],
            selected: {_subsMode},
            onSelectionChanged: (s) async {
              setState(() => _subsMode = s.first);
              store.bilingualSubtitles = _subsMode == 0;
              await store.save();
            },
          ),
          if (_lines.isEmpty)
            IconButton(
              icon: const Icon(Icons.auto_awesome_outlined),
              tooltip: L.t('ai_transcribe'),
              onPressed: _subsBusy ? null : () => _aiTranscribe(t),
            ),
          if (_lines.isNotEmpty &&
              _lines.any((l) => l.translation == null))
            IconButton(
              icon: const Icon(Icons.translate_outlined),
              tooltip: L.t('ai_translate'),
              onPressed: _subsBusy ? null : () => _aiTranslate(t),
            ),
        ],
      ),
    );
  }

  Widget _subsBody(Track t, Duration pos) {
    if (_subsBusy && _lines.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(L.t('loading_subtitles')),
        ]),
      );
    }
    if (_subsError != null && _lines.isEmpty) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(_subsError!, textAlign: TextAlign.center),
      ));
    }
    if (_lines.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(L.t('no_transcript')),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.auto_awesome_outlined, size: 18),
            label: Text(L.t('ai_transcribe')),
            onPressed: _subsBusy ? null : () => _aiTranscribe(t),
          ),
        ]),
      );
    }
    final active = Subtitles.activeIndex(_lines, pos);
    if (active != _lastActive && active >= 0) {
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final key = _lineKeys[active];
        final ctx = key?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              alignment: 0.42,
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOut);
        }
      });
    }
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Expanded(
          child: ShaderMask(
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.black,
                Colors.black,
                Colors.transparent
              ],
              stops: [0, 0.14, 0.86, 1],
            ).createShader(rect),
            blendMode: BlendMode.dstIn,
            child: ListView.builder(
              controller: _subsScroll,
              padding: const EdgeInsets.symmetric(vertical: 90),
              itemCount: _lines.length,
              itemBuilder: (_, i) {
                final line = _lines[i];
                final isActive = i == active;
                final dist = (i - active).abs();
                final opacity =
                    isActive ? 1.0 : (dist == 1 ? 0.65 : 0.4);
                final showOrig = _subsMode != 2 || line.translation == null;
                final showTr = _subsMode != 1 && line.translation != null;
                return InkWell(
                  key: _lineKeys.putIfAbsent(i, () => GlobalKey()),
                  onTap: () => player.seek(line.start),
                  child: AnimatedOpacity(
                    opacity: opacity,
                    duration: const Duration(milliseconds: 300),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 6),
                      child: Column(
                        children: [
                          if (showOrig)
                            AnimatedDefaultTextStyle(
                              duration:
                                  const Duration(milliseconds: 250),
                              style: TextStyle(
                                fontSize: isActive ? 17 : 14,
                                height: 1.45,
                                fontWeight: isActive
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                                color: isActive
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                              ),
                              child: Text(line.text,
                                  textAlign: TextAlign.center),
                            ),
                          if (showTr)
                            Text(line.translation!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: isActive ? 13 : 12,
                                    height: 1.45,
                                    color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(L.t('subs_tap_hint'),
              style: Theme.of(context).textTheme.labelSmall),
        ),
      ],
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

  /// Sleep button label with live countdown: minute timer shows
  /// remaining time, 播完本集 shows remaining episode time.
  String _sleepLabel() {
    String left(Duration d) =>
        L.t('sleep_remaining').replaceAll('{t}', formatCountdown(d));
    if (player.sleepAfterEpisode) {
      final r = player.episodeRemaining;
      return r == null
          ? L.t('sleep_after_episode')
          : '${L.t('sleep_after_episode')} · ${left(r)}';
    }
    final r = player.sleepRemaining;
    if (r != null) return left(r);
    return L.t('sleep');
  }

  void _sleepSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => AnimatedBuilder(
        animation: player,
        builder: (c, _) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              title: Text(L.t('sleep_off')),
              onTap: () {
                player.setSleep(null);
                Navigator.pop(c);
              },
            ),
            ListTile(
              title: Text(L.t('sleep_after_episode')),
              subtitle: player.sleepAfterEpisode &&
                      player.episodeRemaining != null
                  ? Text(L
                      .t('sleep_remaining')
                      .replaceAll(
                          '{t}', formatCountdown(player.episodeRemaining!)))
                  : null,
              trailing: player.sleepAfterEpisode
                  ? const Icon(Icons.check)
                  : null,
              onTap: () {
                player.setSleepAfterEpisode(true);
                Navigator.pop(c);
              },
            ),
            for (final m in [15, 30, 45, 60, 90])
              ListTile(
                title: Text('$m ${L.t('minutes')}'),
                subtitle: player.sleepMinutes == m &&
                        player.sleepRemaining != null
                    ? Text(L.t('sleep_remaining').replaceAll(
                        '{t}', formatCountdown(player.sleepRemaining!)))
                    : null,
                trailing: player.sleepMinutes == m
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  player.setSleep(m);
                  Navigator.pop(c);
                },
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(L.t('sleep_custom')),
              onTap: () {
                Navigator.pop(c);
                _sleepCustom(context);
              },
            ),
          ],
        ),
        ),
      ),
    );
  }

  Future<void> _sleepCustom(BuildContext context) async {
    final ctrl = TextEditingController();
    final minutes = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(L.t('sleep_custom')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(hintText: L.t('sleep_custom_hint')),
          onSubmitted: (v) => Navigator.pop(c, parseSleepMinutes(v)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(L.t('cancel'))),
          FilledButton(
              onPressed: () =>
                  Navigator.pop(c, parseSleepMinutes(ctrl.text)),
              child: Text(L.t('confirm'))),
        ],
      ),
    );
    if (minutes != null) player.setSleep(minutes);
  }

  void _queueSheet(BuildContext context) {
    // Full queue, paginated 50 at a time; tapping any episode
    // (even beyond the loaded window) jumps there and the player
    // slides its dynamic window to match.
    final all = player.queueTracks;
    var shown = 50;
    while (shown <= player.globalIndex && shown < all.length) {
      shown += 50;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) {
          final count = shown < all.length ? shown : all.length;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Say where this queue came from: a YouTube
                // search queue vs the featured continuation that
                // auto-starts after a list ends look alike.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      all.isNotEmpty &&
                              all.first.subtitle.startsWith('YouTube')
                          ? L.t('queue_yt')
                          : all.isNotEmpty &&
                                  (all.first.subtitle.startsWith('精选') ||
                                      all.first.subtitle
                                          .startsWith('Featured'))
                              ? L.t('queue_featured')
                              : all.isNotEmpty &&
                                      all.first.subtitle
                                          .startsWith('Bilibili')
                                  ? L.t('queue_bili')
                                  : L.t('queue'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
                if (player.queueCapped)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(L
                        .t('queue_window')
                        .replaceAll('{n}', '${player.queue.length}')
                        .replaceAll('{total}', '${player.queueTotal}')),
                  ),
                Flexible(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.metrics.pixels >
                              n.metrics.maxScrollExtent - 600 &&
                          shown < all.length) {
                        setSheet(() => shown += 50);
                      }
                      return false;
                    },
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: count + (count < all.length ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i == count) {
                          return Padding(
                            padding: const EdgeInsets.all(12),
                            child: OutlinedButton(
                              onPressed: () => setSheet(() => shown += 50),
                              child: Text(
                                  '${L.t('load_more')} · $count/${all.length}'),
                            ),
                          );
                        }
                        return ListTile(
                          leading: Icon(i == player.globalIndex
                              ? Icons.graphic_eq
                              : Icons.music_note_outlined),
                          title: Text(all[i].title,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('#${i + 1} · ${all[i].subtitle}',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: () {
                            player.playQueueAt(i);
                            Navigator.pop(c);
                          },
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

import 'package:xml/xml.dart';

import 'models.dart';

/// Playlist / link export: text, OPML, M3U (for push-stream tools)
/// and RSS 2.0 generation (link parsing paired with RSS conversion).
///
/// Honest limits, stated in the UI too:
/// - Only http(s) tracks can go into RSS/M3U; local files and TTS
///   text chapters are counted as [ExportResult.skipped], never
///   silently dropped.
/// - Parsed Bilibili/YouTube stream URLs are signed and expire; an
///   exported RSS is a snapshot, not a permanent feed. Podcast
///   enclosure URLs are stable and re-import cleanly.
/// - There is no built-in RTMP push; M3U is the interchange format
///   push tools (OBS/ffmpeg etc.) already consume.
class ExportResult {
  const ExportResult(this.content, {required this.included, this.skipped = 0});
  final String content;
  final int included;
  final int skipped;
}

bool isHttpUri(String uri) =>
    uri.startsWith('http://') || uri.startsWith('https://');

class RssFeedGen {
  /// Enclosure MIME type from the URL path extension. Query strings
  /// (signed URLs) are ignored; unknown audio-ish URLs default to
  /// audio/mpeg, the most widely accepted podcast type.
  static String enclosureType(String url) {
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    if (path.endsWith('.mp3')) return 'audio/mpeg';
    if (path.endsWith('.m4a') || path.endsWith('.m4b')) return 'audio/x-m4a';
    if (path.endsWith('.aac')) return 'audio/aac';
    if (path.endsWith('.ogg') || path.endsWith('.oga')) return 'audio/ogg';
    if (path.endsWith('.opus')) return 'audio/opus';
    if (path.endsWith('.wav')) return 'audio/wav';
    if (path.endsWith('.flac')) return 'audio/flac';
    if (path.endsWith('.mp4') || path.endsWith('.m4v')) return 'video/mp4';
    if (path.endsWith('.m3u8')) return 'application/vnd.apple.mpegurl';
    return 'audio/mpeg';
  }

  /// RFC 822 date for pubDate, always GMT.
  static String rfc822(DateTime dt) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final u = dt.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${days[u.weekday - 1]}, ${two(u.day)} ${months[u.month - 1]} '
        '${u.year} ${two(u.hour)}:${two(u.minute)}:${two(u.second)} GMT';
  }

  /// Build a valid RSS 2.0 podcast feed from tracks. XmlBuilder
  /// escapes titles/descriptions/attributes; non-http tracks are
  /// skipped and counted. Items without a publish date get
  /// descending synthetic dates (now, now-1min, ...) so readers
  /// keep playlist order.
  static ExportResult generate({
    required String title,
    required String description,
    String? link,
    String language = 'zh-cn',
    String? artwork,
    required List<Track> tracks,
    DateTime? now,
  }) {
    final base = now ?? DateTime.now();
    final items = tracks.where((t) => isHttpUri(t.uri)).toList();
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element(
      'rss',
      nest: () {
        b.attribute('version', '2.0');
        b.attribute(
          'xmlns:itunes',
          'http://www.itunes.com/dtds/podcast-1.0.dtd',
        );
        b.element(
          'channel',
          nest: () {
            b.element('title', nest: title);
            b.element('description', nest: description);
            if (link != null && link.isNotEmpty) {
              b.element('link', nest: link);
            }
            b.element('language', nest: language);
            b.element('generator', nest: 'Earstash');
            if (artwork != null && artwork.isNotEmpty) {
              b.element(
                'itunes:image',
                nest: () {
                  b.attribute('href', artwork);
                },
              );
            }
            for (var i = 0; i < items.length; i++) {
              final t = items[i];
              b.element(
                'item',
                nest: () {
                  b.element('title', nest: t.title);
                  if (t.subtitle.isNotEmpty) {
                    b.element('description', nest: t.subtitle);
                  }
                  b.element(
                    'guid',
                    nest: () {
                      b.attribute('isPermaLink', 'false');
                      b.text(t.id);
                    },
                  );
                  b.element(
                    'pubDate',
                    nest: rfc822(
                      t.published ?? base.subtract(Duration(minutes: i)),
                    ),
                  );
                  if (t.durationSec != null) {
                    b.element('itunes:duration', nest: '${t.durationSec}');
                  }
                  if (t.artwork != null && t.artwork!.isNotEmpty) {
                    b.element(
                      'itunes:image',
                      nest: () {
                        b.attribute('href', t.artwork!);
                      },
                    );
                  }
                  b.element(
                    'enclosure',
                    nest: () {
                      b.attribute('url', t.uri);
                      b.attribute('type', enclosureType(t.uri));
                      b.attribute('length', '0');
                    },
                  );
                },
              );
            }
          },
        );
      },
    );
    return ExportResult(
      b.buildDocument().toXmlString(pretty: true),
      included: items.length,
      skipped: tracks.length - items.length,
    );
  }

  /// One parsed link -> a one-item RSS feed (link -> RSS conversion).
  static ExportResult fromTrack(Track track, {DateTime? now}) => generate(
    title: track.title,
    description: track.subtitle.isEmpty
        ? 'Earstash link to RSS'
        : track.subtitle,
    artwork: track.artwork,
    tracks: [track],
    now: now,
  );

  /// A subscription's episodes -> normalized RSS (stable enclosures).
  static ExportResult fromSubscription(Subscription sub, {DateTime? now}) =>
      generate(
        title: sub.title,
        description: 'Earstash export of ${sub.feedUrl}',
        link: sub.feedUrl,
        artwork: sub.artwork,
        tracks: [
          for (final e in sub.episodes)
            Track(
              id: 'pod:${e.guid}',
              title: e.title,
              subtitle: sub.title,
              uri: e.audioUrl,
              artwork: e.artwork ?? sub.artwork,
              source: TrackSource.podcast,
              durationSec: e.durationSec,
              published: e.published,
            ),
        ],
        now: now,
      );
}

class PlaylistExport {
  static ExportResult rss(Playlist p, {DateTime? now}) => RssFeedGen.generate(
    title: p.name,
    description: 'Earstash playlist: ${p.name}',
    tracks: p.tracks,
    now: now,
  );

  /// M3U for push-stream / player tools. http(s) tracks only.
  static ExportResult m3u(Playlist p) {
    final items = p.tracks.where((t) => isHttpUri(t.uri)).toList();
    final buf = StringBuffer('#EXTM3U\n');
    for (final t in items) {
      final title = t.title.replaceAll(RegExp(r'[\r\n]+'), ' ');
      buf.writeln('#EXTINF:${t.durationSec ?? -1},$title');
      buf.writeln(t.uri);
    }
    return ExportResult(
      buf.toString(),
      included: items.length,
      skipped: p.tracks.length - items.length,
    );
  }

  /// Human-readable share text: numbered titles + URLs.
  static ExportResult text(Playlist p) {
    final buf = StringBuffer()
      ..writeln(p.name)
      ..writeln('Earstash · ${p.tracks.length} tracks')
      ..writeln();
    for (var i = 0; i < p.tracks.length; i++) {
      final t = p.tracks[i];
      buf.writeln('${i + 1}. ${t.title}');
      if (t.subtitle.isNotEmpty) buf.writeln('   ${t.subtitle}');
      if (t.uri.isNotEmpty) buf.writeln('   ${t.uri}');
    }
    return ExportResult(buf.toString().trimRight(), included: p.tracks.length);
  }

  /// Playlist OPML: one outline per track with url= (not xmlUrl=,
  /// so subscription OPML importers never mistake an episode for a
  /// feed). Extra attrs (subtitle/duration/artwork) round-trip in
  /// Earstash and are ignored by other OPML readers.
  static ExportResult opml(Playlist p) {
    final items = p.tracks.where((t) => t.uri.isNotEmpty).toList();
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element(
      'opml',
      nest: () {
        b.attribute('version', '2.0');
        b.element(
          'head',
          nest: () {
            b.element('title', nest: p.name);
          },
        );
        b.element(
          'body',
          nest: () {
            b.element(
              'outline',
              nest: () {
                b.attribute('text', p.name);
                b.attribute('title', p.name);
                for (final t in items) {
                  b.element(
                    'outline',
                    nest: () {
                      b.attribute('type', 'audio');
                      b.attribute('text', t.title);
                      b.attribute('title', t.title);
                      b.attribute('url', t.uri);
                      if (t.subtitle.isNotEmpty) {
                        b.attribute('subtitle', t.subtitle);
                      }
                      if (t.durationSec != null) {
                        b.attribute('durationSec', '${t.durationSec}');
                      }
                      if (t.artwork != null && t.artwork!.isNotEmpty) {
                        b.attribute('artwork', t.artwork!);
                      }
                    },
                  );
                }
              },
            );
          },
        );
      },
    );
    return ExportResult(
      b.buildDocument().toXmlString(pretty: true),
      included: items.length,
      skipped: p.tracks.length - items.length,
    );
  }

  /// Parse a playlist OPML back. Returns null when the document has
  /// no audio outlines (e.g. it is a subscription OPML instead).
  static Playlist? parseOpml(String body, {String? id}) {
    final doc = XmlDocument.parse(body);
    final tracks = <Track>[];
    for (final e in doc.findAllElements('outline')) {
      final url = e.getAttribute('url');
      if (url == null || url.isEmpty) continue;
      final title = e.getAttribute('title') ?? e.getAttribute('text') ?? url;
      tracks.add(
        Track(
          id: 'opml:$url',
          title: title,
          subtitle: e.getAttribute('subtitle') ?? '',
          uri: url,
          artwork: e.getAttribute('artwork'),
          source: isHttpUri(url) ? TrackSource.podcast : TrackSource.local,
          durationSec: int.tryParse(e.getAttribute('durationSec') ?? ''),
        ),
      );
    }
    if (tracks.isEmpty) return null;
    final name =
        doc
            .findAllElements('head')
            .firstOrNull
            ?.findElements('title')
            .firstOrNull
            ?.innerText
            .trim() ??
        'Imported playlist';
    return Playlist(
      id: id ?? 'playlist:${DateTime.now().millisecondsSinceEpoch}',
      name: name.isEmpty ? 'Imported playlist' : name,
      tracks: tracks,
    );
  }
}

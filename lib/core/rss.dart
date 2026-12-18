import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'i18n.dart';
import 'models.dart';
import 'text_decode.dart';

/// Podcast RSS parsing (open feeds incl. Xiaoyuzhou-style) + OPML.
/// Friendly RSS failure: never surface raw XmlParserException /
/// SocketException text to the user (xyzfm returns a 403 HTML page
/// after redirect, which used to show "XmlParserException: ...").
class RssException implements Exception {
  RssException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Rss {
  static Future<Subscription> fetch(String feedUrl) async {
    final http.Response res;
    try {
      res = await http.get(Uri.parse(feedUrl), headers: {
        'User-Agent': 'Earstash/0.2 (podcast client)',
        'Accept': 'application/rss+xml, application/xml, text/xml',
      }).timeout(const Duration(seconds: 20));
    } on RssException {
      rethrow;
    } catch (_) {
      throw RssException(L.t('rss_network_error'));
    }
    // Decode from bytes: res.body falls back to latin1 when the CDN
    // omits charset, which mangled UTF-8 titles (Isnâ€™t).
    final body = TextDecode.decodeBytes(res.bodyBytes,
        contentType: res.headers['content-type']);
    validateResponse(res.statusCode, res.headers['content-type'], body);
    return parse(feedUrl, body);
  }

  /// Reject non-feed responses before XML parsing: HTTP errors,
  /// HTML pages (403/region-block interstitials served with 200
  /// after redirect), and empty bodies.
  static void validateResponse(int statusCode, String? contentType, String body) {
    if (statusCode != 200) {
      throw RssException(
          L.t('rss_http_error').replaceAll('{code}', '$statusCode'));
    }
    final head = body.trimLeft().toLowerCase();
    final ct = (contentType ?? '').toLowerCase();
    // Body sniffing wins over Content-Type: QingtingFM serves real
    // RSS XML as text/html (papi.qingting.fm), which used to be
    // rejected as "not RSS" so its shows could never open/play.
    final looksXml = head.startsWith('<?xml') ||
        head.startsWith('<rss') ||
        head.startsWith('<feed') ||
        head.contains('<channel>');
    final looksHtml = !looksXml &&
        (head.startsWith('<!doctype html') ||
            head.startsWith('<html') ||
            ct.contains('text/html'));
    if (head.isEmpty || looksHtml) {
      throw RssException(L.t('rss_not_feed'));
    }
  }

  static Subscription parse(String feedUrl, String body) {
    validateResponse(200, null, body);
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(body);
    } on XmlException {
      throw RssException(L.t('rss_bad_xml'));
    }
    final channel = doc.findAllElements('channel').firstOrNull;
    if (channel == null) throw RssException(L.t('rss_no_channel'));
    String? textOf(XmlElement parent, String name) =>
        parent.findElements(name).firstOrNull?.innerText.trim();
    String? itunesImage(XmlElement parent) {
      for (final e in parent.childElements) {
        if (e.name.local == 'image' && e.getAttribute('href') != null) {
          return e.getAttribute('href');
        }
      }
      return null;
    }

    final title = TextDecode.repair(textOf(channel, 'title') ?? feedUrl);
    final artwork = itunesImage(channel) ??
        channel
            .findElements('image')
            .firstOrNull
            ?.findElements('url')
            .firstOrNull
            ?.innerText
            .trim();
    final episodes = <Episode>[];
    for (final item in channel.findElements('item')) {
      final url = _bestAudioUrl(item, feedUrl);
      if (url == null) continue;
      final transcripts = <TranscriptRef>[
        for (final e in item.childElements)
          if (e.name.local == 'transcript' &&
              (e.getAttribute('url') ?? '').isNotEmpty)
            TranscriptRef(
              url: e.getAttribute('url')!,
              type: e.getAttribute('type'),
              language: e.getAttribute('language'),
            ),
      ];
      episodes.add(Episode(
        guid: textOf(item, 'guid') ?? url,
        title: TextDecode.repair(textOf(item, 'title') ?? 'Untitled'),
        audioUrl: url,
        artwork: itunesImage(item) ?? artwork,
        published: _parseDate(textOf(item, 'pubDate')),
        durationSec: _parseDuration(_itunesText(item, 'duration')),
        transcripts: transcripts,
      ));
    }
    String? clean(String? v) {
      final t = v?.replaceAll(RegExp(r'<[^>]*>'), ' ').trim();
      return (t == null || t.isEmpty) ? null : TextDecode.repair(t);
    }

    String? category;
    for (final e in channel.childElements) {
      if (e.name.local == 'category') {
        category = e.getAttribute('text') ?? clean(e.innerText);
        if (category != null && category.isNotEmpty) break;
      }
    }
    return Subscription(
      feedUrl: feedUrl,
      title: title,
      artwork: artwork,
      episodes: episodes,
      description: clean(_itunesText(channel, 'summary') ??
          textOf(channel, 'description')),
      author: clean(_itunesText(channel, 'author') ??
          textOf(channel, 'author') ??
          textOf(channel, 'managingEditor')),
      language: clean(textOf(channel, 'language')),
      category: clean(category),
      fetchedAt: DateTime.now(),
    );
  }

  static const _audioExts = {
    '.mp3',
    '.m4a',
    '.m4b',
    '.aac',
    '.ogg',
    '.oga',
    '.opus',
    '.wav',
    '.flac',
    '.wma',
    '.aiff',
    '.aif',
  };

  /// Best playable audio URL among all enclosures and
  /// media:content entries (incl. inside media:group). Feeds in the
  /// wild put a video/image enclosure first, label audio as
  /// application/octet-stream or leave type empty, and use relative
  /// URLs — taking the first enclosure dropped/mis-picked those.
  static String? _bestAudioUrl(XmlElement item, String feedUrl) {
    final base = Uri.tryParse(feedUrl.trim());
    String? best;
    var bestScore = -1;
    for (final e in item.descendants.whereType<XmlElement>()) {
      final local = e.name.local;
      final isEnclosure = local == 'enclosure';
      final isMedia = local == 'content'; // media:content
      final isLink = local == 'link' &&
          (e.getAttribute('rel')?.trim().toLowerCase() == 'enclosure');
      if (!isEnclosure && !isMedia && !isLink) continue;
      final raw =
          (e.getAttribute('url') ?? e.getAttribute('href') ?? '').trim();
      if (raw.isEmpty) continue;
      final resolved = _resolveUrl(raw, base);
      if (resolved == null) continue;
      final score = _audioScore(
        uri: resolved,
        type: (e.getAttribute('type') ?? '').trim().toLowerCase(),
        medium: (e.getAttribute('medium') ?? '').trim().toLowerCase(),
        bitrate: int.tryParse(e.getAttribute('bitrate') ?? ''),
        isEnclosure: isEnclosure,
      );
      if (score != null && score > bestScore) {
        bestScore = score;
        best = resolved.toString();
      }
    }
    return best;
  }

  static Uri? _resolveUrl(String raw, Uri? base) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return null;
    final resolved = uri.hasScheme
        ? uri
        : (base != null && base.hasScheme ? base.resolve(raw) : uri);
    if (resolved.scheme != 'http' && resolved.scheme != 'https') {
      return null;
    }
    if (resolved.host.isEmpty) return null;
    // QingtingFM enclosures are http signed URLs; the same signed
    // URL serves fine over https (Range-verified), and cleartext
    // http is what some player backends refuse. Upgrade at parse.
    if (resolved.scheme == 'http' &&
        (resolved.host == 'qtfm.cn' || resolved.host.endsWith('.qtfm.cn'))) {
      return resolved.replace(scheme: 'https');
    }
    return resolved;
  }

  /// Expiry embedded in a signed enclosure URL, when recognizable:
  /// QingtingFM auth_key=HEXEPOCH-... (7 days from feed fetch).
  static DateTime? signedExpiry(String url) {
    final m = RegExp(r'auth_key=([0-9a-fA-F]{8})-').firstMatch(url);
    if (m == null) return null;
    final sec = int.tryParse(m.group(1)!, radix: 16);
    if (sec == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true);
  }

  /// A stored subscription needs a feed refresh before playing when
  /// its signed enclosures are expired / about to expire, or it was
  /// fetched long ago (unknown fetchedAt = legacy data, refresh).
  static bool needsRefresh(Subscription sub, {DateTime? now}) {
    if (sub.episodes.isEmpty) return true;
    final n = now ?? DateTime.now();
    for (final e in sub.episodes.take(5)) {
      final exp = signedExpiry(e.audioUrl);
      if (exp != null && exp.isBefore(n.add(const Duration(hours: 1)))) {
        return true;
      }
    }
    final f = sub.fetchedAt;
    return f == null || n.difference(f) > const Duration(hours: 12);
  }

  /// Null = not playable audio. Higher = preferred.
  static int? _audioScore({
    required Uri uri,
    required String type,
    required String medium,
    required int? bitrate,
    required bool isEnclosure,
  }) {
    final mime = type.split(';').first.trim();
    if (medium == 'video' || medium == 'image' || medium == 'document') {
      return null;
    }
    if (mime.startsWith('video/') ||
        mime.startsWith('image/') ||
        mime.startsWith('text/')) {
      return null;
    }
    final path = uri.path.toLowerCase();
    final hasAudioExt = _audioExts.any(path.endsWith);
    final int score;
    if (mime.startsWith('audio/') || mime == 'audio') {
      score = 100;
    } else if (medium == 'audio') {
      score = 95;
    } else if (mime == 'application/octet-stream' ||
        mime == 'binary/octet-stream') {
      score = hasAudioExt ? 90 : 70;
    } else if (mime.isEmpty) {
      score = hasAudioExt ? 85 : 60;
    } else if (hasAudioExt) {
      // e.g. application/mp3 mislabels.
      score = 80;
    } else {
      return null;
    }
    var total = score + (isEnclosure ? 5 : 0);
    if (uri.scheme == 'https') total += 2;
    // Prefer a meaningfully higher bitrate, but never let it beat a
    // clearly better-labelled candidate (cap below the tier gaps).
    if (bitrate != null && bitrate > 0) {
      total += (bitrate ~/ 64).clamp(0, 4);
    }
    return total;
  }

  /// Episode in a refreshed feed matching the one that failed to
  /// play: same guid first, else same (trimmed) title. Null when the
  /// episode is gone from the feed.
  static Episode? matchEpisode(
    List<Episode> episodes, {
    required String guid,
    required String title,
  }) {
    final g = guid.trim();
    if (g.isNotEmpty) {
      for (final e in episodes) {
        if (e.guid.trim() == g) return e;
      }
    }
    final t = title.trim();
    if (t.isNotEmpty) {
      for (final e in episodes) {
        if (e.title.trim() == t) return e;
      }
    }
    return null;
  }

  /// Feeds disagree on episode order: podcasts list newest first,
  /// audiobook albums list chapter 1 first (both verified in the
  /// catalog audit). "Next episode" must mean chronologically next
  /// either way, so the play queue is normalized to oldest-first.
  /// Majority of dated adjacent pairs decides; undated feeds keep
  /// their listed order (album chapter order).
  static bool isNewestFirst(List<Episode> episodes) {
    var desc = 0, asc = 0;
    DateTime? prev;
    for (final e in episodes) {
      final d = e.published;
      if (d == null) continue;
      if (prev != null) {
        if (d.isBefore(prev)) desc++;
        if (d.isAfter(prev)) asc++;
      }
      prev = d;
    }
    return desc > asc;
  }

  /// Episodes oldest-first plus the remapped index of the tapped
  /// episode, for building a next/previous-correct play queue.
  static ({List<Episode> episodes, int index}) chronologicalQueue(
    List<Episode> episodes,
    int index,
  ) {
    if (!isNewestFirst(episodes)) return (episodes: episodes, index: index);
    return (
      episodes: episodes.reversed.toList(),
      index: episodes.length - 1 - index,
    );
  }

  static String? _itunesText(XmlElement item, String local) {
    for (final e in item.childElements) {
      if (e.name.local == local) return e.innerText.trim();
    }
    return null;
  }

  static int? _parseDuration(String? s) {
    if (s == null || s.isEmpty) return null;
    final n = int.tryParse(s);
    if (n != null) return n;
    final parts = s.split(':').map(int.tryParse).toList();
    if (parts.any((e) => e == null)) return null;
    var sec = 0;
    for (final p in parts) {
      sec = sec * 60 + p!;
    }
    return sec;
  }

  static DateTime? _parseDate(String? s) {
    if (s == null) return null;
    return DateTime.tryParse(s) ?? _rfc822(s);
  }

  static DateTime? _rfc822(String s) {
    const months = {
      'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6,
      'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
    };
    final m = RegExp(
            r'(\d{1,2})\s+(\w{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})')
        .firstMatch(s);
    if (m == null) return null;
    final mon = months[m.group(2)];
    if (mon == null) return null;
    return DateTime.utc(
      int.parse(m.group(3)!), mon, int.parse(m.group(1)!),
      int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!),
    );
  }
}

class Opml {
  static List<({String title, String feedUrl})> parse(String body) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(body);
    } on XmlException {
      throw RssException(L.t('rss_bad_xml'));
    }
    final out = <({String title, String feedUrl})>[];
    for (final e in doc.findAllElements('outline')) {
      final url = e.getAttribute('xmlUrl');
      if (url == null || url.isEmpty) continue;
      out.add((
        title: e.getAttribute('title') ?? e.getAttribute('text') ?? url,
        feedUrl: url,
      ));
    }
    return out;
  }

  static String export(List<Subscription> subs) {
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element('opml', nest: () {
      b.attribute('version', '2.0');
      b.element('head', nest: () {
        b.element('title', nest: 'Earstash subscriptions');
      });
      b.element('body', nest: () {
        for (final s in subs) {
          b.element('outline', nest: () {
            b.attribute('type', 'rss');
            b.attribute('text', s.title);
            b.attribute('title', s.title);
            b.attribute('xmlUrl', s.feedUrl);
          });
        }
      });
    });
    return b.buildDocument().toXmlString(pretty: true);
  }
}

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
    final looksHtml = head.startsWith('<!doctype html') ||
        head.startsWith('<html') ||
        ct.contains('text/html');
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
      final enclosure = item.findElements('enclosure').firstOrNull;
      final url = enclosure?.getAttribute('url');
      if (url == null || url.isEmpty) continue;
      final type = enclosure?.getAttribute('type') ?? '';
      if (type.isNotEmpty && !type.startsWith('audio')) continue;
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
    return Subscription(
        feedUrl: feedUrl, title: title, artwork: artwork, episodes: episodes);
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

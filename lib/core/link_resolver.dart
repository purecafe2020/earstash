import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'i18n.dart';
import 'models.dart';

/// Link -> audio track. Public links only, user's own link.
/// Closed/paywalled platforms are refused honestly, never parsed:
/// 番茄 / 喜马拉雅 / 网易云 VIP / QQ音乐 VIP etc. No login state is
/// read or stored; Bilibili guest buvid is memory-only.
enum LinkKind {
  bilibili,
  youtube,
  feed,
  directAudio,
  publicPage,
  applePodcasts,
  closed,
  unsupported,
}

class LinkResolver {
  static const _closedHosts = [
    'fanqie',
    'fqnovel',
    'music.163.com',
    'y.qq.com',
    'kugou',
    'kuwo',
    'migu',
    'qidian',
    'jjwxc',
  ];

  static bool isClosed(String url) =>
      _closedHosts.any((h) => url.toLowerCase().contains(h));

  static String? extractUrl(String input) =>
      RegExp(r'https?://[^\s，。；、）】]+').firstMatch(input)?.group(0);

  /// Pure classifier (unit-tested): what route a pasted input takes.
  static LinkKind classify(String input) {
    final url = extractUrl(input.trim());
    // Bare BV id pasted without a URL.
    if (url == null) {
      return RegExp(r'BV[0-9A-Za-z]{10}').hasMatch(input)
          ? LinkKind.bilibili
          : LinkKind.unsupported;
    }
    if (isClosed(url)) return LinkKind.closed;
    final uri = Uri.tryParse(url);
    if (uri == null) return LinkKind.unsupported;
    final host = uri.host.toLowerCase();
    if (host.contains('bilibili.com') || host == 'b23.tv') {
      return LinkKind.bilibili;
    }
    if (host.contains('youtube.com') ||
        host == 'youtu.be' ||
        host.contains('youtube-nocookie.com')) {
      return LinkKind.youtube;
    }
    // Public pages exposing og:audio (no login): Xiaoyuzhou
    // episode/podcast, Ximalaya public free episode (/sound/).
    // Ximalaya albums/paywalled stay closed below.
    if (host.contains('xiaoyuzhoufm.com')) return LinkKind.publicPage;
    if (host.contains('ximalaya.com')) {
      if (uri.path.toLowerCase().endsWith('.xml')) return LinkKind.feed;
      return uri.path.contains('/sound/')
          ? LinkKind.publicPage
          : LinkKind.closed;
    }
    if (host == 'podcasts.apple.com') return LinkKind.applePodcasts;
    // Public RSS hosted on those domains is still a feed
    // (e.g. feeds.soundcloud.com/.../sounds.rss).
    if (looksLikeFeed(url) &&
        (host.startsWith('feeds.') || url.contains('.rss'))) {
      return LinkKind.feed;
    }
    // Spotify/Douyin/Yunting/SoundCloud: no public full audio
    // (preview only / video / login) -> honest unsupported.
    if (host.contains('spotify.com') ||
        host.contains('douyin.com') ||
        host.contains('soundcloud.com') ||
        host.contains('yunting') ||
        host.contains('radio.cn') ||
        host.contains('yangshipin.cn') ||
        host.contains('cnr.cn')) {
      return LinkKind.unsupported;
    }
    final path = uri.path.toLowerCase();
    if (RegExp(r'\.(mp3|m4a|aac|flac|ogg|opus|wav|m4b)$').hasMatch(path)) {
      return LinkKind.directAudio;
    }
    if (looksLikeFeed(url)) return LinkKind.feed;
    return LinkKind.unsupported;
  }

  static bool looksLikeFeed(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return url.contains('.xml') ||
        url.contains('/feed') ||
        url.contains('rss') ||
        host.startsWith('feeds.') ||
        host.startsWith('rss.') ||
        host.startsWith('feed.') ||
        url.contains('/podcast') ||
        url.contains('feed.xyzfm.space') ||
        host.contains('streamguys'); // SBS podcast RSS host
  }

  static Future<Track> resolve(String input) async {
    switch (classify(input)) {
      case LinkKind.closed:
        throw Exception(L.t('closed_platform'));
      case LinkKind.bilibili:
        return _bilibili(extractUrl(input) ?? input.trim());
      case LinkKind.youtube:
        return _youtube(extractUrl(input)!);
      case LinkKind.directAudio:
        final url = extractUrl(input)!;
        final name = Uri.parse(url).pathSegments.lastOrNull ?? url;
        return Track(
          id: 'direct:$url',
          title: Uri.decodeComponent(name),
          subtitle: Uri.parse(url).host,
          uri: url,
          source: TrackSource.link,
          headers: const {'User-Agent': _ua},
        );
      case LinkKind.publicPage:
        return _publicPage(extractUrl(input)!);
      case LinkKind.applePodcasts:
        return _applePodcasts(extractUrl(input)!);
      case LinkKind.feed:
      case LinkKind.unsupported:
        throw Exception(L.t('unsupported_link'));
    }
  }

  /// Full episode list for multi-part / collection links.
  /// Bilibili 分P and 合集 (ugc_season) return every part as a lazy
  /// track (empty uri + sourceUrl, resolved on play so signed URLs
  /// never expire in queue); the requested part is resolved eagerly
  /// and [start] points at it. Other kinds: single track, start 0.
  static Future<({List<Track> tracks, int start})> resolveAll(
      String input) async {
    if (classify(input) != LinkKind.bilibili) {
      return (tracks: [await resolve(input)], start: 0);
    }
    return _bilibiliAll(extractUrl(input) ?? input.trim());
  }

  // ---- Public page og:audio (Xiaoyuzhou / Ximalaya free) ----
  // Only metadata the page itself publishes to anonymous visitors.
  // No login, no paywall bypass: if og:audio is absent we refuse.
  static String? _og(String html, String prop) {
    final patterns = [
      RegExp('property="og:$prop"[^>]*content="([^"]*)"'),
      RegExp('content="([^"]*)"[^>]*property="og:$prop"'),
      RegExp('name="og:$prop"[^>]*content="([^"]*)"'),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(html);
      if (m != null && m.group(1)!.isNotEmpty) {
        return _unescapeHtml(m.group(1)!);
      }
    }
    return null;
  }

  static String _unescapeHtml(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  /// Pure parser (unit-tested): public page HTML -> track.
  /// Xiaoyuzhou podcast pages have no og:audio; their public
  /// __NEXT_DATA__ lists episode mp3s, first = latest episode.
  static Track? parsePublicPage(String url, String html) {
    var audio = _og(html, 'audio');
    if (audio == null && url.contains('xiaoyuzhoufm.com')) {
      audio = RegExp(r'https://media\.xyzcdn\.net/[^"\\ ]+\.mp3')
          .firstMatch(html)
          ?.group(0);
    }
    if (audio == null || audio.isEmpty) return null;
    final host = Uri.tryParse(url)?.host ?? '';
    return Track(
      id: 'page:$url',
      title: _og(html, 'title') ?? url,
      subtitle: host.contains('xiaoyuzhou')
          ? '小宇宙'
          : host.contains('ximalaya')
          ? '喜马拉雅'
          : host,
      uri: audio,
      artwork: _og(html, 'image'),
      source: TrackSource.link,
      headers: const {'User-Agent': _ua},
    );
  }

  static Future<Track> _publicPage(String url) async {
    final http.Response res;
    try {
      res = await http
          .get(
            Uri.parse(url),
            headers: {'User-Agent': _biliUa, 'Accept': 'text/html'},
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw Exception(L.t('public_page_failed'));
    }
    if (res.statusCode != 200) {
      throw Exception(L.t('public_page_failed'));
    }
    final track = parsePublicPage(
      url,
      utf8.decode(res.bodyBytes, allowMalformed: true),
    );
    if (track == null) throw Exception(L.t('public_page_failed'));
    return track;
  }

  // ---- Apple Podcasts via public iTunes lookup API ----
  // Episode link (?i=<episodeId>) or podcast link (id<showId>,
  // latest episode). episodeUrl is the public RSS enclosure.
  static Track? parseAppleLookup(String url, String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final results = decoded['results'];
    if (results is! List) return null;
    for (final r in results) {
      if (r is Map &&
          r['kind'] == 'podcast-episode' &&
          (r['episodeUrl'] as String?)?.isNotEmpty == true) {
        return Track(
          id: 'apple:${r['trackId']}',
          title: (r['trackName'] as String?) ?? url,
          subtitle: (r['collectionName'] as String?) ?? 'Apple Podcasts',
          uri: r['episodeUrl'] as String,
          artwork: r['artworkUrl600'] as String?,
          source: TrackSource.link,
          headers: const {'User-Agent': _ua},
        );
      }
    }
    return null;
  }

  static Future<Track> _applePodcasts(String url) async {
    final uri = Uri.parse(url);
    final episodeId = uri.queryParameters['i'];
    final showId = RegExp(r'id(\d+)').firstMatch(uri.path)?.group(1);
    final lookup = episodeId != null
        ? 'https://itunes.apple.com/lookup?id=$episodeId'
        : showId != null
        ? 'https://itunes.apple.com/lookup?id=$showId&entity=podcastEpisode&limit=1'
        : null;
    if (lookup == null) throw Exception(L.t('public_page_failed'));
    final http.Response res;
    try {
      res = await http
          .get(Uri.parse(lookup), headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw Exception(L.t('public_page_failed'));
    }
    final track = res.statusCode == 200
        ? parseAppleLookup(
            url,
            utf8.decode(res.bodyBytes, allowMalformed: true),
          )
        : null;
    if (track == null) throw Exception(L.t('public_page_failed'));
    return track;
  }

  // ---- Bilibili: guest buvid + WBI-signed playurl, DASH best audio ----
  // Unsigned playurl now commonly returns -412 (risk control) or an
  // empty dash; the signed route is the same one ScreenBridge uses.
  static String? _buvid3;
  static String? _buvid4;
  static String? _mixinKey;
  static DateTime? _keyAt;

  static const _biliUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static Map<String, String> get _biliHeaders => {
    'User-Agent': _biliUa,
    'Referer': 'https://www.bilibili.com',
    if (_buvid3 != null) 'Cookie': 'buvid3=$_buvid3; buvid4=${_buvid4 ?? ''}',
  };

  /// One playable part of a Bilibili video/collection (pure parse).
  static List<({String bvid, Object cid, String title, int? durationSec, String? pic, int page})>
      biliParts(Map<String, dynamic> data) {
    final out = <({String bvid, Object cid, String title, int? durationSec, String? pic, int page})>[];
    final seen = <String>{};
    void add(String bvid, Object? cid, String title, int? dur, String? pic, int page) {
      if (cid == null || bvid.isEmpty) return;
      if (!seen.add('$bvid:$cid')) return;
      out.add((bvid: bvid, cid: cid, title: title, durationSec: dur, pic: pic, page: page));
    }

    void addVideo(Map<String, dynamic> v, String fallbackTitle) {
      final bvid = (v['bvid'] as String?) ?? '';
      final arc = v['arc'] is Map ? Map<String, dynamic>.from(v['arc'] as Map) : null;
      final title = (arc?['title'] as String?) ?? (v['title'] as String?) ?? fallbackTitle;
      final pic = (arc?['pic'] as String?) ?? (v['pic'] as String?);
      final pages = (v['pages'] as List?) ?? const [];
      if (pages.length > 1) {
        for (var i = 0; i < pages.length; i++) {
          final pg = Map<String, dynamic>.from(pages[i] as Map);
          final part = (pg['part'] as String?) ?? '';
          add(bvid, pg['cid'],
              part.isEmpty || part == title ? title : '$title · $part',
              pg['duration'] as int?, pic, i + 1);
        }
      } else if (pages.length == 1) {
        final pg = Map<String, dynamic>.from(pages.first as Map);
        add(bvid, pg['cid'] ?? v['cid'], title,
            pg['duration'] as int? ?? arc?['duration'] as int? ?? v['duration'] as int?,
            pic, 1);
      } else {
        add(bvid, v['cid'], title,
            arc?['duration'] as int? ?? v['duration'] as int?, pic, 1);
      }
    }

    // 合集/系列: ugc_season sections -> episodes (each its own BV,
    // possibly multi-part itself). This is the 鬼吹灯8部合集 case:
    // view.pages only had the first video's parts, queue showed 1.
    final season = data['ugc_season'] is Map
        ? Map<String, dynamic>.from(data['ugc_season'] as Map)
        : null;
    final sections = (season?['sections'] as List?) ?? const [];
    for (final sec in sections) {
      final episodes =
          (Map<String, dynamic>.from(sec as Map)['episodes'] as List?) ?? const [];
      for (final ep in episodes) {
        addVideo(Map<String, dynamic>.from(ep as Map),
            (data['title'] as String?) ?? '');
      }
    }
    if (out.length > 1) return out;
    out.clear();
    seen.clear();
    addVideo(data, (data['title'] as String?) ?? '');
    return out;
  }

  static Future<({List<Track> tracks, int start})> _bilibiliAll(
      String input) async {
    var target = input;
    if (input.contains('b23.tv')) {
      final real = await _followRedirects(input);
      if (real != null) target = real;
    }
    final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(target)?.group(0);
    final av = RegExp(r'/video/av(\d+)').firstMatch(target)?.group(1);
    if (bv == null && av == null) {
      throw Exception('Bilibili: no BV/av id in link ($target)');
    }
    await _ensureBuvid();
    final view = await _biliJson(
      Uri.https('api.bilibili.com', '/x/web-interface/view',
          bv != null ? {'bvid': bv} : {'aid': av!}),
    );
    _checkBiliCode(view, 'view');
    final data = view['data'] as Map<String, dynamic>;
    final parts = biliParts(data);
    if (parts.isEmpty) throw Exception('Bilibili: no playable parts');
    // Start at the linked video/part, not blindly at episode 1.
    final pParam =
        int.tryParse(Uri.tryParse(target)?.queryParameters['p'] ?? '') ?? 1;
    var start = parts.indexWhere(
        (e) => (bv == null || e.bvid == bv) && e.page == pParam);
    if (start < 0) start = parts.indexWhere((e) => e.bvid == bv);
    if (start < 0) start = 0;
    final tracks = <Track>[
      for (var i = 0; i < parts.length; i++)
        Track(
          id: 'bili:${parts[i].bvid}:${parts[i].cid}',
          title: parts.length > 1
              ? '${i + 1}. ${parts[i].title}'
              : parts[i].title,
          subtitle: parts.length > 1
              ? 'Bilibili · ${i + 1}/${parts.length}'
              : 'Bilibili',
          uri: '',
          artwork: parts[i].pic ?? data['pic'] as String?,
          source: TrackSource.link,
          durationSec: parts[i].durationSec,
          headers: const {
            'Referer': 'https://www.bilibili.com',
            'User-Agent': _biliUa,
          },
          sourceUrl:
              'https://www.bilibili.com/video/${parts[i].bvid}?p=${parts[i].page}',
        ),
    ];
    // Resolve the start part eagerly so play/add fails honestly now,
    // not after queueing; the rest stay lazy.
    tracks[start] = await _biliTrack(parts[start], tracks[start]);
    return (tracks: tracks, start: start);
  }

  static Future<Track> _biliTrack(
      ({String bvid, Object cid, String title, int? durationSec, String? pic, int page}) part,
      Track lazy) async {
    final play = await _biliPlayUrl(part.bvid, part.cid);
    final dash = (play['data'] as Map<String, dynamic>?)?['dash']
        as Map<String, dynamic>?;
    final audios = ((dash?['audio'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((a) => (a['baseUrl'] ?? a['base_url']) != null)
        .toList()
      ..sort((a, b) => ((b['bandwidth'] as num?) ?? 0)
          .compareTo((a['bandwidth'] as num?) ?? 0));
    if (audios.isEmpty) {
      throw Exception(
          'Bilibili: no audio stream returned (login/member/region content is not bypassed)');
    }
    final best = audios.first;
    // backupUrl mirrors: keep as sourceUrl fallback handled by
    // re-resolve; primary first.
    return Track(
      id: lazy.id,
      title: lazy.title,
      subtitle: lazy.subtitle,
      uri: (best['baseUrl'] ?? best['base_url']) as String,
      artwork: lazy.artwork,
      source: TrackSource.link,
      durationSec: lazy.durationSec,
      headers: lazy.headers,
      sourceUrl: lazy.sourceUrl,
    );
  }

  static Future<Track> _bilibili(String input) async {
    final all = await _bilibiliAll(input);
    return all.tracks[all.start];
  }

  static Future<Map<String, dynamic>> _biliPlayUrl(
    String bvid,
    Object? cid,
  ) async {
    // Signed first; unsigned as fallback with its own diagnostic.
    try {
      final mixin = await _ensureMixinKey();
      final signed = wbiSign(
        {'bvid': bvid, 'cid': '$cid', 'fnval': 16, 'fnver': 0, 'fourk': 1},
        mixin,
        wtsSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      final json = await _biliJson(
        Uri.https('api.bilibili.com', '/x/player/wbi/playurl', signed),
      );
      _checkBiliCode(json, 'wbi/playurl');
      return json;
    } catch (signedError) {
      final json = await _biliJson(
        Uri.https('api.bilibili.com', '/x/player/playurl', {
          'bvid': bvid,
          'cid': '$cid',
          'fnval': '16',
          'fourk': '1',
        }),
      );
      _checkBiliCode(json, 'playurl (signed failed: $signedError)');
      return json;
    }
  }

  static void _checkBiliCode(Map<String, dynamic> json, String where) {
    final code = json['code'] as int? ?? -1;
    if (code == 0 && json['data'] != null) return;
    throw Exception(switch (code) {
      -412 =>
        'Bilibili risk control (-412) at $where; retry later or another network',
      -404 || 62002 => 'Bilibili video not found/private (-404) at $where',
      -403 => 'Bilibili refused access (-403) at $where',
      _ => 'Bilibili $where error code $code: ${json['message'] ?? ''}',
    });
  }

  static Future<void> _ensureBuvid() async {
    if (_buvid3 != null) return;
    try {
      final json = await _biliJson(
        Uri.parse('https://api.bilibili.com/x/frontend/finger/spi'),
      );
      final data = json['data'] as Map<String, dynamic>?;
      _buvid3 = data?['b_3'] as String?;
      _buvid4 = data?['b_4'] as String?;
    } catch (_) {
      // Guest fingerprint is best-effort.
    }
  }

  static Future<String> _ensureMixinKey() async {
    final at = _keyAt;
    if (_mixinKey != null &&
        at != null &&
        DateTime.now().difference(at) < const Duration(hours: 3)) {
      return _mixinKey!;
    }
    final json = await _biliJson(
      Uri.parse('https://api.bilibili.com/x/web-interface/nav'),
    );
    final wbi =
        (json['data'] as Map<String, dynamic>?)?['wbi_img']
            as Map<String, dynamic>?;
    final img = wbi?['img_url'] as String?;
    final sub = wbi?['sub_url'] as String?;
    if (img == null || sub == null) {
      throw Exception('Bilibili: no WBI key from nav');
    }
    _mixinKey = wbiMixinKey(_keyFromUrl(img), _keyFromUrl(sub));
    _keyAt = DateTime.now();
    return _mixinKey!;
  }

  static String _keyFromUrl(String url) => url.split('/').last.split('.').first;

  static const _mixinTab = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
    37,
    48,
    7,
    16,
    24,
    55,
    40,
    61,
    26,
    17,
    0,
    1,
    60,
    51,
    30,
    4,
    22,
    25,
    54,
    21,
    56,
    59,
    6,
    63,
    57,
    62,
    11,
    36,
    20,
    34,
    44,
    52,
  ];

  /// WBI mixin key (pure, unit-tested; same spec as ScreenBridge).
  static String wbiMixinKey(String imgKey, String subKey) {
    final raw = imgKey + subKey;
    final sb = StringBuffer();
    for (final i in _mixinTab) {
      if (i < raw.length) sb.write(raw[i]);
    }
    final s = sb.toString();
    return s.length > 32 ? s.substring(0, 32) : s;
  }

  /// WBI sign params (pure, unit-tested).
  static Map<String, String> wbiSign(
    Map<String, Object> params,
    String mixinKey, {
    required int wtsSeconds,
  }) {
    final all = <String, String>{
      for (final e in params.entries)
        e.key: '${e.value}'.replaceAll(RegExp(r"[!'()*]"), ''),
      'wts': '$wtsSeconds',
    };
    final keys = all.keys.toList()..sort();
    final query = keys
        .map((k) => '$k=${Uri.encodeComponent(all[k]!)}')
        .join('&');
    return {
      ...all,
      'w_rid': md5.convert(utf8.encode(query + mixinKey)).toString(),
    };
  }

  static Future<Map<String, dynamic>> _biliJson(Uri uri) async {
    final res = await http
        .get(uri, headers: _biliHeaders)
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Bilibili HTTP ${res.statusCode} (${uri.path})');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  static Future<String?> _followRedirects(String url) async {
    var current = Uri.parse(url);
    for (var i = 0; i < 3; i++) {
      try {
        final req = http.Request('GET', current)
          ..followRedirects = false
          ..headers['User-Agent'] = _biliUa;
        final res = await http.Response.fromStream(
          await req.send().timeout(const Duration(seconds: 10)),
        );
        final loc = res.headers['location'];
        if (res.statusCode >= 300 && res.statusCode < 400 && loc != null) {
          current = current.resolve(loc);
          continue;
        }
        return current.toString();
      } catch (_) {
        return null;
      }
    }
    return current.toString();
  }

  // ---- YouTube: multi-client Innertube, audio-only adaptive format ----
  // Single ANDROID client (old code) now often returns LOGIN_REQUIRED /
  // ciphered-only formats. Order matches ScreenBridge: VISIONOS first
  // (no cipher/PO token), then ANDROID, IOS, WEB_EMBEDDED.
  static const _ytClients = <_YtClient>[
    // ANDROID first: 2026-12-18 live check VISIONOS/IOS returned
    // LOGIN_REQUIRED (bot-check) while ANDROID returned direct
    // audio URLs; others stay as fallbacks for other egresses.
    _YtClient(
      'ANDROID',
      '3',
      '20.10.38',
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
      {'osName': 'Android', 'osVersion': '11', 'androidSdkVersion': 30},
    ),
    _YtClient(
      'VISIONOS',
      '101',
      '1.02',
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
      {
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
      },
    ),
    _YtClient(
      'IOS',
      '5',
      '20.10.4',
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)',
      {
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '18.2.22C152',
      },
    ),
    _YtClient(
      'WEB_EMBEDDED_PLAYER',
      '56',
      '1.20250219.01.00',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.6099.230 Safari/537.36',
      {},
      embed: true,
    ),
  ];

  static Future<Track> _youtube(String url) async {
    final id = ytVideoId(url);
    if (id == null) throw Exception('YouTube: no video id in link');
    final failures = <String>[];
    for (final client in _ytClients) {
      try {
        return await _youtubeViaClient(id, client);
      } catch (e) {
        failures.add('${client.name}: $e');
      }
    }
    throw Exception(
      'YouTube resolve failed on all clients — ${failures.join(' | ')}',
    );
  }

  static Future<Track> _youtubeViaClient(String id, _YtClient client) async {
    final res = await http
        .post(
          Uri.parse(
            'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
          ),
          headers: {
            'Content-Type': 'application/json',
            'User-Agent': client.ua,
            'X-Youtube-Client-Name': client.id,
            'X-Youtube-Client-Version': client.version,
            'Origin': 'https://www.youtube.com',
          },
          body: jsonEncode({
            'context': {
              'client': {
                'clientName': client.name,
                'clientVersion': client.version,
                'userAgent': client.ua,
                'hl': 'en',
                'gl': 'US',
                'timeZone': 'UTC',
                'utcOffsetMinutes': 0,
                ...client.fields,
              },
              if (client.embed)
                'thirdParty': {'embedUrl': 'https://www.youtube.com/'},
            },
            'videoId': id,
            'contentCheckOk': true,
            'racyCheckOk': true,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final playability = j['playabilityStatus'] as Map<String, dynamic>?;
    if (playability?['status'] != 'OK') {
      throw Exception(
        'not playable: ${playability?['status']} ${playability?['reason'] ?? ''}',
      );
    }
    final details = j['videoDetails'] as Map<String, dynamic>? ?? {};
    final streaming = j['streamingData'] as Map<String, dynamic>? ?? {};
    final formats =
        ((streaming['adaptiveFormats'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .where(
              (f) =>
                  (f['mimeType'] as String? ?? '').startsWith('audio/') &&
                  f['url'] != null,
            )
            .toList()
          ..sort((a, b) {
            final am = (a['mimeType'] as String).contains('mp4') ? 1 : 0;
            final bm = (b['mimeType'] as String).contains('mp4') ? 1 : 0;
            if (am != bm) return bm - am;
            return ((b['bitrate'] as num?) ?? 0).compareTo(
              (a['bitrate'] as num?) ?? 0,
            );
          });
    final thumbs =
        ((details['thumbnail'] as Map<String, dynamic>?)?['thumbnails']
            as List?) ??
        [];
    final artwork = thumbs.isEmpty
        ? null
        : (Map<String, dynamic>.from(thumbs.last as Map)['url'] as String?);
    if (formats.isNotEmpty) {
      // Probe formats in preference order (mp4 first: Windows
      // Media Foundation plays m4a, webm/opus often fails);
      // one bad format must not sink the whole client.
      Map<String, dynamic>? chosen;
      Object? lastErr;
      for (final f in formats.take(4)) {
        try {
          final probe = await http
              .get(
                Uri.parse(f['url'] as String),
                headers: {'User-Agent': client.ua, 'Range': 'bytes=0-1023'},
              )
              .timeout(const Duration(seconds: 10));
          if (probe.statusCode == 200 || probe.statusCode == 206) {
            chosen = f;
            break;
          }
          lastErr = 'audio URL HTTP ${probe.statusCode}';
        } catch (e) {
          lastErr = e;
        }
      }
      if (chosen == null) {
        throw Exception('$lastErr (network/proxy egress?)');
      }
      return Track(
        id: 'yt:$id',
        title: (details['title'] as String?) ?? id,
        subtitle: (details['author'] as String?) ?? 'YouTube',
        uri: chosen['url'] as String,
        artwork: artwork,
        source: TrackSource.link,
        durationSec: int.tryParse('${details['lengthSeconds'] ?? ''}'),
        // googlevideo checks the issuing client's UA; mismatch = 403.
        headers: {'User-Agent': client.ua},
        sourceUrl: 'https://www.youtube.com/watch?v=$id',
      );
    }
    final hls = streaming['hlsManifestUrl'] as String?;
    if (hls != null && hls.isNotEmpty) {
      return Track(
        id: 'yt:$id',
        title: (details['title'] as String?) ?? id,
        subtitle: (details['author'] as String?) ?? 'YouTube',
        uri: hls,
        artwork: artwork,
        source: TrackSource.link,
        durationSec: int.tryParse('${details['lengthSeconds'] ?? ''}'),
        headers: {'User-Agent': client.ua},
      );
    }
    throw Exception('no direct audio format (ciphered/DRM/live?)');
  }

  /// Pure video-id extraction (unit-tested).
  static String? ytVideoId(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    if (uri.host == 'youtu.be') {
      return uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
    }
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    final m = RegExp(r'/(?:shorts|live|embed|v)/([0-9A-Za-z_-]{6,})')
        .firstMatch(uri.path);
    return m?.group(1);
  }

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';
}

class _YtClient {
  const _YtClient(
    this.name,
    this.id,
    this.version,
    this.ua,
    this.fields, {
    this.embed = false,
  });
  final String name;
  final String id;
  final String version;
  final String ua;
  final Map<String, dynamic> fields;
  final bool embed;
}

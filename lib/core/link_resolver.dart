import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'i18n.dart';
import 'models.dart';
import 'web_bridge.dart';

/// Link -> audio track. Public links only, user's own link.
/// Closed/paywalled platforms are refused honestly, never parsed:
/// 番茄 / 喜马拉雅 / 网易云 VIP / QQ音乐 VIP etc. Bilibili guest
/// buvid is memory-only. YouTube: guest first; only when guest is
/// bot-checked (LOGIN_REQUIRED) AND the user has logged in with
/// their OWN account in Settings does parsing retry inside the
/// WebView session — the session never leaves the WebView, no
/// cookie is read/exported/stored/logged, and paid/private/
/// age-restricted content is never bypassed (honest error).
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
        .toList();
    if (audios.isEmpty) {
      throw Exception(
          'Bilibili: no audio stream returned (login/member/region content is not bypassed)');
    }
    final candidates = biliAudioCandidates(audios);
    return Track(
      id: lazy.id,
      title: lazy.title,
      subtitle: lazy.subtitle,
      uri: candidates.first,
      artwork: lazy.artwork,
      source: TrackSource.link,
      durationSec: lazy.durationSec,
      // CDN checks Referer: the video page itself, like the web
      // player (and yt-dlp) sends — bare domain is weaker.
      headers: {
        'Referer':
            'https://www.bilibili.com/video/${part.bvid}/?p=${part.page}',
        'User-Agent': _biliUa,
      },
      sourceUrl: lazy.sourceUrl,
      fallbackUris: candidates.skip(1).toList(),
    );
  }

  /// All DASH audio tiers as a host-diverse candidate chain (pure,
  /// unit-tested). A single mirror host can 403 for one egress
  /// (2026-12-18 device: upos-sz-mirrorhw 403 on ep2 while ep1
  /// played; VM probes of the same cid all 206) — the akamai
  /// backup and the other tiers (30232/30216) must be reachable
  /// candidates, not discarded. Order: mid tier first (speech,
  /// fast start), then high, then low; within a tier base then
  /// backups; dedupe by URL, cap the chain.
  static List<String> biliAudioCandidates(
      List<Map<String, dynamic>> audios) {
    int tierRank(Map<String, dynamic> a) {
      final bw = (a['bandwidth'] as num?)?.toInt() ?? 0;
      if (bw >= 50000 && bw <= 100000) return 0; // ~64-80k speech
      if (bw > 100000) return 1;
      return 2;
    }

    final sorted = [...audios]
      ..sort((a, b) => tierRank(a).compareTo(tierRank(b)));
    final out = <String>[];
    final seen = <String>{};
    for (final a in sorted) {
      final urls = <String>[
        '${a['baseUrl'] ?? a['base_url']}',
        ...(((a['backupUrl'] ?? a['backup_url']) as List?) ?? const [])
            .map((e) => '$e'),
      ];
      for (final u in urls) {
        if (u.startsWith('http') && seen.add(u)) out.add(u);
      }
    }
    return out.take(8).toList();
  }

  /// Drop guest fingerprint/WBI key so the next resolve re-rolls
  /// mirror assignment after an all-candidates 403.
  static void resetBiliGuest() {
    _buvid3 = null;
    _buvid4 = null;
    _mixinKey = null;
    _keyAt = null;
  }

  /// Resolve ONE lazy collection part directly by bvid+cid from its
  /// track id (`bili:<bvid>:<cid>`), skipping the view/season call.
  /// Next-episode used to re-run view+season expansion every time:
  /// extra requests invited -412 risk control and any failure was
  /// swallowed by queue rollback, so 下一集 silently stayed put.
  static Future<Track> resolveBiliPart(Track lazy) async {
    final m = RegExp(r'^bili:(BV[0-9A-Za-z]{10}):(\d+)$').firstMatch(lazy.id);
    if (m == null) return resolve(lazy.sourceUrl ?? lazy.id);
    await _ensureBuvid();
    return _biliTrack(
      (
        bvid: m.group(1)!,
        cid: m.group(2)!,
        title: lazy.title,
        durationSec: lazy.durationSec,
        pic: lazy.artwork,
        page: 1,
      ),
      lazy,
    );
  }

  static bool isBiliPartId(String id) =>
      RegExp(r'^bili:BV[0-9A-Za-z]{10}:\d+$').hasMatch(id);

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
        {'bvid': bvid, 'cid': '$cid', 'qn': 80, 'fnval': 4048, 'fnver': 0, 'fourk': 1},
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
          'qn': '80',
          'fnval': '4048',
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

  static Future<Map<String, dynamic>> _biliJson(Uri uri,
      {bool retried = false}) async {
    final res = await http
        .get(uri, headers: _biliHeaders)
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Bilibili HTTP ${res.statusCode} (${uri.path})');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(res.body);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! Map<String, dynamic>) {
      // Risk control serves an HTML captcha page with HTTP 200.
      // Refresh the guest buvid once and retry; then fail honestly
      // instead of leaking a raw FormatException.
      if (!retried) {
        _buvid3 = null;
        _buvid4 = null;
        _mixinKey = null;
        await _ensureBuvid();
        await Future<void>.delayed(const Duration(milliseconds: 600));
        return _biliJson(uri, retried: true);
      }
      throw Exception(
          'Bilibili risk control (captcha page) at ${uri.path}; retry later or another network');
    }
    if (decoded['code'] == -412 && !retried) {
      _buvid3 = null;
      _buvid4 = null;
      _mixinKey = null;
      await _ensureBuvid();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      return _biliJson(uri, retried: true);
    }
    return decoded;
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
  // Guest visitorData is essential: without it VISIONOS/IOS are
  // LOGIN_REQUIRED bot-checked on many egresses (ScreenBridge
  // 2026-12-15 device finding), ANDROID now returns ciphered-only
  // formats (VM 2026-12-18: OK but 0 direct audio). Order:
  // VISIONOS -> ANDROID_VR -> IOS -> TVHTML5 -> MWEB -> ANDROID ->
  // WEB_EMBEDDED. Total budget capped; per-client failures are
  // collected into the error so the user can send diagnostics.
  static const _ytClients = <_YtClient>[
    _YtClient(
      'VISIONOS', '101', '1.02',
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
      {'deviceMake': 'Apple', 'deviceModel': 'RealityDevice17,1', 'osName': 'visionOS', 'osVersion': '26.5.23O471'},
    ),
    _YtClient(
      'ANDROID_VR', '28', '1.65.10',
      'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
      {'deviceMake': 'Oculus', 'deviceModel': 'Quest 3', 'androidSdkVersion': 32, 'osName': 'Android', 'osVersion': '12L'},
    ),
    _YtClient(
      'IOS', '5', '21.26.4',
      'com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)',
      {'deviceMake': 'Apple', 'deviceModel': 'iPhone16,2', 'osName': 'iPhone', 'osVersion': '18.2.22C152'},
    ),
    _YtClient(
      'TVHTML5', '7', '7.20250219.14.00',
      'Mozilla/5.0 (SMART-TV; Linux; Tizen 6.5) AppleWebKit/537.36 (KHTML, like Gecko) 85.0.4183.93/6.5 TV Safari/537.36',
      {'deviceMake': 'Samsung', 'osName': 'Tizen', 'osVersion': '6.5'},
    ),
    _YtClient(
      'MWEB', '2', '2.20250219.01.00',
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1',
      {'deviceMake': 'Apple', 'osName': 'iPhone', 'osVersion': '18.2'},
    ),
    _YtClient(
      'ANDROID', '3', '21.26.364',
      'com.google.android.youtube/21.26.364 (Linux; U; Android 11) gzip',
      {'osName': 'Android', 'osVersion': '11', 'androidSdkVersion': 30},
    ),
    _YtClient(
      'WEB_EMBEDDED_PLAYER', '56', '1.20250219.01.00',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.6099.230 Safari/537.36',
      {}, embed: true,
    ),
  ];

  /// User confirmed own-account YouTube login in Settings
  /// (persisted as Store.ytLoginDone, synced here). Only gates
  /// the auth fallback below; the session itself lives solely
  /// in the device WebView.
  static bool ytLoginDone = false;

  /// Pure gate (unit-tested): retry with the user's own login
  /// only when guest parsing was bot-checked AND they opted in
  /// by logging in. Other failures (private/paid/region) never
  /// trigger the auth path.
  static bool shouldTryYtAuth(List<String> failures, bool loginDone) =>
      loginDone && failures.any((f) => f.contains('LOGIN_REQUIRED'));

  /// Auth client order: TV/MWEB accept cookie auth well and
  /// return direct audio formats; VISIONOS last (guest-first
  /// client, sometimes ignores auth).
  static const ytAuthClientNames = ['TVHTML5', 'MWEB', 'VISIONOS'];

  /// Pure JS builder (unit-tested): in-page Innertube player
  /// request carrying the WebView session (credentials:'include'
  /// — cookies are attached by the browser, never read by Dart).
  /// SAPISIDHASH Authorization is computed in-page from the
  /// page-readable SAPISID cookie when present (the value never
  /// leaves the page; only the player JSON comes back).
  static String ytAuthPlayerJs(String videoId, String clientName) {
    final client = _ytClients.firstWhere((c) => c.name == clientName);
    final body = jsonEncode({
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
      },
      'videoId': videoId,
      'playbackContext': {
        'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
      },
      'contentCheckOk': true,
      'racyCheckOk': true,
    });
    return '''
(async function(){
  var headers={'Content-Type':'application/json',
    'X-Youtube-Client-Name':'${client.id}',
    'X-Youtube-Client-Version':'${client.version}',
    'X-Goog-AuthUser':'0'};
  try{
    var m=document.cookie.match(/(?:^|;\\s*)(?:SAPISID|__Secure-3PAPISID)=([^;]+)/);
    if(m&&window.crypto&&crypto.subtle){
      var ts=Math.floor(Date.now()/1000);
      var data=new TextEncoder().encode(ts+' '+m[1]+' https://www.youtube.com');
      var hash=await crypto.subtle.digest('SHA-1',data);
      var hex=Array.from(new Uint8Array(hash)).map(function(b){
        return b.toString(16).padStart(2,'0');}).join('');
      headers['Authorization']='SAPISIDHASH '+ts+'_'+hex;
    }
  }catch(e){}
  var res=await fetch('/youtubei/v1/player?prettyPrint=false',
    {method:'POST',credentials:'include',headers:headers,
     body:${jsonEncode(body)}});
  return await res.text();
})()''';
  }

  static String? _visitorData;
  static DateTime? _visitorAt;

  /// Pure visitorData extraction (unit-tested).
  static String? extractVisitorData(String html) {
    final m = RegExp(r'"visitorData"\s*:\s*"([^"]+)"').firstMatch(html);
    final raw = m?.group(1);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode('"$raw"');
      if (decoded is String && decoded.isNotEmpty) return decoded;
    } catch (_) {}
    return raw;
  }

  static Future<String?> _ensureVisitorData({bool force = false}) async {
    final at = _visitorAt;
    if (!force && at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 30)) {
      return _visitorData;
    }
    try {
      final res = await http.get(Uri.parse('https://www.youtube.com/'),
          headers: {'User-Agent': _ytClients.first.ua})
          .timeout(const Duration(seconds: 10));
      _visitorData = extractVisitorData(
          utf8.decode(res.bodyBytes, allowMalformed: true));
    } catch (_) {
      _visitorData = null;
    }
    _visitorAt = DateTime.now();
    return _visitorData;
  }

  /// Pure audio format ranking (unit-tested): mp4/m4a first
  /// (Windows Media Foundation), then LOWEST bitrate >= 40k —
  /// a 50k itag-139 stream starts/buffers far faster on a weak
  /// googlevideo egress than 130k, and is plenty for speech.
  static List<Map<String, dynamic>> rankYtAudioFormats(
      List<Map<String, dynamic>> formats) {
    final list = formats
        .where((f) =>
            (f['mimeType'] as String? ?? '').startsWith('audio/') &&
            f['url'] != null)
        .toList();
    int score(Map<String, dynamic> f) {
      final mp4 = (f['mimeType'] as String).contains('mp4') ? 0 : 1000000;
      final br = (f['bitrate'] as num?)?.toInt() ?? 999999;
      // Prefer 40-80k; penalize both starved and fat streams.
      final dist = br < 40000 ? (40000 - br) * 2 : br - 40000;
      return mp4 + dist;
    }
    list.sort((a, b) => score(a).compareTo(score(b)));
    return list;
  }

  static Future<Track> _youtube(String url) async {
    final id = ytVideoId(url);
    if (id == null) throw Exception('YouTube: no video id in link');
    await _ensureVisitorData();
    final failures = <String>[];
    final started = DateTime.now();
    var visitorRefreshed = false;
    for (var i = 0; i < _ytClients.length; i++) {
      if (DateTime.now().difference(started) >
          const Duration(seconds: 30)) {
        failures.add('deadline');
        break;
      }
      final client = _ytClients[i];
      try {
        return await _youtubeViaClient(id, client);
      } catch (e) {
        failures.add('${client.name}: $e');
        // Bot-check: refresh guest visitorData once, retry same client.
        if (!visitorRefreshed &&
            '$e'.contains('LOGIN_REQUIRED')) {
          visitorRefreshed = true;
          await _ensureVisitorData(force: true);
          i--;
        }
        // 3 bot-checks in a row = egress flagged; more clients only
        // hammer the same IP. Stop and report honestly.
        if (failures.where((f) => f.contains('LOGIN_REQUIRED')).length >= 4) {
          break;
        }
      }
    }
    // Guest bot-checked + user logged in with their own account:
    // retry inside the WebView session (bounded, honest errors).
    if (shouldTryYtAuth(failures, ytLoginDone)) {
      try {
        return await _youtubeViaOwnLogin(id);
      } catch (e) {
        failures.add('own-login: $e');
      }
    }
    final botChecked =
        failures.any((f) => f.contains('LOGIN_REQUIRED'));
    final guidance = !botChecked
        ? ''
        : !ytLoginDone
            ? '；游客解析被机器人检查拦截，可在设置里登录自己的 YouTube 账号后重试'
            : '；已记录的 YouTube 登录态可能已失效，请在设置里重新登录后重试';
    throw Exception(
      'YouTube resolve failed — ${failures.join(' | ')}$guidance',
    );
  }

  /// Own-account fallback: load youtube.com in the hidden
  /// WebView (same session as the Settings login page) and POST
  /// the player request from page context. ~25s total budget
  /// across clients; diagnostics name the attempt, never cookies.
  static Future<Track> _youtubeViaOwnLogin(String id) async {
    if (!webBridgeSupported) {
      throw Exception('own-account login needs Windows/Android WebView');
    }
    final errors = <String>[];
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    for (final name in ytAuthClientNames) {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        errors.add('deadline');
        break;
      }
      try {
        final text = await evalOnWebPage(
          'https://www.youtube.com/',
          webDesktopUa,
          ytAuthPlayerJs(id, name),
          left,
        );
        final j = jsonDecode(text);
        if (j is! Map<String, dynamic>) {
          throw Exception('bad player response');
        }
        return await _trackFromPlayerJson(id, j, webDesktopUa);
      } catch (e) {
        errors.add('$name: $e');
      }
    }
    throw Exception(errors.join(' | '));
  }

  static Future<Track> _youtubeViaClient(String id, _YtClient client) async {
    final vd = _visitorData;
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
            'Referer': 'https://www.youtube.com/watch?v=$id',
            'Accept-Language': 'en-US,en;q=0.9',
            'X-Goog-Visitor-Id': ?vd,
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
                'visitorData': ?vd,
                ...client.fields,
              },
              if (client.embed)
                'thirdParty': {'embedUrl': 'https://www.youtube.com/'},
            },
            'videoId': id,
            'playbackContext': {
              'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'},
            },
            'contentCheckOk': true,
            'racyCheckOk': true,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    return _trackFromPlayerJson(id, j, client.ua);
  }

  /// Shared player-JSON -> track (guest + own-login paths):
  /// playability gate, ranked audio formats probed before use,
  /// HLS fallback, honest refusal for ciphered/DRM/live.
  static Future<Track> _trackFromPlayerJson(
      String id, Map<String, dynamic> j, String ua) async {
    final playability = j['playabilityStatus'] as Map<String, dynamic>?;
    if (playability?['status'] != 'OK') {
      throw Exception(
        'not playable: ${playability?['status']} ${playability?['reason'] ?? ''}',
      );
    }
    final details = j['videoDetails'] as Map<String, dynamic>? ?? {};
    final streaming = j['streamingData'] as Map<String, dynamic>? ?? {};
    final formats = rankYtAudioFormats(
        ((streaming['adaptiveFormats'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList());
    final thumbs =
        ((details['thumbnail'] as Map<String, dynamic>?)?['thumbnails']
            as List?) ??
        [];
    final artwork = thumbs.isEmpty
        ? null
        : (Map<String, dynamic>.from(thumbs.last as Map)['url'] as String?);
    if (formats.isNotEmpty) {
      Map<String, dynamic>? chosen;
      Object? lastErr;
      for (final f in formats.take(4)) {
        try {
          final probe = await http
              .get(
                Uri.parse(f['url'] as String),
                headers: {'User-Agent': ua, 'Range': 'bytes=0-1023'},
              )
              .timeout(const Duration(seconds: 6));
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
      // Remaining probed formats ride along as fallbacks.
      final fallbacks = [
        for (final f in formats)
          if (f != chosen) f['url'] as String,
      ].take(3).toList();
      return Track(
        id: 'yt:$id',
        title: (details['title'] as String?) ?? id,
        subtitle: (details['author'] as String?) ?? 'YouTube',
        uri: chosen['url'] as String,
        artwork: artwork,
        source: TrackSource.link,
        durationSec: int.tryParse('${details['lengthSeconds'] ?? ''}'),
        headers: {'User-Agent': ua},
        sourceUrl: 'https://www.youtube.com/watch?v=$id',
        fallbackUris: fallbacks,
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
        headers: {'User-Agent': ua},
        sourceUrl: 'https://www.youtube.com/watch?v=$id',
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

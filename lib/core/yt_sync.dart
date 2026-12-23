import 'dart:convert';

import 'hub.dart';
import 'models.dart';
import 'store.dart';
import 'web_bridge.dart';

/// YouTube 收藏同步：借用户自己在 WebView 里登录的会话，在
/// 页面上下文用 Innertube browse 单向拉取订阅频道 / 播放
/// 列表 / 喜欢的视频，导入 Ear 现有订阅、播单与收藏。
/// 不读取/导出 Cookie（SAPISIDHASH 只在页面内计算），
/// 不回写 YouTube。分页用 continuation 续拉并设上限，
/// 失败按分区如实报错带诊断。

class YtChannel {
  final String id;
  final String title;
  final String? artwork;
  const YtChannel(this.id, this.title, this.artwork);
  String get feedUrl =>
      'https://www.youtube.com/feeds/videos.xml?channel_id=$id';
}

class YtPlaylistMeta {
  final String id;
  final String title;
  const YtPlaylistMeta(this.id, this.title);
}

class YtVideo {
  final String id;
  final String title;
  final String channel;
  final String? artwork;
  final int? durationSec;
  const YtVideo(this.id, this.title, this.channel, this.artwork,
      this.durationSec);
  Track toTrack() => Track(
        id: 'yt:$id',
        title: title,
        subtitle: channel,
        uri: '',
        artwork: artwork,
        source: TrackSource.link,
        durationSec: durationSec,
        sourceUrl: 'https://www.youtube.com/watch?v=$id',
      );
}

class YtSyncData {
  final List<YtChannel> channels;
  final List<YtPlaylistMeta> playlists;
  final List<YtVideo> liked;
  final Map<String, String> errors;
  const YtSyncData(this.channels, this.playlists, this.liked, this.errors);
}

class YtSyncResult {
  int channelsAdded = 0, channelsTotal = 0;
  int playlistsAdded = 0, playlistsTotal = 0, playlistTracksAdded = 0;
  int likedAdded = 0, likedTotal = 0;
  final Map<String, String> errors = {};
  String summary() =>
      '订阅频道 +$channelsAdded/$channelsTotal · '
      '播放列表 +$playlistsAdded/$playlistsTotal'
      '（曲目 +$playlistTracksAdded）· '
      '喜欢 +$likedAdded/$likedTotal'
      '${errors.isEmpty ? '' : ' · 未完整/失败：${errors.entries.map((e) => '${e.key} ${e.value}').join('；')}'}';
}

// ---- JS builders (pure, unit-tested) ----

const _ytBrowsePrelude = r'''
  var cfg=(window.ytcfg&&ytcfg.get)?ytcfg.get('INNERTUBE_CONTEXT'):null;
  var apiKey=(window.ytcfg&&ytcfg.get)?ytcfg.get('INNERTUBE_API_KEY'):'';
  var ctx=cfg||{client:{clientName:'WEB',
    clientVersion:'2.20251201.00.00',hl:'zh-CN',gl:'CN'}};
  var headers={'Content-Type':'application/json',
    'X-Youtube-Client-Name':'1',
    'X-Youtube-Client-Version':ctx.client.clientVersion,
    'X-Goog-AuthUser':'0'};
  try{
    var m=document.cookie.match(/(?:^|;\s*)(?:SAPISID|__Secure-3PAPISID)=([^;]+)/);
    if(m&&window.crypto&&crypto.subtle){
      var ts=Math.floor(Date.now()/1000);
      var data=new TextEncoder().encode(ts+' '+m[1]+' https://www.youtube.com');
      var hash=await crypto.subtle.digest('SHA-1',data);
      var hex=Array.from(new Uint8Array(hash)).map(function(b){
        return b.toString(16).padStart(2,'0');}).join('');
      headers['Authorization']='SAPISIDHASH '+ts+'_'+hex;
    }
  }catch(e){}
  function findToken(o){
    if(!o||typeof o!=='object')return null;
    if(o.continuationItemRenderer){
      var s=JSON.stringify(o.continuationItemRenderer);
      var mm=s.match(/"continuationCommand":\{"token":"([^"]+)"/);
      if(mm)return mm[1];
    }
    for(var k in o){var t=findToken(o[k]);if(t)return t;}
    return null;
  }
  async function browse(body){
    var url='/youtubei/v1/browse?prettyPrint=false'+
      (apiKey?('&key='+apiKey):'');
    var res=await fetch(url,{method:'POST',credentials:'include',
      headers:headers,body:JSON.stringify(body)});
    var text=await res.text();
    if(!res.ok)throw new Error('HTTP '+res.status+' '+text.slice(0,160));
    return JSON.parse(text);
  }
  async function browseAll(browseId,maxPages){
    var pages=[],token=null;
    for(var i=0;i<maxPages;i++){
      var body={context:ctx};
      if(token)body.continuation=token;else body.browseId=browseId;
      var page=await browse(body);
      pages.push(page);
      token=findToken(page);
      if(!token)break;
    }
    return pages;
  }
''';

/// Phase 1: subscriptions (FEchannels), playlists
/// (FEplaylist_aggregation, fallback FElibrary), liked (VLLL).
String ytSyncJs() => '''
(async function(){
  var signedIn=/(?:^|;\\s*)(?:SAPISID|__Secure-3PAPISID)=/.test(document.cookie);
  if(!signedIn)return JSON.stringify({error:'NOT_SIGNED_IN'});
$_ytBrowsePrelude
  var out={channels:{},playlists:{},liked:{}};
  async function section(name,ids,maxPages){
    for(var i=0;i<ids.length;i++){
      try{
        var pages=await browseAll(ids[i],maxPages);
        out[name]={pages:pages};
        if(pages.length>=maxPages&&findToken(pages[pages.length-1]))
          out[name].truncated=true;
        var s=JSON.stringify(pages);
        if(s.indexOf('playlistRenderer')>=0||
           s.indexOf('LOCKUP_CONTENT_TYPE_PLAYLIST')>=0||
           name!=='playlists')return;
      }catch(e){out[name]={error:String(e&&e.message||e)};}
    }
  }
  await section('channels',['FEchannels'],10);
  await section('playlists',['FEplaylist_aggregation','FElibrary'],10);
  await section('liked',['VLLL'],20);
  return JSON.stringify(out);
})()''';

/// Phase 2: tracks of each playlist (VL<id>), capped.
String ytPlaylistsJs(List<String> playlistIds) => '''
(async function(){
$_ytBrowsePrelude
  var ids=${jsonEncode(playlistIds)};
  var out={};
  for(var i=0;i<ids.length;i++){
    try{out[ids[i]]={pages:await browseAll('VL'+ids[i],4)};}
    catch(e){out[ids[i]]={error:String(e&&e.message||e)};}
  }
  return JSON.stringify(out);
})()''';

// ---- Parsers (pure, unit-tested) ----

String _text(Object? v) {
  if (v is String) return v;
  if (v is Map) {
    if (v['simpleText'] is String) return v['simpleText'] as String;
    final runs = v['runs'];
    if (runs is List) {
      return runs
          .whereType<Map>()
          .map((r) => (r['text'] as String?) ?? '')
          .join();
    }
    if (v['content'] is String) return v['content'] as String;
  }
  return '';
}

String? _thumb(Object? v) {
  if (v is Map) {
    final thumbs = v['thumbnails'];
    if (thumbs is List && thumbs.isNotEmpty) {
      final last = thumbs.last;
      if (last is Map && last['url'] is String) {
        var u = last['url'] as String;
        if (u.startsWith('//')) u = 'https:$u';
        return u;
      }
    }
    for (final x in v.values) {
      final t = _thumb(x);
      if (t != null) return t;
    }
  } else if (v is List) {
    for (final x in v) {
      final t = _thumb(x);
      if (t != null) return t;
    }
  }
  return null;
}

void _walk(Object? node, void Function(Map<String, dynamic>) visit) {
  if (node is Map) {
    final m = Map<String, dynamic>.from(node);
    visit(m);
    for (final v in m.values) {
      _walk(v, visit);
    }
  } else if (node is List) {
    for (final v in node) {
      _walk(v, visit);
    }
  }
}

List<YtChannel> parseYtChannels(Object? pages) {
  final byId = <String, YtChannel>{};
  _walk(pages, (m) {
    for (final key in ['channelRenderer', 'gridChannelRenderer']) {
      final r = m[key];
      if (r is Map) {
        final id = r['channelId'] as String?;
        final title = _text(r['title']);
        if (id != null && id.startsWith('UC') && title.isNotEmpty) {
          byId[id] = YtChannel(id, title, _thumb(r['thumbnail']));
        }
      }
    }
  });
  return byId.values.toList();
}

List<YtPlaylistMeta> parseYtPlaylists(Object? pages) {
  final byId = <String, YtPlaylistMeta>{};
  void add(String? id, String title) {
    if (id == null || id.isEmpty || title.isEmpty) return;
    if (id == 'LL' || id == 'WL') return; // liked/watch-later separate
    byId[id] = YtPlaylistMeta(id, title);
  }

  _walk(pages, (m) {
    for (final key in ['playlistRenderer', 'gridPlaylistRenderer']) {
      final r = m[key];
      if (r is Map) add(r['playlistId'] as String?, _text(r['title']));
    }
    final lockup = m['lockupViewModel'];
    if (lockup is Map &&
        '${lockup['contentType']}'.contains('PLAYLIST')) {
      final meta = lockup['metadata'];
      var title = '';
      if (meta is Map) {
        final lvm = meta['lockupMetadataViewModel'];
        if (lvm is Map) title = _text(lvm['title']);
      }
      add(lockup['contentId'] as String?, title);
    }
  });
  return byId.values.toList();
}

int? _duration(Object? v) {
  final s = _text(v);
  if (s.isEmpty) return null;
  final parts = s.split(':').map(int.tryParse).toList();
  if (parts.any((p) => p == null)) return null;
  var sec = 0;
  for (final p in parts) {
    sec = sec * 60 + p!;
  }
  return sec;
}

List<YtVideo> parseYtVideos(Object? pages) {
  final byId = <String, YtVideo>{};
  void add(String? id, String title, String channel, Object? thumb,
      Object? length) {
    if (id == null || id.length != 11 || title.isEmpty) return;
    byId.putIfAbsent(
        id, () => YtVideo(id, title, channel, _thumb(thumb), _duration(length)));
  }

  _walk(pages, (m) {
    final pv = m['playlistVideoRenderer'];
    if (pv is Map) {
      add(pv['videoId'] as String?, _text(pv['title']),
          _text(pv['shortBylineText']), pv['thumbnail'], pv['lengthText']);
    }
    final vr = m['videoRenderer'];
    if (vr is Map) {
      add(vr['videoId'] as String?, _text(vr['title']),
          _text(vr['ownerText'] ?? vr['shortBylineText']), vr['thumbnail'],
          vr['lengthText']);
    }
    final lockup = m['lockupViewModel'];
    if (lockup is Map && '${lockup['contentType']}'.contains('VIDEO')) {
      var title = '';
      final meta = lockup['metadata'];
      if (meta is Map) {
        final lvm = meta['lockupMetadataViewModel'];
        if (lvm is Map) title = _text(lvm['title']);
      }
      add(lockup['contentId'] as String?, title, '',
          lockup['contentImage'], null);
    }
  });
  return byId.values.toList();
}

YtSyncData parseYtSync(String text) {
  final j = jsonDecode(text);
  if (j is! Map) throw const FormatException('bad sync response');
  if (j['error'] == 'NOT_SIGNED_IN') {
    throw Exception('NOT_SIGNED_IN：WebView 会话未登录，请先在设置里登录');
  }
  final errors = <String, String>{};
  Object? pagesOf(String name) {
    final s = j[name];
    if (s is Map) {
      if (s['error'] != null) errors[name] = '${s['error']}';
      if (s['truncated'] == true) {
        errors['$name-truncated'] = '条目较多，已达单次同步上限，只同步了前一部分';
      }
      return s['pages'];
    }
    errors[name] = 'missing section';
    return null;
  }

  return YtSyncData(
    parseYtChannels(pagesOf('channels')),
    parseYtPlaylists(pagesOf('playlists')),
    parseYtVideos(pagesOf('liked')),
    errors,
  );
}

// ---- Import (dedupe, one-way) ----

YtSyncResult importYtSync(
  Store store,
  YtSyncData data,
  Map<String, List<YtVideo>> playlistTracks,
) {
  final r = YtSyncResult()..errors.addAll(data.errors);
  r.channelsTotal = data.channels.length;
  for (final ch in data.channels) {
    final existing =
        store.subscriptions.where((s) => s.feedUrl == ch.feedUrl).firstOrNull;
    if (existing == null) {
      store.subscriptions.insert(
          0,
          Subscription(
              feedUrl: ch.feedUrl, title: ch.title, artwork: ch.artwork));
      r.channelsAdded++;
    } else if (existing.artwork == null && ch.artwork != null) {
      existing.artwork = ch.artwork;
    }
  }

  r.playlistsTotal = data.playlists.length;
  for (final pl in data.playlists) {
    final pid = 'yt-playlist:${pl.id}';
    var playlist = store.playlists.where((p) => p.id == pid).firstOrNull;
    if (playlist == null) {
      playlist = Playlist(id: pid, name: 'YouTube · ${pl.title}');
      store.playlists.insert(0, playlist);
      r.playlistsAdded++;
    }
    final have = playlist.tracks.map((t) => t.id).toSet();
    for (final v in playlistTracks[pl.id] ?? const <YtVideo>[]) {
      if (have.add('yt:${v.id}')) {
        playlist.tracks = [...playlist.tracks, v.toTrack()];
        r.playlistTracksAdded++;
      }
    }
    final url = 'https://www.youtube.com/playlist?list=${pl.id}';
    if (!store.collections.any((c) => c.url == url)) {
      store.collections.insert(
          0,
          CollectionItem(
            id: pid,
            title: pl.title,
            url: url,
            platform: HubPlatform.youtube,
            addedAt: DateTime.now(),
          ));
    }
  }

  r.likedTotal = data.liked.length;
  if (data.liked.isNotEmpty) {
    var liked =
        store.playlists.where((p) => p.id == 'yt-liked').firstOrNull;
    if (liked == null) {
      liked = Playlist(id: 'yt-liked', name: 'YouTube · 喜欢');
      store.playlists.insert(0, liked);
    }
    final have = liked.tracks.map((t) => t.id).toSet();
    for (final v in data.liked) {
      if (have.add('yt:${v.id}')) {
        liked.tracks = [...liked.tracks, v.toTrack()];
        r.likedAdded++;
      }
    }
  }
  return r;
}

/// Full sync via the logged-in WebView session.
Future<YtSyncResult> syncYouTube(Store store) async {
  if (!webBridgeSupported) {
    throw Exception('YouTube 同步需要 Windows/Android WebView');
  }
  final text = await evalOnWebPage('https://www.youtube.com/', webDesktopUa,
      ytSyncJs(), const Duration(seconds: 120));
  final data = parseYtSync(text);
  final tracks = <String, List<YtVideo>>{};
  if (data.playlists.length > 50) {
    data.errors['playlists-truncated'] = '播放列表超过50个，只拉前50个的曲目';
  }
  final ids = data.playlists.take(50).map((p) => p.id).toList();
  if (ids.isNotEmpty) {
    try {
      final t2 = await evalOnWebPage('https://www.youtube.com/',
          webDesktopUa, ytPlaylistsJs(ids), const Duration(seconds: 180));
      final j = jsonDecode(t2);
      if (j is Map) {
        for (final id in ids) {
          final s = j[id];
          if (s is Map && s['pages'] != null) {
            tracks[id] = parseYtVideos(s['pages']);
          } else if (s is Map && s['error'] != null) {
            data.errors['playlist:$id'] = '${s['error']}';
          }
        }
      }
    } catch (e) {
      data.errors['playlist-tracks'] = '$e';
    }
  }
  final result = importYtSync(store, data, tracks);
  await store.save();
  return result;
}

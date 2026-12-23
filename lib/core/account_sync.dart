import 'dart:convert';

import 'hub.dart';
import 'models.dart';
import 'store.dart';
import 'web_bridge.dart';

/// 账号同步（B站 / 小宇宙）：借用户自己在 WebView 里登录的
/// 会话，在页面上下文里单向拉取收藏/关注/订阅，导入 Ear
/// 现有播单与收藏。不读取/导出 Cookie 或 token（只在页面内
/// 使用），不回写平台。Spotify 官方 OAuth 需要注册应用的
/// client id 且重定向域名需备案审核，无法内置，先隐藏入口
/// （不做假功能），等可实现时再加。

// ---- Bilibili ----

class BiliFolder {
  final int id;
  final String title;
  final int mediaCount;
  const BiliFolder(this.id, this.title, this.mediaCount);
}

class BiliVideo {
  final String bvid;
  final String title;
  final String upper;
  final String? cover;
  final int? durationSec;
  const BiliVideo(
      this.bvid, this.title, this.upper, this.cover, this.durationSec);
  Track toTrack() => Track(
        id: 'bili:$bvid',
        title: title,
        subtitle: upper,
        uri: '',
        artwork: cover,
        source: TrackSource.link,
        durationSec: durationSec,
        sourceUrl: 'https://www.bilibili.com/video/$bvid',
      );
}

class BiliFollowing {
  final int mid;
  final String name;
  const BiliFollowing(this.mid, this.name);
  String get spaceUrl => 'https://space.bilibili.com/$mid';
}

class BiliSyncData {
  final int mid;
  final List<BiliFolder> folders;
  final Map<int, List<BiliVideo>> folderVideos;
  final List<BiliFollowing> followings;
  final Map<String, String> errors;
  const BiliSyncData(
      this.mid, this.folders, this.folderVideos, this.followings, this.errors);
}

class BiliSyncResult {
  int foldersAdded = 0, foldersTotal = 0, tracksAdded = 0;
  int followingsAdded = 0, followingsTotal = 0;
  final Map<String, String> errors = {};
  String summary() =>
      '收藏夹 +$foldersAdded/$foldersTotal（视频 +$tracksAdded）· '
      '关注UP +$followingsAdded/$followingsTotal'
      '${errors.isEmpty ? '' : ' · 未完整/失败：${errors.entries.map((e) => '${e.key} ${e.value}').join('；')}'}';
}

/// Page-context JS: nav (login check + mid) -> created fav
/// folders -> each folder's resources (paged, capped) ->
/// followings (paged, capped). Cookie stays in the page.
String biliSyncJs() => r'''
(async function(){
  async function api(path){
    var res=await fetch('https://api.bilibili.com'+path,
      {credentials:'include'});
    var j=await res.json();
    if(j.code!==0)throw new Error('code '+j.code+' '+(j.message||''));
    return j.data;
  }
  var nav;
  try{nav=await api('/x/web-interface/nav');}
  catch(e){return JSON.stringify({error:'NOT_SIGNED_IN'});}
  if(!nav||!nav.isLogin)return JSON.stringify({error:'NOT_SIGNED_IN'});
  var mid=nav.mid;
  var out={mid:mid,folders:null,folderVideos:{},followings:[],errors:{}};
  try{
    var f=await api('/x/v3/fav/folder/created/list-all?up_mid='+mid);
    out.folders=(f&&f.list)||[];
  }catch(e){out.errors.folders=String(e&&e.message||e);}
  var folders=(out.folders||[]).slice(0,50);
  if((out.folders||[]).length>50)
    out.errors.truncated='收藏夹超过50个，只同步前50个';
  for(var i=0;i<folders.length;i++){
    var fid=folders[i].id, medias=[];
    try{
      for(var pn=1;pn<=10;pn++){
        var d=await api('/x/v3/fav/resource/list?media_id='+fid+
          '&pn='+pn+'&ps=40&platform=web');
        var list=(d&&d.medias)||[];
        medias=medias.concat(list);
        if(!d||!d.has_more||list.length===0)break;
        if(pn===10)out.errors['folder:'+fid+'-truncated']=
          '该收藏夹超过400条，只同步前400条';
      }
      out.folderVideos[fid]=medias;
    }catch(e){out.errors['folder:'+fid]=String(e&&e.message||e);}
  }
  try{
    for(var p=1;p<=20;p++){
      var g=await api('/x/relation/followings?vmid='+mid+
        '&pn='+p+'&ps=50&order=desc');
      var gl=(g&&g.list)||[];
      out.followings=out.followings.concat(gl);
      if(gl.length<50)break;
      if(p===20)out.errors['followings-truncated']=
        '关注UP超过1000个，只同步前1000个';
    }
  }catch(e){out.errors.followings=String(e&&e.message||e);}
  return JSON.stringify(out);
})()''';

List<BiliFolder> parseBiliFolders(Object? v) {
  if (v is! List) return const [];
  return [
    for (final e in v.whereType<Map>())
      if (e['id'] is num && (e['title'] as String?)?.isNotEmpty == true)
        BiliFolder((e['id'] as num).toInt(), e['title'] as String,
            (e['media_count'] as num?)?.toInt() ?? 0),
  ];
}

List<BiliVideo> parseBiliVideos(Object? v) {
  if (v is! List) return const [];
  final byId = <String, BiliVideo>{};
  for (final e in v.whereType<Map>()) {
    final bvid = e['bvid'] as String?;
    final title = e['title'] as String?;
    if (bvid == null || !bvid.startsWith('BV') || title == null) continue;
    final upper = e['upper'];
    byId[bvid] = BiliVideo(
      bvid,
      title,
      upper is Map ? (upper['name'] as String? ?? '') : '',
      e['cover'] as String?,
      (e['duration'] as num?)?.toInt(),
    );
  }
  return byId.values.toList();
}

List<BiliFollowing> parseBiliFollowings(Object? v) {
  if (v is! List) return const [];
  final byId = <int, BiliFollowing>{};
  for (final e in v.whereType<Map>()) {
    final mid = (e['mid'] as num?)?.toInt();
    final name = e['uname'] as String?;
    if (mid != null && name != null && name.isNotEmpty) {
      byId[mid] = BiliFollowing(mid, name);
    }
  }
  return byId.values.toList();
}

BiliSyncData parseBiliSync(String text) {
  final j = jsonDecode(text);
  if (j is! Map) throw const FormatException('bad sync response');
  if (j['error'] == 'NOT_SIGNED_IN') {
    throw Exception('NOT_SIGNED_IN：WebView 会话未登录，请先在设置里登录 B站');
  }
  final errors = <String, String>{};
  final rawErrors = j['errors'];
  if (rawErrors is Map) {
    rawErrors.forEach((k, v) => errors['$k'] = '$v');
  }
  final folderVideos = <int, List<BiliVideo>>{};
  final rawVideos = j['folderVideos'];
  if (rawVideos is Map) {
    rawVideos.forEach((k, v) {
      final id = int.tryParse('$k');
      if (id != null) folderVideos[id] = parseBiliVideos(v);
    });
  }
  return BiliSyncData(
    (j['mid'] as num?)?.toInt() ?? 0,
    parseBiliFolders(j['folders']),
    folderVideos,
    parseBiliFollowings(j['followings']),
    errors,
  );
}

BiliSyncResult importBiliSync(Store store, BiliSyncData data) {
  final r = BiliSyncResult()..errors.addAll(data.errors);
  r.foldersTotal = data.folders.length;
  for (final folder in data.folders) {
    final pid = 'bili-fav:${folder.id}';
    var playlist = store.playlists.where((p) => p.id == pid).firstOrNull;
    if (playlist == null) {
      playlist = Playlist(id: pid, name: 'B站 · ${folder.title}');
      store.playlists.insert(0, playlist);
      r.foldersAdded++;
    }
    final have = playlist.tracks.map((t) => t.id).toSet();
    for (final v in data.folderVideos[folder.id] ?? const <BiliVideo>[]) {
      if (have.add('bili:${v.bvid}')) {
        playlist.tracks = [...playlist.tracks, v.toTrack()];
        r.tracksAdded++;
      }
    }
    final url =
        'https://space.bilibili.com/${data.mid}/favlist?fid=${folder.id}';
    if (!store.collections.any((c) => c.url == url)) {
      store.collections.insert(
          0,
          CollectionItem(
            id: pid,
            title: folder.title,
            url: url,
            platform: HubPlatform.bilibili,
            addedAt: DateTime.now(),
          ));
    }
  }
  r.followingsTotal = data.followings.length;
  for (final up in data.followings) {
    if (!store.collections.any((c) => c.url == up.spaceUrl)) {
      store.collections.insert(
          0,
          CollectionItem(
            id: 'bili-up:${up.mid}',
            title: up.name,
            url: up.spaceUrl,
            platform: HubPlatform.bilibili,
            addedAt: DateTime.now(),
          ));
      r.followingsAdded++;
    }
  }
  return r;
}

Future<BiliSyncResult> syncBilibili(Store store) async {
  if (!webBridgeSupported) {
    throw Exception('B站同步需要 Windows/Android WebView');
  }
  final text = await evalOnWebPage('https://www.bilibili.com/',
      webDesktopUa, biliSyncJs(), const Duration(seconds: 180));
  final result = importBiliSync(store, parseBiliSync(text));
  await store.save();
  return result;
}

// ---- Xiaoyuzhou ----

class XyzPodcast {
  final String pid;
  final String title;
  final String? artwork;
  const XyzPodcast(this.pid, this.title, this.artwork);
  String get pageUrl => 'https://www.xiaoyuzhoufm.com/podcast/$pid';
}

class XyzSyncResult {
  int added = 0, total = 0;
  bool truncated = false;
  String summary() =>
      '订阅播客 +$added/$total${truncated ? ' · 未完整：订阅超过500个，只同步前500个' : ''}';
}

/// Page-context JS: find the web session token in page storage
/// (used only inside the page, never returned), then page
/// POST /v1/subscription/list on web-api. The official web app
/// uses the same route; if the token shape changes this fails
/// honestly with NOT_SIGNED_IN / HTTP status.
String xyzSyncJs() => r'''
(async function(){
  function findToken(){
    var stores=[];
    try{stores.push(localStorage);}catch(e){}
    try{stores.push(sessionStorage);}catch(e){}
    for(var s=0;s<stores.length;s++){
      var st=stores[s];
      for(var i=0;i<st.length;i++){
        var k=st.key(i), v=st.getItem(k)||'';
        if(!/token/i.test(k)&&!/token/i.test(v.slice(0,200)))continue;
        var m=v.match(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/);
        if(m)return m[0];
      }
    }
    return null;
  }
  var token=findToken();
  if(!token)return JSON.stringify({error:'NOT_SIGNED_IN'});
  var pages=[],loadMoreKey=null;
  for(var p=0;p<20;p++){
    var body={sortBy:'subscribedAt',sortOrder:'desc',limit:25};
    if(loadMoreKey)body.loadMoreKey=loadMoreKey;
    var res=await fetch(
      'https://web-api.xiaoyuzhoufm.com/v1/subscription/list',{
        method:'POST',
        headers:{'Content-Type':'application/json',
          'x-jike-access-token':token},
        body:JSON.stringify(body)});
    var text=await res.text();
    if(res.status===401||res.status===403)
      return JSON.stringify({error:'NOT_SIGNED_IN'});
    if(!res.ok)
      return JSON.stringify({error:'HTTP '+res.status+' '+text.slice(0,160)});
    var j=JSON.parse(text);
    pages.push(j);
    loadMoreKey=j.loadMoreKey||(j.data&&j.data.loadMoreKey)||null;
    var items=Array.isArray(j.data)?j.data:
      (j.data&&Array.isArray(j.data.data)?j.data.data:[]);
    if(!loadMoreKey||items.length===0)break;
    if(p===19)return JSON.stringify({pages:pages,truncated:true});
  }
  return JSON.stringify({pages:pages});
})()''';

List<XyzPodcast> parseXyzSubscriptions(String text) {
  final j = jsonDecode(text);
  if (j is! Map) throw const FormatException('bad sync response');
  if (j['error'] == 'NOT_SIGNED_IN') {
    throw Exception('NOT_SIGNED_IN：WebView 会话未登录，请先在设置里登录小宇宙');
  }
  if (j['error'] != null) throw Exception('${j['error']}');
  final byId = <String, XyzPodcast>{};
  void walk(Object? node) {
    if (node is Map) {
      final pid = node['pid'] as String?;
      final title = node['title'] as String?;
      if (pid != null && pid.isNotEmpty && title != null && title.isNotEmpty) {
        String? art;
        final image = node['image'];
        if (image is Map) {
          art = (image['picUrl'] ?? image['url']) as String?;
        }
        byId[pid] = XyzPodcast(pid, title, art);
      }
      node.values.forEach(walk);
    } else if (node is List) {
      node.forEach(walk);
    }
  }

  walk(j['pages']);
  return byId.values.toList();
}

XyzSyncResult importXyzSync(Store store, List<XyzPodcast> podcasts) {
  final r = XyzSyncResult()..total = podcasts.length;
  for (final p in podcasts) {
    if (!store.collections.any((c) => c.url == p.pageUrl)) {
      store.collections.insert(
          0,
          CollectionItem(
            id: 'xyz-podcast:${p.pid}',
            title: p.title,
            url: p.pageUrl,
            platform: HubPlatform.xiaoyuzhou,
            addedAt: DateTime.now(),
          ));
      r.added++;
    }
  }
  return r;
}

Future<XyzSyncResult> syncXiaoyuzhou(Store store) async {
  if (!webBridgeSupported) {
    throw Exception('小宇宙同步需要 Windows/Android WebView');
  }
  final text = await evalOnWebPage('https://www.xiaoyuzhoufm.com/',
      webDesktopUa, xyzSyncJs(), const Duration(seconds: 120));
  final result = importXyzSync(store, parseXyzSubscriptions(text));
  result.truncated = text.contains('"truncated":true');
  await store.save();
  return result;
}

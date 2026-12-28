#!/usr/bin/env python3
"""Earstash build audit (preflight).

Run locally:  python3 scripts/audit-build.py
CI runs it as the first step of both jobs; any FAIL exits 1 in seconds
instead of after an expensive build. Modeled on ScreenBridge's audit
(lessons: '#' comments in Kotlin DSL, abiFilters default set,
target-platform drift).
"""
import re
import sys

# Windows console defaults to cp1252; audit details contain CJK/em-dash
# and crashed preflight on windows-latest (v0.4.0). Force UTF-8.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
results = []


def check(name, ok, detail=""):
    results.append((name, ok, detail))
    print(f"[{'PASS' if ok else 'FAIL'}] {name}" + (f" — {detail}" if detail else ""))


def read(p):
    f = ROOT / p
    return f.read_text(encoding="utf-8") if f.exists() else ""


gradle = read("android/app/build.gradle.kts")
workflow = read(".github/workflows/release.yml")
pubspec = read("pubspec.yaml")
changelog = read("CHANGELOG.md")

# 1. Kotlin DSL: '#' is not a comment.
bad = [ln for ln in gradle.splitlines() if ln.strip().startswith("#")]
check("gradle: no '#' comments (Kotlin DSL)", not bad, "; ".join(bad[:2]))

# 2. abiFilters: clear default set, arm64 only (lean APK, CI target).
check("gradle: abiFilters.clear() before arm64",
      "abiFilters.clear()" in gradle)
abi_lines = [ln for ln in gradle.splitlines() if "abiFilters +=" in ln]
check("gradle: abiFilters arm64-v8a only",
      abi_lines == ['            abiFilters += "arm64-v8a"'],
      "; ".join(abi_lines))

# 3. Workflow: arm64 target, audit wired into both jobs, no tabs.
check("workflow: flutter build apk pins android-arm64",
      "flutter build apk --release --target-platform android-arm64" in workflow)
check("workflow: audit wired into both jobs",
      workflow.count("audit-build.py") >= 2,
      f"count={workflow.count('audit-build.py')}")
check("workflow: no tab indentation", "\t" not in workflow)
check("workflow: tag trigger v*", "tags:" in workflow and "'v*'" in workflow)

# 4. Version sanity: pubspec semver, CHANGELOG at/ahead.
m = re.search(r"^version:\s*(\d+)\.(\d+)\.(\d+)", pubspec, re.M)
check("pubspec: version parses", m is not None)
if m:
    pub = tuple(int(x) for x in m.groups())
    tops = [tuple(int(x) for x in g) for g in
            re.findall(r"^##\s*(\d+)\.(\d+)\.(\d+)", changelog, re.M)]
    check("CHANGELOG: top entry at/ahead of pubspec",
          bool(tops) and max(tops) >= pub,
          f"pubspec={'.'.join(map(str, pub))} changelog_max={'.'.join(map(str, max(tops))) if tops else 'none'}")

# 4b. Code actually present: appVersion must match pubspec, and the
# updater/presets modules must exist. Guards against tagging stale
# code (v0.2.0-v0.3.0 tags rebuilt v0.1.0 because main never moved).
updater = read("lib/core/updater.dart")
am = re.search(r"appVersion = '(\d+\.\d+\.\d+)'", updater)
check("updater: appVersion matches pubspec",
      bool(am) and bool(m) and am.group(1) == ".".join(m.groups()),
      f"appVersion={am.group(1) if am else 'missing'}")
check("presets: lib/core/presets.dart exists with feeds",
      "presetFeeds" in read("lib/core/presets.dart"))

# 5. Icon replaced (not Flutter default): assets + mipmaps + ico exist
#    and differ from each other in size (generated set).
icon = ROOT / "assets/icon.png"
check("icon: assets/icon.png exists", icon.exists() and icon.stat().st_size > 1000)
for folder in ["mipmap-mdpi", "mipmap-hdpi", "mipmap-xhdpi",
               "mipmap-xxhdpi", "mipmap-xxxhdpi"]:
    f = ROOT / f"android/app/src/main/res/{folder}/ic_launcher.png"
    check(f"icon: {folder}/ic_launcher.png", f.exists() and f.stat().st_size > 500)
ico = ROOT / "windows/runner/resources/app_icon.ico"
check("icon: windows app_icon.ico", ico.exists() and ico.stat().st_size > 1000)

# 6. Mojibake guard: RSS must decode from bytes, not res.body.
rss = read("lib/core/rss.dart")
check("rss: decodes bodyBytes via TextDecode",
      "bodyBytes" in rss and "TextDecode" in rss and "res.body)" not in rss)

# 7. Android startup must not brick on splash (v0.2.0 bug):
#    audio_service requires AudioServiceActivity (shared engine);
#    plain FlutterActivity makes AudioService.init() throw on Android.
activity = read(
    "android/app/src/main/kotlin/com/lnjianlong/earstash/MainActivity.kt")
check("android: MainActivity extends AudioServiceActivity",
      "AudioServiceActivity" in activity
      and ": FlutterActivity()" not in activity)
manifest = read("android/app/src/main/AndroidManifest.xml")
check("android: manifest AudioService service declared",
      "com.ryanheise.audioservice.AudioService" in manifest
      and 'android:foregroundServiceType="mediaPlayback"' in manifest)
check("android: manifest MediaButtonReceiver declared",
      "com.ryanheise.audioservice.MediaButtonReceiver" in manifest)
check("android: manifest media playback permissions",
      "FOREGROUND_SERVICE_MEDIA_PLAYBACK" in manifest
      and "POST_NOTIFICATIONS" in manifest)
#    runApp must come before any awaited init in main().
main_dart = read("lib/main.dart")
runapp_at = main_dart.find("runApp(")
await_init_at = main_dart.find("await player.init()")
check("startup: runApp before awaited player.init",
      0 <= runapp_at < await_init_at,
      f"runApp@{runapp_at} awaitInit@{await_init_at}")
player_dart = read("lib/core/player.dart")
check("startup: audio init time-boxed with initError surface",
      ".timeout(" in player_dart and "initError" in player_dart)

# 8. Update download link must stay visible (push can miss): Settings
#    shows latestReleaseUrl with copy/open, manual-check failure dialog
#    shows the link too — never a dead end.
updater = read("lib/core/updater.dart")
home = read("lib/ui/home.dart")
check("updater: latestReleaseUrl const is GitHub releases/latest",
      "latestReleaseUrl" in updater
      and "github.com/$_repo/releases/latest" in updater)
check("settings: download link tile (open + copy)",
      "Updater.latestReleaseUrl" in home
      and "Updater.openLatestRelease" in home
      and "Updater.copyLatestReleaseUrl" in home)
check("updater: manual failure dialog shows link",
      "SelectableText(latestReleaseUrl)" in updater)
check("pubspec: url_launcher for opening download page",
      "url_launcher" in pubspec)

# 9. Free aggregation pivot (v0.4.0): no paid tier anywhere in lib/,
#    curated catalog present and sizable, export module wired.
lib_src = "\n".join(
    f.read_text(encoding="utf-8")
    for f in sorted((ROOT / "lib").rglob("*.dart")))
for banned in ["Earstash Pro", "ProPage", "Gumroad", "99.99", "19.99",
               "小豆", "一次买断", "Buy once", "workspace_premium",
               "premium_voice"]:
    check(f"free: lib/ has no '{banned}'", banned not in lib_src)
presets = read("lib/core/presets.dart")
feed_count = presets.count("feedUrl: 'https://")
check("catalog: >=30 verified feeds in presets.dart",
      feed_count >= 30, f"feeds={feed_count}")
check("catalog: zh+en feeds present",
      "lang: 'zh'" in presets and "lang: 'en'" in presets)
export_dart = read("lib/core/export.dart")
check("export: RSS gen + playlist OPML/M3U/text present",
      all(k in export_dart for k in
          ["class RssFeedGen", "class PlaylistExport",
           "enclosureType", "parseOpml", "m3u"]))
check("export: UI wired (catalog + playlist + share actions)",
      all((ROOT / f).exists() for f in
          ["lib/ui/catalog_page.dart", "lib/ui/playlist_page.dart",
           "lib/ui/share_actions.dart"]))

win_cmake = read("windows/CMakeLists.txt")
check("windows: /utf-8 before generated_plugins (codepage 936 C4819)",
      "/utf-8" in win_cmake
      and win_cmake.index("/utf-8")
      < win_cmake.index("generated_plugins.cmake"))

# 10. Home per prototype (2026-12-16): greeting + parse pill,
#     continue rail, recommendations double-column grid with real
#     artwork + small chips, subscription updates, mini player.
check("home: recommendations before subscriptions/playlists",
      0 <= home.find("L.t('recommendations')")
      < home.find("L.t('subs_updates')")
      < home.find("L.t('playlists')"))
check("home: compact rows + chips + continue rail wired",
      "_recommendRow" in home and "ChoiceChip" in home
      and "homeFilteredRecommendations" in home and "CatalogPage" in home
      and "LinearProgressIndicator" in home
      and "_gridCard" not in home)
check("home: one-tap subscribe/play-latest on cards",
      "_playLatest" in home and "_openPreset" in home
      and "play_latest" in read("lib/core/i18n.dart"))
check("catalog: real artworkUrl logos on presets + cards",
      read("lib/core/presets.dart").count("artworkUrl: 'https") >= 50
      and "p.artworkUrl" in home)
check("theme: unified CJK font stack",
      "fontFamilyFallback" in read("lib/core/theme.dart")
      and "Microsoft YaHei UI" in read("lib/core/theme.dart"))
player_page = read("lib/ui/player_page.dart")
check("player: lyric subtitles (segmented/tap-seek, no AI badge)",
      "SegmentedButton" in player_page
      and "ensureVisible" in player_page
      and "ai_subs_badge" not in player_page)
check("dialogue: legacy-book dual-voice playback only, no generation",
      "parseScript" in read("lib/core/dialogue.dart")
      and "_applyVoice" in read("lib/core/player.dart")
      and "generateDialogue" not in lib_src)

# 11. Compact recommendation rows (2026-12-16 screenshot): big
#     grid cards/logos felt wrong on Windows; rows with ~52px
#     avatar, 1/2/3 columns by width. Continue rail no overflow.
layout = read("lib/core/home_layout.dart")
check("home: compact rows, small avatar, columns by width",
      "homeRowAvatarSize = 52" in layout
      and "homeRowColumns(width)" in home
      and "textScalerOf(context).scale(homeRowHeight)" in home
      and "homeGrid" not in home)
check("home: address bar clear button",
      "Icons.clear" in home and "_ctrl.clear()" in home)
check("filter: all is full catalog, no take(12) cap",
      "homeFilteredRecommendations" in read("lib/core/presets.dart")
      and "take(12)" not in home)
rss_dart = read("lib/core/rss.dart")
check("rss: friendly errors, no raw XmlParserException surface",
      "class RssException" in rss_dart
      and "validateResponse" in rss_dart
      and "rss_not_feed" in rss_dart
      and "on XmlException" in rss_dart)
check("home: continue rail height clears 3px overflow",
      "homeContinueRailHeight = 100" in layout
      and "height: homeContinueRailHeight" in home)

resolver = read("lib/core/link_resolver.dart")
check("parse: xiaoyuzhou/apple/ximalaya-public, spotify/douyin honest",
      "parsePublicPage" in resolver and "parseAppleLookup" in resolver
      and "xiaoyuzhoufm.com" in resolver
      and "podcasts.apple.com" in resolver
      and "spotify.com" in resolver
      and "public_page_failed" in read("lib/core/i18n.dart"))

search_dart = read("lib/core/podcast_search.dart")
check("discovery: itunes public search + phrase routing",
      "itunes.apple.com" in search_dart
      and "looksLikeSearchPhrase" in search_dart
      and "SearchPage" in read("lib/ui/home.dart"))
check("player: failure rolls back queue, error surfaced",
      "lastError" in read("lib/core/player.dart")
      and "prevQueue" in read("lib/core/player.dart"))
check("theme: dark softened, not near-black",
      "0xFF2C2E35" in read("lib/core/theme.dart"))
# 12. Aggregate listening-first (2026-12-20): one box, manual
#     region logic, offline cache folder, audio-only imports.
aggregate = read("lib/core/aggregate.dart")
hub = read("lib/core/hub.dart")
cache = read("lib/core/offline_cache.dart")
check("aggregate: one box keyword/link/feed/collect/reject",
      "classifyAggregateInput" in aggregate
      and "AggregateInputKind.collectOnly" in aggregate
      and "aggregate_hint" in home
      and "tab_bili" not in home)
check("region: manual domestic/overseas order, persisted",
      "aggregateSectionOrder" in aggregate
      and "regionMode" in read("lib/core/store.dart")
      and "RegionMode.domestic" in home)
check("cache: user folder + index inside + player prefers local",
      "earstash-cache-index.json" in cache
      and "cacheDir" in read("lib/core/store.dart")
      and "offline cache hit" in read("lib/core/player.dart")
      and "_OfflineCacheSection" in home)
check("audio-only: fanqie changting + douyin jingxuan only",
      "'番茄畅听'" in hub and "番茄听书" not in lib_src
      and "douyinJingxuan" in hub and "general_douyin" in hub
      and "hubImportDecision" in aggregate
      and "HubTab" not in home
      and "syncBilibili" in read("lib/core/account_sync.dart")
      and "syncXiaoyuzhou" in read("lib/core/account_sync.dart"))
check("search source: dropdown in box, button is 搜索/Search",
      "SearchSourceDropdown" in home
      and "SearchSourceDropdown" in read("lib/ui/search_page.dart")
      and "searchSourceOptions" in aggregate
      and "'go': '搜索'" in read("lib/core/i18n.dart")
      and "'go': 'Search'" in read("lib/core/i18n.dart"))
check("search source: collect-only, no official-search card",
      "searchSourceCollectOnly" in aggregate
      and "searchSourceOfficialUrl" not in lib_src
      and "打开官方搜索" not in lib_src
      and "番茄畅听" in aggregate)
check("search source: dropdown direct-only, duckduckgo folded into aggregate",
      "SearchSource.yunting,\n    SearchSource.douyinJingxuan" not in aggregate.split("aggregateWebSources")[0]
      and "SearchSource.spotify," not in aggregate.split("aggregateWebSources")[0]
      and "aggregateWebSources" in aggregate
      and "aggregateWebSources(_region)" in read("lib/ui/search_page.dart")
      and "revisit and" in aggregate
      and "搜索来源取舍备注" in read("docs/aggregation-plan.md"))
check("large screen: leanback launcher + banner + tv/car detect + manual override",
      "LEANBACK_LAUNCHER" in manifest and "tv_banner" in manifest
      and "UI_MODE_TYPE_TELEVISION" in activity
      and "UI_MODE_TYPE_CAR" in activity
      and "largeScreenMode" in read("lib/core/store.dart")
      and "NavigationRail" in home
      and (ROOT / "android/app/src/main/res/drawable-xhdpi/tv_banner.png").exists())
# 14. YouTube login/sync removed (2026-12-24): Google blocks
# embedded-WebView sign-in (Firefox UA included, device-verified),
# so no dead entry, flag or signed-in retry may creep back.
# Guest search/parse/collect and Bili/Xiaoyuzhou sync stay.
check("youtube: no login/sync entry, flag or auth retry in lib/",
      not (ROOT / "lib/ui/yt_login_page.dart").exists()
      and not (ROOT / "lib/core/yt_sync.dart").exists()
      and all(k not in lib_src for k in
              ["ytLoginDone", "syncYouTube", "YtLoginPage",
               "webAndroidYtLoginUa", "shouldTryYtAuth",
               "sync_yt_name", "yt_login_title"])
      and "syncBilibili" in read("lib/core/account_sync.dart")
      and "syncXiaoyuzhou" in read("lib/core/account_sync.dart"))
# 15b. No manual proxy (2026-12-25): verified Earstash never had
# an in-app manual-proxy setting, store field or parse/playback
# route through one — search/parse/playback use the system /
# user's own network as-is (open-and-use on a suitable network).
# No such surface may creep in. The loopback HeaderProxy is NOT
# a manual proxy: it only supplies signed-CDN headers the
# Windows player drops and paces the pull; it must stay.
kotlin_src = "\n".join(
    f.read_text(encoding="utf-8")
    for f in sorted((ROOT / "android/app/src/main/kotlin").rglob("*.kt")))
check("network: no manual proxy config in lib/ or android/",
      all(k not in lib_src and k not in kotlin_src for k in
          ["findProxy", "HttpOverrides", "proxyHost", "proxyPort",
           "manualProxy", "httpProxy", "httpsProxy", "socksProxy",
           "proxyUrl", "proxy_url", "proxy_settings",
           "手动代理", "代理设置", "HTTP_PROXY", "HTTPS_PROXY",
           "ALL_PROXY", "ProxySelector", "setProxyOverride",
           "ProxyInfo"]))
check("network: loopback header proxy + pacer retained",
      "class HeaderProxy" in read("lib/core/header_proxy.dart")
      and "InternetAddress.loopbackIPv4" in read("lib/core/header_proxy.dart")
      and "headerProxy.wrap" in player_dart
      and (ROOT / "lib/core/pacer.dart").exists())
workflow = read(".github/workflows/release.yml")
check("ci: android transient retry once + gradle cause annotations",
      "transient network failure suspected; retrying once" in workflow
      and "What went wrong" in workflow
      and "::error::" in workflow)
check("audit: forces UTF-8 stdout (windows cp1252)", "reconfigure(encoding='utf-8'" in read("scripts/audit-build.py"))
# 13. Fixed Android signing (2026-12-23): release must never fall
# back to the per-runner random debug key (signature conflict on
# upgrade -> forced uninstall -> subscriptions wiped).
check("signing: fixed keystore signing/earstash.jks PKCS12",
      'signing/earstash.jks' in gradle and 'storeType = "PKCS12"' in gradle
      and 'keyAlias = "earstash"' in gradle)
check("signing: release never debug fallback, fails without key",
      'getByName("debug")' not in gradle
      and "Release signing key missing" in gradle
      and "key.properties" not in gradle)
check("signing: CI fails early without ANDROID_KEYSTORE_B64",
      "ANDROID_KEYSTORE_B64 secret is not set" in workflow
      and "APK will use debug signing" not in workflow
      and "ANDROID_KEY_PROPERTIES" not in workflow)
check("signing: keystore gitignored, versionCode stamps run_number",
      "signing/" in read(".gitignore")
      and workflow.count("github.run_number") >= 2)
# ScreenBridge CI 2026-12-23 #48: bare `profile {` in buildTypes is a
# Kotlin DSL script compilation error (type-safe accessors exist only
# for AGP's debug/release; Flutter creates profile at apply time, so
# it must be addressed via getByName). Same for any custom name.
check("gradle: no bare custom buildType accessor (use getByName)",
      not re.search(r"(?m)^\s*(profile|staging|qa)\s*\{", gradle)
      and 'getByName("profile")' in gradle)
check("backup: allowBackup + rules keep store, exclude webview",
      'android:allowBackup="true"' in manifest
      and "app_flutter/earstash.json" in read(
          "android/app/src/main/res/xml/backup_rules.xml")
      and "app_flutter/earstash.json" in read(
          "android/app/src/main/res/xml/data_extraction_rules.xml"))
# 15. Settings slimming (2026-12-25): no server/token/API-key
# setup may creep back (BYO-key AI settings/transcription/
# dialogue generation, planned your-key voice, RSSHub self-host
# plan). Zero-config parts stay: feed transcripts, free
# translation, system-TTS audiobooks, legacy dialogue playback.
check("slim: no BYO-key AI surface in lib/",
      not (ROOT / "lib/core/ai.dart").exists()
      and all(k not in lib_src for k in
              ["AiConfig", "apiKey", "_AiSettings", "aiProviderPresets",
               "generateDialogue", "'ai_settings'", "'ai_endpoint'",
               "'byo_voice'", "'dialogue_generate'", "RSSHub"]))
check("slim: zero-config translation replaces keyed AI",
      "api.mymemory.translated.net" in read("lib/core/translate.dart")
      and "FreeTranslate.translate" in player_page)
check("slim: settings keeps core (sync/opml/cache/update/about)",
      all(k in home for k in
          ["_AccountSyncSection", "'opml_import'", "_SyncSettings",
           "_CacheFolderSettings", "'check_update'", "'about'"]))
check("slim: docs carry no self-host/key setup plan",
      "RSSHub" not in read("docs/aggregation-plan.md")
      and "WebDAV" not in read("docs/sync-plan.md")
      and "bring-your-own-key" not in read("README.md"))
check("slim: store drops orphan ai/interests keys",
      "'ai':" not in read("lib/core/store.dart")
      and "'interests'" not in read("lib/core/store.dart")
      and "'interests'" not in read("lib/core/sync.dart"))
# 16. Sync-code QR + visible sync status (2026-12-28): QR is
# generated offline (pure-Dart package:qr, no camera/scanner
# permission, paste import stays); account-sync failures stay
# on the card instead of the old success masking them.
check("sync-qr: offline qr dep + dialog wired, paste import kept",
      "qr: ^" in pubspec
      and "'sync_qr_btn'" in home
      and "'sync_import'" in home
      and "qrImageFor" in read("lib/core/sync.dart")
      and "CAMERA" not in manifest)
check("sync-status: failure persisted and shown on card",
      "'lastSyncError': lastSyncError" in read("lib/core/store.dart")
      and "recordSyncFailure" in home
      and "'sync_last_failed'" in home)
failed = [r for r in results if not r[1]]
print(f"\nAUDIT {'FAILED' if failed else 'PASSED'}: "
      f"{len(results) - len(failed)}/{len(results)} checks")
sys.exit(1 if failed else 0)

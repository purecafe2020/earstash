# Changelog

## 0.7.4 — sync-code QR + visible sync status (2026-12-28)

- **Sync-code QR + visible sync status**: Settings phone-PC
  sync can now show the sync code as a QR code, generated
  offline on-device (pure-Dart `qr` package, no camera
  permission, no account/server). Scan it with the other
  device's camera, copy the text, and paste-import in
  Earstash there — the paste entry stays. A large library
  gets a labelled compact QR (subscriptions/playlists/
  collections/progress kept; only artwork, descriptions and
  recent plays left out); if even that is too dense to scan,
  the app says so and points at copy/paste instead of
  showing an unreadable QR. Bilibili/Xiaoyuzhou sync cards
  now also keep the last failure (time + error) on the card
  until the next success, instead of still showing the old
  success after a failed sync.

- **Stability audit**: CI now gates packaging on
  `flutter analyze` + full test suite; README download
  version updated to v0.7.3.

## 0.7.3 — simplification, dead entries removed (2026-12-25)

- **Settings slimmed — nothing to configure**: the
  bring-your-own-key AI section is gone (endpoint / API key /
  model fields, free-provider presets, sign-up links), along
  with AI transcription, keyed chat translation, two-host
  dialogue generation and the planned "your-key voice" entry.
  Registering for a key and pasting endpoint + model names is
  setup burden the app should not pass to users, and none of it
  is the core (screen-off listening, aggregation, Bilibili /
  Xiaoyuzhou sync). What stays needs no setup: feed-provided
  transcripts with tap-to-seek, one-tap free subtitle
  translation (daily quota, honest error when exhausted),
  text → audiobook with the system voice, and dual-voice
  playback of dialogue books created by older versions.
  Subscriptions, playlists, collections and books are
  untouched; the old AI/interests keys in the store file are
  dropped on save. The RSSHub self-host idea and the
  cloud/WebDAV sync plan were also removed from the docs —
  sync stays the zero-account sync code.

- **Removed YouTube account login & sync**: Google blocks
  sign-in inside embedded WebViews ("this browser or app may
  not be secure") — verified on device, including with a
  Firefox user agent — so the YouTube login entry, its
  subscriptions/playlists/liked sync, the login flag and the
  signed-in parsing retry are gone rather than left as dead
  entries. No cookie import was added. YouTube guest search,
  public-link parsing and collect/jump are unchanged; a
  bot-checked guest parse now says so honestly instead of
  pointing at a login that cannot work. Bilibili (SMS/password)
  and Xiaoyuzhou (phone code) login + sync are unchanged, as
  are other platforms' public search and collect/jump.
  Previously synced YouTube subscriptions/playlists stay in
  your library; the old login flag is ignored and dropped.

- **Network stays zero-config**: there is no in-app manual
  proxy setting to fill in — search, parsing and playback use
  your system / own network as-is, so on a suitable network
  it just works on open. (The internal loopback forwarder
  that supplies signed-CDN headers and paces pulling is
  unchanged; it is not a proxy you configure.)

## 0.7.2 — login & signing fix (2026-12-23)

- **Login fixes**: YouTube phone login uses a shared Firefox
  identity to avoid embedded-browser blocking; Bilibili and
  Xiaoyuzhou phone login now guide SMS/verification-code sign-in
  (scanning your own phone's QR code is impossible); popup,
  back-key and cookie-flush fixes; expired sign-in flags clear
  themselves instead of looping sync. Real-account login on
  device still being verified — please report platform + exact
  prompt if blocked.
- **Fixed Android signing**: releases now use one fixed key, so
  future updates install over the old version. **One-time
  transition**: v0.7.1 and earlier were signed with random debug
  keys, so upgrading to 0.7.2 may report a signature conflict.
  Export your sync code first, then uninstall the old version,
  install 0.7.2 and import the sync code — do not uninstall
  before exporting, or subscriptions will be lost.

## 0.7.1 — account sync (2026-12-22)

- Account sync redesigned for scale: one card per platform
  (name + status + one Log in/Sync button, long-press to
  re-login or clear the flag), "Sync all" on top syncs every
  signed-in platform with a combined report; last sync time
  and counts persist and show on each card.

- Account sync + cleaner UI: Bilibili QR login syncs favorite
  folders (→ playlists) and followings (→ collections);
  Xiaoyuzhou QR login syncs subscribed podcasts (→ collections),
  both one-way through the logged-in WebView session, no
  cookie/token export. The aggregate/hub tab is hidden — sync
  lives in Settings, the collection queue in My library.
  Platforms without a real account-sync route (Spotify needs a
  registered OAuth client id; Apple/喜马拉雅/云听/央视频/
  抖音精选/番茄畅听) no longer show entry cards; their public
  search and link collect/jump still work from the search box.

- YouTube library sync (Settings → 同步 YouTube 收藏): one-way
  pull of own subscriptions (→ Ear subscriptions via channel
  RSS), playlists (→ playlists + collections) and liked videos
  (→ YouTube · 喜欢 playlist) through the logged-in WebView
  session (Innertube browse, continuation paging, dedupe on
  re-sync). Never writes back; no cookie export.

- YouTube own-account login (Settings): when guest parsing is
  bot-checked (LOGIN_REQUIRED), retry inside the device WebView
  with the user's own session (Windows WebView2 / Android
  WebView). Session never leaves the WebView — no cookie read,
  export or storage; paid/private/age-restricted not bypassed.
  Guest parsing unchanged and still first.

## 0.7.0 — large-screen + queue continue (2026-12-21)

- Queue end under a minute sleep timer now auto-continues with
  featured picks until the timer expires (was: sat silent with the
  countdown still running); if nothing can continue, the timer is
  cleared instead of counting down in silence. 播完本集 unchanged.
- Large-screen TV/car mode: Android TV (Leanback launcher + banner,
  UiMode detect) and car head units get side navigation rail,
  1.3x text, obvious D-pad focus; Settings auto/on/off override for
  boxes/head units that report as phones. Phone/tablet unchanged.

- Search: only directly searchable sources stay in the dropdown
  (public API/directory or DuckDuckGo-indexed official pages:
  云听/抖音精选/Spotify). 番茄畅听 removed as a search source —
  no public search route and barely indexed; hub paste-collect
  remains, revisit when solvable. Overseas audited the same way
  (all searchable, none removed). No official-search jump card,
  no faked in-app search.

- Dark theme redesigned softer slate ladder (bg #2C2E35, panel
  #363943, panel2 #414551): #1E1F22 still read too black. Text/muted
  contrast on bg 11.7 / 7.2 (WCAG AA), shared with ScreenBridge.

## 0.4.3 — mobile batch (2026-12-17)

- Player bottom actions wrap (no clipped icons on phones); sleep
  timer custom minutes (1-720).
- Playback failure rolls the queue back and shows the error: mini
  bar / play-pause icon always match what is actually playing.
- Settings AI fields: labels above inputs (no floating-label overlap).
- Dark theme softened (bg #1E1F22, was near-black #101012).
- YouTube: chosen audio URL is probed; unreachable on this egress
  falls through clients and errors honestly instead of silent no-play.
- Discovery strengthened: keyword search via Apple Podcasts public
  catalog (iTunes Search API, subscribe public RSS), platform picks
  and a find/configure-sources guide. Links/RSS still parse as before.

## 0.4.2 — Android CI transient retry (2026-12-16)

- Build APK step retries once on transient network signatures
  (Maven 429, connection reset/timeout, 502/503) and emits Gradle
  "What went wrong" cause block as ::error:: annotations, modeled
  on ScreenBridge (v0.4.1 Android job failed at Build APK while
  Windows shipped).

## 0.4.1 — Windows CI audit fix (2026-12-16)

- Audit preflight forces UTF-8 stdout + PYTHONUTF8 in Windows CI;
  cp1252 console crashed printing CJK/em-dash details (v0.4.0
  Windows job failed, Android shipped). Includes Unreleased below.

## Unreleased (in 0.4.1)

- Parsing expansion (compliant public only): Xiaoyuzhou episode
  (og:audio) and podcast pages (latest public episode), Apple
  Podcasts episode/show via public iTunes lookup, Ximalaya public
  free /sound/ pages when og:audio is published. Spotify/Douyin/
  Yunting/SoundCloud have no public full audio -> honest
  unsupported message listing supported types. No login/paywall
  bypass anywhere.

- Home fixes (2026-12-16 screenshot): recommendations are compact
  list rows (X follow-suggestion style, ~52px avatar, title +
  one-line desc, play + subscribe; 1/2/3 columns by width)
  instead of big grid cards; filter logic fixed (全部 = all 34,
  was capped at 12, fewer than 中文 13 / English 21; chips show
  counts); address bar gets a clear (×) button; RSS failures are
  friendly (HTML 403/region-block pages like xyzfm, HTTP errors,
  damaged XML, network) instead of raw XmlParserException.

- Windows card fix: recommendation grid columns now grow with
  window width so cards/logos stay <=220px (1920px window:
  9 cols of ~198px instead of 4 huge ~460px cards), card height
  follows actual card width, artwork aspect 1.35 (less banner
  crop); continue-listening rail 84 -> 100px, fixing the 3px
  bottom overflow. Audit + tests guard the sizing.

- Prototype batch: home per approved prototype (greeting, parse
  pill + local-search note, continue-listening rail with progress,
  recommendations double-column grid — 3/4 cols on wide windows —
  with real RSS itunes:image logos for all 34 feeds, small category
  chips, subscription updates list, artwork mini player with
  prev/next); unified CJK font stack + body 14/1.45; player
  lyric-style AI subtitles (badge, bilingual/original/translation
  toggle, current line enlarged, tap-to-seek, faded neighbours);
  text -> two-host dialogue podcast (BYO-key A/B script, dual-voice
  TTS alternating, honest single-voice fallback without a key).

- Home redesign: curated recommendations are the first screen —
  featured horizontal card rail (cover block, title, category,
  one-tap subscribe / play latest / add to playlist), compact
  link-parse row under it, then per-category rails; continue /
  subscriptions / playlists / text-to-audiobook moved below.
  Preferred language leads the rails. Audit guards the order.

- Windows local build: `/utf-8` compile option (directory scope,
  before plugins) so plugin sources build on Chinese Windows
  codepage 936 instead of failing C4819-as-error in
  just_audio_windows. Audit guards it.

## 0.4.0 — Free aggregation pivot (2026-12-16)

- Pure FREE app: Pro/paid placeholders and gating UI removed
  (no buyout, no license key, no paywall). BYO-key AI subtitles
  remain user-key features billing to the user's own provider.
- Curated catalog: 34 excellent public podcast RSS feeds
  (13 zh + 21 en, categorized, searchable, language/category
  filters), every URL verified live 2026-12-16 (HTTP 200 + RSS
  XML + enclosures). One-tap subscribe, or add the latest
  10 episodes to a playlist.
- Playlists: build your own from catalog/subscriptions/parsed
  links; play, reorder, rename, delete; share/export as text,
  OPML (round-trips back in), RSS 2.0, and M3U. Import playlist
  OPML; subscription OPML import/export unchanged.
- Link parsing paired with RSS conversion: a parsed link (or a
  whole playlist/subscription) exports as valid RSS 2.0 with
  proper enclosure types and XML escaping. Honest note in-app:
  podcast enclosures are stable, signed Bilibili/YouTube stream
  URLs expire, so that RSS is a snapshot.
- Push-stream: no fake RTMP. Export the playlist as M3U and hand
  it to OBS/ffmpeg or another push tool.
- TTS, subtitles (3 layers) and update check unchanged.

## 0.3.1 — First real post-0.1.0 build (2026-12-14)

- Root cause found by inspecting the shipped v0.3.0 Windows zip:
  GitHub `main` was still at the v0.1.0 commit (e0cc0f1), so the
  v0.2.0/v0.2.1/v0.3.0 tags rebuilt 0.1.0 code (About showed 0.1.0,
  no preset podcasts, mojibake unfixed). This release is the first
  to actually contain the 0.2.0-0.3.0 work plus the download link.
- Build audit now checks appVersion matches pubspec and that the
  updater/presets modules exist, so a stale-code build fails fast.

- Settings/About now always shows the manual download/update link
  (github.com/purecafe2020/earstash/releases/latest) with open-in-browser
  and copy actions; manual update-check failure shows the same link in a
  dialog instead of a dead-end message, so a missed update push never
  blocks getting the new version.

## 0.3.0 — Update check + link parsing fix + preset podcasts (2026-12-14)

- Update check: GitHub Releases (purecafe2020/earstash) checked on
  launch (throttled 24h, silent on failure) and manually in Settings;
  prompt shows notes, download to Documents/updates or copy link.
- Link parsing audit/fix: Bilibili now uses guest buvid + WBI-signed
  playurl (unsigned route hit -412 risk control / empty DASH), honours
  ?p=N parts and av ids, honest per-code diagnostics; YouTube tries
  VISIONOS -> ANDROID -> IOS -> WEB_EMBEDDED Innertube clients (single
  ANDROID client returned LOGIN_REQUIRED/ciphered-only), playback UA
  matches issuing client, HLS manifest fallback, all-client failure
  diagnostics. Direct audio URLs (.mp3/.m4a/...) also accepted.
- Preset podcasts: curated common feeds (zh + en, verified live)
  with one-tap subscribe on Home; Xiaoyuzhou open RSS pastes as before.

## 0.2.1 — Android startup fix (2026-12-14)

- Fix Android stuck on splash screen: MainActivity now extends
  audio_service's AudioServiceActivity (shared FlutterEngine), as
  required by audio_service; a plain FlutterActivity made
  AudioService.init() throw on Android before runApp.
- Startup is non-blocking: runApp first, store/audio init in the
  background with timeouts; init failure shows an honest in-app
  error banner with retry instead of a hung launch screen.
- Build audit gains Android startup checks (activity class,
  manifest service/receiver/permissions, runApp-before-init).

## 0.2.0 — Subtitles + AI translation (2026-12-13)

- Fix title mojibake (Isnâ€™t): feeds decoded from raw bytes
  (BOM > XML declaration > HTTP charset > UTF-8) instead of
  package:http's latin1 fallback; double-encoded UTF-8 repaired.
- Queue cap: huge feeds (3000+ episodes) queue a 100-episode window
  around the tapped episode; queue label shows n/total honestly.
- Subtitles layer 1 (free): podcast:transcript tags (SRT/VTT/JSON)
  parsed, synced highlight + auto-scroll in player, tap line to seek.
- Subtitles layer 2/3 (BYO key): Whisper-compatible AI transcription
  (25 MB upload cap stated honestly) and chat-model AI translation
  with bilingual toggle; endpoint/key/models in Settings, stored
  locally only, costs bill to the user's provider, no markup.
  Subtitle lines + translations cached per episode (last 20).
- New Earstash icon (ear + waveform, neutral) for Android/Windows.
- Build audit scripts/audit-build.py wired as CI preflight (both jobs).

## 0.1.0 — MVP skeleton (2026-12-13)

- Design system: neutral dual theme (light default #F7F7F5 / dark
  #101012, follow-system, single icon toggle), zh/en registry i18n,
  pricing by UI language (zh ¥99.99 / others $19.99, placeholder page).
- Podcasts: RSS subscribe (open feeds incl. Xiaoyuzhou-style), episode
  list + refresh, OPML import/export.
- Link → audio: public Bilibili (DASH audio) and YouTube (Innertube
  audio format) links; closed/paywalled platforms refused with honest
  message; no DRM/login/region bypass.
- Local files: import files or folder into library, unified queue.
- Text → audiobook: paste text / import .txt, chapter auto-split,
  system TTS with chapter progress; premium BYO-key voice placeholder
  with honest cost note.
- Player: queue, speed 0.75–3x, sleep timer, background/screen-off
  playback with notification controls (audio_service), progress
  persistence + continue-listening.
- Tests: RSS/OPML/chapter-split/progress/compliance unit tests.

# Earstash

**粘贴链接，熄屏听。** Paste a link. Pocket your phone. Keep listening.

Earstash is a **free, open-source (MIT)** aggregation platform for
listening: curated domestic + overseas podcast RSS, your own account
sync (Bilibili / Xiaoyuzhou), link parsing, playlists you
build and share — screen-off, one queue, one progress.

## Download (v0.7.1)

- Android APK / Windows zip:
  https://github.com/purecafe2020/earstash/releases/tag/v0.7.1

## What it does (0.7.1)

- **Curated catalog**: verified zh/en podcast feeds (news, tech,
  business, interview, culture, comedy, health, games, English
  learning), searchable with language/category filters. One-tap
  subscribe; any open RSS URL also subscribes by paste.
- **Account sync (your own accounts)**: log in on the official pages
  inside the app — login state stays on your device, no cookie export.
  - Bilibili: SMS/password login syncs favorite folders and
    followed creators.
  - Xiaoyuzhou: phone-code login syncs subscribed podcasts.
  - YouTube has no account login/sync: Google blocks sign-in
    inside embedded WebViews, so YouTube stays guest-only
    (public search, public-link parsing, collect) and a
    bot-checked guest parse fails honestly. No cookie import.
  - One card per platform in Settings, plus "Sync all".
  Platforms that cannot sync compliantly are not shown as entries;
  public search and link collect/jump remain where available.
- **Aggregate search**: one search box, domestic/overseas toggle,
  only directly searchable public sources.
- **Link → audio → RSS**: paste a public Bilibili / YouTube link, get
  the audio track, listen with the screen off, add it to a playlist,
  or convert it to an RSS 2.0 feed. Honest errors when a link cannot
  be resolved (login/region/ciphered).
- **Playlists**: build your own from catalog, subscriptions, sync and
  parsed links; share/export as text, OPML, RSS 2.0 or M3U
  (push-export to OBS/ffmpeg; no built-in RTMP).
- **Local files & text → audiobook**: import audio files/folders, or
  paste text / import .txt with auto chapter split and system TTS.
- **Subtitles**: feed-provided transcripts show lyric-style with
  tap-to-seek; one tap translates them free (no account, no API
  key, nothing to configure — daily free quota applies).
- **Player**: queue with auto-continue, 0.75–3x speed, sleep timer,
  notification/lock-screen controls, background/screen-off playback,
  reconnect + resume + cache-while-playing with paced pulling,
  new-episode badges, per-subscription sort, TV/car large-screen mode.
- **Design**: neutral light/dark themes, zh/en UI.

## Compliance boundary

Listen to what you have the right to listen to. Earstash works only
with public links/feeds you provide and your own accounts logged in
on official pages. It does **not** parse closed or paywalled
platforms （番茄畅听 / 喜马拉雅付费 / 网易云·QQ音乐 VIP 等；喜马拉雅仅公开免费
单集）, does not bypass DRM, logins, paywalls or regions, ships no
infringing built-in sources or borrowed accounts, and never uses
third-party parser services. Content responsibility is the user's.

## Pricing

Free. Everything, with no paywall, no Earstash account, and
nothing to configure: no server, token or API key is ever asked
for in Settings.

## Tech

Flutter (Android + Windows). `just_audio` + `audio_service`,
`flutter_tts`, `http`/`xml`, JSON document store. No server of ours;
data and login state stay on device. There is no in-app manual
proxy setting: search, parsing and playback use your system / own
network as-is.

## License

MIT — see [LICENSE](LICENSE).

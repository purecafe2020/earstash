# Earstash

**粘贴链接，熄屏听。** Paste a link. Pocket your phone. Keep listening.

Earstash is a **free** curated aggregation platform for listening:
excellent domestic + overseas podcast RSS recommended, you pick and
build your own playlist, then share it or push-export it. Plus
public-link parsing paired with RSS conversion, your own files, and
text-to-audiobook — screen-off, one queue, one progress.
Sister product to ScreenBridge (lnjianlong.com).

## What it does (0.4.0)

- **Curated catalog**: 34 verified zh/en podcast feeds (news, tech,
  business, interview, culture, comedy, health, games, English
  learning), searchable with language/category filters. One-tap
  subscribe, or add the latest episodes to your playlist. Any open
  RSS URL (incl. Xiaoyuzhou-style) also subscribes by paste.
- **Playlists**: build your own from catalog, subscriptions and
  parsed links; share/export as text, OPML (imports back), RSS 2.0
  or M3U. Subscription OPML import/export included.
- **Link → audio → RSS**: paste a public Bilibili / YouTube link, get
  the audio track, listen with the screen off, add it to a playlist,
  or convert it to an RSS 2.0 feed (copy/save). Honest errors when a
  link cannot be resolved (login/region/ciphered); signed stream URLs
  expire, so link-RSS is a snapshot — podcast enclosures are stable.
- **Push-stream**: no built-in RTMP; export a playlist as M3U and hand
  it to OBS/ffmpeg or another push tool.
- **Local files**: import audio files or a whole folder (audiobook by
  folder order), unified queue with everything else.
- **Text → audiobook**: paste text or import .txt, auto chapter split,
  system TTS playback with per-chapter progress. Your-key voices are
  planned; cost goes to your provider, we never touch it.
- **Player**: queue, 0.75–3x speed, sleep timer, notification/lock-screen
  controls, background playback, continue-listening.
- **Design**: neutral light/dark themes (light default, follow-system
  option), zh/en UI (registry i18n; ja/ko ready to add).

## Compliance boundary

Listen to what you have the right to listen to. Earstash parses only
public links you provide and open RSS feeds. It does **not** parse closed
or paywalled platforms （番茄小说 / 喜马拉雅 / 网易云·QQ音乐 VIP 等）, does not
bypass DRM, logins, paywalls or regions, ships no built-in sources or
search index, and never uses third-party parser services or borrowed
accounts. Content responsibility is the user's.

## Pricing

Free. Everything — catalog, playlists, link parsing, RSS conversion,
share/push export, TTS, subtitles — with no paywall and no account.
The only costs that can occur are your own: bring-your-own-key AI
transcription/translation bills to your provider via your key.

## Tech

Flutter (Android + Windows). Lean by design: `just_audio` (audio-only,
no video native libs) + `audio_service` for media session/notification,
`flutter_tts` for system voices, `http`/`xml` for feeds, JSON document
store. No account, no server of ours, data stays on device.

## Status

Locally verified: `flutter analyze`, unit tests for catalog, RSS
generation, OPML round-trip, M3U, chapter-split, progress and
compliance. Native playback, background service and TTS need
on-device verification (Windows/Android).

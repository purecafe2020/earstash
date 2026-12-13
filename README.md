# Earstash

**粘贴链接，熄屏听。** Paste a link. Pocket your phone. Keep listening.

Earstash is a screen-off listening app: podcast RSS, public-link audio
parsing, your own files, and text-to-audiobook — one queue, one progress,
buy once. Sister product to ScreenBridge (lnjianlong.com).

## What it does (MVP 0.1.0)

- **Podcasts**: subscribe by RSS URL (open feeds incl. Xiaoyuzhou-style),
  episode list, OPML import/export, resume progress.
- **Link → audio**: paste a public Bilibili / YouTube link, get the audio
  track, listen with the screen off. Honest errors when a link cannot be
  resolved (login/region/ciphered).
- **Local files**: import audio files or a whole folder (audiobook by
  folder order), unified queue with everything else.
- **Text → audiobook**: paste text or import .txt, auto chapter split,
  system TTS playback with per-chapter progress. Premium voices via your
  own API key are planned (Pro); cost goes to the provider, no markup.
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

One-time buyout, one code / 2 devices, no subscription — same as
ScreenBridge: **¥99.99** in the Chinese UI (Xiaodou), **$19.99** in
English/Japanese/Korean UI (Gumroad, USD). Podcast basics, local files,
queue/speed/sleep/resume are free; link parsing and premium TTS are Pro.
(Purchase entry opens after MVP validation; skeleton shows pricing only.)

## Tech

Flutter (Android + Windows). Lean by design: `just_audio` (audio-only,
no video native libs) + `audio_service` for media session/notification,
`flutter_tts` for system voices, `http`/`xml` for feeds, JSON document
store. No account, no server of ours, data stays on device.

## Status

MVP skeleton, locally verified: `flutter analyze` clean, unit tests for
RSS/OPML/chapter-split/progress/compliance. Native playback, background
service and TTS need on-device verification.

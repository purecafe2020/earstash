# Changelog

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

# Changelog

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

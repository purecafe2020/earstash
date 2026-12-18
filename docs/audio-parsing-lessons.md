# Audio parsing lessons (Earstash + ScreenBridge, 2026-12-18)

Device evidence: Bilibili 鬼吹灯 ep1 played, ep2 switch failed
`upos-sz-mirrorhw.bilivideo.com 403` after resolving twice;
YouTube results listed but just_audio_windows load error.
VM probes of the same Bilibili cid: every mirror/tier 206 —
so these are egress/mirror-specific, not dead content.

## Rules learned

1. **Probe the whole candidate chain, not the primary.**
   A probe that throws on the first 403 makes backup mirrors
   unreachable code. Order: mid audio tier base → its backups
   (akamai) → high tier → low tier; probe each, diag each host.
2. **fnval=4048 + qn=80** (yt-dlp's playurl shape), WBI-signed,
   guest buvid; Referer = the video page URL, UA consistent
   between API, probe, proxy and player.
3. **Don't re-resolve identically after a fresh resolve fails.**
   It re-rolls the same mirror and invites -412. Drop the guest
   fingerprint first so mirror assignment can change, once.
4. **googlevideo: bounded ranges only.** Open-ended GETs are
   throttled/refused; chunk upstream (first 512KiB, then 1MiB),
   retry a refused chunk once with the `&range=start-end` URL
   form (ScreenBridge-verified), stream unbuffered.
5. **Windows backend drops headers** (just_audio_windows):
   signed CDNs go through the loopback proxy only; proxy must
   emit a sniffable content-type (audio/mp4), cheap HEAD
   (range 0-0), and stage diagnostics (host/status, no signed
   URLs) into the player log — silent proxy = undiagnosable.
6. **YouTube clients**: guest visitorData required; VISIONOS /
   ANDROID_VR give direct audio, ANDROID is ciphered-only now;
   low-bitrate mp4 (itag 139 class) starts fastest on weak
   egress. Bot-checked egress still fails honestly with
   per-client reasons.
7. Compliance unchanged: public guest routes only; member /
   region / paid content errors honestly, never bypassed.

ScreenBridge (tomorrow, with dark UI): apply 1/3 to its Bilibili
durl backup chain and check its range-proxy diagnostics cover
the audio-only path; it already has 4/5 for video.

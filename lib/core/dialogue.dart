/// Playback parser for dialogue books created by older versions
/// (A/B script lines stored as `A: ...` / `B: ...` inside the
/// book chapter text). Generation was removed 2026-12-25 — it
/// needed the user's own AI API key — but books already in the
/// library keep their dual-voice playback; user data is not
/// deleted or degraded by the slimming.
class DialogueLine {
  final String speaker; // 'A' | 'B'
  final String text;
  const DialogueLine(this.speaker, this.text);
}

class Dialogue {
  static final _lineRe = RegExp(
      r'^\s*(?:\*\*)?([ABab]|主持人[ABab]|Host\s*[ABab])(?:\*\*)?\s*[:：]\s*(.+)$');

  /// Parse an A/B script into lines. Non-matching lines continue
  /// the previous speaker; leading junk is dropped. Returns []
  /// when the text is not a two-voice dialogue (plain text books
  /// read single-voice).
  static List<DialogueLine> parseScript(String script) {
    final out = <DialogueLine>[];
    for (final raw in script.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final m = _lineRe.firstMatch(line);
      if (m != null) {
        final tag = m.group(1)!.toUpperCase();
        final speaker = tag.contains('B') ? 'B' : 'A';
        final text = m.group(2)!.trim();
        if (text.isNotEmpty) out.add(DialogueLine(speaker, text));
      } else if (out.isNotEmpty && !line.startsWith('#')) {
        final last = out.removeLast();
        out.add(DialogueLine(last.speaker, '${last.text} $line'));
      }
    }
    // A real dialogue needs both voices.
    final speakers = out.map((l) => l.speaker).toSet();
    return speakers.length < 2 ? const [] : out;
  }
}

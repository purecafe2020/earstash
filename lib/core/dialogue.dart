/// Two-host dialogue podcast (NotebookLM-style): AI rewrites the
/// user's text as an A/B conversation script; TTS reads it in
/// alternating voices. Script lines are stored as `A: ...` / `B: ...`
/// inside the book chapter text, so persistence needs no schema change.
class DialogueLine {
  final String speaker; // 'A' | 'B'
  final String text;
  const DialogueLine(this.speaker, this.text);
}

class Dialogue {
  static const maxInputChars = 12000;

  static final _lineRe = RegExp(
      r'^\s*(?:\*\*)?([ABab]|主持人[ABab]|Host\s*[ABab])(?:\*\*)?\s*[:：]\s*(.+)$');

  /// Parse an AI script into lines. Non-matching lines continue the
  /// previous speaker; leading junk is dropped. Returns [] when the
  /// script has no recognizable dialogue (caller falls back honestly).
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

  static String serialize(List<DialogueLine> lines) =>
      lines.map((l) => '${l.speaker}: ${l.text}').join('\n');

  static bool isDialogue(String chapterText) =>
      parseScript(chapterText).isNotEmpty;

  /// Prompt for the user's own chat model (BYO key). Same language as
  /// the source text; facts only from the text, no invented claims.
  static String systemPrompt(bool zh) => zh
      ? '把用户给的文本改写成一期双人对话播客稿。两位主持人 A 和 B 自然轮流发言，'
          '像聊天一样把内容讲清楚：A 主讲、B 提问和补充。每行严格以 "A: " 或 "B: " 开头，'
          '不要标题、不要舞台指示、不要 Markdown。只用原文事实，不编造。'
          '总长度约原文的 60%-100%，口语化，适合朗读。'
      : 'Rewrite the user text as a two-host dialogue podcast script. '
          'Hosts A and B alternate naturally: A explains, B asks and adds. '
          'Every line must start exactly with "A: " or "B: ". No titles, '
          'no stage directions, no Markdown. Use only facts from the text; '
          'invent nothing. About 60-100% of the original length, spoken style.';
}

/// Split pasted/imported text into listenable chapters.
/// Heuristics: Chinese/English chapter headings; fallback chunking by
/// paragraph to ~4000 chars so TTS progress stays meaningful.
class ChapterSplit {
  static final _heading = RegExp(
    r'^\s*(第[0-9一二三四五六七八九十百千零两]+[章回节卷部篇].{0,40}|'
    r'Chapter\s+\d+.{0,60}|CHAPTER\s+\d+.{0,60}|'
    r'#{1,3}\s+.{1,60})\s*$',
    multiLine: true,
  );

  static ({List<String> titles, List<String> texts}) split(String raw,
      {int maxChars = 4000}) {
    final text = raw.replaceAll('\r\n', '\n').trim();
    if (text.isEmpty) return (titles: [], texts: []);
    final matches = _heading.allMatches(text).toList();
    final titles = <String>[];
    final texts = <String>[];
    if (matches.length >= 2) {
      // Preamble before first heading becomes its own chapter if sizable.
      final first = matches.first;
      if (first.start > 200) {
        titles.add('序章');
        texts.add(text.substring(0, first.start).trim());
      }
      for (var i = 0; i < matches.length; i++) {
        final m = matches[i];
        final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
        final body = text.substring(m.end, end).trim();
        if (body.isEmpty) continue;
        titles.add(m.group(0)!.trim().replaceFirst(RegExp(r'^#+\s*'), ''));
        texts.add(body);
      }
    } else {
      // No headings: chunk by paragraphs.
      final paras = text.split(RegExp(r'\n\s*\n'));
      var buf = StringBuffer();
      var n = 1;
      void flush() {
        if (buf.isEmpty) return;
        titles.add('第$n节');
        texts.add(buf.toString().trim());
        buf = StringBuffer();
        n++;
      }

      for (final p in paras) {
        if (buf.length + p.length > maxChars && buf.isNotEmpty) flush();
        buf.writeln(p.trim());
        buf.writeln();
      }
      flush();
    }
    // Sub-split overlong chapters at paragraph boundaries.
    final t2 = <String>[];
    final x2 = <String>[];
    for (var i = 0; i < texts.length; i++) {
      if (texts[i].length <= maxChars * 2) {
        t2.add(titles[i]);
        x2.add(texts[i]);
        continue;
      }
      final sub = split(texts[i], maxChars: maxChars);
      for (var k = 0; k < sub.texts.length; k++) {
        t2.add('${titles[i]} (${k + 1}/${sub.texts.length})');
        x2.add(sub.texts[k]);
      }
    }
    return (titles: t2, texts: x2);
  }

  /// Estimated listening minutes at ~350 chars/min (zh) blended.
  static int estMinutes(String text) =>
      (text.length / 350).ceil().clamp(1, 100000);
}

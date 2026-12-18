import 'package:earstash/core/dialogue.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/theme.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('catalog: every preset has real https artwork logo', () {
    expect(presetFeeds.length, 97);
    for (final p in presetFeeds) {
      expect(p.artworkUrl, isNotNull, reason: p.title);
      expect(p.artworkUrl!.startsWith('https://'), isTrue,
          reason: p.title);
    }
  });

  test('theme: unified CJK font stack + body 14/1.45', () {
    final t = AppTheme.light();
    expect(AppTheme.fontStack, contains('Microsoft YaHei UI'));
    expect(AppTheme.fontStack, contains('PingFang SC'));
    expect(t.textTheme.bodyMedium!.fontSize, 14);
    expect(t.textTheme.bodyMedium!.height, 1.45);
    expect(t.chipTheme.labelStyle!.fontSize, 11);
  });

  test('dialogue: parses A/B script, continuations, rejects monologue',
      () {
    final lines = Dialogue.parseScript('''
# 标题
A: 今天聊聊芯片。
B：国产替代到哪一步了？
A: 先看数据，
这行是续句。
**B**: 明白了。
''');
    expect(lines.length, 4);
    expect(lines.map((l) => l.speaker).join(), 'ABAB');
    expect(lines[2].text, contains('续句'));
    expect(Dialogue.serialize(lines), contains('B: 明白了'));
    expect(Dialogue.isDialogue(Dialogue.serialize(lines)), isTrue);
    expect(Dialogue.parseScript('A: 只有一个人。\nA: 还是我。'), isEmpty);
    expect(Dialogue.parseScript('普通文本没有对话。'), isEmpty);
  });
}

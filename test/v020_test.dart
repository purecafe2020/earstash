import 'dart:convert';

import 'package:earstash/core/ai.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/rss.dart';
import 'package:earstash/core/subtitles.dart';
import 'package:earstash/core/text_decode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TextDecode mojibake', () {
    test('utf8 bytes without charset decode correctly', () {
      final bytes = utf8.encode('Isn’t Dead — 标题');
      expect(TextDecode.decodeBytes(bytes), 'Isn’t Dead — 标题');
    });
    test('declared latin1 but body utf8 still correct', () {
      final bytes = utf8.encode('Isn’t');
      expect(
          TextDecode.decodeBytes(bytes,
              contentType: 'application/xml; charset=ISO-8859-1'),
          'Isn’t');
    });
    test('xml declaration encoding respected', () {
      final bytes = utf8.encode('<?xml version="1.0" encoding="UTF-8"?>café');
      expect(TextDecode.decodeBytes(bytes), contains('café'));
    });
    test('double-encoded repair', () {
      expect(TextDecode.repair('Isnâ€™t Dead'), 'Isn’t Dead');
      expect(TextDecode.repair('cafÃ©'), 'café');
    });
    test('legit text untouched', () {
      expect(TextDecode.repair('café — naïve'), 'café — naïve');
      expect(TextDecode.repair('中文标题'), '中文标题');
    });
  });

  group('RSS transcript tags', () {
    const feed = '''
<rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">
<channel><title>Show</title>
<item><title>Ep1</title><guid>g1</guid>
<enclosure url="https://example.com/ep1.mp3" type="audio/mpeg"/>
<podcast:transcript url="https://example.com/ep1.json" type="application/json" language="en"/>
<podcast:transcript url="https://example.com/ep1.srt" type="text/srt" language="en"/>
</item></channel></rss>''';
    test('parses transcripts, picks srt first', () {
      final sub = Rss.parse('https://example.com/feed', feed);
      expect(sub.episodes.single.transcripts.length, 2);
      expect(TranscriptRef.pick(sub.episodes.single.transcripts)?.url,
          'https://example.com/ep1.srt');
    });
  });

  group('Subtitles parse', () {
    test('srt', () {
      final lines = Subtitles.parse(
          '1\n00:00:01,000 --> 00:00:03,500\nHello world\n\n'
          '2\n00:00:04,000 --> 00:00:06,000\nSecond <i>line</i>\n',
          type: 'text/srt');
      expect(lines.length, 2);
      expect(lines.first.start, const Duration(seconds: 1));
      expect(lines.last.text, 'Second line');
    });
    test('vtt short timestamps', () {
      final lines = Subtitles.parse(
          'WEBVTT\n\n00:01.000 --> 00:03.000\nHi\n',
          type: 'text/vtt');
      expect(lines.single.text, 'Hi');
    });
    test('podcast json + whisper json', () {
      final a = Subtitles.parse(
          '{"segments":[{"startTime":1.5,"endTime":3,"body":"A"}]}',
          type: 'application/json');
      expect(a.single.start.inMilliseconds, 1500);
      final b = Subtitles.parse(
          '{"segments":[{"start":0,"end":2,"text":" B "}]}',
          type: 'application/json');
      expect(b.single.text, 'B');
    });
    test('activeIndex', () {
      final lines = Subtitles.parse(
          '1\n00:00:00,000 --> 00:00:02,000\nA\n\n'
          '2\n00:00:05,000 --> 00:00:07,000\nB\n');
      expect(Subtitles.activeIndex(lines, const Duration(seconds: 6)), 1);
      expect(Subtitles.activeIndex(lines, const Duration(seconds: 3)), 0);
    });
  });

  group('AI helpers', () {
    test('parseNumbered', () {
      expect(Ai.parseNumbered('1. 你好\n2、世界\nnoise'),
          {1: '你好', 2: '世界'});
    });
    test('config defaults not configured', () {
      expect(AiConfig().configured, isFalse);
      expect(AiConfig(apiKey: 'k').configured, isTrue);
      expect(AiConfig(endpoint: 'https://x/v1/').base, 'https://x/v1');
    });
  });
}

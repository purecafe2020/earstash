import 'dart:convert';
import 'dart:io';

import 'package:earstash/core/store.dart';
import 'package:earstash/core/subtitles.dart';
import 'package:earstash/core/sync.dart';
import 'package:earstash/core/translate.dart';
import 'package:flutter_test/flutter_test.dart';

/// Settings slimming (2026-12-25, 有用的留/没用的删): nothing in
/// Settings may ask the user for a server / token / API key.
/// BYO-key AI transcription, chat translation, dialogue
/// generation and the planned your-key voice are gone; the
/// zero-config parts (feed transcripts, free translation,
/// system-TTS audiobooks, legacy dialogue-book playback) stay.
void main() {
  String libSrc() => Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => f.readAsStringSync())
      .join('\n');

  test('no BYO-key AI surface left in lib/', () {
    expect(File('lib/core/ai.dart').existsSync(), isFalse);
    final src = libSrc();
    for (final banned in [
      'AiConfig',
      'apiKey',
      '_AiSettings',
      'aiProviderPresets',
      'generateDialogue',
      "'ai_settings'",
      "'ai_endpoint'",
      "'byo_voice'",
      "'dialogue_generate'",
      'RSSHub',
    ]) {
      expect(src, isNot(contains(banned)), reason: banned);
    }
    // Zero-config translation is the replacement, keyless.
    expect(File('lib/core/translate.dart').existsSync(), isTrue);
    expect(src, contains('api.mymemory.translated.net'));
  });

  test('settings keeps the core, drops the setup burden', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    for (final kept in [
      "'appearance'",
      "'large_screen'",
      "'language'",
      "'region_mode'",
      '_CacheFolderSettings',
      "'auto_continue'",
      '_AccountSyncSection',
      "'opml_import'",
      "'opml_export'",
      '_SyncSettings',
      "'check_update'",
      "'about'",
    ]) {
      expect(home, contains(kept), reason: kept);
    }
  });

  test('free translation quota error is honest, no key prompt', () async {
    expect(
        () => FreeTranslate.translate(
            [SubtitleLine(start: Duration.zero, end: const Duration(seconds: 1), text: 'Hello')],
            targetLang: 'zh',
            fetcher: (uri) async =>
                jsonEncode({'responseStatus': 403, 'quotaFinished': true})),
        throwsA(predicate(
            (e) => '$e'.contains('额度') && !'$e'.contains('密钥'))));
  });

  test('old sync code with removed keys merges, subs untouched', () {
    final s = Store();
    final counts = SyncBundle.mergeInto(s, {
      'v': 1,
      'ai': {'apiKey': 'old-secret'},
      'interests': ['tech'],
      'interestsChosen': true,
      'subscriptions': [
        {'feedUrl': 'https://a/feed.xml', 'title': 'A'}
      ],
    });
    expect(counts['subscriptions'], 1);
    expect(s.subscriptions.single.title, 'A');
    expect(SyncBundle.exportJson(s).keys,
        isNot(contains(anyOf('ai', 'interests', 'interestsChosen'))));
  });
}

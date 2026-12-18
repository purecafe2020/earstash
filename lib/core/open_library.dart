import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Open audio library: Internet Archive public audio
/// (LibriVox collection, public-domain readings) via its
/// official advancedsearch + metadata APIs, no key. Verified
/// 2026-12-18: search JSON, metadata file list, mp3 Range 206.
/// Open Library itself hosts no audio (metadata/covers only),
/// so it is not a playback source.
class OpenBook {
  final String identifier;
  final String title;
  final String creator;
  const OpenBook(this.identifier, this.title, this.creator);
  String get coverUrl =>
      'https://archive.org/services/img/$identifier';
}

class OpenLibrary {
  static Future<List<OpenBook>> search(String q) async {
    final uri = Uri.https('archive.org', '/advancedsearch.php', {
      'q': 'collection:librivoxaudio AND (title:($q) OR creator:($q))',
      'fl[]': ['identifier', 'title', 'creator'],
      'rows': '20',
      'output': 'json',
    });
    final res = await http
        .get(uri, headers: {'User-Agent': 'Earstash/1.0'})
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Internet Archive HTTP ${res.statusCode}');
    }
    final docs =
        ((jsonDecode(res.body) as Map)['response'] as Map)['docs'] as List;
    return [
      for (final d in docs)
        OpenBook(
          d['identifier'] as String,
          (d['title'] ?? '') as String,
          d['creator'] is List
              ? (d['creator'] as List).join(', ')
              : (d['creator'] ?? '') as String,
        ),
    ];
  }

  /// Chapter tracks for a book: mp3 files, dropping the 64kb
  /// duplicates when a full-quality twin exists, sorted by name.
  static List<Track> tracksFromFiles(
    OpenBook book,
    List<String> fileNames,
  ) {
    final mp3 = fileNames
        .where((n) => n.toLowerCase().endsWith('.mp3'))
        .toList()
      ..sort();
    final full = mp3.where((n) => !n.contains('_64kb')).toList();
    final use = full.isEmpty ? mp3 : full;
    return [
      for (final n in use)
        Track(
          id: 'ia:${book.identifier}:$n',
          title: n.replaceAll(RegExp(r'\.mp3$', caseSensitive: false), ''),
          subtitle: '${book.title} · LibriVox / Internet Archive',
          uri:
              'https://archive.org/download/${book.identifier}/${Uri.encodeComponent(n)}',
          artwork: book.coverUrl,
          source: TrackSource.link,
        ),
    ];
  }

  static Future<List<Track>> tracks(OpenBook book) async {
    final res = await http
        .get(
          Uri.https('archive.org', '/metadata/${book.identifier}'),
          headers: {'User-Agent': 'Earstash/1.0'},
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Internet Archive HTTP ${res.statusCode}');
    }
    final files = ((jsonDecode(res.body) as Map)['files'] as List? ?? [])
        .map((f) => (f as Map)['name'] as String)
        .toList();
    final t = tracksFromFiles(book, files);
    if (t.isEmpty) throw Exception('No audio files in this item');
    return t;
  }
}

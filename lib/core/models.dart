enum TrackSource { podcast, link, local, text }

/// podcast:transcript reference from RSS.
class TranscriptRef {
  final String url;
  final String? type; // text/srt | text/vtt | application/json
  final String? language;
  const TranscriptRef({required this.url, this.type, this.language});
  Map<String, dynamic> toJson() =>
      {'url': url, 'type': type, 'language': language};
  factory TranscriptRef.fromJson(Map<String, dynamic> j) => TranscriptRef(
        url: j['url'] as String,
        type: j['type'] as String?,
        language: j['language'] as String?,
      );

  /// Prefer timed text formats we parse best: srt > vtt > json.
  static TranscriptRef? pick(List<TranscriptRef> refs, {String? preferLang}) {
    if (refs.isEmpty) return null;
    int score(TranscriptRef r) {
      final ty = (r.type ?? '').toLowerCase();
      var s = ty.contains('srt')
          ? 0
          : ty.contains('vtt')
              ? 1
              : ty.contains('json')
                  ? 2
                  : 3;
      if (preferLang != null &&
          r.language != null &&
          !r.language!.toLowerCase().startsWith(preferLang)) {
        s += 10;
      }
      return s;
    }

    return ([...refs]..sort((a, b) => score(a).compareTo(score(b)))).first;
  }
}

class Track {
  final String id;
  final String title;
  final String subtitle;
  final String uri; // http(s) URL or file path; empty for text chapters
  final String? artwork;
  final TrackSource source;
  final int? durationSec;
  final Map<String, String> headers;
  final String? bookId; // for text chapters
  final int? chapterIndex;
  final String? transcriptUrl;
  final String? transcriptType;
  final DateTime? published; // for RSS export; null when unknown
  final List<String> fallbackUris; // mirror CDN URLs (Bilibili backupUrl)
  final String? sourceUrl; // original page (Bilibili part / YouTube):
  // lazy tracks have empty uri and resolve on play, so a 100-part
  // collection queues fully without 100 signed URLs expiring.

  const Track({
    required this.id,
    required this.title,
    this.subtitle = '',
    required this.uri,
    this.artwork,
    required this.source,
    this.durationSec,
    this.headers = const {},
    this.bookId,
    this.chapterIndex,
    this.transcriptUrl,
    this.transcriptType,
    this.published,
    this.sourceUrl,
    this.fallbackUris = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'uri': uri,
        'artwork': artwork,
        'source': source.name,
        'durationSec': durationSec,
        'headers': headers,
        'bookId': bookId,
        'chapterIndex': chapterIndex,
        'transcriptUrl': transcriptUrl,
        'transcriptType': transcriptType,
        'published': published?.toIso8601String(),
        'sourceUrl': sourceUrl,
        'fallbackUris': fallbackUris,
      };

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        id: j['id'] as String,
        title: j['title'] as String,
        subtitle: (j['subtitle'] as String?) ?? '',
        uri: j['uri'] as String,
        artwork: j['artwork'] as String?,
        source: TrackSource.values.firstWhere(
          (e) => e.name == j['source'],
          orElse: () => TrackSource.local,
        ),
        durationSec: j['durationSec'] as int?,
        headers: ((j['headers'] as Map?) ?? {})
            .map((k, v) => MapEntry(k.toString(), v.toString())),
        bookId: j['bookId'] as String?,
        chapterIndex: j['chapterIndex'] as int?,
        transcriptUrl: j['transcriptUrl'] as String?,
        transcriptType: j['transcriptType'] as String?,
        published: j['published'] == null
            ? null
            : DateTime.tryParse(j['published'] as String),
        sourceUrl: j['sourceUrl'] as String?,
        fallbackUris: ((j['fallbackUris'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
      );
}

class Episode {
  final String guid;
  final String title;
  final String audioUrl;
  final String? artwork;
  final DateTime? published;
  final int? durationSec;
  final List<TranscriptRef> transcripts;
  const Episode({
    required this.guid,
    required this.title,
    required this.audioUrl,
    this.artwork,
    this.published,
    this.durationSec,
    this.transcripts = const [],
  });
  Map<String, dynamic> toJson() => {
        'guid': guid,
        'title': title,
        'audioUrl': audioUrl,
        'artwork': artwork,
        'published': published?.toIso8601String(),
        'durationSec': durationSec,
        'transcripts': transcripts.map((e) => e.toJson()).toList(),
      };
  factory Episode.fromJson(Map<String, dynamic> j) => Episode(
        guid: j['guid'] as String,
        title: j['title'] as String,
        audioUrl: j['audioUrl'] as String,
        artwork: j['artwork'] as String?,
        published: j['published'] == null
            ? null
            : DateTime.tryParse(j['published'] as String),
        durationSec: j['durationSec'] as int?,
        transcripts: ((j['transcripts'] as List?) ?? [])
            .map((e) =>
                TranscriptRef.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class Subscription {
  final String feedUrl;
  String title;
  String? artwork;
  List<Episode> episodes;
  // Human-readable feed info (parsed from channel, shown instead of
  // the raw RSS URL): what it is, who makes it, language, category.
  String? description;
  String? author;
  String? language;
  String? category;
  DateTime? fetchedAt; // last feed fetch; signed enclosures expire
  // New-episode detection （更新提醒）: guids seen at last check,
  // guids flagged new (unplayed), when last checked. Empty/null on
  // subscriptions saved before this existed = baseline not yet set.
  Set<String> seenGuids;
  Set<String> newGuids;
  int newCount;
  DateTime? lastCheckedAt;
  // Episode list order remembered per subscription:
  // true=正序 oldest first, false=倒序 newest first,
  // null=never toggled, keep the feed's own order.
  bool? sortAscending;
  Subscription({
    required this.feedUrl,
    required this.title,
    this.artwork,
    this.episodes = const [],
    this.description,
    this.author,
    this.language,
    this.category,
    this.fetchedAt,
    Set<String>? seenGuids,
    Set<String>? newGuids,
    this.newCount = 0,
    this.lastCheckedAt,
    this.sortAscending,
  })  : seenGuids = seenGuids ?? {},
        newGuids = newGuids ?? {};

  /// Latest episode date = "updated" freshness for labels.
  DateTime? get updated {
    DateTime? best;
    for (final e in episodes) {
      if (e.published != null &&
          (best == null || e.published!.isAfter(best))) {
        best = e.published;
      }
    }
    return best;
  }

  Map<String, dynamic> toJson() => {
        'feedUrl': feedUrl,
        'title': title,
        'artwork': artwork,
        'episodes': episodes.map((e) => e.toJson()).toList(),
        'description': description,
        'author': author,
        'language': language,
        'category': category,
        'fetchedAt': fetchedAt?.toIso8601String(),
        'seenGuids': seenGuids.toList(),
        'newGuids': newGuids.toList(),
        'newCount': newCount,
        'lastCheckedAt': lastCheckedAt?.toIso8601String(),
        'sortAscending': sortAscending,
      };
  factory Subscription.fromJson(Map<String, dynamic> j) => Subscription(
        feedUrl: j['feedUrl'] as String,
        title: j['title'] as String,
        artwork: j['artwork'] as String?,
        episodes: ((j['episodes'] as List?) ?? [])
            .map((e) => Episode.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        description: j['description'] as String?,
        author: j['author'] as String?,
        language: j['language'] as String?,
        category: j['category'] as String?,
        fetchedAt: j['fetchedAt'] == null
            ? null
            : DateTime.tryParse(j['fetchedAt'] as String),
        seenGuids:
            ((j['seenGuids'] as List?) ?? []).map((e) => '$e').toSet(),
        newGuids: ((j['newGuids'] as List?) ?? []).map((e) => '$e').toSet(),
        newCount: (j['newCount'] as int?) ??
            ((j['newGuids'] as List?) ?? []).length,
        lastCheckedAt: j['lastCheckedAt'] == null
            ? null
            : DateTime.tryParse(j['lastCheckedAt'] as String),
        sortAscending: j['sortAscending'] as bool?,
      );
}

class Playlist {
  final String id;
  String name;
  List<Track> tracks;
  Playlist({required this.id, required this.name, this.tracks = const []});
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tracks': tracks.map((e) => e.toJson()).toList(),
      };
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String,
        name: j['name'] as String,
        tracks: ((j['tracks'] as List?) ?? [])
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class TextBook {
  final String id;
  final String title;
  final List<String> chapterTitles;
  final List<String> chapterTexts;
  const TextBook({
    required this.id,
    required this.title,
    required this.chapterTitles,
    required this.chapterTexts,
  });
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'chapterTitles': chapterTitles,
        'chapterTexts': chapterTexts,
      };
  factory TextBook.fromJson(Map<String, dynamic> j) => TextBook(
        id: j['id'] as String,
        title: j['title'] as String,
        chapterTitles:
            ((j['chapterTitles'] as List?) ?? []).map((e) => '$e').toList(),
        chapterTexts:
            ((j['chapterTexts'] as List?) ?? []).map((e) => '$e').toList(),
      );
}

/// Playback progress: seconds into track, or chapter+chunk for text.
class Progress {
  final String trackId;
  final int positionSec;
  final int? durationSec;
  final DateTime updated;
  const Progress({
    required this.trackId,
    required this.positionSec,
    this.durationSec,
    required this.updated,
  });
  double get fraction => (durationSec == null || durationSec == 0)
      ? 0
      : (positionSec / durationSec!).clamp(0, 1);
  bool get finished =>
      durationSec != null && durationSec! > 0 && positionSec >= durationSec! - 5;
  Map<String, dynamic> toJson() => {
        'trackId': trackId,
        'positionSec': positionSec,
        'durationSec': durationSec,
        'updated': updated.toIso8601String(),
      };
  factory Progress.fromJson(Map<String, dynamic> j) => Progress(
        trackId: j['trackId'] as String,
        positionSec: j['positionSec'] as int,
        durationSec: j['durationSec'] as int?,
        updated: DateTime.tryParse(j['updated'] as String? ?? '') ??
            DateTime.now(),
      );
}

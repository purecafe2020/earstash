import 'models.dart';

/// 「最近在听」: what the user actually listens to, derived from
/// real listening history (recent tracks + saved progress) and
/// their subscriptions — no declared-preference questionnaire.
///
/// Entries are grouped by show/source, not by episode: a Bilibili
/// collection, a YouTube channel, a podcast subscription. Ranked
/// by a habit score (time listened, episodes touched, recency),
/// so the thing they return to every day leads. Subscriptions
/// with no listening yet only fill leftover slots, below anything
/// actually played.
class OftenEntry {
  const OftenEntry({
    required this.key,
    required this.title,
    required this.sourceLabel,
    required this.listenedSec,
    required this.episodeCount,
    required this.score,
    this.artwork,
    this.lastPlayed,
    this.subscription,
    this.track,
  });

  final String key;
  final String title;

  /// Where it comes from, in user words: Bilibili / YouTube /
  /// the subscription's own name is the title so '' there.
  final String sourceLabel;
  final String? artwork;

  /// Seconds of saved progress across episodes (position reached,
  /// capped at each episode's duration). An honest proxy for time
  /// spent — seeking can inflate it, so UI wording says 累计听过
  /// only in round numbers.
  final int listenedSec;

  /// Distinct episodes with any saved progress / in recent.
  final int episodeCount;
  final DateTime? lastPlayed;
  final double score;

  /// Set when this is a subscription: tap opens the show page.
  final Subscription? subscription;

  /// Most recent track of the group: tap resumes it directly.
  final Track? track;

  bool get played => episodeCount > 0 || listenedSec > 0;
}

class _Group {
  _Group(this.key, this.title, this.sourceLabel);
  final String key;
  String title;
  final String sourceLabel;
  String? artwork;
  int listenedSec = 0;
  final Set<String> episodeIds = {};
  DateTime? lastPlayed;
  int recentRank = 1 << 30; // index in recent, lower = fresher
  Subscription? subscription;
  Track? track;

  void noteProgress(String episodeId, Progress? p) {
    if (p == null || p.positionSec <= 0) return;
    if (!episodeIds.add(episodeId)) return;
    var sec = p.positionSec;
    if (p.durationSec != null && sec > p.durationSec!) {
      sec = p.durationSec!;
    }
    listenedSec += sec;
    if (lastPlayed == null || p.updated.isAfter(lastPlayed!)) {
      lastPlayed = p.updated;
    }
  }
}

double _score(_Group g, DateTime now) {
  if (g.episodeIds.isEmpty && g.listenedSec == 0) return 0;
  final minutes = (g.listenedSec / 60).clamp(0, 600); // cap 10h
  var score = minutes + g.episodeIds.length * 20.0;
  final last = g.lastPlayed;
  if (last != null) {
    final age = now.difference(last);
    score += age.inDays < 1
        ? 60
        : age.inDays < 7
        ? 40
        : age.inDays < 30
        ? 20
        : 0;
  }
  if (g.recentRank < 30) score += (30 - g.recentRank) * 2;
  return score;
}

/// Group key/title for a non-subscription track. Bilibili parts
/// group by video (collection), YouTube by channel, podcast-ish
/// tracks by show name (subtitle), text books by book.
({String key, String title, String source}) trackGroup(Track t) {
  if (t.id.startsWith('bili:')) {
    final bvid = t.id.split(':').elementAtOrNull(1) ?? t.id;
    var title = t.title.replaceFirst(RegExp(r'^\d+[.、]\s*'), '');
    // "《鬼吹灯》…完整版 · 精绝古城02" -> collection name only.
    final dot = title.lastIndexOf(' · ');
    if (dot > 0) title = title.substring(0, dot);
    return (key: 'bili:$bvid', title: title, source: 'Bilibili');
  }
  if (t.id.startsWith('yt:') || t.subtitle.startsWith('YouTube')) {
    final author = t.subtitle.startsWith('YouTube · ')
        ? t.subtitle.substring('YouTube · '.length)
        : t.subtitle;
    return (
      key: 'yt:$author',
      title: author.isEmpty ? 'YouTube' : author,
      source: 'YouTube',
    );
  }
  // 精选 continuation tracks: subtitle "精选 · Show" / "Featured · Show".
  final featured = RegExp(r'^(精选|Featured) · (.+)$').firstMatch(t.subtitle);
  if (featured != null) {
    return (
      key: 'show:${featured.group(2)}',
      title: featured.group(2)!,
      source: '',
    );
  }
  if (t.bookId != null) {
    return (key: 'book:${t.bookId}', title: t.subtitle, source: '');
  }
  if (t.subtitle.isNotEmpty) {
    return (key: 'show:${t.subtitle}', title: t.subtitle, source: '');
  }
  return (key: 'track:${t.id}', title: t.title, source: '');
}

List<OftenEntry> oftenListened({
  required List<Track> recent,
  required Map<String, Progress> progress,
  required List<Subscription> subscriptions,
  int limit = 6,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  final groups = <String, _Group>{};

  // Subscriptions first: their episodes claim progress/recent by
  // guid, so a subscribed show never also appears as a loose group.
  final guidToSub = <String, Subscription>{};
  for (final s in subscriptions) {
    final g = _Group('sub:${s.feedUrl}', s.title, '')
      ..artwork = s.artwork
      ..subscription = s;
    groups[g.key] = g;
    for (final e in s.episodes) {
      guidToSub[e.guid] = s;
      g.noteProgress(e.guid, progress['pod:${e.guid}'] ?? progress[e.guid]);
    }
  }

  Subscription? subForTrack(Track t) {
    final guid = t.id.startsWith('pod:') ? t.id.substring(4) : t.id;
    return guidToSub[guid] ??
        subscriptions.where((s) => s.title == t.subtitle).firstOrNull;
  }

  for (var i = 0; i < recent.length; i++) {
    final t = recent[i];
    final sub = subForTrack(t);
    final _Group g;
    if (sub != null) {
      g = groups['sub:${sub.feedUrl}']!;
    } else {
      final info = trackGroup(t);
      g = groups.putIfAbsent(
        info.key,
        () => _Group(info.key, info.title, info.source),
      );
      // A fresher track of the same collection may carry a cleaner
      // title; keep the first (most recent) one.
    }
    if (i < g.recentRank) {
      g.recentRank = i;
      g.track = t;
      g.artwork ??= t.artwork;
    }
    final guid = t.id.startsWith('pod:') ? t.id.substring(4) : t.id;
    g.noteProgress(guid, progress[t.id] ?? progress[guid]);
    // In recent but no progress saved yet (just started): still
    // counts as listened-to, with the recency rank as evidence.
    if (!g.episodeIds.contains(guid)) {
      g.episodeIds.add(guid);
    }
  }

  final entries = [
    for (final g in groups.values)
      OftenEntry(
        key: g.key,
        title: g.title,
        sourceLabel: g.sourceLabel,
        artwork: g.artwork,
        listenedSec: g.listenedSec,
        episodeCount: g.episodeIds.length,
        lastPlayed: g.lastPlayed,
        score: _score(g, at),
        subscription: g.subscription,
        track: g.track,
      ),
  ];
  entries.sort((a, b) {
    // Anything actually played outranks a bare subscription.
    if (a.played != b.played) return a.played ? -1 : 1;
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    final la = a.lastPlayed, lb = b.lastPlayed;
    if (la != null && lb != null) {
      final byTime = lb.compareTo(la);
      if (byTime != 0) return byTime;
    } else if (la != null || lb != null) {
      return la != null ? -1 : 1;
    }
    return a.title.compareTo(b.title);
  });
  return entries.take(limit).toList();
}

/// Feed URLs the user actually listens to (for 精选 personalization:
/// categories of these lead, replacing declared interests).
Set<String> listenedFeedUrls({
  required List<Track> recent,
  required Map<String, Progress> progress,
  required List<Subscription> subscriptions,
}) {
  final entries = oftenListened(
    recent: recent,
    progress: progress,
    subscriptions: subscriptions,
    limit: 1 << 30,
  );
  return {
    for (final e in entries)
      if (e.played && e.subscription != null) e.subscription!.feedUrl,
  };
}

/// Human subtitle for a 最近在听 row. [zh] picks the language;
/// numbers stay round (progress is a proxy, not a stopwatch).
String oftenSubtitle(OftenEntry e, {required bool zh, DateTime? now}) {
  final parts = <String>[];
  if (e.sourceLabel.isNotEmpty) parts.add(e.sourceLabel);
  if (!e.played) {
    parts.add(zh ? '已订阅' : 'Subscribed');
    final n = e.subscription?.episodes.length ?? 0;
    if (n > 0) parts.add(zh ? '$n 集' : '$n episodes');
    return parts.join(' · ');
  }
  if (e.episodeCount > 1) {
    parts.add(zh ? '听过 ${e.episodeCount} 集' : '${e.episodeCount} episodes');
  }
  final hours = e.listenedSec / 3600;
  if (hours >= 1) {
    final h = hours >= 10 ? hours.round() : (hours * 10).round() / 10;
    parts.add(zh ? '累计约 $h 小时' : 'about $h h listened');
  } else if (e.listenedSec >= 600) {
    parts.add(
      zh
          ? '累计约 ${e.listenedSec ~/ 60} 分钟'
          : 'about ${e.listenedSec ~/ 60} min listened',
    );
  }
  final last = e.lastPlayed;
  if (last != null) {
    final days = (now ?? DateTime.now()).difference(last).inDays;
    parts.add(
      days <= 0
          ? (zh ? '今天听过' : 'played today')
          : days == 1
          ? (zh ? '昨天听过' : 'played yesterday')
          : days < 30
          ? (zh ? '$days 天前听过' : 'played $days days ago')
          : (zh ? '上月听过' : 'played last month'),
    );
  }
  return parts.join(' · ');
}

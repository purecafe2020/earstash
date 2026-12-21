import 'models.dart';
import 'rss.dart';

/// Episode list ordering for PodcastPage.
///
/// Dated episodes sort by publish date; ties keep feed order
/// (stable). Undated episodes keep their relative feed order and sit
/// after the dated ones in both directions — their date is unknown,
/// so claiming a chronological slot would be guessing. A feed with
/// no dates at all (audiobook chapters) is pure feed order in
/// 正序 and reversed feed order in 倒序, so the toggle still works.
class EpisodeSort {
  static List<Episode> sorted(List<Episode> episodes,
      {required bool ascending}) {
    final dated = <(int, Episode)>[];
    final undated = <Episode>[];
    for (var i = 0; i < episodes.length; i++) {
      final e = episodes[i];
      if (e.published == null) {
        undated.add(e);
      } else {
        dated.add((i, e));
      }
    }
    if (dated.isEmpty) {
      return ascending ? [...episodes] : episodes.reversed.toList();
    }
    dated.sort((a, b) {
      final c = a.$2.published!.compareTo(b.$2.published!);
      if (c != 0) return ascending ? c : -c;
      return a.$1.compareTo(b.$1); // stable: feed order on ties
    });
    return [for (final d in dated) d.$2, ...undated];
  }

  /// What the list shows now: the user's remembered choice, else
  /// the feed's own order (newest-first podcasts stay 倒序,
  /// chapter-first audiobooks stay 正序) — no surprise flip for
  /// subscriptions that never touched the toggle.
  static bool effectiveAscending(Subscription sub) =>
      sub.sortAscending ?? !Rss.isNewestFirst(sub.episodes);

  static List<Episode> displayed(Subscription sub) =>
      sorted(sub.episodes, ascending: effectiveAscending(sub));

  /// Play queue is always chronological （正序）, whatever the list
  /// shows: 下一集 means the next chapter/episode in time, even
  /// when browsing newest-first. Returns queue + tapped index.
  static ({List<Episode> episodes, int index}) queueFor(
      List<Episode> episodes, Episode tapped) {
    final q = sorted(episodes, ascending: true);
    final i = q.indexWhere((e) => e.guid == tapped.guid);
    return (episodes: q, index: i < 0 ? 0 : i);
  }
}

/// Subscription new-episode detection （更新提醒）.
///
/// In-app only: no OS notification plugin is bundled, so new
/// episodes surface as a badge on the home subscription row and a
/// 新 mark in PodcastPage, cleared per episode when played.
/// Checks run sequentially (one feed at a time, no bandwidth grab)
/// and at most every [throttle] per subscription unless forced.
class SubUpdates {
  static const throttle = Duration(hours: 6);

  static bool due(Subscription sub, DateTime now, {bool force = false}) {
    if (force) return true;
    final last = sub.lastCheckedAt;
    return last == null || now.difference(last) >= throttle;
  }

  /// Merge a freshly fetched feed into [sub]; returns how many
  /// episodes are newly found (not previously seen).
  ///
  /// First check ever (no seen set yet, e.g. subscriptions saved by
  /// an older version) only establishes the baseline from the
  /// episodes already stored — it never flags the whole back
  /// catalogue as new. A subscription with nothing stored yet
  /// (OPML import) likewise baselines on its first fetch.
  static int applyFresh(Subscription sub, Subscription fresh, DateTime now) {
    final freshGuids = {for (final e in fresh.episodes) e.guid};
    final firstCheck = sub.seenGuids.isEmpty && sub.lastCheckedAt == null;
    final baseline = firstCheck
        ? {for (final e in sub.episodes) e.guid}
        : sub.seenGuids;
    final found = firstCheck && sub.episodes.isEmpty
        ? const <String>{}
        : freshGuids.difference(baseline);
    // Keep earlier unplayed new marks that are still in the feed.
    sub.newGuids = {...sub.newGuids.intersection(freshGuids), ...found};
    // Seen set is pruned to the current feed so it stays bounded
    // even for thousand-episode feeds.
    sub.seenGuids = freshGuids;
    sub.newCount = sub.newGuids.length;
    sub.lastCheckedAt = now;
    sub.title = fresh.title;
    sub.artwork = fresh.artwork;
    sub.episodes = fresh.episodes;
    sub.description = fresh.description;
    sub.author = fresh.author;
    sub.language = fresh.language;
    sub.category = fresh.category;
    sub.fetchedAt = fresh.fetchedAt;
    return found.length;
  }

  /// Clear the 新 mark for one episode (played/opened it).
  /// Returns true when something changed (caller persists).
  static bool markSeen(Subscription sub, String guid) {
    if (!sub.newGuids.remove(guid)) return false;
    sub.newCount = sub.newGuids.length;
    return true;
  }

  /// Check every due subscription one at a time. A failing feed is
  /// counted and skipped; its lastCheckedAt stays untouched so the
  /// next app start retries it (still throttled per success).
  static Future<({int checked, int newEpisodes, int failed})> checkAll(
    List<Subscription> subs, {
    bool force = false,
    DateTime? now,
    Future<Subscription> Function(String feedUrl) fetch = Rss.fetch,
  }) async {
    final at = now ?? DateTime.now();
    var checked = 0, newEpisodes = 0, failed = 0;
    for (final sub in subs) {
      if (!due(sub, at, force: force)) continue;
      try {
        final fresh = await fetch(sub.feedUrl);
        newEpisodes += applyFresh(sub, fresh, DateTime.now());
        checked++;
      } catch (_) {
        failed++;
      }
    }
    return (checked: checked, newEpisodes: newEpisodes, failed: failed);
  }
}

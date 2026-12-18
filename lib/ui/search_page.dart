import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/feed_labels.dart';
import '../core/podcast_search.dart';
import '../core/presets.dart';
import 'pages.dart';
import 'share_actions.dart';

/// Discovery: online podcast search (Apple public catalog) +
/// curated platform picks + how to find/configure sources.
/// Parsing stays for links; discovery is no longer parse-only.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.initialQuery});
  final String initialQuery;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final _ctrl = TextEditingController(text: widget.initialQuery);
  List<PodcastSearchResult> _results = const [];
  bool _busy = false;
  String? _error;
  String? _busyFeed;
  String? _type; // null=all, podcast|audiobook|novel
  int _shown = PodcastSearch.pageSize;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _shown = PodcastSearch.pageSize;
    });
    try {
      final r = await PodcastSearch.search(q, zh: L.isZh);
      if (mounted) setState(() => _results = r);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String feedUrl) async {
    setState(() => _busyFeed = feedUrl);
    try {
      final sub = await subscribeFeed(feedUrl);
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
        );
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyFeed = null);
    }
  }

  void _guide() => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(L.t('source_guide')),
      content: SingleChildScrollView(child: Text(L.t('source_guide_body'))),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(c),
          child: Text(L.t('confirm')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final local = filterCatalog(query: _ctrl.text.trim());
    final results = _type == null
        ? _results
        : _results
            .where((r) =>
                typeKeyOf(title: r.title, genre: r.genre) == _type)
            .toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(L.t('discover')),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: L.t('source_guide'),
            onPressed: _guide,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  decoration: InputDecoration(
                    hintText: L.t('search_hint'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _busy ? null : _search,
                child: Text(_busy ? '…' : L.t('discover')),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(L.t('browse'),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final q in (L.isZh ? browseQueriesZh : browseQueriesEn))
              ActionChip(
                label: Text(q),
                onPressed: _busy
                    ? null
                    : () {
                        _ctrl.text = q;
                        _search();
                      },
              ),
          ]),
          const SizedBox(height: 16),
          Text(
            L.t('platforms'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final name in const [
                '小宇宙',
                'YouTube',
                'Spotify',
                'Apple Podcast',
                '喜马拉雅',
                '番茄',
                'RSS / OPML',
              ])
                ActionChip(label: Text(name), onPressed: _guide),
            ],
          ),
          const SizedBox(height: 12),
          Text(L.t('search_sources_note'),
              style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final (key, label) in [
              (null, L.t('type_all')),
              ('podcast', typeLabel('podcast', L.isZh)),
              ('audiobook', typeLabel('audiobook', L.isZh)),
              ('novel', typeLabel('novel', L.isZh)),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _type == key,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _type = key),
              ),
          ]),
          const SizedBox(height: 16),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_error != null)
            Text(_error!, style: Theme.of(context).textTheme.bodySmall),
          if (!_busy && _error == null && results.isEmpty)
            Text(
              L.t('search_empty'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          for (final r in results.take(_shown))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: r.artwork == null
                  ? const Icon(Icons.podcasts_outlined, size: 40)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        r.artwork!,
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.podcasts_outlined, size: 40),
                      ),
                    ),
              title: Text(
                r.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (r.author.isNotEmpty) r.author,
                  feedLabelLine(
                    zh: L.isZh,
                    feedUrl: r.feedUrl,
                    title: r.title,
                    genre: r.genre,
                    lang: r.language,
                    episodeCount: r.episodeCount,
                    updated: r.updated,
                    source: r.source,
                  ),
                ].join('\n'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: _busyFeed == r.feedUrl
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right),
              onTap: _busyFeed == null ? () => _open(r.feedUrl) : null,
            ),
          if (results.length > _shown)
            Center(
              child: OutlinedButton(
                onPressed: () =>
                    setState(() => _shown += PodcastSearch.pageSize),
                child: Text(
                    '${L.t('load_more')} (${results.length - _shown})'),
              ),
            ),
          if (local.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              L.t('recommendations'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final p in local.take(8))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${p.desc(L.isZh)}\n'
                  '${feedLabelLine(zh: L.isZh, feedUrl: p.feedUrl, title: p.title, categoryKey: p.categoryKey, categoryLabel: p.category(L.isZh), lang: p.lang)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: _busyFeed == null ? () => _open(p.feedUrl) : null,
              ),
          ],
        ],
      ),
    );
  }
}

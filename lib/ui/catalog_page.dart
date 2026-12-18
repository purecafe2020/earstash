import 'package:flutter/material.dart';

import '../core/feed_labels.dart';
import '../core/i18n.dart';
import '../core/presets.dart';
import '../main.dart';
import 'pages.dart';
import 'share_actions.dart';

/// Curated catalog browse: language + category filters, search,
/// one-tap subscribe, or add the latest episodes to a playlist.
class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key});
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  String? _lang; // null = all
  String? _category;
  String _query = '';
  String? _busyUrl;

  Future<void> _open(PresetFeed preset) async {
    setState(() => _busyUrl = preset.feedUrl);
    try {
      final sub = await subscribeFeed(preset.feedUrl);
      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
        );
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyUrl = null);
    }
  }

  Future<void> _addLatestToPlaylist(PresetFeed preset) async {
    setState(() => _busyUrl = preset.feedUrl);
    try {
      final sub = await subscribeFeed(preset.feedUrl);
      final latest = sub.episodes
          .take(10)
          .map((e) => episodeTrack(sub, e))
          .toList();
      if (mounted && latest.isNotEmpty) {
        final added = await addTracksToPlaylist(context, latest);
        if (mounted && added > 0) {
          snack(context, L.t('latest_added').replaceAll('{n}', '$added'));
        }
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyUrl = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = filterCatalog(
      lang: _lang,
      categoryKey: _category,
      query: _query,
    );
    return Scaffold(
      appBar: AppBar(title: Text(L.t('presets'))),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: TextField(
                decoration: InputDecoration(
                  hintText: L.t('search_hint'),
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  _chip(
                    L.t('all'),
                    _lang == null,
                    () => setState(() => _lang = null),
                  ),
                  _chip(
                    '中文',
                    _lang == 'zh',
                    () => setState(() => _lang = 'zh'),
                  ),
                  _chip(
                    'EN',
                    _lang == 'en',
                    () => setState(() => _lang = 'en'),
                  ),
                  const SizedBox(width: 12),
                  _chip(
                    L.t('all'),
                    _category == null,
                    () => setState(() => _category = null),
                  ),
                  for (final e in catalogCategories.entries)
                    _chip(
                      L.isZh ? e.value.$1 : e.value.$2,
                      _category == e.key,
                      () => setState(() => _category = e.key),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${L.t('catalog_hint')} · ${items.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? Center(child: Text(L.t('empty_catalog')))
                  : ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final p = items[i];
                        final subscribed = store.subscriptions.any(
                          (s) => s.feedUrl == p.feedUrl,
                        );
                        final busy = _busyUrl == p.feedUrl;
                        return ListTile(
                          leading: p.artworkUrl == null
                              ? const CircleAvatar(
                                  child: Icon(Icons.podcasts, size: 18))
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(p.artworkUrl!,
                                      width: 44,
                                      height: 44,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) =>
                                          const CircleAvatar(
                                              child: Icon(Icons.podcasts,
                                                  size: 18))),
                                ),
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
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (subscribed)
                                Chip(label: Text(L.t('subscribed')))
                              else
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline),
                                  tooltip: L.t('subscribe'),
                                  onPressed: busy ? null : () => _open(p),
                                ),
                              IconButton(
                                icon: const Icon(Icons.playlist_add),
                                tooltip: L.t('add_to_playlist'),
                                onPressed: busy
                                    ? null
                                    : () => _addLatestToPlaylist(p),
                              ),
                            ],
                          ),
                          onTap: busy ? null : () => _open(p),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      label: Text(label),
      selected: selected,
      visualDensity: VisualDensity.compact,
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      onSelected: (_) => onTap(),
    ),
  );
}

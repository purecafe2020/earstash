import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/hub.dart';
import '../core/i18n.dart';
import '../core/link_resolver.dart';
import '../core/models.dart';
import '../core/rss.dart';
import '../main.dart';
import 'cache_actions.dart';
import 'pages.dart';
import 'player_page.dart';
import 'search_page.dart';
import 'share_actions.dart';

/// Aggregation hub: audio-only favorites （番茄畅听/抖音精选/
/// 小宇宙/YouTube/Spotify/Apple/喜马拉雅…), collect links into
/// one unified queue, OPML import, in-app play where
/// public/compliant, official jump for collect-only platforms.
class HubTab extends StatefulWidget {
  const HubTab({super.key});
  @override
  State<HubTab> createState() => _HubTabState();
}

class _HubTabState extends State<HubTab> {
  String? _busyId;
  final _pasteCtrl = TextEditingController();

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  /// One-tap import: whole share text in, link auto-extracted,
  /// platform auto-classified, added to unified collection.
  Future<void> _importText({bool play = false}) async {
    final url = LinkResolver.extractUrl(_pasteCtrl.text);
    if (url == null) {
      snack(context, L.t('hub_no_link'));
      return;
    }
    final decision = hubImportDecision(url, contextText: _pasteCtrl.text);
    if (!decision.accepted) {
      snack(context, rejectReasonText(decision.reason));
      return;
    }
    final platform = decision.platform;
    store.collections.removeWhere((e) => e.url == url);
    final item = CollectionItem(
      id: 'col:$url',
      title: hubPlatformDisplayName(platform),
      url: url,
      platform: platform,
      addedAt: DateTime.now(),
    );
    store.collections.insert(0, item);
    await store.save();
    _pasteCtrl.clear();
    if (!mounted) return;
    snack(context, '${L.t('hub_added')} · ${hubPlatformDisplayName(platform)}');
    if (play) await _playItem(item);
  }

  /// Demo: fill the public demo share text and import it, so the
  /// user sees extract -> classify -> collect -> play end to end.
  Future<void> _demoImport() async {
    setState(() => _pasteCtrl.text = hubDemoShareText);
    await _importText(play: true);
  }

  Future<void> _pasteClipboard() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null && d!.text!.isNotEmpty) {
      setState(() => _pasteCtrl.text = d.text!);
    }
  }

  Future<void> _openOfficial(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) snack(context, url);
  }

  Future<void> _collect(HubPlatformInfo? info) async {
    final urlCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          '${L.t('hub_collect')}${info == null ? '' : ' · ${info.name}'}',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: urlCtrl,
              decoration: InputDecoration(hintText: L.t('hub_link_hint')),
            ),
            TextField(
              controller: titleCtrl,
              decoration: InputDecoration(hintText: L.t('hub_title_hint')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(L.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(L.t('confirm')),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final url = LinkResolver.extractUrl(urlCtrl.text) ?? urlCtrl.text.trim();
    if (url.isEmpty) return;
    final decision = hubImportDecision(
      url,
      contextText: '${info?.name ?? ''} ${urlCtrl.text} ${titleCtrl.text}',
      intendedPlatform: info?.platform,
    );
    if (!decision.accepted) {
      if (mounted) snack(context, rejectReasonText(decision.reason));
      return;
    }
    final platform = decision.platform;
    store.collections.removeWhere((e) => e.url == url);
    store.collections.insert(
      0,
      CollectionItem(
        id: 'col:$url',
        title: titleCtrl.text.trim().isEmpty
            ? (info?.name ?? hubPlatformDisplayName(platform))
            : titleCtrl.text.trim(),
        url: url,
        platform: platform,
        addedAt: DateTime.now(),
      ),
    );
    await store.save();
    if (mounted) snack(context, L.t('hub_added'));
  }

  Future<void> _importOpml() async {
    final res = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['opml', 'xml'],
    );
    final path = res?.path;
    if (path == null) return;
    try {
      final entries = Opml.parse(await File(path).readAsString());
      var added = 0;
      for (final e in entries) {
        if (store.subscriptions.any((s) => s.feedUrl == e.feedUrl)) continue;
        store.subscriptions.add(
          Subscription(feedUrl: e.feedUrl, title: e.title),
        );
        added++;
      }
      await store.save();
      if (mounted) snack(context, 'OPML: +$added');
    } catch (e) {
      if (mounted) snack(context, '$e');
    }
  }

  Future<void> _playItem(CollectionItem item) async {
    if (!hubInAppPlayable(item.url)) {
      await _openOfficial(item.url);
      return;
    }
    setState(() => _busyId = item.id);
    try {
      if (LinkResolver.classify(item.url) == LinkKind.feed) {
        final sub = await subscribeFeed(item.url);
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => PodcastPage(sub: sub)),
          );
        }
        return;
      }
      final all = await LinkResolver.resolveAll(item.url);
      final ok = await player.playTracks(all.tracks, all.start);
      if (ok && mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PlayerPage()),
        );
      } else if (mounted) {
        snack(context, '${L.t('play_failed')}: ${player.lastError ?? ''}');
      }
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _addToPlaylist(CollectionItem item) async {
    if (!hubInAppPlayable(item.url) ||
        LinkResolver.classify(item.url) == LinkKind.feed) {
      snack(context, L.t('hub_official_only'));
      return;
    }
    try {
      final all = await LinkResolver.resolveAll(item.url);
      if (mounted) await addTracksToPlaylist(context, all.tracks);
    } catch (e) {
      if (mounted) snack(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(L.t('hub'), style: Theme.of(context).textTheme.headlineSmall),
        Text(L.t('hub_sub'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  L.t('hub_paste_title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  L.t('hub_steps'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _pasteCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    hintText: L.t('hub_paste_hint'),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _pasteClipboard,
                      icon: const Icon(Icons.content_paste_outlined),
                      label: Text(L.t('hub_paste_btn')),
                    ),
                    FilledButton.icon(
                      onPressed: () => _importText(),
                      icon: const Icon(Icons.bookmark_add_outlined),
                      label: Text(L.t('hub_import_btn')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _importText(play: true),
                      icon: const Icon(Icons.play_arrow_outlined),
                      label: Text(L.t('hub_import_play')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _demoImport,
                      icon: const Icon(Icons.smart_display_outlined),
                      label: Text(L.t('hub_demo')),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        L.t('hub_demo_note'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => _collect(null),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(L.t('hub_collect')),
            ),
            OutlinedButton.icon(
              onPressed: _importOpml,
              icon: const Icon(Icons.upload_file_outlined),
              label: Text(L.t('opml_import')),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const SearchPage(initialQuery: ''),
                ),
              ),
              icon: const Icon(Icons.search),
              label: Text(L.t('discover')),
            ),
          ],
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: wide ? 3 : 2,
            mainAxisExtent: 132,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: hubPlatforms.length,
          itemBuilder: (context, i) {
            final info = hubPlatforms[i];
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            info.name,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(
                          info.inAppPlay
                              ? Icons.play_circle_outline
                              : Icons.open_in_new,
                          size: 18,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Text(
                        L.isZh ? info.routeZh : info.routeEn,
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => _collect(info),
                          child: Text(L.t('hub_collect')),
                        ),
                        TextButton(
                          onPressed: () => _openOfficial(info.officialUrl),
                          child: Text(L.t('hub_open_official')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 20),
        Text(
          '${L.t('hub_collection')} (${store.collections.length})',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (store.collections.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              L.t('hub_empty'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final item in store.collections)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              hubInAppPlayable(item.url)
                  ? Icons.play_circle_outline
                  : Icons.open_in_new,
            ),
            title: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${hubPlatformDisplayName(item.platform)} · ${item.url}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busyId == item.id)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                IconButton(
                  icon: const Icon(Icons.playlist_add),
                  tooltip: L.t('add_to_playlist'),
                  onPressed: () => _addToPlaylist(item),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: L.t('remove'),
                  onPressed: () async {
                    store.collections.removeWhere((e) => e.id == item.id);
                    await store.save();
                  },
                ),
              ],
            ),
            onTap: _busyId == null ? () => _playItem(item) : null,
          ),
      ],
    );
  }
}

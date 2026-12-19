import 'package:flutter/material.dart';

import '../core/aggregate.dart';
import '../core/i18n.dart';

/// Source picker sitting at the right end of the search box:
/// only directly searchable sources （聚合/B站/小宇宙/喜马拉雅
/// domestic; All/YouTube/Apple Podcasts… overseas). Closed
/// platforms live inside 聚合 via DuckDuckGo, no own entry.
class SearchSourceDropdown extends StatelessWidget {
  const SearchSourceDropdown({
    super.key,
    required this.region,
    required this.value,
    required this.onChanged,
  });

  final RegionMode region;
  final SearchSource value;
  final ValueChanged<SearchSource> onChanged;

  @override
  Widget build(BuildContext context) {
    final options = searchSourceOptions(region);
    final selected = options.contains(value) ? value : SearchSource.aggregate;
    return Tooltip(
      message: L.t('search_source'),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<SearchSource>(
          value: selected,
          isDense: true,
          icon: const Icon(Icons.arrow_drop_down, size: 20),
          style: Theme.of(context).textTheme.bodyMedium,
          selectedItemBuilder: (context) => [
            for (final s in options)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 104),
                child: Text(
                  searchSourceLabel(s, zh: L.isZh),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          items: [
            for (final s in options)
              DropdownMenuItem(
                value: s,
                child: Text(searchSourceLabel(s, zh: L.isZh)),
              ),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}

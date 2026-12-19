import 'package:earstash/core/aggregate.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/core/web_audio_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dropdown holds only directly searchable sources, both regions', () {
    for (final mode in RegionMode.values) {
      for (final s in searchSourceOptions(mode)) {
        if (s == SearchSource.aggregate) continue;
        expect(
          searchSourceSection(s),
          isNotNull,
          reason: '$mode $s must search directly, not via DuckDuckGo',
        );
        expect(WebAudioSearch.supports(s), isFalse, reason: '$mode $s');
      }
      // DuckDuckGo-only platforms fold into 聚合, never the dropdown.
      for (final s in aggregateWebSources(mode)) {
        expect(searchSourceOptions(mode), isNot(contains(s)));
        expect(WebAudioSearch.supports(s), isTrue, reason: '$mode $s');
        expect(
          searchSourceFrom(s.name, mode),
          SearchSource.aggregate,
          reason: 'old stored $s falls back to aggregate',
        );
      }
    }
    expect(aggregateWebSources(RegionMode.domestic), [
      SearchSource.yunting,
      SearchSource.douyinJingxuan,
    ]);
    expect(aggregateWebSources(RegionMode.overseas), [SearchSource.spotify]);
  });

  test('fanqie removed as search source, hub collect unaffected', () {
    expect(
      searchSourceOptions(RegionMode.domestic),
      isNot(contains(SearchSource.fanqie)),
    );
    expect(WebAudioSearch.supports(SearchSource.fanqie), isFalse);
    expect(searchSourceCollectOnly(SearchSource.fanqie), isFalse);
    // Old stored/synced selection falls back to aggregate.
    expect(
      searchSourceFrom('fanqie', RegionMode.domestic),
      SearchSource.aggregate,
    );
    final store = Store()
      ..setSearchSource(RegionMode.domestic, SearchSource.fanqie);
    expect(store.searchSourceFor(RegionMode.domestic), SearchSource.aggregate);
    // Paste-collect classification still works via the hub.
    final input = classifyAggregateInput('番茄畅听 https://fanqienovel.com/page/1');
    expect(input.kind, AggregateInputKind.collectOnly);
  });
}

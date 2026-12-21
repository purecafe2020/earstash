import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('store.save during build does not throw, notifies after frame',
      (tester) async {
    final s = Store();
    var builds = 0;
    var savedOnce = false;
    await tester.pumpWidget(MaterialApp(
      home: AnimatedBuilder(
        animation: s,
        builder: (context, _) => Builder(builder: (context) {
          builds++;
          if (!savedOnce) {
            savedOnce = true;
            s.save(); // startup paths can land here mid-build
          }
          return const SizedBox();
        }),
      ),
    ));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(builds, greaterThan(1)); // deferred notify rebuilt
  });

  testWidgets('large-screen toggle swaps bottom bar for rail live',
      (tester) async {
    store = Store()
      ..lastUpdateCheckMs = DateTime.now().millisecondsSinceEpoch;
    player = PlayerController(store);
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const EarstashApp());
    await tester.pump();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    store.largeScreenMode = 'on';
    store.save();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });
}

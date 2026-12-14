import 'package:earstash/core/updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('latest release URL is the public GitHub download page', () {
    expect(Updater.latestReleaseUrl,
        'https://github.com/purecafe2020/earstash/releases/latest');
  });

  testWidgets('manual check failure still shows the download link',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const Scaffold(body: SizedBox());
      }),
    ));
    final future = Updater.checkManually(ctx,
        checker: () async => throw Exception('GitHub HTTP 403'));
    await tester.pumpAndSettle();
    // Error, selectable link, copy + open actions all present.
    expect(find.textContaining('GitHub HTTP 403'), findsOneWidget);
    expect(find.text(Updater.latestReleaseUrl), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
    // Dismiss via the first action button, then the future completes.
    await tester.tap(find.byType(TextButton).first);
    await tester.pumpAndSettle();
    await future;
  });
}

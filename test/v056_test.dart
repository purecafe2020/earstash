import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('save notifies synchronously, before persistence completes', () {
    final s = Store();
    var notified = 0;
    s.addListener(() => notified++);
    s.language = 'en';
    // Not awaited: UI must be told immediately so the language switch
    // paints on the next frame instead of after encode+disk write.
    final pending = s.save();
    expect(notified, 1);
    expect(pending, completes);
  });

  test('rapid saves coalesce and all futures complete', () async {
    final s = Store();
    var notified = 0;
    s.addListener(() => notified++);
    await Future.wait([s.save(), s.save(), s.save()]);
    expect(notified, 3);
  });
}

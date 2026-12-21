import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/large_screen.dart';

void main() {
  test('large screen resolve: auto follows detection', () {
    expect(LargeScreen.resolve('auto', true), isTrue);
    expect(LargeScreen.resolve('auto', false), isFalse);
  });
  test('manual override wins (boxes reporting as phones)', () {
    expect(LargeScreen.resolve('on', false), isTrue);
    expect(LargeScreen.resolve('off', true), isFalse);
    expect(LargeScreen.resolve('junk', true), isTrue);
  });
}

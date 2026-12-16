import 'package:earstash/core/home_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home rows: compact avatar, columns by width', () {
    expect(homeRowAvatarSize, inInclusiveRange(48, 56));
    expect(homeRowHeight, lessThanOrEqualTo(80));
    expect(homeRowColumns(390), 1); // phone
    expect(homeRowColumns(800), 2);
    expect(homeRowColumns(1920), 3); // wide Windows
  });

  test('continue rail: tall enough for 2-line title + progress', () {
    expect(homeContinueRailHeight, greaterThanOrEqualTo(96));
  });
}

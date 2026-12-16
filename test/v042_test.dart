import 'package:earstash/core/home_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home grid: wide Windows window gets many small cards', () {
    // Screenshot case: 1920px window used to be 4 cols of ~460px.
    expect(homeGridColumns(1920), 9);
    expect(homeGridCardWidth(1920), lessThanOrEqualTo(220));
    expect(homeGridCardWidth(1920), greaterThan(180));
    // Card + logo height capped well below the old ~560px card.
    expect(homeGridCardHeight(homeGridCardWidth(1920)), lessThan(300));
  });

  test('home grid: card width never exceeds max at any width', () {
    for (var w = 320.0; w <= 3840; w += 40) {
      expect(homeGridCardWidth(w), lessThanOrEqualTo(220),
          reason: 'window $w');
      expect(homeGridColumns(w), greaterThanOrEqualTo(2),
          reason: 'window $w');
    }
    expect(homeGridColumns(390), 2); // phone
    expect(homeGridColumns(800), 4);
    expect(homeGridColumns(1440), 7);
  });

  test('home grid: height follows card width (no empty gap)', () {
    final phone = homeGridCardHeight(homeGridCardWidth(390));
    final wide = homeGridCardHeight(homeGridCardWidth(1920));
    expect(phone, lessThan(wide));
    // Artwork aspect capped: logo height bounded by max card width.
    expect((homeGridMaxCardWidth - 20) / homeArtworkAspect,
        lessThan(150));
  });

  test('continue rail: tall enough for 2-line title + progress', () {
    // 2-line titleSmall (~41) + label (~16) + gap 6 + bar 3
    // + vertical padding 20 = 86; old 84 overflowed by 3px.
    expect(homeContinueRailHeight, greaterThanOrEqualTo(96));
  });
}

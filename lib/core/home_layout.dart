import 'dart:math' as math;

/// Home recommendation grid sizing (Windows wide-window fix).
///
/// Cards used to be a fixed 4 columns on wide windows, so on a
/// 1920px Windows window each card (and its logo) stretched to
/// ~460px wide. Instead the column count grows with the window so
/// a card never exceeds [homeGridMaxCardWidth]; the card height is
/// derived from the actual card width so narrow windows do not get
/// a tall empty gap under the text.
const double homeGridSpacing = 12;
const double homeGridMaxCardWidth = 220;
const double homeGridHorizontalPadding = 40; // ListView 20 + 20

/// Artwork width/height inside a card. Podcast logos are square;
/// 1.35 keeps them recognisable without the old 1.6 banner crop,
/// and the height is implicitly capped by the max card width.
const double homeArtworkAspect = 1.35;

/// Continue-listening rail height. Was 84, which overflowed by
/// 3px (2-line title + progress label + progress bar + padding).
const double homeContinueRailHeight = 100;

/// Columns needed so no card is wider than [homeGridMaxCardWidth].
/// At least 2 (phones); grows unbounded on wide windows
/// (1920px -> 9 columns of ~198px).
int homeGridColumns(double windowWidth) {
  final available = windowWidth - homeGridHorizontalPadding;
  if (available <= 0) return 2;
  final cols =
      ((available + homeGridSpacing) /
              (homeGridMaxCardWidth + homeGridSpacing))
          .ceil();
  return math.max(2, cols);
}

double homeGridCardWidth(double windowWidth) {
  final cols = homeGridColumns(windowWidth);
  final available = windowWidth - homeGridHorizontalPadding;
  return (available - (cols - 1) * homeGridSpacing) / cols;
}

/// Card height for a given card width: artwork (inner width /
/// aspect) plus a fixed text/action block. The block budget covers
/// padding, title, 2-line description and the action row with
/// slack, so the Spacer never goes negative.
double homeGridCardHeight(double cardWidth) {
  final artworkHeight = (cardWidth - 20) / homeArtworkAspect;
  return artworkHeight + 140;
}

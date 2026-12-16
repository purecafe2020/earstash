/// Home recommendation layout: compact list rows, X
/// "who to follow" style (2026-12-16 screenshot feedback).
///
/// Big grid cards with huge logos felt uncomfortable on Windows
/// even capped at 220px. Recommendations are now rows: a small
/// ~52px avatar, title + one-line description, play + subscribe.
/// Wide windows get 2-3 columns of rows; phones get one column.
const double homeRowAvatarSize = 52;
const double homeRowHeight = 76;
const double homeRowSpacing = 8;

/// Row columns by window width: 1 phone, 2 tablet/small window,
/// 3 wide Windows. A row needs ~360px to breathe.
int homeRowColumns(double windowWidth) {
  if (windowWidth >= 1280) return 3;
  if (windowWidth >= 760) return 2;
  return 1;
}

/// Continue-listening rail height. Was 84, which overflowed by
/// 3px (2-line title + progress label + progress bar + padding).
const double homeContinueRailHeight = 100;

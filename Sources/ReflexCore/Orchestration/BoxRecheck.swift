import Foundation

/// A second, independent look at a box that System 1 is unsure about. The general box threshold
/// stays as it is. A repeated low-confidence box for the same target, on a step that can be undone,
/// gets one fresh screenshot and one more box; it is accepted only when both boxes agree and the
/// second is itself confident enough. Repetition alone never confirms a box.
/// A large box (a card or container) never takes this path: it gets a zoomed look instead
/// (`BoxZoom`), because its centre is not a control to identify.
public enum BoxRecheck {
  /// Lowest confidence a second look may have; below it the box is not even worth comparing.
  public static let floor = 0.4
  /// Largest distance between the two box centres, in normalized screen units (about 5 %).
  public static let maxCentreDistance = 0.05

  /// The fresh localization and positive identity check happen before escalating.
  public static func shouldRecheck(
    risk: Risk, confidence: Double?, threshold: Double
  ) -> Bool {
    guard risk != .irreversible, let confidence else { return false }
    return confidence >= floor && confidence < threshold
  }

  /// Both boxes are valid and their centres lie close together.
  public static func agrees(_ first: NormalizedBox, _ second: NormalizedBox) -> Bool {
    guard first.isValid, second.isValid, first.left < first.right, first.top < first.bottom,
          second.left < second.right, second.top < second.bottom
    else { return false }
    let dx = (first.left + first.right) / 2 - (second.left + second.right) / 2
    let dy = (first.top + first.bottom) / 2 - (second.top + second.bottom) / 2
    return (dx * dx + dy * dy).squareRoot() <= maxCentreDistance
  }

  /// The second box may be used: confident enough and in agreement with the first.
  public static func accept(first: NormalizedBox, second: NormalizedBox?, confidence: Double?) -> NormalizedBox? {
    guard let second, let confidence, confidence >= 0.6, agrees(first, second) else { return nil }
    return second
  }
}

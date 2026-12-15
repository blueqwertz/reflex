import Foundation

/// Pixel size for a screenshot sent to the decision model (§5, §8.8): long side at most
/// `maxSide`, short side at least `minSide`, aspect ratio kept. The mapping from the scaled image
/// back to screen points is linear (no padding, no crop), so a normalized box maps straight onto
/// the captured frame (`Screenshot.point(for:)`).
public struct ScreenshotScaling: Sendable, Equatable {
  public var width: Int
  public var height: Int
  /// Scaled pixels per screen point.
  public var pixelsPerPoint: Double

  /// nil when the shape cannot meet both limits (aspect ratio beyond maxSide / minSide).
  public static func plan(
    pointWidth: Double, pointHeight: Double, backingScale: Double = 2, maxSide: Int = 1568, minSide: Int = 280
  ) -> ScreenshotScaling? {
    guard pointWidth > 0, pointHeight > 0, backingScale > 0, maxSide >= minSide, minSide > 0 else { return nil }
    let long = max(pointWidth, pointHeight)
    let short = min(pointWidth, pointHeight)
    guard long / short <= Double(maxSide) / Double(minSide) else { return nil }
    // Native pixels, capped at maxSide on the long side.
    var scale = min(backingScale, Double(maxSide) / long)
    // Too small: scale up until the short side reaches minSide.
    if short * scale < Double(minSide) { scale = Double(minSide) / short }
    var w = Int((pointWidth * scale).rounded())
    var h = Int((pointHeight * scale).rounded())
    // Rounding can step one pixel over or under a bound.
    w = min(max(w, minSide), maxSide)
    h = min(max(h, minSide), maxSide)
    return ScreenshotScaling(width: w, height: h, pixelsPerPoint: Double(w) / pointWidth)
  }
}

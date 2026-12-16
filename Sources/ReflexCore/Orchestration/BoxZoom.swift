import Foundation
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// A zoomed second look at a large, uncertain box (a card or other container). A container is never
/// clicked as it is. The fresh screenshot is cut to a padded region around it and enlarged; the
/// model must locate the concrete control inside that image and confirm it positively. Every
/// coordinate comes back through `window(_:in:)` into the window's normalized space, and the caller
/// maps it to screen points with the screenshot's frame. Retina scale never enters the math, because
/// boxes are normalized before and after the crop.
///
/// Platforms without image decoding get no crop (nil), so the caller falls back to no click.
public enum BoxZoom {
  /// A box covering more than this share of the window is a container, not a control.
  public static let largeArea = 0.01
  /// A box longer than this share of the window on either side is a container too.
  public static let largeSide = 0.3
  /// Zoomed looks per box. Each one narrows onto the box found; no look is ever repeated.
  public static let maxAttempts = 2
  /// Padding per side: this share of the box's size plus a fixed margin, in window fractions.
  public static let paddingShare = 0.25
  public static let paddingMargin = 0.02
  /// The enlarged crop's long side aims at this many pixels; enlargement stops at `maximumEnlargement`.
  public static let minimumLongSide = 900
  /// The decision model's largest accepted image side.
  public static let maximumLongSide = 1568
  public static let maximumEnlargement = 3.0
  /// Probability the positive identity question needs for a click.
  public static let identityProbability = 0.97
  public static let questionID = "box_zoom"
  public static let identityID = "box_zoom_identity"

  /// The enlarged image and the window area it really shows (pixel-snapped, so mapping stays exact).
  public struct Crop: Sendable, Equatable {
    public var image: ImageAsset
    public var region: NormalizedBox
  }

  /// Non-degenerate and inside the normalized unit square.
  public static func isValid(_ box: NormalizedBox) -> Bool {
    box.isValid && box.left < box.right && box.top < box.bottom
  }

  /// Too large to be a control to click. Invalid boxes count as large, so they are never clicked.
  public static func isLarge(_ box: NormalizedBox) -> Bool {
    guard isValid(box) else { return true }
    let width = box.right - box.left
    let height = box.bottom - box.top
    return width * height > largeArea || max(width, height) > largeSide
  }

  /// The box with padding on every side, clamped to the window. nil for an invalid box.
  public static func padded(_ box: NormalizedBox) -> NormalizedBox? {
    guard isValid(box) else { return nil }
    let padX = paddingShare * (box.right - box.left) + paddingMargin
    let padY = paddingShare * (box.bottom - box.top) + paddingMargin
    return NormalizedBox(
      top: max(0, box.top - padY), bottom: min(1, box.bottom + padY),
      left: max(0, box.left - padX), right: min(1, box.right + padX))
  }

  /// Maps a box given in the coordinates of `region`'s crop onto the window. nil when either box
  /// is invalid, so a malformed answer never yields a click.
  public static func window(_ inner: NormalizedBox, in region: NormalizedBox) -> NormalizedBox? {
    guard isValid(inner), isValid(region) else { return nil }
    let width = region.right - region.left
    let height = region.bottom - region.top
    let mapped = NormalizedBox(
      top: region.top + inner.top * height, bottom: region.top + inner.bottom * height,
      left: region.left + inner.left * width, right: region.left + inner.right * width)
    return isValid(mapped) ? mapped : nil
  }

  /// Cuts `region` out of the screenshot and enlarges it to a JPEG. nil for an invalid region,
  /// undecodable data, an empty pixel area, or a platform without image decoding.
  public static func crop(_ image: ImageAsset, to region: NormalizedBox, ref: String) -> Crop? {
    #if canImport(CoreGraphics) && canImport(ImageIO)
    guard isValid(region), let source = CGImageSourceCreateWithData(image.data as CFData, nil),
      let full = CGImageSourceCreateImageAtIndex(source, 0, nil), full.width > 0, full.height > 0
    else { return nil }
    let (x0, x1) = pixelSpan(region.left, region.right, count: full.width)
    let (y0, y1) = pixelSpan(region.top, region.bottom, count: full.height)
    guard x1 > x0, y1 > y0,
      let cut = full.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
    else { return nil }
    let longSide = Double(max(cut.width, cut.height))
    let scale = min(
      maximumEnlargement, max(1, Double(minimumLongSide) / longSide), Double(maximumLongSide) / longSide)
    let outWidth = max(1, Int((Double(cut.width) * scale).rounded()))
    let outHeight = max(1, Int((Double(cut.height) * scale).rounded()))
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    context.interpolationQuality = .high
    context.draw(cut, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
    guard let zoomed = context.makeImage() else { return nil }
    let encoded = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, zoomed, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    let actual = NormalizedBox(
      top: Double(y0) / Double(full.height), bottom: Double(y1) / Double(full.height),
      left: Double(x0) / Double(full.width), right: Double(x1) / Double(full.width))
    return Crop(
      image: ImageAsset(ref: ref, data: encoded as Data, format: .jpeg, pixelWidth: outWidth, pixelHeight: outHeight),
      region: actual)
    #else
    return nil
    #endif
  }

  /// Pixel range covering `low...high` of `count` pixels, clamped to the image. A tiny epsilon keeps
  /// exact fractions (0.7 of 1000 px) from gaining a pixel to floating-point noise.
  static func pixelSpan(_ low: Double, _ high: Double, count: Int) -> (Int, Int) {
    let epsilon = 1e-6
    let start = min(max(Int((low * Double(count) + epsilon).rounded(.down)), 0), count)
    let end = min(max(Int((high * Double(count) - epsilon).rounded(.up)), 0), count)
    return (start, end)
  }
}

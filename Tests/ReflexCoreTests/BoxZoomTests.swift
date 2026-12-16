import AIComputerDriverKit
import Foundation
import Testing

@testable import ReflexCore

#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// The zoomed second look: which boxes count as containers, how a crop is padded, and how a box
/// found inside the crop maps back to window coordinates (also on Retina screenshots).
@Suite struct BoxZoomTests {
  /// The card from the field report: whole card, not the button inside it.
  private let card = NormalizedBox(top: 0.18, bottom: 0.26, left: 0.31, right: 0.71)
  private let button = NormalizedBox(top: 0.20, bottom: 0.24, left: 0.45, right: 0.55)

  @Test func containersAreLargeAndControlsAreNot() {
    #expect(BoxZoom.isLarge(card))
    #expect(!BoxZoom.isLarge(button))
    // A very wide, thin strip counts as a container by its length alone.
    #expect(BoxZoom.isLarge(NormalizedBox(top: 0.5, bottom: 0.52, left: 0.1, right: 0.9)))
  }

  @Test func invalidBoxesAreNeverControlsToClick() {
    #expect(BoxZoom.isLarge(NormalizedBox(top: 0.5, bottom: 0.4, left: 0.1, right: 0.2)))
    #expect(BoxZoom.isLarge(NormalizedBox(top: 0.1, bottom: 0.2, left: .nan, right: 0.2)))
    #expect(BoxZoom.isLarge(NormalizedBox(top: 0.1, bottom: 0.2, left: 0.2, right: 1.4)))
    #expect(BoxZoom.padded(NormalizedBox(top: 0.1, bottom: 0.1, left: 0.2, right: 0.3)) == nil)
  }

  @Test func paddingSurroundsTheBoxAndStaysInTheWindow() throws {
    let region = try #require(BoxZoom.padded(card))
    #expect(region.left < card.left && region.right > card.right)
    #expect(region.top < card.top && region.bottom > card.bottom)
    // Card width 0.40 gives 0.25 * 0.40 + 0.02 = 0.12 per side.
    #expect(abs(region.left - 0.19) < 1e-9)
    #expect(abs(region.right - 0.83) < 1e-9)

    let corner = try #require(BoxZoom.padded(NormalizedBox(top: 0, bottom: 0.05, left: 0, right: 0.05)))
    #expect(corner.top == 0 && corner.left == 0)
    #expect(corner.bottom <= 1 && corner.right <= 1)
  }

  @Test func boxFoundInTheCropMapsBackToWindowCoordinates() throws {
    let region = NormalizedBox(top: 0.14, bottom: 0.30, left: 0.19, right: 0.83)
    let inner = NormalizedBox(top: 0.40, bottom: 0.60, left: 0.45, right: 0.55)
    let mapped = try #require(BoxZoom.window(inner, in: region))
    // width 0.64, height 0.16 of the window area.
    #expect(abs(mapped.left - (0.19 + 0.45 * 0.64)) < 1e-9)
    #expect(abs(mapped.right - (0.19 + 0.55 * 0.64)) < 1e-9)
    #expect(abs(mapped.top - (0.14 + 0.40 * 0.16)) < 1e-9)
    #expect(abs(mapped.bottom - (0.14 + 0.60 * 0.16)) < 1e-9)
    #expect(!BoxZoom.isLarge(mapped))
  }

  @Test func mappingRejectsInvalidAnswers() {
    let region = NormalizedBox(top: 0, bottom: 1, left: 0, right: 1)
    #expect(BoxZoom.window(NormalizedBox(top: 0.5, bottom: 0.4, left: 0, right: 0.5), in: region) == nil)
    #expect(BoxZoom.window(NormalizedBox(top: 0, bottom: 1.2, left: 0, right: 0.5), in: region) == nil)
    #expect(BoxZoom.window(NormalizedBox(top: 0, bottom: 0.5, left: .nan, right: 0.5), in: region) == nil)
    let degenerate = NormalizedBox(top: 0.2, bottom: 0.2, left: 0.2, right: 0.4)
    #expect(BoxZoom.window(degenerate, in: region) == nil)
    #expect(BoxZoom.window(button, in: NormalizedBox(top: 0.5, bottom: 0.5, left: 0, right: 1)) == nil)
  }

  @Test func retinaScreenshotMapsToTheSameScreenPoints() throws {
    // A 2x screenshot: 2000 × 1600 pixels for a 1000 × 800 point window at (100, 100).
    let image = ImageAsset(ref: "shot", data: Data(), format: .jpeg, pixelWidth: 2000, pixelHeight: 1600)
    let shot = Screenshot(image: image, frame: DriverRect(x: 100, y: 100, width: 1000, height: 800))
    let region = try #require(BoxZoom.padded(card))
    let inner = NormalizedBox(top: 0.40, bottom: 0.60, left: 0.45, right: 0.55)
    let window = try #require(BoxZoom.window(inner, in: region))
    let bounds = shot.bounds(for: window)
    // Same as the pixel-free normalized calculation: point = origin + fraction × size.
    #expect(abs(bounds.x - (100 + window.left * 1000)) < 1e-9)
    #expect(abs(bounds.y - (100 + window.top * 800)) < 1e-9)
    #expect(abs(bounds.width - (window.right - window.left) * 1000) < 1e-9)
    #expect(abs(bounds.height - (window.bottom - window.top) * 800) < 1e-9)
  }

  @Test func cropFromUndecodableOrEmptyDataIsNil() {
    let garbage = ImageAsset(ref: "shot", data: Data([1, 2, 3]), format: .jpeg, pixelWidth: 1000, pixelHeight: 800)
    #expect(BoxZoom.crop(garbage, to: card, ref: "zoom") == nil)
    #expect(BoxZoom.crop(garbage, to: NormalizedBox(top: .nan, bottom: 1, left: 0, right: 1), ref: "zoom") == nil)
  }
}

#if canImport(CoreGraphics) && canImport(ImageIO)
/// Real pixels: a left half red and a right half blue, encoded as PNG like a screenshot.
private func splitImage(width: Int, height: Int) -> ImageAsset {
  let space = CGColorSpaceCreateDeviceRGB()
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
  context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
  context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
  context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
  let encoded = NSMutableData()
  let destination = CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(destination, context.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(destination))
  return ImageAsset(ref: "screenshot-1", data: encoded as Data, format: .png, pixelWidth: width, pixelHeight: height)
}

/// Red (true) or blue (false) at the given fraction of the width, middle row.
private func isRed(_ image: ImageAsset, atFraction x: Double) -> Bool {
  let source = CGImageSourceCreateWithData(image.data as CFData, nil)!
  let cg = CGImageSourceCreateImageAtIndex(source, 0, nil)!
  let width = cg.width, height = cg.height
  let context = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
  let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
  let column = min(width - 1, Int(Double(width) * x))
  let offset = ((height / 2) * width + column) * 4
  return pixels[offset] > 128 && pixels[offset + 2] < 128
}

@Suite struct BoxZoomCropTests {
  @Test func cropShowsTheRegionAndEnlargesIt() throws {
    // 1000 × 800 window; the red half ends at x = 0.5, the crop covers x 0.3...0.7.
    let shot = splitImage(width: 1000, height: 800)
    let region = NormalizedBox(top: 0, bottom: 1, left: 0.3, right: 0.7)
    let crop = try #require(BoxZoom.crop(shot, to: region, ref: "screenshot-1-zoom1"))
    #expect(crop.image.ref == "screenshot-1-zoom1")
    #expect(crop.image.format == .jpeg)
    // Pixel-snapped region is exact here: 400 × 800 pixels.
    #expect(abs(crop.region.left - 0.3) < 1e-9 && abs(crop.region.right - 0.7) < 1e-9)
    #expect(abs(crop.region.top) < 1e-9 && abs(crop.region.bottom - 1) < 1e-9)
    // Long side 800 is enlarged by 1.125 to 900, within the limits.
    #expect(crop.image.pixelHeight == 900)
    #expect(crop.image.pixelWidth == 450)
    // In the crop, the left quarter is window x 0.4 (red) and the right quarter x 0.6 (blue).
    #expect(isRed(crop.image, atFraction: 0.25))
    #expect(!isRed(crop.image, atFraction: 0.75))
  }

  @Test func boxInsideTheCropMapsOntoTheRightWindowArea() throws {
    // Blue half starts at window x 0.5. A box in the crop's right quarter lies window-side in blue.
    let shot = splitImage(width: 1000, height: 800)
    let region = NormalizedBox(top: 0, bottom: 1, left: 0.3, right: 0.7)
    let crop = try #require(BoxZoom.crop(shot, to: region, ref: "zoom"))
    let inner = NormalizedBox(top: 0.4, bottom: 0.6, left: 0.70, right: 0.80)
    let mapped = try #require(BoxZoom.window(inner, in: crop.region))
    #expect(abs(mapped.left - (0.3 + 0.70 * 0.4)) < 1e-9)
    #expect(abs(mapped.right - (0.3 + 0.80 * 0.4)) < 1e-9)
    #expect(mapped.left > 0.5)
  }

  @Test func enlargementIsCappedForSmallCrops() throws {
    let shot = splitImage(width: 1000, height: 800)
    // A 10 × 10 pixel cut is enlarged at most three times.
    let region = NormalizedBox(top: 0, bottom: 0.0125, left: 0, right: 0.01)
    let crop = try #require(BoxZoom.crop(shot, to: region, ref: "zoom"))
    #expect(crop.image.pixelWidth == 30)
    #expect(crop.image.pixelHeight == 30)
  }

  @Test func emptyOrInvertedRegionsAreNil() {
    let shot = splitImage(width: 100, height: 100)
    #expect(BoxZoom.crop(shot, to: NormalizedBox(top: 0.5, bottom: 0.5, left: 0.2, right: 0.4), ref: "z") == nil)
    #expect(BoxZoom.crop(shot, to: NormalizedBox(top: 0.6, bottom: 0.4, left: 0.2, right: 0.4), ref: "z") == nil)
  }
}
#endif

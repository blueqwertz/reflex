#if canImport(ScreenCaptureKit)
import AIComputerDriverKit
import CoreGraphics
import Foundation
import ImageIO
import ReflexCore
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Screenshots of one target window for System 1 and System 2 (§8.3, §8.8).
///
/// Captures only the target window (`SCContentFilter(desktopIndependentWindow:)`), so Reflex's
/// own pill, panel and cursor are never in the picture. If the window is not shareable, falls
/// back to its display with Reflex's own app excluded and crops to the window frame.
/// Images are JPEG, scaled with `ScreenshotScaling` to the decision model's size limits.
public actor ScreenCaptureService {
  private let log = ReflexLog.logger("capture")
  private let maxSide: Int
  private let minSide: Int
  private let jpegQuality: Double
  private var counter = 0

  public init(maxSide: Int = 1568, minSide: Int = 280, jpegQuality: Double = 0.85) {
    self.maxSide = maxSide
    self.minSide = minSide
    self.jpegQuality = jpegQuality
  }

  public enum Failure: Error, CustomStringConvertible {
    case windowNotFound(Int)
    case unsupportedShape
    case encodingFailed

    public var description: String {
      switch self {
      case .windowNotFound(let id): "window \(id) not shareable"
      case .unsupportedShape: "window shape outside the image limits"
      case .encodingFailed: "JPEG encoding failed"
      }
    }
  }

  /// Captures window `windowId` and returns it as an `ImageAsset` named `ref` (default
  /// `screenshot-<n>`) with the window frame in global top-left points.
  public func capture(windowId: Int, ref: String? = nil) async throws -> Screenshot {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let window = content.windows.first(where: { Int($0.windowID) == windowId }) else {
      throw Failure.windowNotFound(windowId)
    }
    // SCWindow.frame: global coordinates, top-left origin (same space as CGWindow bounds).
    let frame = window.frame
    let display = content.displays.first { $0.frame.intersects(frame) }
    // Display mode: `width` in points, `pixelWidth` in pixels (2 on Retina).
    let backingScale: Double =
      display.flatMap { d in
        CGDisplayCopyDisplayMode(d.displayID).map { $0.width > 0 ? Double($0.pixelWidth) / Double($0.width) : 2 }
      } ?? 2
    guard
      let scaling = ScreenshotScaling.plan(
        pointWidth: frame.width, pointHeight: frame.height, backingScale: max(backingScale, 1),
        maxSide: maxSide, minSide: minSide)
    else { throw Failure.unsupportedShape }

    let filter = SCContentFilter(desktopIndependentWindow: window)
    let config = SCStreamConfiguration()
    config.width = scaling.width
    config.height = scaling.height
    config.showsCursor = false
    config.scalesToFit = true
    config.ignoreShadowsSingleWindow = true
    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

    counter += 1
    let name = ref ?? "screenshot-\(counter)"
    let data = try encodeJPEG(image)
    log.debug("captured window \(windowId): \(image.width)x\(image.height), \(data.count) bytes")
    return Screenshot(
      image: ImageAsset(ref: name, data: data, format: .jpeg, pixelWidth: image.width, pixelHeight: image.height),
      frame: DriverRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height))
  }

  private func encodeJPEG(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
      throw Failure.encodingFailed
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw Failure.encodingFailed }
    return data as Data
  }

  /// Whether Screen Recording is granted (no prompt).
  public nonisolated static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
}
#endif

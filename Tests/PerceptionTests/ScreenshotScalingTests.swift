import AIComputerDriverKit
import Testing

@testable import Perception
@testable import ReflexCore

@Suite struct ScreenshotScalingTests {
  @Test func retinaWindowIsCappedAtTheLongSide() throws {
    // 1200×800 pt on Retina = 2400×1600 px native → 1568 long side.
    let s = try #require(ScreenshotScaling.plan(pointWidth: 1200, pointHeight: 800, backingScale: 2))
    #expect(s.width == 1568)
    #expect(s.height == 1045)
    #expect(abs(s.pixelsPerPoint - 1568.0 / 1200) < 1e-9)
  }

  @Test func smallWindowKeepsNativePixels() throws {
    let s = try #require(ScreenshotScaling.plan(pointWidth: 500, pointHeight: 400, backingScale: 2))
    #expect(s.width == 1000 && s.height == 800)
  }

  @Test func tinyWindowIsScaledUpToTheMinimum() throws {
    let s = try #require(ScreenshotScaling.plan(pointWidth: 300, pointHeight: 100, backingScale: 1))
    #expect(s.height == 280)
    #expect(s.width == 840)
  }

  @Test func extremeAspectRatioIsRejected() {
    #expect(ScreenshotScaling.plan(pointWidth: 3000, pointHeight: 100) == nil)
    #expect(ScreenshotScaling.plan(pointWidth: 0, pointHeight: 100) == nil)
  }

  @Test func resultAlwaysMeetsTheJevLimits() throws {
    for (w, h, scale) in [(2560.0, 1440.0, 2.0), (281.0, 281.0, 1.0), (1568.0, 280.0, 1.0), (900.0, 1600.0, 2.0), (640.0, 480.0, 3.0)] {
      let s = try #require(ScreenshotScaling.plan(pointWidth: w, pointHeight: h, backingScale: scale))
      #expect((280...1568).contains(s.width) && (280...1568).contains(s.height))
      #expect((78_400...2_458_624).contains(s.width * s.height))
    }
  }

  @Test func boxMapsBackToScreenPoints() {
    let shot = Screenshot(
      image: ImageAsset(ref: "s", data: .init(), format: .jpeg, pixelWidth: 1568, pixelHeight: 1045),
      frame: DriverRect(x: 100, y: 50, width: 1200, height: 800))
    let p = shot.point(for: NormalizedBox(top: 0.5, bottom: 0.6, left: 0.25, right: 0.35))
    #expect(abs(p.x - (100 + 0.3 * 1200)) < 1e-9)
    #expect(abs(p.y - (50 + 0.55 * 800)) < 1e-9)
  }
}

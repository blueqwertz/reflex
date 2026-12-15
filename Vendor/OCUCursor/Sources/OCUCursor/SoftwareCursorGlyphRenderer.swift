import AppKit
import CoreGraphics
import Foundation

struct SoftwareCursorGlyphRenderState {
    let rotation: CGFloat
    let cursorBodyOffset: CGVector
    let fogOffset: CGVector
    let fogOpacity: CGFloat
    let fogScale: CGFloat
    let clickProgress: CGFloat

    init(
        rotation: CGFloat,
        cursorBodyOffset: CGVector,
        fogOffset: CGVector,
        fogOpacity: CGFloat,
        fogScale: CGFloat,
        clickProgress: CGFloat
    ) {
        self.rotation = rotation
        self.cursorBodyOffset = cursorBodyOffset
        self.fogOffset = fogOffset
        self.fogOpacity = fogOpacity
        self.fogScale = fogScale
        self.clickProgress = clickProgress
    }

    var appKitDrawingState: SoftwareCursorGlyphRenderState {
        SoftwareCursorGlyphRenderState(
            rotation: -rotation,
            cursorBodyOffset: CGVector(dx: cursorBodyOffset.dx, dy: -cursorBodyOffset.dy),
            fogOffset: CGVector(dx: fogOffset.dx, dy: -fogOffset.dy),
            fogOpacity: fogOpacity,
            fogScale: fogScale,
            clickProgress: clickProgress
        )
    }
}

enum SoftwareCursorGlyphMetrics {
    static let windowSize = CGSize(width: 126, height: 126)
    static let tipAnchor = CGPoint(x: 60.35, y: 70.3)
    static let referenceImageResourceName = "official-software-cursor-window-252"

    static let pointerSize = CGSize(width: 21, height: 21)
    static let pointerOffset = CGPoint(x: 2.6, y: -3.2)
    static let targetNeutralHeading = -(3 * CGFloat.pi / 4)
    static let proceduralContourNeutralHeading = -(96.5 * CGFloat.pi / 180)
    static let pointerArtworkRotation = -(targetNeutralHeading - proceduralContourNeutralHeading)
}

private enum SoftwareCursorGlyphColors {
    static let pointerFill = NSColor(calibratedRed: 0.38, green: 0.36, blue: 0.35, alpha: 0.98)
    static let pointerStroke = NSColor(calibratedWhite: 0.90, alpha: 0.92)
}

enum SoftwareCursorGlyphRenderer {
    nonisolated(unsafe) private static let referenceImage = loadReferenceCursorWindowImage()

    static func draw(
        in bounds: CGRect,
        context: CGContext,
        state: SoftwareCursorGlyphRenderState
    ) {
        let drawingState = state.appKitDrawingState

        if let glyph = OpenAraGlyph.image {
            OpenAraGlyph.draw(glyph, context: context, rotation: drawingState.rotation, clickProgress: drawingState.clickProgress)
            return
        }

        if let referenceImage {
            drawReferenceImage(
                referenceImage,
                in: bounds,
                context: context,
                state: drawingState
            )
            return
        }

        let pulse = drawingState.clickProgress
        let fogCenter = CGPoint(
            x: bounds.midX + drawingState.fogOffset.dx,
            y: bounds.midY + drawingState.fogOffset.dy
        )
        let pointerCenter = CGPoint(
            x: bounds.midX + SoftwareCursorGlyphMetrics.pointerOffset.x + drawingState.cursorBodyOffset.dx,
            y: bounds.midY + SoftwareCursorGlyphMetrics.pointerOffset.y + drawingState.cursorBodyOffset.dy + (pulse * 0.35)
        )

        drawFog(
            in: context,
            center: fogCenter,
            pulse: pulse,
            fogOpacity: state.fogOpacity,
            fogScale: state.fogScale
        )
        drawPointer(
            in: context,
            center: pointerCenter,
            rotation: drawingState.rotation,
            clickProgress: pulse,
            cursorBodyOffset: drawingState.cursorBodyOffset,
            boundsMidpoint: CGPoint(x: bounds.midX, y: bounds.midY)
        )
    }

    private static func drawReferenceImage(
        _ image: NSImage,
        in bounds: CGRect,
        context: CGContext,
        state: SoftwareCursorGlyphRenderState
    ) {
        let motionCompression = min(hypot(state.cursorBodyOffset.dx, state.cursorBodyOffset.dy) * 0.008, 0.018)
        let pulseCompression = state.clickProgress * 0.03

        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(
            x: bounds.midX + state.cursorBodyOffset.dx,
            y: bounds.midY + state.cursorBodyOffset.dy
        )
        context.rotate(by: state.rotation)
        context.scaleBy(
            x: 1 - motionCompression - pulseCompression,
            y: 1 + (pulseCompression * 0.4)
        )
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
        context.restoreGState()
    }

    private static func drawFog(
        in context: CGContext,
        center: CGPoint,
        pulse: CGFloat,
        fogOpacity: CGFloat,
        fogScale: CGFloat
    ) {
        let radius = ((66 * fogScale) / 2) + (pulse * 1.2)
        let glowRadius = radius * (0.30 + (pulse * 0.025))
        let opacityMultiplier = max(0.28, min(fogOpacity / 0.12, 2.2))
        let colors = [
            NSColor(calibratedRed: 0.38, green: 0.36, blue: 0.35, alpha: (0.40 + (pulse * 0.02)) * opacityMultiplier).cgColor,
            NSColor(calibratedRed: 0.43, green: 0.41, blue: 0.40, alpha: (0.28 + (pulse * 0.015)) * opacityMultiplier).cgColor,
            NSColor(calibratedRed: 0.46, green: 0.44, blue: 0.43, alpha: 0.11 * opacityMultiplier).cgColor,
            NSColor(calibratedWhite: 0.60, alpha: 0.0).cgColor,
        ] as CFArray
        let locations: [CGFloat] = [0, 0.50, 0.82, 1]
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return
        }

        context.saveGState()
        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.restoreGState()

        let coreColors = [
            NSColor(calibratedRed: 0.41, green: 0.39, blue: 0.38, alpha: (0.020 + (pulse * 0.006)) * opacityMultiplier).cgColor,
            NSColor(calibratedRed: 0.44, green: 0.41, blue: 0.40, alpha: 0.008 * opacityMultiplier).cgColor,
            NSColor(calibratedWhite: 0.80, alpha: 0.0).cgColor,
        ] as CFArray
        let coreLocations: [CGFloat] = [0, 0.62, 1]
        guard let coreGradient = CGGradient(colorsSpace: colorSpace, colors: coreColors, locations: coreLocations) else {
            return
        }

        context.saveGState()
        context.drawRadialGradient(
            coreGradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: glowRadius,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.restoreGState()
    }

    private static func drawPointer(
        in context: CGContext,
        center: CGPoint,
        rotation: CGFloat,
        clickProgress: CGFloat,
        cursorBodyOffset: CGVector,
        boundsMidpoint: CGPoint
    ) {
        let pointerRect = CGRect(
            x: center.x - (SoftwareCursorGlyphMetrics.pointerSize.width / 2),
            y: center.y - (SoftwareCursorGlyphMetrics.pointerSize.height / 2),
            width: SoftwareCursorGlyphMetrics.pointerSize.width,
            height: SoftwareCursorGlyphMetrics.pointerSize.height
        )
        let outerPath = pointerPath(in: pointerRect)

        // REFLEX PATCH: pin the arrow's tip to the window's tip anchor. The panel is placed so
        // that tipAnchor sits on the target point, but the glyph rotated around its body centre,
        // so the visible tip drifted ~20 pt from where the click lands. Build the same transform
        // as below, see where the tip ends up, and shift the whole glyph onto the anchor.
        let glyphTransform = CGAffineTransform.identity
            .translatedBy(x: boundsMidpoint.x + cursorBodyOffset.dx, y: boundsMidpoint.y + cursorBodyOffset.dy)
            .rotated(by: rotation)
            .scaledBy(x: 1 - (clickProgress * 0.04), y: 1 + (clickProgress * 0.02))
            .translatedBy(x: -(boundsMidpoint.x + cursorBodyOffset.dx), y: -(boundsMidpoint.y + cursorBodyOffset.dy))
            .translatedBy(x: center.x, y: center.y)
            .rotated(by: SoftwareCursorGlyphMetrics.pointerArtworkRotation)
            .translatedBy(x: -center.x, y: -center.y)
        let drawnTip = pointerTip(in: pointerRect).applying(glyphTransform)
        let anchor = SoftwareCursorGlyphMetrics.tipAnchor

        context.saveGState()
        context.translateBy(x: anchor.x - drawnTip.x, y: anchor.y - drawnTip.y)
        context.translateBy(
            x: boundsMidpoint.x + cursorBodyOffset.dx,
            y: boundsMidpoint.y + cursorBodyOffset.dy
        )
        context.rotate(by: rotation)
        context.scaleBy(x: 1 - (clickProgress * 0.04), y: 1 + (clickProgress * 0.02))
        context.translateBy(
            x: -(boundsMidpoint.x + cursorBodyOffset.dx),
            y: -(boundsMidpoint.y + cursorBodyOffset.dy)
        )
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: SoftwareCursorGlyphMetrics.pointerArtworkRotation)
        context.translateBy(x: -center.x, y: -center.y)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 3.2 + (clickProgress * 1.4)
        shadow.shadowOffset = CGSize(width: 0, height: -0.35)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.11)
        shadow.set()
        NSColor.black.withAlphaComponent(0.05).setFill()
        outerPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        SoftwareCursorGlyphColors.pointerFill.setFill()
        outerPath.fill()

        SoftwareCursorGlyphColors.pointerStroke.setStroke()
        outerPath.lineWidth = 1.55
        outerPath.lineJoinStyle = .round
        outerPath.lineCapStyle = .round
        outerPath.stroke()

        context.restoreGState()
    }

    // REFLEX PATCH: upstream traced this outline from pixel rows of a reference bitmap, which
    // looked notched (straight lines) or blobby (smoothed). Draw a clean arrowhead in the same
    // source frame instead: tip at the bottom (heading -96.5°, see proceduralContourNeutralHeading),
    // back corners top-left and right, a shallow notch between them, slightly rounded corners.
    // REFLEX PATCH: the tip vertex of `pointerPath`, in the same unrotated frame.
    private static func pointerTip(in rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.minX + ((13.5 - 10) / (38 - 10) * rect.width),
            y: rect.minY + ((10.5 - 10) / (39 - 10) * rect.height)
        )
    }

    private static func pointerPath(in rect: CGRect) -> NSBezierPath {
        let sourceMinX: CGFloat = 10
        let sourceMaxX: CGFloat = 38
        let sourceMinY: CGFloat = 10
        let sourceMaxY: CGFloat = 39

        func mappedPoint(x: CGFloat, y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + ((x - sourceMinX) / (sourceMaxX - sourceMinX) * rect.width),
                y: rect.minY + ((y - sourceMinY) / (sourceMaxY - sourceMinY) * rect.height)
            )
        }

        let tip = mappedPoint(x: 13.5, y: 10.5)
        let right = mappedPoint(x: 37.5, y: 23.5)
        let back = mappedPoint(x: 23.6, y: 26.6)
        let left = mappedPoint(x: 16.5, y: 38.5)
        // Corner radius per vertex, in points: sharp-ish tip, softer back corners, soft notch.
        let corners: [(CGPoint, CGFloat)] = [(tip, 1.1), (right, 1.6), (back, 1.8), (left, 1.6)]

        func toward(_ from: CGPoint, _ to: CGPoint, _ distance: CGFloat) -> CGPoint {
            let dx = to.x - from.x, dy = to.y - from.y
            let length = max(hypot(dx, dy), 0.001)
            let t = min(distance / length, 0.45)
            return CGPoint(x: from.x + dx * t, y: from.y + dy * t)
        }

        let path = NSBezierPath()
        for (i, (vertex, radius)) in corners.enumerated() {
            let previous = corners[(i + corners.count - 1) % corners.count].0
            let next = corners[(i + 1) % corners.count].0
            let entry = toward(vertex, previous, radius)
            let exit = toward(vertex, next, radius)
            if i == 0 { path.move(to: entry) } else { path.line(to: entry) }
            path.curve(to: exit, controlPoint1: vertex, controlPoint2: vertex)
        }
        path.close()
        path.lineJoinStyle = .round
        return path
    }
}

func loadReferenceCursorWindowImage() -> NSImage? {
    if let bundledReference = Bundle.main.url(
        forResource: SoftwareCursorGlyphMetrics.referenceImageResourceName,
        withExtension: "png"
    ), let image = NSImage(contentsOf: bundledReference) {
        return image
    }

    let fileURL = URL(fileURLWithPath: #filePath).standardizedFileURL
    let repoRoot = fileURL
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    let referenceURL = repoRoot
        .appendingPathComponent("docs/references/codex-computer-use-reverse-engineering/assets/extracted-2026-04-19/\(SoftwareCursorGlyphMetrics.referenceImageResourceName).png")

    return NSImage(contentsOf: referenceURL)
}

// REFLEX PATCH: the OpenAra cursor glyph (github.com/reason-machines/OpenAra, MIT, Ara Software
// Inc.; see LICENSE-OpenAra). An upright arrow pointing up-left like the system cursor, drawn the
// way OpenAra draws it (PNG, no fog). Two differences from OpenAra:
// - The tip is measured from the artwork (≈ 91, 88 in the 256 px canvas, top-left origin) and the
//   glyph is placed so that tip sits exactly on `tipAnchor`, the point the panel puts on the
//   click target. OpenAra's own anchor (42.15, 49.10) does not match its artwork.
// - Rotation and the click pulse pivot around the tip, so the tip never leaves the target. The
//   dynamics rotate toward the flight direction while moving and spring back to 0 (upright) when
//   the cursor slows down, so it always points up-left when it clicks.
enum OpenAraGlyph {
    static let resourceName = "openara-cursor-graphite-256"
    /// Drawn size in points. OpenAra draws its 256 px art into 88 pt; REFLEX PATCH: 66 pt, a
    /// quarter smaller, so the cursor sits closer to the size of the system pointer.
    static let drawSize = CGSize(width: 66, height: 66)
    /// Tip in the 256 px artwork, top-left origin.
    static let artworkTip = CGPoint(x: 91, y: 88)
    static let artworkSize: CGFloat = 256

    nonisolated(unsafe) static let image: NSImage? = Bundle.module
        .url(forResource: resourceName, withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    static func draw(_ image: NSImage, context: CGContext, rotation: CGFloat, clickProgress: CGFloat) {
        let anchor = SoftwareCursorGlyphMetrics.tipAnchor  // view coordinates, y up
        let scale = drawSize.width / artworkSize
        // Tip inside the drawn rect, y up.
        let tipInRect = CGPoint(x: artworkTip.x * scale, y: drawSize.height - artworkTip.y * scale)
        let rect = CGRect(
            x: anchor.x - tipInRect.x, y: anchor.y - tipInRect.y,
            width: drawSize.width, height: drawSize.height)
        let pulse = 1 - clickProgress * 0.06

        context.saveGState()
        context.interpolationQuality = .high
        context.translateBy(x: anchor.x, y: anchor.y)
        context.rotate(by: rotation)
        context.scaleBy(x: pulse, y: pulse)
        context.translateBy(x: -anchor.x, y: -anchor.y)
        // REFLEX PATCH: a light drop shadow (the artwork has none) so the cursor lifts off
        // light and busy backgrounds. It deepens a little during the click pulse.
        context.setShadow(
            offset: CGSize(width: 0, height: -1.5 - clickProgress * 0.5),
            blur: 4 + clickProgress * 2,
            color: NSColor.black.withAlphaComponent(0.28).cgColor)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        context.restoreGState()
    }
}

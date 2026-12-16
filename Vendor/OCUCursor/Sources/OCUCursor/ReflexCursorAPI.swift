// REFLEX PATCH: new file. Configuration in place of the OPEN_COMPUTER_USE_* environment
// variables, and a small public façade over the internal SoftwareCursorOverlay.
import AppKit
import CoreGraphics
import Foundation

/// Settings the overlay used to read from the environment.
public struct VisualCursorConfiguration: Sendable, Equatable {
    /// Draw the cursor at all (was OPEN_COMPUTER_USE_VISUAL_CURSOR, default on).
    public var enabled: Bool
    /// Lowest tempo a burst of actions can reach, 0 < x ≤ 1 (was OPEN_COMPUTER_USE_CURSOR_BURST_FLOOR, default 0.15).
    public var burstFloor: Double
    /// Highest tempo, 0 < x ≤ 1: travel and pulse take at most this share of their full
    /// length (REFLEX PATCH; 1 keeps the original pace, about 1.4 s per move).
    public var maxTempo: Double
    /// Write per-frame observation snapshots here (was OPEN_COMPUTER_USE_VISUAL_CURSOR_OBSERVATION_FILE, default off).
    public var observationFile: URL?

    public init(enabled: Bool = true, burstFloor: Double = 0.15, maxTempo: Double = 1, observationFile: URL? = nil) {
        self.enabled = enabled
        self.burstFloor = burstFloor
        self.maxTempo = maxTempo
        self.observationFile = observationFile
    }

    var clampedBurstFloor: Double {
        guard burstFloor.isFinite, burstFloor > 0 else { return 0.15 }
        return min(burstFloor, 1)
    }

    var clampedMaxTempo: Double {
        guard maxTempo.isFinite, maxTempo > 0 else { return 1 }
        return min(maxTempo, 1)
    }

    private final class Storage: @unchecked Sendable {
        let lock = NSLock()
        var value = VisualCursorConfiguration()
    }
    private static let storage = Storage()

    /// The active configuration. Safe to read and set from any thread.
    public static var current: VisualCursorConfiguration {
        get { storage.lock.lock(); defer { storage.lock.unlock() }; return storage.value }
        set { storage.lock.lock(); storage.value = newValue; storage.lock.unlock() }
    }
}

/// Public entry points for Reflex. Points are in screen-state coordinates
/// (global, top-left origin, the same space as CGWindow bounds and AX frames).
/// Calls may come from any thread; they are queued onto the main thread in order.
/// Nothing is drawn unless the process has an NSApplication and a screen.
public enum VirtualCursor {
    public enum Button: Sendable { case left, right, middle }

    /// Window the target point belongs to, so the cursor orders itself above it
    /// and follows the window if it moves.
    public struct Window: Sendable, Equatable {
        public var windowID: CGWindowID
        public var layer: Int
        /// The window's frame in screen-state coordinates, when known.
        public var bounds: CGRect?
        public init(windowID: CGWindowID, layer: Int = 0, bounds: CGRect? = nil) {
            self.windowID = windowID
            self.layer = layer
            self.bounds = bounds
        }
    }

    public static var isEnabled: Bool { VisualCursorSupport.isEnabled }

    /// Glide to the point.
    public static func move(to point: CGPoint, in window: Window? = nil) {
        VisualCursorSupport.performOnMain {
            let t = resolve(point, window)
            SoftwareCursorOverlay.moveCursor(to: t.point, in: t.window, anchor: t.anchor)
        }
    }

    /// Glide to the point and play the click pulse there.
    public static func click(at point: CGPoint, in window: Window? = nil, count: Int = 1, button: Button = .left) {
        let kind: MouseButtonKind = switch button {
        case .left: .left
        case .right: .right
        case .middle: .middle
        }
        VisualCursorSupport.performOnMain {
            let t = resolve(point, window)
            SoftwareCursorOverlay.moveCursor(to: t.point, in: t.window, anchor: t.anchor)
            SoftwareCursorOverlay.pulseClick(
                at: t.point, clickCount: count, mouseButton: kind, in: t.window, anchor: t.anchor
            )
        }
    }

    /// Rest at the point without a pulse (idle wobble, then fade).
    public static func settle(at point: CGPoint, in window: Window? = nil) {
        VisualCursorSupport.performOnMain {
            let t = resolve(point, window)
            SoftwareCursorOverlay.settle(at: t.point, in: t.window, anchor: t.anchor)
        }
    }

    /// Hide the cursor and drop queued animations.
    public static func reset() {
        VisualCursorSupport.resetOnMain()
    }

    // Screen mappings read NSScreen, so the target is built on the main thread.
    @MainActor
    private static func resolve(_ point: CGPoint, _ window: Window?) -> VisualCursorTarget {
        let anchor: CursorRestingAnchor? = window.flatMap { window in
            guard let bounds = window.bounds else { return nil }
            return CursorRestingAnchor(
                windowID: window.windowID,
                layer: window.layer,
                windowLocalPoint: CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY),
                windowBounds: bounds
            )
        }
        return makeVisualCursorTarget(
            at: point,
            targetWindowID: window?.windowID,
            targetWindowLayer: window?.layer,
            anchor: anchor
        )
    }
}

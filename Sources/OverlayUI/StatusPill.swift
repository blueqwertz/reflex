import AppKit
import ReflexCore
import SwiftUI

@MainActor
@Observable
public final class StatusPillModel {
  public var status = AgentStatus(phase: .planning, activity: "")
  /// Set while a risky step waits for the user: "Senden an Anna?"
  public var confirmPrompt: String?
  public var showMindBadge = true
  public var german = true

  public var onStop: @MainActor () -> Void = {}
  public var onConfirm: @MainActor (Bool) -> Void = { _ in }

  public init() {}

  var dot: StatusDot { confirmPrompt == nil ? StatusDot(status) : .waiting }
}

/// The dark pill at the top center of the screen (§7). Its own non-activating panel: it takes
/// clicks (Stop, Bestätigen, Abbrechen) but never becomes key, so focus stays in the target app.
public final class StatusPillPanel: NSPanel {
  public let model: StatusPillModel

  public init(model: StatusPillModel) {
    self.model = model
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 44),
      styleMask: [.nonactivatingPanel, .borderless],
      backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .statusBar
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = true
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    // Never in our own screenshots (§8.3); ScreenCaptureService also excludes the whole app.
    sharingType = .none
    let host = NSHostingController(rootView: StatusPillView(model: model))
    host.sizingOptions = [.preferredContentSize]
    hosting = host
    contentView = host.view
    // The hosting controller resizes the panel from its left edge when the text changes width;
    // re-center horizontally after every resize (origin only, so this does not loop).
    resizeObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResizeNotification, object: self, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.recenter() }
    }
  }

  nonisolated(unsafe) private var resizeObserver: NSObjectProtocol?

  deinit {
    if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
  }

  private func recenter() {
    let screen = self.screen ?? NSScreen.main
    guard let screen else { return }
    let visible = screen.visibleFrame
    let origin = NSPoint(x: (visible.midX - frame.width / 2).rounded(), y: visible.maxY - frame.height - 8)
    if abs(origin.x - frame.origin.x) > 0.5 || abs(origin.y - frame.origin.y) > 0.5 {
      setFrameOrigin(origin)
    }
  }

  private var hosting: NSHostingController<StatusPillView>?

  public override var canBecomeKey: Bool { false }
  public override var canBecomeMain: Bool { false }

  /// Keep the pill centered at the top of the screen with the mouse (the active screen).
  public func reposition() {
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    guard let screen else { return }
    // NSHostingView.fittingSize came back 0x0 on macOS 27 (pill on screen but invisible); ask
    // SwiftUI for the size instead and keep a floor so the pill can never collapse.
    let fitted = hosting?.sizeThatFits(in: CGSize(width: 640, height: 200)) ?? frame.size
    let size = CGSize(width: max(fitted.width, 120), height: max(fitted.height, 32))
    let visible = screen.visibleFrame
    setFrame(
      NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 8, width: size.width, height: size.height),
      display: true)
  }
}

struct StatusPillView: View {
  @Bindable var model: StatusPillModel

  var body: some View {
    HStack(spacing: 10) {
      Circle()
        .fill(color(model.dot))
        .frame(width: 9, height: 9)
        .shadow(color: color(model.dot).opacity(0.8), radius: 4)
        .phaseAnimator([false, true]) { dot, pulse in
          dot.opacity(model.dot == .acting || model.dot == .thinking ? (pulse ? 1 : 0.45) : 1)
        } animation: { _ in .easeInOut(duration: 0.7) }

      Text(model.confirmPrompt ?? model.status.line)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: 360, alignment: .leading)

      if model.showMindBadge, model.confirmPrompt == nil, let mind = model.status.mind {
        Text(mind.rawValue)
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(.white.opacity(0.55))
      }

      if model.confirmPrompt != nil {
        Button(model.german ? "Bestätigen" : "Confirm") { model.onConfirm(true) }
          .buttonStyle(PillButtonStyle(prominent: true))
        Button(model.german ? "Abbrechen" : "Cancel") { model.onConfirm(false) }
          .buttonStyle(PillButtonStyle(prominent: false))
      } else if !model.dot.fadesOut && model.dot != .error {
        Button {
          model.onStop()
        } label: {
          Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon)
        }
        .buttonStyle(PillButtonStyle(prominent: false))
      }
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .frame(height: 40)
    .background(Capsule().fill(Color.black.opacity(0.82)))
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
    .fixedSize()
  }

  private func color(_ dot: StatusDot) -> Color {
    switch dot {
    case .acting: .orange
    case .thinking: .purple
    case .waiting: .yellow
    case .error: .red
    case .done: .green
    case .idle: .gray
    }
  }
}

private struct PillButtonStyle: ButtonStyle {
  let prominent: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(
        Capsule().fill(prominent ? Color.accentColor : Color.white.opacity(configuration.isPressed ? 0.25 : 0.14)))
  }
}

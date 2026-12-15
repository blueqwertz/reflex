import AppKit
import ReflexCore
import SwiftUI

@MainActor
@Observable
public final class StatusPillModel {
  public var status = AgentStatus(phase: .planning, activity: "") {
    didSet { updateThinking() }
  }
  /// While System 2 plans or repairs, the activity word changes every few seconds ("Überlege…",
  /// "Wäge ab…", …) so a long call does not look stuck, like Claude's thinking words.
  private(set) var thinkingWord: String?
  private var thinkingTask: Task<Void, Never>?
  private var thinkingPhase: AgentPhase?
  /// Set while a risky step waits for the user: "Senden an Anna?"
  public var confirmPrompt: String?
  /// Button titles for the prompt; nil = Bestätigen / Abbrechen.
  public var confirmLabels: (yes: String, no: String)?
  public var showMindBadge = true
  public var german = true

  public var onStop: @MainActor () -> Void = {}
  public var onConfirm: @MainActor (Bool) -> Void = { _ in }

  public init() {}

  var dot: StatusDot { confirmPrompt == nil ? StatusDot(status) : .waiting }

  /// The pill's text: the confirmation prompt, else the status line with the changing thinking
  /// word in place of the activity.
  var line: String {
    if let confirmPrompt { return confirmPrompt }
    guard let word = thinkingWord else { return status.line }
    return status.target.map { "\(word) · \($0)" } ?? word
  }

  private func updateThinking() {
    let phase: AgentPhase? = status.phase == .planning || status.phase == .repairing ? status.phase : nil
    guard phase != thinkingPhase else { return }
    thinkingPhase = phase
    thinkingTask?.cancel()
    thinkingTask = nil
    thinkingWord = nil
    guard let phase else { return }
    let words = ThinkingWords.list(repairing: phase == .repairing, german: german)
    // The first word is the plain one ("Plane…"), then a shuffled round of the others.
    thinkingTask = Task { [weak self] in
      var order = words.dropFirst().shuffled()
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(Double.random(in: 2.2...3.2)))
        guard !Task.isCancelled, let self else { return }
        if order.isEmpty { order = words.dropFirst().shuffled() }
        self.thinkingWord = order.removeFirst()
      }
    }
  }
}

/// Words the pill cycles through while a model thinks.
enum ThinkingWords {
  static func list(repairing: Bool, german: Bool) -> [String] {
    switch (repairing, german) {
    case (false, true):
      ["Plane…", "Überlege…", "Denke nach…", "Wäge ab…", "Sortiere Schritte…", "Tüftle…",
       "Kombiniere…", "Grüble…", "Lege mir das zurecht…", "Sehe mir das an…", "Fädle ein…"]
    case (true, true):
      ["Denke neu nach…", "Suche einen anderen Weg…", "Plane um…", "Probiere es anders…",
       "Schaue genauer hin…", "Überlege neu…", "Korrigiere den Plan…"]
    case (false, false):
      ["Planning…", "Thinking…", "Pondering…", "Weighing options…", "Sorting steps…", "Tinkering…",
       "Puzzling it out…", "Mulling…", "Lining things up…", "Taking a look…"]
    case (true, false):
      ["Rethinking…", "Finding another way…", "Replanning…", "Trying it differently…",
       "Looking closer…", "Adjusting the plan…"]
    }
  }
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
    // The window keeps one fixed size; the pill is drawn centered inside it and animates its own
    // width. Resizing the window per text change grew it from the left edge and re-centered it
    // afterwards, which made the dot jump left and right. Transparent parts let clicks through.
    let host = NSHostingView(rootView: StatusPillView(model: model))
    host.frame = NSRect(origin: .zero, size: Self.size)
    contentView = host
  }

  /// Wide enough for the longest pill (confirmation prompt with two buttons), tall enough for
  /// the shadow.
  static let size = NSSize(width: 680, height: 52)

  public override var canBecomeKey: Bool { false }
  public override var canBecomeMain: Bool { false }

  /// Keep the pill centered at the top of the screen with the mouse (the active screen).
  public func reposition() {
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    guard let screen else { return }
    let visible = screen.visibleFrame
    let size = Self.size
    let frame = NSRect(
      x: (visible.midX - size.width / 2).rounded(), y: visible.maxY - size.height - 4,
      width: size.width, height: size.height)
    if frame != self.frame { setFrame(frame, display: true) }
  }
}

struct StatusPillView: View {
  @Bindable var model: StatusPillModel

  /// Text shown in the pill; a change animates the text and the pill's width.
  private var line: String { model.line }

  var body: some View {
    HStack(spacing: 10) {
      PulsingDot(color: color(model.dot), pulsing: model.dot == .acting || model.dot == .thinking)

      Text(line)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: 360, alignment: .leading)
        // A new line blurs in from below while the old one blurs out (Dynamic Island style).
        .id(line)
        .transition(.asymmetric(
          insertion: .push(from: .bottom).combined(with: .opacity),
          removal: .push(from: .top).combined(with: .opacity)))

      if model.showMindBadge, model.confirmPrompt == nil, let mind = model.status.mind {
        Text(mind.rawValue)
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(.white.opacity(0.55))
          .transition(.blurReplace)
      }

      if model.confirmPrompt != nil {
        Button(model.confirmLabels?.yes ?? (model.german ? "Bestätigen" : "Confirm")) { model.onConfirm(true) }
          .buttonStyle(PillButtonStyle(prominent: true))
          .transition(.blurReplace)
        Button(model.confirmLabels?.no ?? (model.german ? "Abbrechen" : "Cancel")) { model.onConfirm(false) }
          .buttonStyle(PillButtonStyle(prominent: false))
          .transition(.blurReplace)
      } else if !model.dot.fadesOut && model.dot != .error {
        Button {
          model.onStop()
        } label: {
          Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon)
        }
        .buttonStyle(PillButtonStyle(prominent: false))
        .transition(.blurReplace)
      }
    }
    .padding(.leading, 14)
    .padding(.trailing, 6)
    .frame(height: 40)
    .background(Capsule().fill(Color.black.opacity(0.82)))
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
    .clipShape(Capsule())
    .fixedSize()
    // One spring drives the width, the text swap and the buttons together.
    .animation(.spring(duration: 0.45, bounce: 0.18), value: line)
    .animation(.spring(duration: 0.45, bounce: 0.18), value: model.dot)
    .animation(.spring(duration: 0.45, bounce: 0.18), value: model.confirmPrompt != nil)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .padding(.top, 4)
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

/// Status dot that breathes in place (opacity and a slight scale), never moves.
private struct PulsingDot: View {
  let color: Color
  let pulsing: Bool

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: 9, height: 9)
      .shadow(color: color.opacity(0.8), radius: 4)
      .phaseAnimator([false, true]) { dot, phase in
        dot
          .opacity(pulsing && !phase ? 0.45 : 1)
          .scaleEffect(pulsing && !phase ? 0.82 : 1)
      } animation: { _ in .easeInOut(duration: 0.8) }
      .animation(.easeInOut(duration: 0.3), value: color)
  }
}

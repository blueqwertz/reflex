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
  /// An answer to read (`show` step): the pill grows into a card with the text.
  public var answer: String?
  public var onCloseAnswer: @MainActor () -> Void = {}
  public var showMindBadge = true
  public var german = true

  public var onStop: @MainActor () -> Void = {}
  public var onConfirm: @MainActor (Bool) -> Void = { _ in }

  public init() {}

  var dot: StatusDot { confirmPrompt == nil ? StatusDot(status) : .waiting }

  /// The pill's text: the confirmation prompt, else the status line with the changing thinking
  /// word in place of the activity.
  var line: String {
    if let confirmPrompt { return confirmPrompt.components(separatedBy: "\n").first ?? confirmPrompt }
    guard let word = thinkingWord else { return status.line }
    return status.target.map { "\(word) · \($0)" } ?? word
  }

  /// The rest of a multi-line prompt (the shell command to confirm).
  var confirmDetail: String? {
    guard let confirmPrompt, let cut = confirmPrompt.firstIndex(of: "\n") else { return nil }
    let rest = confirmPrompt[confirmPrompt.index(after: cut)...].trimmingCharacters(in: .whitespacesAndNewlines)
    return rest.isEmpty ? nil : rest
  }

  private func updateThinking() {
    let phase: AgentPhase? = [.planning, .repairing, .composing, .lookingUp].contains(status.phase) ? status.phase : nil
    guard phase != thinkingPhase else { return }
    thinkingPhase = phase
    thinkingTask?.cancel()
    thinkingTask = nil
    thinkingWord = nil
    guard let phase else { return }
    let words = ThinkingWords.list(phase: phase, german: german)
    thinkingWord = words.first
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
  static func list(phase: AgentPhase, german: Bool) -> [String] {
    if phase == .composing {
      return german ? ["Verfasse…", "Formuliere…", "Schreibe…", "Feile am Text…"]
        : ["Writing…", "Composing…", "Drafting…", "Refining the wording…"]
    }
    if phase == .lookingUp {
      return german ? ["Schlage nach…", "Ermittle…", "Prüfe Angaben…"]
        : ["Looking up…", "Finding…", "Checking details…"]
    }
    return switch (phase == .repairing, german) {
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
    host.sizingOptions = []
    host.autoresizingMask = [.width, .height]
    host.frame = NSRect(origin: .zero, size: Self.size)
    contentView = host
  }

  /// Wide enough for the longest pill (confirmation prompt with two buttons), tall enough for
  /// the shadow.
  static let size = NSSize(width: 680, height: 52)
  /// While an answer card is shown: room for the card's text.
  static let expandedSize = NSSize(width: 680, height: 460)

  /// Answers and detailed confirmations need room below the compact pill.
  public var expanded = false {
    didSet { if expanded != oldValue { reposition() } }
  }

  public override var canBecomeKey: Bool { false }
  public override var canBecomeMain: Bool { false }

  /// Keep the pill centered at the top of the screen with the mouse (the active screen).
  public func reposition() {
    let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    guard let screen else { return }
    let visible = screen.visibleFrame
    let preferred = expanded ? Self.expandedSize : Self.size
    let size = NSSize(width: min(preferred.width, visible.width - 8), height: min(preferred.height, visible.height - 8))
    let frame = NSRect(
      x: (visible.midX - size.width / 2).rounded(), y: visible.maxY - size.height - 4,
      width: size.width, height: size.height)
    if frame != self.frame { setFrame(frame, display: true) }
  }
}

struct StatusPillView: View {
  @Bindable var model: StatusPillModel
  /// Measured height of the command confirmation's text.
  @State private var commandHeight: CGFloat = 0

  /// Text shown in the pill; a change animates the text and the pill's width.
  private var line: String { model.line }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let detail = model.confirmDetail {
        commandConfirmation(detail)
          .transition(.opacity.combined(with: .move(edge: .top)))
      } else {
        header
      }
      if let answer = model.answer {
        AnswerCard(text: answer, german: model.german, close: model.onCloseAnswer)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.82)))
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    // One spring drives the width, the text swap, the buttons and the card together.
    .animation(.spring(duration: 0.45, bounce: 0.18), value: line)
    .animation(.spring(duration: 0.45, bounce: 0.18), value: model.dot)
    .animation(.spring(duration: 0.45, bounce: 0.18), value: model.confirmPrompt != nil)
    .animation(.spring(duration: 0.5, bounce: 0.15), value: model.answer)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .padding(.top, 4)
  }

  private func commandConfirmation(_ command: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      // The text's own height, capped: ViewThatFits measured the unwrapped text and picked a
      // layout that filled the whole expanded window, with the prompt floating in its middle.
      ScrollView {
        commandText(command)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { commandHeight = $0 }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(max(commandHeight, 20), 340), alignment: .top)
      HStack(spacing: 6) {
        Spacer()
        confirmationButtons
      }
    }
    .padding(14)
    .frame(maxWidth: 560)
    .padding(.horizontal, 4)
  }

  private func commandText(_ command: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        PulsingDot(color: color(model.dot), pulsing: false)
        Text(line)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(.white)
      }
      Text(command)
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(.white.opacity(0.9))
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
  }

  private var confirmationButtons: some View {
    Group {
      Button(model.confirmLabels?.yes ?? (model.german ? "Bestätigen" : "Confirm")) { model.onConfirm(true) }
        .buttonStyle(PillButtonStyle(prominent: true))
        .transition(.blurReplace)
      Button(model.confirmLabels?.no ?? (model.german ? "Abbrechen" : "Cancel")) { model.onConfirm(false) }
        .buttonStyle(PillButtonStyle(prominent: false))
        .transition(.blurReplace)
    }
  }

  /// The one-line pill: dot, status text, badge and buttons. A height-40 rounded rectangle with
  /// radius 20 is a capsule, so the same shape grows into the answer card.
  private var header: some View {
    HStack(spacing: 10) {
      PulsingDot(color: color(model.dot), pulsing: model.dot == .acting || model.dot == .thinking || model.dot == .composing)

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
          .foregroundStyle(model.dot == .composing ? Color.cyan : Color.white.opacity(0.55))
          .contentTransition(.numericText())
          .animation(.smooth, value: mind)
          .help(mind == .system2 ? "System 2 · " + model.status.activity : "System 1 (Sehen und Handeln)")
          .transition(.blurReplace)
      }

      if model.confirmPrompt != nil {
        confirmationButtons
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
    .fixedSize(horizontal: true, vertical: false)
  }

  private func color(_ dot: StatusDot) -> Color {
    switch dot {
    case .acting: .orange
    case .composing: .cyan
    case .thinking: .purple
    case .waiting: .yellow
    case .error: .red
    case .done: .green
    case .idle: .gray
    }
  }
}

/// The answer of a `show` step under the pill's line: scrolls when long, can be copied.
private struct AnswerCard: View {
  let text: String
  let german: Bool
  let close: @MainActor () -> Void
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ScrollView(.vertical) {
        Text(text)
          .font(.system(size: 13))
          .foregroundStyle(.white.opacity(0.92))
          .lineSpacing(3)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: 340)
      .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 6) {
        Spacer()
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
          copied = true
        } label: {
          Label(copied ? (german ? "Kopiert" : "Copied") : (german ? "Kopieren" : "Copy"),
                systemImage: copied ? "checkmark" : "doc.on.doc")
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PillButtonStyle(prominent: false))
        Button(german ? "Schließen" : "Close") { close() }
          .buttonStyle(PillButtonStyle(prominent: true))
      }
    }
    .padding(.horizontal, 14)
    .padding(.bottom, 10)
    .frame(width: 520, alignment: .leading)
    .animation(.smooth(duration: 0.25), value: copied)
  }
}

private struct PillButtonStyle: ButtonStyle {
  let prominent: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold))
      .lineLimit(1)
      // Never wrap ("Weiter versuchen", "Stop" with its icon): the pill grows instead.
      .fixedSize()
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

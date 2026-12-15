import AppKit
import ReflexCore
import SwiftUI

/// What the command panel shows. The live transcript is split into the committed part and the
/// provisional tail, like the Claude app: the tail is redrawn every ~0.3 s, the committed part
/// only grows.
@MainActor
@Observable
public final class CommandPanelModel {
  public var text = ""
  public var provisional = ""
  public var isListening = false
  /// A fast model is fixing misheard words; the transcript stays drawn so the change animates.
  public var isRefining = false
  /// Status line while a task runs and the panel is open (alternative to the pill, §7).
  public var status: String?
  /// Set by the panel when it is shown, so the text field takes focus.
  var focusToken = 0

  /// A direct answer below the input (questions that need no action on the Mac).
  public var answer: PanelAnswer?
  /// Text revealed so far: the stream is typed out smoothly instead of jumping in by chunks.
  public private(set) var shownCount = 0
  private var revealTask: Task<Void, Never>?
  private var lastSubmit: (text: String, at: Date)?

  public var onSubmit: @MainActor (String) -> Void = { _ in }
  public var onCancel: @MainActor () -> Void = {}
  /// The panel lost keyboard focus (a click elsewhere): it hides like Spotlight, the text stays.
  public var onFocusLost: @MainActor () -> Void = {}

  public init() {}

  /// The input no longer matches the answered question: the answer dims until the next submit.
  var answerIsStale: Bool {
    guard let answer else { return false }
    return text.trimmingCharacters(in: .whitespacesAndNewlines) != answer.question
  }

  var shownAnswer: String {
    guard let answer else { return "" }
    return String(answer.text.prefix(shownCount))
  }

  // MARK: Direct answers

  public func beginAnswer(question: String) {
    revealTask?.cancel()
    shownCount = 0
    answer = PanelAnswer(question: question)
  }

  public func receiveAnswer(_ piece: String) {
    guard answer != nil else { return }
    if answer?.phase == .thinking { answer?.phase = .streaming }
    answer?.text += piece
    reveal()
  }

  public func finishAnswer() {
    guard answer != nil else { return }
    answer?.phase = .done
    reveal()
  }

  public func failAnswer(_ message: String) {
    guard answer != nil else { return }
    answer?.phase = .failed(message)
  }

  public func clearAnswer() {
    revealTask?.cancel()
    revealTask = nil
    answer = nil
    shownCount = 0
  }

  /// Types the received text out at ~60 steps a second; a larger backlog reveals faster, so the
  /// text never lags far behind the stream.
  private func reveal() {
    guard revealTask == nil else { return }
    revealTask = Task { [weak self] in
      while let self, !Task.isCancelled {
        let total = self.answer?.text.count ?? 0
        let backlog = total - self.shownCount
        guard backlog > 0 else { break }
        self.shownCount += max(1, backlog / 12)
        try? await Task.sleep(for: .milliseconds(16))
      }
      self?.revealTask = nil
    }
  }

  /// Append committed speech to the typed text.
  public func appendCommitted(_ segment: String) {
    let trimmed = segment.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return }
    if text.isEmpty || text.hasSuffix(" ") {
      text += trimmed
    } else {
      text += " " + trimmed
    }
    provisional = ""
  }

  public func clear() {
    text = ""
    provisional = ""
    isListening = false
    isRefining = false
    status = nil
    clearAnswer()
  }

  /// While dictating (and while the transcript is being cleaned) the panel draws the text itself,
  /// so new and changed words can animate; the text field underneath stays invisible.
  var showsTranscript: Bool { isListening || isRefining || !provisional.isEmpty }

  public func submit() {
    let request = (text + (provisional.isEmpty ? "" : " " + provisional))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !request.isEmpty else { return }
    // Return can arrive twice (field submit and a newline in the vertical field): one submit.
    if let last = lastSubmit, last.text == request, Date().timeIntervalSince(last.at) < 0.6 { return }
    // The same question while its answer still streams: nothing new to ask.
    if let answer, answer.question == request, answer.phase == .thinking || answer.phase == .streaming { return }
    lastSubmit = (request, Date())
    onSubmit(request)
  }
}

/// A direct answer in the command panel.
public struct PanelAnswer: Equatable, Sendable {
  public enum Phase: Equatable, Sendable { case thinking, streaming, done, failed(String) }
  public var question: String
  public var text = ""
  public var phase = Phase.thinking

  public init(question: String) {
    self.question = question
  }
}

/// Non-activating, borderless panel centered on the active screen, above full-screen apps and on
/// all Spaces (§7). It becomes key so the text field gets typing, but never activates Reflex, so
/// the app in front stays the frontmost app (that is the app the task usually targets).
public final class CommandPanel: NSPanel {
  /// The bar's size with one line of text.
  public static let size = NSSize(width: 640, height: 56)
  /// The bar grows downward with more lines up to this height, then the text scrolls.
  public static let maxHeight: CGFloat = 56 + 4 * 25
  /// The answer area below the input grows up to this height, then its text scrolls.
  public static let answerMaxHeight: CGFloat = 360
  /// Room around the bar for its shadow.
  static let margin: CGFloat = 24
  /// The window keeps this size; the bar is drawn at its top and only the bar grows, so the
  /// top edge, the icon and the first line never move. The transparent rest lets clicks through.
  static var windowSize: NSSize {
    NSSize(width: size.width + 2 * margin, height: maxHeight + answerMaxHeight + 2 * margin)
  }
  public let model: CommandPanelModel

  public init(model: CommandPanelModel) {
    self.model = model
    super.init(
      contentRect: NSRect(origin: .zero, size: Self.windowSize),
      styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
      backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isMovableByWindowBackground = true
    backgroundColor = .clear
    isOpaque = false
    // The bar draws its own shadow: a window shadow would follow the whole transparent window.
    hasShadow = false
    // Never in our own screenshots (§8.3).
    sharingType = .none
    let host = NSHostingView(rootView: CommandPanelView(model: model))
    host.sizingOptions = []
    host.frame = NSRect(origin: .zero, size: Self.windowSize)
    contentView = host
  }

  public override var canBecomeKey: Bool { true }

  /// Like Spotlight: clicking elsewhere hides the panel (not while dictating, where the hot key
  /// and not the focus decides).
  public override func resignKey() {
    super.resignKey()
    guard isVisible, !model.isListening else { return }
    model.onFocusLost()
  }
  public override var canBecomeMain: Bool { false }

  /// Escape closes the panel (and, while a task runs, stops it: the owner decides in onCancel).
  public override func cancelOperation(_ sender: Any?) {
    model.onCancel()
  }

  public func present() {
    let screen = NSScreen.main ?? NSScreen.screens.first
    if let frame = screen?.visibleFrame {
      // The bar's top edge where the one-line bar's top used to be; the window hangs below it.
      let barTop = frame.minY + frame.height * 0.62 + Self.size.height
      let origin = NSPoint(
        x: frame.midX - Self.windowSize.width / 2,
        y: barTop + Self.margin - Self.windowSize.height)
      setFrame(NSRect(origin: origin, size: Self.windowSize), display: false)
    }
    makeKeyAndOrderFront(nil)
    // Focus only once the panel is key: SwiftUI drops a focus change on a window that is not key
    // yet, so the field stayed unfocused when the panel opened from the hot key. Bump the SwiftUI
    // focus on the next turn and, as a fallback, make the underlying text field first responder.
    DispatchQueue.main.async { [weak self] in
      guard let self, self.isVisible else { return }
      self.model.focusToken += 1
      if let input = Self.firstTextInput(in: self.contentView), self.firstResponder !== input {
        self.makeFirstResponder(input)
      }
      // Reopened with text from before: all of it selected, so typing replaces it (Spotlight).
      // After SwiftUI's focus change, which puts the caret at the end.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
        guard let self, self.isVisible, !self.model.isListening else { return }
        if let text = self.firstResponder as? NSTextView {
          text.selectAll(nil)
        } else if let field = Self.firstTextInput(in: self.contentView) as? NSTextField {
          field.selectText(nil)
        }
      }
    }
  }

  /// The editable text view (vertical TextField) or text field behind the SwiftUI input.
  private static func firstTextInput(in view: NSView?) -> NSView? {
    guard let view else { return nil }
    if let text = view as? NSTextView, text.isEditable { return text }
    if let field = view as? NSTextField, field.isEditable { return field }
    for sub in view.subviews {
      if let found = firstTextInput(in: sub) { return found }
    }
    return nil
  }

  public func dismiss() {
    orderOut(nil)
  }
}

struct CommandPanelView: View {
  @Bindable var model: CommandPanelModel
  @FocusState private var focused: Bool
  /// Height of the text (field or live transcript), measured inside the scroll view.
  @State private var textHeight: CGFloat = Self.lineHeight

  private static let font = Font.system(size: 20)
  private static let lineHeight: CGFloat = 25
  private static let maxLines: CGFloat = 5
  private static let verticalPadding = (CommandPanel.size.height - lineHeight) / 2

  /// The visible text area: grows with the text up to `maxLines`, then the text scrolls.
  private var textAreaHeight: CGFloat {
    min(max(textHeight, Self.lineHeight), Self.lineHeight * Self.maxLines)
  }

  var body: some View {
    // The input on top; a direct answer opens below it, so the bar grows downward the same way
    // it grows with more lines of input.
    VStack(spacing: 0) {
      inputRow
      if let answer = model.answer {
        AnswerArea(answer: answer, shown: model.shownAnswer, stale: model.answerIsStale)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .frame(width: CommandPanel.size.width, alignment: .top)
    .clipShape(.rect(cornerRadius: 16))
    .glassEffect(.regular, in: .rect(cornerRadius: 16))
    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    .animation(.smooth(duration: 0.28), value: textAreaHeight)
    .animation(.smooth(duration: 0.35), value: model.answer == nil)
    .padding(CommandPanel.margin)
    .frame(width: CommandPanel.windowSize.width, height: CommandPanel.windowSize.height, alignment: .top)
    .onChange(of: model.focusToken) { focused = true }
  }

  private var inputRow: some View {
    // Top-aligned rows: a new line extends the bar downward while the icon, the first line and
    // the top edge stay where they are. Field and live transcript share one scroll view, so they
    // scroll together; it is anchored at the bottom, so the newest line stays in view.
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: model.isListening ? "waveform" : "sparkle")
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(model.isListening ? Color.orange : Color.secondary)
        .symbolEffect(.variableColor.iterative, isActive: model.isListening)
        .contentTransition(.symbolEffect(.replace))
        .frame(height: Self.lineHeight)
      ScrollView(.vertical) {
        ZStack(alignment: .topLeading) {
          // axis: .vertical keeps the field backed by a text view focused or not, and lets it
          // wrap; it grows to its full height and the scroll view clips it. While dictating its
          // text is invisible and the transcript draws the same words.
          TextField(
            "", text: $model.text,
            prompt: model.showsTranscript ? Text("") : Text("Was soll ich tun?"),
            axis: .vertical)
            .textFieldStyle(.plain)
            .font(Self.font)
            .foregroundStyle(model.showsTranscript ? Color.clear : Color.primary)
            .focused($focused)
            .onSubmit { model.submit() }
            .onChange(of: model.text) { _, text in
              // Return may arrive as a newline in a vertical field: treat it as submit.
              guard text.contains("\n") else { return }
              model.text = text.replacingOccurrences(of: "\n", with: "")
              model.submit()
            }
          if model.showsTranscript {
            LiveTranscript(committed: model.text, provisional: model.provisional, refining: model.isRefining)
              .font(Self.font)
              .allowsHitTesting(false)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
      }
      .defaultScrollAnchor(.bottom)
      .scrollIndicators(textHeight > Self.lineHeight * Self.maxLines ? .automatic : .never)
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: textAreaHeight, alignment: .top)
      if let status = model.status {
        Text(status)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .frame(maxWidth: 220, minHeight: Self.lineHeight, alignment: .trailing)
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, Self.verticalPadding)
    .frame(width: CommandPanel.size.width, height: textAreaHeight + 2 * Self.verticalPadding, alignment: .top)
  }
}

/// A direct answer below the input, set apart from it: a hairline, a slightly tinted ground, a
/// sparkles label and a smaller font. While the model searches, the label pulses; the text then
/// types itself out (`CommandPanelModel.reveal`) and the area grows with it up to
/// `CommandPanel.answerMaxHeight`, after which it scrolls and follows the newest line.
struct AnswerArea: View {
  let answer: PanelAnswer
  let shown: String
  let stale: Bool
  @State private var contentHeight: CGFloat = 0
  @State private var copied = false

  private static let headerHeight: CGFloat = 34

  private var busy: Bool { answer.phase == .thinking || answer.phase == .streaming }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Divider().opacity(0.6)
      header
      ScrollView(.vertical) {
        content
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 18)
          .padding(.bottom, 14)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
      }
      .defaultScrollAnchor(busy ? .bottom : .top)
      .scrollIndicators(.automatic)
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(contentHeight, CommandPanel.answerMaxHeight - Self.headerHeight))
      .animation(.smooth(duration: 0.25), value: contentHeight)
    }
    .background(Color.primary.opacity(0.035))
    .opacity(stale ? 0.45 : 1)
    .animation(.smooth(duration: 0.2), value: stale)
  }

  private var header: some View {
    HStack(spacing: 6) {
      Image(systemName: "sparkles")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
        .symbolEffect(.pulse, isActive: busy)
      Text(label)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .contentTransition(.opacity)
        .animation(.smooth, value: label)
      Spacer()
      if answer.phase == .done {
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(answer.text, forType: .string)
          copied = true
        } label: {
          Label(copied ? "Kopiert" : "Kopieren", systemImage: copied ? "checkmark" : "doc.on.doc")
            .font(.system(size: 11, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .transition(.opacity)
      }
    }
    .padding(.horizontal, 18)
    .frame(height: Self.headerHeight)
    .animation(.smooth, value: answer.phase == .done)
  }

  private var label: String {
    switch answer.phase {
    case .thinking: "Suche Antwort…"
    case .streaming, .done: "Antwort"
    case .failed: "Keine Antwort"
    }
  }

  @ViewBuilder private var content: some View {
    switch answer.phase {
    case .thinking:
      ThinkingLine()
    case .failed(let message):
      Text(message)
        .font(.system(size: 14))
        .foregroundStyle(.red.opacity(0.85))
        .textSelection(.enabled)
    case .streaming, .done:
      Text(Self.markdown(shown))
        .font(.system(size: 15))
        .lineSpacing(3)
        .foregroundStyle(.primary.opacity(0.9))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// Inline markdown (bold, italics, links, code) with list dashes drawn as bullets; block syntax
  /// the model was told not to use stays plain text.
  static func markdown(_ text: String) -> AttributedString {
    let bulleted = text
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line -> String in
        let trimmed = line.drop { $0 == " " }
        let indent = String(line.prefix(line.count - trimmed.count))
        for marker in ["- ", "* "] where trimmed.hasPrefix(marker) {
          return indent + "•  " + trimmed.dropFirst(2)
        }
        return String(line)
      }
      .joined(separator: "\n")
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: bulleted, options: options)) ?? AttributedString(bulleted)
  }
}

/// Three dots that breathe one after another while the answer is being looked up.
struct ThinkingLine: View {
  var body: some View {
    HStack(spacing: 5) {
      ForEach(0..<3, id: \.self) { i in
        Circle()
          .fill(Color.secondary)
          .frame(width: 6, height: 6)
          .phaseAnimator([0.25, 1.0]) { dot, phase in
            dot.opacity(phase)
          } animation: { _ in
            .easeInOut(duration: 0.55).delay(Double(i) * 0.18)
          }
      }
    }
    .frame(height: 20)
  }
}

/// The dictated text as it comes in: committed words in the primary color, the provisional tail
/// lighter. New and corrected words blur in instead of jumping (SwiftUI's interpolating content
/// transition); while a fast model cleans the transcript the text pulses softly.
struct LiveTranscript: View {
  let committed: String
  let provisional: String
  let refining: Bool

  var body: some View {
    (Text(committed)
      + Text(committed.isEmpty || provisional.isEmpty ? "" : " ")
      + Text(provisional).foregroundColor(.secondary))
      .contentTransition(.interpolate)
      .animation(.smooth(duration: 0.32), value: committed)
      .animation(.smooth(duration: 0.32), value: provisional)
      .phaseAnimator([false, true], trigger: refining) { content, phase in
        content.opacity(refining && phase ? 0.55 : 1)
      } animation: { _ in
        refining ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true) : .default
      }
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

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
  /// Status line while a task runs and the panel is open (alternative to the pill, §7).
  public var status: String?
  /// Set by the panel when it is shown, so the text field takes focus.
  var focusToken = 0

  public var onSubmit: @MainActor (String) -> Void = { _ in }
  public var onCancel: @MainActor () -> Void = {}

  public init() {}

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
    status = nil
  }

  public func submit() {
    let request = (text + (provisional.isEmpty ? "" : " " + provisional))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !request.isEmpty else { return }
    onSubmit(request)
  }
}

/// Non-activating, borderless panel centered on the active screen, above full-screen apps and on
/// all Spaces (§7). It becomes key so the text field gets typing, but never activates Reflex, so
/// the app in front stays the frontmost app (that is the app the task usually targets).
public final class CommandPanel: NSPanel {
  public static let size = NSSize(width: 640, height: 56)
  public let model: CommandPanelModel

  public init(model: CommandPanelModel) {
    self.model = model
    super.init(
      contentRect: NSRect(origin: .zero, size: Self.size),
      styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
      backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isMovableByWindowBackground = true
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    // Never in our own screenshots (§8.3).
    sharingType = .none
    let host = NSHostingView(rootView: CommandPanelView(model: model))
    host.sizingOptions = [.preferredContentSize]
    contentView = host
  }

  public override var canBecomeKey: Bool { true }
  public override var canBecomeMain: Bool { false }

  /// Escape closes the panel (and, while a task runs, stops it: the owner decides in onCancel).
  public override func cancelOperation(_ sender: Any?) {
    model.onCancel()
  }

  public func present() {
    let screen = NSScreen.main ?? NSScreen.screens.first
    if let frame = screen?.visibleFrame {
      let origin = NSPoint(
        x: frame.midX - Self.size.width / 2,
        y: frame.minY + frame.height * 0.62)
      setFrameOrigin(origin)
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

  var body: some View {
    // One row at a fixed height: a status line below the field grew the SwiftUI content to 70 pt
    // while the panel stayed 56 pt, which pushed the text off center. The status sits at the
    // trailing end of the row instead.
    HStack(spacing: 10) {
      Image(systemName: model.isListening ? "waveform" : "sparkle")
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(model.isListening ? Color.orange : Color.secondary)
        .symbolEffect(.variableColor.iterative, isActive: model.isListening)
      ZStack(alignment: .leading) {
        // axis: .vertical keeps the field backed by a text view focused or not. The single-line
        // field swaps its cell for a field editor on focus, which shifted the text a few points.
        // No placeholder while the live transcript is drawn over the empty field.
        TextField(
          "", text: $model.text,
          prompt: model.provisional.isEmpty && !model.isListening ? Text("Was soll ich tun?") : Text(""),
          axis: .vertical)
          .textFieldStyle(.plain)
          .font(.system(size: 20))
          .lineLimit(1)
          .focused($focused)
          .onSubmit { model.submit() }
          .onChange(of: model.text) { _, text in
            // Return may arrive as a newline in a vertical field: treat it as submit.
            guard text.contains("\n") else { return }
            model.text = text.replacingOccurrences(of: "\n", with: "")
            model.submit()
          }
        if !model.provisional.isEmpty {
          // The provisional tail, drawn after the committed text in a lighter tone.
          (Text(model.text.isEmpty ? "" : model.text + " ").foregroundColor(.clear)
            + Text(model.provisional).foregroundColor(.secondary))
            .font(.system(size: 20))
            .lineLimit(1)
            .allowsHitTesting(false)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let status = model.status {
        Text(status)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
          .frame(maxWidth: 220, alignment: .trailing)
      }
    }
    .padding(.horizontal, 18)
    .frame(width: CommandPanel.size.width, height: CommandPanel.size.height)
    .glassEffect(.regular, in: .rect(cornerRadius: 16))
    .onChange(of: model.focusToken) { focused = true }
  }
}

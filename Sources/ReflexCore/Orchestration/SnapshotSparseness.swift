import AIComputerDriverKit

/// Tells a snapshot with real content from one that only carries the window frame.
///
/// Seen in the wild: Spotify and other Chromium/CEF-embedded apps answer a snapshot with the
/// window and its four title-bar buttons (five elements) while the content tree stays unbuilt
/// until accessibility is requested. The driver does not flag that (`degradedReason` is nil), so
/// the host has to judge it.
public enum SnapshotSparseness: Equatable, Sendable {
  case adequate
  /// `contentElements` counts everything that is not window chrome.
  case sparse(contentElements: Int)

  /// Fewer content elements than this and the snapshot counts as sparse.
  static let minContentElements = 3

  /// Title-bar buttons, the only children a bare window has.
  static let chromeSubroles: Set<String> = [
    "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
  ]

  static func isChrome(_ element: DriverElement) -> Bool {
    if element.role == "AXWindow" { return true }
    return element.role == "AXButton" && chromeSubroles.contains(element.subrole ?? "")
  }

  public static func assess(_ snapshot: DriverSnapshotResult) -> SnapshotSparseness {
    // A truncated tree was clamped by the element bound, so it is full by definition.
    if snapshot.truncated { return .adequate }
    let content = snapshot.elements.filter { !isChrome($0) }.count
    return content < minContentElements ? .sparse(contentElements: content) : .adequate
  }
}

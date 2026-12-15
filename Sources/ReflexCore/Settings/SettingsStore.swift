import Foundation

/// Loads and saves `ReflexSettings` as pretty JSON. Default location:
/// `~/Library/Application Support/Reflex/settings.json` (on Linux: `~/.config/reflex/`).
public final class SettingsStore: Sendable {
  public let url: URL
  private let log = ReflexLog.logger("settings")

  public init(url: URL = SettingsStore.defaultURL) {
    self.url = url
  }

  public static var supportDirectory: URL {
    #if os(macOS)
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("Reflex", isDirectory: true)
    #else
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/reflex", isDirectory: true)
    #endif
  }

  public static var defaultURL: URL { supportDirectory.appendingPathComponent("settings.json") }

  /// The stored settings, or defaults when there is no file or it cannot be read.
  public func load() -> ReflexSettings {
    guard let data = try? Data(contentsOf: url) else { return ReflexSettings() }
    do {
      return try JSONDecoder().decode(ReflexSettings.self, from: data)
    } catch {
      log.error("settings.json unreadable, using defaults: \(String(describing: error))")
      return ReflexSettings()
    }
  }

  public func save(_ settings: ReflexSettings) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(settings).write(to: url, options: .atomic)
  }
}

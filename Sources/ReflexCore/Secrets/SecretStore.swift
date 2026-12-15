import Foundation

/// Names of the secrets Reflex needs. The raw value is the Keychain account and the
/// environment-variable fallback (for the smoke test and CI only).
public enum SecretKey: String, Sendable, CaseIterable {
  case anthropic = "ANTHROPIC_API_KEY"
  case typesafe = "TYPESAFE_API_KEY"
  /// Fast planner (Phase 7). Optional: without it the planner falls back to Claude.
  case cerebras = "CEREBRAS_API_KEY"
  /// Fast planner via OpenRouter (Phase 7, default). Optional like Cerebras.
  case openrouter = "OPENROUTER_API_KEY"
  case openai = "OPENAI_API_KEY"
  case google = "GEMINI_API_KEY"
  case groq = "GROQ_API_KEY"

  public var displayName: String {
    switch self {
    case .anthropic: "Anthropic (Claude)"
    case .typesafe: "TypeSafe (Jev)"
    case .cerebras: "Cerebras (schneller Planer, optional)"
    case .openrouter: "OpenRouter (schneller Planer, optional)"
    case .openai: "OpenAI"
    case .google: "Google (Gemini)"
    case .groq: "Groq"
    }
  }

  /// Keys the onboarding insists on. Besides Jev, at least one language-model provider must be
  /// connected (`ProviderCatalog`), whichever it is.
  public var isRequired: Bool { self == .typesafe }
  public static var required: [SecretKey] { allCases.filter(\.isRequired) }
}

/// API keys live in the Keychain only (§8.9). Never log a value.
public protocol SecretStore: Sendable {
  func secret(_ key: SecretKey) -> String?
  func setSecret(_ value: String, for key: SecretKey) throws
  func deleteSecret(_ key: SecretKey) throws
}

public struct SecretStoreError: Error, CustomStringConvertible, Sendable {
  public let description: String
  public init(_ description: String) { self.description = description }
}

/// Reads keys from the process environment. Read-only; used by `reflex-smoke` as a fallback.
public struct EnvironmentSecretStore: SecretStore {
  private let environment: [String: String]

  public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
    self.environment = environment
  }

  public func secret(_ key: SecretKey) -> String? {
    environment[key.rawValue].flatMap { $0.isEmpty ? nil : $0 }
  }

  public func setSecret(_ value: String, for key: SecretKey) throws {
    throw SecretStoreError("environment secrets are read-only")
  }

  public func deleteSecret(_ key: SecretKey) throws {
    throw SecretStoreError("environment secrets are read-only")
  }
}

/// First store that has the key wins; writes go to the first store.
public struct ChainedSecretStore: SecretStore {
  private let stores: [any SecretStore]

  public init(_ stores: [any SecretStore]) { self.stores = stores }

  public func secret(_ key: SecretKey) -> String? {
    for store in stores { if let value = store.secret(key) { return value } }
    return nil
  }

  public func setSecret(_ value: String, for key: SecretKey) throws {
    guard let first = stores.first else { throw SecretStoreError("no store") }
    try first.setSecret(value, for: key)
  }

  public func deleteSecret(_ key: SecretKey) throws {
    guard let first = stores.first else { throw SecretStoreError("no store") }
    try first.deleteSecret(key)
  }
}

/// In-memory store for tests.
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [SecretKey: String]

  public init(_ values: [SecretKey: String] = [:]) { self.values = values }

  public func secret(_ key: SecretKey) -> String? { lock.withLock { values[key] } }
  public func setSecret(_ value: String, for key: SecretKey) throws { lock.withLock { values[key] = value } }
  public func deleteSecret(_ key: SecretKey) throws { _ = lock.withLock { values.removeValue(forKey: key) } }
}

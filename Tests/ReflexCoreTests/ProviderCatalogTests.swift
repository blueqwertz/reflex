import Foundation
import Testing

@testable import ReflexCore

/// Phase 8: providers as data, model choices only from connected providers.
@Suite struct ProviderCatalogTests {
  struct Store: SecretStore {
    var keys: [SecretKey: String]
    func secret(_ key: SecretKey) -> String? { keys[key] }
    func setSecret(_ value: String, for key: SecretKey) throws {}
    func deleteSecret(_ key: SecretKey) throws {}
  }

  @Test func everySecretKeyBelongsToOneProvider() {
    let keys = ProviderCatalog.all.map(\.secretKey)
    #expect(Set(keys) == Set(SecretKey.allCases))
    #expect(keys.count == Set(keys).count)
    #expect(ProviderCatalog.all.filter { !$0.isLLM }.map(\.id) == ["typesafe"])
  }

  @Test func connectedFollowsStoredKeys() {
    let store = Store(keys: [.openrouter: "k", .typesafe: "j"])
    #expect(ProviderCatalog.connected(store) == ["openrouter", "typesafe"])
  }

  @Test func choicesOnlyFromConnectedProviders() {
    var settings = ReflexSettings()
    settings.knownModels = ["openrouter": ["x/y"], "anthropic": ["claude-z"]]
    let choices = settings.choices(for: "planner", current: nil, connected: ["openrouter"])
    #expect(!choices.isEmpty)
    #expect(choices.allSatisfy { $0.provider == "openrouter" })
    #expect(choices.contains(ModelChoice(provider: "openrouter", modelId: "x/y")))
    #expect(choices.count == Set(choices).count)
  }

  @Test func currentModelIsAlwaysOffered() {
    let current = ModelSettings(provider: "groq", modelId: "m", endpoint: "e", parameters: [:])
    let choices = ReflexSettings().choices(for: "reasoning", current: current, connected: [])
    #expect(choices == [ModelChoice(provider: "groq", modelId: "m")])
  }

  @Test func templateUsesCatalogEndpointAndRoleParameters() throws {
    let planner = try #require(ProviderCatalog.template(provider: "anthropic", modelId: "m", role: "planner"))
    #expect(planner.endpoint == "https://api.anthropic.com/v1/messages")
    #expect(planner.parameters["effort"] == "low")
    #expect(ProviderCatalog.template(provider: "nope", modelId: "m", role: "planner") == nil)
  }
}

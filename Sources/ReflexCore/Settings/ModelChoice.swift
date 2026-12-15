import Foundation

/// A `provider:modelId` entry of `offeredModels`, as the settings window lists it.
public struct ModelChoice: Sendable, Equatable, Hashable, CustomStringConvertible {
  public var provider: String
  public var modelId: String

  public init(provider: String, modelId: String) {
    self.provider = provider
    self.modelId = modelId
  }

  /// Parses `provider:modelId`; the model id may contain further colons.
  public init?(_ raw: String) {
    guard let colon = raw.firstIndex(of: ":") else { return nil }
    let provider = raw[..<colon].trimmingCharacters(in: .whitespaces)
    let model = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    guard !provider.isEmpty, !model.isEmpty else { return nil }
    self.init(provider: provider, modelId: model)
  }

  public init(_ settings: ModelSettings) {
    self.init(provider: settings.provider, modelId: settings.modelId)
  }

  public var description: String { "\(provider):\(modelId)" }
}

extension ModelSettings {
  /// Switches to another model. Same provider: endpoint and parameters stay. Other provider:
  /// they come from `template` when it is of that provider, else they are cleared.
  public func switching(to choice: ModelChoice, template: ModelSettings? = nil) -> ModelSettings {
    if choice.provider == provider {
      var copy = self
      copy.modelId = choice.modelId
      return copy
    }
    if let template, template.provider == choice.provider {
      var copy = template
      copy.modelId = choice.modelId
      return copy
    }
    return ModelSettings(provider: choice.provider, modelId: choice.modelId)
  }
}

extension ReflexSettings {
  /// The offered choices for a role key (`speech`, `decision`, `reasoning`), plus the current one
  /// if it is not offered (a model id typed in by hand).
  public func choices(for role: String, current: ModelSettings?) -> [ModelChoice] {
    var list = (offeredModels[role] ?? []).compactMap(ModelChoice.init)
    if let current, !list.contains(ModelChoice(current)) { list.append(ModelChoice(current)) }
    return list
  }
}

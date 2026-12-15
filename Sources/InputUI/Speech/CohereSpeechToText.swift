import FluidAudio
import Foundation
import ReflexCore

/// Cohere Transcribe 2.0 Nano on Core ML via FluidAudio (VOICE.md): local, German, `clean` mode
/// for commands. Model files land in `~/Library/Application Support/FluidAudio/Models/<repo>`,
/// the same place `fluidaudiocli cohere-transcribe` uses, so a model fetched by the CLI is reused.
///
/// Settings (`settings.speech`): `modelId` is the FluidAudio model name (`2.0-nano`, `2.0`,
/// `03-2026`); `parameters["modelDir"]` overrides the directory (for offline setups).
public actor CohereSpeechToText: SpeechToText {
  public nonisolated let descriptor: ModelDescriptor
  public nonisolated let capabilities: SpeechCapabilities

  private let model: CohereAsrConfig.Model
  private let modelDirOverride: URL?
  private let pipeline = CoherePipeline()
  private var models: CoherePipeline.LoadedModels?
  private var loading: Task<CoherePipeline.LoadedModels, any Error>?
  private let log = ReflexLog.logger("speech")

  public enum Failure: Error, CustomStringConvertible {
    case unknownModel(String)
    case incompleteModelDirectory(String)

    public var description: String {
      switch self {
      case .unknownModel(let id): "unknown Cohere model '\(id)' (expected one of \(CohereAsrConfig.Model.allCases.map(\.rawValue)))"
      case .incompleteModelDirectory(let path): "Cohere model directory incomplete: \(path)"
      }
    }
  }

  public init(settings: ModelSettings) throws {
    guard let model = CohereAsrConfig.Model(rawValue: settings.modelId) else {
      throw Failure.unknownModel(settings.modelId)
    }
    self.model = model
    modelDirOverride = settings.parameters["modelDir"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    descriptor = ModelDescriptor(role: .speech, provider: settings.provider, modelId: settings.modelId)
    capabilities = SpeechCapabilities(
      languages: CohereAsrConfig.Language.allCases.map(\.rawValue),
      detectsLanguage: model != .transcribeMarch2026,
      wordTimestamps: true,
      typicalLatency: 0.15,
      runsLocally: true)
  }

  public func prepare(progress: (@Sendable (Double) -> Void)?) async throws {
    _ = try await loadedModels(progress: progress)
  }

  public func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> Transcript {
    let models = try await loadedModels(progress: nil)
    let started = ContinuousClock.now
    let language = options.language.flatMap { CohereAsrConfig.Language(rawValue: $0.lowercased()) }
    let result = try await pipeline.transcribe(
      audio: samples, models: models,
      language: language,
      transcriptMode: options.mode == .clean ? .clean : .verbatim)
    let words: [ReflexCore.WordTiming]? = result.wordTimings?.map { (w: FluidAudio.WordTiming) in
      ReflexCore.WordTiming(text: w.word, start: w.startTime, end: w.endTime)
    }
    return Transcript(
      text: result.text, words: words, language: language?.rawValue, elapsed: ContinuousClock.now - started)
  }

  private func loadedModels(progress: (@Sendable (Double) -> Void)?) async throws -> CoherePipeline.LoadedModels {
    if let models { return models }
    if let loading { return try await loading.value }
    let model = self.model
    let override = modelDirOverride
    let log = self.log
    let task = Task<CoherePipeline.LoadedModels, any Error> {
      let dir = try await Self.modelDirectory(model: model, override: override, progress: progress)
      log.info("loading Cohere \(model.rawValue) from \(dir.path)")
      return try await CoherePipeline.loadModels(
        encoderDir: dir, decoderDir: dir, vocabDir: dir, model: model, wordTimestamps: true)
    }
    loading = task
    do {
      let loaded = try await task.value
      models = loaded
      loading = nil
      return loaded
    } catch {
      loading = nil
      throw error
    }
  }

  private static func modelDirectory(
    model: CohereAsrConfig.Model, override: URL?, progress: (@Sendable (Double) -> Void)?
  ) async throws -> URL {
    if let override { return override }
    let appSupport = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let base = appSupport.appendingPathComponent("FluidAudio/Models")
    let target = base.appendingPathComponent(model.repo.folderName)
    let vocab = target.appendingPathComponent(ModelNames.CohereTranscribe.vocab)
    if !FileManager.default.fileExists(atPath: vocab.path) {
      // ModelHub appends repo.folderName itself.
      try await ModelHub.download(
        model.repo, to: base,
        progressHandler: { p in progress?(p.fractionCompleted) })
    }
    guard FileManager.default.fileExists(atPath: vocab.path) else {
      throw Failure.incompleteModelDirectory(target.path)
    }
    return target
  }
}

import Foundation
import ReflexCore

/// System 1 on TypeSafe's Jev (`POST /v1/systemone`) behind `DecisionModel` (§5, §11).
///
/// One request carries all questions of a step. Images go base64 in the JSON body, or as
/// multipart parts (`parameters["imageTransport"] = "multipart"`, or automatically above
/// `multipartAbove` bytes). Every image ref is mentioned in the state or an instruction, as the
/// API requires. Image and box requests send `TypeSafe-Danger-Zone-Images: true`.
///
/// Settings (`settings.decision`): `modelId` (e.g. `jev-latest`), `endpoint`,
/// `parameters`: `timeoutSeconds` (10), `retries` (1), `imageTransport` (`base64`|`multipart`),
/// `longContext` (`true` adds `TypeSafe-Danger-Zone-Long-Context`).
public struct JevDecisionModel: DecisionModel {
  public let descriptor: ModelDescriptor
  public let capabilities = DecisionCapabilities(
    questionKinds: ["choice", "score", "yesNo", "box"], maxChoiceOptions: 255, maxScoreLevels: 10,
    supportsImages: true, imageSideRange: 280...1568)

  /// Documented limits (openapi.json): total pixels per image, bytes per image and request.
  static let pixelRange = 78_400...2_458_624
  static let maxImageBytes = 16 * 1024 * 1024
  static let maxRequestBytes = 32 * 1024 * 1024
  static let multipartAbove = 4 * 1024 * 1024

  private let endpoint: URL
  private let apiKey: String
  private let transport: any HTTPTransport
  private let timeout: TimeInterval
  private let retries: Int
  private let forceMultipart: Bool
  private let longContext: Bool
  private let sleep: @Sendable (Double) async throws -> Void
  private let log = ReflexLog.logger("jev")

  public init(
    settings: ModelSettings, apiKey: String?, transport: any HTTPTransport = URLSessionTransport(),
    sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
  ) throws {
    guard let apiKey, !apiKey.isEmpty else { throw ProviderError.missingAPIKey(SecretKey.typesafe.displayName) }
    guard let raw = settings.endpoint, let endpoint = URL(string: raw) else {
      throw ProviderError.misconfigured("decision endpoint missing")
    }
    self.endpoint = endpoint
    self.apiKey = apiKey
    self.transport = transport
    self.sleep = sleep
    timeout = settings.doubleParameter("timeoutSeconds") ?? 10
    retries = settings.intParameter("retries") ?? 1
    forceMultipart = settings.parameter("imageTransport") == "multipart"
    longContext = settings.parameter("longContext") == "true"
    descriptor = ModelDescriptor(role: .decision, provider: settings.provider, modelId: settings.modelId)
  }

  public func decide(_ request: DecisionRequest) async throws -> DecisionResult {
    let http = try makeHTTPRequest(request)
    let started = ContinuousClock.now
    let response = try await withRetries(retries, sleep: sleep) {
      let response: HTTPResponse
      do {
        response = try await transport.send(http)
      } catch let error as ProviderError {
        throw error
      } catch {
        throw ProviderError.transport(error.localizedDescription)
      }
      if let error = ProviderError.from(response) { throw error }
      return response
    }
    let latency = ContinuousClock.now - started
    let result = try Self.decodeResult(response.body, latency: latency)
    let missing = request.questions.map(\.id).filter { result.answers[$0] == nil }
    if !missing.isEmpty { throw ProviderError.badResponse("no answer for \(missing.joined(separator: ", "))") }
    return result
  }

  // MARK: Encoding (internal for tests)

  func makeHTTPRequest(_ request: DecisionRequest) throws -> HTTPRequest {
    try validate(request)
    let images = request.images
    let totalImageBytes = images.reduce(0) { $0 + $1.data.count }
    let multipart = !images.isEmpty && (forceMultipart || totalImageBytes > Self.multipartAbove)
    let wire = Self.wireRequest(request, model: descriptor.modelId, multipart: multipart)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let json = try encoder.encode(wire)

    var headers = ["Authorization": "Bearer \(apiKey)", "Accept": "application/json"]
    let hasBox = request.questions.contains { if case .box = $0.kind { true } else { false } }
    if !images.isEmpty || hasBox { headers["TypeSafe-Danger-Zone-Images"] = "true" }
    if longContext { headers["TypeSafe-Danger-Zone-Long-Context"] = "true" }

    let body: Data
    if multipart {
      var form = MultipartForm()
      form.append(name: "request", contentType: "application/json", data: json)
      for image in images {
        form.append(
          name: Self.partName(image), filename: "\(Self.partName(image)).\(image.format == .png ? "png" : "jpg")",
          contentType: image.mediaType, data: image.data)
      }
      body = form.finish()
      headers["Content-Type"] = form.contentType
    } else {
      body = json
      headers["Content-Type"] = "application/json"
    }
    guard body.count <= Self.maxRequestBytes else { throw ProviderError.invalidRequest("request exceeds 32 MiB") }
    return HTTPRequest(url: endpoint, headers: headers, body: body, timeout: timeout)
  }

  static func partName(_ image: ImageAsset) -> String {
    "image-" + image.ref.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
  }

  static func wireRequest(_ request: DecisionRequest, model: String, multipart: Bool) -> JevWireRequest {
    var state = request.state
    var questions: [String: JevWireQuestion] = [:]
    var texts = [state]
    for q in request.questions {
      var instructions = q.instructions
      switch q.kind {
      case .yesNo(let t, let f):
        questions[q.id] = .noul(instructions: instructions, whenTrue: t, whenFalse: f)
        texts += [instructions, t ?? "", f ?? ""]
      case .choice(let options):
        questions[q.id] = .choice(instructions: instructions, criteria: options.map { ($0.label, $0.description) })
        texts += [instructions] + options.map { $0.label + " " + ($0.description ?? "") }
      case .score(let levels):
        questions[q.id] = .score(instructions: instructions, criteria: levels)
        texts += [instructions] + levels
      case .box(let ref):
        // The box question has no criteria: the image is named in its instructions.
        if !instructions.contains(ref) { instructions += " (Bild: \(ref))" }
        questions[q.id] = .box(instructions: instructions)
        texts.append(instructions)
      }
    }
    // Every asset must be referenced somewhere, as plain text.
    let unreferenced = request.images.filter { image in !texts.contains { $0.contains(image.ref) } }
    if !unreferenced.isEmpty {
      state += "\n\nBilder: " + unreferenced.map(\.ref).joined(separator: ", ")
    }
    var assets: [String: JevWireAsset]?
    if !request.images.isEmpty {
      assets = Dictionary(
        request.images.map { image in
          (
            image.ref,
            JevWireAsset(
              format: image.format == .png ? "png" : "jpeg",
              dataBase64: multipart ? nil : image.data.base64EncodedString(),
              part: multipart ? partName(image) : nil)
          )
        }, uniquingKeysWith: { a, _ in a })
    }
    return JevWireRequest(model: model, state: state, questions: questions, assets: assets)
  }

  func validate(_ request: DecisionRequest) throws {
    guard !request.questions.isEmpty else { throw ProviderError.invalidRequest("no questions") }
    let ids = request.questions.map(\.id)
    guard Set(ids).count == ids.count else { throw ProviderError.invalidRequest("duplicate question ids") }
    let refs = Set(request.images.map(\.ref))
    guard refs.count == request.images.count else { throw ProviderError.invalidRequest("duplicate image refs") }
    for q in request.questions {
      switch q.kind {
      case .choice(let options):
        guard (1...capabilities.maxChoiceOptions).contains(options.count) else {
          throw ProviderError.invalidRequest("\(q.id): \(options.count) options (1–255 allowed)")
        }
        guard Set(options.map(\.label)).count == options.count else {
          throw ProviderError.invalidRequest("\(q.id): duplicate option labels")
        }
      case .score(let levels):
        guard (1...capabilities.maxScoreLevels).contains(levels.count) else {
          throw ProviderError.invalidRequest("\(q.id): \(levels.count) score levels (1–10 allowed)")
        }
      case .box(let ref):
        guard refs.contains(ref) else { throw ProviderError.invalidRequest("\(q.id): image \(ref) not attached") }
      case .yesNo: break
      }
    }
    for image in request.images {
      guard capabilities.imageSideRange.contains(image.pixelWidth), capabilities.imageSideRange.contains(image.pixelHeight)
      else {
        throw ProviderError.invalidRequest("image \(image.ref) is \(image.pixelWidth)×\(image.pixelHeight) (sides 280–1568 px)")
      }
      guard Self.pixelRange.contains(image.pixelWidth * image.pixelHeight) else {
        throw ProviderError.invalidRequest("image \(image.ref) has too few or too many pixels")
      }
      guard image.data.count <= Self.maxImageBytes else { throw ProviderError.invalidRequest("image \(image.ref) exceeds 16 MiB") }
    }
  }

  static func decodeResult(_ body: Data, latency: Duration) throws -> DecisionResult {
    let wire: JevWireResponse
    do {
      wire = try JSONDecoder().decode(JevWireResponse.self, from: body)
    } catch {
      throw ProviderError.badResponse("cannot decode Jev response: \(error)")
    }
    return DecisionResult(
      answers: wire.answers.mapValues(\.answer),
      answeredBy: wire.model,
      usage: wire.usage.map { DecisionUsage(inputTokens: $0.inputTokens, outputTokens: $0.outputTokens) },
      latency: latency)
  }
}

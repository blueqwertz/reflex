// Live transcription loop: a port of `LiveSession` from simonw/cohere-transcribe-ui `server.py`
// (Apache-2.0, https://github.com/simonw/cohere-transcribe-ui), see THIRD_PARTY_NOTICES.md.
// Differences: the VAD is pluggable (Silero from FluidAudio in the app, the template's energy rule
// as fallback), parameters come from `LiveTranscriptionSettings`, partial passes are throttled to
// a share of wall time (Earshot `js/live.js`), and a forced commit without word timings cuts at
// the quietest point between 5 s and 2 s before the end (VOICE.md).
import Foundation

public enum LiveTranscriptEvent: Sendable, Equatable {
  /// Provisional text of the open utterance (replaces the previous partial). Empty = cleared.
  case partial(String)
  /// Committed text of one utterance.
  case final(String)
  /// The session has stopped and everything is committed.
  case finished
}

/// Feeds 16 kHz mono audio through a VAD into utterances and re-transcribes the open utterance
/// for partials; commits after silence, when it gets too long, or on stop.
///
/// Drive it either with `start()` + `events` (the app) or by calling `feed` and `step` directly
/// (tests): `step` processes what was fed so far and returns the events it produced.
public actor LiveTranscriber {
  public static let sampleRate = 16_000

  private let speech: any SpeechToText
  private let vad: any VoiceActivityDetector
  private let settings: LiveTranscriptionSettings
  private let language: String?
  private let mode: TranscriptionMode
  private let clock: @Sendable () -> ContinuousClock.Instant
  private let log = ReflexLog.logger("voice")

  private let frame: Int
  private let prerollFrames: Int

  private var pending: [Float] = []
  private var carry: [Float] = []
  private var total = 0
  private var preroll: [[Float]] = []
  private var segment: [[Float]]?
  private var segmentStart = 0
  private var silenceFrames = 0
  private var speechFrames = 0
  private var lastPartialLength = 0
  private var continuing = false
  private var stopping = false
  private var finished = false
  /// Seconds of partial transcription spent vs. seconds of audio, for the budget.
  private var lastPartialCost = 0.0

  private var driver: Task<Void, Never>?
  private var continuation: AsyncStream<LiveTranscriptEvent>.Continuation?

  public init(
    speech: any SpeechToText, vad: any VoiceActivityDetector, settings: LiveTranscriptionSettings,
    language: String?, mode: TranscriptionMode,
    clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) {
    self.speech = speech
    self.vad = vad
    self.settings = settings
    self.language = language
    self.mode = mode
    self.clock = clock
    self.frame = vad.frameSamples
    self.prerollFrames = max(1, Int((settings.preroll * Double(Self.sampleRate) / Double(vad.frameSamples)).rounded(.up)))
  }

  // MARK: Driving

  /// Starts the processing loop and returns the event stream. The stream ends after `.finished`.
  public func start() -> AsyncStream<LiveTranscriptEvent> {
    let (stream, continuation) = AsyncStream<LiveTranscriptEvent>.makeStream()
    self.continuation = continuation
    driver = Task { [weak self] in
      while let self, !Task.isCancelled {
        let events: [LiveTranscriptEvent]
        do {
          events = try await self.step()
        } catch {
          await self.fail(error)
          return
        }
        await self.emit(events)
        if await self.isFinished { return }
        if events.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
      }
    }
    return stream
  }

  /// Ends the session: the open utterance is committed at once (no waiting for silence).
  public func stop() {
    stopping = true
  }

  /// Abandons the session without committing.
  public func cancel() {
    driver?.cancel()
    continuation?.finish()
    finished = true
  }

  public var isFinished: Bool { finished }

  private func emit(_ events: [LiveTranscriptEvent]) {
    for event in events { continuation?.yield(event) }
    if events.contains(.finished) { continuation?.finish() }
  }

  private func fail(_ error: any Error) {
    log.error("live transcription failed: \(String(describing: error))")
    finished = true
    continuation?.yield(.finished)
    continuation?.finish()
  }

  public func feed(_ samples: [Float]) {
    pending.append(contentsOf: samples)
  }

  // MARK: The loop body (LiveSession.step)

  public func step() async throws -> [LiveTranscriptEvent] {
    guard !finished else { return [] }
    let data = carry + pending
    pending.removeAll(keepingCapacity: true)
    let n = data.count / frame
    var events: [LiveTranscriptEvent] = []
    for i in 0..<n {
      let f = Array(data[(i * frame)..<((i + 1) * frame)])
      let isSpeech = try await vad.isSpeech(f)
      let frameStart = total
      total += frame
      if segment == nil {
        if isSpeech {
          segment = preroll + [f]
          segmentStart = frameStart - frame * preroll.count
          preroll.removeAll()
          speechFrames = 1
          silenceFrames = 0
        } else {
          preroll.append(f)
          if preroll.count > prerollFrames { preroll.removeFirst(preroll.count - prerollFrames) }
        }
        continue
      }
      segment!.append(f)
      if isSpeech {
        speechFrames += 1
        silenceFrames = 0
      } else {
        silenceFrames += 1
        if Double(silenceFrames * frame) >= settings.endSilence * Double(Self.sampleRate) {
          events += try await endUtterance()
        }
      }
    }
    carry = Array(data[(n * frame)...])

    if stopping {
      if segment != nil { events += try await endUtterance() }
      finished = true
      events.append(.finished)
      return events
    }

    if let segment {
      let length = segment.count * frame
      if Double(length) >= settings.maxSegment * Double(Self.sampleRate) {
        events += try await forceCommit()
      } else if Double(length - lastPartialLength) >= partialInterval * Double(Self.sampleRate),
        Double(speechFrames * frame) >= settings.minSpeech * Double(Self.sampleRate)
      {
        let started = clock()
        let result = try await transcribe(segment.flatMap { $0 }, purpose: .partial)
        lastPartialCost = seconds(clock() - started)
        lastPartialLength = length
        events.append(.partial(fix(result.text.trimmingCharacters(in: .whitespacesAndNewlines))))
      }
    }
    return events
  }

  /// New audio needed before the next partial: `partialEvery`, stretched when partials are slow
  /// so they use at most `partialBudget` of the time (commits always take priority).
  private var partialInterval: Double {
    max(settings.partialEvery, lastPartialCost / max(settings.partialBudget, 0.05))
  }

  // MARK: Commits

  private func transcribe(_ audio: [Float], purpose: TranscriptionOptions.Purpose, timestamps: Bool = false) async throws -> Transcript {
    try await speech.transcribe(
      audio, options: TranscriptionOptions(language: language, mode: mode, wordTimestamps: timestamps, purpose: purpose))
  }

  private func fix(_ text: String) -> String {
    continuing ? Self.decapitalize(text) : text
  }

  /// Transcribes the whole utterance and emits it as final (LiveSession._commit).
  private func commit(_ audio: [Float]) async throws -> [LiveTranscriptEvent] {
    guard Double(speechFrames * frame) >= settings.minSpeech * Double(Self.sampleRate) else { return [] }
    let result = try await transcribe(audio, purpose: .final)
    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return [] }
    return [.final(fix(text))]
  }

  private func endUtterance() async throws -> [LiveTranscriptEvent] {
    // Trailing silence is kept: quiet words can be misread as silence by the VAD.
    let audio = (segment ?? []).flatMap { $0 }
    let events = try await commit(audio)
    segment = nil
    speechFrames = 0
    silenceFrames = 0
    lastPartialLength = 0
    continuing = false
    return events + [.partial("")]
  }

  /// The utterance got too long: commit all but the last `commitHoldback` seconds
  /// (LiveSession._force_commit).
  private func forceCommit() async throws -> [LiveTranscriptEvent] {
    let audio = (segment ?? []).flatMap { $0 }
    let sr = Double(Self.sampleRate)
    let result = try await transcribe(audio, purpose: .final, timestamps: true)
    let cutoff = Double(audio.count) / sr - settings.commitHoldback
    var events: [LiveTranscriptEvent] = []
    var cut: Int
    if let words = result.words, !words.isEmpty {
      let keep = words.filter { $0.end <= cutoff }
      if let last = keep.last {
        cut = Int(last.end * sr)
        var kept = keep
        kept[0].text = fix(kept[0].text)
        let text = Self.joinWords(kept.map(\.text))
        events.append(.final(text))
        continuing = !Self.endsSentence(text)
      } else {
        // Nothing recognisable: drop all but the holdback.
        cut = audio.count - Int(settings.commitHoldback * sr)
      }
    } else {
      // No word timings: cut at the quietest point between 5 s and 2 s before the end and commit
      // the head with its own transcription.
      cut = Self.quietestCut(audio, from: audio.count - Int(5 * sr), to: audio.count - Int(settings.commitHoldback * sr))
      let head = try await transcribe(Array(audio[..<cut]), purpose: .final)
      let text = fix(head.text.trimmingCharacters(in: .whitespacesAndNewlines))
      if !text.isEmpty {
        events.append(.final(text))
        continuing = !Self.endsSentence(text)
      }
    }
    cut = min(max(cut, 0), audio.count)
    let rest = Array(audio[cut...])
    segment = stride(from: 0, to: rest.count, by: frame).map { Array(rest[$0..<min($0 + frame, rest.count)]) }
    segmentStart += cut
    lastPartialLength = 0
    return events
  }

  // MARK: Helpers (pure, tested)

  /// Lowercase the first letter of text that continues an unfinished sentence (`decapitalize`).
  public static func decapitalize(_ text: String) -> String {
    guard let first = text.split(separator: " ", maxSplits: 1).first, first.count > 1 else { return text }
    let chars = Array(first)
    guard chars[0].isUppercase, chars[1].isLowercase, !first.hasPrefix("I'") else { return text }
    return chars[0].lowercased() + text.dropFirst()
  }

  /// Joins words with spaces, except between two CJK characters (`join_words`).
  public static func joinWords(_ words: [String]) -> String {
    var out = ""
    for word in words {
      if !out.isEmpty, !(isCJK(word.first) && isCJK(out.last)) { out += " " }
      out += word.trimmingCharacters(in: .whitespaces)
    }
    return out
  }

  static func isCJK(_ c: Character?) -> Bool {
    guard let scalar = c?.unicodeScalars.first?.value else { return false }
    return (0x3040...0x30FF).contains(scalar) || (0x3400...0x9FFF).contains(scalar)
  }

  static func endsSentence(_ text: String) -> Bool {
    guard let last = text.last else { return false }
    return ".!?。？！".contains(last)
  }

  /// Index of the start of the quietest 30 ms window in `audio[from..<to]`.
  static func quietestCut(_ audio: [Float], from: Int, to: Int) -> Int {
    let window = 480
    let lower = max(0, from)
    let upper = min(audio.count, to)
    guard upper - lower > window else { return max(0, min(upper, audio.count)) }
    var best = upper
    var bestEnergy = Float.infinity
    var i = lower
    while i + window <= upper {
      var e: Float = 0
      for s in audio[i..<(i + window)] { e += s * s }
      if e < bestEnergy {
        bestEnergy = e
        best = i + window / 2
      }
      i += window
    }
    return best
  }

  private func seconds(_ d: Duration) -> Double {
    Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
  }
}

/// The energy rule of the template (`LiveSession._is_speech`): 30 ms frames, speech when the RMS
/// exceeds max(0.006, 3 × the 10th percentile of the last 100 frames). Fallback when Silero is not
/// loaded, and the second VAD adapter (§11 rule 7).
public actor EnergyVoiceActivityDetector: VoiceActivityDetector {
  public nonisolated let frameSamples: Int
  private var recent: [Float] = []

  public init(frameSamples: Int = 480) {
    self.frameSamples = frameSamples
  }

  public func reset() {
    recent.removeAll()
  }

  public func isSpeech(_ frame: [Float]) -> Bool {
    var sum: Float = 0
    for s in frame { sum += s * s }
    let rms = frame.isEmpty ? 0 : (sum / Float(frame.count)).squareRoot()
    recent.append(rms)
    if recent.count > 100 { recent.removeFirst(recent.count - 100) }
    let sorted = recent.sorted()
    // numpy.percentile with linear interpolation.
    let position = 0.1 * Float(sorted.count - 1)
    let lowerIndex = Int(position.rounded(.down))
    let upperIndex = min(lowerIndex + 1, sorted.count - 1)
    let fraction = position - Float(lowerIndex)
    let noise = sorted[lowerIndex] + (sorted[upperIndex] - sorted[lowerIndex]) * fraction
    return rms > max(0.006, noise * 3)
  }
}

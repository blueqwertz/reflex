import Foundation
import Testing

@testable import ReflexCore

// The live loop with a fake speech model and a fake VAD: frames of 1.0 are speech, 0.0 silence.

private let sr = LiveTranscriber.sampleRate
private let frame = 480

private final class FakeVAD: VoiceActivityDetector, @unchecked Sendable {
  let frameSamples = frame
  func reset() async {}
  func isSpeech(_ frame: [Float]) async throws -> Bool { (frame.first ?? 0) > 0.5 }
}

private actor FakeSpeech: SpeechToText {
  struct Call: Sendable {
    let samples: Int
    let options: TranscriptionOptions
  }

  nonisolated let descriptor = ModelDescriptor(role: .speech, provider: "fake", modelId: "fake-1")
  nonisolated let capabilities = SpeechCapabilities(
    languages: [], detectsLanguage: false, wordTimestamps: true, typicalLatency: 0, runsLocally: true)

  private(set) var calls: [Call] = []
  private let respond: @Sendable ([Float], TranscriptionOptions) -> Transcript

  init(_ respond: @escaping @Sendable ([Float], TranscriptionOptions) -> Transcript) {
    self.respond = respond
  }

  func prepare(progress: (@Sendable (Double) -> Void)?) async throws {}

  func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> Transcript {
    calls.append(Call(samples: samples.count, options: options))
    return respond(samples, options)
  }
}

private func audio(speech seconds: Double) -> [Float] { Array(repeating: 1, count: Int(seconds * Double(sr))) }
private func audio(silence seconds: Double) -> [Float] { Array(repeating: 0, count: Int(seconds * Double(sr))) }

private func transcriber(
  _ speech: FakeSpeech, settings: LiveTranscriptionSettings = LiveTranscriptionSettings()
) -> LiveTranscriber {
  LiveTranscriber(speech: speech, vad: FakeVAD(), settings: settings, language: "de", mode: .clean)
}

/// Feeds `samples` in 100 ms chunks, stepping after each, and collects the events.
private func run(_ t: LiveTranscriber, _ samples: [Float], chunk: Int = 1600) async throws -> [LiveTranscriptEvent] {
  var events: [LiveTranscriptEvent] = []
  var i = 0
  while i < samples.count {
    await t.feed(Array(samples[i..<min(i + chunk, samples.count)]))
    events += try await t.step()
    i += chunk
  }
  return events
}

private func finals(_ events: [LiveTranscriptEvent]) -> [String] {
  events.compactMap { if case .final(let s) = $0 { s } else { nil } }
}

private func partials(_ events: [LiveTranscriptEvent]) -> [String] {
  events.compactMap { if case .partial(let s) = $0, !s.isEmpty { s } else { nil } }
}

@Suite struct LiveTranscriberTests {
  @Test func silenceProducesNothingAndStopFinishes() async throws {
    let speech = FakeSpeech { _, _ in Transcript(text: "nie") }
    let t = transcriber(speech)
    #expect(try await run(t, audio(silence: 3)).isEmpty)
    await t.stop()
    #expect(try await t.step() == [.finished])
    #expect(await speech.calls.isEmpty)
    #expect(await t.isFinished)
  }

  @Test func utteranceIsCommittedAfterOneSecondOfSilence() async throws {
    let speech = FakeSpeech { _, options in
      Transcript(text: options.purpose == .final ? "Öffne Notizen." : "Öffne")
    }
    let t = transcriber(speech)
    let events = try await run(t, audio(speech: 1.2) + audio(silence: 1.2))
    #expect(finals(events) == ["Öffne Notizen."])
    #expect(!partials(events).isEmpty)
    // The final clears the provisional line.
    let finalIndex = events.firstIndex(of: .final("Öffne Notizen."))!
    #expect(events[finalIndex + 1] == .partial(""))
    // The final pass saw preroll + speech + the silence up to the commit (≥ 1.2 s + 1.0 s).
    let finalCall = await speech.calls.last { $0.options.purpose == .final }!
    #expect(finalCall.samples >= Int(2.2 * Double(sr)))
    #expect(finalCall.options.language == "de")
    #expect(finalCall.options.mode == .clean)
  }

  @Test func prerollIsIncludedInTheSegment() async throws {
    let speech = FakeSpeech { _, _ in Transcript(text: "Ja") }
    let t = transcriber(speech)
    _ = try await run(t, audio(silence: 2) + audio(speech: 0.5) + audio(silence: 1.1))
    let finalCall = await speech.calls.last { $0.options.purpose == .final }!
    // 0.5 s preroll + 0.5 s speech + 1.0 s silence until the commit.
    #expect(abs(finalCall.samples - Int(2.0 * Double(sr))) <= frame * 2)
  }

  @Test func shortBlipIsNotCommitted() async throws {
    let speech = FakeSpeech { _, _ in Transcript(text: "äh") }
    let t = transcriber(speech)
    let events = try await run(t, audio(speech: 0.1) + audio(silence: 1.5))
    #expect(finals(events).isEmpty)
    #expect(await speech.calls.isEmpty)
  }

  @Test func partialsAreThrottledToPartialEvery() async throws {
    let speech = FakeSpeech { samples, _ in Transcript(text: "p\(samples.count)") }
    let t = transcriber(speech)
    _ = try await run(t, audio(speech: 3), chunk: 480)
    let partialCalls = await speech.calls.filter { $0.options.purpose == .partial }
    // 3 s of speech (+ preroll is empty here): one partial per ≥ 0.3 s of new audio.
    #expect(partialCalls.count >= 8 && partialCalls.count <= 10)
    for (a, b) in zip(partialCalls, partialCalls.dropFirst()) {
      #expect(b.samples - a.samples >= Int(0.3 * Double(sr)) - frame)
    }
  }

  @Test func stopCommitsTheOpenUtteranceAtOnce() async throws {
    let speech = FakeSpeech { _, options in Transcript(text: options.purpose == .final ? "Hallo Welt" : "Hallo") }
    let t = transcriber(speech)
    _ = try await run(t, audio(speech: 0.8))
    await t.stop()
    let events = try await t.step()
    #expect(events == [.final("Hallo Welt"), .partial(""), .finished])
    #expect(try await t.step().isEmpty)
  }

  @Test func longUtteranceIsForceCommittedAtWordBoundary() async throws {
    // Words every second: "Wort1" ... ; the forced commit keeps words ending ≤ length − 2 s.
    let speech = FakeSpeech { samples, options in
      let duration = Double(samples.count) / Double(sr)
      guard options.wordTimestamps else { return Transcript(text: "teil") }
      var words: [WordTiming] = []
      var t = 0.0
      var n = 1
      while t + 0.8 <= duration {
        words.append(WordTiming(text: n == 1 ? "Dann" : "wort\(n)", start: t, end: t + 0.8))
        t += 1
        n += 1
      }
      return Transcript(text: words.map(\.text).joined(separator: " "), words: words)
    }
    let settings = LiveTranscriptionSettings(maxSegment: 5, commitHoldback: 2)
    let t = transcriber(speech, settings: settings)
    let events = try await run(t, audio(speech: 5.2))
    let committed = finals(events)
    #expect(committed.count == 1)
    // 5 s segment, cutoff 3 s: words ending at 0.8, 1.8, 2.8.
    #expect(committed.first == "Dann wort2 wort3")
  }

  @Test func forcedCommitWithoutTimingsCutsAtQuietestPoint() async throws {
    let speech = FakeSpeech { samples, _ in Transcript(text: "Teil \(samples.count)") }
    let settings = LiveTranscriptionSettings(maxSegment: 6, commitHoldback: 2)
    let t = transcriber(speech, settings: settings)
    // 3 s speech, a 0.3 s dip (VAD still in the segment), speech until 6 s.
    let events = try await run(t, audio(speech: 3) + audio(silence: 0.3) + audio(speech: 2.8))
    let committed = finals(events)
    #expect(committed.count == 1)
    // The head ends inside the quiet dip (3.0–3.3 s).
    let cut = Int(committed[0].split(separator: " ")[1])!
    #expect(cut >= 3 * sr && cut <= Int(3.3 * Double(sr)))
  }

  @Test func continuationAfterForcedCommitIsDecapitalized() async throws {
    let speech = FakeSpeech { samples, options in
      if options.wordTimestamps {
        return Transcript(
          text: "Ich gehe",
          words: [WordTiming(text: "Ich", start: 0, end: 0.5), WordTiming(text: "gehe", start: 0.6, end: 2.0)])
      }
      return Transcript(text: "Nach Hause.")
    }
    let settings = LiveTranscriptionSettings(maxSegment: 4, commitHoldback: 2)
    let t = transcriber(speech, settings: settings)
    let events = try await run(t, audio(speech: 4.2) + audio(silence: 1.2))
    #expect(finals(events) == ["Ich gehe", "nach Hause."])
  }

  @Test func startStreamDeliversEventsAndFinishes() async throws {
    let speech = FakeSpeech { _, _ in Transcript(text: "Fertig.") }
    let t = transcriber(speech)
    let stream = await t.start()
    await t.feed(audio(speech: 0.6))
    await t.stop()
    var events: [LiveTranscriptEvent] = []
    for await event in stream { events.append(event) }
    #expect(events.last == .finished)
    #expect(finals(events) == ["Fertig."])
  }
}

@Suite struct LiveTranscriberHelperTests {
  @Test func decapitalize() {
    #expect(LiveTranscriber.decapitalize("Nach Hause") == "nach Hause")
    #expect(LiveTranscriber.decapitalize("NASA kommt") == "NASA kommt")
    #expect(LiveTranscriber.decapitalize("I'm here") == "I'm here")
    #expect(LiveTranscriber.decapitalize("A") == "A")
  }

  @Test func joinWords() {
    #expect(LiveTranscriber.joinWords(["Hallo", " Welt"]) == "Hallo Welt")
    #expect(LiveTranscriber.joinWords(["東", "京"]) == "東京")
    #expect(LiveTranscriber.joinWords(["東", "Tokyo"]) == "東 Tokyo")
  }

  @Test func endsSentence() {
    #expect(LiveTranscriber.endsSentence("Fertig."))
    #expect(LiveTranscriber.endsSentence("本当？"))
    #expect(!LiveTranscriber.endsSentence("und dann"))
  }

  @Test func quietestCut() {
    var a = [Float](repeating: 1, count: 16_000)
    for i in 8_000..<8_480 { a[i] = 0 }
    // Windows step by 480 samples; the one overlapping the dip most wins.
    #expect((8_000...8_480).contains(LiveTranscriber.quietestCut(a, from: 0, to: 16_000)))
    // Range too short: returns the upper bound.
    #expect(LiveTranscriber.quietestCut(a, from: 100, to: 300) == 300)
  }

  @Test func energyVADFollowsNoiseFloor() async {
    let vad = EnergyVoiceActivityDetector()
    let quiet = [Float](repeating: 0.001, count: 480)
    let loud = [Float](repeating: 0.2, count: 480)
    for _ in 0..<20 { #expect(await vad.isSpeech(quiet) == false) }
    #expect(await vad.isSpeech(loud) == true)
    await vad.reset()
    #expect(await vad.isSpeech([Float](repeating: 0.004, count: 480)) == false)
  }
}

@Suite struct SpeechRouterTests {
  @Test func finalPassesGoToTheCommitModel() async throws {
    let fast = FakeSpeech { _, _ in Transcript(text: "schnell") }
    let accurate = FakeSpeech { _, _ in Transcript(text: "genau") }
    let router = SpeechRouter(partial: fast, commit: accurate)
    let p = try await router.transcribe([0], options: TranscriptionOptions(language: "de", mode: .clean, purpose: .partial))
    let f = try await router.transcribe([0], options: TranscriptionOptions(language: "de", mode: .clean, purpose: .final))
    #expect(p.text == "schnell")
    #expect(f.text == "genau")
    let single = SpeechRouter(partial: fast, commit: nil)
    #expect(try await single.transcribe([0], options: TranscriptionOptions(language: nil, mode: .clean)).text == "schnell")
  }
}

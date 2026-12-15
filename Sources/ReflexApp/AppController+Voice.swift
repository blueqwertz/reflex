import Foundation
import InputUI
import ReflexCore

/// Push-to-talk session: microphone → LiveTranscriber → command panel (VOICE.md).
/// Hold right ⌥: the provisional text runs along; release: commit at once and send (or keep it
/// in the panel for editing when `editBeforeSend` is on).
@MainActor
final class VoiceInput {
  private let log = ReflexLog.logger("voice")
  private let panel: CommandPanelModel
  private let microphone = Microphone()
  private var settings: ReflexSettings
  private var speech: (any SpeechToText)?
  private var vad: (any VoiceActivityDetector)?
  private var transcriber: LiveTranscriber?
  private var consumer: Task<Void, Never>?
  private var feeder: Task<Void, Never>?
  private var audio: AsyncStream<[Float]>.Continuation?
  private var preparing: Task<Void, Never>?

  init(panel: CommandPanelModel, settings: ReflexSettings) {
    self.panel = panel
    self.settings = settings
  }

  /// Loads (and on first run downloads) the models in the background.
  func prepare() {
    guard preparing == nil else { return }
    let settings = self.settings
    preparing = Task { [weak self] in
      do {
        let speech = try ModelFactory.speech(for: settings)
        try await speech.prepare(progress: nil)
        var vad: any VoiceActivityDetector
        do {
          vad = try await SileroVoiceActivityDetector.load(
            threshold: Float(settings.speech.doubleParameter("vadThreshold") ?? 0.5))
        } catch {
          ReflexLog.logger("voice").warning("Silero unavailable, energy VAD instead: \(String(describing: error))")
          vad = EnergyVoiceActivityDetector()
        }
        // The first pass loads the model onto the Neural Engine (~3 s); do it now, not on the
        // first press.
        let warm = ContinuousClock.now
        _ = try? await speech.transcribe(
          [Float](repeating: 0, count: 16_000),
          options: TranscriptionOptions(language: settings.speechLanguage, mode: settings.speechMode))
        ReflexLog.logger("voice").notice(
          "speech warm-up: \(Int((ContinuousClock.now - warm) / .milliseconds(1)), privacy: .public) ms")
        if let microphone = self?.microphone {
          do {
            try await Task.detached { try microphone.prepare() }.value
          } catch {
            ReflexLog.logger("voice").error("microphone prepare failed: \(String(describing: error))")
          }
        }
        self?.speech = speech
        self?.vad = vad
        ReflexLog.logger("voice").notice("speech ready: \(speech.descriptor.modelId, privacy: .public)")
      } catch {
        ReflexLog.logger("voice").error("speech model failed: \(String(describing: error))")
        self?.preparing = nil
      }
    }
  }

  func begin() {
    guard transcriber == nil else { return }
    guard let speech, let vad else {
      log.notice("push-to-talk before the speech model is ready")
      panel.status = "Sprachmodell lädt noch…"
      prepare()
      return
    }
    log.notice("listening")
    let transcriber = LiveTranscriber(
      speech: speech, vad: vad, settings: settings.live, language: settings.speechLanguage, mode: settings.speechMode)
    self.transcriber = transcriber
    panel.isListening = true
    panel.status = nil
    consumer = Task { [weak self] in
      var partials = 0
      await vad.reset()
      let events = await transcriber.start()
      for await event in events {
        guard let self else { return }
        switch event {
        case .partial(let text):
          if !text.isEmpty { partials += 1 }
          self.panel.provisional = text
        case .final(let text):
          self.log.notice("final: \(text.count, privacy: .public) characters")
          self.panel.appendCommitted(text)
        case .finished:
          self.log.notice("session finished: \(partials, privacy: .public) partials")
          self.finished()
        }
      }
    }
    // One stream keeps the chunks in order (a Task per chunk would not).
    let (chunks, audio) = AsyncStream<[Float]>.makeStream()
    self.audio = audio
    let log = self.log
    feeder = Task {
      var count = 0
      var peak: Float = 0
      for await samples in chunks {
        count += samples.count
        for s in samples where abs(s) > peak { peak = abs(s) }
        await transcriber.feed(samples)
      }
      // Peak near 0 with seconds of audio = the microphone delivers silence.
      log.notice(
        "microphone stopped: \(Double(count) / 16_000, privacy: .public) s audio, peak \(peak, privacy: .public)")
      // Microphone stopped and every chunk delivered: commit now.
      await transcriber.stop()
    }
    do {
      try microphone.start { samples in audio.yield(samples) }
    } catch {
      log.error("microphone failed: \(String(describing: error))")
      panel.status = "Mikrofon nicht verfügbar"
      audio.finish()
      Task { await transcriber.cancel() }
      self.transcriber = nil
      panel.isListening = false
    }
  }

  func end() {
    guard transcriber != nil else { return }
    microphone.stop()
    audio?.finish()
    audio = nil
  }

  private func finished() {
    transcriber = nil
    consumer = nil
    feeder = nil
    panel.isListening = false
    panel.provisional = ""
    if !settings.editBeforeSend {
      panel.submit()
    }
  }

  func update(settings: ReflexSettings) {
    let reload = settings.speech != self.settings.speech || settings.speechCommit != self.settings.speechCommit
    self.settings = settings
    if reload {
      speech = nil
      vad = nil
      preparing = nil
      prepare()
    }
  }
}

extension AppController {
  func setUpVoice() {
    let voice = VoiceInput(panel: panelModel, settings: settings)
    self.voice = voice
    voice.prepare()
  }
}

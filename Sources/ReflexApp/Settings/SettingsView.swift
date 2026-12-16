import AppKit
import InputUI
@preconcurrency import KeyboardShortcuts
import Minds
import Observation
import ReflexCore
import SwiftUI

/// Edits a copy of the settings; `save()` hands it to the owner, which stores it and applies it
/// to the next task (models are built per task).
@MainActor @Observable
final class SettingsModel {
  var settings: ReflexSettings
  var thresholdModelId: String
  var saveError: String?
  /// Providers with a key in the Keychain; only their models are offered (Phase 8).
  var connected: Set<String>
  var loadingProvider: String?
  var loadMessage: String?
  /// The agent's notes, shown in the Gedächtnis tab.
  var notes: [AgentMemory.Note] = []
  private let secrets: any SecretStore
  private let memory: AgentMemory?
  private let onSave: (ReflexSettings) throws -> Void

  init(
    settings: ReflexSettings, secrets: any SecretStore, memory: AgentMemory? = nil,
    onSave: @escaping (ReflexSettings) throws -> Void
  ) {
    self.settings = settings
    self.thresholdModelId = settings.decision.modelId
    self.secrets = secrets
    self.memory = memory
    self.connected = ProviderCatalog.connected(secrets)
    self.onSave = onSave
  }

  func refreshConnected() { connected = ProviderCatalog.connected(secrets) }

  func loadNotes() {
    guard let memory else { return }
    Task { notes = await memory.all() }
  }

  func deleteNote(_ id: UUID) {
    guard let memory else { return }
    Task {
      await memory.remove(id: id)
      notes = await memory.all()
    }
  }

  func deleteAllNotes() {
    guard let memory else { return }
    Task {
      await memory.removeAll()
      notes = []
    }
  }

  /// Loads the provider's model list into `knownModels` (saved with the settings).
  func loadModels(_ provider: String) {
    guard let info = ProviderCatalog.info(provider), let key = secrets.secret(info.secretKey) else { return }
    loadingProvider = provider
    loadMessage = nil
    Task {
      do {
        let ids = try await ProviderModels.list(info, apiKey: key)
        settings.knownModels[provider] = ids
        loadMessage = "\(info.displayName): \(ids.count) Modelle geladen"
      } catch {
        loadMessage = "\(info.displayName): \(error)"
      }
      loadingProvider = nil
    }
  }

  func save() {
    do {
      try onSave(settings)
      saveError = nil
    } catch {
      saveError = "\(error)"
    }
  }

  /// Thresholds of the selected decision model; editing creates an entry for that model id.
  var thresholds: EscalationThresholds {
    get { settings.thresholds(forDecisionModel: thresholdModelId) }
    set { settings.thresholdsByModel[thresholdModelId] = newValue }
  }

  func choose(_ choice: ModelChoice, role: WritableKeyPath<ReflexSettings, ModelSettings>, template: ModelSettings) {
    settings[keyPath: role] = settings[keyPath: role].switching(to: choice, template: template)
    if role == \ReflexSettings.decision { thresholdModelId = choice.modelId }
  }
}

struct SettingsView: View {
  @Bindable var model: SettingsModel
  var openKeys: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      TabView {
        modelsTab.tabItem { Text("Modelle") }
        shortcutsTab.tabItem { Text("Kurzbefehle") }
        thresholdsTab.tabItem { Text("Schwellen") }
        privacyTab.tabItem { Text("Datenschutz") }
        memoryTab.tabItem { Text("Gedächtnis") }
      }
      .padding()
      HStack {
        if let error = model.saveError { Text(error).foregroundStyle(.red).font(.caption) }
        Spacer()
        Button("API-Schlüssel…", action: openKeys)
        Button("Sichern") { model.save() }.keyboardShortcut(.defaultAction)
      }
      .padding([.horizontal, .bottom])
    }
    .frame(width: 620, height: 520)
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      model.refreshConnected()
    }
  }

  // MARK: Models

  private var modelsTab: some View {
    Form {
      modelPicker("Sprache", role: "speech", path: \.speech, template: ReflexSettings.defaultSpeech)
      modelPicker("System 1 (Entscheidung)", role: "decision", path: \.decision, template: ReflexSettings.defaultDecision)
      TextField("Modell-ID System 1 (frei)", text: $model.settings.decision.modelId)
      ModelChooser(
        title: "Standard für Diktatkorrektur und direkte Antworten", role: "planner", offLabel: "Aus", model: model,
        selection: $model.settings.planner)
      ModelChooser(
        title: "System 2 (Planen, Reparieren)", role: "reasoning", offLabel: nil, model: model,
        selection: Binding(get: { model.settings.reasoning }, set: { if let v = $0 { model.settings.reasoning = v } }))
      ModelChooser(
        title: "Schwierige Reparaturen", role: "reasoning", offLabel: "Aus (System 2 repariert)", model: model,
        selection: $model.settings.reasoningDifficult)
      if let message = model.loadMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
      Button("Verbundene Anbieter neu prüfen") { model.refreshConnected() }
      if model.connected.filter({ ProviderCatalog.info($0)?.isLLM == true }).isEmpty {
        Text("Kein Sprachmodell-Anbieter verbunden. Unter „API-Schlüssel…“ einen Anbieter verbinden.")
          .font(.caption).foregroundStyle(.red)
      }
      Picker("Sprache der Eingabe", selection: $model.settings.speechLanguage) {
        Text("Automatisch").tag(String?.none)
        Text("Deutsch").tag(String?.some("de"))
        Text("Englisch").tag(String?.some("en"))
      }
      Picker("Transkript", selection: $model.settings.speechMode) {
        Text("Bereinigt").tag(TranscriptionMode.clean)
        Text("Wörtlich").tag(TranscriptionMode.verbatim)
      }
      Toggle("Text vor dem Senden bearbeiten", isOn: $model.settings.editBeforeSend)
      Toggle("Diktat vor dem Senden bereinigen (schnelles Modell, z. B. „oif.at“ → „orf.at“)", isOn: $model.settings.cleanTranscripts)
      Toggle("Fragen ohne Aktion direkt im Eingabefeld beantworten (mit Websuche)", isOn: $model.settings.directAnswers)
      Toggle("Apps im Hintergrund bedienen (nur am Ende nach vorn holen)", isOn: $model.settings.workInBackground)
      Toggle("Zeigen, welches System gerade arbeitet", isOn: $model.settings.showMindBadge)
    }
    .formStyle(.grouped)
  }

  private func modelPicker(
    _ title: String, role: String, path: WritableKeyPath<ReflexSettings, ModelSettings>, template: ModelSettings
  ) -> some View {
    let current = model.settings[keyPath: path]
    let choices = model.settings.choices(for: role, current: current)
    return Picker(
      title,
      selection: Binding(
        get: { ModelChoice(model.settings[keyPath: path]) },
        set: { model.choose($0, role: path, template: template) })
    ) {
      ForEach(choices, id: \.self) { Text($0.description).tag($0) }
    }
  }

  // MARK: Shortcuts

  private var shortcutsTab: some View {
    Form {
      KeyboardShortcuts.Recorder("Befehlsfeld öffnen", name: .openCommandPanel)
      KeyboardShortcuts.Recorder("Not-Aus", name: .killSwitch)
      Text("Sprechen: rechte Wahltaste gedrückt halten.").foregroundStyle(.secondary)
    }
    .formStyle(.grouped)
  }

  // MARK: Thresholds

  private var thresholdsTab: some View {
    Form {
      TextField("Gilt für Modell-ID", text: $model.thresholdModelId)
      slider("Treffer-Sicherheit mindestens", \.groundingConfidence)
      slider("Abstand Platz 1 zu 2 mindestens", \.groundingMargin)
      slider("Vorbedingung mindestens", \.precondition)
      slider("Risiko: fragen ab", \.risk)
      slider("Nachbedingung erfüllt ab", \.postcondition)
      slider("Auffälligkeit: eskalieren ab", \.anomaly)
      slider("Box-Sicherheit mindestens", \.boxConfidence)
      Stepper("Versuche pro Schritt: \(model.thresholds.maxAttempts)", value: $model.thresholds.maxAttempts, in: 1...5)
      Stepper("Warten pro Schritt: \(model.thresholds.maxWaits)", value: $model.thresholds.maxWaits, in: 0...10)
      Button("Auf Startwerte zurücksetzen") { model.thresholds = .startValues }
    }
    .formStyle(.grouped)
  }

  private func slider(_ title: String, _ path: WritableKeyPath<EscalationThresholds, Double>) -> some View {
    HStack {
      Text(title)
      Slider(value: Binding(get: { model.thresholds[keyPath: path] }, set: { model.thresholds[keyPath: path] = $0 }), in: 0...1)
      Text(String(format: "%.2f", model.thresholds[keyPath: path])).monospacedDigit().frame(width: 40)
    }
  }

  // MARK: Memory

  private var memoryTab: some View {
    Form {
      Toggle("Aus Korrekturen lernen und Notizen in spätere Aufgaben mitgeben", isOn: $model.settings.memory)
      Text("Reflex merkt sich, was nach einem Fehlversuch funktioniert hat, und was du ihm mit „merk dir …“ sagst.")
        .font(.caption).foregroundStyle(.secondary)
      Section("Notizen (\(model.notes.count))") {
        if model.notes.isEmpty {
          Text("Noch nichts gemerkt.").foregroundStyle(.secondary)
        }
        ForEach(model.notes) { note in
          HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
              Text(note.text)
              Text([note.app, note.created.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Löschen") { model.deleteNote(note.id) }
          }
        }
        if !model.notes.isEmpty {
          Button("Alle Notizen löschen", role: .destructive) { model.deleteAllNotes() }
        }
      }
    }
    .formStyle(.grouped)
    .onAppear { model.loadNotes() }
  }

  // MARK: Privacy

  @State private var newBlocked = ""

  private var privacyTab: some View {
    Form {
      Toggle("Bildschirmfotos an die Modelle senden", isOn: $model.settings.sendScreenshots)
      Toggle("Bildschirmfoto auch beim ersten Plan (langsamer)", isOn: $model.settings.planScreenshot)
      Toggle("Erfolg jedes Schritts auch am Bildschirmfoto prüfen (Jev)", isOn: $model.settings.postCheckScreenshot)
      Stepper(value: $model.settings.maxWaitSeconds, in: 0...120, step: 1) {
        Text("Maximale Ladezeit pro Aktion · \(model.settings.maxWaitSeconds.formatted()) s")
      }
      Toggle("Gelungene Pläne wiederverwenden (gleicher Befehl, gleiche App)", isOn: $model.settings.planCache)
      Toggle("Bildschirmfotos im Protokoll speichern (für Replay)", isOn: $model.settings.logImages)
      Section("Gesperrte Apps (nie etwas senden)") {
        ForEach(model.settings.blockedApps, id: \.self) { id in
          HStack {
            Text(id)
            Spacer()
            Button("Entfernen") { model.settings.blockedApps.removeAll { $0 == id } }
          }
        }
        HStack {
          TextField("Bundle-ID, z. B. com.example.app", text: $newBlocked)
          Button("Hinzufügen") {
            let id = newBlocked.trimmingCharacters(in: .whitespaces)
            if !id.isEmpty, !model.settings.blockedApps.contains(id) { model.settings.blockedApps.append(id) }
            newBlocked = ""
          }
        }
      }
    }
    .formStyle(.grouped)
  }
}

/// Provider and model for one role (Phase 8): the provider list holds the connected providers
/// that can fill the role; the model id is free text with suggestions from the catalog and from
/// the provider's loaded model list, filtered by what is typed.
struct ModelChooser: View {
  let title: String
  let role: String
  /// Label of the "off" entry; nil when the role must have a model.
  let offLabel: String?
  @Bindable var model: SettingsModel
  @Binding var selection: ModelSettings?

  private var providers: [ProviderInfo] {
    ProviderCatalog.providers(for: role).filter { model.connected.contains($0.id) || $0.id == selection?.provider }
  }

  private var suggestions: [String] {
    guard let current = selection else { return [] }
    let all = model.settings.choices(for: role, current: nil, connected: [current.provider])
      .filter { $0.provider == current.provider }.map(\.modelId)
    let typed = current.modelId.lowercased()
    let matches = all.contains(current.modelId) || typed.isEmpty ? all : all.filter { $0.lowercased().contains(typed) }
    return Array(matches.prefix(40))
  }

  var body: some View {
    Section(title) {
      Picker("Anbieter", selection: Binding(
        get: { selection?.provider },
        set: { provider in
          guard let provider else {
            selection = nil
            return
          }
          guard provider != selection?.provider else { return }
          let first = ProviderCatalog.info(provider)?.suggestedModels[role]?.first
            ?? model.settings.knownModels[provider]?.first ?? ""
          if role == "planner", provider == ReflexSettings.defaultPlanner.provider {
            selection = ReflexSettings.defaultPlanner
          } else {
            selection = ProviderCatalog.template(provider: provider, modelId: first, role: role)
          }
        })
      ) {
        if let offLabel { Text(offLabel).tag(String?.none) }
        ForEach(providers) { Text($0.displayName).tag(String?.some($0.id)) }
      }
      if let current = selection {
        HStack {
          TextField("Modell-ID", text: Binding(
            get: { current.modelId },
            set: { selection?.modelId = $0.trimmingCharacters(in: .whitespaces) }))
          Menu("Vorschläge") {
            ForEach(suggestions, id: \.self) { id in Button(id) { selection?.modelId = id } }
            if suggestions.isEmpty { Text("Keine – „Modelle laden“") }
          }
          .fixedSize()
          if ProviderCatalog.info(current.provider)?.modelsEndpoint != nil {
            Button(model.loadingProvider == current.provider ? "Lädt…" : "Modelle laden") {
              model.loadModels(current.provider)
            }
            .disabled(model.loadingProvider != nil || !model.connected.contains(current.provider))
          }
        }
        if !model.connected.contains(current.provider) {
          Text("\(ProviderCatalog.info(current.provider)?.displayName ?? current.provider) ist nicht verbunden.")
            .font(.caption).foregroundStyle(.red)
        }
      }
    }
  }
}

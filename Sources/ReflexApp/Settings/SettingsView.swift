import AppKit
import InputUI
@preconcurrency import KeyboardShortcuts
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
  private let onSave: (ReflexSettings) throws -> Void

  init(settings: ReflexSettings, onSave: @escaping (ReflexSettings) throws -> Void) {
    self.settings = settings
    self.thresholdModelId = settings.decision.modelId
    self.onSave = onSave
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
  }

  // MARK: Models

  private var modelsTab: some View {
    Form {
      modelPicker("Sprache", role: "speech", path: \.speech, template: ReflexSettings.defaultSpeech)
      modelPicker("System 1 (Entscheidung)", role: "decision", path: \.decision, template: ReflexSettings.defaultDecision)
      plannerPicker
      modelPicker("System 2 (Planen, Reparieren)", role: "reasoning", path: \.reasoning, template: ReflexSettings.defaultReasoning)
      TextField("Modell-ID schneller Planer (frei)", text: Binding(
        get: { model.settings.planner?.modelId ?? "" },
        set: { if !$0.isEmpty { model.settings.planner?.modelId = $0 } }))
      TextField("Modell-ID System 2 (frei)", text: $model.settings.reasoning.modelId)
      TextField("Modell-ID System 1 (frei)", text: $model.settings.decision.modelId)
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
      Toggle("Zeigen, welches System gerade arbeitet", isOn: $model.settings.showMindBadge)
    }
    .formStyle(.grouped)
  }

  /// The fast planner is optional ("Aus": System 2 plans every task).
  private var plannerPicker: some View {
    let current = model.settings.planner
    let choices = model.settings.choices(for: "planner", current: current)
    return Picker(
      "Schneller Planer",
      selection: Binding(
        get: { current.map(ModelChoice.init) },
        set: { choice in
          guard let choice else {
            model.settings.planner = nil
            return
          }
          let base = model.settings.planner ?? ReflexSettings.defaultPlanner
          model.settings.planner = base.switching(to: choice, template: ReflexSettings.plannerTemplates[choice.provider])
        })
    ) {
      Text("Aus (System 2 plant)").tag(ModelChoice?.none)
      ForEach(choices, id: \.self) { Text($0.description).tag(ModelChoice?.some($0)) }
    }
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

  // MARK: Privacy

  @State private var newBlocked = ""

  private var privacyTab: some View {
    Form {
      Toggle("Bildschirmfotos an die Modelle senden", isOn: $model.settings.sendScreenshots)
      Toggle("Bildschirmfoto auch beim ersten Plan (langsamer)", isOn: $model.settings.planScreenshot)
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

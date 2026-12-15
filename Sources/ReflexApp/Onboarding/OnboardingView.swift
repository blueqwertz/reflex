import ReflexCore
import SwiftUI

/// State of the onboarding window. Polls the permissions once a second while the window is open,
/// because macOS sends no notification when the user flips a switch in System Settings.
@MainActor
@Observable
final class OnboardingModel {
  var granted: [Permission: Bool] = [:]
  var keyPresent: [SecretKey: Bool] = [:]
  var keyInput: [SecretKey: String] = [:]
  var keyError: String?

  private let secrets: any SecretStore
  private var timer: Timer?
  let onFinish: @MainActor () -> Void

  init(secrets: any SecretStore, onFinish: @escaping @MainActor () -> Void) {
    self.secrets = secrets
    self.onFinish = onFinish
    refresh()
  }

  func startPolling() {
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
  }

  func stopPolling() {
    timer?.invalidate()
    timer = nil
  }

  func refresh() {
    for permission in Permission.allCases { granted[permission] = permission.isGranted }
    for key in SecretKey.allCases { keyPresent[key] = secrets.secret(key) != nil }
  }

  func saveKey(_ key: SecretKey) {
    let value = (keyInput[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return }
    do {
      try secrets.setSecret(value, for: key)
      keyInput[key] = ""
      keyError = nil
    } catch {
      // Never echo the value; the error text comes from the Keychain status only.
      keyError = "\(key.displayName): \(error)"
    }
    refresh()
  }

  func removeKey(_ key: SecretKey) {
    try? secrets.deleteSecret(key)
    refresh()
  }

  /// Jev and at least one language-model provider (Phase 8).
  var hasLanguageModel: Bool {
    ProviderCatalog.all.contains { $0.isLLM && keyPresent[$0.secretKey] == true }
  }

  var canFinish: Bool {
    Permission.allCases.allSatisfy { !$0.isRequired || granted[$0] == true }
      && SecretKey.required.allSatisfy { keyPresent[$0] == true }
      && hasLanguageModel
  }
}

struct OnboardingView: View {
  @Bindable var model: OnboardingModel

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Reflex einrichten").font(.title2.bold())
      Text("Reflex braucht drei Berechtigungen, den Jev-Schlüssel und mindestens einen Sprachmodell-Anbieter. Verbinde so viele Anbieter wie du willst; in den Einstellungen wählst du dann pro Aufgabe ein Modell aus allen verbundenen. Die Schlüssel liegen nur im Schlüsselbund dieses Macs.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      GroupBox("Berechtigungen") {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(Permission.allCases) { permission in
            PermissionRow(permission: permission, granted: model.granted[permission] == true)
          }
        }
        .padding(6)
      }

      GroupBox("Anbieter verbinden") {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(ProviderCatalog.all) { provider in
            KeyRow(model: model, provider: provider)
          }
          if !model.hasLanguageModel {
            Text("Mindestens einen Sprachmodell-Anbieter verbinden (z. B. Anthropic oder OpenRouter).")
              .font(.caption).foregroundStyle(.secondary)
          }
          if let error = model.keyError {
            Text(error).font(.caption).foregroundStyle(.red)
          }
        }
        .padding(6)
      }

      HStack {
        Text("Nach dem Erteilen der Bedienungshilfen kann ein Neustart von Reflex nötig sein.")
          .font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("Fertig") { model.onFinish() }
          .keyboardShortcut(.defaultAction)
          .disabled(!model.canFinish)
      }
    }
    .padding(22)
    .frame(width: 560)
    .onAppear { model.startPolling() }
    .onDisappear { model.stopPolling() }
  }
}

private struct PermissionRow: View {
  let permission: Permission
  let granted: Bool

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: granted ? "checkmark.circle.fill" : "circle")
        .foregroundStyle(granted ? .green : .secondary)
        .font(.title3)
      VStack(alignment: .leading, spacing: 2) {
        Text(permission.title + (permission.isRequired ? "" : " (optional)")).bold()
        Text(permission.explanation).font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      if !granted {
        Button("Erlauben") { Task { await permission.request() } }
        Button("Einstellungen") { permission.openSettings() }
      }
    }
  }
}

private struct KeyRow: View {
  @Bindable var model: OnboardingModel
  let provider: ProviderInfo
  var key: SecretKey { provider.secretKey }

  var body: some View {
    let present = model.keyPresent[key] == true
    HStack(spacing: 10) {
      Image(systemName: present ? "checkmark.circle.fill" : "key")
        .foregroundStyle(present ? .green : .secondary)
        .font(.title3)
      VStack(alignment: .leading, spacing: 1) {
        Text(provider.displayName).bold()
        Text(provider.isLLM ? (key.isRequired ? "Pflicht" : "Sprachmodelle") : "System 1, Pflicht")
          .font(.caption2).foregroundStyle(.secondary)
      }
      .frame(width: 150, alignment: .leading)
      if present {
        Text("gespeichert").foregroundStyle(.secondary)
        Spacer()
        Button("Entfernen") { model.removeKey(key) }
      } else {
        SecureField("Schlüssel einfügen", text: Binding(
          get: { model.keyInput[key] ?? "" },
          set: { model.keyInput[key] = $0 }
        ))
        .textFieldStyle(.roundedBorder)
        .onSubmit { model.saveKey(key) }
        Button("Sichern") { model.saveKey(key) }
        if let url = URL(string: provider.keyURL) { Link("Schlüssel holen", destination: url).font(.caption) }
      }
    }
  }
}

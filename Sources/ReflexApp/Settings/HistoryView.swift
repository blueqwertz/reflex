import Foundation
import ReflexCore
import SwiftUI

struct HistoryView: View {
  let items: [TaskHistoryItem]
  var reload: () -> Void

  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text("\(items.count) Aufgaben (letzte 14 Protokolltage)").foregroundStyle(.secondary)
        Spacer()
        Button("Neu laden", action: reload)
      }
      List(items) { item in
        DisclosureGroup {
          if item.events.isEmpty {
            Text("Keine Aufrufe im Protokoll").foregroundStyle(.secondary)
          }
          ForEach(item.events.indices, id: \.self) { index in
            TraceEventView(event: item.events[index])
          }
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(item.request.isEmpty ? item.id : item.request).font(.headline)
            HStack {
              Text(item.started.formatted(date: .numeric, time: .shortened))
              Text(item.outcome ?? "ohne Abschluss")
                .foregroundStyle(item.succeeded ? Color.green : Color.secondary)
              if let duration = item.durationSeconds { Text(String(format: "%.1f s", duration)) }
              Text("S1 \(item.decisionCalls) · S2 \(item.reasoningCalls)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
      }
    }
    .padding()
    .frame(minWidth: 760, minHeight: 360)
  }
}

private struct TraceEventView: View {
  let event: DecisionLogEntry

  private var label: String {
    switch event.kind {
    case .decision: "S1"
    case .reasoning: event.role == .reasoning ? "S2" : "Plan"
    case .action: "S1 · Aktion"
    case .escalation: "Eskalation"
    case .wait: "Warten"
    case .postCheck: "Prüfergebnis"
    case .observe: "Wahrnehmung"
    case .task, .taskStart: "Aufgabe"
    }
  }

  var body: some View {
    DisclosureGroup {
      VStack(alignment: .leading, spacing: 6) {
        field("Zeitstempel", event.time.formatted(date: .numeric, time: .standard))
        field("Anbieter", event.provider)
        field("Antwortmodell", event.answeredBy)
        field("Grund", event.reason)
        field("Details", event.detail)
        field("Fehler", event.trace?.error)
        field("Geplante Wartezeit", event.trace?.waitSeconds.map { String(format: "%.3f s", $0) })
        field("Eingabe", event.state)
        field("Bilder", event.imageRefs?.joined(separator: ", "))
        field("Fragen", event.questions.flatMap { TaskTraceDetails.formattedJSON($0) })
        if let parameters = event.trace?.parameters {
          ForEach(parameters.keys.sorted(), id: \.self) { key in
            field(key, parameters[key])
          }
        }
        field("Antwort", event.trace?.response ?? event.answers.flatMap { TaskTraceDetails.formattedJSON($0) })
      }
      .padding(.vertical, 4)
      .textSelection(.enabled)
    } label: {
      HStack {
        Text(label).fontWeight(.medium)
        Text(event.stepId ?? "")
        Text(event.phase ?? event.detail ?? event.reason ?? "")
        Spacer()
        if let model = event.modelId { Text(model) }
        if let ms = event.latencyMs { Text(String(format: "%.0f ms", ms)).monospacedDigit() }
      }
      .font(.callout)
    }
  }

  @ViewBuilder
  private func field(_ name: String, _ value: String?) -> some View {
    if let value, !value.isEmpty {
      Text(name).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.system(.caption, design: .monospaced))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

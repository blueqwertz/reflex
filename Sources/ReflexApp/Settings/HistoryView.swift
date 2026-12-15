import ReflexCore
import SwiftUI

struct HistoryView: View {
  let items: [TaskHistoryItem]
  var reload: () -> Void

  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text("\(items.count) Aufgaben (letzte 14 Tage)").foregroundStyle(.secondary)
        Spacer()
        Button("Neu laden", action: reload)
      }
      Table(items) {
        TableColumn("Start") { Text($0.started.formatted(date: .numeric, time: .shortened)) }
          .width(min: 110, ideal: 130)
        TableColumn("Aufgabe") { Text($0.request.isEmpty ? $0.id : $0.request).lineLimit(1) }
        TableColumn("Ergebnis") { item in
          Text(item.outcome ?? "ohne Abschluss").foregroundStyle(item.succeeded ? .green : .secondary).lineLimit(1)
        }
        TableColumn("Dauer") { Text($0.durationSeconds.map { String(format: "%.1f s", $0) } ?? "–") }
          .width(60)
        TableColumn("Jev / Claude") { Text("\($0.decisionCalls) / \($0.reasoningCalls)") }.width(80)
        TableColumn("Eskalationen") { Text($0.escalations.joined(separator: ", ")).lineLimit(1) }
        TableColumn("Modelle") { Text($0.models.joined(separator: ", ")).lineLimit(1) }
      }
    }
    .padding()
    .frame(minWidth: 760, minHeight: 360)
  }
}

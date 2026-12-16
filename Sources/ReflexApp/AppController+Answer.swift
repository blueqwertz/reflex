import AppKit
import Foundation
import InputUI
import ReflexCore

/// Every request first goes through System 1, in parallel: does it build on earlier requests of
/// this session (then their lines go along, `ContextCarry`), and does it need no action on the
/// Mac ("Wie wird das Wetter morgen?", then it is answered right below the input, streamed)?
/// Clear commands without a session skip both and start at once.
extension AppController {
  func submit(_ request: String) {
    // A new request replaces whatever still runs: Enter never silently does nothing.
    if currentTask != nil { stopTask(reason: "new request") }
    answerTask?.cancel()
    answerTask = nil
    let recent = ContextCarry.recent(session)
    let command = RequestRouter.looksLikeCommand(request) || CalendarRead.looksLikeAvailabilityRequest(request)
    let answerer = settings.directAnswers && !command ? ModelFactory.answerer(settings, secrets: secrets) : nil
    guard let decision = try? ModelFactory.decision(settings.decision, secrets: secrets),
      answerer != nil || !recent.isEmpty
    else {
      runAsTask(request, earlier: [])
      return
    }
    let front = frontmostAppName()
    panelModel.status = "Denke nach…"
    answerTask = Task { [weak self] in
      async let carried = ContextCarry.select(request, earlier: recent, decision: decision)
      async let routed: RequestRouter.Route =
        answerer == nil
        ? .task
        : RequestRouter.route(
          request, frontmostApp: front, history: recent.map { ChatTurn(question: $0.request, answer: $0.outcome) },
          decision: decision)
      let (earlier, route) = await (carried, routed)
      guard let self, !Task.isCancelled else { return }
      self.panelModel.status = nil
      self.log.notice(
        "request routed to \(route == .answer ? "answer" : "task"), \(earlier.count) earlier request(s) carried")
      if route == .answer, let answerer {
        await self.streamAnswer(
          request, answerer: answerer, frontmostApp: front,
          history: earlier.map { ChatTurn(question: $0.request, answer: $0.outcome) })
      } else {
        self.runAsTask(request, earlier: earlier.map(\.line))
      }
    }
  }

  /// Escape: a running answer stops. The session stays: System 1 decides per request whether it
  /// still matters.
  func endConversation() {
    answerTask?.cancel()
    answerTask = nil
  }

  /// A finished task joins the session, with its result and any answer it showed.
  func remember(request: String, result: TaskResult) {
    var outcome =
      switch result.outcome {
      case .succeeded: "erledigt"
      case .stopped: "gestoppt"
      case .declined: "abgebrochen"
      case .failed(let why): "fehlgeschlagen: \(why)"
      case .needsInput(let question): "Rückfrage: \(question)"
      }
    if let answer = result.answer, !answer.isEmpty { outcome += "; gezeigt: \(answer)" }
    record(EarlierRequest(request: request, outcome: outcome))
  }

  private func record(_ entry: EarlierRequest) {
    session.append(entry)
    if session.count > 20 { session.removeFirst(session.count - 20) }
  }

  private func runAsTask(_ request: String, earlier: [String]) {
    endConversation()
    panelModel.clear()
    panel.dismiss()
    startTask(request, earlier: earlier)
  }

  private func streamAnswer(
    _ question: String, answerer: any AnswerStreaming, frontmostApp: String?, history: [ChatTurn]
  ) async {
    panelModel.beginAnswer(question: question)
    let context = AnswerContext(locale: settings.language, frontmostApp: frontmostApp, history: history)
    do {
      for try await piece in answerer.stream(question, context: context) {
        guard !Task.isCancelled else { return }
        panelModel.receiveAnswer(piece)
      }
      guard !Task.isCancelled else { return }
      panelModel.finishAnswer()
      if let text = panelModel.answer?.text, !text.isEmpty {
        record(EarlierRequest(request: question, outcome: "beantwortet: \(text)"))
      }
    } catch {
      guard !Task.isCancelled, !(error is CancellationError) else { return }
      log.notice("answer failed: \(String(describing: error))")
      panelModel.failAnswer("Die Antwort konnte nicht geladen werden. \(Self.shortReason(error))")
    }
  }

  private static func shortReason(_ error: any Error) -> String {
    String(String(describing: error).prefix(160))
  }

  private func frontmostAppName() -> String? {
    let own = ProcessInfo.processInfo.processIdentifier
    return NSWorkspace.shared.frontmostApplication.flatMap {
      $0.processIdentifier == own ? nil : $0.localizedName
    }
  }
}

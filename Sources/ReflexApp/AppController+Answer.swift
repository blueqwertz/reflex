import AppKit
import Foundation
import InputUI
import ReflexCore

/// Requests that need no action on the Mac ("Wie wird das Wetter morgen?") are answered right
/// below the input, streamed; everything else runs as a task. Clear commands skip the check, the
/// rest is one System 1 question (~0.3 s) while the panel shows "Denke nach…".
extension AppController {
  func submit(_ request: String) {
    // A new request replaces whatever still runs: Enter never silently does nothing.
    if currentTask != nil { stopTask(reason: "new request") }
    answerTask?.cancel()
    answerTask = nil
    guard settings.directAnswers, !RequestRouter.looksLikeCommand(request),
      let answerer = ModelFactory.answerer(settings, secrets: secrets),
      let decision = try? ModelFactory.decision(settings.decision, secrets: secrets)
    else {
      runAsTask(request)
      return
    }
    let front = frontmostAppName()
    let history = conversation
    panelModel.status = "Denke nach…"
    answerTask = Task { [weak self] in
      let route = await RequestRouter.route(request, frontmostApp: front, history: history, decision: decision)
      guard let self, !Task.isCancelled else { return }
      self.panelModel.status = nil
      self.log.notice("request routed to \(route == .answer ? "answer" : "task")")
      guard route == .answer else {
        self.runAsTask(request)
        return
      }
      await self.streamAnswer(request, answerer: answerer, frontmostApp: front, history: history)
    }
  }

  /// Escape or a task: the panel's conversation ends.
  func endConversation() {
    answerTask?.cancel()
    answerTask = nil
    conversation = []
  }

  private func runAsTask(_ request: String) {
    endConversation()
    panelModel.clear()
    panel.dismiss()
    startTask(request)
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
        conversation.append(ChatTurn(question: question, answer: text))
      }
    } catch {
      guard !Task.isCancelled, !(error is CancellationError) else { return }
      log.notice("answer failed: \(String(describing: error))")
      panelModel.failAnswer("Die Antwort konnte nicht geladen werden. \(Self.shortReason(error))")
    }
  }

  private static func shortReason(_ error: Error) -> String {
    let text = (error as? CustomStringConvertible)?.description ?? error.localizedDescription
    return String(text.prefix(160))
  }

  private func frontmostAppName() -> String? {
    let own = ProcessInfo.processInfo.processIdentifier
    return NSWorkspace.shared.frontmostApplication.flatMap {
      $0.processIdentifier == own ? nil : $0.localizedName
    }
  }
}

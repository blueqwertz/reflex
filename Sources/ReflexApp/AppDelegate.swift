import AppKit
import ReflexCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  static var retained: AppDelegate?

  private let log = ReflexLog.logger("app")
  private var controller: AppController?

  func applicationDidFinishLaunching(_ notification: Notification) {
    log.info("Reflex started")
    let controller = AppController()
    self.controller = controller
    controller.start()
  }

  func applicationWillTerminate(_ notification: Notification) {
    controller?.shutdown()
  }
}

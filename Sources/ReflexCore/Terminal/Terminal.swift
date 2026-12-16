import Foundation

/// What one shell command printed and how it ended.
public struct ShellResult: Codable, Sendable, Equatable {
  public var exitCode: Int32
  /// Standard output and error, interleaved, shortened in the middle when long.
  public var output: String
  public var timedOut: Bool

  public init(exitCode: Int32, output: String, timedOut: Bool = false) {
    self.exitCode = exitCode
    self.output = output
    self.timedOut = timedOut
  }
}

/// Runs shell commands for `terminal` steps (macOS: zsh in a child process). Cancelling the
/// calling task ends the command at once.
public protocol ShellRunning: Sendable {
  func run(_ command: String, directory: String, timeout: Duration) async throws -> ShellResult
}

/// One command of a terminal step and what came of it.
public struct TerminalTurn: Codable, Sendable, Equatable {
  public enum Outcome: Codable, Sendable, Equatable {
    case ran(ShellResult)
    /// Not run: the user declined or the safety rules refused it (the reason goes back to the
    /// model so it can take another way).
    case refused(String)
  }

  public var purpose: String
  public var command: String
  public var outcome: Outcome

  public init(purpose: String, command: String, outcome: Outcome) {
    self.purpose = purpose
    self.command = command
    self.outcome = outcome
  }
}

/// What the model gets for its next terminal move.
public struct TerminalRequest: Sendable, Equatable {
  /// What the step should achieve ("Ordner nach Dateityp aufräumen").
  public var goal: String
  public var userRequest: String
  /// Where commands run (the folder open in Finder, else the home folder).
  public var directory: String
  public var frontmostApp: String?
  public var history: [TerminalTurn]
  public var locale: String
  /// Turns left before the step gives up.
  public var turnsLeft: Int
  /// Earlier requests in this conversation, when they matter for this one (`ContextCarry`).
  public var earlier: [String]

  public init(
    goal: String, userRequest: String, directory: String, frontmostApp: String? = nil,
    history: [TerminalTurn] = [], locale: String = "de", turnsLeft: Int = 12, earlier: [String] = []
  ) {
    self.goal = goal
    self.userRequest = userRequest
    self.directory = directory
    self.frontmostApp = frontmostApp
    self.history = history
    self.locale = locale
    self.turnsLeft = turnsLeft
    self.earlier = earlier
  }
}

/// The model's next move: one command, or done with a summary for the user.
public struct TerminalMove: Codable, Sendable, Equatable {
  public var purpose: String
  public var command: String?
  /// Set when the goal is reached (or cannot be reached): what was done, for the user.
  public var summary: String?

  public init(purpose: String, command: String? = nil, summary: String? = nil) {
    self.purpose = purpose
    self.command = command
    self.summary = summary
  }

  public var isDone: Bool { (command ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Which commands run on their own, which need the user's OK in the pill, and which never run.
/// Rules decide the clear cases; System 1 judges the rest (`riskRequest`).
public enum CommandSafety: Sendable, Equatable {
  case auto
  case confirm(String)
  case refuse(String)
}

public enum CommandClassifier {
  static let riskID = "commandRisk"

  /// Programs that only read (unless a write flag follows, see `writesAnyway`).
  static let readOnlyPrograms: Set<String> = [
    "ls", "pwd", "cat", "head", "tail", "wc", "du", "df", "stat", "file", "find", "grep", "egrep", "rg", "mdls",
    "mdfind", "which", "whoami", "date", "echo", "printf", "sort", "uniq", "cut", "tr", "basename", "dirname",
    "realpath", "readlink", "tree", "sw_vers", "uname", "uptime", "ps", "shasum", "md5", "awk",
    "sed", "column", "test", "[", "true", "false", "cal", "sips", "mdutil", "diskutil", "system_profiler",
    "defaults", "plutil", "xattr", "lsof", "osascript", "jq", "git", "cd",
  ]

  /// Flags or subcommands that make a read-only program write.
  static let writesAnyway: [(program: String, marker: String)] = [
    ("find", "-delete"), ("find", "-exec"), ("find", "-ok"), ("sed", " -i"),
    ("sips", " -s"), ("sips", "--out"), ("sips", " -z"), ("sips", " -r"), ("defaults", " write"),
    ("defaults", " delete"), ("defaults", " import"), ("plutil", " -replace"), ("plutil", " -insert"),
    ("plutil", " -remove"), ("plutil", " -convert"), ("xattr", " -d"), ("xattr", " -w"), ("xattr", " -c"),
    ("diskutil", " unmount"), ("diskutil", " partition"), ("diskutil", " rename"), ("diskutil", " eject"),
    ("mdutil", " -i"), ("mdutil", " -e"), ("awk", "system("), ("git", " push"), ("git", " reset"),
    ("git", " clean"), ("git", " checkout"), ("git", " commit"), ("git", " rebase"), ("git", " merge"),
    ("git", " pull"), ("git", " stash"), ("git", " rm"), ("git", " mv"), ("git", " add"), ("git", " restore"),
    ("git", " switch"), ("git", " branch -"), ("git", " tag"), ("git", " init"), ("git", " clone"),
    ("git", " fetch"), ("git", " config"),
  ]

  /// Never run, not even with an OK: no way back from these, or outside what Reflex may do.
  static let forbidden: [(marker: String, reason: String)] = [
    ("sudo ", "braucht Administratorrechte"), ("rm -rf /", "löscht das System"),
    ("rm -rf ~", "löscht den Benutzerordner"), ("rm -rf $home", "löscht den Benutzerordner"),
    (":(){", "Fork-Bombe"), ("mkfs", "formatiert ein Laufwerk"), ("dd if=", "schreibt roh auf ein Laufwerk"),
    ("diskutil erase", "löscht ein Laufwerk"), ("csrutil", "ändert den Systemschutz"),
    ("> /dev/disk", "schreibt auf ein Laufwerk"), ("launchctl", "ändert Hintergrunddienste"),
    (" security ", "greift auf den Schlüsselbund zu"), ("| sh", "führt geladenen Code aus"),
    ("| bash", "führt geladenen Code aus"), ("| zsh", "führt geladenen Code aus"),
  ]

  /// Always need an OK: they delete, move, overwrite, install or reach the network.
  static let needsConfirmation: [(marker: String, reason: String)] = [
    ("rm", "löscht Dateien"), ("rmdir", "löscht Ordner"), ("trash", "verschiebt in den Papierkorb"),
    ("mv", "verschiebt oder benennt um"), ("cp", "kopiert Dateien"), ("chmod", "ändert Rechte"),
    ("chown", "ändert Besitzer"), ("ln", "legt Verknüpfungen an"), ("kill", "beendet Programme"),
    ("killall", "beendet Programme"), ("pkill", "beendet Programme"), ("brew", "installiert oder ändert Software"),
    ("npm", "installiert Software"), ("pip", "installiert Software"), ("pip3", "installiert Software"),
    ("shutdown", "fährt herunter"), ("reboot", "startet neu"), ("ditto", "kopiert Dateien"),
    ("rsync", "kopiert Dateien"), ("tar", "packt Dateien"), ("zip", "packt Dateien"), ("unzip", "entpackt Dateien"),
    ("curl", "greift aufs Internet zu"), ("wget", "greift aufs Internet zu"), ("open", "öffnet Dateien oder Apps"),
    ("touch", "legt Dateien an"), ("mkdir", "legt Ordner an"), ("tee", "schreibt in Dateien"),
    ("truncate", "leert Dateien"), ("shred", "zerstört Dateien"), ("srm", "löscht Dateien"),
  ]

  /// The rules' verdict, or nil when System 1 should judge.
  public static func classify(_ command: String) -> CommandSafety? {
    let lower = " " + command.lowercased() + " "
    for rule in forbidden where lower.contains(rule.marker) { return .refuse(rule.reason) }
    let programs = segments(command.lowercased()).compactMap { segment -> String? in
      // Skip leading `VAR=value` assignments and wrappers.
      let words = segment.split(separator: " ").map(String.init).drop { $0.contains("=") || $0 == "env" || $0 == "command" || $0 == "nohup" }
      return words.first.map { ($0 as NSString).lastPathComponent }
    }
    guard !programs.isEmpty else { return .refuse("leerer Befehl") }
    // The weightiest reason first (the list runs from deleting to creating).
    if let rule = needsConfirmation.first(where: { programs.contains($0.marker) }) { return .confirm(rule.reason) }
    // Redirecting into a file writes, unless it is /dev/null.
    let redirect = lower.replacingOccurrences(of: "2>&1", with: "").replacingOccurrences(of: ">/dev/null", with: "")
      .replacingOccurrences(of: "> /dev/null", with: "").replacingOccurrences(of: "2>", with: "")
    if redirect.contains(">") { return .confirm("schreibt in eine Datei") }
    let allRead = programs.allSatisfy { readOnlyPrograms.contains($0) }
    let writes = writesAnyway.contains { programs.contains($0.program) && lower.contains($0.marker) }
    if allRead, !writes, !(programs.contains("osascript") && osascriptWrites(lower)) { return .auto }
    return nil
  }

  /// AppleScript that only reads (Finder's folder, a window's name) passes; anything that tells
  /// an app to act goes to System 1.
  static func osascriptWrites(_ lower: String) -> Bool {
    ["delete", "move", "duplicate", "make ", "set ", "quit", "close", "do shell script", "keystroke", "click",
     "open", "empty", "restart", "shut down", "send"].contains { lower.contains($0) }
  }

  /// The pieces of a command line between `|`, `;`, `&`, newlines and subshells. Text in single
  /// quotes is literal; in double quotes only `$(` and backticks start a command (which is then
  /// checked like any other).
  static func segments(_ command: String) -> [String] {
    var pieces: [String] = []
    var current = ""
    var single = false
    var double = false
    var chars = Array(command)[...]
    func cut() {
      let piece = current.trimmingCharacters(in: .whitespaces)
      if !piece.isEmpty { pieces.append(piece) }
      current = ""
    }
    while let c = chars.popFirst() {
      if single {
        if c == "'" { single = false }
        current.append(c)
        continue
      }
      switch c {
      case "'" where !double:
        single = true
        current.append(c)
      case "\"":
        double.toggle()
        current.append(c)
      case "$" where chars.first == "(":
        chars.removeFirst()
        cut()
      case "`":
        cut()
      case "|", ";", "&", "\n", "(", ")", "{", "}":
        if double { current.append(c) } else { cut() }
      default:
        current.append(c)
      }
    }
    cut()
    return pieces
  }

  /// System 1's question for a command the rules cannot place.
  public static func riskRequest(command: String, purpose: String, directory: String) -> DecisionRequest {
    DecisionRequest(
      state: "Shell command Reflex wants to run on the user's Mac in \(directory):\n\(command)\nPurpose: \(purpose)",
      questions: [
        Question(
          id: riskID,
          instructions:
            "Running this command deletes, overwrites, moves or changes files or settings, installs software, sends data over the network, or cannot easily be undone. Commands that only read, list, count or search are not risky.",
          kind: .yesNo(whenTrue: "changes something", whenFalse: "only reads"))
      ])
  }

  /// Rules first; otherwise System 1 (risky from 0.25, or no answer) asks the user.
  public static func judge(
    _ command: String, purpose: String, directory: String, decision: (any DecisionModel)?
  ) async -> CommandSafety {
    if let verdict = classify(command) { return verdict }
    let request = riskRequest(command: command, purpose: purpose, directory: directory)
    let result = try? await decision?.decide(request)
    return verdict(from: result)
  }

  static func verdict(from result: DecisionResult?) -> CommandSafety {
    guard let p = result?[riskID]?.yesProbability else { return .confirm("ändert möglicherweise etwas") }
    return p < 0.25 ? .auto : .confirm("ändert etwas")
  }
}

public enum TerminalError: Error, Equatable {
  case unsupported
}

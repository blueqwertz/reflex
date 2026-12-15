import Foundation

/// Minimal parser for the command-line tools: positionals, `--flag` and `--option value`.
public struct CLIArguments: Sendable, Equatable {
  public var positionals: [String] = []
  public var options: [String: String] = [:]
  public var flags: Set<String> = []

  /// `valued` names the options that take a value; every other `--name` is a flag.
  public init(_ arguments: [String], valued: Set<String>) throws(CLIError) {
    var i = 0
    while i < arguments.count {
      let arg = arguments[i]
      if arg.hasPrefix("--") {
        let name = String(arg.dropFirst(2))
        if let eq = name.firstIndex(of: "=") {
          options[String(name[..<eq])] = String(name[name.index(after: eq)...])
        } else if valued.contains(name) {
          guard i + 1 < arguments.count else { throw CLIError("--\(name) needs a value") }
          options[name] = arguments[i + 1]
          i += 1
        } else {
          flags.insert(name)
        }
      } else {
        positionals.append(arg)
      }
      i += 1
    }
  }

  public subscript(_ name: String) -> String? { options[name] }
  public func has(_ flag: String) -> Bool { flags.contains(flag) }
}

public struct CLIError: Error, CustomStringConvertible, Equatable, Sendable {
  public let description: String
  public init(_ description: String) { self.description = description }
}

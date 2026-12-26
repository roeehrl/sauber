import Foundation

/// What launchd knows about one job right now.
public struct LaunchdJobState: Sendable, Equatable {
    /// The process, while it is running.
    public var pid: Int?
    /// The status it last ended with. Nil while it runs or when launchd has none.
    public var lastExit: Int?

    public init(pid: Int? = nil, lastExit: Int? = nil) {
        self.pid = pid
        self.lastExit = lastExit
    }

    public var isRunning: Bool { pid != nil }
}

/// What `launchctl print <domain>/<label>` says about one job. Used for property lists
/// this account may not read.
public struct LaunchdServiceDetail: Sendable, Equatable {
    public var program: String?
    /// The arguments after the program.
    public var arguments: [String] = []
    public var plistPath: String?
    public var runAtLoad = false
    public var keepAlive = false
    /// Seconds between runs.
    public var startInterval: Int?
    public var state = LaunchdJobState()

    public init() {}
}

/// Reads the text `launchctl` prints. Only parsing: nothing here starts a process.
public enum LaunchctlOutput {
    /// `launchctl print-disabled <domain>`: label → true when launchd has it turned off.
    ///
    ///     disabled services = {
    ///         "com.example.agent" => disabled
    ///         "com.example.other" => enabled
    ///     }
    ///
    /// Older systems print `=> true` for disabled and `=> false` for enabled.
    public static func disabled(_ text: String) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let arrow = line.range(of: "=>") else { continue }
            let label = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let value = line[arrow.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
            guard !label.isEmpty else { continue }
            switch value {
            case "disabled", "true": out[label] = true
            case "enabled", "false": out[label] = false
            default: continue
            }
        }
        return out
    }

    /// The `services = { … }` block of `launchctl print <domain>`: label → state.
    ///
    ///     services = {
    ///            79372      -     actions.runner.example
    ///                0      0     com.google.GoogleUpdater.wake
    ///            40463    -15     com.fieldnotes.app
    ///     }
    ///
    /// The first column is the process (0 when it is not running), the second the status it
    /// last ended with ("-" while it runs).
    public static func services(_ text: String) -> [String: LaunchdJobState] {
        var out: [String: LaunchdJobState] = [:]
        var inside = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if !inside {
                if line == "services = {" { inside = true }
                continue
            }
            if line == "}" { break }
            let fields = line.split(omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 3, let pid = Int(fields[0]) else { continue }
            let label = fields[2...].joined(separator: " ")
            out[label] = LaunchdJobState(pid: pid > 0 ? pid : nil, lastExit: Int(fields[1]))
        }
        return out
    }

    /// The rows of `launchctl list`: "PID  Status  Label", tab-separated.
    public static func list(_ text: String) -> [String: LaunchdJobState] {
        var out: [String: LaunchdJobState] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let fields = raw.split(separator: "\t", omittingEmptySubsequences: true)
            guard fields.count >= 3, fields[2] != "Label" else { continue }
            out[String(fields[2])] = LaunchdJobState(pid: Int(fields[0]).flatMap { $0 > 0 ? $0 : nil }, lastExit: Int(fields[1]))
        }
        return out
    }

    /// `launchctl print <domain>/<label>` for one job.
    ///
    ///     system/com.example.daemon = {
    ///         path = /Library/LaunchDaemons/com.example.daemon.plist
    ///         state = running
    ///         program = /usr/local/bin/exampled
    ///         arguments = {
    ///             /usr/local/bin/exampled
    ///             --serve
    ///         }
    ///         pid = 350
    ///         last exit code = 0
    ///         properties = keepalive | runatload | inferred program
    ///     }
    public static func service(_ text: String) -> LaunchdServiceDetail {
        var detail = LaunchdServiceDetail()
        var arguments: [String]?
        var depth = 0
        var inArguments = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if inArguments {
                if line == "}" {
                    inArguments = false
                    depth -= 1
                } else {
                    arguments?.append(line)
                }
                continue
            }
            if line.hasSuffix("{") {
                depth += 1
                if depth == 2, line == "arguments = {" {
                    inArguments = true
                    arguments = []
                }
                continue
            }
            if line == "}" {
                depth -= 1
                continue
            }
            // Only the job's own keys, not those of the blocks nested inside it.
            guard depth == 1, let eq = line.range(of: " = ") else { continue }
            let key = String(line[..<eq.lowerBound]), value = String(line[eq.upperBound...])
            switch key {
            // A job an app registered says "(submitted by smd.102)" instead of a path.
            case "path": detail.plistPath = value.hasPrefix("/") ? value : nil
            case "program": detail.program = value
            case "run interval": detail.startInterval = value.split(separator: " ").first.flatMap { Int($0) }
            case "pid": detail.state.pid = Int(value).flatMap { $0 > 0 ? $0 : nil }
            case "last exit code": detail.state.lastExit = Int(value)
            case "properties":
                let flags = value.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                detail.runAtLoad = flags.contains("runatload")
                detail.keepAlive = flags.contains("keepalive")
            default: break
            }
        }
        if let arguments {
            if detail.program == nil { detail.program = arguments.first }
            detail.arguments = Array(arguments.dropFirst())
        }
        return detail
    }
}

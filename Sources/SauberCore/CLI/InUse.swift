import Darwin
import Foundation

/// The last check before the command line removes anything: is a program that is running
/// right now using it? The app's sections look for this themselves while the user watches.
/// `sauber clean --yes` and the weekly scan have nobody watching, and a scan can take a
/// minute, so the running programs are listed again and what they use is left alone.
public enum InUse {
    /// The command lines of the running programs, or nil when they cannot be listed. A
    /// stand-in system (tests, the demo) has no programs of its own.
    public static func runningCommands(_ env: SystemEnvironment) async -> [String]? {
        guard !env.isDemo, env.isRealRoot else { return [] }
        let ps = URL(fileURLWithPath: "/bin/ps")
        guard let output = try? await ProcessRunner.run(ps, ["-axww", "-o", "args="], timeout: 30), output.ok
        else { return nil }
        let lines = output.text.split(whereSeparator: \.isNewline).map(String.init)
        // This program is running, so an empty list is not an answer.
        return lines.isEmpty ? nil : lines
    }

    /// Takes out of `requests` what a running program was started from or names in its
    /// arguments, and Gradle's folder while Gradle runs. What is held back comes with the
    /// reason. With `running` nil nothing can be ruled out, so everything Sauber would
    /// remove itself is held back; a tool that cleans its own cache looks after itself.
    static func check(
        _ requests: [CleanRequest], running: [String]?, env: SystemEnvironment
    ) -> (free: [CleanRequest], held: [CleanOutcome]) {
        // One text to search, a program to a line. Mac disks ignore case, so it does too.
        let text = running.map { "\n" + $0.joined(separator: "\n").lowercased() + "\n" }
        let bytes = text.map { Array($0.utf8) }
        let gradleRuns = text?.contains("org.gradle.") ?? true
        let gradleHome = env.expand("~/.gradle").standardizedFileURL.path.lowercased()

        var free: [CleanRequest] = []
        var held: [CleanOutcome] = []
        for var request in requests {
            guard !request.method.isCommand else {
                free.append(request)
                continue
            }
            func hold(_ why: String) {
                held.append(CleanOutcome(id: request.id, section: request.section, title: request.title, skipped: why))
            }
            guard let bytes else {
                hold("Sauber could not list the running programs")
                continue
            }
            if gradleRuns, request.paths.contains(where: { isAt($0, orBelow: gradleHome) }) {
                hold("Gradle is running")
                continue
            }
            let unused = request.paths.filter { !names($0, in: bytes) }
            let used = request.paths.count - unused.count
            if used > 0 {
                hold(unused.isEmpty
                    ? "a running program is using it"
                    : "\(ByteFormat.count(used)) of \(ByteFormat.count(request.paths.count)) are used by a running program")
            }
            guard used == 0 || !unused.isEmpty else { continue }
            request.paths = unused
            free.append(request)
        }
        return (free, held)
    }

    private static func isAt(_ url: URL, orBelow folder: String) -> Bool {
        let path = url.standardizedFileURL.path.lowercased()
        return path == folder || path.hasPrefix(folder + "/")
    }

    /// Whether a command line names `url` or something in it. The path must end where a
    /// path can end: "…/com.example.app" is not named by "…/com.example.app2".
    ///
    /// A Mac under load runs thousands of programs and a clean can have hundreds of paths,
    /// so this compares bytes, not characters.
    private static func names(_ url: URL, in text: [UInt8]) -> Bool {
        let spelled = Set([url.standardizedFileURL.path, url.resolvingSymlinksInPath().path].map { $0.lowercased() })
        return spelled.contains { path in
            let wanted = Array(path.utf8)
            return text.withUnsafeBytes { all in
                guard let base = all.baseAddress else { return false }
                var from = 0
                while let found = memmem(base + from, all.count - from, wanted, wanted.count) {
                    let end = base.distance(to: UnsafeRawPointer(found)) + wanted.count
                    if end == all.count || endsPath.contains(all[end]) { return true }
                    from = end
                }
                return false
            }
        }
    }

    /// What may come right after a path in a command line.
    private static let endsPath = Set("/ \n\t\"':;,".utf8)
}

import Foundation

/// What a command-line tool said and how it ended.
public struct ProcessOutput: Sendable {
    public let status: Int32
    public let stdout: Data
    public let stderr: Data

    public init(status: Int32, stdout: Data, stderr: Data) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }

    public var ok: Bool { status == 0 }
    public var text: String { String(decoding: stdout, as: UTF8.self) }
    public var errorText: String { String(decoding: stderr, as: UTF8.self) }
    /// stdout without the trailing line break.
    public var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

public enum ProcessRunnerError: Error, Sendable, CustomStringConvertible {
    case cannotStart(String)
    case timedOut(String)

    public var description: String {
        switch self {
        case .cannotStart(let why): L("could not start: \(why)")
        case .timedOut(let what): L("\(what) took too long and was stopped")
        }
    }
}

/// Runs a program with a list of arguments. There is no shell in between, so nothing in an
/// argument is ever interpreted.
public enum ProcessRunner {
    public static func run(
        _ executable: URL,
        _ arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil,
        timeout: TimeInterval = 60,
        input: Data? = nil
    ) async throws -> ProcessOutput {
        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ProcessOutput, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        cont.resume(returning: try runBlocking(
                            executable, arguments, environment: environment, currentDirectory: currentDirectory,
                            timeout: timeout, input: input, box: box))
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            box.terminate()
        }
    }

    /// The same, on the calling thread. For code that is already off the main thread.
    public static func runBlocking(
        _ executable: URL,
        _ arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil,
        timeout: TimeInterval = 60,
        input: Data? = nil
    ) throws -> ProcessOutput {
        try runBlocking(
            executable, arguments, environment: environment, currentDirectory: currentDirectory,
            timeout: timeout, input: input, box: ProcessBox())
    }

    /// An app opened from Finder gets a bare PATH, so tools that call other tools (npm needs
    /// node) would not find them. This adds the usual places.
    static let defaultEnvironment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var path = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin"] where !path.contains(dir) {
            path.append(dir)
        }
        env["PATH"] = path.joined(separator: ":")
        // Finder gives none either, and some tools (CocoaPods) refuse to work without UTF-8.
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }()

    private static func runBlocking(
        _ executable: URL, _ arguments: [String], environment: [String: String]?, currentDirectory: URL?,
        timeout: TimeInterval, input: Data?, box: ProcessBox
    ) throws -> ProcessOutput {
        // The App Store's Sauber starts no other program. Whatever asks is told so here,
        // in one place, and goes on as it does when a tool is not installed.
        guard Edition.current.has(.tools) else { throw ProcessRunnerError.cannotStart(L("this edition of Sauber starts no other program")) }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment ?? defaultEnvironment
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let stdin = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.cannotStart("\(executable.lastPathComponent): \(error.localizedDescription)")
        }
        box.set(process)

        if let input {
            stdin.fileHandleForWriting.write(input)
            try? stdin.fileHandleForWriting.close()
        }

        // Read both pipes while the program runs, or a chatty one fills a pipe and stalls.
        let collected = Collected()
        let group = DispatchGroup()
        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                collected.set(data, isOut: isOut)
                group.leave()
            }
        }

        let timer = DispatchWorkItem { box.timeOut() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        process.waitUntilExit()
        timer.cancel()
        // A program can leave a child behind that keeps the pipes open (a build daemon).
        // Take what has arrived rather than waiting for it forever.
        _ = group.wait(timeout: .now() + 5)

        if box.didTimeOut {
            throw ProcessRunnerError.timedOut(executable.lastPathComponent)
        }
        return ProcessOutput(status: process.terminationStatus, stdout: collected.out, stderr: collected.err)
    }
}

private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var timedOut = false
    private var cancelled = false

    func set(_ p: Process) {
        lock.lock()
        process = p
        let stop = cancelled
        lock.unlock()
        if stop { p.terminate() }
    }

    func terminate() {
        lock.lock()
        cancelled = true
        let p = process
        lock.unlock()
        stop(p)
    }

    func timeOut() {
        lock.lock()
        timedOut = true
        let p = process
        lock.unlock()
        stop(p)
    }

    /// Asks the program to end, and ends it if it has not after a few seconds.
    private func stop(_ p: Process?) {
        guard let p, p.isRunning else { return }
        p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }
}

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var outData = Data()
    private var errData = Data()

    func set(_ data: Data, isOut: Bool) {
        lock.lock()
        if isOut { outData = data } else { errData = data }
        lock.unlock()
    }

    var out: Data {
        lock.lock()
        defer { lock.unlock() }
        return outData
    }

    var err: Data {
        lock.lock()
        defer { lock.unlock() }
        return errData
    }
}

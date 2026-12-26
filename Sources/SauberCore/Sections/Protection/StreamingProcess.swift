import Foundation

/// Runs a program and hands over what it prints line by line while it is still running, for
/// tools that work for minutes. There is no shell in between. Cancelling the task stops the
/// program.
enum StreamingProcess {
    /// Runs `executable` and calls `onLine` for every line of its output and its errors, in
    /// the order they arrive. Returns the exit status, or 128 plus the signal's number if a
    /// signal ended it, as a shell does. A `timeout` of nil lets it run until it ends or the
    /// task is cancelled. With `leavesCloudFiles` the program cannot make iCloud download a
    /// file that is only kept there: reading one fails instead.
    static func run(
        _ executable: URL,
        _ arguments: [String],
        timeout: TimeInterval? = nil,
        leavesCloudFiles: Bool = false,
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> Int32 {
        let handle = Handle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        continuation.resume(returning: try runBlocking(
                            executable, arguments, timeout: timeout, leavesCloudFiles: leavesCloudFiles, handle: handle, onLine: onLine))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            handle.stop()
        }
    }

    private static func runBlocking(
        _ executable: URL, _ arguments: [String], timeout: TimeInterval?, leavesCloudFiles: Bool, handle: Handle,
        onLine: @Sendable (String) -> Void
    ) throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // One pipe for both streams keeps the lines in the order the program wrote them.
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            if leavesCloudFiles { try runLeavingCloudFiles(process) } else { try process.run() }
        } catch {
            throw ProcessRunnerError.cannotStart("\(executable.lastPathComponent): \(error.localizedDescription)")
        }
        handle.set(process)

        var timer: DispatchWorkItem?
        if let timeout {
            let item = DispatchWorkItem { handle.timeOut() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
            timer = item
        }

        // Read on this thread until the program closes its end of the pipe.
        var pending = Data()
        let reader = pipe.fileHandleForReading
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                onLine(line.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
            }
        }
        if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }

        process.waitUntilExit()
        timer?.cancel()
        if handle.didTimeOut { throw ProcessRunnerError.timedOut(executable.lastPathComponent) }
        // A signal's number alone could be mistaken for an exit status of the same value.
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    /// Starts the program while downloads of iCloud files are switched off for this process.
    /// A new program inherits that setting and keeps it; ours is put back at once.
    private static func runLeavingCloudFiles(_ process: Process) throws {
        try policyLock.withLock {
            let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
            let before = getiopolicy_np(type, IOPOL_SCOPE_PROCESS)
            guard before >= 0, setiopolicy_np(type, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
                throw ProcessRunnerError.cannotStart(L("macOS did not let Sauber keep iCloud files from being downloaded"))
            }
            defer { _ = setiopolicy_np(type, IOPOL_SCOPE_PROCESS, before) }
            try process.run()
        }
    }

    private static let policyLock = NSLock()

    /// Lets the cancellation handler and the timer reach the running program from another
    /// thread. `Process` is not Sendable, so the box guards it with a lock and is marked
    /// unchecked: every access to the process goes through that lock.
    private final class Handle: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var stopped = false
        private var timedOut = false

        func set(_ p: Process) {
            lock.lock()
            process = p
            let stop = stopped
            lock.unlock()
            if stop { end(p) }
        }

        func stop() {
            lock.lock()
            stopped = true
            let p = process
            lock.unlock()
            if let p { end(p) }
        }

        /// Asks the program to end, and ends it if it has not after a few seconds.
        private func end(_ p: Process) {
            guard p.isRunning else { return }
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }

        func timeOut() {
            lock.lock()
            timedOut = true
            lock.unlock()
            stop()
        }

        var didTimeOut: Bool {
            lock.lock()
            defer { lock.unlock() }
            return timedOut
        }
    }
}

import Darwin
import Foundation

/// Sauber holds code for Apple silicon and for Intel. macOS picks the right half, except when
/// an Intel program starts a universal one on an Apple silicon Mac: then it runs the Intel
/// half too, slower and through Rosetta, and warns that Sauber will not open in macOS 28.
/// An agent's program that is made for Intel only does this to `sauber mcp`.
public enum NativeCode {
    /// Marks the second start, so that a Mac that will not switch is not asked forever.
    static let marker = "SAUBER_NATIVE_TRIED"

    /// Whether this program runs through Rosetta.
    public static var isTranslated: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0) == 0 && value == 1
    }

    /// Starts this program again as Apple silicon code, in its own place: the same process,
    /// arguments, input and output. Returns only when there is nothing to do or it cannot be
    /// done, and then the program simply goes on as it is. Call it before anything else.
    public static func switchIfTranslated() {
        guard isTranslated, getenv(marker) == nil else { return }
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&path, &size) == 0 else { return }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return }
        defer { posix_spawnattr_destroy(&attributes) }
        var preference = CPU_TYPE_ARM64
        var count = 0
        guard posix_spawnattr_setbinpref_np(&attributes, 1, &preference, &count) == 0, count == 1,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC)) == 0
        else { return }
        setenv(marker, "1", 1)
        // With SETEXEC this returns only if it failed.
        _ = posix_spawn(nil, path, nil, &attributes, CommandLine.unsafeArgv, environ)
    }

    /// Takes the mark away again, so that programs Sauber starts do not see it.
    public static func forgetSwitch() { unsetenv(marker) }
}

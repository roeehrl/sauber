import Darwin
import Foundation

/// As much of a `.gitignore` as it takes to answer one question: does it list this folder?
/// Whatever it cannot read for certain counts as "no", so a folder that may be source is
/// never taken for build output.
struct DiskMapIgnoreFile: Sendable {
    private struct Line: Sendable {
        var pattern: String
        /// A "!" line, which brings something back.
        var negated: Bool
        /// The pattern is a path from the file's own folder, not just a name.
        var anchored: Bool
    }

    /// The folder the file is in.
    private let base: String
    private let lines: [Line]

    init(base: String, text: String) {
        self.base = base
        lines = text.split(whereSeparator: \.isNewline).compactMap { raw in
            var p = raw.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty, !p.hasPrefix("#") else { return nil }
            let negated = p.hasPrefix("!")
            if negated { p.removeFirst() }
            for ending in ["/**", "/*", "/"] where p.hasSuffix(ending) && p.count > ending.count {
                p.removeLast(ending.count)
                break
            }
            var anchored = p.contains("/")
            if p.hasPrefix("/") { p.removeFirst() }
            if p.hasPrefix("**/") {
                p.removeFirst(3)
                anchored = p.contains("/")
            }
            return p.isEmpty ? nil : Line(pattern: p, negated: negated, anchored: anchored)
        }
    }

    /// Reads the file in a folder. Nil when there is none, or it is unreasonably big.
    private init?(in folder: String) {
        let path = folder + "/.gitignore"
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= 512_000,
              let text = try? String(contentsOfFile: path, encoding: .utf8)
        else { return nil }
        self.init(base: folder, text: text)
    }

    /// True when the file lists the folder, false when it brings it, or something in it,
    /// back, and nil when it says nothing about it.
    func lists(folder: String) -> Bool? {
        guard folder.hasPrefix(base + "/") else { return nil }
        let relative = String(folder.dropFirst(base.count + 1))
        let name = DiskMapEntry.lastName(relative)
        var answer: Bool?
        for line in lines {
            if line.negated, line.pattern.hasPrefix(relative + "/") || line.pattern.hasPrefix(name + "/") {
                // Something inside the folder is under version control.
                answer = false
            } else if line.anchored
                ? fnmatch(line.pattern, relative, FNM_PATHNAME) == 0 : fnmatch(line.pattern, name, 0) == 0 {
                answer = !line.negated
            }
        }
        return answer
    }

    /// Whether the `.gitignore` files between `top` and a folder list it. The one closest to
    /// the folder has the last word.
    static func ignores(folder: String, below top: String) -> Bool {
        var at = (folder as NSString).deletingLastPathComponent
        while at.hasPrefix(top + "/") {
            if let answer = DiskMapIgnoreFile(in: at)?.lists(folder: folder) { return answer }
            // Nothing above a repository's own folder applies to it.
            var st = stat()
            if lstat(at + "/.git", &st) == 0 { return false }
            at = (at as NSString).deletingLastPathComponent
        }
        return false
    }
}

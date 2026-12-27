import Foundation

/// What the app sends to the helper: one of its fixed tasks, or the question "which version
/// are you?". There is nothing else it can be asked.
public enum HelperRequest: Codable, Sendable, Equatable {
    case version
    case task(HelperTask)
}

/// The helper's whole surface: one method. The request is an encoded `HelperRequest`, the
/// answer an encoded `HelperReply`. For `.version` the reply's `output` is the version.
@objc(SauberHelperXPC)
public protocol SauberHelperXPC {
    func handle(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
}

/// How requests and replies are written for the trip between the app and the helper.
public enum HelperWire {
    /// A request is a few hundred bytes. Anything much larger is not from Sauber.
    public static let maximumRequestBytes = 16 * 1024
    /// What a task printed is cut to this, so a reply always fits in one message.
    public static let maximumOutputBytes = 4 * 1024 * 1024

    public enum WireError: Error, Sendable, Equatable, CustomStringConvertible {
        case tooLarge
        case unreadable

        public var description: String {
            switch self {
            case .tooLarge: "The request is too large"
            case .unreadable: "The request is not one the helper tool knows"
            }
        }
    }

    public static func encode(_ request: HelperRequest) throws -> Data {
        try JSONEncoder().encode(request)
    }

    public static func decodeRequest(_ data: Data) throws -> HelperRequest {
        guard data.count <= maximumRequestBytes else { throw WireError.tooLarge }
        do {
            return try JSONDecoder().decode(HelperRequest.self, from: data)
        } catch {
            throw WireError.unreadable
        }
    }

    public static func encode(_ reply: HelperReply) -> Data {
        var reply = reply
        reply.output = clipped(reply.output)
        return (try? JSONEncoder().encode(reply)) ?? Data(#"{"ok":false,"output":"The reply could not be written","bytes":0}"#.utf8)
    }

    public static func decodeReply(_ data: Data) throws -> HelperReply {
        do {
            return try JSONDecoder().decode(HelperReply.self, from: data)
        } catch {
            throw WireError.unreadable
        }
    }

    /// The start of a long text, cut at a character boundary.
    static func clipped(_ text: String) -> String {
        guard text.utf8.count > maximumOutputBytes else { return text }
        return String(decoding: text.utf8.prefix(maximumOutputBytes), as: UTF8.self) + "\n…"
    }
}

public extension HelperTask {
    /// The commands the helper runs for this task, as the user would type them. Screens show
    /// them as the evidence for what a button does. Empty for the tasks the helper does with
    /// its own code.
    var commandLines: [String] {
        switch self {
        case .thinLocalSnapshots: ["tmutil thinlocalsnapshots / \(HelperExecutor.thinPurgeAmount) 4"]
        case .listLocalSnapshots: ["tmutil listlocalsnapshots /"]
        case .flushDNSCache: ["dscacheutil -flushcache", "killall -HUP mDNSResponder"]
        case .reindexSpotlight: ["mdutil -E /"]
        case .verifyStartupDisk: ["diskutil verifyVolume /"]
        case .resetHomePermissions(let uid): ["diskutil resetUserPermissions / \(uid)"]
        case .dumpBackgroundItems: ["sfltool dumpbtm"]
        case .setSystemDaemon(let label, true):
            ["launchctl enable system/\(label)", "launchctl bootstrap system /Library/LaunchDaemons/\(label).plist"]
        case .setSystemDaemon(let label, false):
            ["launchctl disable system/\(label)", "launchctl bootout system/\(label)"]
        case .measureSystemJunk, .cleanSystemJunk, .removeSystemLeftover, .trashApplication: []
        }
    }

    /// How long the helper lets the task run before it stops it.
    var timeout: TimeInterval {
        switch self {
        case .verifyStartupDisk: 1800
        case .resetHomePermissions: 900
        case .thinLocalSnapshots, .cleanSystemJunk, .removeSystemLeftover, .trashApplication: 600
        case .measureSystemJunk: 300
        case .reindexSpotlight, .dumpBackgroundItems: 120
        case .listLocalSnapshots, .flushDNSCache, .setSystemDaemon: 60
        }
    }
}

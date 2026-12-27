import Foundation

/// Sauber's text in the user's language.
///
/// The English text in the code is the key. `Localization/Localizable.xcstrings` holds the
/// translations; `scripts/strings.sh` compiles them into `Localization/compiled`, and the
/// build puts those folders into the app. Text that is not translated stays English.
public enum Localization {
    /// The languages Sauber is translated into, as the folders are named.
    public static let languages = ["en", "de", "es", "fr", "it", "ja", "pt-BR", "ru", "zh-Hans"]

    /// Set to a language ("de") to run in it whatever the Mac is set to.
    public static let override = "SAUBER_LANGUAGE"

    /// The folder with the translations and the language chosen from it.
    static let chosen: (bundle: Bundle?, locale: Locale) = {
        let environment = ProcessInfo.processInfo.environment
        guard let root = roots().first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("en.lproj").path) }) else {
            return (nil, Locale(identifier: "en"))
        }
        let available = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }
        let wanted: [String] = if let forced = environment[override], !forced.isEmpty {
            [forced]
        } else if isTesting {
            // Tests read the text as it is written in the code.
            ["en"]
        } else {
            Locale.preferredLanguages
        }
        let language = Bundle.preferredLocalizations(from: available, forPreferences: wanted).first ?? "en"
        return (Bundle(url: root.appendingPathComponent(language + ".lproj")), Locale(identifier: language))
    }()

    /// The language in use: "en", "de", …
    public static var language: String { chosen.locale.identifier }

    /// What goes between two sentences that follow each other: a space, and nothing in
    /// Japanese and Chinese, which put none after a full stop.
    public static var gap: String { ["ja", "zh-Hans"].contains(language) ? "" : " " }

    private static var isTesting: Bool {
        let name = ProcessInfo.processInfo.processName
        return name.contains("xctest") || name.contains("swiftpm-testing") || NSClassFromString("XCTestCase") != nil
    }

    /// Where the translations can be: in the app, beside the command inside the app, and,
    /// for a build straight from the source, in the repository.
    private static func roots() -> [URL] {
        var roots = [Bundle.main.resourceURL].compactMap { $0 }
        if let program = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            // Sauber.app/Contents/Resources/bin/sauber
            roots.append(program.deletingLastPathComponent().deletingLastPathComponent())
        }
        #if DEBUG
        // Sources/SauberCore/Support/Localized.swift
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { repository.deleteLastPathComponent() }
        roots.append(repository.appendingPathComponent("Localization/compiled"))
        #endif
        return roots
    }
}

/// The text in the user's language. Write the English as it should read, with values put in
/// as usual: `L("Merged into \(name)")`. Put a count in as a number, `L("\(files) files")`,
/// so that each language can use its own forms for one and for many.
///
/// Where English uses one word for two things ("Clear" the button, "Clear" the verdict), the
/// second gets a key that says which it is, `L("Clear (nothing wrong)")`, and
/// `Localization/english.json` says how it reads in English.
public func L(_ text: String.LocalizationValue) -> String {
    guard let bundle = Localization.chosen.bundle else { return String(localized: text, locale: Localization.chosen.locale) }
    return String(localized: text, bundle: bundle, locale: Localization.chosen.locale)
}

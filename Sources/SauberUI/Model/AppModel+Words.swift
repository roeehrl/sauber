import Foundation
import SauberCore

// What the Overview and the menu bar popover both say about a clean and about the weekly
// scan, in one place so they never disagree.

extension CleanSummary {
    /// What was left alone or could not be cleared, and the first reason, or nil when
    /// everything went.
    var remarks: String? {
        let skipped = outcomes.filter { $0.skipped != nil }
        let failed = outcomes.filter { !$0.failures.isEmpty }
        // Some reasons are whole sentences that end with a full stop of their own.
        func trimmed(_ why: String) -> String { why.trimmingCharacters(in: ["."]) }
        var parts: [String] = []
        if let first = skipped.first, let why = first.skipped {
            parts.append(skipped.count == 1
                ? L("\(first.title) was left alone: \(trimmed(why)).")
                : L("\(skipped.count) things were left alone, the first because \(trimmed(why))."))
        }
        if let first = failed.first, let why = first.failures.first {
            parts.append(failed.count == 1
                ? L("\(first.title) could not be cleared: \(trimmed(why)).")
                : L("\(failed.count) things could not be cleared, the first because \(trimmed(why))."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: Localization.gap)
    }
}

extension AppModel {
    // MARK: - Before a clean

    /// What a clean does with what it removes, as Settings has it.
    var cleanConsequence: String {
        let builds = developer.groups.first { $0.id == .buildFolders }?.rows
            .contains { developer.selection(of: $0) != .nothing } ?? false
        // Whole sentences, so that each language can put the build folders where they belong.
        return switch (settings.value.cacheRemoval == .trash, builds) {
        case (true, true): L("Caches, build folders and your own files all go to the Trash. The space is free once you empty it.")
        case (true, false): L("Caches and your own files all go to the Trash. The space is free once you empty it.")
        case (false, true): L("Caches and build folders are deleted. Your own files go to the Trash.")
        case (false, false): L("Caches are deleted. Your own files go to the Trash.")
        }
    }

    /// The question asked before rows that hold data are removed.
    static let dataQuestion = L("Remove data that cannot be recreated?")

    /// The rows the question is about, by name.
    var dataWarning: String {
        let names = selectedRowsHoldingData.map(\.title).joined(separator: ", ")
        return L("You selected \(names). Sauber never selects these for you, because they hold data.")
    }

    // MARK: - After a clean

    /// What became of what the last clean removed, in a sentence.
    var cleanedWhereTo: String {
        guard let cleanSummary, cleanSummary.removedItems > 0 || cleanSummary.freedBytes > 0 else { return L("Nothing was removed.") }
        switch cleanFate {
        case .deleted: return L("Nothing went to the Trash, because everything cleared can be rebuilt or downloaded again.")
        case .deletedWithData: return L("Nothing went to the Trash.")
        case .ownFilesInTrash: return L("Your own files went to the Trash, so you can put them back.")
        case .allInTrash:
            // What a tool or the helper clears is deleted, whatever the setting says.
            return trashedBytes < cleanSummary.freedBytes
                ? L("\(size(trashedBytes)) of it is in the Trash and takes up space until you empty it. The rest was deleted.")
                : L("What was cleared is in the Trash. The space is free once you empty it.")
        }
    }

    // MARK: - The weekly scan

    /// The weekly scan that ran since Sauber last looked, in a line: when it ran, what it
    /// found or cleared, and what it could not remove. Nil when there is none.
    var scheduledScanNote: String? {
        guard let record = scheduledScan else { return nil }
        let when = Fmt.dayAndTime(record.result.date, now: context.env.now())
        // "Weekly scan, yesterday: …"
        let day = when.prefix(1).lowercased() + when.dropFirst()
        var parts: [String] = []
        if let cleaned = record.cleaned, !cleaned.dryRun {
            parts.append(L("\(size(cleaned.freedBytes)) was cleared."))
            if let remarks = cleaned.remarks { parts.append(remarks) }
        } else if record.result.safeBytes > 0 {
            parts.append(L("\(size(record.result.safeBytes)) was safe to clear."))
        } else {
            parts.append(L("Nothing was safe to clear."))
        }
        return L("Weekly scan, \(day): \(parts.joined(separator: Localization.gap))")
    }
}

import Foundation

/// Who this build is. Guitar Modeller (3.0) is the new name of Neck Modeller (2.x), which grew out of Fretboard
/// Modeller (1.x). The first time it runs it copies the older app's saved files and preferences across, leaving the
/// originals as they were.
enum AppIdentity {
    static let name = "Guitar Modeller"
    /// Folder under ~/Library/Application Support.
    static let supportFolder = "Guitar Modeller"
    /// The older apps' folders and preferences, newest first.
    private static let previous = [(folder: "Neck Modeller", preferences: "local.neck.modeller"),
                                   (folder: "Fretboard Modeller", preferences: "local.fretboard.modeller")]
    static let defaults = UserDefaults.standard
    /// Shown in G-code and STL headers, and to SwarfGRBL as where files came from.
    static let header = "Guitar Modeller"

    /// Copies what an earlier version saved, the first time. A file or setting already here is never replaced, and
    /// the older app's own are never changed.
    static func migrateFromEarlierNames() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        for file in ["defaults.json", "bodies.json"] {
            let new = base.appendingPathComponent(supportFolder + "/" + file)
            guard !fm.fileExists(atPath: new.path),
                  let old = previous.map({ base.appendingPathComponent($0.folder + "/" + file) })
                      .first(where: { fm.fileExists(atPath: $0.path) }) else { continue }
            try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: old, to: new)
        }
        let migrated = "migratedFromEarlierNames"
        guard !defaults.bool(forKey: migrated) else { return }
        defaults.set(true, forKey: migrated)
        for old in previous {
            guard let settings = defaults.persistentDomain(forName: old.preferences) else { continue }
            for (key, value) in settings where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        }
    }
}

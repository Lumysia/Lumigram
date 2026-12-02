import Foundation

/// Names and timing of Lumigram's encrypted backups.
public enum LumigramBackups {
    /// How many automatic backups each place keeps.
    public static let kept = 3
    public static let interval: Double = 7 * 24 * 60 * 60

    private static let prefix = "Lumigram Backup "
    private static let suffix = ".pgp"

    private static let format: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    /// "Lumigram Backup 2026-12-02 17.30.05.pgp": UTC, so names sort by time.
    public static func name(at date: Date) -> String {
        return self.prefix + self.format.string(from: date) + self.suffix
    }

    public static func isBackup(_ name: String) -> Bool {
        return self.date(name) != nil
    }

    /// When a backup was made, from its name.
    public static func date(_ name: String) -> Date? {
        guard name.hasPrefix(self.prefix), name.hasSuffix(self.suffix) else {
            return nil
        }
        return self.format.date(from: String(name.dropFirst(self.prefix.count).dropLast(self.suffix.count)))
    }

    /// Backups among `names` beyond the newest `kept`.
    public static func surplus(_ names: [String]) -> [String] {
        return Array(names.filter(self.isBackup).sorted(by: >).dropFirst(self.kept))
    }

    public static func isDue(last: Double?, now: Double) -> Bool {
        return now - (last ?? 0.0) >= self.interval
    }
}

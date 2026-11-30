import Foundation

/// "I verified your key": the note a phone sends after scanning the other phone's QR code, signed in the clear (and
/// encrypted in an encrypted chat). Its last line is a MAC under a one-time secret that only the scanned screen
/// showed, so the phone that showed the code can tell a real scan from a note anyone holding the signing key wrote.
public struct LumigramVerifyNote: Equatable {
    public static let marker = "✅ Lumigram: key verified"

    /// The key that was verified (the shown phone's).
    public var shown: String
    /// The key that verified it (the scanner's).
    public var scanner: String
    public var mac: String?

    public init(shown: String, scanner: String, mac: String?) {
        self.shown = shown
        self.scanner = scanner
        self.mac = mac
    }

    public var text: String {
        return ([Self.marker, self.shown, self.scanner] + [self.mac].compactMap { $0 }).joined(separator: "\n")
    }

    /// The note in a signed text, nil when it isn't one.
    public init?(_ signedText: String) {
        let lines = signedText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count == 3 || lines.count == 4, lines[0] == Self.marker, !lines[1].isEmpty, !lines[2].isEmpty else {
            return nil
        }
        self.shown = lines[1]
        self.scanner = lines[2]
        self.mac = lines.count == 4 ? lines[3] : nil
    }
}

/// The one-time secrets this phone put in its QR codes, in memory, each good for `lifetime` after it was shown and
/// once: a note with a matching MAC proves someone scanned that screen.
public final class LumigramVerifySecrets {
    public static let shared = LumigramVerifySecrets()
    public static let lifetime: TimeInterval = 15 * 60

    private struct Pending {
        let secret: String
        let shown: String
        let issued: Date
    }

    private let lock = NSLock()
    private let now: () -> Date
    private var pending: [String: Pending] = [:]

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// The QR code for `chat` now shows `secret`, with our key `shown`.
    public func issue(account: Int64, chat: Int64, secret: String, shown: String) {
        self.lock.lock()
        self.pending["\(account):\(chat)"] = Pending(secret: secret, shown: shown, issued: self.now())
        self.lock.unlock()
    }

    /// Whether `note` (from them, in this chat) carries a MAC under our pending secret for our current key `own`,
    /// their current key being `theirs`. `check` computes the MAC check (secret, scanner, shown, mac).
    public func proves(_ note: LumigramVerifyNote, account: Int64, chat: Int64, own: String, theirs: String, check: (String, String, String, String) -> Bool) -> Bool {
        self.lock.lock()
        let entry = self.pending["\(account):\(chat)"]
        self.lock.unlock()
        guard let entry, let mac = note.mac, -entry.issued.timeIntervalSince(self.now()) <= Self.lifetime, entry.shown == own, note.shown == own, note.scanner == theirs else {
            return false
        }
        return check(entry.secret, note.scanner, note.shown, mac)
    }

    /// The secret was used: it proves nothing again.
    public func use(account: Int64, chat: Int64) {
        self.lock.lock()
        self.pending["\(account):\(chat)"] = nil
        self.lock.unlock()
    }
}

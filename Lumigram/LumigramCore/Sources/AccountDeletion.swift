import Foundation

/// The "Delete My Account / If Away For" period of the Privacy Checkup. Telegram deletes an account that was
/// never opened within the period, chats included, so the longest one is suggested.
public enum AccountDeletionCheckup {
    /// Telegram's longest choice, two years, in seconds as the server stores it.
    public static let suggestedSeconds: Int32 = 730 * 24 * 60 * 60

    /// A period of at least the suggestion needs no change.
    public static func matches(_ seconds: Int32) -> Bool {
        return seconds >= self.suggestedSeconds
    }

    /// The months Telegram's own privacy screen shows for a period (365 days is 12, 548 is 18, 730 is 24).
    public static func months(_ seconds: Int32) -> Int32 {
        return max(1, seconds / (60 * 60 * 24 * 30))
    }
}

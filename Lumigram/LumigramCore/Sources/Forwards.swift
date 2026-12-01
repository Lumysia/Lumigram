import Foundation
import LumigramBase

public enum LumigramForwards {
    /// The name line of a forwarded message's header: the original sender's signature, with the date the message was
    /// first sent added when that setting is on.
    public static func headerSignature(_ signature: String?, date: @autoclosure () -> String) -> String? {
        guard LumigramSettings.shared[.forwardDates] else {
            return signature
        }
        return [signature, date()].compactMap { $0 }.joined(separator: ", ")
    }
}

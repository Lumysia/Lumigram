import Foundation
import UIKit
import TelegramPresentationData
import TelegramCore
import AccountContext
import LumigramCore

public struct LumigramInfoRow {
    public let label: String
    public let text: String
    public let copyable: Bool
    let action: (() -> Void)?

    public init(label: String, text: String, copyable: Bool = true) {
        self.init(label: label, text: text, copyable: copyable, action: nil)
    }

    init(label: String, text: String, copyable: Bool, action: (() -> Void)?) {
        self.label = label
        self.text = text
        self.copyable = copyable
        self.action = action
    }

    /// What a tap on the row does: its own action, else copying the text when it is copyable.
    public var tap: (() -> Void)? {
        if let action = self.action {
            return action
        }
        let text = self.text
        return self.copyable ? { UIPasteboard.general.string = text } : nil
    }
}

/// Extra rows for a user's profile: the user id, the data center that holds
/// their profile photo, the estimated registration month, mutual-contact status,
/// and the chat's privacy (encryption, Invisible Ink, Hide Previews).
public func lumigramUserInfoRows(context: AccountContext, peerId: EnginePeer.Id, userId: Int64, datacenterId: Int?, isMutualContact: Bool, strings: PresentationStrings) -> [LumigramInfoRow] {
    let lumigramStrings = LumigramStrings(strings)
    let privacy = lumigramPrivacyInfoRow(context: context, peerId: peerId, strings: lumigramStrings).map { [$0] } ?? []
    guard LumigramSettings.shared[.showUserInfo] else {
        return privacy
    }
    var rows = [LumigramInfoRow(label: lumigramStrings.userId, text: "\(userId)")]
    if let datacenterId {
        rows.append(LumigramInfoRow(label: lumigramStrings.dataCenter, text: "DC \(datacenterId)"))
    }
    if let date = lumigramEstimatedRegistrationDate(userId: userId) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: strings.baseLanguageCode)
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        rows.append(LumigramInfoRow(label: lumigramStrings.registered, text: "≈ " + formatter.string(from: date)))
    }
    if isMutualContact {
        rows.append(LumigramInfoRow(label: "", text: lumigramStrings.mutualContact, copyable: false))
    }
    return rows + privacy
}

/// A group's profile rows: its privacy; a tap opens the group's Privacy screen. Channels get none.
public func lumigramGroupInfoRows(context: AccountContext, peer: EnginePeer?, strings: PresentationStrings) -> [LumigramInfoRow] {
    switch peer {
    case let .channel(channel)?:
        guard case .group = channel.info else {
            return []
        }
    case .legacyGroup?:
        break
    default:
        return []
    }
    guard let peerId = peer?.id else {
        return []
    }
    return lumigramPrivacyInfoRow(context: context, peerId: peerId, strings: LumigramStrings(strings)).map { [$0] } ?? []
}

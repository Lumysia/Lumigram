import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import AccountContext
import PresentationDataUtils
import SettingsUI

private enum Audience: Int {
    case everybody
    case contacts
    case nobody

    init(_ settings: SelectivePrivacySettings) {
        switch settings {
        case .enableEveryone:
            self = .everybody
        case .enableContacts:
            self = .contacts
        case .disableEveryone:
            self = .nobody
        }
    }

    func title(_ strings: PresentationStrings) -> String {
        switch self {
        case .everybody:
            return strings.PrivacySettings_LastSeenEverybody
        case .contacts:
            return strings.PrivacySettings_LastSeenContacts
        case .nobody:
            return strings.PrivacySettings_LastSeenNobody
        }
    }
}

/// One privacy setting of the account and the audience Lumigram suggests for it.
private struct Check {
    let title: (PresentationStrings) -> String
    let current: (AccountPrivacySettings) -> SelectivePrivacySettings
    let suggested: Audience
}

private let checks = [
    Check(title: { $0.PrivacySettings_PhoneNumber }, current: { $0.phoneNumber }, suggested: .nobody),
    Check(title: { $0.PrivacySettings_LastSeen }, current: { $0.presence }, suggested: .contacts),
    Check(title: { $0.Privacy_ProfilePhoto }, current: { $0.profilePhoto }, suggested: .contacts),
    Check(title: { $0.Privacy_Bio }, current: { $0.bio }, suggested: .contacts),
    Check(title: { $0.Privacy_Birthday }, current: { $0.birthday }, suggested: .contacts),
    Check(title: { $0.Privacy_Forwards }, current: { $0.forwards }, suggested: .nobody),
    Check(title: { $0.Privacy_Calls }, current: { $0.voiceCalls }, suggested: .contacts),
    Check(title: { $0.Privacy_Calls_P2P }, current: { $0.voiceCallsP2P }, suggested: .nobody),
    Check(title: { $0.PrivacySettings_InviteItem }, current: { $0.groupInvitations }, suggested: .contacts),
]

private struct Entry: ItemListNodeEntry {
    enum Content: Equatable {
        case row(title: String, value: String)
        case footer(String)
    }

    let stableId: Int
    let content: Content

    var section: ItemListSectionId {
        return 0
    }

    static func <(lhs: Entry, rhs: Entry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        switch self.content {
        case let .row(title, value):
            let openSettings = arguments as! (() -> Void)
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: openSettings)
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

/// Lists who can see what on the account, next to what Lumigram suggests, and opens
/// Telegram's own privacy settings, where each one is changed.
func lumigramPrivacyCheckupScreen(context: AccountContext) -> ViewController {
    let settings = Promise<AccountPrivacySettings?>(nil)
    settings.set(context.engine.privacy.requestAccountPrivacySettings() |> map { Optional($0) })
    var pushImpl: ((ViewController) -> Void)?
    let openSettings: () -> Void = {
        let _ = (settings.get() |> take(1) |> deliverOnMainQueue).start(next: { current in
            pushImpl?(privacyAndSecurityController(context: context, initialSettings: current, updatedSettings: { updated in
                settings.set(.single(updated))
            }))
        })
    }
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, settings.get())
    |> map { presentationData, current -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = LumigramStrings(presentationData.strings)
        var entries = checks.enumerated().map { index, check -> Entry in
            let value: String
            if let current {
                let audience = Audience(check.current(current))
                value = audience.rawValue >= check.suggested.rawValue ? "\(audience.title(presentationData.strings)) ✓" : "\(audience.title(presentationData.strings)) → \(check.suggested.title(presentationData.strings))"
            } else {
                value = presentationData.strings.Channel_NotificationLoading
            }
            return Entry(stableId: index, content: .row(title: check.title(presentationData.strings), value: value))
        }
        entries.append(Entry(stableId: entries.count, content: .footer(strings.privacyCheckupFooter)))
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(strings.privacyCheckup), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, openSettings as Any))
    }
    let controller = ItemListController(context: context, state: signal)
    pushImpl = { [weak controller] viewController in
        controller?.push(viewController)
    }
    return controller
}

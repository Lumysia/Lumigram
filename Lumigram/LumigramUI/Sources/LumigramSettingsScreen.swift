import Foundation
import UIKit
import Intents
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import AccountContext
import PresentationDataUtils
import LumigramCore
import LumigramBase
import LumigramPGP
import LumigramText
import LumigramUIHooks

private let sourceCodeUrl = "https://github.com/Lumysia/Lumigram"

/// Screens a settings row opens.
private enum Screen: Equatable {
    case privacyCheckup
    case backup
    case encryptionKey
    case encryptionContacts
    case encryptionSearch
    /// Not a screen: Reset Encryption asks, then deletes.
    case encryptionReset
}

private struct Section {
    enum Row {
        case toggle(String, LumigramSettings.Key<Bool>)
        case choice(String, LumigramSettings.Key<Int>, value: Int)
        case link(String, url: String)
        case screen(String, Screen)
    }

    let header: String?
    let rows: [Row]
    let footer: String?
}

/// Every Lumigram setting, in screen order. A feature adds its rows here.
private func sections(_ strings: LumigramStrings) -> [Section] {
    // Hidden entirely where Apple's on-device model can't run.
    let onDeviceAI = LumigramOnDeviceModel.isSupported ? [Section(header: nil, rows: [.toggle(strings[.onDeviceAI], .onDeviceAI)], footer: strings[.onDeviceAIFooter])] : []
    return [
        Section(header: strings[.chatsHeader], rows: [
            .toggle(strings[.secondsInTimestamps], .secondsInTimestamps),
            .toggle(strings[.sendWithReturn], .sendWithReturn),
            .toggle(strings[.deletionEffect], .deletionEffect),
            .toggle(strings[.aiButton], .aiButton),
            .toggle(strings[.hideReactions], .hideReactions),
            .toggle(strings[.nextChannelSwipe], .nextChannelSwipe),
            .toggle(strings[.hideChannelBar], .hideChannelBar),
            .toggle(strings[.roundVideoRearCamera], .roundVideoRearCamera),
            .toggle(strings[.forwardWithoutNames], .forwardWithoutNames),
            .toggle(strings[.forwardDates], .forwardDates),
            .toggle(strings[.jumpToFirstMessage], .jumpToFirstMessage),
        ], footer: nil),
    ] + onDeviceAI + [
        Section(header: strings[.chatListHeader], rows: [.toggle(strings[.hideStories], .hideStories)], footer: strings[.appliesAfterRestart]),
        Section(header: strings[.profilesHeader], rows: [.toggle(strings[.showUserInfo], .showUserInfo)], footer: strings[.showUserInfoFooter]),
        Section(header: strings[.notificationsHeader], rows: [
            .toggle(strings[.silentPinnedNotifications], .silentPinnedNotifications),
            .toggle(strings[.silentMentionNotifications], .silentMentionNotifications),
        ], footer: strings[.notificationsFooter]),
        Section(header: strings[.privacyHeader], rows: [
            .toggle(strings[.hideInAppSwitcher], .hideInAppSwitcher),
            .toggle(strings[.keepChatsOutOfSiri], .keepChatsOutOfSiri),
            .toggle(strings[.cleanLinks], .cleanLinks),
            .toggle(strings[.stripFileMetadata], .stripFileMetadata),
            .toggle(strings[.linkPreviews], .linkPreviews),
            .toggle(strings[.confirmCalls], .confirmCalls),
            .screen(strings[.privacyCheckup], .privacyCheckup),
        ], footer: nil),
        Section(header: strings[.encryptionHeader], rows: [
            .screen(strings[.yourKey], .encryptionKey),
            .screen(strings[.contactsKeys], .encryptionContacts),
        ] + (LumigramSettings.shared[.encryptedSearch] ? [.screen(strings[.searchEncrypted], .encryptionSearch)] : []), footer: strings[.encryptionFooter]),
        Section(header: nil, rows: [
            .toggle(strings[.notificationText], .encryptedNotificationText),
            .toggle(strings[.searchEncrypted], .encryptedSearch),
            .toggle(strings[.strictDefault], .encryptionStrictDefault),
        ], footer: strings[.encryptionOptionsFooter]),
        Section(header: nil, rows: [.screen(strings[.resetEncryption], .encryptionReset)], footer: nil),
        Section(header: strings[.speedBoostHeader], rows: LumigramSpeedBoost.allCases.map { boost -> Section.Row in
            .choice(strings.speedBoost(boost), .speedBoost, value: boost.rawValue)
        }, footer: strings[.speedBoostFooter]),
        Section(header: nil, rows: [.screen(strings[.backup], .backup)], footer: nil),
        Section(header: nil, rows: [.toggle(strings[.settingsSync], .settingsSync)], footer: strings[.settingsSyncFooter]),
        Section(header: strings[.aboutHeader], rows: [.link(strings[.sourceCode], url: sourceCodeUrl)], footer: strings[.aboutFooter]),
    ]
}

private final class Arguments {
    let set: (LumigramSettings.Key<Bool>, Bool) -> Void
    let choose: (LumigramSettings.Key<Int>, Int) -> Void
    let openUrl: (String) -> Void
    let openScreen: (Screen) -> Void

    init(set: @escaping (LumigramSettings.Key<Bool>, Bool) -> Void, choose: @escaping (LumigramSettings.Key<Int>, Int) -> Void, openUrl: @escaping (String) -> Void, openScreen: @escaping (Screen) -> Void) {
        self.set = set
        self.choose = choose
        self.openUrl = openUrl
        self.openScreen = openScreen
    }
}

private struct Entry: ItemListNodeEntry {
    enum Content: Equatable {
        case header(String)
        case toggle(String, LumigramSettings.Key<Bool>, Bool)
        case choice(String, LumigramSettings.Key<Int>, value: Int, checked: Bool)
        case link(String, url: String)
        case screen(String, Screen)
        case footer(String)
    }

    let section: ItemListSectionId
    let stableId: Int
    let content: Content

    static func <(lhs: Entry, rhs: Entry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! Arguments
        switch self.content {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .toggle(title, key, value):
            return lumigramSwitchItem(presentationData, title: title, value: value, sectionId: self.section) { value in
                arguments.set(key, value)
            }
        case let .choice(title, key, value, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.choose(key, value)
            })
        case let .link(title, url):
            return lumigramRowItem(presentationData, title: title, arrow: true, sectionId: self.section) {
                arguments.openUrl(url)
            }
        case let .screen(title, screen):
            return lumigramRowItem(presentationData, title: title, color: screen == .encryptionReset ? .destructive : .primary, arrow: screen != .encryptionReset, sectionId: self.section) {
                arguments.openScreen(screen)
            }
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func entries(_ sections: [Section]) -> [Entry] {
    var entries: [Entry] = []
    for (index, section) in sections.enumerated() {
        let id = ItemListSectionId(index)
        func append(_ content: Entry.Content) {
            entries.append(Entry(section: id, stableId: entries.count, content: content))
        }
        if let header = section.header {
            append(.header(header))
        }
        for row in section.rows {
            switch row {
            case let .toggle(title, key):
                append(.toggle(title, key, LumigramSettings.shared[key]))
            case let .choice(title, key, value):
                append(.choice(title, key, value: value, checked: LumigramSettings.shared[key] == value))
            case let .link(title, url):
                append(.link(title, url: url))
            case let .screen(title, screen):
                append(.screen(title, screen))
            }
        }
        if let footer = section.footer {
            append(.footer(footer))
        }
    }
    return entries
}

func lumigramSettingsScreen(context: AccountContext) -> ViewController {
    let changed = ValuePipe<Void>()
    var pushImpl: ((ViewController) -> Void)?
    let arguments = Arguments(set: { key, value in
        LumigramSettings.shared[key] = value
        if key == LumigramSettings.Keys.keepChatsOutOfSiri && value {
            INInteraction.deleteAll()
        }
        if key == LumigramSettings.Keys.encryptedSearch && !value {
            LumigramEncryptionSearch.removeAll()
        }
        changed.putNext(Void())
    }, choose: { key, value in
        LumigramSettings.shared[key] = value
        changed.putNext(Void())
    }, openUrl: { url in
        context.sharedContext.applicationBindings.openUrl(url)
    }, openScreen: { screen in
        switch screen {
        case .privacyCheckup:
            pushImpl?(lumigramPrivacyCheckupScreen(context: context))
        case .backup:
            pushImpl?(lumigramBackupScreen(context: context))
        case .encryptionKey:
            pushImpl?(lumigramEncryptionKeyScreen(context: context))
        case .encryptionContacts:
            pushImpl?(lumigramEncryptionContactsScreen(context: context))
        case .encryptionSearch:
            pushImpl?(lumigramEncryptionSearchScreen(context: context, chat: nil))
        case .encryptionReset:
            lumigramConfirmResetEncryption(context: context) {
                changed.putNext(Void())
            }
        }
    })
    let settingsChanged: Signal<Void, NoError> = .single(Void()) |> then(changed.signal())
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, settingsChanged, lumigramSettingsSynced())
    |> map { presentationData, _, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = LumigramStrings(presentationData.strings)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(lumigramSettingsTitle), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries(sections(strings)), style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments as Any))
    }
    let controller = ItemListController(context: context, state: signal)
    pushImpl = { [weak controller] viewController in
        controller?.push(viewController)
    }
    return controller
}

/// Starts syncing settings with the user's other devices; called once at launch, in the app only.
func lumigramStartSettingsSync() {
    LumigramSettingsSync.shared.start(remotes: [
        .iCloud: .iCloud(changed: {
            LumigramSettingsSync.shared.pull([.iCloud])
        }),
        .keychain: LumigramSyncKeychain.settings(),
    ])
    let _ = NotificationCenter.default.addObserver(forName: LumigramSettingsSync.applied, object: nil, queue: .main) { notification in
        let names = notification.userInfo?["names"] as? [String] ?? []
        if names.contains(LumigramSettings.Keys.keepChatsOutOfSiri.name) && LumigramSettings.shared[.keepChatsOutOfSiri] {
            INInteraction.deleteAll()
        }
    }
    // iCloud Keychain says nothing when an item arrives: settings that come that way are looked at on return.
    let _ = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
        LumigramSettingsSync.shared.pull([.keychain])
    }
}

/// Fires now and whenever settings chosen on another device were applied here.
private func lumigramSettingsSynced() -> Signal<Void, NoError> {
    return Signal { subscriber in
        subscriber.putNext(Void())
        let observer = NotificationCenter.default.addObserver(forName: LumigramSettingsSync.applied, object: nil, queue: .main) { _ in
            subscriber.putNext(Void())
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

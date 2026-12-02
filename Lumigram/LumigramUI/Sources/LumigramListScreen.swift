import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import AccountContext
import TextFormat
import LumigramText

/// A settings-style screen built from sections of rows, rebuilt whenever `reload` is called. The encryption screens
/// use it; each describes its rows from current state, so there is no state to keep in sync.
struct LumigramListSection {
    enum Row {
        case toggle(String, Bool, (Bool) -> Void)
        case button(String, destructive: Bool, () -> Void)
        case disclosure(String, label: String, () -> Void)
        case value(String, String)
        case monospace(String)
        /// Text that wraps onto as many lines as it needs.
        case text(String)
        /// A text field: its placeholder, text, and what to do as it changes.
        case input(String, String, (String) -> Void)
    }

    var header: String?
    var rows: [Row]
    var footer: String?
}

private struct ListEntry: ItemListNodeEntry {
    enum Content: Equatable {
        case header(String)
        case toggle(String, Bool)
        case button(String, destructive: Bool)
        case disclosure(String, label: String)
        case value(String, String)
        case monospace(String)
        case text(String)
        case input(placeholder: String)
        case footer(String)
    }

    let section: ItemListSectionId
    let stableId: Int
    let content: Content
    let toggle: ((Bool) -> Void)?
    let action: (() -> Void)?
    var text: String = ""
    var textChanged: ((String) -> Void)?

    static func ==(lhs: ListEntry, rhs: ListEntry) -> Bool {
        return lhs.section == rhs.section && lhs.stableId == rhs.stableId && lhs.content == rhs.content
    }

    static func <(lhs: ListEntry, rhs: ListEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        switch self.content {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .toggle(title, value):
            let toggle = self.toggle
            return lumigramSwitchItem(presentationData, title: title, value: value, sectionId: self.section) { value in
                toggle?(value)
            }
        case let .button(title, destructive):
            return lumigramRowItem(presentationData, title: title, color: destructive ? .destructive : .accent, sectionId: self.section, action: self.action)
        case let .disclosure(title, label):
            return lumigramRowItem(presentationData, title: title, detail: label, arrow: true, sectionId: self.section, action: self.action)
        case let .value(label, text):
            return lumigramRowItem(presentationData, title: label, detail: text, sectionId: self.section, action: nil)
        case let .monospace(text):
            return lumigramRowItem(presentationData, title: text, monospace: true, sectionId: self.section, action: nil)
        case let .text(text):
            return lumigramRowItem(presentationData, title: text, sectionId: self.section, action: nil)
        case let .input(placeholder):
            let changed = self.textChanged
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: self.text, placeholder: placeholder, type: .regular(capitalization: false, autocorrection: false), returnKeyType: .search, clearType: .always, sectionId: self.section, textUpdated: { text in
                changed?(text)
            }, action: {}, cleared: {
                changed?("")
            })
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func listEntries(_ sections: [LumigramListSection]) -> [ListEntry] {
    var entries: [ListEntry] = []
    for (index, section) in sections.enumerated() {
        let id = ItemListSectionId(index)
        func append(_ content: ListEntry.Content, toggle: ((Bool) -> Void)? = nil, action: (() -> Void)? = nil) {
            entries.append(ListEntry(section: id, stableId: entries.count, content: content, toggle: toggle, action: action))
        }
        if let header = section.header {
            append(.header(header))
        }
        for row in section.rows {
            switch row {
            case let .toggle(title, value, set):
                append(.toggle(title, value), toggle: set)
            case let .button(title, destructive, action):
                append(.button(title, destructive: destructive), action: action)
            case let .disclosure(title, label, action):
                append(.disclosure(title, label: label), action: action)
            case let .value(label, text):
                append(.value(label, text))
            case let .monospace(text):
                append(.monospace(text))
            case let .text(text):
                append(.text(text))
            case let .input(placeholder, text, changed):
                var entry = ListEntry(section: id, stableId: entries.count, content: .input(placeholder: placeholder), toggle: nil, action: nil)
                entry.text = text
                entry.textChanged = changed
                entries.append(entry)
            }
        }
        if let footer = section.footer {
            append(.footer(footer))
        }
    }
    return entries
}

final class LumigramListScreenHandle {
    fileprivate let changed = ValuePipe<Void>()
    weak var controller: ViewController?

    func reload() {
        Queue.mainQueue().async {
            self.changed.putNext(Void())
        }
    }

    func push(_ controller: ViewController) {
        self.controller?.push(controller)
    }
}

/// `build` runs on the main queue each time the screen reloads or the presentation data changes.
func lumigramListScreen(context: AccountContext, title: @escaping (LumigramStrings) -> String, build: @escaping (LumigramStrings, LumigramListScreenHandle) -> [LumigramListSection]) -> (ItemListController, LumigramListScreenHandle) {
    let handle = LumigramListScreenHandle()
    let reloads: Signal<Void, NoError> = .single(Void()) |> then(handle.changed.signal())
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, reloads)
    |> map { presentationData, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = LumigramStrings(presentationData.strings)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title(strings)), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: listEntries(build(strings, handle)), style: .blocks, animateChanges: false)
        return (controllerState, (listState, Void() as Any))
    }
    let controller = ItemListController(context: context, state: signal)
    handle.controller = controller
    return (controller, handle)
}

// MARK: Rows

enum LumigramRowColor {
    case primary
    case accent
    case destructive
}

/// Every Lumigram row that isn't a switch or a choice: buttons, values and rows that open a screen. They share one
/// upstream glass item, so a card has one corner radius and one separator inset; the title wraps instead of
/// truncating, and a value sits under it on as many lines as it needs.
func lumigramRowItem(_ presentationData: ItemListPresentationData, title: String, color: LumigramRowColor = .primary, monospace: Bool = false, detail: String = "", arrow: Bool = false, sectionId: ItemListSectionId, action: (() -> Void)?) -> ListViewItem {
    let theme = presentationData.theme.list
    let textColor: UIColor
    switch color {
    case .primary:
        textColor = theme.itemPrimaryTextColor
    case .accent:
        textColor = theme.itemAccentColor
    case .destructive:
        textColor = theme.itemDestructiveColor
    }
    let size = presentationData.fontSize.itemListBaseFontSize
    let font = monospace ? Font.monospace(size) : Font.regular(size)
    let item = ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, attributedTitle: NSAttributedString(string: title, font: font, textColor: textColor), label: detail, labelStyle: detail.isEmpty ? .text : .multilineDetailText, sectionId: sectionId, style: .blocks, disclosureStyle: arrow ? .arrow : .none, action: action)
    item.selectable = action != nil
    return item
}

/// A switch whose title wraps onto more lines instead of running under the switch.
func lumigramSwitchItem(_ presentationData: ItemListPresentationData, title: String, value: Bool, sectionId: ItemListSectionId, updated: @escaping (Bool) -> Void) -> ListViewItem {
    return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, maximumNumberOfLines: 0, sectionId: sectionId, style: .blocks, updated: updated)
}

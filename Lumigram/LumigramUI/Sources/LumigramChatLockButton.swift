import Foundation
import UIKit
import ObjectiveC
import AsyncDisplayKit
import Display
import UIKitRuntimeUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatPresentationInterfaceState
import LumigramCore
import LumigramPGP

/// The chat's encryption lock for its top bar, to go before (inside) the chat's own right buttons: a round glass
/// button of its own between the title and the avatar. A tap switches encryption, a long press opens the chat's
/// Privacy screen. None where chats can't be encrypted, while messages are selected, or in a group too large to
/// encrypt that doesn't encrypt already. The button follows the lock by itself; `relayout` asks the chat to put its
/// buttons together again when the lock comes or goes.
public func lumigramChatLockItems(controller: ViewController, context: AccountContext, state: ChatPresentationInterfaceState, relayout: @escaping () -> Void) -> [UIBarButtonItem] {
    guard let peerId = lumigramChatLockPeer(state) else {
        return []
    }
    let button: LumigramChatLockButton
    if let current = objc_getAssociatedObject(controller, &lumigramChatLockButtonKey) as? LumigramChatLockButton, current.peerId == peerId, current.context === context {
        button = current
    } else {
        button = LumigramChatLockButton(context: context, peerId: peerId, checksSize: state.renderedPeer?.peer is TelegramChannel)
        objc_setAssociatedObject(controller, &lumigramChatLockButtonKey, button, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
    button.relayout = relayout
    button.update(color: state.theme.chat.inputPanel.panelControlColor, strings: LumigramStrings(state.strings).core)
    return button.isShown ? [button.item] : []
}

private var lumigramChatLockButtonKey: UInt8 = 0

/// The chat a lock is shown for: people (bots and Saved Messages too) and groups, in the chat itself as it is
/// normally shown; not channels, previews, or a list of pinned messages.
private func lumigramChatLockPeer(_ state: ChatPresentationInterfaceState) -> EnginePeer.Id? {
    guard state.interfaceState.selectionState == nil, case .standard(.default) = state.mode, let peerId = state.chatLocation.peerId, let peer = state.renderedPeer?.peer else {
        return nil
    }
    if let subject = state.subject {
        switch subject {
        case .message, .scheduledMessages:
            break
        default:
            return nil
        }
    }
    if let channel = peer as? TelegramChannel {
        guard case .group = channel.info, !channel.isMonoForum else {
            return nil
        }
    } else if !(peer is TelegramUser || peer is TelegramGroup) {
        return nil
    }
    return peerId
}

private final class LumigramChatLockButton {
    let context: AccountContext
    let peerId: EnginePeer.Id
    let item: UIBarButtonItem
    var relayout: (() -> Void)?

    private let node: LumigramChatLockNode
    private var lock: Int32?
    /// Whether the chat is a supergroup, which may be too large to encrypt (a basic group never is).
    private let checksSize: Bool
    /// A supergroup's member count; nil until known.
    private var memberCount: Int?
    private var strings: LumigramEncryptionStrings?
    private var countDisposable: Disposable?

    init(context: AccountContext, peerId: EnginePeer.Id, checksSize: Bool) {
        self.context = context
        self.peerId = peerId
        self.checksSize = checksSize
        let node = LumigramChatLockNode()
        self.node = node
        self.item = UIBarButtonItem(customDisplayNode: node)!
        // A glass circle of its own, as the avatar has, rather than sharing the avatar's.
        self.item.requiresOwnSection = true
        self.item.setCustomAction({ [weak self] in
            if let self {
                lumigramToggleEncryption(context: self.context, peerId: self.peerId)
            }
        })
        self.node.longPressed = { [weak self] in
            if let self {
                lumigramPush(self.context, lumigramChatPrivacyScreen(context: self.context, peerId: self.peerId))
            }
        }
        self.readLock()
        if checksSize {
            self.countDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: peerId))
            |> deliverOnMainQueue).start(next: { [weak self] count in
                self?.changed { $0.memberCount = count }
            })
        }
    }

    deinit {
        self.countDisposable?.dispose()
    }

    /// Shown in one-to-one chats and basic groups; in a supergroup once it is known to be small enough, or whenever
    /// it encrypts.
    var isShown: Bool {
        guard let lock = self.lock else {
            return false
        }
        guard self.checksSize else {
            return true
        }
        if lock & ~LumigramChatLock.keyChangedFlag != LumigramChatLock.notEncrypted.rawValue {
            return true
        }
        return self.memberCount.map { $0 <= LumigramEncryptionRules.maxGroupMembers + 1 } ?? false
    }

    /// Called with the chat's own update of its buttons, which then reads `isShown`. Reading the lock again also
    /// makes this chat the one told about changes, should another screen of the same chat have been told last.
    func update(color: UIColor, strings: LumigramEncryptionStrings) {
        self.strings = strings
        self.readLock()
        self.node.update(lock: self.lock, color: color, strings: strings)
        self.item.accessibilityLabel = self.node.accessibilityLabel
    }

    private func readLock() {
        self.lock = lumigramChatLock(account: self.context.account.peerId.toInt64(), chat: self.peerId.toInt64(), isChannel: false, refresh: { [weak self] in
            self?.changed { $0.readLock() }
        })
    }

    /// Applies a change, then shows the new lock, and has the bar's buttons put together again if it came or went.
    private func changed(_ f: (LumigramChatLockButton) -> Void) {
        let wasShown = self.isShown
        f(self)
        if let strings = self.strings {
            self.node.update(lock: self.lock, color: nil, strings: strings)
            self.item.accessibilityLabel = self.node.accessibilityLabel
        }
        if self.isShown != wasShown {
            self.relayout?()
        }
    }
}

/// The lock as the bar's button shows it: a node of ours so it can change in place and take a long press. The bar
/// hosts it in its own glass circle, dims it while pressed, and presses the button for touches the node leaves.
private final class LumigramChatLockNode: ASDisplayNode, NavigationButtonCustomDisplayNode, NavigationButtonLiveAccessibilityLabel {
    var isHighlightable: Bool {
        return true
    }

    var longPressed: (() -> Void)?

    private let imageView = UIImageView()
    private var lock: Int32?

    override init() {
        super.init()
        self.isUserInteractionEnabled = true
    }

    override func didLoad() {
        super.didLoad()
        self.view.addSubview(self.imageView)
        self.view.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(self.longPressGesture(_:))))
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        return self.imageView.image?.size ?? CGSize(width: 24.0, height: 24.0)
    }

    override func layout() {
        super.layout()
        self.imageView.frame = self.bounds
    }

    func update(lock: Int32?, color: UIColor?, strings: LumigramEncryptionStrings) {
        if let color {
            self.imageView.tintColor = color
        }
        guard let lock else {
            return
        }
        self.accessibilityLabel = lumigramLockLabel(lock, strings: strings)
        guard lock != self.lock else {
            return
        }
        let image = lumigramLockImage(lock)
        if self.lock != nil && self.isNodeLoaded {
            UIView.transition(with: self.imageView, duration: 0.2, options: .transitionCrossDissolve, animations: {
                self.imageView.image = image
            })
        } else {
            self.imageView.image = image
        }
        self.lock = lock
    }

    @objc private func longPressGesture(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began {
            HapticFeedback().impact()
            self.longPressed?()
        }
    }
}

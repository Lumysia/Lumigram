import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import ContextUI
import ChatPresentationInterfaceState
import LumigramCore
#if canImport(FoundationModels)
import FoundationModels
#endif

extension LumigramStrings {
    var onDeviceAI: String { self.text("On-Device AI", zh: "本机 AI") }
    var onDeviceAIFooter: String { self.text("Summaries and reply ideas from Apple Intelligence, made on this device.", zh: "由 Apple Intelligence 在本机生成摘要和回复建议。") }
    var summary: String { self.text("Summary", zh: "摘要") }
    var summarizing: String { self.text("Summarizing…", zh: "正在总结…") }
    var summaryFailed: String { self.text("Couldn't summarize these messages.", zh: "没能总结这些消息。") }
    var nothingToSummarize: String { self.text("No unread messages on this device.", zh: "本机上没有未读消息。") }
    var summaryFooter: String { self.text("Made on this device. It can be wrong.", zh: "在本机生成，可能有误。") }
    var markAsRead: String { self.text("Mark as Read", zh: "标为已读") }
    var suggestReplies: String { self.text("Suggest Replies", zh: "建议回复") }
    var writingReplies: String { self.text("Writing…", zh: "正在生成…") }
    var noReplies: String { self.text("No suggestions", zh: "没有建议") }
}

/// Apple's on-device model, Foundation Models' `SystemLanguageModel`, and never Private Cloud Compute or any other
/// model: what is summarized or suggested never leaves the device.
enum LumigramOnDeviceModel {
    /// The device could run the model (iOS 26 on a device Apple Intelligence supports): the setting shows.
    static var isSupported: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability {
                return false
            }
            return true
        }
        #endif
        return false
    }

    /// The user wants it and the model answers now (Apple Intelligence on, the model downloaded).
    static var isReady: Bool {
        guard LumigramSettings.shared[.onDeviceAI] else {
            return false
        }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    /// Tokens one request may spend on messages.
    static var messageBudget: Int {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return max(500, SystemLanguageModel.default.contextSize - LumigramOnDeviceAI.reservedTokens)
        }
        #endif
        return 0
    }

    /// The model's answer on the main queue, nil when it couldn't give one. `transformsText` is for summaries: the
    /// guardrails meant for rewriting the user's own content, which refuse less of ordinary chat.
    static func respond(instructions: String, prompt: String, transformsText: Bool, maximumTokens: Int, completion: @escaping (String?) -> Void) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            // Awaiting the model suspends; the main thread stays free while it works.
            Task { @MainActor in
                var answer: String?
                do {
                    let model = transformsText ? SystemLanguageModel(guardrails: .permissiveContentTransformations) : SystemLanguageModel.default
                    let session = LanguageModelSession(model: model) {
                        instructions
                    }
                    let options = GenerationOptions(temperature: transformsText ? 0.3 : 0.8, maximumResponseTokens: maximumTokens)
                    let response = try await session.respond(options: options) {
                        prompt
                    }
                    answer = response.content
                } catch {
                    answer = nil
                }
                completion(answer)
            }
            return
        }
        #endif
        completion(nil)
    }

    /// Called once at launch: Telegram's modules ask through LumigramCore.
    static func start(sharedContext: SharedAccountContext) {
        LumigramOnDeviceAI.isReady = {
            return LumigramOnDeviceModel.isReady
        }
        LumigramOnDeviceAI.summarize = { account, chat in
            let _ = (sharedContext.activeAccountContexts
            |> take(1)
            |> deliverOnMainQueue).start(next: { _, accounts, _ in
                if let context = accounts.first(where: { $0.1.account.peerId.toInt64() == account })?.1 {
                    LumigramSummary.open(context: context, peerId: EnginePeer.Id(chat))
                }
            })
        }
    }

    /// Messages of a chat as the model reads them, oldest first: each author (the user is "Me") and the text as the
    /// chat shows it, decrypted in an encrypted chat; media by what it is.
    static func lines(context: AccountContext, messages: [EngineRawMessage]) -> [String] {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let account = context.account.peerId.toInt64()
        let contentSettings = context.currentContentSettings.with { $0 }
        return messages.compactMap { message -> String? in
            let incoming = message.flags.contains(.Incoming)
            let text: String
            if let shown = lumigramReplyText(message.text, account: account, chat: message.id.peerId.toInt64(), author: message.author?.id.toInt64(), incoming: incoming, stableId: message.stableId, id: message.id.id, languageCode: presentationData.strings.baseLanguageCode) {
                text = shown
            } else if LumigramEncryption.isMessage(message.text) {
                return nil
            } else if message.media.isEmpty {
                text = message.text
            } else {
                text = descriptionStringForMessage(contentSettings: contentSettings, message: EngineMessage(message), strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder, dateTimeFormat: presentationData.dateTimeFormat, accountPeerId: context.account.peerId).0.string
            }
            guard !text.isEmpty else {
                return nil
            }
            let author: String
            if !incoming {
                author = "Me"
            } else if let peer = message.author ?? message.peers[message.id.peerId] {
                author = EnginePeer(peer).compactDisplayTitle
            } else {
                author = "?"
            }
            return LumigramOnDeviceAI.line(author: author, text: text)
        }
    }
}

/// The summary of a chat's unread messages: its points, and Mark as Read.
enum LumigramSummary {
    private enum State {
        case working
        case done([String])
        case failed(String)
    }

    static func open(context: AccountContext, peerId: EnginePeer.Id) {
        var state = State.working
        var chatTitle: String?
        let (controller, handle) = lumigramListScreen(context: context, title: { $0.summary }) { strings, handle in
            switch state {
            case .working:
                return [LumigramListSection(header: chatTitle, rows: [.text(strings.summarizing)], footer: nil)]
            case let .failed(text):
                return [LumigramListSection(header: chatTitle, rows: [.text(text)], footer: nil)]
            case let .done(points):
                return [
                    LumigramListSection(header: chatTitle, rows: points.map { .text("• " + $0) }, footer: strings.summaryFooter),
                    LumigramListSection(header: nil, rows: [
                        .button(strings.markAsRead, destructive: false, {
                            let _ = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false).startStandalone()
                            handle.controller?.dismiss()
                        }),
                    ], footer: nil),
                ]
            }
        }
        lumigramPush(context, controller)
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { peer in
            chatTitle = peer?.compactDisplayTitle
            handle.reload()
        })
        self.unread(context: context, peerId: peerId) { lines in
            guard !lines.isEmpty else {
                state = .failed(strings.nothingToSummarize)
                handle.reload()
                return
            }
            self.summarize(lines) { points in
                if let points, !points.isEmpty {
                    state = .done(points)
                } else {
                    state = .failed(strings.summaryFailed)
                }
                handle.reload()
            }
        }
    }

    /// The chat's unread messages stored on this device and what was said since, as lines for the model.
    private static func unread(context: AccountContext, peerId: EnginePeer.Id, completion: @escaping ([String]) -> Void) {
        let _ = (context.account.postbox.transaction { transaction -> [EngineRawMessage] in
            guard let readState = transaction.getCombinedPeerReadState(peerId) else {
                return []
            }
            var messages: [EngineRawMessage] = []
            var reachedRead = false
            transaction.scanTopMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, limit: 500) { message in
                if reachedRead || readState.isIncomingMessageIndexRead(message.index) {
                    reachedRead = true
                    return false
                }
                messages.append(message)
                return true
            }
            return messages.reversed()
        }
        |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { messages in
            let lines = LumigramOnDeviceModel.lines(context: context, messages: messages)
            Queue.mainQueue().async {
                completion(lines)
            }
        })
    }

    /// Long stretches are summarized in parts (`LumigramOnDeviceAI.chunks`), then the parts into one.
    private static func summarize(_ lines: [String], completion: @escaping ([String]?) -> Void) {
        let chunks = LumigramOnDeviceAI.chunks(lines, budget: LumigramOnDeviceModel.messageBudget)
        var parts: [String] = []
        func next() {
            guard parts.count == chunks.count else {
                LumigramOnDeviceModel.respond(instructions: LumigramOnDeviceAI.summaryInstructions, prompt: chunks[parts.count].joined(separator: "\n"), transformsText: true, maximumTokens: 400) { answer in
                    guard let answer else {
                        completion(nil)
                        return
                    }
                    parts.append(answer)
                    next()
                }
                return
            }
            guard parts.count > 1 else {
                completion(parts.first.map(LumigramOnDeviceAI.summaryPoints))
                return
            }
            let prompt = parts.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
            LumigramOnDeviceModel.respond(instructions: LumigramOnDeviceAI.mergeInstructions, prompt: prompt, transformsText: true, maximumTokens: 400) { answer in
                completion(answer.map(LumigramOnDeviceAI.summaryPoints))
            }
        }
        next()
    }
}

/// Suggest Replies in an incoming message's menu: three short replies from the model; one tap puts it in the message
/// field as a reply to that message, to edit or send.
func lumigramSuggestRepliesItem(context: AccountContext, message: EngineRawMessage, interfaceInteraction: ChatPanelInterfaceInteraction?) -> ContextMenuItem? {
    guard let interfaceInteraction, message.flags.contains(.Incoming), LumigramOnDeviceModel.isReady else {
        return nil
    }
    let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
    // A line that only says something: no action, so it can't be tapped.
    let noAction: ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)? = nil
    let note = { (text: String) -> ContextMenuItem in
        return .action(ContextMenuActionItem(text: text, textColor: .disabled, icon: { _ in nil }, action: noAction))
    }
    return .action(ContextMenuActionItem(text: strings.suggestReplies, icon: { theme in
        return generateTintedImage(image: UIImage(systemName: "sparkles"), color: theme.contextMenu.primaryColor)
    }, action: { c, _ in
        c?.setItems(.single(ContextController.Items(content: .list([note(strings.writingReplies)]))), minHeight: nil, animated: true)
        let _ = (context.account.postbox.transaction { transaction -> [EngineRawMessage] in
            var messages: [EngineRawMessage] = []
            transaction.scanTopMessages(peerId: message.id.peerId, namespace: Namespaces.Message.Cloud, limit: 60) { candidate in
                if candidate.id.id <= message.id.id, messages.count < 12 {
                    messages.append(candidate)
                }
                return messages.count < 12
            }
            return messages.isEmpty ? [message] : messages.reversed()
        }
        |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { messages in
            let prompt = LumigramOnDeviceModel.lines(context: context, messages: messages).joined(separator: "\n")
            Queue.mainQueue().async {
                LumigramOnDeviceModel.respond(instructions: LumigramOnDeviceAI.replyInstructions, prompt: prompt, transformsText: false, maximumTokens: 150) { answer in
                    let replies = answer.map(LumigramOnDeviceAI.replies) ?? []
                    let items: [ContextMenuItem] = replies.isEmpty ? [note(strings.noReplies)] : replies.map { reply -> ContextMenuItem in
                        return .action(ContextMenuActionItem(text: reply, textLayout: .multiline, icon: { _ in nil }, action: { c, _ in
                            interfaceInteraction.setupReplyMessage(message.id, nil, { transition, completed in
                                c?.dismiss(result: .custom(transition), completion: {
                                    completed()
                                    // After what is already typed, if anything.
                                    interfaceInteraction.updateTextInputStateAndMode { state, mode in
                                        let text = NSMutableAttributedString(attributedString: state.inputText)
                                        if text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                            text.setAttributedString(NSAttributedString(string: reply))
                                        } else {
                                            text.append(NSAttributedString(string: " " + reply))
                                        }
                                        return (ChatTextInputState(inputText: text), mode)
                                    }
                                })
                            })
                        }))
                    }
                    c?.setItems(.single(ContextController.Items(content: .list(items))), minHeight: nil, animated: true)
                }
            }
        })
    }))
}

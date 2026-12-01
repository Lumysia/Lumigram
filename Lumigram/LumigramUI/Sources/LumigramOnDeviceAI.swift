import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import ContextUI
import ItemListUI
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
    func summarizingStep(_ step: Int, of steps: Int) -> String { self.text("Summarizing… (\(step)/\(steps))", zh: "正在总结…（\(step)/\(steps)）") }
    var nothingToSummarize: String { self.text("No unread messages on this device.", zh: "本机上没有未读消息。") }
    var aiNotReady: String { self.text("Apple Intelligence isn't ready yet. Check that it's on in Settings and its model has finished downloading, then try again.", zh: "Apple Intelligence 还没准备好。请在设置里确认它已打开、模型已下载完，再试一次。") }
    var aiNotReadyShort: String { self.text("Apple Intelligence isn't ready yet", zh: "Apple Intelligence 还没准备好") }
    var aiUnsupportedLanguage: String { self.text("Apple Intelligence doesn't support this language yet.", zh: "Apple Intelligence 还不支持这种语言。") }
    var aiBusy: String { self.text("Apple Intelligence is busy. Try again in a moment.", zh: "Apple Intelligence 正忙，请稍后再试。") }
    var summaryDeclined: String { self.text("Apple Intelligence wouldn't summarize these messages.", zh: "Apple Intelligence 不肯总结这些消息。") }
    var summaryTimedOut: String { self.text("This took too long. Try again later.", zh: "用时太长，请稍后再试。") }
    var summaryFailed: String { self.text("Couldn't summarize this chat.", zh: "没能总结这个聊天。") }

    func summaryFailure(_ failure: LumigramOnDeviceAI.Failure) -> String {
        switch failure {
        case .notReady:
            return self.aiNotReady
        case .unsupportedLanguage:
            return self.aiUnsupportedLanguage
        case .declined:
            return self.summaryDeclined
        case .busy:
            return self.aiBusy
        case .timedOut:
            return self.summaryTimedOut
        case .tooLong, .failed:
            return self.summaryFailed
        }
    }

    func repliesFailure(_ failure: LumigramOnDeviceAI.Failure) -> String {
        switch failure {
        case .notReady:
            return self.aiNotReadyShort
        case .unsupportedLanguage:
            return self.aiUnsupportedLanguage
        case .busy:
            return self.aiBusy
        case .declined, .timedOut, .tooLong, .failed:
            return self.noReplies
        }
    }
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

    /// The model's answer, or why it gave none. `transformsText` is for summaries: the guardrails meant for
    /// rewriting the user's own content, which refuse less of ordinary chat. A new session each time, since a
    /// session answers one request at a time.
    static func respond(instructions: String, prompt: String, transformsText: Bool, maximumTokens: Int) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case let .unavailable(reason) = SystemLanguageModel.default.availability {
                Logger.shared.log("Lumigram", "on-device model unavailable: \(reason)")
                throw LumigramOnDeviceAI.Failure.notReady
            }
            let model = transformsText ? SystemLanguageModel(guardrails: .permissiveContentTransformations) : SystemLanguageModel.default
            let session = LanguageModelSession(model: model) {
                instructions
            }
            let options = GenerationOptions(temperature: transformsText ? 0.3 : 0.8, maximumResponseTokens: maximumTokens)
            do {
                return try await session.respond(options: options) {
                    prompt
                }.content
            } catch let error as LanguageModelSession.GenerationError {
                Logger.shared.log("Lumigram", "on-device model: \(error)")
                throw self.failure(error)
            }
        }
        #endif
        throw LumigramOnDeviceAI.Failure.notReady
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func failure(_ error: LanguageModelSession.GenerationError) -> LumigramOnDeviceAI.Failure {
        switch error {
        case .assetsUnavailable:
            return .notReady
        case .unsupportedLanguageOrLocale:
            return .unsupportedLanguage
        case .guardrailViolation, .refusal:
            return .declined
        case .exceededContextWindowSize:
            return .tooLong
        case .rateLimited, .concurrentRequests:
            return .busy
        default:
            return .failed
        }
    }
    #endif

    /// Runs `work` with the model. `completion` hears on the main queue exactly once what it returned, why it
    /// failed, or `.timedOut` after `timeout` seconds; `progress` hears its steps there until then. Disposing of it
    /// stops the work, and nothing more is heard. Call on the main queue.
    static func run(timeout: Double, _ work: @escaping (_ progress: @escaping (Int, Int) -> Void) async throws -> [String], progress: @escaping (Int, Int) -> Void = { _, _ in }, completion: @escaping (Result<[String], LumigramOnDeviceAI.Failure>) -> Void) -> Disposable {
        let job = LumigramModelJob(completion: completion)
        let report: (Int, Int) -> Void = { step, steps in
            Queue.mainQueue().async {
                if job.isRunning {
                    progress(step, steps)
                }
            }
        }
        job.task = Task {
            let result: Result<[String], LumigramOnDeviceAI.Failure>
            do {
                result = .success(try await work(report))
            } catch let failure as LumigramOnDeviceAI.Failure {
                result = .failure(failure)
            } catch {
                result = .failure(.failed)
            }
            Queue.mainQueue().async {
                job.finish(result)
            }
        }
        Queue.mainQueue().after(timeout) {
            job.finish(.failure(.timedOut))
        }
        return ActionDisposable {
            Queue.mainQueue().async {
                job.stop()
            }
        }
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

/// A piece of work with the model in flight; touched on the main queue only.
private final class LumigramModelJob {
    var task: Task<Void, Never>?
    private var completion: ((Result<[String], LumigramOnDeviceAI.Failure>) -> Void)?

    init(completion: @escaping (Result<[String], LumigramOnDeviceAI.Failure>) -> Void) {
        self.completion = completion
    }

    var isRunning: Bool {
        return self.completion != nil
    }

    func finish(_ result: Result<[String], LumigramOnDeviceAI.Failure>) {
        guard let completion = self.completion else {
            return
        }
        self.stop()
        completion(result)
    }

    func stop() {
        self.completion = nil
        self.task?.cancel()
        self.task = nil
    }
}

/// The summary of a chat's unread messages: its points, and Mark as Read.
enum LumigramSummary {
    private enum State {
        case working(step: Int, steps: Int)
        case done([String])
        case failed(String)
    }

    static func open(context: AccountContext, peerId: EnginePeer.Id) {
        var state = State.working(step: 1, steps: 1)
        var chatTitle: String?
        let (controller, handle) = lumigramListScreen(context: context, title: { $0.summary }) { strings, handle in
            switch state {
            case let .working(step, steps):
                return [LumigramListSection(header: chatTitle, rows: [.text(steps > 1 ? strings.summarizingStep(step, of: steps) : strings.summarizing)], footer: nil)]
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
        let show = { (newState: State) in
            state = newState
            handle.reload()
        }
        let reading = MetaDisposable()
        let summarizing = MetaDisposable()
        // Leaving the screen stops the model.
        controller.didDisappear = { _ in
            reading.dispose()
            summarizing.dispose()
        }
        lumigramPush(context, controller)
        let strings = LumigramStrings(context.sharedContext.currentPresentationData.with { $0 }.strings)
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { peer in
            chatTitle = peer?.compactDisplayTitle
            handle.reload()
        })
        reading.set(self.unread(context: context, peerId: peerId).start(next: { lines in
            guard !lines.isEmpty else {
                show(.failed(strings.nothingToSummarize))
                return
            }
            summarizing.set(LumigramOnDeviceModel.run(timeout: LumigramOnDeviceAI.summaryTimeout, { progress in
                return try await LumigramOnDeviceAI.summary(lines, budget: LumigramOnDeviceModel.messageBudget, respond: { instructions, prompt in
                    return try await LumigramOnDeviceModel.respond(instructions: instructions, prompt: prompt, transformsText: true, maximumTokens: LumigramOnDeviceAI.summaryAnswerTokens)
                }, progress: progress)
            }, progress: { step, steps in
                show(.working(step: step, steps: steps))
            }, completion: { result in
                switch result {
                case let .success(points):
                    show(.done(points))
                case let .failure(failure):
                    show(.failed(strings.summaryFailure(failure)))
                }
            }))
        }))
    }

    /// The chat's newest unread messages stored on this device (at most `maxSummaryMessages`) and what was said
    /// since, as lines for the model, on the main queue.
    private static func unread(context: AccountContext, peerId: EnginePeer.Id) -> Signal<[String], NoError> {
        return context.account.postbox.transaction { transaction -> [EngineRawMessage] in
            guard let readState = transaction.getCombinedPeerReadState(peerId) else {
                return []
            }
            var messages: [EngineRawMessage] = []
            transaction.scanTopMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, limit: LumigramOnDeviceAI.maxSummaryMessages) { message in
                if readState.isIncomingMessageIndexRead(message.index) {
                    return false
                }
                messages.append(message)
                return true
            }
            return messages.reversed()
        }
        |> deliverOn(Queue.concurrentDefaultQueue())
        |> map { messages -> [String] in
            return LumigramOnDeviceModel.lines(context: context, messages: messages)
        }
        |> deliverOnMainQueue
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
    let replyItem = { (reply: String) -> ContextMenuItem in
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
    return .action(ContextMenuActionItem(text: strings.suggestReplies, icon: { theme in
        return generateTintedImage(image: UIImage(systemName: "sparkles"), color: theme.contextMenu.primaryColor)
    }, action: { c, _ in
        c?.setItems(.single(ContextController.Items(content: .list([note(strings.writingReplies)]))), minHeight: nil, animated: true)
        weak var menu = c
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
        |> deliverOn(Queue.concurrentDefaultQueue())
        |> map { messages -> String in
            return LumigramOnDeviceAI.newest(LumigramOnDeviceModel.lines(context: context, messages: messages), budget: LumigramOnDeviceModel.messageBudget)
        }
        |> deliverOnMainQueue).start(next: { prompt in
            guard menu != nil else {
                return
            }
            let _ = LumigramOnDeviceModel.run(timeout: LumigramOnDeviceAI.repliesTimeout, { _ in
                guard !prompt.isEmpty else {
                    return []
                }
                return LumigramOnDeviceAI.replies(try await LumigramOnDeviceModel.respond(instructions: LumigramOnDeviceAI.replyInstructions, prompt: prompt, transformsText: false, maximumTokens: 150))
            }, completion: { result in
                let items: [ContextMenuItem]
                switch result {
                case let .success(replies):
                    items = replies.isEmpty ? [note(strings.noReplies)] : replies.map(replyItem)
                case let .failure(failure):
                    items = [note(strings.repliesFailure(failure))]
                }
                menu?.setItems(.single(ContextController.Items(content: .list(items))), minHeight: nil, animated: true)
            })
        })
    }))
}

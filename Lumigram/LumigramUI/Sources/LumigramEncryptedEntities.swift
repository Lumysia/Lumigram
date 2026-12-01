import Foundation
import TelegramCore
import LumigramPGP

/// Telegram's formatting of an encrypted message (`LumigramTextEntity`), as Telegram's own entities. It travels in a
/// notation of the message's signature, so the server sees none of it and only the author's signature shows it.
enum LumigramEncryptedEntities {
    /// The notation carrying the formatting of `text`, nil when there is none to carry.
    static func notation(_ entities: [MessageTextEntity], text: String) -> LumigramPGP.Notation? {
        return LumigramTextEntity.encode(entities.compactMap(self.carried), text: text).map { LumigramPGP.Notation(name: LumigramTextEntity.notation, value: $0) }
    }

    /// The formatting a decrypted `text` carries in `notations`.
    static func entities(_ notations: [LumigramPGP.Notation], text: String) -> [MessageTextEntity] {
        return notations.first(where: { $0.name == LumigramTextEntity.notation }).map { self.entities($0.value, text: text) } ?? []
    }

    static func entities(_ value: String, text: String) -> [MessageTextEntity] {
        return LumigramTextEntity.decode(value, text: text).map(self.telegram)
    }

    /// Pieces of one message as one text, each piece's entities moved to where it lands.
    static func joined(_ pieces: [(text: NSAttributedString, entities: [MessageTextEntity])]) -> (text: String, entities: [MessageTextEntity]) {
        var text = ""
        var entities: [MessageTextEntity] = []
        for piece in pieces {
            let offset = text.utf16.count
            entities += piece.entities.map { MessageTextEntity(range: $0.range.lowerBound + offset ..< $0.range.upperBound + offset, type: $0.type) }
            text += piece.text.string
        }
        return (text, entities)
    }

    /// Links, usernames, hashtags and the like are found in the text again where it is shown.
    private static func carried(_ entity: MessageTextEntity) -> LumigramTextEntity? {
        let kind: LumigramTextEntity.Kind
        switch entity.type {
        case .Bold:
            kind = .bold
        case .Italic:
            kind = .italic
        case .Underline:
            kind = .underline
        case .Strikethrough:
            kind = .strikethrough
        case .Spoiler:
            kind = .spoiler
        case .Code:
            kind = .code
        case let .Pre(language):
            kind = .pre(language: language)
        case let .TextUrl(url):
            kind = .textUrl(url)
        case let .TextMention(peerId) where peerId.namespace == Namespaces.Peer.CloudUser:
            kind = .textMention(userId: peerId.id._internalGetInt64Value())
        case let .BlockQuote(isCollapsed):
            kind = .blockQuote(collapsed: isCollapsed)
        case let .CustomEmoji(_, fileId):
            kind = .customEmoji(fileId: fileId)
        case let .FormattedDate(format, date):
            kind = .date(timestamp: date, format: format?.rawValue)
        default:
            return nil
        }
        return LumigramTextEntity(range: entity.range, kind: kind)
    }

    private static func telegram(_ entity: LumigramTextEntity) -> MessageTextEntity {
        let type: MessageTextEntityType
        switch entity.kind {
        case .bold:
            type = .Bold
        case .italic:
            type = .Italic
        case .underline:
            type = .Underline
        case .strikethrough:
            type = .Strikethrough
        case .spoiler:
            type = .Spoiler
        case .code:
            type = .Code
        case let .pre(language):
            type = .Pre(language: language)
        case let .textUrl(url):
            type = .TextUrl(url: url)
        case let .textMention(userId):
            type = .TextMention(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(userId)))
        case let .blockQuote(collapsed):
            type = .BlockQuote(isCollapsed: collapsed)
        case let .customEmoji(fileId):
            type = .CustomEmoji(stickerPack: nil, fileId: fileId)
        case let .date(timestamp, format):
            type = .FormattedDate(format: format.map(MessageTextEntityType.DateTimeFormat.init(rawValue:)), date: timestamp)
        }
        return MessageTextEntity(range: entity.range, type: type)
    }
}

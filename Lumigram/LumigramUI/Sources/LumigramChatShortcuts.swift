import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AppBundle
import UndoUI
import LumigramCore

/// Whether a forward of these messages starts with sender names hidden. Hiding names on a rich-text message takes
/// Premium, as in the forward options menu.
public func lumigramForwardsWithoutNames(context: AccountContext, messages: [EngineRawMessage]) -> Bool {
    return LumigramSettings.shared[.forwardWithoutNames] && (context.isPremium || !messages.contains { $0.richText != nil })
}

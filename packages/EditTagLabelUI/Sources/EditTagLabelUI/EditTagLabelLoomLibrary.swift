import AppAnalytics
import Cocoa
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public enum EditTagLabelLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementAction("savedTag.save") { args, call in
            guard args.count == 2, let reaction = reaction(from: args[0]), let screen = owner(call),
                  let context = screen.account as? any AccountContextProtocol else { return }
            let origin = screen.analyticsContext ?? Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: Analytics.shared.unresolvedContext())
            let signal = context.engine.stickers.setSavedMessageTagTitle(reaction: reaction, title: args[1].asString)
            _ = origin.preservingPresentation(signal).start()
        }
        libraries.implementAction("savedTag.showSuccess") { _, call in
            guard let screen = owner(call), let context = screen.account as? any AccountContextProtocol else { return }
            let origin = screen.analyticsContext ?? Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: Analytics.shared.unresolvedContext())
            let window = context.window
            DispatchQueue.main.async { [weak window] in
                guard let window else { return }
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                _ = origin.preservingPresentation(showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 0.5)).start()
            }
        }
    }

    private static func owner(_ call: LoomCall) -> LoomScreenController? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
    }

    private static func reaction(from value: Value) -> MessageReaction.Reaction? {
        guard case let .record(fields) = value else { return nil }
        if case let .string(emoji)? = fields["builtin"] { return .builtin(emoji) }
        if case let .int(fileId)? = fields["custom"] { return .custom(Int64(fileId)) }
        if fields["stars"] == .bool(true) { return .stars }
        return nil
    }
}

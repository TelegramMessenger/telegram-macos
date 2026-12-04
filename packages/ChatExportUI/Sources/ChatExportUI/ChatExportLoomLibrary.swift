import Cocoa
import FilePanels
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TGUIKit
import TelegramContext

enum ChatExportLoomLibrary {
    static func initialState() -> [String: Value] {
        let path = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
        return [
            "folder": folder(path),
            "sizes": .list(sizeLimitPresets.map { .int(Int($0)) }),
        ]
    }

    static func folder(_ path: String?) -> Value {
        guard let path, !path.isEmpty else { return .null }
        return .record(["path": .string(path), "title": .string((path as NSString).lastPathComponent)])
    }

    static func day(_ date: Date) -> Value {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let next = calendar.dateInterval(of: .day, for: start)?.end
        return .record([
            "start": .int(Int(start.timeIntervalSince1970)),
            "next": next.map { .int(Int($0.timeIntervalSince1970)) } ?? .null,
            "title": .string(rangeDateTitle(start)),
        ])
    }

    static func implementSettings(_ libraries: LoomLibraries, context: any AccountContextProtocol) {
        libraries.implement("chatExport.size") { args in
            guard let size = args[0].asInt.flatMap(Int32.init(exactly:)) else { return .null }
            return .record([
                "title": .string(sizeLimitTitle(size)),
                "caption": .string(sizeLimitInfoText(size)),
            ])
        }
        libraries.implementAction("chatExport.pickFolder") { args, call in
            selectFolder(for: context.window) { path in
                call.send(args[0].text, [folder(path)])
            }
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, peerTitle: String) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        let calendar = CalendarPopover()
        implementSettings(libraries, context: context)
        libraries.implementAction("chatExport.pickDay") { args, call in
            guard let view = call.origin as? LoomView, let row = view.element(id: args[1].text) else { return }
            let current = args[2].asDouble.map { Date(timeIntervalSince1970: $0) } ?? Date()
            calendar.show(in: view, at: view.rect(of: row), context: context, current: current) { date in
                call.send(args[0].text, [day(date)])
            }
        }
        libraries.implementAction("chatExport.start") { args, _ in
            guard let selection = args[0].asList, let size = args[1].asInt.flatMap(Int32.init(exactly:)),
                  let path = args[2].asString, !path.isEmpty else { return }
            let selected = Set(selection.map(\.text))
            let media = mediaTypeDescriptors.filter { selected.contains($0.identifier) }.map(\.option)
            let settings = ChatExportSettings(
                mediaTypes: ChatExportMediaTypes(media),
                sizeLimit: sizeLimitBytes(size),
                path: path,
                fromTimestamp: args[3].asInt.map { Int32(clamping: $0) },
                untilTimestamp: args[4].asInt.map { Int32(clamping: $0) },
                encrypted: args[5].isTruthy
            )
            startChatExport(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings)
        }
        return libraries
    }
}

private final class CalendarPopover {
    private weak var anchor: Control?

    func show(in view: LoomView, at rect: CGRect, context: any AccountContextProtocol, current: Date, select: @escaping (Date) -> Void) {
        guard let controller = AppActions.perform(.featureMakeCalendarController, context, (current, 2013, false, nil, select)) ?? nil else { return }
        let anchor = self.anchor ?? Control(frame: rect)
        if anchor.superview !== view {
            anchor.userInteractionEnabled = false
            anchor.isEventLess = true
            view.addSubview(anchor)
            self.anchor = anchor
        }
        anchor.frame = rect
        showPopover(for: anchor, with: controller, edge: .maxY, inset: NSMakePoint(rect.width - controller.frame.width, -rect.height), static: true)
    }
}

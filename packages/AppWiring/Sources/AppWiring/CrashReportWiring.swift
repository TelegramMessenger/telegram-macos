import ApiCredentials
import ChatInputText
import ChatListUI
import ChatModeTypes
import FeatureScreensUI
import Foundation
import InputDataUI
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramContext

public struct CrashedProgram {
    let reports: CrashReportStore, bundleIdentifier: String?
    let title: (Int) -> String, caption: (CrashReport) -> String

    public init(reports: CrashReportStore, bundleIdentifier: String? = nil, title: @escaping (Int) -> String, caption: @escaping (CrashReport) -> String) {
        (self.reports, self.bundleIdentifier, self.title, self.caption) = (reports, bundleIdentifier, title, caption)
    }

    var icon: LoomPixelImage? {
        let workspace = Platform.current.workspace, size = CGSize(width: 60, height: 60)
        if let application = bundleIdentifier.flatMap(workspace.urlForApplication(withBundleIdentifier:)) {
            return workspace.iconImage(forFile: application.path, pixelSize: size)?.cgImage
        }
        return Platform.current.application.icon?.bitmap(pixelSize: size)?.cgImage
    }

    public static var dictator: CrashedProgram {
        let bundleIdentifier = "org.telegram.agent-harness"
        let reports = CrashReportStore(handledKey: "crashReports.teleharness.handledUntil." + ApiEnvironment.prefix, processName: "Dictator", formerNames: ["Teleharness"], bundleIdentifier: bundleIdentifier)
        return CrashedProgram(reports: reports, bundleIdentifier: bundleIdentifier, title: L.chatListUI.hooksInstallDictatorQuitUnexpectedly, caption: { L.chatListUI.hooksInstallDictatorCrashReport($0.appVersion, $0.buildVersion) })
    }

    static func app(channel: String) -> CrashedProgram {
        CrashedProgram(reports: CrashReportStore(handledKey: "crashReports.handledUntil." + ApiEnvironment.prefix, defaults: .settings),
                       title: { $0 == 1 ? L.crashReport.cardTitle : L.crashReport.cardTitleTimes($0) },
                       caption: { L.crashReport.caption($0.appVersion, $0.buildVersion, channel) })
    }
}

public extension AppHooks {
    static func installCrashReportCard(channel: String, others: @escaping @autoclosure () -> [CrashedProgram] = []) {
        lazy var programs = [CrashedProgram.app(channel: channel)] + others()
        AppActions.register(.chatListCrashReportCard) { context, _ in
            crashReportCard(programs) { sendCrashReports($0, caption: $1, context: context) }
        }
    }
}

func crashReportCard(_ programs: [CrashedProgram], send: @escaping ([CrashReport], String) -> Void) -> Signal<ChatListCrashReportCard?, NoError> {
    combineLatest(programs.map(\.reports.reports)) |> deliverOnMainQueue |> map { waiting -> ChatListCrashReportCard? in
        guard let (program, reports) = zip(programs, waiting).first(where: { !$1.isEmpty }), let newest = reports.first else { return nil }
        let dismiss = { program.reports.markHandled(reports) }
        return ChatListCrashReportCard(id: newest.incidentId, title: program.title(reports.count), info: L.crashReport.cardInfo, icon: program.icon, action: {
            dismiss()
            send(reports, program.caption(newest))
        }, dismiss: dismiss)
    }
}

private func sendCrashReports(_ reports: [CrashReport], caption: String, context: any AccountContextProtocol) {
    _ = (namedPeer(crashReportsBotUsername, context: context) |> take(1) |> deliverOnMainQueue).start(next: { peer in
        guard let peer else {
            LoomAppUI.toast(L.crashReport.couldNotOpenBot(crashReportsBotUsername), for: context.window)
            return
        }
        context.openChat(.peer(peer.id), opened: { page in
            guard let chat = ((page as? LoomScreenController)?.pageSession as? ChatPane)?.openChat else { return }
            LoomScreens.present("media.preview_sender", context: context, state: ["asMedia": false],
                native: ["urls": reports.map { $0.url }, "interaction": chat, "caption": Updated_ChatTextInputState(string: caption)])
        })
    })
}

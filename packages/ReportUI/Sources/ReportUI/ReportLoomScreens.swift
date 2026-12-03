import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramTheme
import TGUIKit
import TelegramUtils

public enum ReportLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("report.details", bundle: .module) { environment, _ in
            let detailsEnvironment = environment.derived {
                var context = environment.refreshTheme()
                context.theme.nativeFonts["reportDetailsCaption"] = theme.fonts.normal(.text)
                context.theme.nativeFonts["reportDetailsCounter"] = theme.fonts.normal(.small)
                return context
            }
            return LoomScreenConfiguration(
                environment: detailsEnvironment,
                modal: { screen, interactions, size in
                    screen.onEvent = { [weak screen] event, arguments in
                        guard event == "completeReportDetails", let screen, let comment = arguments.first?.asString else { return }
                        let result = screen.onResult
                        screen.leave()
                        result?(.string(comment))
                    }
                    return LoomModalController(screen, modalInteractions: interactions, size: size, keepsHeaderEdgeVisible: true)
                }
            )
        }
        LoomScreenRegistry.registerScreen("report.reason", bundle: .module, requiresAccount: true) { environment, arguments in
            guard let context = arguments.context else { return nil }
            let callback = arguments.native("callback", as: ((ReportReasonValue) -> Void).self) ?? { _ in }
            let reportEnvironment = environment.derived {
                var context = environment.refreshTheme()
                context.theme.nativeFonts["row"] = theme.fonts.normal(.title)
                return context
            }
            return LoomScreenConfiguration(
                environment: reportEnvironment,
                libraries: ReportReasonLoomLibrary.make(context: context, callback: callback),
                modal: { screen, interactions, size in
                    let modal = LoomModalController(screen, modalInteractions: interactions, size: size, keepsHeaderEdgeVisible: true)
                    modal.usesLoomStandardChrome = true
                    return modal
                }
            )
        }
        LoomScreenRegistry.register("report.complicated", bundle: .module) { context, arguments in
            if let libraries = arguments.native("libraries", as: LoomLibraries.self) {
                return libraries
            }
            guard let report = arguments.native("report", as: ((ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>).self) else {
                return nil
            }
            return ReportLoomLibrary.make(context: context, report: report)
        }
    }
}

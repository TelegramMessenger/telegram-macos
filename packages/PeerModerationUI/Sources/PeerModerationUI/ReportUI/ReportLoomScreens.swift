import InputDataUI
import TelegramTheme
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
                    return LoomScreenModal(screen, modalInteractions: interactions, size: size, keepsHeaderEdgeVisible: true)
                }
            )
        }
        LoomScreenRegistry.registerScreen("report.reason", bundle: .module, requiresAccount: true) { environment, _ in
            let reportEnvironment = environment.derived {
                var context = environment.refreshTheme()
                context.theme.nativeFonts["row"] = theme.fonts.normal(.title)
                return context
            }
            return LoomScreenConfiguration(
                environment: reportEnvironment,
                modal: { screen, interactions, size in
                    LoomScreenModal(screen, modalInteractions: interactions, size: size, keepsHeaderEdgeVisible: true)
                }
            )
        }
        LoomScreenRegistry.register("report.complicated", bundle: .module) { context, arguments in
            arguments.native("report").map { complicatedReportRequests(context: context, report: $0) }
        }
    }
}

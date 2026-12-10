import FeatureNavigation
import InputDataUI
import SwiftSignalKit
import TelegramContext

public enum ReportAppActions {
    public static func install() {
        AppActions.register(.featureReportContent) { context, input in
            reportComplicated(context: context, subject: input.0, title: input.1)
        }
        AppActions.register(.featureShowSponsoredReport) { context, input in
            let (window, title, info, header, page, report) = input
            showComplicatedReport(context: context, title: title, info: info, header: header, data: complicatedReport(page), report: { item in
                return report(.init(text: item.string, id: item.id)) |> map { $0.map(complicatedReport) }
            }, window: window)
        }
    }
}

func complicatedReport(_ page: SponsoredReportPage) -> ComplicatedReport {
    return .init(subject: .list(page.options.map { .init(string: $0.text, id: $0.id) }), title: page.title)
}

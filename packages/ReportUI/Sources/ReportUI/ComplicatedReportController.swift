import Foundation
import TGUIKit
import SwiftSignalKit
import TelegramContext

public struct ComplicatedReport : Equatable {
    public enum Subject : Equatable {
        case list([Report])
        case comment(optional: Bool, id: Data)
    }
    public struct Report : Equatable {
        public var string: String
        public var id: Data
        public var inner: ComplicatedReport?
        public init(string: String, id: Data, inner: ComplicatedReport? = nil) {
            self.string = string
            self.id = id
            self.inner = inner
        }
    }
    public var subject: Subject
    public var title: String
    public init(subject: Subject, title: String) {
        self.subject = subject
        self.title = title
    }
}

public func showComplicatedReport(context: any AccountContextProtocol, title: String, info: String?, header: String, data: ComplicatedReport, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>, window: Window? = nil) {
    ReportLoomLibrary.present(context: context, title: title, info: info, header: header, data: data, report: report, window: window)
}

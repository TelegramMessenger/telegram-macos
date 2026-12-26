import Foundation
import PlatformServices
import PlatformTestSupport
import PlatformWindows

final class FakeWebPage: WindowsWebPage {
    let options: WindowsWebOptions, host: PlatformHost?
    weak var client: WindowsWebPageClient?
    var calls: [String] = [], answer: String?, recordCalls: Bool

    init(_ options: WindowsWebOptions, _ client: WindowsWebPageClient, _ host: PlatformHost?, answer: String?, recordCalls: Bool) {
        (self.options, self.client, self.host, self.answer, self.recordCalls) = (options, client, host, answer, recordCalls)
    }

    func navigate(to url: String) { calls.append("navigate \(url)") }
    func reload() {}
    func stop() {}
    func setBackground(_ color: PlatformColor) {}
    func close() { calls.append("close") }

    func call(_ method: String, _ parameters: String, completion: @escaping (String?) -> Void) {
        if recordCalls {
            let values = (try? JSONSerialization.jsonObject(with: Data(parameters.utf8))) as? [String: String] ?? [:]
            calls.append(([method] + values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: " "))
        }
        completion(answer)
    }

    func start(_ url: String, isUserInitiated: Bool = false) -> Bool {
        client?.allows(WindowsWebNavigation(id: 1, url: url, isUserInitiated: isUserInitiated)) ?? false
    }

    func post(_ fields: String, isMainFrame: Bool = true) {
        client?.receive(.message("{\"origin\":\"https://video.test\",\"fields\":\(fields)}", source: "https://video.test/embed", isMainFrame: isMainFrame))
    }
}

final class FakeWebBrowser: WindowsWebHost {
    var pages: [FakeWebPage] = [], host: PlatformHost? = StandInHost()
    let defaultAnswer: String?, recordCalls: Bool

    init(answer: String? = nil, recordCalls: Bool = false) {
        (self.defaultAnswer, self.recordCalls) = (answer, recordCalls)
    }

    func open(_ options: WindowsWebOptions, client: WindowsWebPageClient) -> WindowsWebPage? {
        pages.append(FakeWebPage(options, client, host, answer: defaultAnswer, recordCalls: recordCalls))
        return pages.last
    }

    func clearCache() {}
}

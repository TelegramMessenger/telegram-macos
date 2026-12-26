import Foundation
import PlatformServices
import PlatformWindows

final class FakeWebPageHost: PlatformHost {
    var frame = CGRect.zero, isHidden = false, alphaValue: CGFloat = 1, hostWindow: PlatformWindow?
    var bounds: CGRect { frame }
    var exposedBounds: CGRect { frame }
    let isConcealed = false, isFlipped = true, parentHost: PlatformHost? = nil, subhosts: [PlatformHost] = []
    func isWithin(_ ancestor: PlatformHost) -> Bool { false }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    func removeFromSuperview() {}
    func deliver(_ event: PlatformInputEvent) {}
    func host(at point: CGPoint) -> PlatformHost? { nil }
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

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
    var pages: [FakeWebPage] = [], host: PlatformHost? = FakeWebPageHost()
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

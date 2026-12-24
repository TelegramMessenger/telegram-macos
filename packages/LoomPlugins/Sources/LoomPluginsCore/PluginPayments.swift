import Foundation

public enum LoomPluginPaymentStatus: String, Equatable { case paid, cancelled, failed }

public struct LoomPluginInvoice: Equatable {
    public let botID: Int64
    public let currency: String
    public let amount: Int64
    public let recurring: Bool

    public init(botID: Int64, currency: String, amount: Int64, recurring: Bool) {
        self.botID = botID; self.currency = currency; self.amount = amount; self.recurring = recurring
    }
}

public struct LoomPluginPaymentRequest: Equatable {
    public let pluginID: String
    public let pluginName: String
    public let slug: String
    public let bot: LoomPluginManifest.Bot

    package init(pluginID: String, pluginName: String, slug: String, bot: LoomPluginManifest.Bot) {
        self.pluginID = pluginID; self.pluginName = pluginName; self.slug = slug; self.bot = bot
    }
}

public protocol LoomPluginPaymentBackend: AnyObject {
    func invoice(slug: String, complete: @escaping (LoomPluginInvoice?) -> Void) -> () -> Void
    func botID(username: String, complete: @escaping (Int64?) -> Void) -> () -> Void
    func present(_ request: LoomPluginPaymentRequest, complete: @escaping (LoomPluginPaymentStatus) -> Void)
}

public enum LoomPluginPaymentRefusal: String, Equatable {
    case noInvoice, unknownBot, otherBot, notStars, recurring, timeout
}

package enum LoomPluginPayments {
    static let currency = "XTR"
    package static let actionWindow: TimeInterval = 5
    package static let cancelCooldown: TimeInterval = 10
    static let checkTimeout: TimeInterval = 15
    static let linkBytes = 256
    static let slugBytes = 128

    static let webHosts: Set<String> = ["t.me", "telegram.me", "telegram.dog"]

    package static func slug(_ link: String) -> String? {
        guard (1...linkBytes).contains(link.utf8.count) else { return nil }
        let lowered = link.lowercased()
        if lowered.hasPrefix("tg:") {
            guard let parts = URLComponents(string: link), parts.scheme?.lowercased() == "tg", parts.host?.lowercased() == "invoice",
                  parts.path.isEmpty, parts.fragment == nil, parts.user == nil, parts.password == nil, parts.port == nil,
                  let items = parts.queryItems, items.count == 1, items[0].name == "slug", let value = items[0].value else { return nil }
            return validSlug(value) ? value : nil
        }
        let withScheme = lowered.hasPrefix("https://") ? link : (lowered.contains("://") ? nil : "https://" + link)
        guard let text = withScheme, let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), webHosts.contains(host),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let path = parts.percentEncodedPath
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        let candidate: String
        switch segments.count {
        case 1:
            guard segments[0].hasPrefix("$") else { return nil }
            candidate = String(segments[0].dropFirst())
        case 2:
            guard segments[0] == "invoice" else { return nil }
            candidate = segments[1]
        default:
            return nil
        }
        return validSlug(candidate) ? candidate : nil
    }

    static func validSlug(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return (1...slugBytes).contains(bytes.count) && bytes.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 95 || byte == 45
        }
    }

    static func verify(_ invoice: LoomPluginInvoice?, declaredBotID: Int64?) -> LoomPluginPaymentRefusal? {
        guard let invoice, invoice.amount > 0 else { return .noInvoice }
        guard let declaredBotID, declaredBotID != 0 else { return .unknownBot }
        guard invoice.botID == declaredBotID else { return .otherBot }
        guard invoice.currency == currency else { return .notStars }
        guard !invoice.recurring else { return .recurring }
        return nil
    }

    package static func check(slug: String, bot: LoomPluginManifest.Bot, backend: LoomPluginPaymentBackend,
                      timeout: TimeInterval = checkTimeout, complete: @escaping (LoomPluginPaymentRefusal?) -> Void) -> () -> Void {
        let check = LoomPluginPaymentCheck(complete: complete)
        check.start(slug: slug, username: bot.username, backend: backend, timeout: timeout)
        return { [check] in onMain { check.cancel() } }
    }
}

final class LoomPluginPaymentCheck {
    private var invoice: LoomPluginInvoice?
    private var declaredBotID: Int64?
    private var cancels: [() -> Void] = []
    private var complete: ((LoomPluginPaymentRefusal?) -> Void)?

    init(complete: @escaping (LoomPluginPaymentRefusal?) -> Void) { self.complete = complete }

    func start(slug: String, username: String, backend: LoomPluginPaymentBackend, timeout: TimeInterval) {
        keep(backend.invoice(slug: slug) { value in onMain { self.received(invoice: value) } })
        keep(backend.botID(username: username) { value in onMain { self.received(botID: value) } })
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { self.finish(.timeout) }
    }

    func cancel() {
        guard complete != nil else { return }
        complete = nil
        let pending = cancels
        cancels = []
        for cancel in pending { cancel() }
    }

    private func keep(_ cancel: @escaping () -> Void) { if complete == nil { cancel() } else { cancels.append(cancel) } }

    private func received(invoice value: LoomPluginInvoice?) {
        guard complete != nil else { return }
        guard let value else { finish(.noInvoice); return }
        invoice = value; evaluate()
    }

    private func received(botID value: Int64?) {
        guard complete != nil else { return }
        guard let value else { finish(.unknownBot); return }
        declaredBotID = value; evaluate()
    }

    private func evaluate() {
        if let invoice, let declaredBotID { finish(LoomPluginPayments.verify(invoice, declaredBotID: declaredBotID)) }
    }

    private func finish(_ refusal: LoomPluginPaymentRefusal?) {
        guard let deliver = complete else { return }
        cancel()
        deliver(refusal)
    }
}

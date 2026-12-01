import Foundation

extension ToolCatalog {
    public static let web = ToolService(id: "web", instructions: "Search the web and read pages through the user's Mac in one step: faster than writing scripts. Prefer web_search then web_fetch over curl or Python for any lookup. generate_image draws or edits pictures.", unavailable: "web access is off in Dictator", timeout: 200, parallel: true, tools: [
        tool("web_search", "Search the web; returns titles, links and snippets. Fetch the best links with web_fetch for details.", ["query": ["type": "string"], "max_results": ["type": "integer", "minimum": 1, "maximum": 20], "region": ["type": "string", "description": "Optional region code like us-en, ru-ru, de-de."]], required: ["query"]),
        tool("web_fetch", "Read a web page as clean text (title, description, main text, optionally links). JSON and plain text come back as is. Long pages continue with offset. Telegram post links (t.me/channel/123) work too.", ["url": ["type": "string"], "max_chars": ["type": "integer", "minimum": 500, "maximum": 60000], "offset": ["type": "integer", "minimum": 0, "description": "Continue a long page from next_offset."], "links": ["type": "boolean", "description": "Also list the page's links."]], required: ["url"]),
        tool("web_download", "Download a file (image, PDF, archive, any URL) into your VM's ~/downloads, up to 40 MB, to open, analyze or send it.", ["url": ["type": "string"]], required: ["url"]),
        tool("generate_image", "Create a new picture from a description, or edit pictures: pass images (paths in your VM) to change, restyle or combine them, e.g. replace a person, change the background, add an object. Saves the result to ~/images; show it to the user in this assistant chat with mcp__widgets__send_file. Post to another chat only when the user explicitly asks.", ["prompt": ["type": "string", "description": "What to draw, or what to change in the images and what to keep."], "images": ["type": "array", "items": ["type": "string"], "description": "Up to 4 image paths in your VM to edit or use as references."], "size": ["type": "string", "enum": ["auto", "1024x1024", "1536x1024", "1024x1536"]], "quality": ["type": "string", "enum": ["auto", "low", "medium", "high"]], "background": ["type": "string", "enum": ["auto", "transparent", "opaque"]]], required: ["prompt"])
    ])
}

public struct WebPage {
    public var title: String
    public var description: String
    public var image: String?
    public var text: String
    public var links: [[String: String]]
}

public enum WebText {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    static let blockTags = "p|div|section|article|header|footer|main|aside|nav|li|ul|ol|tr|table|h1|h2|h3|h4|h5|h6|br|hr|blockquote|pre|figure|figcaption|dt|dd|form|details|summary"

    static func replacing(_ text: String, _ pattern: String, with template: String, options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func matches(_ text: String, _ pattern: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }

    static let entities: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—", "ndash": "–", "hellip": "…", "laquo": "«", "raquo": "»", "copy": "©", "reg": "®", "trade": "™", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "middot": "·", "bull": "•", "times": "×", "euro": "€"]

    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else {
            return text
        }
        var result = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let tail = rest[amp...]
            if let semi = tail.prefix(12).firstIndex(of: ";") {
                let name = String(tail[tail.index(after: amp)..<semi])
                var decoded: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X"), let code = UInt32(name.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) {
                    decoded = String(Character(scalar))
                } else if name.hasPrefix("#"), let code = UInt32(name.dropFirst()), let scalar = Unicode.Scalar(code) {
                    decoded = String(Character(scalar))
                } else {
                    decoded = entities[name.lowercased()]
                }
                if let decoded {
                    result += decoded
                    rest = tail[tail.index(after: semi)...]
                    continue
                }
            }
            result += "&"
            rest = tail.dropFirst()
        }
        return result + rest
    }

    public static func plain(_ html: String) -> String {
        var text = replacing(html, "<(\(blockTags))\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*>", with: "\n")
        text = replacing(text, "</(\(blockTags))>", with: "\n")
        text = replacing(text, "<(td|th)\\b[^>]*>", with: " ")
        text = replacing(text, "<(?:[^>\"']|\"[^\"]*\"|'[^']*')+>", with: "")
        text = decodeEntities(text)
        let lines = text.components(separatedBy: .newlines).map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{a0}" }).joined(separator: " ") }
        var result: [String] = []
        for line in lines where !line.isEmpty {
            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    static func meta(_ html: String, _ name: String) -> String? {
        for tag in matches(html, "<meta\\b[^>]*>").map({ $0[0] }) {
            let lower = tag.lowercased()
            guard lower.contains("\"\(name)\"") || lower.contains("'\(name)'") || lower.contains("=\(name) ") else {
                continue
            }
            if let content = matches(tag, "content\\s*=\\s*(\"([^\"]*)\"|'([^']*)')").first {
                let value = content[2].isEmpty ? content[3] : content[2]
                return decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    public static func page(html: String, base: URL?, links wantLinks: Bool) -> WebPage {
        let title = matches(html, "<title\\b[^>]*>(.*?)</title>").first.map { plain($0[1]) } ?? ""
        let description = meta(html, "og:description") ?? meta(html, "description") ?? ""
        let image = meta(html, "og:image")
        var body = replacing(html, "<!--.*?-->", with: "")
        body = replacing(body, "<(script|style|noscript|svg|template|iframe|head|canvas)\\b.*?</\\1\\s*>", with: " ")
        if let main = matches(body, "<(article|main)\\b[^>]*>(.*)</\\1>").first?[2], plain(main).count > 400 {
            body = main
        }
        body = replacing(body, "<(nav|footer|aside|header)\\b.*?</\\1\\s*>", with: " ")
        body = replacing(body, "<(div|ul)\\b[^>]*role=\"(navigation|menu)\"[^>]*>.*?</\\1\\s*>", with: " ")
        var links: [[String: String]] = []
        if wantLinks {
            var seen = Set<String>()
            for match in matches(body, "<a\\b[^>]*href\\s*=\\s*(\"([^\"]*)\"|'([^']*)')[^>]*>(.*?)</a>") {
                let href = decodeEntities(match[2].isEmpty ? match[3] : match[2])
                guard !href.hasPrefix("#"), !href.lowercased().hasPrefix("javascript:"), let url = URL(string: href, relativeTo: base)?.absoluteURL, ["http", "https"].contains(url.scheme ?? "") else {
                    continue
                }
                let label = plain(match[4]).replacingOccurrences(of: "\n", with: " ")
                guard seen.insert(url.absoluteString).inserted else {
                    continue
                }
                links.append(["text": String(label.prefix(100)), "url": url.absoluteString])
                if links.count >= 80 {
                    break
                }
            }
        }
        return WebPage(title: title, description: description, image: image, text: plain(body), links: links)
    }

    public static func bingResults(html: String, limit: Int) -> [[String: String]] {
        var results: [[String: String]] = []
        for block in html.components(separatedBy: "<li class=\"b_algo\"").dropFirst() {
            guard let anchor = matches(block, "<h2[^>]*>\\s*<a\\b[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>").first else {
                continue
            }
            var link = decodeEntities(anchor[1])
            if let components = URLComponents(string: link), components.host?.hasSuffix("bing.com") == true, var encoded = components.queryItems?.first(where: { $0.name == "u" })?.value, encoded.hasPrefix("a1") {
                encoded = String(encoded.dropFirst(2)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
                if let data = Data(base64Encoded: encoded), let target = String(data: data, encoding: .utf8) {
                    link = target
                }
            }
            guard let url = URL(string: link), ["http", "https"].contains(url.scheme ?? ""), url.host?.hasSuffix("bing.com") != true else {
                continue
            }
            let snippet = matches(block, "<p\\b[^>]*>(.*?)</p>").first.map { plain($0[1]) } ?? ""
            results.append(["title": plain(anchor[2]), "url": link, "snippet": snippet])
            if results.count >= limit {
                break
            }
        }
        return results
    }

    public static func searchResults(html: String, limit: Int) -> [[String: String]] {
        var results: [[String: String]] = []
        let blocks = html.components(separatedBy: "class=\"result__a\"").dropFirst()
        for block in blocks {
            guard let href = matches(block, "^[^>]*href=\"([^\"]+)\"").first?[1], let title = matches(block, "^[^>]*>(.*?)</a>").first?[1] else {
                continue
            }
            var link = decodeEntities(href)
            if link.hasPrefix("//") {
                link = "https:" + link
            }
            if let components = URLComponents(string: link), components.path == "/l/", let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value {
                link = target
            }
            guard let url = URL(string: link), ["http", "https"].contains(url.scheme ?? ""), url.host?.contains("duckduckgo.com") != true else {
                continue
            }
            let snippet = matches(block, "class=\"result__snippet\"[^>]*>(.*?)</a>").first.map { plain($0[1]) } ?? ""
            results.append(["title": plain(title), "url": link, "snippet": snippet])
            if results.count >= limit {
                break
            }
        }
        return results
    }
}

final class WebToolHandler: ToolHandler {
    static let fileLimit = 40 * 1024 * 1024
    static let pageLimit = 8 * 1024 * 1024

    private let journal: Journal
    private let images: (() -> Result<(url: URL, token: String, model: String), HarnessFailure>)?
    private let session: URLSession
    private let redirects = PublicRedirects()
    private let searchLock = NSLock()
    private var lastDuckDuckGo = Date.distantPast

    init(journal: Journal, images: (() -> Result<(url: URL, token: String, model: String), HarnessFailure>)?) {
        self.journal = journal
        self.images = images
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 120
        configuration.httpAdditionalHeaders = ["User-Agent": WebText.userAgent, "Accept-Language": "en-US,en;q=0.9"]
        self.session = URLSession(configuration: configuration, delegate: redirects, delegateQueue: nil)
    }

    static func normalizedHost(_ raw: String) -> String {
        var host = raw.precomposedStringWithCompatibilityMapping.lowercased()
        for dot in ["\u{3002}", "\u{FF0E}", "\u{FF61}"] {
            host = host.replacingOccurrences(of: dot, with: ".")
        }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    static func isPublicHost(_ raw: String) -> Bool {
        let host = normalizedHost(raw)
        guard !host.isEmpty, host != "localhost", !host.hasSuffix(".localhost") else {
            return false
        }
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 {
            return isAllowed(withUnsafeBytes(of: &v4) { Array($0) }, mac: interfaceAddresses())
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            return isAllowed(withUnsafeBytes(of: &v6) { Array($0) }, mac: interfaceAddresses())
        }
        return true
    }

    static func isAllowed(_ bytes: [UInt8], mac: Set<[UInt8]>) -> Bool {
        guard !mac.contains(bytes) else {
            return false
        }
        switch bytes.count {
        case 4:
            return isPublic(v4: UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        case 16:
            return isPublic(v6: bytes)
        default:
            return false
        }
    }

    static func isPublic(v4 address: UInt32) -> Bool {
        let blocked: [(UInt32, UInt32)] = [(0x00000000, 8), (0x0A000000, 8), (0x64400000, 10), (0x7F000000, 8), (0xA9FE0000, 16), (0xAC100000, 12), (0xC0A80000, 16), (0xE0000000, 4), (0xF0000000, 4)]
        return !blocked.contains { network, bits in address >> (32 - bits) == network >> (32 - bits) }
    }

    static func isPublic(v6 bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else {
            return false
        }
        let embedded = UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16 | UInt32(bytes[14]) << 8 | UInt32(bytes[15])
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && (bytes[10..<12].allSatisfy({ $0 == 0xff }) || bytes[10..<12].allSatisfy({ $0 == 0 })) {
            return isPublic(v4: embedded)
        }
        if bytes[0..<12] == [0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0] {
            return isPublic(v4: embedded)
        }
        if bytes[0..<6] == [0x00, 0x64, 0xff, 0x9b, 0x00, 0x01] {
            return false
        }
        if bytes[0] & 0xfe == 0xfc || bytes[0] == 0xff || (bytes[0] == 0xfe && bytes[1] & 0x80 == 0x80) {
            return false
        }
        return true
    }

    static func addressBytes(_ address: UnsafeMutablePointer<sockaddr>) -> [UInt8]? {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            var v4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            return withUnsafeBytes(of: &v4) { Array($0) }
        case AF_INET6:
            var v6 = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            return withUnsafeBytes(of: &v6) { Array($0) }
        default:
            return nil
        }
    }

    static func interfaceAddresses() -> Set<[UInt8]> {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else {
            return []
        }
        defer {
            freeifaddrs(list)
        }
        var result = Set<[UInt8]>()
        var entry = list
        while let current = entry {
            if let address = current.pointee.ifa_addr, let bytes = addressBytes(address) {
                result.insert(bytes)
            }
            entry = current.pointee.ifa_next
        }
        return result
    }

    static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host else {
            return false
        }
        return isPublicHost(host)
    }

    static func resolvesPublicly(_ host: String) -> Bool {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(normalizedHost(host), nil, &hints, &list) == 0 else {
            return true
        }
        defer {
            freeaddrinfo(list)
        }
        let mac = interfaceAddresses()
        var entry = list
        while let current = entry {
            if let address = current.pointee.ai_addr, let bytes = addressBytes(address), !isAllowed(bytes, mac: mac) {
                return false
            }
            entry = current.pointee.ai_next
        }
        return true
    }

    static func redirectsPrivately(_ response: HTTPURLResponse) -> Bool {
        guard (300..<400).contains(response.statusCode), let location = response.value(forHTTPHeaderField: "Location"), let target = URL(string: location, relativeTo: response.url)?.absoluteURL else {
            return false
        }
        guard ["http", "https"].contains(target.scheme?.lowercased() ?? "") else {
            return false
        }
        return !allows(target) || !resolvesPublicly(target.host ?? "")
    }

    static let gatedTimeout: TimeInterval = 195

    private func load(_ original: URLRequest, timeout requested: TimeInterval = 60, gate: String = "") -> Result<(Data, HTTPURLResponse), HarnessFailure> {
        var request = original
        let timeout = gate.isEmpty ? requested : max(requested, WebToolHandler.gatedTimeout)
        if !gate.isEmpty {
            request.timeoutInterval = timeout
        }
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<(Data, HTTPURLResponse), HarnessFailure> = .failure(HarnessFailure("the request timed out"))
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                outcome = .failure(HarnessFailure(error.localizedDescription))
            } else if let response = response as? HTTPURLResponse {
                outcome = .success((data ?? Data(), response))
            }
            semaphore.signal()
        }
        task.taskDescription = gate
        task.resume()
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            task.cancel()
            return .failure(HarnessFailure("the request timed out"))
        }
        if case let .success((_, response)) = outcome, WebToolHandler.redirectsPrivately(response) {
            return .failure(HarnessFailure("the page redirected to a private address, which web tools don't open"))
        }
        if case .success = outcome {
            guard let endpoints = redirects.endpoints(of: task.taskIdentifier, until: Date().addingTimeInterval(WebToolHandler.metricsWait)) else {
                return .failure(HarnessFailure("couldn't confirm which address the page came from, so it isn't used"))
            }
            if WebToolHandler.reachedPrivately(endpoints, mac: WebToolHandler.interfaceAddresses()) {
                return .failure(HarnessFailure("the page's server turned out to be on a private address, which web tools don't open"))
            }
        }
        return outcome
    }

    static let metricsWait: TimeInterval = 3

    struct Endpoint: Equatable {
        var address: String?
        var proxied: Bool
    }

    static func reachedPrivately(_ endpoints: [Endpoint], mac: Set<[UInt8]>) -> Bool {
        return endpoints.contains { endpoint in
            guard !endpoint.proxied else {
                return false
            }
            guard let address = endpoint.address.map({ $0.split(separator: "%").first.map(String.init) ?? $0 }), !address.isEmpty else {
                return true
            }
            var v4 = in_addr()
            if inet_pton(AF_INET, address, &v4) == 1 {
                return !isAllowed(withUnsafeBytes(of: &v4) { Array($0) }, mac: mac)
            }
            var v6 = in6_addr()
            if inet_pton(AF_INET6, address, &v6) == 1 {
                return !isAllowed(withUnsafeBytes(of: &v6) { Array($0) }, mac: mac)
            }
            return true
        }
    }

    static func url(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            text = "https://" + text
        }
        guard var components = URLComponents(string: text), let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = components.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        guard components.percentEncodedUser == nil, components.percentEncodedPassword == nil, isPublicHost(host) else {
            return nil
        }
        if ["t.me", "telegram.me"].contains(host), components.path.split(separator: "/").count == 2, components.path.split(separator: "/").last.map({ Int($0) != nil }) == true {
            var items = components.queryItems ?? []
            if !items.contains(where: { $0.name == "embed" }) {
                items.append(URLQueryItem(name: "embed", value: "1"))
            }
            components.queryItems = items
        }
        return components.url
    }

    static func decode(_ data: Data, response: HTTPURLResponse) -> String {
        if let name = response.textEncodingName {
            let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(name as CFString))
            if encoding != UInt(kCFStringEncodingInvalidId), let text = String(data: data, encoding: String.Encoding(rawValue: encoding)) {
                return text
            }
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let head = String(data: data.prefix(2048), encoding: .isoLatin1), let charset = WebText.matches(head, "charset=[\"']?([a-zA-Z0-9_-]+)").first?[1] {
            let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(charset as CFString))
            if encoding != UInt(kCFStringEncodingInvalidId), let text = String(data: data, encoding: String.Encoding(rawValue: encoding)) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func events(_ data: Data) -> [[String: Any]] {
        return String(decoding: data, as: UTF8.self).components(separatedBy: "\n").compactMap { line in
            guard line.hasPrefix("data:") else {
                return nil
            }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            return (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]
        }
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        switch tool {
        case "web_search":
            return search(arguments)
        case "web_fetch":
            return fetch(arguments)
        case "web_download":
            return download(arguments)
        case "generate_image":
            return generateImage(arguments)
        default:
            return .fail("unknown web action")
        }
    }

    private func search(_ arguments: ToolArguments) -> ToolReply {
        let query = arguments.trimmed("query")
        guard !query.isEmpty else {
            return .fail("query is required")
        }
        let limit = min(max(arguments.int("max_results") ?? 8, 1), 20)
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "q", value: query)] + (arguments.optionalString("region").map { [URLQueryItem(name: "kl", value: $0)] } ?? [])
        let started = Date()
        var engine = "duckduckgo"
        var results = duckDuckGo(components.percentEncodedQuery ?? "", limit: limit)
        if results?.isEmpty != false {
            engine = "bing"
            results = bing(query, limit: limit) ?? results
        }
        guard let results else {
            return .fail("search is unavailable right now; try again in a moment or web_fetch a known site")
        }
        journal.log("web", String(format: "search \"%@\" (%@): %d results in %.1fs", String(query.prefix(80)), engine, results.count, Date().timeIntervalSince(started)))
        return .ok(["query": query, "results": results, "next": results.isEmpty ? "No results; rephrase the query." : "web_fetch a url for the full page."])
    }

    public func indexed(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path == "/" ? "" : url.path
        let query = bare + path + (url.query.map { "?" + $0 } ?? "")
        let target = InjectionGuard.strict(url.absoluteString)
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        let started = Date()
        var found = duckDuckGo(components.percentEncodedQuery ?? "", limit: 10, timeout: 6)
        if found == nil {
            Thread.sleep(forTimeInterval: 0.9)
            found = duckDuckGo(components.percentEncodedQuery ?? "", limit: 10, timeout: 6)
        }
        let known = (found ?? []).contains { $0["url"].map(InjectionGuard.strict) == target }
        journal.log("web", String(format: "index check for %@: %@ in %.1fs", String(query.prefix(80)), known ? "found" : "not found", Date().timeIntervalSince(started)))
        return known
    }

    private func duckDuckGo(_ form: String, limit: Int, timeout: TimeInterval = 20) -> [[String: String]]? {
        searchLock.lock()
        let busy = lastDuckDuckGo.addingTimeInterval(0.8).timeIntervalSinceNow > 0
        if !busy {
            lastDuckDuckGo = Date()
        }
        searchLock.unlock()
        if busy {
            return nil
        }
        var request = URLRequest(url: URL(string: "https://html.duckduckgo.com/html/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.utf8)
        guard case let .success((data, response)) = load(request, timeout: timeout), response.statusCode == 200 else {
            return nil
        }
        return WebText.searchResults(html: WebToolHandler.decode(data, response: response), limit: limit)
    }

    private func bing(_ query: String, limit: Int, timeout: TimeInterval = 20) -> [[String: String]]? {
        var components = URLComponents(string: "https://www.bing.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: String(limit))]
        guard let url = components.url, case let .success((data, response)) = load(URLRequest(url: url), timeout: timeout), response.statusCode == 200 else {
            return nil
        }
        return WebText.bingResults(html: WebToolHandler.decode(data, response: response), limit: limit)
    }

    private func fetch(_ arguments: ToolArguments) -> ToolReply {
        guard let url = WebToolHandler.url(arguments.string("url")) else {
            return .fail("url must be a public http(s) address")
        }
        guard WebToolHandler.resolvesPublicly(url.host ?? "") else {
            return .fail("\(url.host ?? "") points to a private address, which web tools don't open")
        }
        let maxChars = min(max(arguments.int("max_chars") ?? 12000, 500), 60000)
        let offset = max(arguments.int("offset") ?? 0, 0)
        var request = URLRequest(url: url)
        request.setValue("text/html,application/xhtml+xml,application/json;q=0.9,text/plain;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let started = Date()
        switch load(request, gate: arguments.string(RedirectGates.parameter)) {
        case let .failure(error):
            return .fail("couldn't load \(url.absoluteString): \(error.message)")
        case let .success((data, response)):
            let type = (response.mimeType ?? "").lowercased()
            var result: [String: Any] = ["url": response.url?.absoluteString ?? url.absoluteString, "status": response.statusCode, "content_type": type]
            let text: String
            if type.hasPrefix("image/") || type == "application/pdf" || type.hasPrefix("audio/") || type.hasPrefix("video/") || type == "application/octet-stream" || type == "application/zip" {
                result["bytes"] = data.count
                result["next"] = "This is a file, not a page: web_download it to open it in your VM."
                return .ok(result)
            }
            guard data.count <= WebToolHandler.pageLimit else {
                return .fail("the page is larger than 8 MB; web_download it instead")
            }
            let raw = WebToolHandler.decode(data, response: response)
            if type.contains("html") || type.contains("xml") && raw.contains("<html") || type.isEmpty && raw.contains("<html") {
                let page = WebText.page(html: raw, base: response.url ?? url, links: arguments.bool("links") == true)
                result["title"] = page.title
                if !page.description.isEmpty {
                    result["description"] = page.description
                }
                if let image = page.image {
                    result["image"] = image
                }
                if !page.links.isEmpty {
                    result["links"] = page.links
                }
                text = page.text
            } else {
                text = raw
            }
            let characters = Array(text)
            let start = min(offset, characters.count)
            let end = min(start + maxChars, characters.count)
            result["text"] = String(characters[start..<end])
            result["total_chars"] = characters.count
            if end < characters.count {
                result["next_offset"] = end
            }
            if text.count < 200 && (type.contains("html")) {
                result["note"] = "Little text came back; the page may need JavaScript. Try another source from web_search."
            }
            journal.log("web", String(format: "fetched %@ (%d chars) in %.1fs", url.host ?? "", characters.count, Date().timeIntervalSince(started)))
            return .ok(result)
        }
    }

    private func download(_ arguments: ToolArguments) -> ToolReply {
        guard let url = WebToolHandler.url(arguments.string("url")) else {
            return .fail("url must be a public http(s) address")
        }
        guard WebToolHandler.resolvesPublicly(url.host ?? "") else {
            return .fail("\(url.host ?? "") points to a private address, which web tools don't open")
        }
        switch load(URLRequest(url: url), timeout: 150, gate: arguments.string(RedirectGates.parameter)) {
        case let .failure(error):
            return .fail("couldn't download \(url.absoluteString): \(error.message)")
        case let .success((data, response)):
            guard (200..<300).contains(response.statusCode) else {
                return .fail("the server answered \(response.statusCode)")
            }
            guard data.count <= WebToolHandler.fileLimit else {
                return .fail("files are at most 40 MB")
            }
            var name = response.suggestedFilename ?? url.lastPathComponent
            if name.isEmpty || name == "/" {
                name = "download"
            }
            journal.log("web", "downloaded \(name) (\(data.count) bytes) from \(url.host ?? "")")
            return .ok(["name": name, "url": response.url?.absoluteString ?? url.absoluteString, "mime_type": response.mimeType ?? "application/octet-stream", "bytes": data.count, "data": data.base64EncodedString()])
        }
    }

    private func generateImage(_ arguments: ToolArguments) -> ToolReply {
        let prompt = arguments.trimmed("prompt")
        guard !prompt.isEmpty else {
            return .fail("prompt is required")
        }
        guard let images else {
            return .fail("image generation is not available in this mode")
        }
        let endpoint: (url: URL, token: String, model: String)
        switch images() {
        case let .success(value):
            endpoint = value
        case let .failure(error):
            return .fail(error.message)
        }
        let inputs = (arguments["image_data"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        var content: [[String: Any]] = [["type": "input_text", "text": prompt]]
        for input in inputs.prefix(4) {
            guard let data = input["data"] as? String, !data.isEmpty else {
                continue
            }
            let mime = input["mime_type"] as? String ?? "image/png"
            content.append(["type": "input_image", "image_url": "data:\(mime);base64,\(data)"])
        }
        var generation: [String: Any] = ["type": "image_generation"]
        for key in ["size", "quality", "background"] {
            if let value = arguments.optionalString(key), !value.isEmpty, value != "auto" {
                generation[key] = value
            }
        }
        let payload: [String: Any] = [
            "model": endpoint.model,
            "instructions": "Call the image_generation tool exactly once to produce the picture the user asks for; edit the given images when there are any.",
            "input": [["role": "user", "content": content]],
            "tools": [generation],
            "tool_choice": ["type": "image_generation"],
            "stream": true,
            "store": false
        ]
        var request = URLRequest(url: endpoint.url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        request.timeoutInterval = 190
        let started = Date()
        switch load(request, timeout: 190) {
        case let .failure(error):
            return .fail("image generation failed: \(error.message)")
        case let .success((data, response)):
            guard response.statusCode == 200 else {
                let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let message = (object?["error"] as? [String: Any])?["message"] as? String ?? object?["detail"] as? String ?? String(decoding: data.prefix(300), as: UTF8.self)
                journal.log("web", "image generation failed (\(response.statusCode)): \(message.prefix(300))")
                return .fail("image generation failed (\(response.statusCode)): \(message)")
            }
            let events = WebToolHandler.events(data)
            guard let call = events.compactMap({ $0["item"] as? [String: Any] }).last(where: { $0["type"] as? String == "image_generation_call" && $0["result"] is String }), let base64 = call["result"] as? String, let image = Data(base64Encoded: base64) else {
                let failure = events.compactMap { event -> String? in
                    if let error = event["error"] as? [String: Any] ?? (event["response"] as? [String: Any])?["error"] as? [String: Any] {
                        return error["message"] as? String
                    }
                    return event["type"] as? String == "response.output_text.delta" ? event["delta"] as? String : nil
                }.joined()
                journal.log("web", "image generation returned no image: \(failure.prefix(300))")
                return .fail(failure.isEmpty ? "the model returned no image; rephrase the prompt" : failure)
            }
            let format = call["output_format"] as? String ?? "png"
            journal.log("web", String(format: "generated an image (%d bytes, %d inputs) in %.1fs", image.count, content.count - 1, Date().timeIntervalSince(started)))
            var result: [String: Any] = ["name": "image-\(Int(Date().timeIntervalSince1970)).\(format)", "mime_type": "image/\(format)", "bytes": image.count, "data": image.base64EncodedString()]
            if let revised = call["revised_prompt"] as? String {
                result["revised_prompt"] = revised
            }
            return .ok(result)
        }
    }
}

final class RedirectGates {
    static let shared = RedirectGates()
    static let parameter = "_redirect_gate"

    private let lock = NSLock()
    private var gates: [String: (URL?, URL) -> Bool] = [:]

    func register(_ gate: @escaping (URL?, URL) -> Bool) -> String {
        let token = UUID().uuidString
        lock.lock()
        gates[token] = gate
        lock.unlock()
        return token
    }

    func remove(_ token: String) {
        lock.lock()
        gates[token] = nil
        lock.unlock()
    }

    func allows(_ token: String?, from origin: URL?, to target: URL) -> Bool {
        guard let token, !token.isEmpty else {
            return true
        }
        lock.lock()
        let gate = gates[token]
        lock.unlock()
        guard let gate else {
            return false
        }
        if let origin, origin.host?.lowercased() == target.host?.lowercased() {
            return true
        }
        return gate(origin, target)
    }
}

final class PublicRedirects: NSObject, URLSessionTaskDelegate {
    static let capacity = 256
    private let condition = NSCondition()
    private var collected: [Int: [WebToolHandler.Endpoint]] = [:]

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let endpoints = metrics.transactionMetrics.filter { $0.resourceFetchType != .localCache }.map { WebToolHandler.Endpoint(address: $0.remoteAddress, proxied: $0.isProxyConnection) }
        condition.lock()
        if collected.count >= PublicRedirects.capacity {
            collected.removeAll()
        }
        collected[task.taskIdentifier] = endpoints
        condition.broadcast()
        condition.unlock()
    }

    func endpoints(of task: Int, until deadline: Date) -> [WebToolHandler.Endpoint]? {
        condition.lock()
        defer { condition.unlock() }
        while collected[task] == nil, Date() < deadline {
            _ = condition.wait(until: deadline)
        }
        return collected.removeValue(forKey: task)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, WebToolHandler.allows(url) else {
            completionHandler(nil)
            return
        }
        let token = task.taskDescription
        let origin = response.url
        DispatchQueue.global(qos: .utility).async {
            guard WebToolHandler.resolvesPublicly(url.host ?? ""), RedirectGates.shared.allows(token, from: origin, to: url) else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }
}

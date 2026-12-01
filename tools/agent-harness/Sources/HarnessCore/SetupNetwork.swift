import Foundation

public enum SetupNetwork {
    public struct Host: Equatable, Sendable {
        public let name: String
        public let url: String
        public let purpose: String
        public let isGitHub: Bool
    }

    public enum Kind: String, Equatable, Sendable {
        case dns
        case connect
        case tls
        case timeout
        case http
        case unknown
    }

    public struct Failure: Equatable, Sendable {
        public let host: String
        public let kind: Kind

        public init(host: String, kind: Kind) {
            self.host = host
            self.kind = kind
        }
    }

    public enum VPN: Equatable, Sendable {
        case none
        case fullTunnel(String)
        case splitTunnel(String)

        public var isActive: Bool {
            return self != .none
        }
    }

    public enum Issue: Equatable, Sendable {
        case offline
        case blocked([Failure], vpn: VPN)
    }

    public static let consolePrefix = "HARNESS_NET"
    public static let guestPrefix = "provision: network "
    public static let probeTimeout: TimeInterval = 8

    public static let hosts: [Host] = [
        Host(name: "cloud.debian.org", url: "https://cloud.debian.org/images/cloud/", purpose: "the Debian image", isGitHub: false),
        Host(name: "deb.debian.org", url: "http://deb.debian.org/debian/dists/trixie/Release", purpose: "Debian packages", isGitHub: false),
        Host(name: "raw.githubusercontent.com", url: "https://raw.githubusercontent.com/NousResearch/hermes-agent/main/README.md", purpose: "the agent installer", isGitHub: true),
        Host(name: "github.com", url: "https://github.com/NousResearch/hermes-agent", purpose: "the agent's code", isGitHub: true),
        Host(name: "objects.githubusercontent.com", url: "https://objects.githubusercontent.com/", purpose: "release downloads", isGitHub: true),
        Host(name: "opencode.ai", url: "https://opencode.ai/install", purpose: "the coding agent", isGitHub: false),
        Host(name: "pypi.org", url: "https://pypi.org/simple/pip/", purpose: "Python packages", isGitHub: false),
        Host(name: "files.pythonhosted.org", url: "https://files.pythonhosted.org/", purpose: "Python packages", isGitHub: false)
    ]

    public static let guestHosts = ["deb.debian.org", "raw.githubusercontent.com", "github.com", "opencode.ai", "pypi.org"]

    public static func curlKind(exitCode: Int32) -> Kind {
        switch exitCode {
        case 5, 6:
            return .dns
        case 7:
            return .connect
        case 28:
            return .timeout
        case 35, 51, 53, 54, 58, 59, 60, 77, 80, 83, 90, 91:
            return .tls
        case 22:
            return .http
        default:
            return .unknown
        }
    }

    public static func failure(fromLine rawLine: String) -> Failure? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: [Substring]
        if let range = line.range(of: guestPrefix) {
            fields = line[range.upperBound...].split(separator: " ")
        } else if let range = line.range(of: consolePrefix + " fail ") {
            fields = line[range.upperBound...].split(separator: " ")
        } else {
            return aptFailure(line)
        }
        guard fields.count >= 2, let host = validHost(String(fields[0])) else {
            return nil
        }
        fields.removeFirst()
        return Failure(host: host, kind: Kind(rawValue: String(fields[0])) ?? .unknown)
    }

    static func aptFailure(_ line: String) -> Failure? {
        let markers = ["Temporary failure resolving '", "Could not resolve '", "Could not connect to ", "Failed to connect to ", "Unable to connect to ", "Could not handshake with "]
        guard let marker = markers.first(where: { line.contains($0) }), let range = line.range(of: marker) else {
            return nil
        }
        let token = line[range.upperBound...].prefix { !"' :()\",".contains($0) }
        guard let host = validHost(String(token)) else {
            return nil
        }
        let lowered = line.lowercased()
        let kind: Kind
        if marker.contains("resolv") {
            kind = .dns
        } else if lowered.contains("timed out") || lowered.contains("timeout") {
            kind = .timeout
        } else if marker.contains("handshake") || lowered.contains("certificate") {
            kind = .tls
        } else {
            kind = .connect
        }
        return Failure(host: host, kind: kind)
    }

    static func validHost(_ value: String) -> String? {
        let host = value.lowercased()
        guard host.contains("."), host.count <= 253, host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }), host.first?.isLetter == true || host.first?.isNumber == true else {
            return nil
        }
        return host
    }

    public static func failures(inConsole text: String) -> [Failure] {
        var seen: [Failure] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if let failure = failure(fromLine: String(line)), !seen.contains(where: { $0.host == failure.host }) {
                seen.append(failure)
            }
        }
        return seen
    }

    public static func vpn(connections: String, routes: String, defaultRoute: String) -> VPN {
        let tunnel: (String) -> Bool = { name in
            ["utun", "ipsec", "ppp", "tun", "tap", "wg"].contains { name.hasPrefix($0) }
        }
        let defaultInterface = defaultRoute.split(separator: "\n").compactMap { line -> String? in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "interface" else {
                return nil
            }
            return parts[1].trimmingCharacters(in: .whitespaces)
        }.first
        let service = connections.split(separator: "\n").first { $0.contains("(Connected)") }.map { line in
            line.split(separator: "\"").dropFirst().first.map(String.init) ?? "VPN"
        }
        if let defaultInterface, tunnel(defaultInterface) {
            return .fullTunnel(service ?? defaultInterface)
        }
        var halves: [String: Set<String>] = [:]
        var routed: [String] = []
        for line in routes.split(separator: "\n") {
            let columns = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard columns.count >= 4, let interface = columns.last, tunnel(interface) else {
                continue
            }
            let destination = columns[0]
            if destination == "0/1" || destination == "128.0/1" || destination == "default" {
                halves[interface, default: []].insert(destination)
            }
            if !destination.hasPrefix("169.254"), !destination.hasPrefix("fe80"), !destination.contains(":"), !routed.contains(interface) {
                routed.append(interface)
            }
        }
        if let interface = halves.first(where: { $0.value.contains("default") || ($0.value.contains("0/1") && $0.value.contains("128.0/1")) })?.key {
            return .fullTunnel(service ?? interface)
        }
        if let name = service ?? routed.first {
            return .splitTunnel(name)
        }
        return .none
    }

    public static func vpnHint(_ vpn: VPN, language: String? = nil) -> String {
        switch vpn {
        case let .fullTunnel(name), let .splitTunnel(name):
            let named = name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") ? CoreL10n.string("setupNetwork.vpn.name", language: language) : name
            return CoreL10n.string("setupNetwork.vpn.hint", language: language, arguments: [CoreL10n.argument(named)]) //TODOLANG
        case .none:
            return ""
        }
    }

    public static func issue(probes: [(host: Host, failure: Kind?)], vpn: VPN) -> Issue? {
        let failed = probes.compactMap { probe in probe.failure.map { Failure(host: probe.host.name, kind: $0) } }
        guard !failed.isEmpty else {
            return nil
        }
        if failed.count == probes.count, failed.allSatisfy({ $0.kind == .dns || $0.kind == .connect || $0.kind == .timeout }) {
            return .offline
        }
        return .blocked(failed, vpn: vpn)
    }

    public static func describe(_ kind: Kind, language: String? = nil) -> String {
        switch kind {
        case .dns:
            return CoreL10n.string("setupNetwork.failure.dns", language: language) //TODOLANG
        case .connect:
            return CoreL10n.string("setupNetwork.failure.connect", language: language) //TODOLANG
        case .tls:
            return CoreL10n.string("setupNetwork.failure.tls", language: language) //TODOLANG
        case .timeout:
            return CoreL10n.string("setupNetwork.failure.timeout", language: language) //TODOLANG
        case .http:
            return CoreL10n.string("setupNetwork.failure.http", language: language) //TODOLANG
        case .unknown:
            return CoreL10n.string("setupNetwork.failure.unknown", language: language) //TODOLANG
        }
    }

    public static var gitHubHint: String { CoreL10n.tr("setupNetwork.github") }
    static func gitHubMessage(language: String?) -> String { return CoreL10n.string("setupNetwork.github", language: language) } //TODOLANG
    public static var proxyHint: String { CoreL10n.tr("setupNetwork.proxy") }
    static func proxyMessage(language: String?) -> String { return CoreL10n.string("setupNetwork.proxy", language: language) } //TODOLANG
    public static var offlineMessage: String { CoreL10n.tr("setupNetwork.offline") }
    static func offlineText(language: String?) -> String { return CoreL10n.string("setupNetwork.offline", language: language) } //TODOLANG

    public static func message(_ failures: [Failure], vpn: VPN, guest: Bool, language: String? = nil) -> String {
        guard let first = failures.first else {
            return guest ? CoreL10n.string("setupNetwork.download", language: language) : "" //TODOLANG
        }
        let listed = failures.prefix(3).map { "\($0.host) \(describe($0.kind, language: language))" }.joined(separator: ", ")
        var parts = [CoreL10n.string("setupNetwork.download.detail", language: language, arguments: [CoreL10n.argument(purpose(of: first.host, language: language)), CoreL10n.argument(listed)])] //TODOLANG
        let gitHubOnly = failures.allSatisfy { failure in hosts.first(where: { $0.name == failure.host })?.isGitHub ?? failure.host.contains("github") }
        if vpn.isActive && (guest || !gitHubOnly) {
            parts.append(vpnHint(vpn, language: language))
        } else if gitHubOnly {
            parts.append(gitHubMessage(language: language))
        } else if failures.contains(where: { $0.kind == .tls }) {
            parts.append(proxyMessage(language: language))
        } else if guest {
            parts.append(CoreL10n.string("setupNetwork.firewall", language: language)) //TODOLANG
        }
        return parts.joined(separator: " ")
    }

    public static func message(_ issue: Issue, language: String? = nil) -> String {
        switch issue {
        case .offline:
            return offlineText(language: language)
        case let .blocked(failures, vpn):
            return message(failures, vpn: vpn, guest: false, language: language)
        }
    }

    public static func probe(_ hosts: [Host] = SetupNetwork.hosts, timeout: TimeInterval = probeTimeout, fetch: ((URL, TimeInterval) -> Kind?)? = nil) -> [(host: Host, failure: Kind?)] {
        let fetch = fetch ?? SetupNetwork.fetch
        var results = [Kind?](repeating: .unknown, count: hosts.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: hosts.count) { index in
            let outcome: Kind? = URL(string: hosts[index].url).map { fetch($0, timeout) } ?? .unknown
            lock.lock()
            results[index] = outcome
            lock.unlock()
        }
        return hosts.indices.map { (hosts[$0], results[$0]) }
    }

    static func fetch(_ url: URL, timeout: TimeInterval) -> Kind? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 2
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var outcome: Kind? = .timeout
        session.dataTask(with: request) { _, response, error in
            lock.lock()
            if response is HTTPURLResponse {
                outcome = nil
            } else if let error = error as? URLError {
                outcome = kind(error)
            } else {
                outcome = .unknown
            }
            lock.unlock()
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 3)
        lock.lock()
        defer { lock.unlock() }
        return outcome
    }

    static func kind(_ error: URLError) -> Kind {
        switch error.code {
        case .cannotFindHost, .dnsLookupFailed:
            return .dns
        case .timedOut:
            return .timeout
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
            return .tls
        case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed:
            return .connect
        default:
            return .unknown
        }
    }

    public static func currentVPN() -> VPN {
        return vpn(connections: run("/usr/sbin/scutil", ["--nc", "list"]), routes: run("/usr/sbin/netstat", ["-rn", "-f", "inet"]), defaultRoute: run("/sbin/route", ["-n", "get", "default"]))
    }

    static func run(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ""
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    public static func preflight(probe: () -> [(host: Host, failure: Kind?)] = { SetupNetwork.probe() }, vpn: () -> VPN = SetupNetwork.currentVPN) -> Issue? {
        return issue(probes: probe(), vpn: vpn())
    }

    static func purpose(of host: String, language: String? = nil) -> String {
        let purpose = hosts.first(where: { $0.name == host })?.purpose ?? (host.contains("debian") ? "Debian packages" : "what it needs")
        switch purpose {
        case "the Debian image":
            return CoreL10n.string("setupNetwork.purpose.image", language: language)
        case "Debian packages":
            return CoreL10n.string("setupNetwork.purpose.debian", language: language)
        case "the agent installer":
            return CoreL10n.string("setupNetwork.purpose.installer", language: language)
        case "the agent's code":
            return CoreL10n.string("setupNetwork.purpose.code", language: language)
        case "release downloads":
            return CoreL10n.string("setupNetwork.purpose.release", language: language)
        case "the coding agent":
            return CoreL10n.string("setupNetwork.purpose.coding", language: language)
        case "Python packages":
            return CoreL10n.string("setupNetwork.purpose.python", language: language)
        case "what it needs":
            return CoreL10n.string("setupNetwork.purpose.other", language: language)
        default:
            return purpose
        }
    }
}

extension Harness {
    public static let provisionNetworkGrace: TimeInterval = 180
    static let consoleTailBytes = 256 * 1024

    static func consoleTail(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return ""
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > UInt64(consoleTailBytes) ? size - UInt64(consoleTailBytes) : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    static func blocksPackages(_ failures: [SetupNetwork.Failure]) -> Bool {
        return failures.contains { $0.host.contains("debian") }
    }

    public func preflightNetwork() -> SetupNetwork.Issue? {
        let issue = SetupNetwork.preflight()
        if let issue {
            journal.log("provision", "network check before setup: \(SetupNetwork.message(issue, language: "en"))")
        }
        return issue
    }
}

extension GuestScripts {
    static var networkCheckScript: String {
        let hosts = SetupNetwork.guestHosts.map { host in host == "deb.debian.org" ? "('\(host)', 80, False)" : "('\(host)', 443, True)" }.joined(separator: ", ")
        return """
        import socket, ssl, threading, time
        hosts = [\(hosts)]
        lock = threading.Lock()
        def check(host, port, secure):
          kind = 'unknown'
          for attempt in range(3):
            try:
              socket.getaddrinfo(host, port, socket.AF_INET)
            except Exception:
              kind = 'dns'
              time.sleep(5)
              continue
            try:
              conn = socket.create_connection((host, port), 8)
              if secure:
                conn = ssl.create_default_context().wrap_socket(conn, server_hostname=host)
              conn.close()
              return 'ok'
            except socket.timeout:
              kind = 'timeout'
            except ssl.SSLError:
              return 'tls'
            except Exception:
              kind = 'connect'
            time.sleep(5)
          return kind
        def run(host, port, secure):
          result = check(host, port, secure)
          line = '\(SetupNetwork.consolePrefix) ok ' + host if result == 'ok' else '\(SetupNetwork.consolePrefix) fail ' + host + ' ' + result
          with lock:
            for path in ('/dev/hvc0', '/var/log/harness-net.log'):
              try:
                with open(path, 'a') as out:
                  out.write(line + chr(10))
              except Exception:
                pass
        threads = [threading.Thread(target=run, args=entry) for entry in hosts]
        for thread in threads:
          thread.start()
        for thread in threads:
          thread.join()
        """
    }

    static var networkCheckCommand: String {
        let lines = ["cat > /run/harness-netcheck.py <<'HARNESS_NETCHECK'"] + networkCheckScript.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) + ["HARNESS_NETCHECK", "nohup python3 /run/harness-netcheck.py >/dev/null 2>&1 &"]
        return "- |\n" + lines.map { "    " + $0 }.joined(separator: "\n")
    }
}

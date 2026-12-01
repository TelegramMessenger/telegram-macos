import Foundation

public struct AgentVersion: Comparable, Equatable, CustomStringConvertible, Codable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ text: String) {
        guard let regex = try? NSRegularExpression(pattern: #"v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z][0-9A-Za-z.]*))?"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: text) else {
                return nil
            }
            return String(text[range])
        }
        guard let major = group(1).flatMap(Int.init), let minor = group(2).flatMap(Int.init) else {
            return nil
        }
        self.init(major: major, minor: minor, patch: group(3).flatMap(Int.init) ?? 0, prerelease: group(4))
    }

    public var isPrerelease: Bool {
        return prerelease != nil
    }

    public var description: String {
        return "v\(major).\(minor).\(patch)" + (prerelease.map { "-\($0)" } ?? "")
    }

    public static func < (lhs: AgentVersion, rhs: AgentVersion) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, _):
            return false
        case (_, nil):
            return true
        case let (left?, right?):
            let a = left.split(separator: ".")
            let b = right.split(separator: ".")
            for (x, y) in zip(a, b) where x != y {
                if let i = Int(x), let j = Int(y) {
                    return i < j
                }
                if Int(x) != nil {
                    return true
                }
                if Int(y) != nil {
                    return false
                }
                return x < y
            }
            return a.count < b.count
        }
    }
}

public enum HermesCompatibility {
    public static let tested = AgentVersion(major: 0, minor: 22, patch: 7)

    public static func isTested(_ version: AgentVersion) -> Bool {
        return version <= tested
    }
}

public struct HermesRelease: Codable, Equatable {
    public let tag: String
    public let commit: String?
    public let url: String
    public let publishedAt: Date?

    public init(tag: String, commit: String?, url: String, publishedAt: Date? = nil) {
        self.tag = tag
        self.commit = commit.flatMap { HermesInstaller.isCommit($0) ? $0 : nil }
        self.url = url
        self.publishedAt = publishedAt
    }

    public var version: AgentVersion? {
        return AgentVersion(tag)
    }
}

public final class HermesReleases {
    public typealias Fetch = (URLRequest) -> (status: Int, headers: [String: String], body: Data, url: URL?)?

    public static let repository = "NousResearch/hermes-agent"
    public static let checkInterval: TimeInterval = 24 * 60 * 60
    public static let apiURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static let pageURL = URL(string: "https://github.com/\(repository)/releases/latest")!

    struct Cache: Codable, Equatable {
        var release: HermesRelease?
        var etag: String?
        var checked: Date?
    }

    private let cacheURL: URL?
    private let fetch: Fetch
    private let now: () -> Date
    private let lock = NSLock()
    private var cache: Cache

    public init(cacheURL: URL?, fetch: Fetch? = nil, now: @escaping () -> Date = Date.init) {
        self.cacheURL = cacheURL
        self.fetch = fetch ?? HermesReleases.urlSessionFetch
        self.now = now
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let stored = try? JSONDecoder().decode(Cache.self, from: data) {
            cache = stored
        } else {
            cache = Cache()
        }
    }

    public var cached: HermesRelease? {
        lock.lock()
        defer { lock.unlock() }
        return cache.release
    }

    public func latest(force: Bool = false) -> HermesRelease? {
        lock.lock()
        let current = cache
        lock.unlock()
        if !force, let checked = current.checked, now().timeIntervalSince(checked) < HermesReleases.checkInterval, current.release != nil {
            return current.release
        }
        var next = current
        next.checked = now()
        var request = URLRequest(url: HermesReleases.apiURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Dictator", forHTTPHeaderField: "User-Agent")
        if let etag = current.etag, current.release != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let response = fetch(request) {
            if response.status == 304, current.release != nil {
                store(next)
                return current.release
            }
            if response.status == 200, let release = HermesReleases.parse(api: response.body) {
                next.release = release
                next.etag = response.headers.first(where: { $0.key.lowercased() == "etag" })?.value
                store(next)
                return release
            }
        }
        var page = URLRequest(url: HermesReleases.pageURL, timeoutInterval: 15)
        page.httpMethod = "HEAD"
        page.setValue("Dictator", forHTTPHeaderField: "User-Agent")
        if let response = fetch(page), let url = response.url ?? response.headers.first(where: { $0.key.lowercased() == "location" }).flatMap({ URL(string: $0.value) }), let tag = HermesReleases.tag(fromReleaseURL: url) {
            let commit = current.release?.tag == tag ? current.release?.commit : nil
            let release = HermesRelease(tag: tag, commit: commit, url: url.absoluteString)
            next.release = release
            store(next)
            return release
        }
        return current.release
    }

    private func store(_ value: Cache) {
        lock.lock()
        cache = value
        lock.unlock()
        guard let cacheURL, let data = try? JSONEncoder().encode(value) else {
            return
        }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }

    static func parse(api body: Data) -> HermesRelease? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let tag = object["tag_name"] as? String, HermesInstaller.isTag(tag),
              object["draft"] as? Bool != true, object["prerelease"] as? Bool != true else {
            return nil
        }
        let published = (object["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return HermesRelease(tag: tag, commit: object["target_commitish"] as? String, url: object["html_url"] as? String ?? "https://github.com/\(repository)/releases/tag/\(tag)", publishedAt: published)
    }

    static func tag(fromReleaseURL url: URL) -> String? {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "tag"), index + 1 < parts.count else {
            return nil
        }
        let tag = parts[index + 1]
        return HermesInstaller.isTag(tag) ? tag : nil
    }

    static func urlSessionFetch(_ request: URLRequest) -> (status: Int, headers: [String: String], body: Data, url: URL?)? {
        let done = DispatchSemaphore(value: 0)
        var result: (Int, [String: String], Data, URL?)?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (key, value) in http.allHeaderFields {
                    headers["\(key)"] = "\(value)"
                }
                result = (http.statusCode, headers, data ?? Data(), http.url)
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + request.timeoutInterval + 5)
        return result
    }
}

public enum HermesInstaller {
    public static let checkout = "$HOME/.hermes/hermes-agent"
    public static let mainScript = "https://raw.githubusercontent.com/\(HermesReleases.repository)/main/scripts/install.sh"

    public static func isTag(_ value: String) -> Bool {
        return value.range(of: #"^v?\d+\.\d+(\.\d+)?(-[0-9A-Za-z][0-9A-Za-z.]*)?$"#, options: .regularExpression) != nil
    }

    public static func isCommit(_ value: String) -> Bool {
        return value.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil
    }

    public static func scriptURL(_ release: HermesRelease?) -> String {
        guard let release, isTag(release.tag) else {
            return mainScript
        }
        return "https://raw.githubusercontent.com/\(HermesReleases.repository)/\(release.tag)/scripts/install.sh"
    }

    public static func arguments(channel: String, release: HermesRelease?) -> String {
        let safeChannel = channel == "main" ? "main" : "stable"
        var arguments = "--non-interactive --skip-browser --skip-computer-use --channel \(safeChannel)"
        if let commit = release?.commit, isCommit(commit), safeChannel == "stable" {
            arguments += " --commit \(commit)"
        }
        return arguments
    }

    public static func updateScript(_ release: HermesRelease, channel: String) -> String {
        guard release.commit != nil else {
            return """
            set -o pipefail
            echo "updating with hermes update (no release commit known)"
            "$HOME/.local/bin/hermes" update </dev/null
            """
        }
        return """
        set -o pipefail
        git -C "\(checkout)" fetch --force --tags origin main || exit 10
        curl -fsSL --connect-timeout 20 --max-time 180 --retry 3 --retry-delay 5 "\(scriptURL(release))" -o /tmp/hermes-update.sh || exit 11
        bash /tmp/hermes-update.sh \(arguments(channel: channel, release: release)) </dev/null
        """
    }

    public static let probeCommand = #"cd "$HOME/.hermes/hermes-agent" 2>/dev/null && { echo "tag=$(git describe --tags --exact-match 2>/dev/null)"; echo "commit=$(git rev-parse HEAD 2>/dev/null)"; }; echo "line=$("$HOME/.local/bin/hermes" --version 2>&1 | head -n 1)"; echo "servers-begin"; awk '/^mcp_servers:/{inside=1; next} /^[^ #]/{inside=0} inside && /^  [A-Za-z0-9_.-]+:/{sub(/^  /, ""); sub(/:.*/, ""); print}' "$HOME/.hermes/config.yaml" 2>/dev/null; echo "servers-end""#

    public static let logMarkCommand = #"{ find "$HOME/.hermes/logs" -name '*.log' 2>/dev/null | while IFS= read -r file; do now=$(stat -c '%i %s' "$file" 2>/dev/null) || continue; lead=${now#* }; [ "$lead" -gt 256 ] && lead=256; printf '%s %s %s\n' "$now" "$(head -c "$lead" "$file" 2>/dev/null | cksum | cut -d ' ' -f 1)" "$file"; done > "$HOME/.harness/agent-update.logs" 2>/dev/null; true; }"#

    public static let logScanCommand = #"marks="$HOME/.harness/agent-update.logs"; find "$HOME/.hermes/logs" -name '*.log' 2>/dev/null | while IFS= read -r file; do now=$(stat -c '%i %s' "$file" 2>/dev/null) || continue; was=$(awk -v file="$file" '{ path = $0; sub(/^[0-9]+ [0-9]+ [0-9]+ /, "", path); if (path == file) print $1 " " $2 " " $3 }' "$marks" 2>/dev/null | tail -n 1); inode=${was%% *}; rest=${was#* }; size=${rest%% *}; sum=${rest#* }; lead=${size:-0}; [ "$lead" -gt 256 ] 2>/dev/null && lead=256; if [ -n "$was" ] && [ "$inode" = "${now% *}" ] && [ "$size" -le "${now#* }" ] && [ "$(head -c "$lead" "$file" | cksum | cut -d ' ' -f 1)" = "$sum" ]; then tail -c +$((size + 1)) "$file"; else cat "$file"; fi; done 2>/dev/null | grep -a -i -E 'mcp.*(fail|error|could not|couldn.t)|traceback' | grep -a -v -E 'agent\.tool_executor' | tail -n 20"#
}

public struct AgentInstall: Equatable {
    public let tag: String?
    public let commit: String?
    public let line: String
    public let servers: [String]

    public var version: AgentVersion? {
        return tag.flatMap(AgentVersion.init) ?? AgentVersion(line)
    }

    public var label: String {
        return version?.description ?? (line.isEmpty ? "unknown" : line)
    }

    public static func parse(_ output: String) -> AgentInstall {
        var tag: String?
        var commit: String?
        var line = ""
        var servers: [String] = []
        var inServers = false
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text == "servers-begin" {
                inServers = true
            } else if text == "servers-end" {
                inServers = false
            } else if inServers {
                if !text.isEmpty {
                    servers.append(text)
                }
            } else if text.hasPrefix("tag=") {
                let value = String(text.dropFirst(4))
                tag = HermesInstaller.isTag(value) ? value : nil
            } else if text.hasPrefix("commit=") {
                let value = String(text.dropFirst(7))
                commit = HermesInstaller.isCommit(value) ? value : nil
            } else if text.hasPrefix("line=") {
                line = String(text.dropFirst(5))
            }
        }
        return AgentInstall(tag: tag, commit: commit, line: line, servers: servers)
    }
}

public enum AgentUpdateStep: String, Equatable, CaseIterable {
    case waitingForIdle
    case restorePoint
    case updating
    case restarting
    case checking
    case rollingBack

    public var title: String {
        switch self {
        case .waitingForIdle: return CoreL10n.tr("agentUpdates.waiting.for.the.agent.to.finish") //TODOLANG
        case .restorePoint: return CoreL10n.tr("agentUpdates.making.a.restore.point") //TODOLANG
        case .updating: return CoreL10n.tr("agentUpdates.updating") //TODOLANG
        case .restarting: return CoreL10n.tr("agentUpdates.restarting.the.agent") //TODOLANG
        case .checking: return CoreL10n.tr("agentUpdates.checking.the.agent") //TODOLANG
        case .rollingBack: return CoreL10n.tr("agentUpdates.rolling.back") //TODOLANG
        }
    }
}

public enum AgentUpdateOutcome: Equatable {
    case updated(from: String, to: String)
    case upToDate(String)
    case rolledBack(failed: String, check: String, kept: String, blamesRelease: Bool)
    case aborted(String)

    public var message: String {
        switch self {
        case let .updated(from, to):
            return CoreL10n.tr("agentUpdates.hermes.is.updated.from.to", CoreL10n.argument(from), CoreL10n.argument(to)) //TODOLANG
        case let .upToDate(version):
            return CoreL10n.tr("agentUpdates.hermes.is.up.to.date", CoreL10n.argument(version)) //TODOLANG
        case let .rolledBack(failed, check, kept, _):
            return CoreL10n.tr("agentUpdates.hermes.failed.kept", CoreL10n.argument(failed), CoreL10n.argument(check), CoreL10n.argument(kept)) //TODOLANG
        case let .aborted(reason):
            return CoreL10n.tr("agentUpdates.hermes.wasn.t.updated", CoreL10n.argument(reason)) //TODOLANG
        }
    }

    public var englishMessage: String {
        switch self {
        case let .updated(from, to):
            return "Hermes is updated from \(from) to \(to)." //TODOLANG
        case let .upToDate(version):
            return "Hermes \(version) is up to date." //TODOLANG
        case let .rolledBack(failed, check, kept, _):
            return "Hermes \(failed) failed \(check); kept \(kept)." //TODOLANG
        case let .aborted(reason):
            return "Hermes wasn't updated: \(reason)" //TODOLANG
        }
    }
}

public protocol AgentUpdateDriver: AnyObject {
    var blocker: String? { get }
    var localizedBlocker: String? { get }
    var isIdle: Bool { get }
    func hasRoom() -> Bool
    func stopVM() -> Result<Void, HarnessFailure>
    func startVM() -> Result<Void, HarnessFailure>
    func makeRestorePoint() -> Result<Void, HarnessFailure>
    func restoreRestorePoint() -> Result<Void, HarnessFailure>
    func run(_ command: String, timeout: Int) -> Result<VMCommandResult, HarnessFailure>
    func smokeTurn() -> Result<Void, HarnessFailure>
    func pause(_ seconds: TimeInterval)
    func log(_ text: String)
    func installReplaced()
    var reinstallsSameVersion: Bool { get }
}

extension AgentUpdateDriver {
    public var localizedBlocker: String? { blocker }

    public func installReplaced() {}

    public var reinstallsSameVersion: Bool { false }
}

public final class AgentUpdater {
    public static let networkWait = "for i in $(seq 1 45); do getent hosts github.com >/dev/null 2>&1 && exit 0; sleep 2; done; exit 1"
    public static let hosts = ["github.com", "api.github.com", "codeload.github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com", "pypi.org", "files.pythonhosted.org"]
    public static let idleWait: TimeInterval = 30 * 60
    public static let idlePoll: TimeInterval = 10
    public static let updatePoll: TimeInterval = 5
    public static let updateTimeout: TimeInterval = 20 * 60
    public static let probeAttempts = 4
    public static let probeRetryDelay: TimeInterval = 15
    public static let nightPause: TimeInterval = 12 * 60 * 60
    static let logFile = "$HOME/.harness/agent-update.log"
    static let codeFile = "$HOME/.harness/agent-update.code"

    private let driver: AgentUpdateDriver
    private var presentationValue: String?

    public init(driver: AgentUpdateDriver) {
        self.driver = driver
    }

    public func probe() -> AgentInstall? {
        guard case let .success(result) = driver.run(HermesInstaller.probeCommand, timeout: 120), result.code == 0 else {
            return nil
        }
        return AgentInstall.parse(result.output)
    }

    public func run(target: HermesRelease, channel: String = "stable", progress: (AgentUpdateStep) -> Void = { _ in }) -> AgentUpdateOutcome {
        presentationValue = nil
        if let blocker = driver.blocker {
            return aborted(CoreL10n.Message(english: blocker, localized: driver.localizedBlocker ?? blocker))
        }
        guard let targetVersion = target.version else {
            return aborted(CoreL10n.message("agentUpdate.reason.the.release.has.no.version", target.tag)) //TODOLANG
        }
        progress(.waitingForIdle)
        var waited: TimeInterval = 0
        while !driver.isIdle {
            guard waited < AgentUpdater.idleWait else {
                return aborted(CoreL10n.message("agentUpdate.reason.the.agent.stayed.busy.for.minutes.try.again", Int(AgentUpdater.idleWait / 60))) //TODOLANG
            }
            driver.pause(AgentUpdater.idlePoll)
            waited += AgentUpdater.idlePoll
        }
        guard let before = probe() else {
            return aborted(CoreL10n.message("agentUpdate.reason.dictator.couldn.t.read.the.installed.version")) //TODOLANG
        }
        if let installed = before.version, installed >= targetVersion, !(driver.reinstallsSameVersion && installed == targetVersion) {
            return .upToDate(installed.description)
        }
        guard driver.hasRoom() else {
            return aborted(CoreL10n.message("agentUpdate.reason.there.isn.t.enough.free.space.for.a")) //TODOLANG
        }
        driver.log("updating Hermes \(before.label) → \(target.tag)\(target.commit.map { " (\($0.prefix(12)))" } ?? "")")
        progress(.restorePoint)
        if case let .failure(error) = driver.stopVM() {
            return aborted(CoreL10n.message("agentUpdate.reason.the.agent.didn.t.stop", error.localizedText)) //TODOLANG
        }
        if case let .failure(error) = driver.makeRestorePoint() {
            _ = driver.startVM()
            return aborted(CoreL10n.message("agentUpdate.reason.couldn.t.make.a.restore.point", error.localizedText)) //TODOLANG
        }
        if case let .failure(error) = driver.startVM() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.to.start.before.the.update", error.localizedText), kept: before.label, blamesRelease: false, progress: progress) //TODOLANG
        }
        progress(.updating)
        if let failure = runUpdate(target, channel: channel) {
            return rollBack(failed: target.tag, check: failure.check, kept: before.label, blamesRelease: failure.blamesRelease, progress: progress)
        }
        progress(.restarting)
        if case let .failure(error) = driver.stopVM() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.to.stop.after.the.update", error.localizedText), kept: before.label, blamesRelease: false, progress: progress) //TODOLANG
        }
        if case let .failure(error) = driver.startVM() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.to.start", error.localizedText), kept: before.label, blamesRelease: true, progress: progress) //TODOLANG
        }
        progress(.checking)
        if let failure = check(target: targetVersion, before: before) {
            return rollBack(failed: target.tag, check: failure, kept: before.label, blamesRelease: true, progress: progress)
        }
        driver.log("Hermes \(before.label) → \(targetVersion) passed every check")
        return .updated(from: before.label, to: targetVersion.description)
    }

    public func runReport(target: HermesRelease, channel: String = "stable", progress: (AgentUpdateStep) -> Void = { _ in }) -> (outcome: AgentUpdateOutcome, message: String) {
        let outcome = run(target: target, channel: channel, progress: progress)
        return (outcome, presentationValue ?? outcome.message)
    }

    private func aborted(_ reason: CoreL10n.Message) -> AgentUpdateOutcome {
        presentationValue = CoreL10n.tr("agentUpdates.hermes.wasn.t.updated", reason.localized)
        return .aborted(reason.english)
    }

    static let setupExits: Set<String> = ["10", "11"]

    private func runUpdate(_ target: HermesRelease, channel: String) -> (check: CoreL10n.Message, blamesRelease: Bool)? {
        if case let .success(ready) = driver.run(AgentUpdater.networkWait, timeout: 110), ready.code != 0 {
            driver.log("the agent's computer couldn't look up github.com for 90 s after starting; updating anyway")
        }
        let script = HermesInstaller.updateScript(target, channel: channel)
        let encoded = Data(script.utf8).base64EncodedString()
        let launch = "mkdir -p \"$HOME/.harness\" && rm -f \(AgentUpdater.codeFile) && \(HermesInstaller.logMarkCommand) && (setsid bash -c 'echo \(encoded) | base64 -d > /tmp/agent-update.sh; bash /tmp/agent-update.sh > \(AgentUpdater.logFile) 2>&1; echo $? > \(AgentUpdater.codeFile)' </dev/null >/dev/null 2>&1 &) && echo started"
        guard case let .success(started) = driver.run(launch, timeout: 30), started.code == 0 else {
            return (CoreL10n.message("agentUpdate.reason.to.start.the.update"), false) //TODOLANG
        }
        var waited: TimeInterval = 0
        while waited < AgentUpdater.updateTimeout {
            driver.pause(AgentUpdater.updatePoll)
            waited += AgentUpdater.updatePoll
            guard case let .success(poll) = driver.run("cat \(AgentUpdater.codeFile) 2>/dev/null", timeout: 15) else {
                continue
            }
            let code = poll.output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else {
                continue
            }
            let tail = (try? driver.run("tail -n 60 \(AgentUpdater.logFile)", timeout: 15).get().output) ?? ""
            driver.log("update output:\n\(tail)")
            guard code == "0" else {
                return (CoreL10n.message("agentUpdate.reason.the.update.command.exit", code), !AgentUpdater.setupExits.contains(code)) //TODOLANG
            }
            _ = driver.run(HermesInstaller.logMarkCommand, timeout: 30)
            driver.installReplaced()
            return nil
        }
        return (CoreL10n.message("agentUpdate.reason.the.update.command.which.didn.t.finish.in", Int(AgentUpdater.updateTimeout / 60)), false) //TODOLANG
    }

    private func probeAfterUpdate() -> AgentInstall? {
        for attempt in 1 ... AgentUpdater.probeAttempts {
            if let install = probe() {
                return install
            }
            if attempt < AgentUpdater.probeAttempts {
                driver.log("the version check got no answer (try \(attempt) of \(AgentUpdater.probeAttempts)); asking again in \(Int(AgentUpdater.probeRetryDelay)) s")
                driver.pause(AgentUpdater.probeRetryDelay)
            }
        }
        return nil
    }

    private func check(target: AgentVersion, before: AgentInstall) -> CoreL10n.Message? {
        guard let after = probeAfterUpdate() else {
            return CoreL10n.message("agentUpdate.reason.the.version.check.hermes.didn.t.answer") //TODOLANG
        }
        guard after.version == target else {
            return CoreL10n.message("agentUpdate.reason.the.version.check.it.reports", after.label) //TODOLANG
        }
        let missing = before.servers.filter { !after.servers.contains($0) }
        guard missing.isEmpty else {
            return CoreL10n.message("agentUpdate.reason.the.tools.check.missing", missing.joined(separator: ", ")) //TODOLANG
        }
        if case let .success(scan) = driver.run(HermesInstaller.logScanCommand, timeout: 30), !scan.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            driver.log("Hermes logs after the update:\n\(scan.output)")
            return CoreL10n.message("agentUpdate.reason.the.tools.check.errors.loading.tools") //TODOLANG
        }
        if case let .failure(error) = driver.smokeTurn() {
            return CoreL10n.message("agentUpdate.reason.a.test.reply", error.localizedText) //TODOLANG
        }
        return nil
    }

    private func rollBack(failed: String, check: CoreL10n.Message, kept: String, blamesRelease: Bool, progress: (AgentUpdateStep) -> Void) -> AgentUpdateOutcome {
        progress(.rollingBack)
        driver.log("Hermes \(failed) failed \(check.english); restoring \(kept)")
        _ = driver.stopVM()
        if case let .failure(error) = driver.restoreRestorePoint() {
            driver.log("the restore point couldn't be put back: \(error.message)")
            return aborted(CoreL10n.message("agentUpdate.reason.hermes.failed.and.the.restore.point.couldn.t", failed, check, error.localizedText)) //TODOLANG
        }
        if case let .failure(error) = driver.startVM() {
            driver.log("the agent didn't start after the rollback: \(error.message)")
        } else if case let .failure(error) = driver.smokeTurn() {
            driver.log("the agent answered badly after the rollback: \(error.message)")
        }
        presentationValue = CoreL10n.tr("agentUpdates.hermes.failed.kept", failed, check.localized, kept)
        return .rolledBack(failed: failed, check: check.english, kept: kept, blamesRelease: blamesRelease)
    }
}

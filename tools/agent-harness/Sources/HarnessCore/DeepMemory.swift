import Foundation

extension HarnessPlugins {
    public static let memoryId = "memory"
    public static let memoryPort: UInt32 = 8888
    static let hindsightPackage = "hindsight-api-slim[local-onnx]==1.1.0"
    static let hindsightHTTPPackage = "httpx2==2.16.2"
    static let memoryReranker = "ms-marco-MultiBERT-L-12"
    static let memoryEmbedding = "intfloat/multilingual-e5-small"

    static let memoryRecallTuning = "HINDSIGHT_API_RERANKER_MAX_CANDIDATES_LOW=20"

    static let memoryEmbeddingFile = "onnx/model_qint8_avx512_vnni.onnx"
    static let memoryEmbeddingFilePair = "HINDSIGHT_API_EMBEDDINGS_ONNX_FILE=\(memoryEmbeddingFile)"

    static let memoryFootprintTuning = [
        "HINDSIGHT_API_DB_POOL_MIN_SIZE=1",
        "HINDSIGHT_API_DB_POOL_MAX_SIZE=10",
        "HINDSIGHT_API_EMBEDDINGS_ONNX_BATCH_SIZE=8",
        "HINDSIGHT_API_RERANKER_FLASHRANK_BATCH_SIZE=16",
        "OMP_NUM_THREADS=2",
        "MALLOC_ARENA_MAX=2"
    ]

    static var memoryTunedPairs: [String] {
        return [memoryRecallTuning] + memoryFootprintTuning
    }

    static let memoryTuningScript = """
    if [ -f /etc/harness-hindsight/env ]; then
    cp /etc/harness-hindsight/env /run/harness-hindsight-env.new
    for pair in \(memoryTunedPairs.map(GuestScripts.shellQuote).joined(separator: " ")); do
    grep -v "^${pair%%=*}=" /run/harness-hindsight-env.new > /run/harness-hindsight-env.tmp || true
    echo "$pair" >> /run/harness-hindsight-env.tmp
    mv /run/harness-hindsight-env.tmp /run/harness-hindsight-env.new
    done
    if ! cmp -s /run/harness-hindsight-env.new /etc/harness-hindsight/env; then
    install -m 640 -o root -g hindsight /run/harness-hindsight-env.new /etc/harness-hindsight/env
    systemctl try-restart harness-hindsight.service
    echo "memory: tuned for a smaller footprint (pool, batches, threads, malloc arenas)" | /usr/local/bin/harness-log
    fi
    rm -f /run/harness-hindsight-env.new
    if [ -x /opt/harness-hindsight/bin/python ] && ! grep -qx \(GuestScripts.shellQuote(memoryEmbeddingFilePair)) /etc/harness-hindsight/env; then
    (
    if runuser -u hindsight -- env HF_HOME=/var/lib/harness-hindsight/hf HF_HUB_DISABLE_TELEMETRY=1 timeout 900 /opt/harness-hindsight/bin/python -c 'import sys; from huggingface_hub import hf_hub_download; hf_hub_download(sys.argv[1], sys.argv[2])' \(GuestScripts.shellQuote(memoryEmbedding)) \(GuestScripts.shellQuote(memoryEmbeddingFile)); then
    grep -v "^HINDSIGHT_API_EMBEDDINGS_ONNX_FILE=" /etc/harness-hindsight/env > /run/harness-hindsight-env.q || true
    echo \(GuestScripts.shellQuote(memoryEmbeddingFilePair)) >> /run/harness-hindsight-env.q
    install -m 640 -o root -g hindsight /run/harness-hindsight-env.q /etc/harness-hindsight/env
    rm -f /run/harness-hindsight-env.q
    systemctl try-restart harness-hindsight.service
    echo "memory: search model switched to its int8 build (about 350 MB less RAM)" | /usr/local/bin/harness-log
    fi
    ) </dev/null >/dev/null 2>&1 &
    fi
    fi

    """

    static let memoryEnvironment = [
        "HINDSIGHT_API_HOST=127.0.0.1",
        "HINDSIGHT_API_PORT=\(memoryPort)",
        "HINDSIGHT_API_WORKERS=1",
        "HINDSIGHT_API_LOG_LEVEL=warning",
        "HINDSIGHT_API_MCP_ENABLED=false",
        "HINDSIGHT_API_SKIP_LLM_VERIFICATION=true",
        "HINDSIGHT_API_LLM_TRACE_ENABLED=false",
        "HINDSIGHT_API_OTEL_TRACES_ENABLED=false",
        "HINDSIGHT_API_LLM_PROVIDER=openai",
        "HINDSIGHT_API_LLM_BASE_URL=\(GuestScripts.guestProxyURL)/llm/v1",
        "HINDSIGHT_API_LLM_API_KEY=harness",
        "HINDSIGHT_API_LLM_MODEL=\(AgentLane.fast.route)",
        "HINDSIGHT_API_LLM_MAX_CONCURRENT=2",
        "HINDSIGHT_API_RETAIN_MAX_CONCURRENT=1",
        "HINDSIGHT_API_RETAIN_MAX_COMPLETION_TOKENS=12000",
        "HINDSIGHT_API_RECALL_MAX_CONCURRENT=4",
        "HINDSIGHT_API_EMBEDDINGS_PROVIDER=onnx",
        "HINDSIGHT_API_EMBEDDINGS_ONNX_MODEL_ID=\(memoryEmbedding)",
        "HINDSIGHT_API_RERANKER_PROVIDER=flashrank",
        "HINDSIGHT_API_RERANKER_FLASHRANK_MODEL=\(memoryReranker)",
        "HINDSIGHT_API_RERANKER_FLASHRANK_CACHE_DIR=/var/lib/harness-hindsight/flashrank",
        "HINDSIGHT_API_RERANKER_MAX_CANDIDATES=100",
        memoryRecallTuning,
        memoryEmbeddingFilePair,
        "HF_HOME=/var/lib/harness-hindsight/hf",
        "HF_HUB_DISABLE_TELEMETRY=1"
    ] + memoryFootprintTuning

    static var memory: HarnessPlugin {
        HarnessPlugin(
            id: memoryId,
            name: "Deep Memory",
            summary: "Remembers conversations and learns your routines.",
            detail: "Runs Hindsight, an open-source memory engine, inside the VM with its own database and multilingual search models. It turns your conversations and, if you allow it, how you use Telegram into facts, people, events and patterns that every chat and agent can recall, and keeps refining them over time. Everything stays on this Mac; extraction uses your fast model.",
            capability: "memory",
            symbol: "brain",
            downloadMB: 400,
            version: 4,
            minimumMemoryMB: 4096,
            installScript: """
            report "plugin memory: installing the database"
            export DEBIAN_FRONTEND=noninteractive
            apt-get install -y --no-install-recommends postgresql postgresql-contrib python3-venv socat openssl curl >>"$LOG" 2>&1 || fail "packages"
            pgversion=$(ls /usr/lib/postgresql | sort -n | tail -n 1)
            apt-get install -y --no-install-recommends "postgresql-$pgversion-pgvector" >>"$LOG" 2>&1 || fail "pgvector"
            systemctl enable --now postgresql >>"$LOG" 2>&1 || fail "postgresql"
            id hindsight >/dev/null 2>&1 || useradd --system --home-dir /var/lib/harness-hindsight --create-home --shell /usr/sbin/nologin hindsight >>"$LOG" 2>&1 || fail "user"
            mkdir -p /etc/harness-hindsight /var/lib/harness-hindsight
            install -d -m 0755 -o hindsight -g hindsight /var/log/harness-hindsight || fail "log folder"
            chown hindsight /var/lib/harness-hindsight
            [ -s /etc/harness-hindsight/db-password ] || (umask 077; openssl rand -hex 24 > /etc/harness-hindsight/db-password)
            password=$(cat /etc/harness-hindsight/db-password)
            su postgres -c "psql -v ON_ERROR_STOP=1 -q -v pw=$password" >>"$LOG" 2>&1 <<'HARNESS_SQL' || fail "database role"
            SELECT 'CREATE ROLE hindsight LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'hindsight') \\gexec
            ALTER ROLE hindsight PASSWORD :'pw';
            SELECT 'CREATE DATABASE hindsight OWNER hindsight' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'hindsight') \\gexec
            HARNESS_SQL
            su postgres -c "psql -v ON_ERROR_STOP=1 -q -d hindsight -c 'CREATE EXTENSION IF NOT EXISTS vector'" >>"$LOG" 2>&1 || fail "pgvector extension"
            report "plugin memory: installing Hindsight"
            rm -rf /opt/harness-hindsight
            python3 -m venv /opt/harness-hindsight >>"$LOG" 2>&1 || fail "venv"
            uv=$(command -v uv || true)
            if [ -z "$uv" ] && python3 -m venv /tmp/harness-uv >>"$LOG" 2>&1 && /tmp/harness-uv/bin/pip install --no-cache-dir --disable-pip-version-check uv >>"$LOG" 2>&1; then uv=/tmp/harness-uv/bin/uv; fi
            if [ -n "$uv" ]; then
              UV_CACHE_DIR=/tmp/harness-uv-cache "$uv" pip install --python /opt/harness-hindsight/bin/python --compile-bytecode \(GuestScripts.shellQuote(hindsightPackage)) \(GuestScripts.shellQuote(hindsightHTTPPackage)) flashrank >>"$LOG" 2>&1 || fail "pip install hindsight"
            else
              /opt/harness-hindsight/bin/pip install --no-cache-dir --disable-pip-version-check \(GuestScripts.shellQuote(hindsightPackage)) \(GuestScripts.shellQuote(hindsightHTTPPackage)) flashrank >>"$LOG" 2>&1 || fail "pip install hindsight"
            fi
            rm -rf /tmp/harness-uv /tmp/harness-uv-cache
            [ -x /opt/harness-hindsight/bin/hindsight-api ] || fail "hindsight-api is missing"
            chmod -R a+rX /opt/harness-hindsight
            {
            printf 'HINDSIGHT_API_DATABASE_URL=postgresql://hindsight:%s@127.0.0.1:5432/hindsight\\n' "$password"
            cat <<'HARNESS_ENV'
            \(memoryEnvironment.joined(separator: "\n"))
            HARNESS_ENV
            } > /etc/harness-hindsight/env
            chown root:hindsight /etc/harness-hindsight/env
            chmod 640 /etc/harness-hindsight/env
            cat > /etc/systemd/system/harness-hindsight.service <<'HARNESS_UNIT'
            [Unit]
            Description=Dictator deep memory (Hindsight)
            After=network.target postgresql.service
            Wants=postgresql.service
            [Service]
            User=hindsight
            WorkingDirectory=/var/lib/harness-hindsight
            EnvironmentFile=/etc/harness-hindsight/env
            ExecStartPre=-+/usr/bin/find /var/log/harness-hindsight -name '*.log' -size +5M -delete
            ExecStart=/opt/harness-hindsight/bin/hindsight-api
            StandardOutput=append:/var/log/harness-hindsight/hindsight.log
            StandardError=append:/var/log/harness-hindsight/hindsight.log
            Restart=always
            RestartSec=5
            Nice=5
            MemoryMax=3G
            [Install]
            WantedBy=multi-user.target
            HARNESS_UNIT
            cat > /etc/systemd/system/harness-hindsight-listener.service <<'HARNESS_UNIT'
            [Unit]
            Description=Expose deep memory to the host over vsock
            [Service]
            ExecStartPre=-/sbin/modprobe vmw_vsock_virtio_transport
            ExecStart=/usr/bin/socat VSOCK-LISTEN:\(memoryPort),reuseaddr,fork TCP:127.0.0.1:\(memoryPort)
            Restart=always
            RestartSec=1
            [Install]
            WantedBy=multi-user.target
            HARNESS_UNIT
            systemctl daemon-reload
            systemctl enable harness-hindsight.service harness-hindsight-listener.service >>"$LOG" 2>&1 || fail "enable services"
            report "plugin memory: downloading the search models"
            systemctl restart harness-hindsight.service
            ready=0
            for attempt in $(seq 1 300); do
              if curl -fsS --max-time 2 http://127.0.0.1:\(memoryPort)/health/ready >/dev/null 2>&1; then ready=1; break; fi
              sleep 2
            done
            [ "$ready" = 1 ] || { journalctl -u harness-hindsight.service -n 40 --no-pager >>"$LOG"; fail "Hindsight did not start"; }
            report "plugin memory: testing"
            curl -fsS --max-time 60 -X PUT -H 'Content-Type: application/json' -d '{"name":"install check"}' http://127.0.0.1:\(memoryPort)/v1/default/banks/install-check >>"$LOG" 2>&1 || fail "test bank"
            curl -fsS --max-time 300 -X POST -H 'Content-Type: application/json' -d '{"query":"когда встреча с Анной?","budget":"low","max_tokens":200}' http://127.0.0.1:\(memoryPort)/v1/default/banks/install-check/memories/recall >>"$LOG" 2>&1 || { journalctl -u harness-hindsight.service -n 40 --no-pager >>"$LOG"; fail "test recall"; }
            curl -fsS --max-time 60 -X DELETE http://127.0.0.1:\(memoryPort)/v1/default/banks/install-check >>"$LOG" 2>&1 || true
            systemctl stop harness-hindsight.service
            report "plugin memory: ready with Hindsight $(/opt/harness-hindsight/bin/pip show hindsight-api-slim 2>/dev/null | sed -n 's/^Version: //p')"
            """,
            previousSignatures: ["c54147ab6f661da7"],
            aptFirst: """
            report "plugin memory: installing the database"
            apt-get install -y --no-install-recommends postgresql postgresql-contrib python3-venv socat openssl curl >>"$LOG" 2>&1 && apt-get install -y --no-install-recommends "postgresql-$(ls /usr/lib/postgresql | sort -n | tail -n 1)-pgvector" >>"$LOG" 2>&1
            """
        )
    }
}

public struct DeepFact: Equatable {
    public let text: String
    public let type: String
    public let date: Date?
    public let entities: [String]
    public let score: Double?

    public var json: [String: Any] {
        var object: [String: Any] = ["text": text, "type": type]
        if let date {
            object["date"] = DeepMemory.dayFormatter.string(from: date)
        }
        if !entities.isEmpty {
            object["about"] = entities
        }
        return object
    }
}

public struct DeepMemoryStatus {
    public var running: Bool
    public var facts: Int
    public var observations: Int
    public var documents: Int
    public var pendingOperations: Int
    public var pendingTurns: Int
    public var failedOperations = 0
    public var lastSync: Date?
    public var lastError: String?

    public var json: [String: Any] {
        var object: [String: Any] = ["running": running, "facts": facts, "observations": observations, "documents": documents, "pending": pendingOperations + pendingTurns]
        if let lastSync {
            object["last_sync"] = ISO8601DateFormatter().string(from: lastSync)
        }
        if let lastError {
            object["error"] = lastError
        }
        if failedOperations > 0 {
            object["failed"] = failedOperations
        }
        return object
    }
}

public final class DeepMemory {
    public static let bank = "telegram-user"
    public static let contextTimeout: TimeInterval = 1.5
    public static let recallTimeout: TimeInterval = 8
    public static let toolRecallTimeout: TimeInterval = 15
    public static let recentRecallCount = 5
    public static let recallsBeforeSkipping = 1
    public static let slowRecallsBeforePause = 3
    public static let recallPause: TimeInterval = 10 * 60
    public static let refusedRecall: TimeInterval = 0.1
    public static let contextMinimumScore = 0.15
    public static let batchTurns = 4
    public static let flushAfter: TimeInterval = 10 * 60
    public static let maximumItemCharacters = 12_000
    public static let itemsPerRequest = 10

    static let mission = "Learn about the person who uses this Telegram app, so their AI assistant knows them better over time: who they are, the people in their life and how they relate, preferences and dislikes, routines and habits (when they do what), projects, plans, decisions and commitments. Messages from the assistant are context, not facts about the user. Never keep passwords, codes, keys, card or account numbers."

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    struct State: Codable {
        var turnsThrough: Double?
        var facts: [String: Double] = [:]
        var usageThrough: String?
        var retried: [String]?
        var bankReady = false
        var lastSync: Date?
        var lastError: String?
        var paused = false
        var recalls: [Double]?
    }

    private let connect: () throws -> Int32
    private let journal: Journal
    private let stateURL: URL?
    private let lock = NSLock()
    private let syncQueue = DispatchQueue(label: "deep-memory.sync", qos: .utility)
    private var state = State()
    private var slowRecalls = 0
    private var recentRecalls: [TimeInterval] = []
    private var recallPausedUntil: Date?
    private var probing = false
    var startingRetryWindow: TimeInterval = 12
    var startingRetryDelay: TimeInterval = 0.5
    var recallRunner: (String) -> Result<[DeepFact], HarnessFailure> = { _ in .failure(HarnessFailure("deep memory isn't running")) }
    private var syncing = false
    private var checkedBank = false
    private var checkedFailuresAt: Date?
    public var redact: (String) -> String = { $0 }
    public var isEnabled: () -> Bool = { true }
    public var readLog: (Int) -> Result<String, HarnessFailure> = { _ in .failure(HarnessFailure("the log is not available")) }
    public var onChange: (() -> Void)?

    public init(stateURL: URL?, journal: Journal, connect: @escaping () throws -> Int32) {
        self.stateURL = stateURL
        self.journal = journal
        self.connect = connect
        if let stored = StateFile.load(State.self, from: stateURL, dates: true, journal: journal) {
            state = stored
            recentRecalls = Array((stored.recalls ?? []).suffix(DeepMemory.recentRecallCount))
        }
        recallRunner = { [weak self] text in
            self?.recall(text, budget: "low", maxTokens: 600, timeout: DeepMemory.recallTimeout) ?? .failure(HarnessFailure("deep memory isn't running"))
        }
    }

    public var isInstalled: Bool {
        return isEnabled()
    }

    public var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.paused
    }

    public var isActive: Bool {
        return isEnabled() && !isPaused
    }

    public func setPaused(_ paused: Bool) {
        lock.lock()
        state.paused = paused
        saveLocked()
        lock.unlock()
        journal.log("memory", paused ? "deep memory paused" : "deep memory resumed")
        onChange?()
    }

    func request(_ method: String, _ path: String, _ body: Any? = nil, timeout: TimeInterval) -> Result<[String: Any], HarnessFailure> {
        let fd: Int32
        do {
            fd = try connect()
        } catch {
            return .failure(HarnessFailure("deep memory isn't running"))
        }
        defer { close(fd) }
        let seconds = max(Int(timeout), 0)
        var limit = timeval(tv_sec: seconds, tv_usec: Int32((timeout - Double(seconds)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let payload = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(HarnessPlugins.memoryPort)\r\nAccept: application/json\r\nConnection: close\r\n"
        if body != nil {
            head += "Content-Type: application/json\r\n"
        }
        head += "Content-Length: \(payload.count)\r\n\r\n"
        let writer = SocketWriter(fd: fd)
        writer.write(Data(head.utf8) + payload)
        guard !writer.failed else {
            return .failure(HarnessFailure("couldn't reach deep memory"))
        }
        guard let response = try? HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse() else {
            return .failure(HarnessFailure("deep memory didn't answer in time"))
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
        guard (200 ..< 300).contains(response.status) else {
            let detail = object["detail"].map { "\($0)" } ?? String(decoding: response.body.prefix(200), as: UTF8.self)
            return .failure(HarnessFailure("deep memory failed (\(response.status)): \(detail.prefix(300))"))
        }
        return .success(object)
    }

    public func diagnostics(logLines: Int) -> [String: Any] {
        var reply: [String: Any] = [:]
        for status in ["pending", "failed"] {
            switch request("GET", DeepMemory.bankPath("/operations?status=\(status)&limit=20"), timeout: 10) {
            case let .success(object):
                reply[status] = object["operations"] ?? object
            case let .failure(error):
                reply[status + "_error"] = error.message
            }
        }
        switch readLog(min(max(logLines, 1), 2000)) {
        case let .success(log):
            reply["log"] = log
        case let .failure(error):
            reply["log_error"] = error.message
        }
        return reply
    }

    static func bankPath(_ suffix: String = "") -> String {
        return "/v1/default/banks/\(bank)" + suffix
    }

    public var isRunning: Bool {
        if case .success = request("GET", "/health/ready", timeout: 2) {
            return true
        }
        return false
    }

    static func facts(from object: [String: Any]) -> [DeepFact] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func date(_ value: Any?) -> Date? {
            guard let text = value as? String else { return nil }
            return formatter.date(from: text) ?? plain.date(from: text) ?? dayFormatter.date(from: String(text.prefix(10)))
        }
        return (object["results"] as? [[String: Any]] ?? []).compactMap { item in
            guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let scores = item["scores"] as? [String: Any]
            let score = (scores?["reranker"] as? NSNumber)?.doubleValue ?? (scores?["final"] as? NSNumber)?.doubleValue
            let entities = (item["entities"] as? [Any] ?? []).compactMap { entry -> String? in
                if let name = entry as? String { return name }
                return (entry as? [String: Any])?["canonical_name"] as? String
            }
            return DeepFact(text: text, type: item["type"] as? String ?? "world", date: date(item["occurred_start"]) ?? date(item["mentioned_at"]), entities: entities, score: score)
        }
    }

    public func recall(_ query: String, budget: String = "mid", maxTokens: Int = 2000, timeout: TimeInterval = 10) -> Result<[DeepFact], HarnessFailure> {
        let trimmed = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1200))
        guard !trimmed.isEmpty else {
            return .success([])
        }
        let body: [String: Any] = ["query": trimmed, "budget": budget, "max_tokens": maxTokens, "types": ["observation", "world", "experience"], "query_timestamp": ISO8601DateFormatter().string(from: Date())]
        return request("POST", DeepMemory.bankPath("/memories/recall"), body, timeout: timeout).map(DeepMemory.facts(from:))
    }

    public func recallTrace(_ query: String, options: [String: Any], timeout: TimeInterval = 30) -> Result<[String: Any], HarnessFailure> {
        var body: [String: Any] = ["query": String(query.prefix(1200)), "budget": "low", "max_tokens": 600, "types": ["observation", "world", "experience"], "trace": true]
        body.merge(options) { $1 }
        return request("POST", DeepMemory.bankPath("/memories/recall"), body, timeout: timeout)
    }

    public func reflect(_ question: String, timeout: TimeInterval = 90) -> Result<String, HarnessFailure> {
        let body: [String: Any] = ["query": String(question.prefix(1200)), "budget": "low", "max_tokens": 1500]
        return request("POST", DeepMemory.bankPath("/reflect"), body, timeout: timeout).flatMap { object in
            guard let text = (object["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return .failure(HarnessFailure("deep memory had nothing to say about that"))
            }
            return .success(text)
        }
    }

    public func toolRecall(_ query: String, maxTokens: Int) -> Result<[DeepFact], HarnessFailure> {
        let started = Date()
        let result = recall(query, budget: "low", maxTokens: maxTokens, timeout: DeepMemory.toolRecallTimeout)
        let took = Date().timeIntervalSince(started)
        noteRecall(took, succeeded: (try? result.get()) != nil, timed: false)
        journal.log("memory", String(format: "deep recall for the recall tool %.1fs%@", took, (try? result.get()).map { ", \($0.count) found" } ?? ", failed"))
        return result.mapError { error in
            error.message == "deep memory didn't answer in time" ? HarnessFailure("deep memory didn't answer within \(Int(DeepMemory.toolRecallTimeout)) s") : error
        }
    }

    public var recallPausedUntilDate: Date? {
        lock.lock()
        defer { lock.unlock() }
        return recallPausedUntil.flatMap { Date() < $0 ? $0 : nil }
    }

    public func pendingOperations() -> Int? {
        guard case let .success(object) = request("GET", DeepMemory.bankPath("/operations?status=pending&limit=100"), timeout: 2) else {
            return nil
        }
        return (object["operations"] as? [Any])?.count
    }

    public var isRecallPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recallPausedUntil.map { Date() < $0 } ?? false
    }

    public var contextWait: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard recentRecalls.count >= DeepMemory.recallsBeforeSkipping else {
            return DeepMemory.contextTimeout
        }
        let sorted = recentRecalls.sorted()
        return sorted[sorted.count / 2] <= DeepMemory.contextTimeout ? DeepMemory.contextTimeout : 0
    }

    func noteRecall(_ seconds: TimeInterval, succeeded: Bool, timed: Bool = true) {
        lock.lock()
        if succeeded, timed {
            recentRecalls = Array((recentRecalls + [seconds]).suffix(DeepMemory.recentRecallCount))
            state.recalls = recentRecalls.map { ($0 * 10).rounded() / 10 }
            saveLocked()
        }
        var message: String?
        if succeeded {
            if recallPausedUntil != nil {
                message = String(format: "deep memory recall works again (%.1fs); using it in chats", seconds)
            }
            slowRecalls = 0
            recallPausedUntil = nil
        } else {
            slowRecalls += 1
            if slowRecalls >= DeepMemory.slowRecallsBeforePause, recallPausedUntil.map({ Date() >= $0 }) ?? true {
                recallPausedUntil = Date().addingTimeInterval(DeepMemory.recallPause)
                message = String(format: "deep memory recall keeps failing (%.1fs); chats stop asking it for %d minutes", seconds, Int(DeepMemory.recallPause / 60))
            }
        }
        lock.unlock()
        if let message {
            journal.log("memory", message)
        }
    }

    private func timedRecall(_ text: String) -> Result<[DeepFact], HarnessFailure> {
        let started = Date()
        var result = recallRunner(text)
        var took = Date().timeIntervalSince(started)
        var attempts = 1
        while case .failure = result, took < DeepMemory.refusedRecall, Date().timeIntervalSince(started) + startingRetryDelay < startingRetryWindow {
            Thread.sleep(forTimeInterval: startingRetryDelay)
            let attemptStarted = Date()
            result = recallRunner(text)
            took = Date().timeIntervalSince(attemptStarted)
            attempts += 1
        }
        if attempts > 1 {
            journal.log("memory", String(format: "deep memory was still starting; recall %@ after %d attempts", (try? result.get()) == nil ? "failed" : "answered", attempts))
        }
        if case .success = result {
            noteRecall(took, succeeded: true)
        } else {
            noteRecall(took, succeeded: false)
        }
        journal.log("memory", String(format: "deep recall %.1fs%@", Date().timeIntervalSince(started), (try? result.get()).map { ", \($0.count) found" } ?? ", failed"))
        return result
    }

    public func contextLines(for text: String, excluding known: [String] = []) -> [String] {
        lock.lock()
        let ready = state.bankReady
        let paused = recallPausedUntil.map { Date() < $0 } ?? false
        let startProbe = paused && !probing
        if startProbe {
            probing = true
        }
        lock.unlock()
        guard isActive, ready, text.count >= 12 else {
            return []
        }
        if paused {
            if startProbe {
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    _ = self?.timedRecall(text)
                    self?.lock.lock()
                    self?.probing = false
                    self?.lock.unlock()
                }
            }
            return []
        }
        guard case let .success(found) = timedRecall(text) else {
            return []
        }
        let seen = Set(known.map(UserMemory.normalized))
        return found.filter { ($0.score ?? 1) >= DeepMemory.contextMinimumScore && !seen.contains(UserMemory.normalized($0.text)) }.prefix(6).map { fact in
            (fact.date.map { "- (\(DeepMemory.dayFormatter.string(from: $0))) " } ?? "- ") + fact.text
        }
    }

    public func status(memory: UserMemory) -> DeepMemoryStatus {
        lock.lock()
        let snapshot = state
        lock.unlock()
        let pending = memory.turns.filter { DeepMemory.retains(chat: $0.chat) && $0.date.timeIntervalSince1970 > (snapshot.turnsThrough ?? -Double.greatestFiniteMagnitude) }.count
        var status = DeepMemoryStatus(running: false, facts: 0, observations: 0, documents: 0, pendingOperations: 0, pendingTurns: pending, lastSync: snapshot.lastSync, lastError: snapshot.lastError)
        guard snapshot.bankReady, case let .success(stats) = request("GET", DeepMemory.bankPath("/stats"), timeout: 4) else {
            status.running = isRunning
            return status
        }
        status.running = true
        if status.lastError.map(DeepMemory.isConnectionError) == true {
            status.lastError = nil
        }
        let byType = stats["nodes_by_fact_type"] as? [String: Any] ?? [:]
        status.facts = ["world", "experience"].reduce(0) { $0 + ((byType[$1] as? NSNumber)?.intValue ?? 0) }
        status.observations = (stats["total_observations"] as? NSNumber)?.intValue ?? (byType["observation"] as? NSNumber)?.intValue ?? 0
        status.documents = (stats["total_documents"] as? NSNumber)?.intValue ?? 0
        status.pendingOperations = (stats["pending_operations"] as? NSNumber)?.intValue ?? 0
        status.failedOperations = (stats["failed_operations"] as? NSNumber)?.intValue ?? 0
        if status.failedOperations > 0, case let .success(failed) = request("GET", DeepMemory.bankPath("/operations?status=failed&limit=50"), timeout: 4) {
            let retried = Set(snapshot.retried ?? [])
            let unresolved = (failed["operations"] as? [[String: Any]] ?? []).filter { operation in
                operation["task_type"] as? String != "batch_retain" && !retried.contains(operation["id"] as? String ?? "")
            }
            status.failedOperations = unresolved.count
            if status.lastError == nil {
                status.lastError = (unresolved.first?["error_message"] as? String).map { String($0.prefix(300)) }
            }
        }
        return status
    }

    public func learned(limit: Int = 100) -> Result<[DeepFact], HarnessFailure> {
        return request("GET", DeepMemory.bankPath("/memories/list?type=observation&limit=\(limit)"), timeout: 8).map { object in
            DeepMemory.facts(from: ["results": (object["items"] as? [[String: Any]] ?? []).map { item in
                var copy = item
                copy["type"] = item["fact_type"] ?? "observation"
                return copy
            }])
        }
    }

    static func isConnectionError(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return ["isn't running", "not running", "connection", "timed out", "couldn't connect", "refused"].contains { lowered.contains($0) }
    }

    static func retains(chat: String) -> Bool {
        return !EvalChats.contains(chat) && !chat.hasPrefix("memory-review")
    }

    static func transcript(_ turns: [ConversationTurn], redact: (String) -> String) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var blocks: [String] = []
        var current = ""
        for turn in turns {
            let block = "[\(formatter.string(from: turn.date))] User: \(redact(String(turn.user.prefix(3000))))\nAssistant: \(redact(String(turn.reply.prefix(1500))))\n\n"
            if !current.isEmpty && current.count + block.count > maximumItemCharacters {
                blocks.append(current)
                current = ""
            }
            current += block
        }
        if !current.isEmpty {
            blocks.append(current)
        }
        return blocks
    }

    static func conversationItems(_ turns: [ConversationTurn], redact: (String) -> String) -> [[String: Any]] {
        let iso = ISO8601DateFormatter()
        var groups: [String: [ConversationTurn]] = [:]
        var order: [String] = []
        for turn in turns {
            let key = "chat-\(turn.chat)-\(dayFormatter.string(from: turn.date))"
            if groups[key] == nil {
                order.append(key)
            }
            groups[key, default: []].append(turn)
        }
        return order.flatMap { key -> [[String: Any]] in
            let group = groups[key] ?? []
            return transcript(group, redact: redact).enumerated().map { part, content in
                ["content": content, "timestamp": iso.string(from: group[0].date), "context": "A conversation between the user and their AI assistant in Telegram", "document_id": part == 0 ? key : "\(key)-\(part + 1)", "update_mode": "append", "tags": ["conversation"]]
            }
        }
    }

    static func factItem(_ item: MemoryItem) -> [String: Any] {
        return ["content": "About the user (\(item.kind.rawValue)): \(item.text)", "timestamp": ISO8601DateFormatter().string(from: item.updated), "context": "A detail the user's assistant saved about them", "document_id": "fact-\(item.id)", "update_mode": "replace", "tags": ["fact", item.kind.rawValue]]
    }

    static func usageItem(day: String, digest: String) -> [String: Any] {
        let date = dayFormatter.date(from: day).map { $0.addingTimeInterval(12 * 3600) } ?? Date()
        return ["content": digest, "timestamp": ISO8601DateFormatter().string(from: date), "context": "How the user used the Telegram app on \(day): which chats and features they opened and when. Learn routines and who matters to them; the names are chats, not messages.", "document_id": "usage-\(day)", "update_mode": "replace", "tags": ["usage"]]
    }

    public func scheduleSync(memory: UserMemory, usage: UsageLog?, force: Bool = false) {
        guard isActive else {
            return
        }
        lock.lock()
        if syncing {
            lock.unlock()
            return
        }
        syncing = true
        lock.unlock()
        syncQueue.async { [weak self] in
            guard let self else { return }
            let result = self.sync(memory: memory, usage: usage, force: force)
            self.lock.lock()
            self.syncing = false
            self.state.lastError = result.failureMessage
            if result.didWork {
                self.state.lastSync = Date()
            }
            self.saveLocked()
            self.lock.unlock()
            if result.didWork || result.failureMessage != nil {
                self.onChange?()
            }
        }
    }

    struct SyncResult {
        var didWork = false
        var failureMessage: String?
    }

    func ensureBank() -> HarnessFailure? {
        lock.lock()
        let ready = state.bankReady
        let checked = checkedBank
        lock.unlock()
        if ready && checked {
            return nil
        }
        if ready {
            switch request("GET", DeepMemory.bankPath("/stats"), timeout: 8) {
            case .success:
                lock.lock()
                checkedBank = true
                lock.unlock()
                return nil
            case let .failure(error) where error.message.contains("(404)"):
                journal.log("memory", "deep memory lost its data (the VM disk was reset?); rebuilding it from the memory on this Mac")
                lock.lock()
                state = State(paused: state.paused, recalls: state.recalls)
                lock.unlock()
            case let .failure(error):
                return error
            }
        }
        let body: [String: Any] = ["name": "Telegram user", "mission": DeepMemory.mission, "retain_mission": DeepMemory.mission, "enable_observations": true]
        if case let .failure(error) = request("PUT", DeepMemory.bankPath(), body, timeout: 30) {
            return error
        }
        lock.lock()
        state.bankReady = true
        checkedBank = true
        saveLocked()
        lock.unlock()
        journal.log("memory", "deep memory bank is ready")
        return nil
    }

    func retain(_ items: [[String: Any]]) -> HarnessFailure? {
        guard !items.isEmpty else {
            return nil
        }
        if case let .failure(error) = request("POST", DeepMemory.bankPath("/memories"), ["items": items, "async": true], timeout: 60) {
            return error
        }
        return nil
    }

    func retryCrashedRetains() -> Int {
        lock.lock()
        let recent = checkedFailuresAt.map { Date().timeIntervalSince($0) < 1800 } ?? false
        if !recent {
            checkedFailuresAt = Date()
        }
        lock.unlock()
        guard !recent, case let .success(object) = request("GET", DeepMemory.bankPath("/operations?status=failed&limit=50"), timeout: 10) else {
            return 0
        }
        lock.lock()
        let retried = Set(state.retried ?? [])
        lock.unlock()
        let crashed = (object["operations"] as? [[String: Any]] ?? []).compactMap { operation -> String? in
            guard let id = operation["id"] as? String, !retried.contains(id), operation["task_type"] as? String == "retain", (operation["error_message"] as? String)?.contains("recovery attempts") == true else {
                return nil
            }
            return id
        }
        var count = 0
        for id in crashed {
            lock.lock()
            state.retried = Array(((state.retried ?? []) + [id]).suffix(200))
            saveLocked()
            lock.unlock()
            if case .success = request("POST", DeepMemory.bankPath("/operations/\(id)/retry"), timeout: 10) {
                count += 1
            }
        }
        if count > 0 {
            journal.log("memory", "retried \(count) deep memory batch\(count == 1 ? "" : "es") that stopped when Hindsight restarted")
        }
        return count
    }

    func sync(memory: UserMemory, usage: UsageLog?, force: Bool) -> SyncResult {
        var result = SyncResult()
        if let error = ensureBank() {
            result.failureMessage = error.message
            return result
        }
        if retryCrashedRetains() > 0 {
            result.didWork = true
        }
        lock.lock()
        let through = state.turnsThrough ?? -Double.greatestFiniteMagnitude
        var knownFacts = state.facts
        let usageThrough = state.usageThrough
        lock.unlock()
        let pending = memory.turns.filter { $0.date.timeIntervalSince1970 > through && DeepMemory.retains(chat: $0.chat) }
        let due = force || pending.count >= DeepMemory.batchTurns || (pending.first.map { Date().timeIntervalSince($0.date) >= DeepMemory.flushAfter } ?? false)
        if !pending.isEmpty && due {
            var sent = 0
            var start = 0
            while start < pending.count {
                let limit = min(start + 40, pending.count)
                var end = start + 1
                var items = DeepMemory.conversationItems(Array(pending[start ..< end]), redact: redact)
                while end < limit {
                    let wider = DeepMemory.conversationItems(Array(pending[start ..< end + 1]), redact: redact)
                    guard wider.count <= DeepMemory.itemsPerRequest else {
                        break
                    }
                    items = wider
                    end += 1
                }
                let slice = Array(pending[start ..< end])
                for chunk in stride(from: 0, to: items.count, by: DeepMemory.itemsPerRequest) {
                    if let error = retain(Array(items[chunk ..< min(chunk + DeepMemory.itemsPerRequest, items.count)])) {
                        result.failureMessage = error.message
                        return result
                    }
                }
                lock.lock()
                state.turnsThrough = slice.last?.date.timeIntervalSince1970
                saveLocked()
                lock.unlock()
                sent += slice.count
                start += slice.count
                result.didWork = true
            }
            journal.log("memory", "sent \(sent) conversation turn\(sent == 1 ? "" : "s") to deep memory")
        }
        let items = memory.all
        let changed = items.filter { item in knownFacts[String(item.id)].map { abs($0 - item.updated.timeIntervalSince1970) >= 1 } ?? true }
        for chunk in stride(from: 0, to: changed.count, by: DeepMemory.itemsPerRequest) {
            let slice = Array(changed[chunk ..< min(chunk + DeepMemory.itemsPerRequest, changed.count)])
            if let error = retain(slice.map(DeepMemory.factItem)) {
                result.failureMessage = error.message
                return result
            }
            for item in slice {
                knownFacts[String(item.id)] = item.updated.timeIntervalSince1970
            }
            result.didWork = true
        }
        let live = Set(items.map { String($0.id) })
        for id in knownFacts.keys where !live.contains(id) {
            if case let .failure(error) = request("DELETE", DeepMemory.bankPath("/documents/fact-\(id)"), timeout: 20), !error.message.contains("(404)") {
                result.failureMessage = error.message
                break
            }
            knownFacts.removeValue(forKey: id)
            result.didWork = true
        }
        lock.lock()
        state.facts = knownFacts
        saveLocked()
        lock.unlock()
        if let usage, usage.isEnabled {
            for (day, digest) in usage.digests(after: usageThrough) {
                if let error = retain([DeepMemory.usageItem(day: day, digest: digest)]) {
                    result.failureMessage = error.message
                    return result
                }
                lock.lock()
                state.usageThrough = day
                saveLocked()
                lock.unlock()
                result.didWork = true
            }
        }
        return result
    }

    public func clear() -> HarnessFailure? {
        if case let .failure(error) = request("DELETE", DeepMemory.bankPath(), timeout: 60), !error.message.contains("(404)") {
            return error
        }
        lock.lock()
        state = State(turnsThrough: Date().timeIntervalSince1970, paused: state.paused, recalls: state.recalls)
        checkedBank = false
        saveLocked()
        lock.unlock()
        journal.log("memory", "deep memory cleared")
        onChange?()
        return nil
    }

    private func saveLocked() {
        guard let stateURL else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(state).write(to: stateURL, options: .atomic)
    }
}

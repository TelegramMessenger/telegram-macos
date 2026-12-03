import Foundation
import LoomAssetWire

public enum LocalWebWidgetState {
    public static let maxBytes = 512 * 1024
    public static let maxValueBytes = 64 * 1024
    public static let maxKeyBytes = 1024
    public static let maxOps = 256
    public static let debounce: TimeInterval = 0.3

    public static func fileName(forPage page: String) -> String? {
        guard AIAssistantHistory.isWebPageName(page) else {
            return nil
        }
        return String(page.dropLast(".html".count)) + ".state.json"
    }

    public static func encode(_ state: [String: String]) -> Data? {
        try? LoomAssetValuePayload.encode(.record(state.mapValues { .string($0) }), limits: .localWidgetStorage)
    }

    public static func decode(_ data: Data) -> (values: [String: Any], legacy: Bool)? {
        if let value = try? LoomAssetValuePayload.decode(data, limits: .localWidgetStorage) {
            guard case let .record(record) = value else { return nil }
            var values: [String: Any] = [:]
            for (key, item) in record {
                guard case let .string(text) = item else { return nil }
                values[key] = text
            }
            return (values, false)
        }
        guard data.first == UInt8(ascii: "{"), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return (object, true)
    }

    public static func bytes(_ state: [String: String]) -> Int {
        return state.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count }
    }

    public static func apply(_ raw: Any?, to state: [String: String]) -> (state: [String: String], applied: Int, rejected: Int) {
        guard let ops = raw as? [Any] else {
            return (state, 0, 1)
        }
        var result = state
        var applied = 0
        var rejected = 0
        for item in ops.prefix(maxOps) {
            guard let op = item as? [String: Any], let kind = op["op"] as? String else {
                rejected += 1
                continue
            }
            switch kind {
            case "clear":
                result.removeAll()
                applied += 1
            case "remove":
                guard let key = op["key"] as? String, key.utf8.count <= maxKeyBytes else {
                    rejected += 1
                    continue
                }
                result.removeValue(forKey: key)
                applied += 1
            case "set":
                guard let key = op["key"] as? String, let value = op["value"] as? String, key.utf8.count <= maxKeyBytes, value.utf8.count <= maxValueBytes else {
                    rejected += 1
                    continue
                }
                let previous = result[key].map { key.utf8.count + $0.utf8.count } ?? 0
                guard bytes(result) - previous + key.utf8.count + value.utf8.count <= maxBytes else {
                    rejected += 1
                    continue
                }
                result[key] = value
                applied += 1
            default:
                rejected += 1
            }
        }
        rejected += max(0, ops.count - maxOps)
        return (result, applied, rejected)
    }

    public static func json(_ state: [String: String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])) ?? Data("{}".utf8)
        var text = String(decoding: data, as: UTF8.self)
        for (character, escaped) in [("<", "\\u003c"), (">", "\\u003e"), ("&", "\\u0026"), ("\u{2028}", "\\u2028"), ("\u{2029}", "\\u2029")] {
            text = text.replacingOccurrences(of: character, with: escaped)
        }
        return text
    }

    public static func script(seed: [String: String], messageHandler: String = LocalWebWidget.messageHandler) -> String {
        return """
        (function () {
          var post = function (ops) {
            try { window.webkit.messageHandlers.\(messageHandler).postMessage({ type: "state", ops: ops }); } catch (error) {}
          };
          var utf8 = function (text) {
            var count = 0;
            for (var i = 0; i < text.length; i++) {
              var code = text.charCodeAt(i);
              if (code < 0x80) { count += 1; }
              else if (code < 0x800) { count += 2; }
              else if (code >= 0xd800 && code <= 0xdbff) { count += 4; i++; }
              else { count += 3; }
            }
            return count;
          };
          var quota = function () {
            try { return new DOMException("The quota has been exceeded.", "QuotaExceededError"); } catch (error) { return new Error("QuotaExceededError"); }
          };
          var make = function (initial, persist) {
            var data = Object.create(null);
            var used = 0;
            Object.keys(initial).forEach(function (key) {
              data[key] = String(initial[key]);
              used += utf8(key) + utf8(data[key]);
            });
            var api = {
              getItem: function (key) {
                key = String(key);
                return Object.prototype.hasOwnProperty.call(data, key) ? data[key] : null;
              },
              setItem: function (key, value) {
                key = String(key);
                value = String(value);
                var size = utf8(key) + utf8(value);
                var previous = Object.prototype.hasOwnProperty.call(data, key) ? utf8(key) + utf8(data[key]) : 0;
                if (utf8(key) > \(maxKeyBytes) || utf8(value) > \(maxValueBytes) || used - previous + size > \(maxBytes)) {
                  throw quota();
                }
                data[key] = value;
                used += size - previous;
                if (persist) { post([{ op: "set", key: key, value: value }]); }
              },
              removeItem: function (key) {
                key = String(key);
                if (!Object.prototype.hasOwnProperty.call(data, key)) { return; }
                used -= utf8(key) + utf8(data[key]);
                delete data[key];
                if (persist) { post([{ op: "remove", key: key }]); }
              },
              clear: function () {
                data = Object.create(null);
                used = 0;
                if (persist) { post([{ op: "clear" }]); }
              },
              key: function (index) {
                var keys = Object.keys(data);
                return index >= 0 && index < keys.length ? keys[index] : null;
              }
            };
            var target = Object.create(null);
            return new Proxy(target, {
              get: function (_, name) {
                if (name === "length") { return Object.keys(data).length; }
                if (Object.prototype.hasOwnProperty.call(api, name)) { return api[name]; }
                if (typeof name === "symbol") { return undefined; }
                return api.getItem(name);
              },
              set: function (_, name, value) {
                if (typeof name === "symbol" || Object.prototype.hasOwnProperty.call(api, name) || name === "length") { return true; }
                api.setItem(name, value);
                return true;
              },
              deleteProperty: function (_, name) {
                if (typeof name !== "symbol") { api.removeItem(name); }
                return true;
              },
              has: function (_, name) {
                return typeof name !== "symbol" && Object.prototype.hasOwnProperty.call(data, name);
              },
              ownKeys: function () {
                return Object.keys(data);
              },
              getOwnPropertyDescriptor: function (_, name) {
                if (typeof name === "symbol" || !Object.prototype.hasOwnProperty.call(data, name)) { return undefined; }
                return { value: data[name], writable: true, enumerable: true, configurable: true };
              }
            });
          };
          var local = make(\(json(seed)), true);
          var session = make({}, false);
          try { Object.defineProperty(window, "localStorage", { value: local, configurable: true, enumerable: true, writable: false }); } catch (error) {}
          try { Object.defineProperty(window, "sessionStorage", { value: session, configurable: true, enumerable: true, writable: false }); } catch (error) {}
          var widget = window.TelegramWebWidget || {};
          widget.storage = {
            ready: Promise.resolve(),
            get: function (key) { return Promise.resolve(local.getItem(key)); },
            set: function (key, value) { try { local.setItem(key, value); return Promise.resolve(); } catch (error) { return Promise.reject(error); } },
            remove: function (key) { local.removeItem(key); return Promise.resolve(); },
            clear: function () { local.clear(); return Promise.resolve(); },
            keys: function () { return Promise.resolve(Object.keys(local)); }
          };
          window.TelegramWebWidget = widget;
        })();
        """
    }
}

public final class LocalWebWidgetStateStore {
    private let directory: URL?
    private let queue = DispatchQueue(label: "org.telegram.local-web-widget-state", qos: .utility)
    private let lock = NSLock()
    private var states: [String: [String: String]] = [:]
    private var dirty: Set<String> = []
    private var unavailable: Set<String> = []
    private var scheduled = false
    private let delay: TimeInterval
    private var terminateObserver: NSObjectProtocol?

    public init(directory: URL?, delay: TimeInterval = LocalWebWidgetState.debounce) {
        self.directory = directory
        self.delay = delay
        if directory != nil {
            terminateObserver = NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { [weak self] _ in
                self?.flush()
            }
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
        flush()
    }

    private func url(_ page: String) -> URL? {
        guard let directory, let name = LocalWebWidgetState.fileName(forPage: page) else {
            return nil
        }
        return directory.appendingPathComponent(name)
    }

    public func state(forPage page: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        if let state = states[page] {
            return state
        }
        var loaded: [String: String] = [:]
        var legacy = false
        if let url = url(page), FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? AIAssistantEncryptedStorage.read(from: url), let stored = LocalWebWidgetState.decode(data) else {
                unavailable.insert(page)
                return [:]
            }
            loaded = LocalWebWidgetState.apply(stored.values.map { ["op": "set", "key": $0.key, "value": $0.value] }, to: [:]).state
            legacy = stored.legacy
        }
        unavailable.remove(page)
        states[page] = loaded
        if legacy, directory != nil {
            dirty.insert(page)
            if !scheduled {
                scheduled = true
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.write()
                }
            }
        }
        return loaded
    }

    @discardableResult
    public func apply(_ ops: Any?, forPage page: String) -> Bool {
        guard AIAssistantHistory.isWebPageName(page) else {
            return false
        }
        let current = state(forPage: page)
        lock.lock()
        let blocked = unavailable.contains(page)
        lock.unlock()
        guard !blocked else { return false }
        let result = LocalWebWidgetState.apply(ops, to: current)
        guard result.applied > 0 else {
            return result.rejected == 0
        }
        lock.lock()
        states[page] = result.state
        let persists = directory != nil
        if persists {
            dirty.insert(page)
        }
        let schedule = persists && !scheduled
        if schedule {
            scheduled = true
        }
        lock.unlock()
        if schedule {
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.write()
            }
        }
        return result.rejected == 0
    }

    public func flush() {
        queue.sync {
            write()
        }
    }

    public func remove(page: String) {
        lock.lock()
        guard !unavailable.contains(page) else { lock.unlock(); return }
        states.removeValue(forKey: page)
        dirty.remove(page)
        lock.unlock()
        if let url = url(page) {
            queue.async {
                AIAssistantEncryptedStorage.removeItem(at: url)
            }
        }
    }

    private func write() {
        lock.lock()
        let pending = dirty.map { ($0, states[$0]) }
        dirty.removeAll()
        scheduled = false
        lock.unlock()
        guard let directory else {
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (page, state) in pending {
            guard let url = url(page) else {
                continue
            }
            guard let state else { continue }
            if let data = LocalWebWidgetState.encode(state) {
                do {
                    try AIAssistantEncryptedStorage.write(data, to: url)
                } catch {
                    lock.lock()
                    dirty.insert(page)
                    lock.unlock()
                }
            }
        }
    }
}

import Foundation
import Localization

public enum AIAssistantActivityRuns {
    public struct Item: Equatable {
        public let id: Int32
        public let mergeable: Bool
        public let invisible: Bool

        public init(id: Int32, mergeable: Bool, invisible: Bool = false) {
            self.id = id
            self.mergeable = mergeable
            self.invisible = invisible
        }
    }

    public static let groupKey = "g"

    public static func groups(_ items: [Item]) -> [Int32: [Int32]] {
        var result: [Int32: [Int32]] = [:]
        var run: [Int32] = []
        func flush() {
            if run.count > 1, let anchor = run.first {
                result[anchor] = run
            }
            run = []
        }
        for item in items {
            if item.mergeable {
                run.append(item.id)
            } else if !item.invisible {
                flush()
            }
        }
        flush()
        return result
    }

    public static func anchors(_ groups: [Int32: [Int32]]) -> [Int32: Int32] {
        var result: [Int32: Int32] = [:]
        for (anchor, members) in groups {
            for member in members {
                result[member] = anchor
            }
        }
        return result
    }

    public static func isRunning(_ data: String) -> Bool {
        return AIAssistantActivityFacts.read(data)?.isRunning == true
    }

    public static func liveMember(_ members: [(id: Int32, data: String)]) -> Int32? {
        return members.last(where: { isRunning($0.data) })?.id ?? members.last?.id
    }

    public static func taskMember(_ members: [(id: Int32, data: String)]) -> Int32? {
        if let running = members.last(where: { isRunning($0.data) }), AIAssistantActivityFacts.read(running.data)?.hasTask == true {
            return running.id
        }
        return members.last(where: { AIAssistantActivityFacts.read($0.data)?.hasTask == true })?.id
    }

    public static func merge(_ datas: [String]) -> String? {
        let objects = datas.compactMap(object)
        guard let last = objects.last else {
            return nil
        }
        guard objects.count > 1 else {
            return datas.last
        }
        let running = objects.last(where: { $0["state"] as? String == "running" })
        var merged: [String: Any] = ["v": 1]
        merged["state"] = running != nil ? "running" : (last["state"] as? String ?? "done")
        let starts = objects.compactMap { int($0["start"]) }
        merged["start"] = starts.min() ?? 0
        if running == nil {
            let ends = objects.compactMap { int($0["end"]) }
            if let end = ends.max() {
                merged["end"] = end
            }
        }
        var steps: [[String: Any]] = []
        var total = 0
        var done = 0
        for object in objects {
            var own = object["steps"] as? [[String: Any]] ?? []
            if !own.isEmpty {
                own[0][groupKey] = label(object)
            }
            steps.append(contentsOf: own)
            total += int(object["total"]) ?? own.count
            done += int(object["done"]) ?? own.filter { int($0["s"]) == 1 }.count
        }
        merged["steps"] = steps
        merged["total"] = total
        merged["done"] = done
        let titled = running ?? objects.last(where: { ($0["ti"] as? String)?.isEmpty == false })
        if let title = titled?["ti"] as? String, !title.isEmpty {
            merged["ti"] = title
        }
        let tasked = (running.flatMap { $0["task"] != nil ? $0 : nil }) ?? objects.last(where: { $0["task"] != nil })
        if let task = tasked?["task"] {
            merged["task"] = task
        }
        if let running, let note = running["note"] as? String, !note.isEmpty {
            merged["note"] = note
        }
        if let target = last["continue"] {
            merged["continue"] = target
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject: merged, options: LocalAgentCompatibility.jsonWritingOptions) else {
            return nil
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    static func label(_ object: [String: Any]) -> String {
        if let title = object["ti"] as? String, !title.isEmpty {
            return title
        }
        switch object["state"] as? String {
        case "running":
            return strings().aiAssistantActivityRunsWorkingNow
        case "failed":
            return strings().aiAssistantActivityRunsDidNotFinish
        case "stopped":
            return strings().aiAssistantActivityRunsStopped
        default:
            return strings().aiAssistantActivityRunsDone
        }
    }

    static func object(_ data: String) -> [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]
    }

    static func int(_ value: Any?) -> Int? {
        return (value as? NSNumber)?.intValue
    }
}

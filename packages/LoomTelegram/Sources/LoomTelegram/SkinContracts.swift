import Foundation
import LoomCore

public enum LoomSkinContracts {
    public struct Link: Decodable {
        public let base, variant, component: String?
        public let map: [String: String]?
        public let allowedValues: [String: [String]]?
        let content: Bool?
    }
    private struct Registry<Entry: Decodable>: Decodable { let contracts: [String: Entry] }
    private static let data = LoomTelegramResources.candidates("contracts", "json").lazy.compactMap { try? Data(contentsOf: $0) }.first ?? Data()
    private static func entries<T: Decodable>() -> [String: T] { (try? JSONDecoder().decode(Registry<T>.self, from: data).contracts) ?? [:] }
    public static let links: [String: Link] = entries()
    public static let all: [String: LoomComponentContract] = {
        var result: [String: LoomComponentContract] = entries()
        for key in result.keys { result[key]?.name = key }
        return result
    }()
    public static let probes = all.mapValues { contract in
        var sample = contract
        sample.name = component(contract.name)
        return sample
    }
    public static let platform = "macos"
    public static let maximumChain = 4
    public static let sourceURL = LoomTelegramResources.source.appendingPathComponent("contracts.json")
    public static func named(_ name: String) -> LoomComponentContract? { all[name] }
    public static func component(_ name: String) -> String { links[name]?.component ?? name }
    public static func definition(_ name: String) -> String? { definitions[component(name)] }
    private static let definitions = Dictionary(LoomPreludeComponents.all.map { ($0.name, $0.definition) }, uniquingKeysWith: { first, _ in first })

    public static let derived = links.keys.filter { links[$0]?.base != nil }.sorted()
    public static func path(_ name: String) -> [String] {
        var path = [name]
        while let base = path.last.flatMap({ links[$0]?.base }), !path.contains(base) { path.append(base) }
        return path
    }
    static let forwarding = derived.compactMap { name -> String? in
        guard let contract = all[name], let link = links[name], let base = link.base else { return nil }
        var arguments = contract.parameters.map { parameter -> String in
            let key = String(parameter.prefix { !" =:".contains($0) })
            return "\(link.map?[key] ?? key): \(key)"
        }
        if let variant = link.variant { arguments.append("variant: .\(variant)") }
        let call = "\(component(base))(\(arguments.joined(separator: ", ")))" + (link.content == true ? " { content }" : "")
        return "component \(component(name))(\(contract.parameters.joined(separator: ", "))) { \(call) }\n"
    }.joined()

    public static func markdown() -> String {
        var lines = ["| Contract | Family | Version | Parameters | Events | Ids and roles |", "| --- | --- | --- | --- | --- | --- |"]
        for contract in all.values.sorted(by: { ($0.family, $0.name) < ($1.family, $1.name) }) {
            let events = contract.events.keys.sorted().joined(separator: ", ")
            let marks = (contract.ids.map { "`\($0)`" } + contract.roles.map { "role \($0)" }).joined(separator: ", ")
            lines.append("| `\(path(contract.name).joined(separator: " ← "))` | \(contract.family) | \(contract.version) | `\(contract.parameters.joined(separator: ", "))` | \(events) | \(marks) |")
        }
        return lines.joined(separator: "\n")
    }
}

public enum LoomSkinCascade {
    public static func merge(_ base: [String: Any], _ child: [String: Any], depth: Int = 0) -> [String: Any] {
        var result = base
        for (key, value) in child {
            if value is NSNull { result[key] = nil } else if depth < 3, let nested = value as? [String: Any], let current = result[key] as? [String: Any] {
                result[key] = merge(current, nested, depth: depth + 1)
            } else { result[key] = value }
        }
        return result
    }
}

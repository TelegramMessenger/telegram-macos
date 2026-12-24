import Foundation

package enum StudioResources {
    private static func data(_ path: String) -> Data {
        guard let root = Bundle.module.resourceURL,
              let data = try? Data(contentsOf: root.appendingPathComponent("StudioResources/" + path)) else {
            preconditionFailure("Missing Assistant Studio resource: \(path)")
        }
        return data
    }

    package static func text(_ path: String) -> String {
        String(decoding: data(path), as: UTF8.self)
    }

    package static func text(_ path: String, fields: [(String, String)]) -> String {
        fields.reduce(text(path)) { text, field in
            text.replacingOccurrences(of: "{{" + field.0 + "}}", with: field.1)
        }
    }

    package static func decode<T: Decodable>(_ type: T.Type, _ path: String) -> T {
        do {
            return try JSONDecoder().decode(type, from: data(path))
        } catch {
            preconditionFailure("Invalid Assistant Studio resource \(path): \(error)")
        }
    }

    static func objects(_ path: String) -> [[String: Any]] {
        guard let objects = (try? JSONSerialization.jsonObject(with: data(path))) as? [[String: Any]] else {
            preconditionFailure("Invalid Assistant Studio catalog: \(path)")
        }
        return objects
    }
}

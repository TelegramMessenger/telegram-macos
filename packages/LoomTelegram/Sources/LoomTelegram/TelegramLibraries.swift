import Foundation
import LoomCore

public enum LoomTelegramLibraries {
    public static func library(_ name: String) -> LoomLibrary {
        guard let library = bundledCatalog.byName[name] else {
            preconditionFailure("Unknown Telegram Loom library: \(name)")
        }
        return library
    }

    public static let declarations = bundledCatalog.declarations

    public static func registry() -> LoomLibraries {
        bundledCatalog.registry()
    }

    package static var bundledCatalogURL: URL {
        guard let url = LoomTelegramResources.bundle.url(forResource: "TelegramLibraries", withExtension: "json") else {
            preconditionFailure("Missing bundled TelegramLibraries.json")
        }
        return url
    }

    private static let bundledCatalog: TelegramLibraryCatalog = {
        do {
            return try TelegramLibraryCatalog(data: Data(contentsOf: bundledCatalogURL))
        } catch {
            preconditionFailure("Invalid bundled TelegramLibraries.json: \(error)")
        }
    }()
}

package struct TelegramLibraryCatalog {
    private struct InvalidCatalog: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) {
            self.description = description
        }
    }

    private struct JSONReader {
        let bytes: [UInt8]
        var index: Int = 0

        init(_ data: Data) {
            self.bytes = Array(data)
        }

        mutating func skipWhitespace() {
            while index < bytes.count {
                switch bytes[index] {
                case 0x20, 0x09, 0x0A, 0x0D:
                    index += 1
                default:
                    return
                }
            }
        }

        mutating func expect(_ byte: UInt8) throws {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == byte else {
                throw InvalidCatalog("Unexpected JSON byte at \(index)")
            }
            index += 1
        }

        mutating func peek() -> UInt8? {
            skipWhitespace()
            return index < bytes.count ? bytes[index] : nil
        }

        mutating func readString() throws -> String {
            try expect(0x22)
            let start = index
            var hasEscape = false
            while index < bytes.count {
                let b = bytes[index]
                if b == 0x22 {
                    let end = index
                    index += 1
                    if !hasEscape {
                        return String(decoding: bytes[start..<end], as: UTF8.self)
                    }
                    return try decodeEscaped(start: start, end: end)
                }
                if b == 0x5C {
                    hasEscape = true
                    index += 2
                    continue
                }
                if b < 0x20 {
                    throw InvalidCatalog("Unescaped control byte at \(index)")
                }
                index += 1
            }
            throw InvalidCatalog("Unterminated string")
        }

        private func decodeEscaped(start: Int, end: Int) throws -> String {
            var out: [UInt8] = []
            out.reserveCapacity(end - start)
            var i = start
            while i < end {
                let b = bytes[i]
                if b != 0x5C {
                    out.append(b)
                    i += 1
                    continue
                }
                i += 1
                guard i < end else { throw InvalidCatalog("Invalid escape") }
                switch bytes[i] {
                case 0x22: out.append(0x22); i += 1
                case 0x5C: out.append(0x5C); i += 1
                case 0x2F: out.append(0x2F); i += 1
                case 0x62: out.append(0x08); i += 1
                case 0x66: out.append(0x0C); i += 1
                case 0x6E: out.append(0x0A); i += 1
                case 0x72: out.append(0x0D); i += 1
                case 0x74: out.append(0x09); i += 1
                case 0x75:
                    i += 1
                    let first = try parseHex4(&i, end: end)
                    let scalarValue: UInt32
                    if (0xD800...0xDBFF).contains(first) {
                        guard i + 2 <= end, bytes[i] == 0x5C, bytes[i + 1] == 0x75 else {
                            throw InvalidCatalog("Invalid surrogate pair")
                        }
                        i += 2
                        let second = try parseHex4(&i, end: end)
                        guard (0xDC00...0xDFFF).contains(second) else {
                            throw InvalidCatalog("Invalid low surrogate")
                        }
                        scalarValue = 0x10000 + ((UInt32(first - 0xD800) << 10) | UInt32(second - 0xDC00))
                    } else {
                        scalarValue = UInt32(first)
                    }
                    guard let scalar = UnicodeScalar(scalarValue) else {
                        throw InvalidCatalog("Invalid unicode scalar")
                    }
                    out.append(contentsOf: String(scalar).utf8)
                default:
                    throw InvalidCatalog("Unknown escape")
                }
            }
            return String(decoding: out, as: UTF8.self)
        }

        private func parseHex4(_ i: inout Int, end: Int) throws -> UInt16 {
            guard i + 4 <= end else { throw InvalidCatalog("Truncated unicode escape") }
            var value: UInt16 = 0
            for _ in 0..<4 {
                let b = bytes[i]
                i += 1
                let digit: UInt16
                if b >= 0x30 && b <= 0x39 { digit = UInt16(b - 0x30) }
                else if b >= 0x61 && b <= 0x66 { digit = UInt16(b - 0x61 + 10) }
                else if b >= 0x41 && b <= 0x46 { digit = UInt16(b - 0x41 + 10) }
                else { throw InvalidCatalog("Invalid hex digit") }
                value = (value << 4) | digit
            }
            return value
        }

        mutating func readInt() throws -> Int {
            skipWhitespace()
            guard index < bytes.count else { throw InvalidCatalog("Expected integer") }
            var negative = false
            if bytes[index] == 0x2D {
                negative = true
                index += 1
            }
            let start = index
            var value = 0
            while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 {
                let digit = Int(bytes[index] - 0x30)
                let (m, o1) = value.multipliedReportingOverflow(by: 10)
                let (s, o2) = m.addingReportingOverflow(digit)
                guard !o1 && !o2 else { throw InvalidCatalog("Integer overflow") }
                value = s
                index += 1
            }
            guard index > start else { throw InvalidCatalog("Expected integer") }
            return negative ? -value : value
        }

        mutating func readStringArray() throws -> [String] {
            try expect(0x5B)
            var result: [String] = []
            if peek() == 0x5D {
                index += 1
                return result
            }
            while true {
                result.append(try readString())
                guard let next = peek() else { throw InvalidCatalog("Unterminated array") }
                if next == 0x2C {
                    index += 1
                } else if next == 0x5D {
                    index += 1
                    return result
                } else {
                    throw InvalidCatalog("Expected ',' or ']'")
                }
            }
        }

        mutating func readNull() throws {
            skipWhitespace()
            guard index + 4 <= bytes.count,
                  bytes[index] == 0x6E, bytes[index + 1] == 0x75, bytes[index + 2] == 0x6C, bytes[index + 3] == 0x6C else {
                throw InvalidCatalog("Expected null")
            }
            index += 4
        }

        mutating func skipValue() throws {
            guard let b = peek() else { throw InvalidCatalog("Unexpected EOF") }
            switch b {
            case 0x22:
                _ = try readString()
            case 0x7B:
                index += 1
                if peek() == 0x7D { index += 1; return }
                while true {
                    _ = try readString()
                    try expect(0x3A)
                    try skipValue()
                    guard let next = peek() else { throw InvalidCatalog("Unterminated object") }
                    if next == 0x2C { index += 1 }
                    else if next == 0x7D { index += 1; return }
                    else { throw InvalidCatalog("Expected ',' or '}'") }
                }
            case 0x5B:
                index += 1
                if peek() == 0x5D { index += 1; return }
                while true {
                    try skipValue()
                    guard let next = peek() else { throw InvalidCatalog("Unterminated array") }
                    if next == 0x2C { index += 1 }
                    else if next == 0x5D { index += 1; return }
                    else { throw InvalidCatalog("Expected ',' or ']'") }
                }
            case 0x74:
                guard index + 4 <= bytes.count, bytes[index + 1] == 0x72, bytes[index + 2] == 0x75, bytes[index + 3] == 0x65 else {
                    throw InvalidCatalog("Invalid literal")
                }
                index += 4
            case 0x66:
                guard index + 5 <= bytes.count, bytes[index + 1] == 0x61, bytes[index + 2] == 0x6C, bytes[index + 3] == 0x73, bytes[index + 4] == 0x65 else {
                    throw InvalidCatalog("Invalid literal")
                }
                index += 5
            case 0x6E:
                try readNull()
            default:
                let start = index
                while index < bytes.count {
                    let c = bytes[index]
                    if (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x2B || c == 0x2E || c == 0x65 || c == 0x45 {
                        index += 1
                    } else {
                        break
                    }
                }
                guard index > start else { throw InvalidCatalog("Invalid value") }
            }
        }
    }

    private static let sensitivitiesByName: [String: LoomSensitivity] = Dictionary(uniqueKeysWithValues: LoomSensitivity.allCases.map { (String(describing: $0), $0) })

    private static func parseKind(_ raw: String) throws -> LoomFunction.Kind {
        switch raw {
        case "pure": return .pure
        case "action": return .action
        case "source": return .source
        case "async": return .async
        default: throw InvalidCatalog("Unknown kind \(raw)")
        }
    }

    private static func parseAccess(_ raw: String, library: String, function: String) throws -> LoomAccess {
        switch raw {
        case "public": return .public
        case "user": return .user
        case "app": return .app
        default: throw InvalidCatalog("Unknown access \(raw) for \(library).\(function)")
        }
    }

    private static func parseSensitivity(_ raw: String) throws -> LoomSensitivity {
        guard let value = sensitivitiesByName[raw] else {
            throw InvalidCatalog("Unknown sensitivity \(raw)")
        }
        return value
    }

    let byName: [String: LoomLibrary]
    let declarations: [LoomLibrary]
    private let declared: LoomLibraries

    package init(data: Data) throws {
        var reader = JSONReader(data)
        try reader.expect(0x5B)
        var byName: [String: LoomLibrary] = [:]
        var declarations: [LoomLibrary] = []
        var registryOnly: [LoomLibrary] = []
        byName.reserveCapacity(400)
        declarations.reserveCapacity(400)

        if reader.peek() != 0x5D {
            while true {
                try reader.expect(0x7B)
                var name: String?
                var scope: String?
                var sensitive: LoomSensitivity?
                var summary: String?
                var hasFunctions = false
                var pendingFunctionDecls: [(name: String, parameters: [String], parameterTypes: [String], optional: Int, kind: LoomFunction.Kind, accessRaw: String, returnType: String?, permission: String?, example: String?, sensitive: LoomSensitivity?, summary: String)] = []

                if reader.peek() != 0x7D {
                    while true {
                        let key = try reader.readString()
                        try reader.expect(0x3A)
                        if reader.peek() == 0x6E {
                            try reader.readNull()
                        } else {
                            switch key {
                            case "name":
                                name = try reader.readString()
                            case "scope":
                                scope = try reader.readString()
                            case "sensitive":
                                sensitive = try TelegramLibraryCatalog.parseSensitivity(try reader.readString())
                            case "summary":
                                summary = try reader.readString()
                            case "functions":
                                try reader.expect(0x5B)
                                var parsed: [(name: String, parameters: [String], parameterTypes: [String], optional: Int, kind: LoomFunction.Kind, accessRaw: String, returnType: String?, permission: String?, example: String?, sensitive: LoomSensitivity?, summary: String)] = []
                                if reader.peek() != 0x5D {
                                    while true {
                                        try reader.expect(0x7B)
                                        var fnName: String?
                                        var params: [String] = []
                                        var paramTypes: [String] = []
                                        var optional = 0
                                        var kind: LoomFunction.Kind?
                                        var accessRaw: String?
                                        var returnType: String?
                                        var permission: String?
                                        var example: String?
                                        var fnSensitive: LoomSensitivity?
                                        var fnSummary: String?
                                        if reader.peek() != 0x7D {
                                            while true {
                                                let fk = try reader.readString()
                                                try reader.expect(0x3A)
                                                if reader.peek() == 0x6E {
                                                    try reader.readNull()
                                                } else {
                                                    switch fk {
                                                    case "name": fnName = try reader.readString()
                                                    case "parameters": params = try reader.readStringArray()
                                                    case "parameterTypes": paramTypes = try reader.readStringArray()
                                                    case "optional": optional = try reader.readInt()
                                                    case "kind": kind = try TelegramLibraryCatalog.parseKind(try reader.readString())
                                                    case "access": accessRaw = try reader.readString()
                                                    case "returnType": returnType = try reader.readString()
                                                    case "permission": permission = try reader.readString()
                                                    case "example": example = try reader.readString()
                                                    case "sensitive": fnSensitive = try TelegramLibraryCatalog.parseSensitivity(try reader.readString())
                                                    case "summary": fnSummary = try reader.readString()
                                                    default: try reader.skipValue()
                                                    }
                                                }
                                                guard let fnNext = reader.peek() else { throw InvalidCatalog("Unterminated function") }
                                                if fnNext == 0x2C { reader.index += 1 }
                                                else if fnNext == 0x7D { reader.index += 1; break }
                                                else { throw InvalidCatalog("Expected ',' or '}'") }
                                            }
                                        } else {
                                            reader.index += 1
                                        }
                                        guard let fnName, let kind, let accessRaw, let fnSummary else {
                                            throw InvalidCatalog("Missing required function fields")
                                        }
                                        parsed.append((fnName, params, paramTypes, optional, kind, accessRaw, returnType, permission, example, fnSensitive, fnSummary))
                                        guard let arrNext = reader.peek() else { throw InvalidCatalog("Unterminated functions array") }
                                        if arrNext == 0x2C { reader.index += 1 }
                                        else if arrNext == 0x5D { reader.index += 1; break }
                                        else { throw InvalidCatalog("Expected ',' or ']'") }
                                    }
                                } else {
                                    reader.index += 1
                                }
                                pendingFunctionDecls = parsed
                                hasFunctions = true
                            default:
                                try reader.skipValue()
                            }
                        }
                        guard let objNext = reader.peek() else { throw InvalidCatalog("Unterminated library object") }
                        if objNext == 0x2C { reader.index += 1 }
                        else if objNext == 0x7D { reader.index += 1; break }
                        else { throw InvalidCatalog("Expected ',' or '}'") }
                    }
                } else {
                    reader.index += 1
                }

                guard let libName = name, let libSummary = summary, hasFunctions else {
                    throw InvalidCatalog("Missing required library fields")
                }
                guard byName[libName] == nil else {
                    throw InvalidCatalog("Duplicate library \(libName)")
                }
                let prefix = libName + "."
                var builtFunctions: [LoomFunction] = []
                builtFunctions.reserveCapacity(pendingFunctionDecls.count + (libName == "chatHeader" ? LoomChatHeaderAction.allCases.count : 0))
                var synchronousNames = Set<String>(minimumCapacity: pendingFunctionDecls.count)
                var asynchronousNames = Set<String>()
                for f in pendingFunctionDecls {
                    guard (0...f.parameters.count).contains(f.optional) else {
                        throw InvalidCatalog("Invalid optional parameter count for \(libName).\(f.name)")
                    }
                    let access = try TelegramLibraryCatalog.parseAccess(f.accessRaw, library: libName, function: f.name)
                    let inserted = f.kind == .async
                        ? asynchronousNames.insert(f.name).inserted
                        : synchronousNames.insert(f.name).inserted
                    guard inserted else {
                        throw InvalidCatalog("Duplicate function \(libName).\(f.name)")
                    }
                    let qualified = f.name.hasPrefix(prefix) ? f.name : prefix + f.name
                    builtFunctions.append(LoomFunction(qualified, f.parameters, parameterTypes: f.parameterTypes, optional: f.optional,
                                                       kind: f.kind, access: access, returnType: f.returnType, permission: f.permission,
                                                       example: f.example, sensitive: f.sensitive ?? sensitive, summary: f.summary))
                }
                if libName == "chatHeader" {
                    for action in LoomChatHeaderAction.allCases {
                        guard synchronousNames.insert(action.rawValue).inserted else {
                            throw InvalidCatalog("Duplicate function \(libName).\(action.rawValue)")
                        }
                        builtFunctions.append(LoomFunction(prefix + action.rawValue, action.parameters, kind: .action, access: .app,
                                                           sensitive: sensitive, summary: "Handles the \(action.rawValue) action in the header part identified by namespace."))
                    }
                }
                if libName == "chatListChrome" && !builtFunctions.contains(where: { $0.name == "chatListChrome.reviewSession" }) {
                    builtFunctions.append(LoomFunction("chatListChrome.reviewSession", ["id"], kind: .action, access: .app,
                                                       summary: "Opens the protected new-login review for the pending session."))
                }
                let library = LoomLibrary(name: libName, summary: libSummary, sensitive: sensitive, functions: builtFunctions)
                byName[libName] = library
                switch scope {
                case nil:
                    declarations.append(library)
                case "registry":
                    registryOnly.append(library)
                case "host":
                    break
                default:
                    throw InvalidCatalog("Unknown scope \(scope ?? "")")
                }

                guard let rootNext = reader.peek() else { throw InvalidCatalog("Unterminated root array") }
                if rootNext == 0x2C { reader.index += 1 }
                else if rootNext == 0x5D { reader.index += 1; break }
                else { throw InvalidCatalog("Expected ',' or ']'") }
            }
        } else {
            reader.index += 1
        }
        guard reader.peek() == nil else {
            throw InvalidCatalog("Trailing JSON tokens")
        }
        self.byName = byName
        self.declarations = declarations
        self.declared = LoomLibraries.standard.merged(with: LoomLibraries(declarations + registryOnly))
    }

    package func registry() -> LoomLibraries {
        LoomLibraries.standard.merged(with: declared)
    }
}

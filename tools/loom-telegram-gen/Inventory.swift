import Foundation
import SwiftParser
import SwiftSyntax

struct Argument: Encodable {
    let label: String
    let name: String
    let type: String
    let defaultValue: String?
}

struct Method: Encodable {
    let owner: String
    let name: String
    let signature: String
    let arguments: [Argument]
    let result: String?
    let signalValue: String?
    let signalError: String?
    let file: String
    let line: Int
}

final class Inventory: SyntaxVisitor {
    private static let roots = ["TelegramEngine", "TelegramEngineUnauthorized"]
    private let location: SourceLocationConverter
    private let file: String
    private var scopes: [(owner: String, isPublic: Bool, inherited: Bool)] = []
    var methods: [Method] = []

    init(file: String, tree: SourceFileSyntax) {
        self.file = file
        self.location = SourceLocationConverter(fileName: file, tree: tree)
        super.init(viewMode: .sourceAccurate)
    }

    private func enter(_ name: String, _ modifiers: DeclModifierListSyntax, extensionScope: Bool = false) -> SyntaxVisitorContinueKind {
        let owner = scopes.last.map { "\($0.owner).\(name)" } ?? name
        let root = owner.split(separator: ".").first.map(String.init) ?? ""
        guard Self.roots.contains(root) else { return .skipChildren }
        let access = Self.access(modifiers)
        let inherited = extensionScope && access == "public"
        let isPublic = extensionScope || access == "public" || access == nil && (scopes.last?.inherited ?? true)
        scopes.append((owner, isPublic && (scopes.last?.isPublic ?? true), inherited))
        return .visitChildren
    }

    private func leave(_ name: String) {
        if let owner = scopes.last?.owner, owner == name || owner.hasSuffix("." + name) {
            scopes.removeLast()
        }
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        enter(node.extendedType.trimmedDescription, node.modifiers, extensionScope: true)
    }

    override func visitPost(_ node: ExtensionDeclSyntax) { leave(node.extendedType.trimmedDescription) }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text, node.modifiers) }
    override func visitPost(_ node: ClassDeclSyntax) { leave(node.name.text) }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text, node.modifiers) }
    override func visitPost(_ node: StructDeclSyntax) { leave(node.name.text) }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text, node.modifiers) }
    override func visitPost(_ node: EnumDeclSyntax) { leave(node.name.text) }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let scope = scopes.last, scope.isPublic else { return .skipChildren }
        let access = Self.access(node.modifiers)
        guard access == "public" || access == nil && scope.inherited else { return .skipChildren }
        let arguments = node.signature.parameterClause.parameters.map { parameter in
            Argument(label: parameter.firstName.text, name: parameter.secondName?.text ?? parameter.firstName.text,
                     type: Self.compact(parameter.type), defaultValue: parameter.defaultValue.map { Self.compact($0.value) })
        }
        let result = node.signature.returnClause?.type
        let signal = result?.as(IdentifierTypeSyntax.self).flatMap { type in
            type.name.text == "Signal" ? type.genericArgumentClause.map { Array($0.arguments) } : nil
        }
        methods.append(Method(owner: scope.owner, name: node.name.text,
                              signature: node.name.text + (node.genericParameterClause.map(Self.compact) ?? "") + Self.compact(node.signature) + (node.genericWhereClause.map { " " + Self.compact($0) } ?? ""),
                              arguments: arguments, result: result.map(Self.compact),
                              signalValue: signal?.first.map { Self.compact($0.argument) },
                              signalError: signal?.dropFirst().first.map { Self.compact($0.argument) },
                              file: file, line: location.location(for: node.positionAfterSkippingLeadingTrivia).line))
        return .skipChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    private static func compact(_ syntax: some SyntaxProtocol) -> String {
        syntax.trimmedDescription.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func access(_ modifiers: DeclModifierListSyntax) -> String? {
        modifiers.map(\.name.text).first { ["public", "open", "internal", "package", "fileprivate", "private"].contains($0) }
    }
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { exit(1) }
let methods = try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }.flatMap { url in
    let tree = Parser.parse(source: try String(contentsOf: url, encoding: .utf8))
    let inventory = Inventory(file: String(url.path.dropFirst(root.path.count + 1)), tree: tree)
    inventory.walk(tree)
    return inventory.methods
}
guard !methods.isEmpty else { exit(1) }
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
FileHandle.standardOutput.write(try encoder.encode(methods))

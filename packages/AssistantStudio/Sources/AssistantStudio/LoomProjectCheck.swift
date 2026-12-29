import Foundation
import LoomCore
import LoomPlugins
import LoomTools

public struct LoomProjectCheck {
    public private(set) var issues: [LoomCheckIssue] = [], repaired: [LoomCheckIssue] = []
    public private(set) var changed: [String: Data] = [:]
    private var diff: [String] = []

    init() {}

    public init(_ files: [String: Data], fix: Bool = false, compile: LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated) {
        let errors = LoomDeveloperProjects.checkDocuments(files) { source, path, modules in
            let result: (text: String, report: [LoomCheckIssue], repaired: [LoomCheckIssue]) = fix ? LoomCheckFix.repair(source, file: path) { _ = try compile($0, path, modules) }
                : (source, LoomCheckFix.findings(source, file: path) { _ = try compile($0, path, modules) }, [])
            issues += result.report.filter { !issues.contains($0) }
            guard result.text != source else { return }
            repaired += result.repaired
            changed[path] = Data(result.text.utf8)
            diff.append(LoomPortableAST.shortDiff(from: source, to: result.text, name: (path as NSString).deletingPathExtension))
        }
        issues = errors.map { LoomCheckIssue(file: $0.file, line: $0.line, column: $0.column, severity: "error", message: $0.message) } + issues
    }

    var errors: [LoomDeveloperDiagnostic] { issues.filter(\.isError).map {
        LoomDeveloperDiagnostic(file: $0.file, line: $0.line ?? 0, column: $0.column ?? 0, message: $0.message)
    } }
    var warnings: [String] { issues.filter { !$0.isError }.prefix(12).map { issue in
        let location = issue.line.map { ":\($0)" + (issue.column.map { $0 > 0 ? ":\($0)" : "" } ?? "") } ?? ""
        return "\(issue.file)\(location) \(issue.message)"
    } }
    public var answer: [String: Any] {
        var out: [String: Any] = ["findings": issues.map(\.dictionary), "errors": issues.filter(\.isError).count, "repairable": issues.filter { $0.fix != nil }.count]
        if !changed.isEmpty { out.merge(["repaired": repaired.map(\.dictionary), "diff": diff.joined(separator: "\n")]) { _, new in new } }
        return out
    }
}

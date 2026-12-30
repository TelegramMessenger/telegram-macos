import Foundation
import LoomTools
#if canImport(LoomToolsGallery)
import LoomToolsGallery
#endif

public final class LoomDeveloperDemoRunner: LoomDeveloperKindRunner {
    public enum Download: Equatable {
        case idle
        case loading(done: Int, total: Int)
        case failed
    }

    public private(set) var phase: LoomDeveloperRunner.Phase = .stopped
    public private(set) var runningKey: String?
    public let diagnostics: [LoomDeveloperDiagnostic] = []
    public var onChange: (() -> Void)?
    public var preview: ((LoomGalleryPage) -> Void)?
    public private(set) var download: Download = .idle
    public private(set) var snapshot: LoomDemoCatalog.Snapshot = .empty
    public static let repository = LoomDemoCatalog.repository
    private let catalog: LoomDemoCatalog
    private var journal = LoomDeveloperLog()

    public init(catalog: LoomDemoCatalog = .shared) {
        self.catalog = catalog
    }

    public var log: [LoomDeveloperLogLine] { journal.lines }

    public static func key(_ id: String) -> String { LoomDeveloperKind.demo.key(id) }

    public var pages: [LoomGalleryPage] { snapshot.engine + snapshot.telegram }

    public func load() {
        catalog.load { [weak self] snapshot in
            self?.snapshot = snapshot
            self?.onChange?()
        }
    }

    public func refresh() {
        guard download != .loading(done: 0, total: 0) else { return }
        download = .loading(done: 0, total: 0)
        onChange?()
        catalog.refresh(progress: { [weak self] done, total in
            DispatchQueue.main.async {
                guard let self, case .loading = self.download else { return }
                self.download = .loading(done: done, total: total)
                self.onChange?()
            }
        }, completion: { [weak self] snapshot in
            guard let self else { return }
            if let snapshot, !snapshot.isEmpty {
                self.snapshot = snapshot
                self.download = .idle
                self.journal.append("Downloaded \(snapshot.counts.engine) engine demos and \(snapshot.counts.telegram) Telegram demos")
            } else {
                self.download = .failed
                self.journal.append("The demos didn't download from github.com/\(LoomDemoCatalog.repository)", error: true)
            }
            self.onChange?()
        })
    }

    public var isStale: Bool {
        catalog.updatedAt.map { Date().timeIntervalSince($0) > 24 * 60 * 60 } ?? true
    }

    public func page(_ key: String) -> LoomGalleryPage? {
        let id = LoomDeveloperKind.id(key)
        return pages.first { $0.id == id }
    }

    public func text(_ key: String) -> String {
        page(key)?.source ?? ""
    }

    public func check(_ key: String) {}

    public func run(_ key: String) {
        guard let page = page(key) else { return }
        runningKey = key
        phase = .running
        journal.append("Opened the preview of \(page.title)")
        preview?(page)
        onChange?()
    }

    public func stop() {
        guard runningKey != nil else { return }
        runningKey = nil
        phase = .stopped
        onChange?()
    }

    public func clearLog() {
        journal.clear()
        onChange?()
    }

    public func duplicate(_ key: String, into projects: LoomDeveloperProjects) throws -> LoomDeveloperProject {
        guard let page = page(key) else { throw StudioError("The demo is unavailable", kind: "missing") }
        let project = try projects.create(kind: "empty", name: page.title)
        try projects.write(project.key, path: "documents/main.loom", text: page.source)
        for (name, source) in page.modules.sorted(by: { $0.key < $1.key }) {
            let file = (name as NSString).lastPathComponent
            guard file.hasSuffix(".loom"), file != "main.loom" else { continue }
            try projects.write(project.key, path: "documents/" + file, text: source)
        }
        journal.append("Duplicated \(page.title) as the project \(project.name)")
        onChange?()
        return project
    }

    public func assistantContext(_ key: String, file: String, dirty: Bool) -> String? {
        guard let page = page(key) else { return nil }
        return [
            "[The user is reading the Loom demo “\(page.title)” (\(page.section)) in Loom Developer. Demos are read-only: \(page.summary)",
            "Open file: \(file). Run opens its live preview.",
            "To change it, the user duplicates it as an add-on project (Duplicate as Project), and then the add-on tools work on the copy. Explain the demo's code when asked; use loom_docs for the language.]",
        ].joined(separator: "\n")
    }
}

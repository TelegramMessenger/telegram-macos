import Foundation
import LoomCore
import LoomUI

public struct LoomUserSource {
    private let document: Document

    init(document: Document) {
        self.document = document
    }

    @MainActor
    public func makeRuntime(in scope: LoomDocumentScope, host: LoomLibraries = .standard, grants: Set<String> = []) throws -> LoomRuntime {
        let libraries = scope.libraries(from: host, grants: grants)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .user)
        guard scope.attach(runtime) else { throw LoomCompilation.Failure(message: "document scope is full") }
        runtime.activateSources()
        return runtime
    }

    #if os(macOS)
    @MainActor
    public func makeView(in scope: LoomDocumentScope, frame: NSRect, theme: LoomTheme = .light, host: LoomLibraries = .standard, grants: Set<String> = []) throws -> LoomView {
        var native = LoomUIContext(theme: theme, localize: { $0 })
        native.libraries = scope.libraries(from: host, grants: grants)
        let view = LoomView(document: document, theme: theme, frame: frame, native: native, trust: .user, startsSources: false)
        guard scope.attach(view.runtime) else { throw LoomCompilation.Failure(message: "document scope is full") }
        view.runtime.activateSources()
        return view
    }
    #endif
}

extension LoomCompilerClient {
    public func loadUserSource(_ bytes: Data, fileName: String) throws -> LoomUserSource {
        let source = try LoomFile.source(bytes, fileName: fileName)
        let compiled = try compile(source, prelude: nil, trust: .user)
        return LoomUserSource(document: compiled.document)
    }
}

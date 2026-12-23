import DocumentImportCore
import DocumentXPC
import Foundation
import IOSurface
import IsolatedXPC
import PlatformServices
import XPC

public enum DocumentService {
    public static func run() -> Never {
        let name = Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
        guard let helper = IsolatedHelper.documentHelpers.first(where: { $0.name == name }) else { _exit(EXIT_FAILURE) }
        XPCIsolatedHelper.run(helper, willServe: { xpc_transaction_begin() }, messageWork: DocumentHelperCore().answer)
    }

    public static func headless(_ helper: IsolatedHelper = .document) -> IsolatedService {
        HeadlessIsolatedHelpers.service(helper, messageWork: DocumentHelperCore().answer)
    }
}

final class DocumentHelperCore {
    typealias Answer = Result<IsolatedMessage, IsolatedFailureCode>

    private let warmup = DocumentServiceWarmup()
    private let runtime: Any? = {
        guard #available(macOS 10.15, *) else { return nil }
        return DocumentRecognitionRuntime()
    }()

    func answer(_ request: IsolatedHelperRequest, isCancelled: @escaping () -> Bool) -> Answer {
        autoreleasepool {
            guard let document = DocumentRequest(request.message, as: request.operation), let data = document.copyData() else { return .failure(.malformedInput) }
            switch document.kind {
            case let .warmUp(parts):
                defer { request.control.whenCancelled(nil) }
                let register: ([() -> Void]) -> Void = { cancels in request.control.whenCancelled { cancels.forEach { $0() } } }
                return prepare(parts, register: register) ? .success(IsolatedMessage(Data())) : .failure(.internalError)
            case let .text(format, lockdown):
                guard format.sourceFormat == .html, !Thread.isMainThread else { return bulk(importText(data, format, lockdown)) }
                return bulk(DispatchQueue.main.sync { autoreleasepool { importText(data, format, lockdown) } })
            case let .native(kind) where kind == .contact || kind == .phone:
                return bulk(DocumentNativeParser.parse(data: data, kind: kind))
            case .native, .receivedPDF, .naturalPDF, .recognize, .liftSubject:
                return preview(document, data: data, control: request.control, isCancelled: isCancelled)
            }
        }
    }

    private func bulk(_ data: Data?) -> Answer {
        guard let data, !data.isEmpty else { return .failure(.malformedInput) }
        return IsolatedMessage(bulk: data).map(Answer.success) ?? .failure(.resourceLimit)
    }

    private func prepare(_ parts: DocumentWarmupParts, register: @escaping ([() -> Void]) -> Void) -> Bool {
        if parts.contains(.pdf), !warmup.preparePDF() { return false }
        if parts.contains(.text), !warmup.prepareText() { return false }
        if parts.contains(.contact), !warmup.prepareContact() { return false }
        if parts.contains(.subject) {
            guard #available(macOS 14.0, *), warmup.prepareSubject(register: register) else { return false }
        }
        if parts.contains(.vision), #available(macOS 10.15, *), let runtime = runtime as? DocumentRecognitionRuntime { return warmup.prepareRecognition(runtime: runtime) }
        return true
    }

    private func preview(_ document: DocumentRequest, data: Data, control: IsolatedRequestControl, isCancelled: @escaping () -> Bool) -> Answer {
        var previews = DocumentParser.previews
        if case .recognize = document.kind, #available(macOS 10.15, *) {
            let runtime = runtime as? DocumentRecognitionRuntime
            previews.recognize = { surface, mode, progress, register in
                defer { if isCancelled() { runtime?.reset() } }
                return try DocumentParser.recognize(surface: surface, mode: mode, progress: progress, register: register, runtime: runtime)
            }
        }
        switch previews.reply(to: document.kind, data: data, surface: document.surface, progress: control.report, isCancelled: isCancelled, whenCancelled: control.whenCancelled) {
        case let .bytes(bytes): return bulk(bytes)
        case let .picture(header, surface): return .success(DocumentReply.picture(header, surface: surface))
        case .empty: return .success(IsolatedMessage(Data()))
        case .malformedInput: return .failure(.malformedInput)
        case .unavailable: return .failure(.unsupportedInput)
        case .internalError: return .failure(.internalError)
        case .cancelled: return .failure(.cancelled)
        }
    }

    private func importText(_ data: Data, _ format: DocumentTextFormat, _ lockdown: DocumentMarkdownLockdown?) -> Data? {
        if format == .preparedMarkdown {
            guard #available(macOS 12.0, *) else { return nil }
            return DocumentParser.importPreparedMarkdown(data: data).flatMap { DocumentWire.encode($0) }
        }
        if format.isInlineMarkdown { return DocumentImporter.inlineMarkdown(data, format: format, lockdown: lockdown).flatMap { DocumentWire.encode($0) } }
        return DocumentParser.importText(data: data, format: format).flatMap { DocumentWire.encode($0) }
    }
}

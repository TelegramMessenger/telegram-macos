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
            defer { request.control.whenCancelled(nil) }
            let register: ([() -> Void]) -> Void = { cancels in request.control.whenCancelled { cancels.forEach { $0() } } }
            switch document.kind {
            case let .warmUp(parts): return prepare(parts, register: register) ? .success(IsolatedMessage(Data())) : .failure(.internalError)
            case .receivedPDF: return receivedPDF(data)
            case let .naturalPDF(page, includeText): return bulk(DocumentParser.renderNaturalReply(data: data, page: page, includeText: includeText))
            case let .text(format, lockdown):
                guard format.sourceFormat == .html, !Thread.isMainThread else { return bulk(importText(data, format, lockdown)) }
                return bulk(DispatchQueue.main.sync { autoreleasepool { importText(data, format, lockdown) } })
            case let .native(kind): return bulk(DocumentNativeParser.parse(data: data, kind: kind, surface: document.surface))
            case let .recognize(mode, reportsProgress):
                guard #available(macOS 10.15, *), let surface = document.surface else { return .failure(.internalError) }
                return recognize(surface, mode, progress: reportsProgress ? request.control.report : nil, isCancelled: isCancelled, register: register)
            case let .liftSubject(point):
                guard #available(macOS 14.0, *), let surface = document.surface, let space = DocumentSubjectWire.decode(data),
                      let reply = DocumentSubjectLifting.reply(surface: surface, colorSpace: space, point: point, register: register) else { return .failure(.internalError) }
                return .success(reply.surface.map { DocumentReply.picture(reply.metadata, surface: $0) } ?? IsolatedMessage(Data()))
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

    private func receivedPDF(_ data: Data) -> Answer {
        guard DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { return .failure(.malformedInput) }
        var isRejected = false
        guard let result = DocumentParser.renderReceivedPDFSurface(data: data, rejected: { isRejected = true }) else { return .failure(isRejected ? .malformedInput : .internalError) }
        return .success(DocumentReply.picture(result.metadata, surface: result.surface))
    }

    private func importText(_ data: Data, _ format: DocumentTextFormat, _ lockdown: DocumentMarkdownLockdown?) -> Data? {
        if format == .preparedMarkdown {
            guard #available(macOS 12.0, *) else { return nil }
            return DocumentParser.importPreparedMarkdown(data: data).flatMap { DocumentWire.encode($0) }
        }
        if format.isInlineMarkdown { return DocumentImporter.inlineMarkdown(data, format: format, lockdown: lockdown).flatMap { DocumentWire.encode($0) } }
        return DocumentParser.importText(data: data, format: format).flatMap { DocumentWire.encode($0) }
    }

    @available(macOS 10.15, *)
    private func recognize(_ surface: IOSurface, _ mode: DocumentRecognitionMode, progress report: ((Double) -> Void)?, isCancelled: () -> Bool, register: @escaping ([() -> Void]) -> Void) -> Answer {
        let runtime = runtime as? DocumentRecognitionRuntime
        defer { if isCancelled() { runtime?.reset() } }
        let progress = report.map { DocumentRecognitionProgress(deliver: $0) }
        guard let reply = DocumentParser.recognitionReply(surface: surface, mode: mode, progress: progress.map { progress in { progress.update($0) } }, register: register, runtime: runtime) else { return .failure(.internalError) }
        return bulk(reply)
    }
}

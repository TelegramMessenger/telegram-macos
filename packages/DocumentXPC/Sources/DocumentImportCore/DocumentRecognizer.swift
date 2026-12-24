import DocumentRecords
import Foundation

public protocol DocumentReader {
    associatedtype Picture
    associatedtype Session
    typealias Reading = (text: String?, confidence: Float, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint, boundingBox: CGRect)
    var cancellations: [() -> Void] { get }
    var texts: [Reading]? { get }
    var codes: [Reading]? { get }
    func open(_ picture: Picture) -> Session
    func read(_ kinds: [DocumentRecognition.Kind], in session: Session) throws
}

public final class DocumentRecognizer {
    public typealias Progress = (Double) -> Void
    public typealias Register = ([() -> Void]) -> Void

    private enum Failure: Error {
        case unavailable
    }

    private let codeQueue = DispatchQueue(label: "org.telegram.Document.qr", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let carrying: (@escaping () -> Void) -> () -> Void

    public init(carrying: @escaping (@escaping () -> Void) -> () -> Void) {
        self.carrying = carrying
    }

    public func recognize<Reader: DocumentReader>(preferred: () -> Reader.Picture?, fallback: () -> Reader.Picture?, mode: DocumentRecognitionMode, progress: Progress?, register: Register?, readers: () -> DocumentRecognitionCache<Reader>) throws -> [DocumentRecognition]? {
        func attempt(_ picture: Reader.Picture?) throws -> [DocumentRecognition]? {
            guard let picture else { throw Failure.unavailable }
            return try recognize(picture, mode: mode, progress: progress, register: register, readers: readers())
        }
        do {
            if let values = try attempt(preferred()) { return values }
        } catch { return try attempt(fallback()) }
        return try? attempt(fallback())
    }

    public func recognize<Reader: DocumentReader>(_ picture: Reader.Picture, mode: DocumentRecognitionMode, progress: Progress? = nil, register: Register? = nil, readers: DocumentRecognitionCache<Reader>) throws -> [DocumentRecognition]? {
        try readers.withRequests(progress: progress) { reader in
            let session = reader.open(picture)
            register?(reader.cancellations)
            defer { register?([]) }
            let hasCodes = try read(picture, mode: mode, with: reader, in: session)
            return Self.recognitions(texts: mode == .qr ? [] : reader.texts, codes: hasCodes ? reader.codes : nil)
        }
    }

    private func read<Reader: DocumentReader>(_ picture: Reader.Picture, mode: DocumentRecognitionMode, with reader: Reader, in session: Reader.Session) throws -> Bool {
        switch mode {
        case .text:
            try reader.read([.text], in: session)
            return false
        case .qr:
            try reader.read([.qr], in: session)
            return true
        case .textAndQR where Thread.isMainThread:
            do {
                try reader.read([.qr, .text], in: session)
                return true
            } catch {
                let hasCodes = (try? reader.read([.qr], in: session)) != nil
                try reader.read([.text], in: session)
                return hasCodes
            }
        case .textAndQR:
            var hasCodes = false
            let work = DispatchWorkItem(block: carrying { hasCodes = (try? reader.read([.qr], in: reader.open(picture))) != nil })
            codeQueue.async(execute: work)
            do {
                defer { work.wait() }
                try reader.read([.text], in: session)
            }
            return hasCodes
        }
    }

    private static func recognitions(texts: [DocumentReader.Reading]?, codes: [DocumentReader.Reading]?) -> [DocumentRecognition]? {
        guard let texts, texts.count <= DocumentLimits.maximumObservations else { return nil }
        var result = texts.filter { $0.confidence > 0.25 }.compactMap { recognition(.text, $0) }
        for code in codes ?? [] {
            guard result.count < DocumentLimits.maximumObservations else { return nil }
            if code.text?.isEmpty == false, let value = recognition(.qr, code) { result.append(value) }
        }
        return result.allSatisfy(\.isValid) ? result : nil
    }

    private static func recognition(_ kind: DocumentRecognition.Kind, _ reading: DocumentReader.Reading) -> DocumentRecognition? {
        reading.text.map { DocumentRecognition(kind: kind, text: $0, topLeft: reading.topLeft, topRight: reading.topRight, bottomLeft: reading.bottomLeft, bottomRight: reading.bottomRight, boundingBox: reading.boundingBox) }
    }
}

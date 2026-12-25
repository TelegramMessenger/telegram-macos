#if os(Linux)
import CLinuxOCR
import DocumentImportCore
import DocumentXPC
import Foundation
import PlatformServices

final class LinuxRecognitionService {
    private let lock = NSLock()
    private let recognizer = DocumentRecognizer(carrying: { $0 })
    private var engine: OpaquePointer?

    static let directories = ["/usr/share/tessdata", "/usr/share/tesseract-ocr/5/tessdata", "/usr/share/tesseract/tessdata"]

    deinit {
        if let engine { linux_ocr_close(engine) }
    }

    func prepare() {
        guard engine == nil else { return }
        for directory in Self.directories {
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: directory) else { continue }
            let languages = Self.languages(in: files)
            if !languages.isEmpty, let reader = linux_ocr_open(directory, languages) {
                engine = reader
                return
            }
        }
    }

    static func languages(in files: [String]) -> String {
        let suffix = ".traineddata"
        let models = files.compactMap { file -> String? in
            guard file.hasSuffix(suffix) else { return nil }
            let name = file.dropLast(suffix.count)
            guard !name.isEmpty, name != "osd", name != "equ",
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            return String(name)
        }
        let ordered = models.sorted { ($0 == "eng" ? "" : $0) < ($1 == "eng" ? "" : $1) }
        return ordered.prefix(2).joined(separator: "+")
    }

    func read(_ surface: DocumentSurface, control: IsolatedRequestControl, reportsProgress: Bool) throws -> [DocumentRecognition] {
        guard let engine else { throw IsolatedFailureCode.unsupportedInput }
        return try lock.withLock {
            guard !control.isCancelled else { throw IsolatedFailureCode.cancelled }
            let reader = try LinuxTextReader(engine: engine, isCancelled: { control.isCancelled })
            let cache = DocumentRecognitionCache(make: { reader }, setProgress: { $0.progress = $1 })
            let register: DocumentRecognizer.Register = { actions in
                control.whenCancelled(actions.isEmpty ? nil : { actions.forEach { $0() } })
            }
            guard let lines = try recognizer.recognize(surface, mode: .text, progress: reportsProgress ? control.report : nil,
                                                      register: register, readers: cache) else { throw IsolatedFailureCode.internalError }
            return lines
        }
    }
}

private final class LinuxTextReader: DocumentReader {
    private let engine: OpaquePointer
    private let job: OpaquePointer
    private let isCancelled: () -> Bool
    var progress: ((Double) -> Void)?
    var cancellations: [() -> Void] { [{ [self] in linux_ocr_cancel(job) }] }
    var texts: [Reading]?
    var codes: [Reading]? { nil }

    init(engine: OpaquePointer, isCancelled: @escaping () -> Bool) throws {
        guard let job = linux_ocr_job() else { throw IsolatedFailureCode.resourceLimit }
        self.engine = engine
        self.job = job
        self.isCancelled = isCancelled
    }

    deinit { linux_ocr_release(job) }

    func open(_ picture: DocumentSurface) -> DocumentSurface { picture }

    func read(_ kinds: [DocumentRecognition.Kind], in surface: DocumentSurface) throws {
        guard kinds.contains(.text) else { return }
        progress?(0)
        let image = try RecognitionPixels(surface, isCancelled: isCancelled)
        defer { linux_ocr_clear(engine) }
        guard !isCancelled(), linux_ocr_read(engine, job, image.gray, image.gray.count, Int32(image.width), Int32(image.height)) else {
            throw isCancelled() ? IsolatedFailureCode.cancelled : IsolatedFailureCode.internalError
        }
        var lines: [Reading] = []
        var remaining = DocumentLimits.maximumTextUnits
        var line = LinuxOCRLine()
        while linux_ocr_next(engine, &line) {
            guard !isCancelled() else { throw IsolatedFailureCode.cancelled }
            guard let raw = line.text, let value = String(validatingCString: raw) else { throw IsolatedFailureCode.internalError }
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            remaining -= text.utf16.count
            guard remaining >= 0, lines.count < DocumentLimits.maximumObservations else { throw IsolatedFailureCode.resourceLimit }
            let box = try image.box(for: line)
            lines.append((text, line.confidence / 100, CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY),
                          CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), box))
        }
        texts = lines
        progress?(1)
    }
}

struct RecognitionPixels {
    let width: Int
    let height: Int
    let gray: [UInt8]

    init(_ surface: DocumentSurface, isCancelled: () -> Bool) throws {
        let maximum = Int(LinuxOCRMaximumSide)
        let step = (max(surface.width, surface.height) + maximum - 1) / maximum
        width = (surface.width + step - 1) / step
        height = (surface.height + step - 1) / step
        let source = surface.pixels
        let red = surface.pixelFormat == DocumentSurface.rgbaFormat ? 0 : 2
        var bytes = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            guard !isCancelled() else { throw IsolatedFailureCode.cancelled }
            let row = source.startIndex + y * step * surface.bytesPerRow
            for x in 0 ..< width {
                let offset = row + x * step * 4
                let r = Int(source[offset + red]), g = Int(source[offset + 1]), b = Int(source[offset + 2 - red])
                let luminance = (77 * r + 150 * g + 29 * b + 128) >> 8
                bytes[y * width + x] = UInt8(clamping: luminance + 255 - Int(source[offset + 3]))
            }
        }
        gray = bytes
    }

    func box(for line: LinuxOCRLine) throws -> CGRect {
        guard line.left >= 0, line.top >= 0, line.right > line.left, line.bottom > line.top,
              line.right <= width, line.bottom <= height else { throw IsolatedFailureCode.internalError }
        return CGRect(x: CGFloat(line.left) / CGFloat(width), y: 1 - CGFloat(line.bottom) / CGFloat(height),
                      width: CGFloat(line.right - line.left) / CGFloat(width), height: CGFloat(line.bottom - line.top) / CGFloat(height))
    }
}
#endif

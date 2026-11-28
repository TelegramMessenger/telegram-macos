import Foundation
import Vision

@available(macOS 10.15, *)
final class DocumentRecognitionRuntime {
    typealias Requests = (text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest)
    private var cached: Requests?

    func withRequests<T>(progress: ((Double) -> Void)?, body: (Requests) throws -> T) rethrows -> T {
        let requests = cached ?? DocumentParser.recognitionRequests(progress: nil)
        cached = nil
        if let progress { requests.text.progressHandler = { _, fraction, _ in progress(fraction) } }
        defer { requests.text.setValue(nil, forKey: "progressHandler") }
        let result = try body(requests)
        cached = requests
        return result
    }

    func reset() { cached = nil }
}

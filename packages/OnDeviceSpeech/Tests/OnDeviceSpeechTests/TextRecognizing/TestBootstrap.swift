import DocumentServer
import DocumentXPC
@testable import OnDeviceSpeech

enum RecognitionServiceBootstrap {
    static let installed: Void = {
        let documents = DocumentService.headless(), recognition = DocumentService.headless(.documentRecognition)
        TextRecognizing.documentClient = DocumentClient(recognition: { recognition }) { documents }
    }()
}

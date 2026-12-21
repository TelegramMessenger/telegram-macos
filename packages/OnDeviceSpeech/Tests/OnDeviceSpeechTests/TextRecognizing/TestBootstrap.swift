import Foundation
import DocumentXPC
import DocumentServer
@testable import OnDeviceSpeech

enum RecognitionServiceBootstrap {
    static let service = DocumentService(requiresSandbox: false)
    static let listener: NSXPCListener = {
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        return listener
    }()
    static let installed: Void = {
        TextRecognizing.documentClient = DocumentClient {
            NSXPCConnection(listenerEndpoint: listener.endpoint)
        }
    }()
}

import AVFoundation

final class MacCaptureSamples: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let received: (CMSampleBuffer, AVCaptureConnection) -> Void

    init(_ received: @escaping (CMSampleBuffer, AVCaptureConnection) -> Void) { self.received = received }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        received(sampleBuffer, connection)
    }
}

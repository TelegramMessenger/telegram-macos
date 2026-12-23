import AVFoundation

public final class MacCaptureSamples: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let received: (CMSampleBuffer, AVCaptureConnection) -> Void

    public init(_ received: @escaping (CMSampleBuffer, AVCaptureConnection) -> Void) { self.received = received }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        received(sampleBuffer, connection)
    }
}

import AVFoundation
import PlatformServices

final class MacMicrophone: NSObject, PlatformMicrophone, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let format: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ]

    let sampleRate = 48000
    private let session = AVCaptureSession()
    private let queue: DispatchQueue
    private var receive: (([UInt8]) -> Void)?

    init?(device: AVCaptureDevice, queue: DispatchQueue, receive: @escaping ([UInt8]) -> Void) {
        (self.queue, self.receive) = (queue, receive)
        super.init()
        let output = AVCaptureAudioDataOutput()
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(output) else { return nil }
        session.addInput(input)
        session.addOutput(output)
        output.audioSettings = Self.format
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "microphone", qos: .userInitiated))
        session.startRunning()
        guard session.isRunning else { return nil }
    }

    func stop() {
        receive = nil
        session.stopRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let bytes = Self.bytes(of: sampleBuffer)
        queue.async { [weak self] in self?.receive?(bytes) }
    }

    static func bytes(of sampleBuffer: CMSampleBuffer) -> [UInt8] {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return [] }
        var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
        return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: &bytes) == noErr ? bytes : []
    }
}

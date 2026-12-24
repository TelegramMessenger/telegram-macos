import AVFoundation
import CoreMedia
import Foundation
import PlatformServices

private final class MacAudioPCMBuffer: PlatformAudioBuffer {
    let buffer: AVAudioPCMBuffer
    let endTime: Double
    var frameCount: Int64 { Int64(buffer.frameLength) }
    var sampleRate: Double { buffer.format.sampleRate }
    init(_ buffer: AVAudioPCMBuffer, endTime: Double) { (self.buffer, self.endTime) = (buffer, endTime) }
}

final class MacAACEncoder: PlatformAACEncoder {
    private let outputSampleRate: Int
    private let outputChannels: Int
    private let bitRate: Int
    private var converter: AVAudioConverter?
    private var aacFormat: AVAudioFormat?
    private var inputQueue: [AVAudioPCMBuffer] = []
    private(set) var primingFrames: Int64 = 2112

    init?(configuration: PlatformAACEncoderConfiguration) {
        guard configuration.outputSampleRate > 0, configuration.outputChannels > 0, configuration.bitRate > 0 else { return nil }
        self.outputSampleRate = configuration.outputSampleRate
        self.outputChannels = configuration.outputChannels
        self.bitRate = configuration.bitRate
    }

    func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return nil }
        let sample = sampleBuffer as! CMSampleBuffer
        guard let formatDescription = CMSampleBufferGetFormatDescription(sample),
              CMFormatDescriptionGetMediaType(formatDescription) == kCMMediaType_Audio else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: formatDescription)
        let frameCount = CMSampleBufferGetNumSamples(sample)
        guard frameCount > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frameCount), into: buffer.mutableAudioBufferList)
        guard status == noErr else { return nil }
        return MacAudioPCMBuffer(buffer, endTime: (CMSampleBufferGetPresentationTimeStamp(sample) + CMSampleBufferGetDuration(sample)).seconds)
    }

    func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
        guard let pcmBuffer = (buffer as? MacAudioPCMBuffer)?.buffer else { return nil }
        if self.converter == nil, !self.makeConverter(inputFormat: pcmBuffer.format) { return nil }
        self.inputQueue.append(pcmBuffer)
        return self.drain(final: false)
    }

    func finish() -> [Data]? {
        guard self.converter != nil else { return [] }
        return self.drain(final: true)
    }

    private func makeConverter(inputFormat: AVAudioFormat) -> Bool {
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(self.outputSampleRate), mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(self.outputChannels), mBitsPerChannel: 0, mReserved: 0
        )
        guard let aacFormat = AVAudioFormat(streamDescription: &description),
              let converter = AVAudioConverter(from: inputFormat, to: aacFormat) else { return false }
        converter.bitRate = self.bitRate
        let leadingFrames = Int64(converter.primeInfo.leadingFrames)
        self.primingFrames = leadingFrames > 0 ? leadingFrames : 2112
        self.converter = converter
        self.aacFormat = aacFormat
        return true
    }

    private func drain(final: Bool) -> [Data]? {
        guard let converter = self.converter, let aacFormat = self.aacFormat else { return nil }
        let maximumPacketSize = max(converter.maximumOutputPacketSize, 2048)
        var packets: [Data] = []
        while true {
            let output = AVAudioCompressedBuffer(format: aacFormat, packetCapacity: 32, maximumPacketSize: maximumPacketSize)
            var error: NSError?
            let result = converter.convert(to: output, error: &error, withInputFrom: { _, inputStatus in
                if !self.inputQueue.isEmpty {
                    inputStatus.pointee = .haveData
                    return self.inputQueue.removeFirst()
                }
                inputStatus.pointee = final ? .endOfStream : .noDataNow
                return nil
            })
            if output.packetCount > 0, let descriptions = output.packetDescriptions {
                for index in 0 ..< Int(output.packetCount) {
                    let description = descriptions[index]
                    packets.append(Data(bytes: output.data.advanced(by: Int(description.mStartOffset)), count: Int(description.mDataByteSize)))
                }
            }
            switch result {
            case .haveData:
                if output.packetCount == 0 { return packets }
            case .inputRanDry, .endOfStream:
                return packets
            case .error:
                return nil
            @unknown default:
                return packets
            }
        }
    }
}

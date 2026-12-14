import Foundation
import AudioToolbox
import AVFoundation
import Accelerate

public final class SystemSoundEffect {
    private static var cache: [String: SystemSoundID] = [:]

    public static func play(path: String, volume: Float) -> Bool {
        let key = "\(path)#\(volume)"
        if let soundId = cache[key] {
            AudioServicesPlaySystemSound(soundId)
            return true
        }
        guard let url = prepare(path: path, volume: volume) else {
            return false
        }
        var soundId: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &soundId) == noErr else {
            return false
        }
        var isUISound: UInt32 = 0
        AudioServicesSetProperty(kAudioServicesPropertyIsUISound, UInt32(MemoryLayout<SystemSoundID>.size), &soundId, UInt32(MemoryLayout<UInt32>.size), &isUISound)
        cache[key] = soundId
        AudioServicesPlaySystemSound(soundId)
        return true
    }

    private static func prepare(path: String, volume: Float) -> URL? {
        do {
            let input = try AVAudioFile(forReading: URL(fileURLWithPath: path))
            let format = input.processingFormat
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)) else {
                return nil
            }
            try input.read(into: buffer)
            if volume != 1, let channels = buffer.floatChannelData {
                var gain = volume
                for channel in 0 ..< Int(format.channelCount) {
                    vDSP_vsmul(channels[channel], 1, &gain, channels[channel], 1, vDSP_Length(buffer.frameLength))
                }
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sound-effects", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            let output = try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            try output.write(from: buffer)
            return url
        } catch {
            return nil
        }
    }
}

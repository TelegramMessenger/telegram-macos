import Foundation
import SwiftSignalKit
import AudioFeatureExtraction
import MediaPlayerCore

extension MediaPlayerAudioFeatureTap: MediaPlayerAudioTap {
    public var tapIsActive: Bool {
        return self.isActive
    }

    public var tapActivation: Int {
        return self.activation
    }

    public func feedAudioTap(_ data: Data, sampleIndex: Int64, restart: Bool) {
        self.feed(data, sampleIndex: sampleIndex, restart: restart)
    }
}

public extension MediaPlayer {
    static var audioFeatureFrameRate: Double {
        44100.0 / Double(AudioFeatureExtractor.hop)
    }

    var audioFeatures: Signal<[AudioFeatureFrame], NoError> {
        Signal { [weak self] subscriber in
            guard let self, let tap = self.audioFeatureTap as? MediaPlayerAudioFeatureTap else { return EmptyDisposable }
            let disposable = tap.frames.startStrict(next: subscriber.putNext)
            self.primeAudioFeatures()
            return disposable
        }
    }
}

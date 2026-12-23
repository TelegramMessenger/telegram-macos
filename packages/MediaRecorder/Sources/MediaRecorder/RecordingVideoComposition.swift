import Foundation

public protocol VideoRecorderAsset: AnyObject {
    var durationSeconds: Double { get }
    var hasVideoTrack: Bool { get }
}

public protocol VideoRecorderExporter: AnyObject {
    func start(outputPath: String, trimRange: Range<Double>?, completion: @escaping (Bool) -> Void)
    func cancel()
}

func recordingVideoDuration(_ asset: (any VideoRecorderAsset)?) -> Double? {
    guard let asset else { return nil }
    let duration = asset.durationSeconds
    guard duration.isFinite, duration > 0, Int(exactly: ceil(duration)) != nil, asset.hasVideoTrack else { return nil }
    return duration
}

func recordingVideoComposition(_ segments: [URL], hooks: MediaRecorderHooks = .shared) -> (any VideoRecorderAsset)? {
    guard !segments.isEmpty else { return nil }
    var assets: [any VideoRecorderAsset] = []
    for segment in segments {
        guard let asset = hooks.makeVideoAsset?(segment), recordingVideoDuration(asset) != nil else { return nil }
        assets.append(asset)
    }
    guard let composition = hooks.makeVideoComposition?(assets), recordingVideoDuration(composition) != nil else { return nil }
    return composition
}

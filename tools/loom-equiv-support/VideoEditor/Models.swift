import Foundation

public struct EditImageDrawTouch: Equatable {}
public struct EditImageCanvasEntity: Equatable {}

struct VideoEditorSample {
    let displaySize: CGSize
    let data: EditedVideoData
    let initialData: EditedVideoData?
    let hasAudio: Bool
    let duration: Double
}

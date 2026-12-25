#if canImport(OpusBinding)
import Foundation
import OpusBinding
import VoiceRecording

final class DataItem : TGDataItem {
    private let file: VoiceFile

    init(_ file: VoiceFile) {
        self.file = file
        super.init()
    }
    override func data() -> Data! {
        return file.data
    }
    override func replaceData(_ data: Data!) -> Bool {
        guard let data else { return false }
        return file.replace(with: data)
    }
    override func appendData(_ data: Data!) {
        file.append(data ?? Data())
    }
}
#endif

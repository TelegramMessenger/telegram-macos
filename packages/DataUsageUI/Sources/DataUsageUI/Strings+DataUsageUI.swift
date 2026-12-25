import Foundation
import Localization

enum L {
    enum storageUsage {
        static var mediaVideoMessage: String { Localization.translate(key: "StorageUsage.Media.VideoMessage", hash: 0x4a1797155cf0869d) }
        static var mediaVoice: String { Localization.translate(key: "StorageUsage.Media.Voice", hash: 0x84e36909c9065a67) }
    }

    enum system {
        static var memoryWarningDataAndStorage: String { Localization.translate(key: "System.MemoryWarning.DataAndStorage", hash: 0xa560881145b385a6) }
        static func memoryWarningFreeSpace(_ p1: Int) -> String { Localization.translate(key: "System.MemoryWarning.FreeSpace", hash: 0x9d7b01e21d835cb6, [p1]) }
        static var memoryWarningHeader: String { Localization.translate(key: "System.MemoryWarning.Header", hash: 0x00d267d6a24eb224) }
        static var memoryWarningLessThen1GB: String { Localization.translate(key: "System.MemoryWarning.LessThen1GB", hash: 0x69a9c94a90f87318) }
        static var memoryWarningOK: String { Localization.translate(key: "System.MemoryWarning.OK", hash: 0xf392f203dd876151) }
        static func memoryWarningText(_ p1: String) -> String { Localization.translate(key: "System.MemoryWarning.Text", hash: 0x7172485d3f8ee411, [p1]) }
        static func memoryWarningVideoCut(_ p1: String) -> String { Localization.translate(key: "System.MemoryWarning.VideoCut", hash: 0x82a4a3b05f3f875b, [p1]) }
        static func memoryWarningVideoKept(_ p1: String) -> String { Localization.translate(key: "System.MemoryWarning.VideoKept", hash: 0x28aee1b19fcf761d, [p1]) }
        static var memoryWarningVideoLost: String { Localization.translate(key: "System.MemoryWarning.VideoLost", hash: 0x5ae7f1ade13c039a) }
        static func memoryWarningVoiceCut(_ p1: String) -> String { Localization.translate(key: "System.MemoryWarning.VoiceCut", hash: 0x3f285a5c9fb2541c, [p1]) }
        static var memoryWarningVoiceLost: String { Localization.translate(key: "System.MemoryWarning.VoiceLost", hash: 0x288834731404b351) }
    }
}

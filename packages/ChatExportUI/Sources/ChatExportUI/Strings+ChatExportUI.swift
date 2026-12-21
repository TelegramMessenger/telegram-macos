import Foundation
import Localization

enum L {
    enum chatExport {
        static var completed: String { Localization.translate(key: "ChatExport.Completed", hash: 0x91976a6fc2f16e03) }
        static var menuTitle: String { Localization.translate(key: "ChatExport.MenuTitle", hash: 0x58cf351eb677733e) }
    }

    enum copyRestricted {
        static var chat: String { Localization.translate(key: "CopyRestricted.Chat", hash: 0x2842cca075dd6a58) }
    }

    enum encryptedExport {
        static var cancelled: String { Localization.translate(key: "EncryptedExport.Cancelled", hash: 0x2a48f0a8e4a97d04) }
        static var creationFailed: String { Localization.translate(key: "EncryptedExport.CreationFailed", hash: 0x55ae8ae863f66b83) }
        static var diskFull: String { Localization.translate(key: "EncryptedExport.DiskFull", hash: 0x727c7ab4d0742faf) }
        static var folderPermissionDenied: String { Localization.translate(key: "EncryptedExport.FolderPermissionDenied", hash: 0x5db23d6899d15c66) }
        static var folderUnavailable: String { Localization.translate(key: "EncryptedExport.FolderUnavailable", hash: 0xfbc362e44e11147e) }
        static func insufficientSpace(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EncryptedExport.InsufficientSpace", hash: 0x944d08172b6be263, [p1, p2]) }
        static var lowDiskSpace: String { Localization.translate(key: "EncryptedExport.LowDiskSpace", hash: 0x24ad5e3417524cc9) }
        static var passwordCreationFailed: String { Localization.translate(key: "EncryptedExport.PasswordCreationFailed", hash: 0x1a9c392fb365a19a) }
        static var preparationDiskFull: String { Localization.translate(key: "EncryptedExport.PreparationDiskFull", hash: 0xbc56833055a9a894) }
        static var privateFolderFailed: String { Localization.translate(key: "EncryptedExport.PrivateFolderFailed", hash: 0x5ce9f5ae5af56f61) }
        static var readFailed: String { Localization.translate(key: "EncryptedExport.ReadFailed", hash: 0xc167cbc42ec14efc) }
    }

    enum exportData {
        static var delayHours: String { Localization.translate(key: "ExportData.DelayHours", hash: 0x453b1f9e61eb6d73) }
        static var delayLessThanHour: String { Localization.translate(key: "ExportData.DelayLessThanHour", hash: 0xe5834b198ded7961) }
        static var delayText: String { Localization.translate(key: "ExportData.DelayText", hash: 0xd3936d8dd7037b0f) }
    }
}

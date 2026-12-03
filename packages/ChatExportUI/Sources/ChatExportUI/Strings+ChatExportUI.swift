import Foundation
import Localization

enum L {
    enum chatExport {
        static var cancel: String { Localization.translate(key: "ChatExport.Cancel", hash: 0xfcda50b4f44cc7e1) }
        static var choosePath: String { Localization.translate(key: "ChatExport.ChoosePath", hash: 0x76e2d53daa6fb970) }
        static var completed: String { Localization.translate(key: "ChatExport.Completed", hash: 0x91976a6fc2f16e03) }
        static var controllerChooseDate: String { Localization.translate(key: "ChatExport.Controller.ChooseDate", hash: 0x20910a4da1419922) }
        static var controllerDateRange: String { Localization.translate(key: "ChatExport.Controller.DateRange", hash: 0x32b643eac482c9ad) }
        static var controllerRangeFrom: String { Localization.translate(key: "ChatExport.Controller.RangeFrom", hash: 0xe6d75aa89af9f481) }
        static var controllerRangeOldest: String { Localization.translate(key: "ChatExport.Controller.RangeOldest", hash: 0x98c0bbbc42f10aff) }
        static var controllerRangePresent: String { Localization.translate(key: "ChatExport.Controller.RangePresent", hash: 0x102477d4295385fa) }
        static var controllerRangeTo: String { Localization.translate(key: "ChatExport.Controller.RangeTo", hash: 0xa44e715a3b4d6e4f) }
        static var downloading: String { Localization.translate(key: "ChatExport.Downloading", hash: 0x876a5580bbae7770) }
        static var downloadingFiles: String { Localization.translate(key: "ChatExport.DownloadingFiles", hash: 0x6c2c5f8d482700eb) }
        static var export: String { Localization.translate(key: "ChatExport.Export", hash: 0x02c4258c7f67ea90) }
        static var exportingTitle: String { Localization.translate(key: "ChatExport.ExportingTitle", hash: 0xa97f1a0961e64463) }
        static var failed: String { Localization.translate(key: "ChatExport.Failed", hash: 0x081b71c4a55b4b89) }
        static var files: String { Localization.translate(key: "ChatExport.Files", hash: 0x1e23a23fefbf5417) }
        static var folder: String { Localization.translate(key: "ChatExport.Folder", hash: 0x5a9b17e135adcb11) }
        static var gifs: String { Localization.translate(key: "ChatExport.Gifs", hash: 0x1b48fdf609c19e7d) }
        static var mediaHeader: String { Localization.translate(key: "ChatExport.MediaHeader", hash: 0xb5d5b796f472a3b0) }
        static var mediaSection: String { Localization.translate(key: "ChatExport.MediaSection", hash: 0x44b0ab236fe29a69) }
        static var menuTitle: String { Localization.translate(key: "ChatExport.MenuTitle", hash: 0x58cf351eb677733e) }
        static var messagesProgress: String { Localization.translate(key: "ChatExport.MessagesProgress", hash: 0x6ba5f475ed9bf748) }
        static var messagesProgressNoTotal: String { Localization.translate(key: "ChatExport.MessagesProgressNoTotal", hash: 0xe400becbd0def9ea) }
        static var pathHeader: String { Localization.translate(key: "ChatExport.PathHeader", hash: 0xe79194ba4f3ff982) }
        static var photos: String { Localization.translate(key: "ChatExport.Photos", hash: 0x45d67df9c8a6cce1) }
        static var preparing: String { Localization.translate(key: "ChatExport.Preparing", hash: 0xb07f9ccf91b24082) }
        static var sizeLimit: String { Localization.translate(key: "ChatExport.SizeLimit", hash: 0x9e16275f378ef6fe) }
        static var sizeLimitHeader: String { Localization.translate(key: "ChatExport.SizeLimitHeader", hash: 0x067355b1dfeea67f) }
        static var sizeLimitInfo: String { Localization.translate(key: "ChatExport.SizeLimitInfo", hash: 0x97c2547536fc97f4) }
        static var sizeLimitInfoUnlimited: String { Localization.translate(key: "ChatExport.SizeLimitInfoUnlimited", hash: 0xaed3302a967181ac) }
        static var stickers: String { Localization.translate(key: "ChatExport.Stickers", hash: 0xcdb6f466014220ff) }
        static var title: String { Localization.translate(key: "ChatExport.Title", hash: 0x3422bcfd0a4589aa) }
        static var unlimited: String { Localization.translate(key: "ChatExport.Unlimited", hash: 0x5e51472181b6a42c) }
        static var videoFiles: String { Localization.translate(key: "ChatExport.VideoFiles", hash: 0x994379287547463a) }
        static var videoMessages: String { Localization.translate(key: "ChatExport.VideoMessages", hash: 0xd80b7a2d56e11b13) }
        static var voiceMessages: String { Localization.translate(key: "ChatExport.VoiceMessages", hash: 0x874cfd4be5a44acb) }
        static var waitingMedia: String { Localization.translate(key: "ChatExport.WaitingMedia", hash: 0x313bcbbe87497cfb) }
    }

    enum context {
        static var showInFinder: String { Localization.translate(key: "Context.ShowInFinder", hash: 0xf8f2476b0ac9f9f4) }
    }

    enum copyRestricted {
        static var chat: String { Localization.translate(key: "CopyRestricted.Chat", hash: 0x2842cca075dd6a58) }
    }

    enum encryptedExport {
        static func browserInstructions(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EncryptedExport.BrowserInstructions", hash: 0x45da93481144786b, [p1, p2]) }
        static var cancelled: String { Localization.translate(key: "EncryptedExport.Cancelled", hash: 0x2a48f0a8e4a97d04) }
        static var closeAnyway: String { Localization.translate(key: "EncryptedExport.CloseAnyway", hash: 0xabe5aadd6fd5526e) }
        static var copyPassword: String { Localization.translate(key: "EncryptedExport.CopyPassword", hash: 0x1b5e344f1a8e72b0) }
        static var creationFailed: String { Localization.translate(key: "EncryptedExport.CreationFailed", hash: 0x55ae8ae863f66b83) }
        static var diskFull: String { Localization.translate(key: "EncryptedExport.DiskFull", hash: 0x727c7ab4d0742faf) }
        static var done: String { Localization.translate(key: "EncryptedExport.Done", hash: 0xed3c67d740de7e5b) }
        static var encryptExport: String { Localization.translate(key: "EncryptedExport.EncryptExport", hash: 0x848231eae2f7c878) }
        static var encryptedDescription: String { Localization.translate(key: "EncryptedExport.EncryptedDescription", hash: 0xdd22eda3b2aef650) }
        static func encrypting(_ p1: String) -> String { Localization.translate(key: "EncryptedExport.Encrypting", hash: 0x62503441e03842c5, [p1]) }
        static var exportPassword: String { Localization.translate(key: "EncryptedExport.ExportPassword", hash: 0x14b3de01e5d4dfe8) }
        static var exportReady: String { Localization.translate(key: "EncryptedExport.ExportReady", hash: 0x556e4ea3c00b148b) }
        static var folderPermissionDenied: String { Localization.translate(key: "EncryptedExport.FolderPermissionDenied", hash: 0x5db23d6899d15c66) }
        static var folderUnavailable: String { Localization.translate(key: "EncryptedExport.FolderUnavailable", hash: 0xfbc362e44e11147e) }
        static func insufficientSpace(_ p1: String, _ p2: String) -> String { Localization.translate(key: "EncryptedExport.InsufficientSpace", hash: 0x944d08172b6be263, [p1, p2]) }
        static var lowDiskSpace: String { Localization.translate(key: "EncryptedExport.LowDiskSpace", hash: 0x24ad5e3417524cc9) }
        static var openInBrowser: String { Localization.translate(key: "EncryptedExport.OpenInBrowser", hash: 0x73800d150f4e07c6) }
        static var passwordCopiedAdvice: String { Localization.translate(key: "EncryptedExport.PasswordCopiedAdvice", hash: 0x4111c8601e5c01ec) }
        static var passwordCopiedToClipboard: String { Localization.translate(key: "EncryptedExport.PasswordCopiedToClipboard", hash: 0x4dc4758602b9c094) }
        static var passwordCreationFailed: String { Localization.translate(key: "EncryptedExport.PasswordCreationFailed", hash: 0x1a9c392fb365a19a) }
        static var passwordForThisExport: String { Localization.translate(key: "EncryptedExport.PasswordForThisExport", hash: 0x1db289bbd1ac7fe2) }
        static var preparationDiskFull: String { Localization.translate(key: "EncryptedExport.PreparationDiskFull", hash: 0xbc56833055a9a894) }
        static var privateFolderFailed: String { Localization.translate(key: "EncryptedExport.PrivateFolderFailed", hash: 0x5ce9f5ae5af56f61) }
        static var readFailed: String { Localization.translate(key: "EncryptedExport.ReadFailed", hash: 0xc167cbc42ec14efc) }
        static var regularDescription: String { Localization.translate(key: "EncryptedExport.RegularDescription", hash: 0xf5de33cffb113f76) }
        static var savePasswordAdvice: String { Localization.translate(key: "EncryptedExport.SavePasswordAdvice", hash: 0x5b44496f90a2e3f1) }
        static var savePasswordReminder: String { Localization.translate(key: "EncryptedExport.SavePasswordReminder", hash: 0x59cf7b6fc894ce69) }
        static var saveThePassword: String { Localization.translate(key: "EncryptedExport.SaveThePassword", hash: 0x3f90471d7c0ee6da) }
        static var showInFinder: String { Localization.translate(key: "EncryptedExport.ShowInFinder", hash: 0x5413f281cd2d2bc8) }
        static var uncopiedPasswordWarning: String { Localization.translate(key: "EncryptedExport.UncopiedPasswordWarning", hash: 0x4497b1512d0d019e) }
    }

    enum exportData {
        static var accountHeader: String { Localization.translate(key: "ExportData.AccountHeader", hash: 0x0b1624cad55811fe) }
        static var botChats: String { Localization.translate(key: "ExportData.BotChats", hash: 0xad3c4a34e112ff85) }
        static var chatsHeader: String { Localization.translate(key: "ExportData.ChatsHeader", hash: 0xee087560290c711c) }
        static var chatsProgress: String { Localization.translate(key: "ExportData.ChatsProgress", hash: 0xfcd9ceada4706a18) }
        static var chatsSection: String { Localization.translate(key: "ExportData.ChatsSection", hash: 0x89a97c43dfa7ee3b) }
        static var contacts: String { Localization.translate(key: "ExportData.Contacts", hash: 0xd57b0cb3e81b4718) }
        static var contactsAbout: String { Localization.translate(key: "ExportData.ContactsAbout", hash: 0xb2acd93813190712) }
        static var delayHours: String { Localization.translate(key: "ExportData.DelayHours", hash: 0x453b1f9e61eb6d73) }
        static var delayLessThanHour: String { Localization.translate(key: "ExportData.DelayLessThanHour", hash: 0xe5834b198ded7961) }
        static var delayText: String { Localization.translate(key: "ExportData.DelayText", hash: 0xd3936d8dd7037b0f) }
        static var exportingTitle: String { Localization.translate(key: "ExportData.ExportingTitle", hash: 0xc8aa8325c381d5ed) }
        static var format: String { Localization.translate(key: "ExportData.Format", hash: 0x53524f02c762d2ea) }
        static var formatBoth: String { Localization.translate(key: "ExportData.FormatBoth", hash: 0x1c7b82ded8097528) }
        static var formatHeader: String { Localization.translate(key: "ExportData.FormatHeader", hash: 0x681992453581f0a3) }
        static var formatHtml: String { Localization.translate(key: "ExportData.FormatHtml", hash: 0xb4b97e0599423d87) }
        static var formatJson: String { Localization.translate(key: "ExportData.FormatJson", hash: 0x75369c7892c5ba68) }
        static var menuRow: String { Localization.translate(key: "ExportData.MenuRow", hash: 0xeb76c175b29eb3d4) }
        static var menuRowInfo: String { Localization.translate(key: "ExportData.MenuRowInfo", hash: 0x789862d935fefe5c) }
        static var other: String { Localization.translate(key: "ExportData.Other", hash: 0x851726d91e0b03f5) }
        static var otherAbout: String { Localization.translate(key: "ExportData.OtherAbout", hash: 0x40800755e7010fa4) }
        static var otherHeader: String { Localization.translate(key: "ExportData.OtherHeader", hash: 0xaf12fdac1294389f) }
        static var overallHeader: String { Localization.translate(key: "ExportData.OverallHeader", hash: 0xa3169421db0918f5) }
        static var personalChats: String { Localization.translate(key: "ExportData.PersonalChats", hash: 0xbbcf28d145a111e4) }
        static var personalInfo: String { Localization.translate(key: "ExportData.PersonalInfo", hash: 0x7feb40325d441ed8) }
        static var personalInfoAbout: String { Localization.translate(key: "ExportData.PersonalInfoAbout", hash: 0x26b37d5b5c4c9f12) }
        static var preparing: String { Localization.translate(key: "ExportData.Preparing", hash: 0xf33caab349d13e20) }
        static var privateChannels: String { Localization.translate(key: "ExportData.PrivateChannels", hash: 0xa5d0148ddabd3911) }
        static var privateGroups: String { Localization.translate(key: "ExportData.PrivateGroups", hash: 0x358b5001ae5d33c9) }
        static var publicChannels: String { Localization.translate(key: "ExportData.PublicChannels", hash: 0x3204c5e710c1b9d4) }
        static var publicGroups: String { Localization.translate(key: "ExportData.PublicGroups", hash: 0x03d131620c5ef9a1) }
        static var sessions: String { Localization.translate(key: "ExportData.Sessions", hash: 0x696088a9b86a5f7b) }
        static var sessionsAbout: String { Localization.translate(key: "ExportData.SessionsAbout", hash: 0x2e0a4eb667e6e218) }
        static var stories: String { Localization.translate(key: "ExportData.Stories", hash: 0x6d44d16e8bc75d85) }
        static var storiesAbout: String { Localization.translate(key: "ExportData.StoriesAbout", hash: 0x39aa60c474169a72) }
        static var takeoutFailed: String { Localization.translate(key: "ExportData.TakeoutFailed", hash: 0x2ada867d86ec9877) }
        static var title: String { Localization.translate(key: "ExportData.Title", hash: 0xc986fcfae061c729) }
    }
}

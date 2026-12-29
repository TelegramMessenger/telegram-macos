import Foundation
import Strings
import OnDeviceSpeech
import SwiftSignalKit
import TelegramTheme
import TelegramCore

open class MediaSenderContainer : ValueEquatable {
    public let path:String
    public let caption:String
    public let isFile:Bool
    public let isOneTime: Bool
    public let fileName: String?
    private let fileOwner: AnyObject?
    public var enqueuing: (Signal<[EngineMessage.Id?], NoError>) -> Signal<[EngineMessage.Id?], NoError> = { $0 }
    public init(path:String, caption:String = "", isFile:Bool = false, isOneTime: Bool = false, fileName: String? = nil, fileOwner: AnyObject? = nil) {
        self.path = path
        self.caption = caption
        self.isFile = isFile
        self.isOneTime = isOneTime
        self.fileName = fileName
        self.fileOwner = fileOwner
    }
    
    open var sendingRight: TelegramChatBannedRightsFlags {
        let rights = possibleSendingRights(forFile: path)
        return isFile ? rights[rights.count - 1] : rights[0]
    }

    public func isValueEqual(to rhs: MediaSenderContainer) -> Bool {
        return path == rhs.path && caption == rhs.caption && isFile == rhs.isFile && isOneTime == rhs.isOneTime && fileName == rhs.fileName
    }
}

public func resolvedMIMEType(for container: MediaSenderContainer) -> String {
    let mimeType = MIMEType(container.path)
    if container.isFile && mimeType == "application/x-tgsticker" {
        return "application/binary"
    }
    return mimeType
}

public func possibleSendingRights(forFile path: String) -> [TelegramChatBannedRightsFlags] {
    let mimeType = MIMEType((path as NSString).pathExtension, isExt: true)
    if mimeType.hasPrefix("audio/") { return [.banSendMusic] }
    if mimeType == "application/x-tgsticker" { return [.banSendStickers, .banSendFiles] }
    if mimeType == "image/gif" { return [.banSendGifs, .banSendFiles] }
    if mimeType.hasPrefix("image/") { return [.banSendPhotos, .banSendFiles] }
    if mimeType.hasPrefix("video/") { return [.banSendVideos, .banSendGifs, .banSendFiles] }
    return [.banSendFiles]
}

open class ArchiverSenderContainer : MediaSenderContainer {
    public let files: [URL]
    public init(path:String, caption:String = "", isFile:Bool = true, files: [URL] = []) {
        self.files = files
        super.init(path: path, caption: caption, isFile: isFile, isOneTime: false)
    }
}


open class VoiceSenderContainer : MediaSenderContainer {
    public let data:RecordedAudioData
    public let id:Int64?
    public init(data:RecordedAudioData, id: Int64?, isOneTime: Bool, fileOwner: AnyObject? = nil) {
        self.data = data
        self.id = id
        super.init(path: data.path, isOneTime: isOneTime, fileOwner: fileOwner)
    }

    open override var sendingRight: TelegramChatBannedRightsFlags { return .banSendVoice }
}

open class VideoMessageSenderContainer : MediaSenderContainer {
    public let duration:Int
    public let size: CGSize
    public let id:Int64?
    public let shape: TelegramMediaVideoDisplayMetadata.Shape
    public init(path:String, duration: Int, size: CGSize, id: Int64?, isOneTime: Bool, shape: TelegramMediaVideoDisplayMetadata.Shape = .circle, fileOwner: AnyObject? = nil) {
        self.shape = shape
        self.duration = duration
        self.size = size
        self.id = id
        super.init(path: path, caption: "", isFile: false, isOneTime: isOneTime, fileOwner: fileOwner)
    }

    open override var sendingRight: TelegramChatBannedRightsFlags { return .banSendInstantVideos }
}
import Foundation
import LoomApp
import LoomTelegram

public struct PreviewSenderFacts: Encodable {
    public var kind = "", width: CGFloat = 0, pixelWidth: Int32?, pixelHeight: Int32?, maxHeight: CGFloat?
    public var interactive = false, probablySticker = false, sticker = false, image = false, video = false, videoFile = false, voice = false, music = false
    public var fileName: String?, documentBytes: Int64?, preview: String?, deletable = false

    public init() {}
}

public struct PreviewSenderRow: Encodable {
    public let id: String, key: String, height: CGFloat?, album: Bool, canHaveCaption: Bool, attachment: PreviewSenderFacts?, photoSide: Int32?

    public init(_ key: String, albumHeight: CGFloat, photoSide: Int32) {
        (id, self.key, height, album, canHaveCaption, attachment, self.photoSide) = (key, key, albumHeight, true, false, nil, photoSide)
    }

    public init(_ key: String, _ facts: PreviewSenderFacts?, canHaveCaption: Bool) {
        (id, self.key, height, album, self.canHaveCaption, attachment, photoSide) = (key, key, nil, false, canHaveCaption, facts, nil)
    }
}

public struct PreviewSenderSnapshot: Encodable {
    public struct Spoiler: Encodable {
        let id: String, spoiler: Bool

        public init(id: String, isHidden: Bool) { (self.id, spoiler) = (id, isHidden) }
    }

    public var ready = false, isAppFile = false, acceptsMoreMedia = false
    private var mode = "file", isCollage = false, captionAbove = false, payAmount: Int64?
    public var canMedia = false, mediaOnlyOptions = false, urlsCanCollage = false, spoilerAttachments: [Spoiler] = []
    public var totalCount = 0, mediaCount = 0, firstCanHaveCaption = false, firstIsVideo = false, firstHasVideoCover = false, firstIsImage = false
    public var chatComposer = false, hasPeer = false, isSecretChat = false, isChannel = false, isUserPeer = false, paidMediaAllowed = false
    public var isPreparing = false, canCancelRender = false, pendingRenderSend = false
    public var captionLength = 0, hasChanges = false, composerHeight = 40.0, hasEmojiPicker = false
    public var paidCommentParts = 1
    public var peerTitle = "", paidMessageStarsPerItem = 0, effectOrigin = false, effectId = "", sendMode = "normal"
    public var effectStickerKey = ""
    public var slowModeLocked = false, slowModeActive = false, isNormalState = false, isSelfChat = false, canScheduleWhenOnline = false, historyOrThread = false
    public var rows: [PreviewSenderRow] = [], empty = false

    public init(_ state: PreviewSenderSendingState) {
        (mode, isCollage, captionAbove, payAmount) = (state.mode.rawValue, state.isCollage, state.captionAbove, state.payAmount)
    }

    public var value: Value { (try? LoomValueEncoder.encode(self)) ?? .null }
}

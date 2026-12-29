import Foundation

package struct ExportFailure: Equatable {
    package enum Kind: String {
        case password, copyRestricted, unverified, folder, chats, history, pagination, files
        case stagingDiskFull, stagingFolder, stagingRead
        case insufficientSpace, lowDiskSpace, cancelled, diskFull, permissionDenied, folderUnavailable, creation
    }

    package let kind: Kind
    package let detail: String?
    package let required: Int64?
    package let available: Int64?

    package init(_ kind: Kind, detail: String? = nil, required: Int64? = nil, available: Int64? = nil) {
        self.kind = kind
        self.detail = detail
        self.required = required
        self.available = available
    }
}

package struct ExportMediaProgress: Equatable {
    package var name: String
    package var progress: Float
}

package struct ExportFailedChat: Equatable {
    package let peerId: Int64
    package let reason: ExportFailure

    package init(peerId: Int64, reason: ExportFailure) { (self.peerId, self.reason) = (peerId, reason) }
}

package struct ExportFailures {
    package private(set) var chats: [ExportFailedChat] = []
    package private(set) var fatal: ExportFailure?

    package init() {}

    package mutating func add(_ reason: ExportFailure, peerId: Int64) {
        if reason.kind == .files || reason.kind == .folder {
            fatal = fatal ?? reason
        } else {
            chats.append(ExportFailedChat(peerId: peerId, reason: reason))
        }
    }

    package func result(_ url: URL, writeError: Error?) -> ExportUpdate {
        if let failure = writeError.map({ ExportFailure(.files, detail: $0.localizedDescription) }) ?? fatal { return .failed(failure) }
        return .completed(url, failedChats: chats, encrypted: false)
    }
}

package struct ExportProgress: Equatable {
    package enum Stage: String {
        case personalInfo, contacts, stories, sessions, other, chats
    }

    package var stage: Stage?
    package var chatIndex: Int
    package var chatCount: Int
    package var peerId: Int64?
    package var processed: Int
    package var total: Int
    package var media: ExportMediaProgress?
    package var failedChats: [ExportFailedChat]

    package init(stage: Stage? = nil, chatIndex: Int = 0, chatCount: Int = 0, peerId: Int64? = nil, processed: Int = 0, total: Int = 0, media: ExportMediaProgress? = nil, failedChats: [ExportFailedChat] = []) {
        (self.stage, self.chatIndex, self.chatCount, self.peerId) = (stage, chatIndex, chatCount, peerId)
        (self.processed, self.total, self.media, self.failedChats) = (processed, total, media, failedChats)
    }
}

package enum ExportUpdate: Equatable {
    case progress(ExportProgress)
    case encrypting(Float)
    case completed(URL, failedChats: [ExportFailedChat] = [], encrypted: Bool)
    case failed(ExportFailure)
}

package enum ExportEffect: Equatable {
    case finish(success: Bool)
    case showPassword(URL)
    case hideBanner
    case reveal(URL)
    case reportCompleted
    case reportFailure(ExportFailure)
}

package struct ExportState {
    package enum Kind: Equatable {
        case chat(title: String)
        case account
    }

    package let kind: Kind
    package let downloadsMedia: Bool
    package private(set) var update: ExportUpdate?
    package private(set) var isFinished = false

    package init(kind: Kind, downloadsMedia: Bool) {
        self.kind = kind
        self.downloadsMedia = downloadsMedia
    }

    package var result: URL? {
        if case let .completed(url, _, _)? = update {
            return url
        }
        return nil
    }

    package mutating func apply(_ update: ExportUpdate) -> [ExportEffect] {
        guard !isFinished else {
            return []
        }
        self.update = update
        switch update {
        case .progress, .encrypting:
            return []
        case let .completed(url, failedChats, encrypted):
            isFinished = true
            let password: [ExportEffect] = encrypted ? [.showPassword(url)] : []
            guard failedChats.isEmpty else {
                return password + [.finish(success: false)]
            }
            return password + [.finish(success: true), .hideBanner] + (encrypted ? [] : [.reveal(url), .reportCompleted])
        case let .failed(failure):
            isFinished = true
            return kind == .account ? [.finish(success: false)] : [.reportFailure(failure), .finish(success: false), .hideBanner]
        }
    }

    package mutating func cancel() -> [ExportEffect] {
        guard isFinished else {
            isFinished = true
            return [.finish(success: false), .hideBanner]
        }
        guard kind == .account else {
            return []
        }
        switch update {
        case .completed?, .failed?: return [.hideBanner]
        default: return []
        }
    }
}

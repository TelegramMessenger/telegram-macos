import Foundation

struct ExportFailure: Equatable {
    enum Kind: String {
        case password, copyRestricted, unverified, folder, history, pagination, files
        case stagingDiskFull, stagingFolder, stagingRead
        case insufficientSpace, lowDiskSpace, cancelled, diskFull, permissionDenied, folderUnavailable, creation
    }

    let kind: Kind
    let detail: String?
    let required: Int64?
    let available: Int64?

    init(_ kind: Kind, detail: String? = nil, required: Int64? = nil, available: Int64? = nil) {
        self.kind = kind
        self.detail = detail
        self.required = required
        self.available = available
    }
}

struct ExportMediaProgress: Equatable {
    var name: String
    var progress: Float
}

struct ExportFailedChat: Equatable {
    let peerId: Int64
    let reason: ExportFailure
}

struct ExportProgress: Equatable {
    enum Stage: String {
        case personalInfo, contacts, stories, sessions, other, chats
    }

    var stage: Stage?
    var chatIndex = 0
    var chatCount = 0
    var peerId: Int64?
    var processed = 0
    var total = 0
    var media: ExportMediaProgress?
    var failedChats: [ExportFailedChat] = []
}

enum ExportUpdate: Equatable {
    case progress(ExportProgress)
    case encrypting(Float)
    case completed(URL, failedChats: [ExportFailedChat] = [], encrypted: Bool)
    case failed(ExportFailure)
}

enum ExportEffect: Equatable {
    case finish(success: Bool)
    case showPassword(URL)
    case hideBanner
    case reveal(URL)
    case reportCompleted
    case reportFailure(ExportFailure)
}

struct ExportState {
    enum Kind: Equatable {
        case chat(title: String)
        case account
    }

    let kind: Kind
    let downloadsMedia: Bool
    private(set) var update: ExportUpdate?
    private(set) var isFinished = false

    init(kind: Kind, downloadsMedia: Bool) {
        self.kind = kind
        self.downloadsMedia = downloadsMedia
    }

    var result: URL? {
        if case let .completed(url, _, _)? = update {
            return url
        }
        return nil
    }

    mutating func apply(_ update: ExportUpdate) -> [ExportEffect] {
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

    mutating func cancel() -> [ExportEffect] {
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

import Foundation

struct MapGeoAddress: Equatable {
    let country: String
    let state: String?
    let city: String?
    let street: String?
}

struct MapVenue: Equatable {
    let title: String
    let address: String?
    let type: String?
}

enum MediaArea {
    struct Venue: Equatable {
        let latitude: Double
        let longitude: Double
        let venue: MapVenue?
        let address: MapGeoAddress?
        let queryId: Int64?
        let resultId: String?
    }
}

struct TelegramMediaMap {
    let venue: MapVenue?
}

enum ChatContextResultMessage {
    case mapLocation(TelegramMediaMap, Bool?)
    case text
}

enum ChatContextResult {
    struct Reference {
        let queryId: Int64
        let id: String
        let message: ChatContextResultMessage
    }

    case externalReference(Reference)
    case internalReference(Reference)

    private var reference: Reference {
        switch self {
        case let .externalReference(value), let .internalReference(value): return value
        }
    }

    var id: String { reference.id }
    var queryId: Int64 { reference.queryId }
    var message: ChatContextResultMessage { reference.message }
}

struct ChatContextResultCollection {
    let results: [ChatContextResult]
}

final class LocationPickerSession {
    struct Venue {
        let media: TelegramMediaMap
        let queryId: Int64
        let resultId: String
    }

    var choices = StoryLocationChoices()
    private(set) var venues: [String: Venue] = [:]

    func register(_ venues: [String: Venue], images: [String: LoomMediaImages.Item]) {
        self.venues.merge(venues) { $1 }
    }
}

func persistentHash32(_ string: String) -> Int32 {
    precondition(string == "unlisted/category")
    return 100023233
}

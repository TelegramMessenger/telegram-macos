import Postbox

enum ClientPlace: Hashable {
    case folder(Int32)
    case archive
    case forum(PeerId)

    static let all = ClientPlace.folder(0)
}

struct ClientPlaces {
    struct Spot: Equatable {
        var limit = 60
        var offset = 0.0
    }

    private var trail = [ClientPlace.all]
    private var spots: [ClientPlace: Spot] = [:]

    var current: ClientPlace { trail[trail.count - 1] }

    var folder: Int32 {
        guard case let .folder(id) = trail[0] else { return 0 }
        return id
    }

    var spot: Spot {
        get { spots[current] ?? Spot() }
        set { spots[current] = newValue }
    }

    mutating func open(_ place: ClientPlace) {
        if case .folder = place {
            trail = [place]
        } else if let index = trail.firstIndex(of: place) {
            trail.removeSubrange((index + 1)...)
        } else {
            trail.append(place)
        }
    }

    mutating func leaveFolder() { trail[0] = .all }

    mutating func back() {
        if trail.count > 1 { trail.removeLast() }
    }
}

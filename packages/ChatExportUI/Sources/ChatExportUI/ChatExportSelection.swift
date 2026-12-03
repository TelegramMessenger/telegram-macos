import Postbox

struct ChatExportCandidate: Equatable {
    let index: MessageIndex
    let exportable: Bool
}

struct ChatExportEarlierPage: Equatable {
    let candidates: [ChatExportCandidate]
    let hasMoreEarlier: Bool
}

enum ChatExportStep: Equatable {
    case skip
    case export
    case stop
}

struct ChatExportSelection: Equatable {
    let from: Int32?
    let until: Int32?
    let lowerBound: MessageIndex?
    let limit: Int?

    init(from: Int32?, until: Int32?, lowerBound: MessageIndex? = nil, limit: Int? = nil) {
        self.from = from
        self.until = until
        self.lowerBound = lowerBound
        self.limit = limit
    }

    var coversWholeChat: Bool {
        return from == nil && until == nil && limit == nil
    }

    func isFilled(exported: Int) -> Bool {
        return limit.map { exported >= $0 } ?? false
    }

    func step(_ index: MessageIndex, exportable: Bool, exported: Int) -> ChatExportStep {
        if isFilled(exported: exported) {
            return .stop
        }
        if let until, index.timestamp >= until {
            return .stop
        }
        if let from, index.timestamp < from {
            return .skip
        }
        if let lowerBound, index < lowerBound {
            return .skip
        }
        return exportable ? .export : .skip
    }

    static func newest(_ count: Int, from: Int32?, until: Int32?, loadEarlier: (MessageIndex?) -> ChatExportEarlierPage?) -> ChatExportSelection? {
        var found = 0
        var oldest: MessageIndex?
        var edge: MessageIndex?
        while found < count {
            guard let page = loadEarlier(edge) else {
                return nil
            }
            let fresh = page.candidates
                .filter { candidate in edge.map { candidate.index < $0 } ?? true }
                .sorted { $0.index > $1.index }
            var reachedFrom = false
            for candidate in fresh {
                if let until, candidate.index.timestamp >= until {
                    continue
                }
                if let from, candidate.index.timestamp < from {
                    reachedFrom = true
                    break
                }
                guard candidate.exportable else {
                    continue
                }
                found += 1
                oldest = candidate.index
                if found == count {
                    break
                }
            }
            guard !reachedFrom, page.hasMoreEarlier, let lowest = fresh.last?.index else {
                break
            }
            edge = lowest
        }
        return ChatExportSelection(from: from, until: until, lowerBound: oldest, limit: found)
    }
}

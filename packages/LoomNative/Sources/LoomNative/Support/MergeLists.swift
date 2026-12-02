import Foundation

public protocol Identifiable {
    associatedtype T: Hashable
    var stableId: T { get }
}

public func mergeListsStableWithUpdates<T>(leftList: [T], rightList: [T], allUpdated: Bool = false) -> ([Int], [(Int, T, Int?)], [(Int, T, Int)]) where T: Comparable, T: Identifiable {
    var removeIndices: [Int] = []
    var insertItems: [(Int, T, Int?)] = []
    var updatedIndices: [(Int, T, Int)] = []

    let nl = leftList.count
    let nr = rightList.count

    var previousIndices: [T.T: Int] = [:]
    var hasPreviousIndices = false

    func previousIndex(for stableId: T.T) -> Int? {
        if !hasPreviousIndices {
            previousIndices.reserveCapacity(nl)
            for index in 0..<nl {
                previousIndices[leftList[index].stableId] = index
            }
            hasPreviousIndices = true
        }
        return previousIndices[stableId]
    }

    var i = 0, j = 0
    while true {
        let left: T? = i < nl ? leftList[i] : nil
        let right: T? = j < nr ? rightList[j] : nil

        if let left = left, let right = right {
            let sameStableId = left.stableId == right.stableId
            let isEqual = sameStableId ? !(left != right) : false
            if sameStableId && (!isEqual || allUpdated) {
                updatedIndices.append((j, right, previousIndex(for: left.stableId)!))
                i += 1; j += 1
            } else if (sameStableId ? isEqual : left == right) && !allUpdated {
                i += 1; j += 1
            } else if left < right {
                removeIndices.append(i)
                i += 1
            } else if !(left > right) {
                removeIndices.append(i)
                i += 1
            } else {
                insertItems.append((j, right, previousIndex(for: right.stableId)))
                j += 1
            }
        } else if left != nil {
            removeIndices.append(i)
            i += 1
        } else if let right = right {
            insertItems.append((j, right, previousIndex(for: right.stableId)))
            j += 1
        } else {
            break
        }
    }

    return (removeIndices, insertItems, updatedIndices)
}


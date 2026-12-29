import Foundation
import Strings
import TelegramCore
import SwiftSignalKit


public enum FetchManagerCategory: Int32 {
    case file
    case voice
    case animation
}

public enum FetchManagerLocationKey: Comparable, Hashable {
    case messageId(EngineMessage.Id)
    case free
}

public struct FetchManagerPriorityKey: ValueComparable {
    public let locationKey: FetchManagerLocationKey
    public let hasElevatedPriority: Bool
    public let userInitiatedPriority: Int32?
    public let topReference: FetchManagerPriority?
    
    public func isValueLess(than rhs: FetchManagerPriorityKey) -> Bool {
        if userInitiatedPriority != rhs.userInitiatedPriority {
            guard let own = userInitiatedPriority, let other = rhs.userInitiatedPriority else { return userInitiatedPriority != nil }
            return own < other
        }
        if hasElevatedPriority != rhs.hasElevatedPriority {
            return hasElevatedPriority
        }
        if topReference != rhs.topReference {
            guard let own = topReference, let other = rhs.topReference else { return topReference != nil }
            return own < other
        }
        
        return self.locationKey < rhs.locationKey
    }
}

public enum FetchManagerLocation: Hashable {
    case chat(EnginePeer.Id)
}

public enum FetchManagerPriority: Comparable {
    case userInitiated
}

public protocol FetchManager {
    func interactivelyFetched(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, mediaReference: AnyMediaReference?, resourceReference: MediaResourceReference, ranges: IndexSet, statsCategory: MediaResourceStatsCategory, elevatedPriority: Bool, userInitiated: Bool, priority: FetchManagerPriority) -> Signal<Void, NoError>
    func cancelInteractiveFetches(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource)
    func cancelInteractiveFetches(resourceId: String)
    func toggleInteractiveFetchPaused(resourceId: String, isPaused: Bool)
    func fetchStatus(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource) -> Signal<EngineMediaResourceStatus, NoError>
    func fetchStatus(category: FetchManagerCategory, location: FetchManagerLocation, locationKey: FetchManagerLocationKey, resource: EngineRawMediaResource, reportExternalFetches: Bool) -> Signal<EngineMediaResourceStatus, NoError>
}

public protocol FetchManagerContextProviding: AnyObject {
    var fetchManager: FetchManager { get }
}

public func accountFetchManager(for context: AnyObject) -> FetchManager? {
    return (context as? FetchManagerContextProviding)?.fetchManager
}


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
    
    public init(locationKey: FetchManagerLocationKey, hasElevatedPriority: Bool, userInitiatedPriority: Int32?, topReference: FetchManagerPriority?) {
        self.locationKey = locationKey
        self.hasElevatedPriority = hasElevatedPriority
        self.userInitiatedPriority = userInitiatedPriority
        self.topReference = topReference
    }
    
    public func isValueLess(than rhs: FetchManagerPriorityKey) -> Bool {
        if let lhsUserInitiatedPriority = self.userInitiatedPriority, let rhsUserInitiatedPriority = rhs.userInitiatedPriority {
            if lhsUserInitiatedPriority != rhsUserInitiatedPriority {
                if lhsUserInitiatedPriority > rhsUserInitiatedPriority {
                    return false
                } else {
                    return true
                }
            }
        } else if (self.userInitiatedPriority != nil) != (rhs.userInitiatedPriority != nil) {
            if self.userInitiatedPriority != nil {
                return true
            } else {
                return false
            }
        }
        
        if self.hasElevatedPriority != rhs.hasElevatedPriority {
            if self.hasElevatedPriority {
                return true
            } else {
                return false
            }
        }
        
        if self.topReference != rhs.topReference {
            if let lhsTopReference = self.topReference, let rhsTopReference = rhs.topReference {
                return lhsTopReference < rhsTopReference
            } else if self.topReference != nil {
                return true
            } else {
                return false
            }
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


import Foundation
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import PlatformServices

public enum MediaFetchCategory: Int32 {
    case image
    case file
    case voice
    case animation
}

public struct MediaFetchPolicyHooks {
    public let confirmLockdownCategory: (PlatformWindow, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void
    public let alert: (PlatformWindow, String) -> Void
    public let toast: (PlatformWindow, String, String?, (() -> Void)?) -> Void
    public let interactivelyFetched: (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError>
    public let cancelInteractiveFetches: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void
    public let toggleInteractiveFetchPaused: (any AccountContextProtocol, String, Bool) -> Void
    public let fetchStatus: (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError>

    public init(confirmLockdownCategory: @escaping (PlatformWindow, LockdownMode.Category, LockdownMode.Scope, String, String, String, String, Bool, @escaping (Bool) -> Void) -> Void = { _, _, _, _, _, _, _, _, completion in completion(false) },
                alert: @escaping (PlatformWindow, String) -> Void = { _, _ in },
                toast: @escaping (PlatformWindow, String, String?, (() -> Void)?) -> Void = { _, _, _, _ in },
                interactivelyFetched: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, AnyMediaReference, MediaResourceReference, IndexSet, MediaResourceStatsCategory, Bool) -> Signal<Void, NoError> = { _, _, _, _, _, _, _, _ in .complete() },
                cancelInteractiveFetches: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Void = { _, _, _, _ in },
                toggleInteractiveFetchPaused: @escaping (any AccountContextProtocol, String, Bool) -> Void = { _, _, _ in },
                fetchStatus: @escaping (any AccountContextProtocol, MediaFetchCategory, MessageId, MediaResource) -> Signal<MediaResourceStatus, NoError> = { _, _, _, _ in .single(.Local) }) {
        self.confirmLockdownCategory = confirmLockdownCategory
        self.alert = alert
        self.toast = toast
        self.interactivelyFetched = interactivelyFetched
        self.cancelInteractiveFetches = cancelInteractiveFetches
        self.toggleInteractiveFetchPaused = toggleInteractiveFetchPaused
        self.fetchStatus = fetchStatus
    }

    private static var installed: MediaFetchPolicyHooks?

    public static var shared: MediaFetchPolicyHooks {
        guard let hooks = installed else {
            fatalError("MediaFetchPolicyHooks.install must be called before media fetch policy is used")
        }
        return hooks
    }

    public static func install(_ hooks: MediaFetchPolicyHooks) {
        installed = hooks
    }
}

func confirmLockdownCategory(for window: PlatformWindow, category: LockdownMode.Category, scope: LockdownMode.Scope = .baseline, title: String, information: String, action: String, blockedInformation: String, useLoomCaption: Bool = true, completion: @escaping (Bool) -> Void) {
    MediaFetchPolicyHooks.shared.confirmLockdownCategory(window, category, scope, title, information, action, blockedInformation, useLoomCaption, completion)
}

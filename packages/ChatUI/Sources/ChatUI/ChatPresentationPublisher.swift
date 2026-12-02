import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import ChatHistoryModel
import ChatModeTypes
import InputView

public struct ChatPresentationSliceUpdate<T: Equatable>: Equatable {
    public let value: T
    public let animated: Bool
}

#if DEBUG || LOOM_BENCH
public final class ChatPresentationStats {
    public fileprivate(set) var updateCalls: Int = 0
    public fileprivate(set) var unchangedUpdates: Int = 0
    public fileprivate(set) var publishes: Int = 0
    public fileprivate(set) var nestedUpdates: Int = 0
    public fileprivate(set) var coalescedUpdates: Int = 0
    public fileprivate(set) var fullDeliveries: Int = 0
    public fileprivate(set) var selectionPublishes: Int = 0
    public fileprivate(set) var locationPublishes: Int = 0
    public fileprivate(set) var inputPublishes: Int = 0

    public func reset() {
        updateCalls = 0
        unchangedUpdates = 0
        publishes = 0
        nestedUpdates = 0
        coalescedUpdates = 0
        fullDeliveries = 0
        selectionPublishes = 0
        locationPublishes = 0
        inputPublishes = 0
    }

    public var summary: String {
        return "update=\(updateCalls) unchanged=\(unchangedUpdates) publish=\(publishes) nested=\(nestedUpdates) coalesced=\(coalescedUpdates) fullDeliveries=\(fullDeliveries) selection=\(selectionPublishes) location=\(locationPublishes) input=\(inputPublishes)"
    }
}
#endif

final class ChatPresentationPublisher {
    private let full: ValuePromise<ChatPresentationUpdate>
    private let selection: ValuePromise<ChatPresentationSliceUpdate<ChatInterfaceSelectionState?>>
    private let location: ValuePromise<ChatPresentationSliceUpdate<ChatLocation>>
    private let input: ValuePromise<ChatPresentationSliceUpdate<ChatTextInputState>>
    private let lock = NSLock()
    private var isPublishing = false
    private var pending: ChatPresentationUpdate?
    private var lastPublished: ChatPresentationInterfaceState
    #if DEBUG || LOOM_BENCH
    let stats = ChatPresentationStats()
    var isStatsEnabled: Bool = false
    #endif

    init(initial: ChatPresentationInterfaceState) {
        self.lastPublished = initial
        self.full = ValuePromise(ChatPresentationUpdate(value: initial, animated: false))
        self.selection = ValuePromise(ChatPresentationSliceUpdate(value: initial.selectionState, animated: false))
        self.location = ValuePromise(ChatPresentationSliceUpdate(value: initial.chatLocation, animated: false))
        self.input = ValuePromise(ChatPresentationSliceUpdate(value: initial.effectiveInput, animated: false))
    }

    #if DEBUG || LOOM_BENCH
    func noteUpdate(changed: Bool) {
        guard isStatsEnabled else { return }
        stats.updateCalls += 1
        if !changed {
            stats.unchangedUpdates += 1
        }
    }

    func noteDelivery() {
        guard isStatsEnabled else { return }
        stats.fullDeliveries += 1
    }
    #endif

    var fullSignal: Signal<ChatPresentationUpdate, NoError> {
        return full.get()
    }

    var selectionSignal: Signal<ChatPresentationSliceUpdate<ChatInterfaceSelectionState?>, NoError> {
        return selection.get()
    }

    var locationSignal: Signal<ChatPresentationSliceUpdate<ChatLocation>, NoError> {
        return location.get()
    }

    var inputSignal: Signal<ChatPresentationSliceUpdate<ChatTextInputState>, NoError> {
        return input.get()
    }

    func publish(_ update: ChatPresentationUpdate) {
        lock.lock()
        if isPublishing {
            #if DEBUG || LOOM_BENCH
            if isStatsEnabled {
                stats.nestedUpdates += 1
                if pending != nil {
                    stats.coalescedUpdates += 1
                }
            }
            #endif
            pending = update
            lock.unlock()
            return
        }
        isPublishing = true
        lock.unlock()
        var next: ChatPresentationUpdate? = update
        while let current = next {
            deliver(current)
            lock.lock()
            next = pending
            pending = nil
            if next == nil {
                isPublishing = false
            }
            lock.unlock()
        }
    }

    private func deliver(_ update: ChatPresentationUpdate) {
        let previous = lastPublished
        let value = update.value
        lastPublished = value
        #if DEBUG || LOOM_BENCH
        if isStatsEnabled {
            stats.publishes += 1
        }
        #endif
        full.set(update)
        if previous.selectionState != value.selectionState {
            #if DEBUG || LOOM_BENCH
            if isStatsEnabled {
                stats.selectionPublishes += 1
            }
            #endif
            selection.set(ChatPresentationSliceUpdate(value: value.selectionState, animated: update.animated))
        }
        if previous.chatLocation != value.chatLocation {
            #if DEBUG || LOOM_BENCH
            if isStatsEnabled {
                stats.locationPublishes += 1
            }
            #endif
            location.set(ChatPresentationSliceUpdate(value: value.chatLocation, animated: update.animated))
        }
        let input = value.effectiveInput
        if previous.effectiveInput != input {
            #if DEBUG || LOOM_BENCH
            if isStatsEnabled {
                stats.inputPublishes += 1
            }
            #endif
            self.input.set(ChatPresentationSliceUpdate(value: input, animated: update.animated))
        }
    }
}

import Foundation
import SwiftSignalKit
import TelegramContext
import ChatHistoryModel
import ChatInputText

public struct ChatPresentationSliceUpdate<T: Equatable>: Equatable {
    public let value: T
    public let animated: Bool
}

final class ChatPresentationPublisher {
    private let full: ValuePromise<ChatPresentationUpdate>
    private let selection: ValuePromise<ChatPresentationSliceUpdate<ChatInterfaceSelectionState?>>
    private let location: ValuePromise<ChatPresentationSliceUpdate<ChatLocation>>
    private let input: ValuePromise<ChatPresentationSliceUpdate<ChatTextInputState>>
    private let lock = NSLock()
    private var isPublishing = false
    private var pending: ChatPresentationUpdate?
    private var lastPublished: ChatPresentationInterfaceState

    init(initial: ChatPresentationInterfaceState) {
        self.lastPublished = initial
        self.full = ValuePromise(ChatPresentationUpdate(value: initial, animated: false))
        self.selection = ValuePromise(ChatPresentationSliceUpdate(value: initial.selectionState, animated: false))
        self.location = ValuePromise(ChatPresentationSliceUpdate(value: initial.chatLocation, animated: false))
        self.input = ValuePromise(ChatPresentationSliceUpdate(value: initial.effectiveInput, animated: false))
    }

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
        full.set(update)
        if previous.selectionState != value.selectionState {
            selection.set(ChatPresentationSliceUpdate(value: value.selectionState, animated: update.animated))
        }
        if previous.chatLocation != value.chatLocation {
            location.set(ChatPresentationSliceUpdate(value: value.chatLocation, animated: update.animated))
        }
        let input = value.effectiveInput
        if previous.effectiveInput != input {
            self.input.set(ChatPresentationSliceUpdate(value: input, animated: update.animated))
        }
    }
}

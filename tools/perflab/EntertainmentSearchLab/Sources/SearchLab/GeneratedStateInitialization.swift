import SwiftSignalKit

func makeEmojiStatePromise() -> ValuePromise<CategoryState> {
    typealias State = CategoryState
    let initialState = State()
        let statePromise = ValuePromise<State>(ignoreRepeated: true)
    return statePromise
}

func makeStickerStatePromise() -> ValuePromise<CategoryState> {
    typealias State = CategoryState
    let initialState = State()
        let statePromise = ValuePromise<State>(ignoreRepeated: true)
    return statePromise
}

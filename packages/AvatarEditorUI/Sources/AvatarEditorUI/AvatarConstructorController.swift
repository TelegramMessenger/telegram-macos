import Cocoa
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public func AvatarConstructorController(_ context: any AccountContextProtocol, target: AvatarConstructorTarget, videoSignal: @escaping (MediaObjectToAvatar) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return avatarConstructorScreen(context, target: target, environment: environment, videoSignal: videoSignal)
}

func avatarConstructorScreen(_ context: any AccountContextProtocol, target: AvatarConstructorTarget, environment: LoomUIEnvironment, state: [String: Value] = [:], wallpapers: Signal<[TelegramWallpaper], NoError>? = nil, emojies: Signal<LoadedStickerPack, NoError>? = nil, videoSignal: @escaping (MediaObjectToAvatar) -> Void) -> ModalViewController? {
    let screen = AvatarConstructorLoomLibrary.make(context: context, target: target, wallpapers: wallpapers, emojies: emojies, videoSignal: videoSignal)
    return LoomScreens.make(.bundled(id: "avatar.constructor", bundle: .module), environment: environment, account: context, state: state, libraries: screen.libraries, media: screen.media, layers: screen.layers, images: screen.images) as? ModalViewController
}

import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramEngineBackend

final class InstantViewFont: LoomBoundLibrary, LoomPageBackend {
    init?(_: LoomScreenArguments) {}

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .articleSerif else { return nil }
        return (ivAppearance(postbox: backend.engine.account.postbox) |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate(.bool($0.fontSerif))) }).dispose
    }

    func perform(_ action: LoomActionRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setArticleSerif(serif) = action.fields else { return false }
        _ = updateInstantViewAppearanceSettingsInteractively(postbox: backend.engine.account.postbox) { $0.withUpdatedFontSerif(serif) }.startStandalone()
        return true
    }

    func write(_: LoomWriteRequest, _: LoomCall, _: LoomAppDataAccountBackend) -> Bool { false }
}

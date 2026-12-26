import AppWiring
import CryptoKit
import Foundation
import InputDataUI
import LoomUI
#if DEBUG
import LoomTools
#endif
import PlatformServices
import SettingsUI

private let appStamp: AppStamp = {
    let contents = Bundle.main.bundlePath + "/Contents"
    return AppStamp(programs: ((try? FileManager.default.contentsOfDirectory(atPath: contents + "/MacOS")) ?? []).map { contents + "/MacOS/" + $0 }
        + [contents + "/Frameworks/SharedCore.framework/Versions/Current/SharedCore"])
}()

private func loomUpdatesVerify(_ content: Data, _ signature: Data, _ key: Data) -> Bool {
    #if APP_STORE
    if #available(macOS 10.15, *) {
        return (try? Curve25519.Signing.PublicKey(rawRepresentation: key))?.isValidSignature(signature, for: content) == true
    }
    return false
    #else
    return SignedUpdateFeed.verify(content, signature: signature.base64EncodedString(), publicKey: key.base64EncodedString())
    #endif
}

private var loomUpdatesSource: AppScreenUpdates.Source? {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
    #if DEBUG
    let environment = ProcessInfo.processInfo.environment
    guard environment["TG_LOOM_UPDATES"] == "1" else { return nil }
    var info = Bundle.main.infoDictionary ?? [:]
    info["TGLoomFlavour"] = environment["TG_LOOM_UPDATES_FLAVOUR"] ?? appStamp.flavour ?? "beta"
    for (key, name) in ["TGLoomABI": "ABI", "CFBundleVersion": "BUILD", "SUPublicEDKey": "KEY"] {
        if let value = environment["TG_LOOM_UPDATES_" + name] { info[key] = value }
    }
    let profile = environment["TG_ISOLATED_PROFILE"].flatMap { $0.isEmpty ? nil : " " + $0 } ?? ""
    return AppScreenUpdates.Source(AppStamp(info), folder: support, channel: environment["TG_LOOM_UPDATES_CHANNEL"] ?? AppScreenUpdates.Source.channel, profile: profile)
    #else
    return AppScreenUpdates.Source(appStamp, folder: support)
    #endif
}

let loomScreenUpdates = AppScreenUpdates(resolver: telegramLoomUI.resolver, stamp: appStamp, source: loomUpdatesSource, verify: loomUpdatesVerify) { appDelegate?.activeContext(for: nil) }

func installLoomUpdates() {
    TelegramSkins.makesOwn = true
    #if !APP_STORE
    TelegramSkins.snapshotContext = { (telegramLoomUI.context, LoomEditorTools.themes) }
    #endif
    #if DEBUG
    loomScreenUpdates.prelude.checkout = { LoomScreenSource.liveDocuments?.revisions.snapshot(for: $0) == nil ? nil : LoomLiveRegistry.shared?.sourceURL(for: $0) }
    #endif
    loomScreenUpdates.installWithSkins()
}

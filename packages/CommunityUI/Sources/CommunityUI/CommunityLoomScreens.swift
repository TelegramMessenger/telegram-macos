import Cocoa
import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public extension AppAction where Input == (String, [PeerId]), Output == Signal<[PeerId], NoError> {
    static var communitySelectAdmin: Self { .init("community.selectAdmin") }
}

public extension AppAction where Input == EnginePeer, Output == Void {
    static var communityOpenMainApp: Self { .init("community.openMainApp") }
}

public extension AppAction where Input == (URL, (URL) -> Void, () -> Void), Output == Void {
    static var communityCropImage: Self { .init("community.cropImage") }
}

public extension AppAction where Input == (Message, Int, EnginePeer), Output == NSAttributedString {
    static var communityChatListPreview: Self { .init("community.chatListPreview") }
}

public extension AppAction where Input == URL, Output == Signal<String?, NoError> {
    static var communityPreparePhotoToTemp: Self { .init("community.preparePhotoToTemp") }
}

public extension AppAction where Input == URL, Output == Signal<NSImage?, NoError> {
    static var communityDecodePhoto: Self { .init("community.decodePhoto") }
}

public extension AppAction where Input == (EngineMediaResource, [TelegramMediaImageRepresentation]), Output == Signal<[Int: Data], NoError> {
    static var communityMapAvatarSizes: Self { .init("community.mapAvatarSizes") }
}

public func generateCommunityHiddenIcon(backgroundColor: NSColor, iconColor: NSColor) -> CGImage {
    let icon = TelegramThemeHooks.shared.image(.iconCommunityHidden).precomposed(iconColor)
    let diameter: CGFloat = 20
    return generateImage(NSMakeSize(diameter, diameter), contextGenerator: { size, ctx in
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setFillColor(backgroundColor.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        let iconSize = NSMakeSize(12, 15)
        ctx.draw(icon, in: NSMakeRect(round((size.width - iconSize.width) / 2), round((size.height - iconSize.height) / 2), iconSize.width, iconSize.height))
    })!
}

public enum CommunityLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("community.intro", bundle: .module) { context, arguments in
            guard let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            return CommunityPickerLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("community.add", bundle: .module) { context, _ in
            CommunityAddLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("community.admins", bundle: .module) { context, _ in
            communityAdminsLoomLibrary(context: context)
        }
        LoomScreenRegistry.register("community.create", bundle: .module) { context, _ in
            CommunityCreateLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("community.edit", bundle: .module) { context, arguments in
            guard let communityId = Self.peerId(from: arguments, key: "communityId") else {
                return nil
            }
            return CommunityEditLoomLibrary.make(context: context, communityId: communityId)
        }
        LoomScreenRegistry.register("community.requests", bundle: .module) { context, arguments in
            guard let communityId = Self.peerId(from: arguments, key: "communityId") else {
                return nil
            }
            return CommunityRequestsLoomLibrary.make(context: context, communityId: communityId)
        }
        AppActions.register(.featureShowCommunityView) { context, communityId in
            showCommunityView(context, communityId: communityId)
        }
        AppActions.register(.featureCommunityViewSnapshot) { context, input in
            CommunityViewLoomLibrary.snapshot(context: context, communityId: input.0, refresh: input.1)
        }
    }

    private static func peerId(from arguments: LoomScreenArguments, key: String) -> PeerId? {
        arguments.native(key, as: PeerId.self)
            ?? arguments.state[key]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state[key]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}

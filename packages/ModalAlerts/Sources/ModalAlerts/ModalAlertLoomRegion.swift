import AppKit
import InputDataUI
import LoomCore
import LoomUI

public extension ModalAlertData {
    struct LoomRegion {
        public var source: LoomScreenSource
        public var state: [String: Value]
        public var height: (CGFloat) -> CGFloat
        public var account: AnyObject?
        public var libraries: LoomLibraries?
        public var images: LoomImageSource?
        public var media: LoomNativeControlFactory?
        public var mediaMeasure: LoomNativeControlMeasure?
        public var layers: LoomHostedLayerFactory?
        public var hostText: LoomHostText?
        public var onEvent: ((String, [Value]) -> Void)?

        public init(
            source: LoomScreenSource,
            state: [String: Value] = [:],
            height: @escaping (CGFloat) -> CGFloat,
            account: AnyObject? = nil,
            libraries: LoomLibraries? = nil,
            images: LoomImageSource? = nil,
            media: LoomNativeControlFactory? = nil,
            mediaMeasure: LoomNativeControlMeasure? = nil,
            layers: LoomHostedLayerFactory? = nil,
            hostText: LoomHostText? = nil,
            onEvent: ((String, [Value]) -> Void)? = nil
        ) {
            self.source = source
            self.state = state
            self.height = height
            self.account = account
            self.libraries = libraries
            self.images = images
            self.media = media
            self.mediaMeasure = mediaMeasure
            self.layers = layers
            self.hostText = hostText
            self.onEvent = onEvent
        }

        public init(
            source: LoomScreenSource,
            state: [String: Value] = [:],
            height: CGFloat,
            account: AnyObject? = nil,
            libraries: LoomLibraries? = nil,
            images: LoomImageSource? = nil,
            media: LoomNativeControlFactory? = nil,
            mediaMeasure: LoomNativeControlMeasure? = nil,
            layers: LoomHostedLayerFactory? = nil,
            hostText: LoomHostText? = nil,
            onEvent: ((String, [Value]) -> Void)? = nil
        ) {
            self.init(source: source, state: state, height: { _ in height }, account: account, libraries: libraries,
                      images: images, media: media, mediaMeasure: mediaMeasure, layers: layers, hostText: hostText, onEvent: onEvent)
        }
    }
}

import AppAnalytics
import Cocoa
import InputDataUI
import MapKit
import TelegramContext
import TelegramCore
import TGUIKit

public enum SelectLocationDestination : Equatable {
    case chat
    case business(CLLocationCoordinate2D?)
    case select
    case story(CLLocationCoordinate2D?)

    var isStory: Bool {
        if case .story = self { return true }
        return false
    }
}

extension CLLocationCoordinate2D : @retroactive Equatable {
    public static func == (lhs: CLLocationCoordinate2D, rhs: CLLocationCoordinate2D) -> Bool {
        return lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
    }
}

public func LocationModalController(_ chatInteraction: any LocationChatInteraction, destination: SelectLocationDestination = .chat, analyticsContext: AnalyticsContext? = nil, selectCallback: ((TelegramMediaMap) -> Void)? = nil) -> ModalViewController? {
    let context = chatInteraction.locationContext
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = LocationPickerLoomLibrary.make(context: context, interaction: chatInteraction, destination: destination, analyticsContext: analyticsContext, selectCallback: selectCallback, storySelection: nil)
    return LoomScreens.make(.bundled(id: "location.picker", bundle: .module), environment: environment, account: context, state: screen.state, libraries: screen.libraries, media: screen.media, images: screen.images, modal: screen.modal, meta: screen.meta, onResult: screen.onResult, onClose: screen.onClose) as? ModalViewController
}

public func LocationModalController(storyContext: any AccountContextProtocol, coordinate: CLLocationCoordinate2D?, selection: @escaping (MediaArea.Venue, String, String?) -> Void) -> ModalViewController? {
    guard let environment = (storyContext as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = LocationPickerLoomLibrary.make(context: storyContext, interaction: nil, destination: .story(coordinate), analyticsContext: nil, selectCallback: nil, storySelection: selection)
    return LoomScreens.make(.bundled(id: "location.picker", bundle: .module), environment: environment, account: storyContext, state: screen.state, libraries: screen.libraries, media: screen.media, images: screen.images, modal: screen.modal, meta: screen.meta, onResult: screen.onResult, onClose: screen.onClose) as? ModalViewController
}

import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public func LocationModalPreview(_ context: any AccountContextProtocol, address: String) -> Signal<ModalViewController?, NoError> {
    LocationModalPreviewLoomLibrary.geocode(address: address) |> map { venue in
        venue.flatMap { LocationModalPreview(context, venue: $0) }
    }
}

public func LocationModalPreview(_ context: any AccountContextProtocol, venue: MediaArea.Venue) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = LocationModalPreviewLoomLibrary.make(context: context, venue: venue)
    return LoomScreens.make(.bundled(id: "location.preview", bundle: .module), environment: environment, account: context, state: screen.state, libraries: screen.libraries, media: screen.media) as? ModalViewController
}

import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit

public let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "dd.MM.yyyy"
   // formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    return formatter
}()

public protocol PeerMediaSearchable : AnyObject {
    func toggleSearch()
    func setSearchValue(_ value: Signal<SearchState, NoError>)
    var mediaSearchValue:Signal<MediaSearchState, NoError> { get }
 }

public struct MediaSearchState : Equatable {
    public let state: SearchState
    public let animated: Bool
    public let isLoading: Bool
    public init(state: SearchState, animated: Bool, isLoading: Bool) {
        self.state = state
        self.animated = animated
        self.isLoading = isLoading
    }
}

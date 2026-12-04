import Foundation
import Localization

enum L {
    enum location {
        static var modalControllerLocation: String { Localization.translate(key: "Location.ModalController.Location", hash: 0xdb5202d45c2d1731) }
        static var modalControllerSearchPlaces: String { Localization.translate(key: "Location.ModalController.SearchPlaces", hash: 0x6de66b908edcfd9e) }
        static var selectMyLocation: String { Localization.translate(key: "Location.SelectMyLocation", hash: 0x2ba8a26ec2b72bb6) }
        static var selectThisLocation: String { Localization.translate(key: "Location.SelectThisLocation", hash: 0x95d8fdeae8d02d49) }
        static func sendAccurateTo(_ p1: String) -> String { Localization.translate(key: "Location.Send.AccurateTo", hash: 0xbfd6dbbb8f4ca1f4, [p1]) }
        static var sendHideNearby: String { Localization.translate(key: "Location.Send.HideNearby", hash: 0x9b3b88ee85896b0d) }
        static var sendLocating: String { Localization.translate(key: "Location.Send.Locating", hash: 0xf43a7a03c3bd59aa) }
        static var sendMyLocation: String { Localization.translate(key: "Location.Send.MyLocation", hash: 0x2407d6ad4b1427bb) }
        static var sendShowNearby: String { Localization.translate(key: "Location.Send.ShowNearby", hash: 0x1fd680ee49e105f7) }
        static var sendThisLocation: String { Localization.translate(key: "Location.Send.ThisLocation", hash: 0xabe4d432dadd4ec0) }
        static var sendThisLocationUnknown: String { Localization.translate(key: "Location.Send.ThisLocation.Unknown", hash: 0x31753f83b6227c3d) }
        static var setLocation: String { Localization.translate(key: "Location.Set.Location", hash: 0x1a41d8bc6de54468) }
    }

    enum locationPreview {
        static func distanceAway(_ p1: String) -> String { Localization.translate(key: "LocationPreview.DistanceAway", hash: 0xbdbff2b095e5efdd, [p1]) }
        static var location: String { Localization.translate(key: "LocationPreview.Location", hash: 0x3969a5e4bce95cbd) }
        static var openInMaps: String { Localization.translate(key: "LocationPreview.OpenInMaps", hash: 0xda661f66acb2d0f1) }
        static var title: String { Localization.translate(key: "LocationPreview.Title", hash: 0x1fdbbeaa1b7b3a46) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum story {
        static var locationChoicesCity: String { Localization.translate(key: "Story.LocationChoices.City", hash: 0x41827ac684d7126e) }
        static var locationChoicesLocation: String { Localization.translate(key: "Story.LocationChoices.Location", hash: 0x768340d0127e4d92) }
        static var locationChoicesStreet: String { Localization.translate(key: "Story.LocationChoices.Street", hash: 0x55738c7e31ec68ec) }
    }

    enum unscoped {
        static var bullet: String { Localization.translate(key: "bullet", hash: 0xc20177218d1f4d87) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonLocation: String { Localization.translate(key: "VoiceOver.Common.Location", hash: 0xac6aef8d5fba7039) }
        static var locationMap: String { Localization.translate(key: "VoiceOver.Location.Map", hash: 0x98b70f9e3bee1144) }
    }
}

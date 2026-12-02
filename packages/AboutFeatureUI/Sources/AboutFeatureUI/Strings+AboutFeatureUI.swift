import Foundation
import Localization

enum L {
    enum aboutCocoon {
        static var description: String { Localization.translate(key: "AboutCocoon.Description", hash: 0xc1406a247c777b44) }
        static var featureEfficientDescription: String { Localization.translate(key: "AboutCocoon.Feature.Efficient.Description", hash: 0xeebf72d6f9dd963d) }
        static var featureEfficientTitle: String { Localization.translate(key: "AboutCocoon.Feature.Efficient.Title", hash: 0xca136795eb0edde3) }
        static var featureForEveryoneDescription: String { Localization.translate(key: "AboutCocoon.Feature.ForEveryone.Description", hash: 0x7049072b592cbed0) }
        static var featureForEveryoneTitle: String { Localization.translate(key: "AboutCocoon.Feature.ForEveryone.Title", hash: 0x52230e1e0eae1e23) }
        static var featurePrivateDescription: String { Localization.translate(key: "AboutCocoon.Feature.Private.Description", hash: 0xaf5b5e44a816aa38) }
        static var featurePrivateTitle: String { Localization.translate(key: "AboutCocoon.Feature.Private.Title", hash: 0x79b27499206fdf28) }
        static var footer: String { Localization.translate(key: "AboutCocoon.Footer", hash: 0x1d32f30aeb7b07b5) }
        static var title: String { Localization.translate(key: "AboutCocoon.Title", hash: 0xe0f3342f05aba7ea) }
    }

    enum aboutFeature {
        static var disableSharingDisableButton: String { Localization.translate(key: "AboutFeature.DisableSharing.DisableButton", hash: 0x73b96739c372624a) }
        static var disableSharingNoForwarding: String { Localization.translate(key: "AboutFeature.DisableSharing.NoForwarding", hash: 0x6cd8c04226f224a7) }
        static var disableSharingNoForwardingDesc: String { Localization.translate(key: "AboutFeature.DisableSharing.NoForwardingDesc", hash: 0xc75ebcafae26b911) }
        static var disableSharingNoSaving: String { Localization.translate(key: "AboutFeature.DisableSharing.NoSaving", hash: 0x88e4c4b4c0b278fa) }
        static var disableSharingNoSavingDesc: String { Localization.translate(key: "AboutFeature.DisableSharing.NoSavingDesc", hash: 0x87d4579a73c9b7ea) }
        static var disableSharingNoScreenshots: String { Localization.translate(key: "AboutFeature.DisableSharing.NoScreenshots", hash: 0x8426aacaf2deea3c) }
        static var disableSharingNoScreenshotsDesc: String { Localization.translate(key: "AboutFeature.DisableSharing.NoScreenshotsDesc", hash: 0xd4849c5e5d7c54b3) }
        static var disableSharingTitle: String { Localization.translate(key: "AboutFeature.DisableSharing.Title", hash: 0xe75c14feb3c056ed) }
        static var disableSharingUnlockButton: String { Localization.translate(key: "AboutFeature.DisableSharing.UnlockButton", hash: 0x67ac15e7dfea07d9) }
        static var modalControllerFirstGramsGotIt: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsGotIt", hash: 0x19e292990af704b4) }
        static func modalControllerFirstGramsRate(_ p1: String) -> String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsRate", hash: 0xc58504e3c833469f, [p1]) }
        static var modalControllerFirstGramsSend: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsSend", hash: 0x8e6435e1e68305dc) }
        static var modalControllerFirstGramsSendInfo: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsSendInfo", hash: 0x17fe436da52edffa) }
        static var modalControllerFirstGramsStore: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsStore", hash: 0x017f890abdce4660) }
        static var modalControllerFirstGramsStoreInfo: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsStoreInfo", hash: 0xb0a00d7e07646ffe) }
        static var modalControllerFirstGramsTitle: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsTitle", hash: 0x9f6d965407ff71cb) }
        static var modalControllerFirstGramsTrade: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsTrade", hash: 0xdf4b4878c191e1ff) }
        static var modalControllerFirstGramsTradeInfo: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsTradeInfo", hash: 0x747b3cc3d3929b5f) }
        static var modalControllerFirstGramsYouCan: String { Localization.translate(key: "AboutFeature.ModalController.FirstGramsYouCan", hash: 0x9b759e129805c03c) }
    }

    enum monetization {
        static var introUnderstood: String { Localization.translate(key: "Monetization.Intro.Understood", hash: 0x36d9154435c6247c) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
    }
}

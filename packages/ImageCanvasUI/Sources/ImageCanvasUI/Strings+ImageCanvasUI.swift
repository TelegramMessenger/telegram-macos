import Foundation
import Localization

enum L {
    enum alert {
        static var discard: String { Localization.translate(key: "Alert.Discard", hash: 0x63936fe1ce2f8a8c) }
    }

    enum editImage {
        static var canvasColorPickerBlue: String { Localization.translate(key: "EditImage.CanvasColorPicker.Blue", hash: 0xf7c83050190de792) }
        static var canvasColorPickerGreen: String { Localization.translate(key: "EditImage.CanvasColorPicker.Green", hash: 0x59cde9ba68ac7277) }
        static var canvasColorPickerGrid: String { Localization.translate(key: "EditImage.CanvasColorPicker.Grid", hash: 0x4077457f3b2397f4) }
        static var canvasColorPickerHexColor: String { Localization.translate(key: "EditImage.CanvasColorPicker.HexColor", hash: 0x40b593749c6b75dc) }
        static var canvasColorPickerOpacity: String { Localization.translate(key: "EditImage.CanvasColorPicker.Opacity", hash: 0x6f913f977d0193fd) }
        static var canvasColorPickerPickFromImage: String { Localization.translate(key: "EditImage.CanvasColorPicker.PickFromImage", hash: 0xd282f5c5c16a6f98) }
        static var canvasColorPickerRed: String { Localization.translate(key: "EditImage.CanvasColorPicker.Red", hash: 0x0565d798ec299d88) }
        static var canvasColorPickerSliders: String { Localization.translate(key: "EditImage.CanvasColorPicker.Sliders", hash: 0xe0989a3236ba2c4d) }
        static var canvasColorPickerSpectrum: String { Localization.translate(key: "EditImage.CanvasColorPicker.Spectrum", hash: 0x498cea9204e0ec0a) }
        static var canvasColorPickerTitle: String { Localization.translate(key: "EditImage.CanvasColorPicker.Title", hash: 0x420eb1c18c6b94e3) }
        static var canvasControllerChangeStyle: String { Localization.translate(key: "EditImage.CanvasController.ChangeStyle", hash: 0x0ecdbb216227e82c) }
        static var canvasControllerClearAll: String { Localization.translate(key: "EditImage.CanvasController.ClearAll", hash: 0x76c25121fc7ae770) }
        static var canvasControllerClearAllConfirm: String { Localization.translate(key: "EditImage.CanvasController.ClearAllConfirm", hash: 0xbde4d30ca61a96c5) }
        static var canvasControllerCutOut: String { Localization.translate(key: "EditImage.CanvasController.CutOut", hash: 0xe78c51b57921a340) }
        static var canvasControllerDuplicate: String { Localization.translate(key: "EditImage.CanvasController.Duplicate", hash: 0xb36f19752fa1d6f9) }
        static var canvasControllerFlip: String { Localization.translate(key: "EditImage.CanvasController.Flip", hash: 0xe58f5e2c9c026fcf) }
        static var canvasControllerLookingUpWeather: String { Localization.translate(key: "EditImage.CanvasController.LookingUpWeather", hash: 0x15c486702e030eb2) }
        static var canvasControllerMoveForward: String { Localization.translate(key: "EditImage.CanvasController.MoveForward", hash: 0xf64b88d82e8fd137) }
        static var canvasControllerSaveFailed: String { Localization.translate(key: "EditImage.CanvasController.SaveFailed", hash: 0x15d96837e1cfdba1) }
        static var canvasControllerShapeArrow: String { Localization.translate(key: "EditImage.CanvasController.ShapeArrow", hash: 0xc5b4fab50fe034bb) }
        static var canvasControllerShapeBubble: String { Localization.translate(key: "EditImage.CanvasController.ShapeBubble", hash: 0xa8b21ee4bb126b1c) }
        static var canvasControllerShapeEllipse: String { Localization.translate(key: "EditImage.CanvasController.ShapeEllipse", hash: 0x7c4f32ad33d3dfba) }
        static var canvasControllerShapeRectangle: String { Localization.translate(key: "EditImage.CanvasController.ShapeRectangle", hash: 0x177446f02a4562e3) }
        static var canvasControllerShapeStar: String { Localization.translate(key: "EditImage.CanvasController.ShapeStar", hash: 0x8be70f979570cde7) }
        static var canvasControlsClearAll: String { Localization.translate(key: "EditImage.CanvasControls.ClearAll", hash: 0xcba1f6b858ef8d36) }
        static var canvasControlsDraw: String { Localization.translate(key: "EditImage.CanvasControls.Draw", hash: 0xd11c65474141bcbb) }
        static var canvasControlsSticker: String { Localization.translate(key: "EditImage.CanvasControls.Sticker", hash: 0xf15083a99a0af5c4) }
        static var canvasControlsSwitchToFill: String { Localization.translate(key: "EditImage.CanvasControls.SwitchToFill", hash: 0x546e26e9ef50227d) }
        static var canvasControlsSwitchToLine: String { Localization.translate(key: "EditImage.CanvasControls.SwitchToLine", hash: 0x96393b52b4fbf3c4) }
        static var canvasControlsSwitchToOneSidedArrow: String { Localization.translate(key: "EditImage.CanvasControls.SwitchToOneSidedArrow", hash: 0x50eef03ed88861b9) }
        static var canvasControlsSwitchToOutline: String { Localization.translate(key: "EditImage.CanvasControls.SwitchToOutline", hash: 0xe6c368aed3e7a791) }
        static var canvasControlsSwitchToTwoSidedArrow: String { Localization.translate(key: "EditImage.CanvasControls.SwitchToTwoSidedArrow", hash: 0x9ae35cf4b1157ebb) }
        static var canvasControlsText: String { Localization.translate(key: "EditImage.CanvasControls.Text", hash: 0xca98c69b5403b04e) }
        static var canvasControlsTextAlignment: String { Localization.translate(key: "EditImage.CanvasControls.TextAlignment", hash: 0x66be7cfec66177e8) }
        static var canvasControlsTextStyle: String { Localization.translate(key: "EditImage.CanvasControls.TextStyle", hash: 0x2776c0b4e06ccd86) }
        static var canvasControlsZoomOut: String { Localization.translate(key: "EditImage.CanvasControls.ZoomOut", hash: 0x23406e1921c8f291) }
        static var controlsCutOutObject: String { Localization.translate(key: "EditImage.Controls.CutOutObject", hash: 0x979faee962b800cf) }
        static var cutoutControllerAddOutline: String { Localization.translate(key: "EditImage.CutoutController.AddOutline", hash: 0xbd46d115dac6c88f) }
        static var cutoutControllerCutOutObject: String { Localization.translate(key: "EditImage.CutoutController.CutOutObject", hash: 0x0ff542740512b4e9) }
        static var cutoutControllerHint: String { Localization.translate(key: "EditImage.CutoutController.Hint", hash: 0x5f06f4464f59fbf9) }
        static var cutoutControllerRemoveOutline: String { Localization.translate(key: "EditImage.CutoutController.RemoveOutline", hash: 0x56e3e7fef44b7eee) }
        static var modalControllerEditsChanged: String { Localization.translate(key: "EditImage.ModalController.EditsChanged", hash: 0x413e7cc3e829c21e) }
        static var modalControllerSaveFailed: String { Localization.translate(key: "EditImage.ModalController.SaveFailed", hash: 0x0b5bbd88f5ac2c83) }
    }

    enum editImageControl {
        static var confirmDiscard: String { Localization.translate(key: "EditImageControl.Confirm.Discard", hash: 0xb942e2cba29f3490) }
        static var reset: String { Localization.translate(key: "EditImageControl.Reset", hash: 0x161eacadfff1c112) }
    }

    enum editVideo {
        static var controllerMutedTooltip: String { Localization.translate(key: "EditVideo.Controller.MutedTooltip", hash: 0xbef6eb34bc05014f) }
        static var controllerQuality: String { Localization.translate(key: "EditVideo.Controller.Quality", hash: 0x58ecd89101e93e0e) }
        static var controllerTools: String { Localization.translate(key: "EditVideo.Controller.Tools", hash: 0x8f08b273ad8501d8) }
        static var exportBrightness: String { Localization.translate(key: "EditVideo.Export.Brightness", hash: 0x94f4fe95b59bf44f) }
        static var exportContrast: String { Localization.translate(key: "EditVideo.Export.Contrast", hash: 0x7ee95de2670940b7) }
        static var exportEnhance: String { Localization.translate(key: "EditVideo.Export.Enhance", hash: 0x9cfcad40045e1a2c) }
        static var exportFade: String { Localization.translate(key: "EditVideo.Export.Fade", hash: 0x5a494568ac9aeb83) }
        static var exportHighlights: String { Localization.translate(key: "EditVideo.Export.Highlights", hash: 0x9411c8bc61f64c33) }
        static var exportSaturation: String { Localization.translate(key: "EditVideo.Export.Saturation", hash: 0xc900197095128b54) }
        static var exportShadows: String { Localization.translate(key: "EditVideo.Export.Shadows", hash: 0xd79a4e60b050a5f8) }
        static var exportVignette: String { Localization.translate(key: "EditVideo.Export.Vignette", hash: 0xdaa270262978d5cb) }
        static var exportWarmth: String { Localization.translate(key: "EditVideo.Export.Warmth", hash: 0x8fec5cafe367f4ee) }
        static var toolsControllerHighlights: String { Localization.translate(key: "EditVideo.ToolsController.Highlights", hash: 0xfd50966a4ab7be87) }
        static var toolsControllerOriginal: String { Localization.translate(key: "EditVideo.ToolsController.Original", hash: 0xdccea65b589a9446) }
        static var toolsControllerShadows: String { Localization.translate(key: "EditVideo.ToolsController.Shadows", hash: 0x87918614310173bd) }
        static var toolsControllerShowEdited: String { Localization.translate(key: "EditVideo.ToolsController.ShowEdited", hash: 0x6d643b0922092a1d) }
        static var toolsControllerShowOriginal: String { Localization.translate(key: "EditVideo.ToolsController.ShowOriginal", hash: 0x8febd7b52eb9de67) }
        static var toolsControllerTint: String { Localization.translate(key: "EditVideo.ToolsController.Tint", hash: 0xe198ccfe6311c888) }
        static var toolsControllerTools: String { Localization.translate(key: "EditVideo.ToolsController.Tools", hash: 0x7c8e57c9442e7b41) }
    }

    enum gallery {
        static var subjectNotFound: String { Localization.translate(key: "Gallery.Subject.NotFound", hash: 0xa2209c520a0a6c9a) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
        static var contextEdit: String { Localization.translate(key: "Message.Context.Edit", hash: 0x6ad46a894110d4ea) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum selectAreaControl {
        static var dimensionOriginal: String { Localization.translate(key: "SelectAreaControl.Dimension.Original", hash: 0x3274f17b5aa7bb4f) }
        static var dimensionSquare: String { Localization.translate(key: "SelectAreaControl.Dimension.Square", hash: 0x5450a095f9622d55) }
    }

    enum storiesHooksInstall {
        static var addressPlaceholder: String { Localization.translate(key: "StoriesHooksInstall.AddressPlaceholder", hash: 0x63e6b7938afb2eb6) }
        static var largeThumbnail: String { Localization.translate(key: "StoriesHooksInstall.LargeThumbnail", hash: 0x9c98b35681827def) }
        static var linkLabelPlaceholder: String { Localization.translate(key: "StoriesHooksInstall.LinkLabelPlaceholder", hash: 0x4308cc331027b57a) }
        static var loadingPreview: String { Localization.translate(key: "StoriesHooksInstall.LoadingPreview", hash: 0xaa0399fb97316bc5) }
        static var previewBelowLink: String { Localization.translate(key: "StoriesHooksInstall.PreviewBelowLink", hash: 0xf96e13c04ce8f1fe) }
        static var showWebpagePreview: String { Localization.translate(key: "StoriesHooksInstall.ShowWebpagePreview", hash: 0xc43757b2669f299f) }
        static var storyLink: String { Localization.translate(key: "StoriesHooksInstall.StoryLink", hash: 0x8fcbb68a6866334e) }
    }

    enum video {
        static var qualityAuto: String { Localization.translate(key: "Video.Quality.Auto", hash: 0xf955935bf4734429) }
    }

    enum voiceOver {
        static var commonAdd: String { Localization.translate(key: "VoiceOver.Common.Add", hash: 0xd5d021055423d118) }
        static var commonAspectRatio: String { Localization.translate(key: "VoiceOver.Common.AspectRatio", hash: 0xeabd043366e0cc0e) }
        static var commonCancel: String { Localization.translate(key: "VoiceOver.Common.Cancel", hash: 0x80d05453abbc7f4d) }
        static var commonClear: String { Localization.translate(key: "VoiceOver.Common.Clear", hash: 0xfc9107667331cd1c) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonColor: String { Localization.translate(key: "VoiceOver.Common.Color", hash: 0xd6d69341e4f94660) }
        static var commonCrop: String { Localization.translate(key: "VoiceOver.Common.Crop", hash: 0xa082b611cf9e57e6) }
        static var commonDone: String { Localization.translate(key: "VoiceOver.Common.Done", hash: 0x1e5c550b4fcd195b) }
        static var commonDraw: String { Localization.translate(key: "VoiceOver.Common.Draw", hash: 0x829ad2e280acd248) }
        static var commonFlip: String { Localization.translate(key: "VoiceOver.Common.Flip", hash: 0x910d5f631a7b5cb8) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonPause: String { Localization.translate(key: "VoiceOver.Common.Pause", hash: 0x7d79834c965487b8) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonPlay: String { Localization.translate(key: "VoiceOver.Common.Play", hash: 0x18fafe915ff1e13a) }
        static var commonRedo: String { Localization.translate(key: "VoiceOver.Common.Redo", hash: 0xe64542c6f194bd76) }
        static var commonReset: String { Localization.translate(key: "VoiceOver.Common.Reset", hash: 0xdcb6dec5c7911065) }
        static var commonResize: String { Localization.translate(key: "VoiceOver.Common.Resize", hash: 0xfd570723aa24ae6c) }
        static var commonRotate: String { Localization.translate(key: "VoiceOver.Common.Rotate", hash: 0x61ed6393be78f496) }
        static var commonUndo: String { Localization.translate(key: "VoiceOver.Common.Undo", hash: 0x6f05797b8a4a47ae) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
        static var imageEditorBrushSize: String { Localization.translate(key: "VoiceOver.ImageEditor.BrushSize", hash: 0x97108bb0392f6906) }
        static var imageEditorEyedropper: String { Localization.translate(key: "VoiceOver.ImageEditor.Eyedropper", hash: 0xa9ca35d3b0d65f5e) }
        static var imageEditorHexColor: String { Localization.translate(key: "VoiceOver.ImageEditor.HexColor", hash: 0xc00c43d9c61e6559) }
        static var imageEditorHue: String { Localization.translate(key: "VoiceOver.ImageEditor.Hue", hash: 0xc31ef76fb3cc1e18) }
        static var imageEditorOpacity: String { Localization.translate(key: "VoiceOver.ImageEditor.Opacity", hash: 0x62cee4b335e448ad) }
        static var imageEditorShade: String { Localization.translate(key: "VoiceOver.ImageEditor.Shade", hash: 0x2ae617746368d6b7) }
        static func imageEditorShadeOf(_ p1: String, _ p2: Int, _ p3: Int) -> String { Localization.translate(key: "VoiceOver.ImageEditor.ShadeOf", hash: 0x57f6afdbbb858f73, [p1, p2, p3]) }
    }
}

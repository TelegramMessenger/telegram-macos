import Cocoa
import AlertsUI
import LockdownDialogs
import AudioPlayerCore
import CaptureExclusion
import DocumentXPC
import FilePanels
import HiddenChats
import InstantPageRendering
import LockdownMode
import SecureIdUtils
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import GalleryUI
import LocalAnimations
import AudioPlayerUI
import ExternalVideoUtils

extension MediaPlaybackControlCenter: @retroactive GalleryMediaPlaybackControl {}
extension LoomPeerAvatars: @retroactive GalleryPeerAvatars {}

func galleryInstantMedia(_ media: InstantPageMedia) -> GalleryInstantMedia {
    return GalleryInstantMedia(index: media.index, media: media.media, webpage: media.webpage, url: media.url.map(AnyHashable.init), caption: media.caption, credit: media.credit)
}

func gallerySecureIdDocument(_ value: SecureIdDocumentValue) -> GallerySecureIdDocument {
    return GallerySecureIdDocument(resource: value.document.resource, documentIdHashValue: value.document.id.hashValue, context: value.context, stableId: value.stableId, rawDocument: value.document, isRawEqual: { other in
        guard let other = other as? SecureIdVerificationDocument else {
            return false
        }
        return value.document.isEqual(to: other)
    })
}

func installGalleryUIHooks() {
    var hooks = GalleryHooks(executeLink: { link, afterComplete in
        if let link = link as? inAppLink {
            if case .hashtag = link {
                execute(inapp: link)
            } else {
                execute(inapp: link, afterComplete: afterComplete)
            }
        }
    }, pauseGlobalAudio: { context in
        guard let context = context as? AccountContext else {
            return false
        }
        if let pauseMusic = context.sharedContext.getAudioPlayer()?.pause() {
            return pauseMusic
        }
        return false
    }, resumeGlobalAudio: { context in
        guard let context = context as? AccountContext else {
            return
        }
        _ = context.sharedContext.getAudioPlayer()?.play()
    }, makeRateMenuItem: { volume, minValue, maxValue, midValue, didUpdateValue in
        return SliderContextMenuItem(volume: volume, minValue: minValue, maxValue: maxValue, midValue: midValue, drawable: MenuAnimation.menu_speed, drawable_muted: MenuAnimation.menu_speed, didUpdateValue)
    }, isExternalVideoPlayable: { content in
        return ExternalVideoLoader.isPlayable(content)
    }, fetchExternalVideo: { content in
        return sharedVideoLoader.fetch(for: content).start()
    }, externalVideoStream: { content in
        return sharedVideoLoader.status(for: content) |> `catch` { _ in return .complete() } |> mapToSignal { status -> Signal<String, NoError> in
            if let status = status, case let .loaded(video) = status {
                return .single(video.stream)
            }
            return .complete()
        }
    })
    hooks.makeMediaPlaybackControl = {
        MediaPlaybackControlCenter()
    }
    hooks.documentPreviewFormat = { ext, mimeType in
        DocumentFilePreview.format(extension: ext, mimeType: mimeType)
    }
    hooks.prepareDocumentPreview = { url, format, completion in
        let cancellation = DocumentFilePreview.prepareDocument(at: url, formatHint: format, completion: completion)
        return { cancellation.cancel() }
    }
    hooks.riskyFilesLockdownAllows = {
        LockdownMode.effectiveRule(for: .riskyFiles) == .allow
    }
    hooks.riskyFilesLockdownBlocks = {
        LockdownMode.effectiveRule(for: .riskyFiles) == .never
    }
    hooks.confirmRiskyFilesLockdown = { window, title, information, action, blockedInformation, completion in
        confirmLockdownCategory(for: window, category: .riskyFiles, title: title, information: information, action: action, blockedInformation: blockedInformation, useLoomCaption: true, completion: completion)
    }
    hooks.instantPageMedias = { webpage in
        instantPageMedias(for: webpage).map(galleryInstantMedia)
    }
    hooks.savePanel = { file, ext, window in
        savePanel(file: file, ext: ext, for: window)
    }
    hooks.opensWithoutHistory = { context, peerId in
        HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId)
    }
    hooks.addCaptureExclusion = { context, window, view in
        guard let manager = accountCaptureExclusionManager(for: context) else {
            return nil
        }
        let token = manager.addExclusion(for: window, view: view)
        return { [weak window] in
            guard let window else {
                return
            }
            manager.removeExclusion(token, for: window)
        }
    }
    hooks.reapplyCaptureExclusion = { context, window in
        accountCaptureExclusionManager(for: context)?.forceReapply(for: window)
    }
    hooks.makePeerAvatars = { account, fallback, placeholderFont in
        LoomPeerAvatars(account: account, fallback: fallback, placeholderFont: placeholderFont)
    }
    hooks.peerAvatarName = { peerId in
        LoomPeerAvatars.name(peerId)
    }
    GalleryHooks.install(hooks)
}

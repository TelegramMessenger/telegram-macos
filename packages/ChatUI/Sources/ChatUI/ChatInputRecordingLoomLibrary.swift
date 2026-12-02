import Cocoa
import TGUIKit
import AppAnalytics
import MediaRecorderUI
import LoomCore
import LoomTelegram

enum ChatInputRecordingLoomLibrary {
    static func make(_ panel: @escaping () -> ChatInputRecordingPanel?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputRecording])
        libraries.implementAction("chatInputRecording.delete") { _, _ in
            guard let panel = panel() else { return }
            if panel.isTranscribing {
                panel.chatInteraction.voiceTranscription?.perform(.cancel)
            } else {
                panel.discardRecording()
            }
        }
        libraries.implementAction("chatInputRecording.play") { _, _ in
            panel()?.previewPlayer?.toggle()
        }
        libraries.implementAction("chatInputRecording.seek") { _, _ in
            panel()?.performSeek()
        }
        libraries.implementAction("chatInputRecording.trimCommit") { args, _ in
            guard let panel = panel(), panel.trimDuration >= RecordingTrimGeometry.trimmableDuration, panel.trimEnabled else { return }
            panel.updateTrim(panel.trimRange, updatedEnd: args.first == .bool(true), applied: true)
        }
        libraries.implementAction("chatInputRecording.trimDrag") { args, _ in
            let isEnd = args.first == .bool(true)
            let dx = CGFloat(args.count > 1 ? args[1].asDouble ?? 0 : 0)
            let ended = args.count > 2 && args[2] == .bool(true)
            panel()?.moveTrim(isEnd: isEnd, dx: dx, ended: ended)
        }
        libraries.implementAction("chatInputRecording.round") { args, _ in
            guard let panel = panel() else { return }
            let id = args.first?.asString ?? ""
            if id == "pause" {
                panel.togglePause()
            } else if id == "once" {
                panel.toggleViewOnce()
            } else if id == "transcribe" {
                guard !panel.isTranscribing else { return }
                if panel.isPaused {
                    panel.transcribeToComposer()
                } else {
                    panel.startTranscribing()
                }
            }
        }
        libraries.implementAction("chatInputRecording.menu") { args, _ in
            guard let panel = panel(), let overlayScreen = panel.overlayScreen else { return }
            let id = args.first?.asString ?? ""
            if id == "transcribe" || (id == "blob" && panel.canTranscribe) {
                ChatInputGlassDrag.showMenu(panel.chatInteraction.voiceTranscription?.languageMenu(recordedAudio: panel.isPaused), screen: overlayScreen)
            }
        }
        return libraries
    }
}

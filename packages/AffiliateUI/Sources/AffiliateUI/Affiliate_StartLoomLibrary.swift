import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import Localization
import ModalAlerts
import ObjcUtils
import LoomCore
import LoomTelegram
import LoomUI

enum Affiliate_StartLoomLibrary {
    static let lifetime = Int(Int32.max)

    static func record(_ program: TelegramStarRefProgram?) -> Value {
        let commission: Int32
        if let program {
            commission = Int32(ceil(mappingRange(Double(program.commissionPermille), 10, 900, 0, 100)))
        } else {
            commission = Int32(ceil(mappingRange(100, 10, 900, 0, 1000)))
        }
        return .record([
            "ready": .bool(true),
            "commission": .int(Int(commission)),
            "minCommission": .int(Int(program?.commissionPermille ?? 0)),
            "duration": .int(Int(program?.durationMonths ?? 3)),
            "minDuration": .int(program.map { Int($0.durationMonths ?? .max) } ?? 0),
            "hasProgram": .bool(program != nil),
            "ending": .bool(program?.endDate != nil),
        ])
    }

    static func confirmApply(call: LoomCall, present: (@escaping () -> Void, @escaping () -> Void) -> () -> Void, update: @escaping () -> Void) {
        let dismiss = present({
            guard !call.isCancelled else { return }
            update()
            call.reply(.bool(true))
        }, {
            call.reply(.bool(false))
        })
        call.onCancel {
            if Thread.isMainThread {
                dismiss()
            } else {
                DispatchQueue.main.async(execute: dismiss)
            }
        }
    }

    private static func makeApplyConfirmation(commission: Int32, duration: Int32, updatesProgram: Bool) -> ModalAlertData {
        let localizedDuration = duration < 12 ? L.timer.months(Int(duration)) : duration == .max ? L.affiliateProgram.durationLifetime : L.timer.years(Int(duration))
        let rows: [ModalAlertData.TableRow] = [
            .init(title: L.affiliateSetup.alertApplySectionCommission, value: "\(commission.decemial)%", valueLineLimit: 1),
            .init(title: L.affiliateSetup.alertApplySectionDuration, value: localizedDuration, titleLineLimit: 1, valueLineLimit: 1),
        ]
        return ModalAlertData(title: L.affiliateSetup.alertApplyTitle, info: L.affiliateSetup.alertApplyText, description: nil,
                              ok: updatesProgram ? L.affiliateSetup.update : L.affiliateSetup.start, options: [],
                              mode: .confirm(text: L.modal.cancel, isThird: false), footer: ModalAlertData.Footer.table(id: "footer", rows: rows))
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, starRefProgram: TelegramStarRefProgram?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.affiliateStart])
        func window(_ call: LoomCall) -> Window {
            ((call.origin as? NSView)?.window as? Window) ?? context.window
        }
        var attachedMedia = false
        libraries.implementSource("affiliateStart.state") { _, call, update in
            if !attachedMedia, let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                attachedMedia = true
                let fallback = screen.media
                screen.media = { element, changed in
                    AffiliateLoomLibrary.media(element, changed) ?? fallback?(element, changed)
                }
            }
            update(record(starRefProgram))
            return {}
        }
        libraries.implementAction("affiliateStart.apply") { args, call in
            guard args.count == 3 else { return }
            let event = args[0].text
            let window = window(call)
            let endDate = starRefProgram?.endDate ?? 0
            guard endDate == 0 || endDate < context.timestamp else {
                alert(for: window, info: L.affiliate.programStartDelay(stringForFullDate(timestamp: endDate)))
                return
            }
            let commission = Int32(mappingRange(Double(args[1].asInt ?? 0), 0, 1000, 10, 900))
            let duration = Int32(clamping: args[2].asInt ?? 3)
            let data = makeApplyConfirmation(commission: commission, duration: duration, updatesProgram: starRefProgram != nil)
            showModalAlert(for: window, data: data, completion: { _ in
                _ = context.engine.peers.updateStarRefProgram(id: peerId, program: (commission, duration == .max ? nil : duration)).start()
                showModalText(for: window, text: L.affiliateSetup.toastStartedText)
                call.send(event, [])
            })
        }
        libraries.implementAsync("affiliateStart.apply") { args, call in
            guard args.count == 2 else { call.reply(.bool(false)); return }
            let window = window(call)
            let endDate = starRefProgram?.endDate ?? 0
            guard endDate == 0 || endDate < context.timestamp else {
                alert(for: window, info: L.affiliate.programStartDelay(stringForFullDate(timestamp: endDate)))
                call.reply(.bool(false))
                return
            }
            let commission = Int32(mappingRange(Double(args[0].asInt ?? 0), 0, 1000, 10, 900))
            let duration = Int32(clamping: args[1].asInt ?? 3)
            let data = makeApplyConfirmation(commission: commission, duration: duration, updatesProgram: starRefProgram != nil)
            confirmApply(call: call, present: { confirm, cancel in
                showDismissableModalAlert(for: window, data: data, completion: { _ in confirm() }, cancel: cancel, onDeinit: cancel)
            }, update: {
                _ = context.engine.peers.updateStarRefProgram(id: peerId, program: (commission, duration == .max ? nil : duration)).start()
                showModalText(for: window, text: L.affiliateSetup.toastStartedText)
            })
        }
        libraries.implementAction("affiliateStart.end") { _, call in
            let window = window(call)
            _ = context.engine.peers.updateStarRefProgram(id: peerId, program: nil).start()
            showModalText(for: window, text: L.affiliateSetup.toastTerminatedText, title: L.affiliateSetup.toastTerminatedTitle)
        }
        libraries.implementAction("affiliateStart.viewExisting") { _, _ in
            if let controller = Affiliate_PeerController(context: context, peerId: peerId, onlyDemo: true) {
                context.bindings.rootNavigation().push(controller)
            }
        }
        return libraries
    }
}

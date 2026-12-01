import Foundation
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import DocumentXPC
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramIconsTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AppAnalytics



private final class Arguments {
    let context: any AccountContextProtocol
    init(context: any AccountContextProtocol) {
        self.context = context
    }
}

private func entries(vCard: DocumentContact, contact: TelegramMediaContact, arguments: Arguments) -> [InputDataEntry] {
    
    var entries: [InputDataEntry] = []
    var sectionId:Int32 = 0
    
    func getLabel(_ key: String) -> String {
        
        switch key {
        case "_$!<HomePage>!$_":
            return strings().contactInfoURLLabelHomepage
        case "_$!<Home>!$_":
            return strings().contactInfoPhoneLabelHome
        case "_$!<Work>!$_":
            return strings().contactInfoPhoneLabelWork
        case "_$!<Mobile>!$_":
            return strings().contactInfoPhoneLabelMobile
        case "_$!<Main>!$_":
            return strings().contactInfoPhoneLabelMain
        case "_$!<HomeFax>!$_":
            return strings().contactInfoPhoneLabelHomeFax
        case "_$!<WorkFax>!$_":
            return strings().contactInfoPhoneLabelWorkFax
        case "_$!<Pager>!$_":
            return strings().contactInfoPhoneLabelPager
        case "_$!<Other>!$_":
            return strings().contactInfoPhoneLabelOther
        default:
            return strings().contactInfoPhoneLabelOther
        }
    }
    
    entries.append(.sectionId(sectionId, type: .customModern(10)))
    sectionId += 1
    
    
    struct Item : Equatable {
        let label: String
        let text: String
        let identifier: String
    }
    
    var labels:[Item] = []
    
    for field in vCard.fields where field.kind != .social && field.kind != .instantMessage {
        labels.append(.init(label: getLabel(field.label ?? ""), text: field.value, identifier: field.identifier))
    }
    
    if !vCard.organizationName.isEmpty {
        labels.append(.init(label: strings().contactInfoJob, text: vCard.organizationName, identifier: "job_company"))
    }
    
    if !vCard.jobTitle.isEmpty {
        labels.append(.init(label: strings().contactInfoTitle, text: vCard.jobTitle, identifier: "job_title"))
    }
        
    
    if let birthday = vCard.birthday, let date = Calendar.current.date(from: birthday) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
        labels.append(.init(label: strings().contactInfoBirthdayLabel, text: dateFormatter.string(from: date), identifier: "birthday"))
    }
    
    for field in vCard.fields where field.kind == .social || field.kind == .instantMessage {
        labels.append(.init(label: field.label ?? "", text: field.value, identifier: field.identifier))
    }
    
    for (i, label) in labels.enumerated() {
        let viewType = bestGeneralViewType(labels, for: i)
        entries.append(InputDataEntry.custom(sectionId: sectionId, index: 0, value: .none, identifier: InputDataIdentifier("_id\(label.identifier)"), equatable: .init(label), comparable: nil, item: { initialSize, stableId -> TableRowItem in
            return ChatPanelsHooks.shared.makeTextAndLabelItem(initialSize, stableId, label.label, strings().contextCopy, label.text, arguments.context, viewType, true, { 
                copyToClipboard(label.text)
                showModalText(for: arguments.context.window, text: strings().shareLinkCopied)
            })
        }))
    }
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    

    return entries
}


public func VCardModalController(context: any AccountContextProtocol, vCard: DocumentContact, contact: TelegramMediaContact, updates: Signal<DocumentContact, NoError>? = nil, onClose: @escaping () -> Void = {}) -> InputDataModalController {

    precondition(vCard.isValid)

    let arguments = Arguments(context: context)
    
    let signal = (updates ?? .single(vCard)) |> deliverOnPrepareQueue |> map { vCard in
        return InputDataSignalValue(entries: entries(vCard: vCard, contact: contact, arguments: arguments))
    }
    let name = isNotEmptyStrings([contact.firstName + (!contact.firstName.isEmpty ? " " : "") + contact.lastName])

    
    let controller = InputDataController(dataSignal: signal, title: name)
    controller.analyticsScreen = .chatContactCard
    
    controller.onDeinit = onClose
    controller.didDisappear = { _ in onClose() }

    let modalInteractions = ModalInteractions(acceptTitle: strings().modalOK, accept: { [weak controller] in
        _ = controller?.returnKeyAction()
    }, singleButton: true)
    
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions)
    
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modalController] in
        modalController?.close()
    })
    
    controller.validateData = { [weak modalController] _ in
    
        modalController?.close()
        return .none
    }
    
    
    return modalController
}

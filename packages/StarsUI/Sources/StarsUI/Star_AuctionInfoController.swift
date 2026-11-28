import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AvatarUI
import AlertsUI
import TelegramMediaUtils
import TelegramMedia
import LocalAnimations
import CurrencyFormat
import PremiumStatusUI
import SceneEffects
import DustLayer
import InAppPurchaseManager
import ObjcUtils
import PremiumUI
import CalendarUtils
import DateUtils
import LokiRng
import FoundationUtils
import InputView
import InputTextView
import AppAnalytics

private final class Arguments {
    public let context: (any AccountContextProtocol)
    public init(context: (any AccountContextProtocol)) {
        self.context = context
    }
}

private struct State : Equatable {
}


private final class RowItem : GeneralRowItem {
    
    public let context: (any AccountContextProtocol)
    public let headerLayout: TextViewLayout
    public let gift: StarGift.Gift
    
    public let options: [OptionsListView.Option]

    public init(_ initialSize: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol), gift: StarGift.Gift) {
        self.context = context
        self.gift = gift
        
        let headerText = NSMutableAttributedString()
        headerText.append(
            string: strings().starAuctionInfoTitle,
            color: theme.colors.text,
            font: .medium(.header)
        )
        headerText.append(string: "\n")
        headerText.append(
            string: strings().starAuctionInfoSubtitle,
            color: theme.colors.grayText,
            font: .normal(.text)
        )

        self.headerLayout = .init(headerText, alignment: .center)
        self.headerLayout.measure(width: initialSize.width - 40)

        var options: [OptionsListView.Option] = []

        let dropSize: Int32 = gift.auctionGiftsPerRound ?? 50

        options.append(
            .init(
                image: TelegramThemeHooks.shared.image(.iconAuctionInfoOption1).precomposed(theme.colors.accent),
                header: .init(
                    .initialize(
                        string: strings().starAuctionInfoTopBidders(Int(dropSize)),
                        color: theme.colors.text,
                        font: .medium(.text)
                    )
                ),
                text: .init(
                    .initialize(
                        string: strings().starAuctionInfoTopBiddersDescription(Int(dropSize), Int(dropSize)),
                        color: theme.colors.grayText,
                        font: .normal(.text)
                    )
                ),
                width: initialSize.width - 40
            )
        )

        options.append(
            .init(
                image: TelegramThemeHooks.shared.image(.iconAuctionInfoOption2).precomposed(theme.colors.accent),
                header: .init(
                    .initialize(
                        string: strings().starAuctionInfoBidCarryover,
                        color: theme.colors.text,
                        font: .medium(.text)
                    )
                ),
                text: .init(
                    .initialize(
                        string: strings().starAuctionInfoBidCarryoverDescription(Int(dropSize)),
                        color: theme.colors.grayText,
                        font: .normal(.text)
                    )
                ),
                width: initialSize.width - 40
            )
        )

        options.append(
            .init(
                image: TelegramThemeHooks.shared.image(.iconAuctionInfoOption3).precomposed(theme.colors.accent),
                header: .init(
                    .initialize(
                        string: strings().starAuctionInfoMissedBidders,
                        color: theme.colors.text,
                        font: .medium(.text)
                    )
                ),
                text: .init(
                    .initialize(
                        string: strings().starAuctionInfoMissedBiddersDescription,
                        color: theme.colors.grayText,
                        font: .normal(.text)
                    )
                ),
                width: initialSize.width - 40
            )
        )

        self.options = options

        super.init(initialSize, stableId: stableId, viewType: .legacy)
    }
    
    public override var height: CGFloat {
        var height: CGFloat = 100
        height += 20
        height += headerLayout.layoutSize.height
        height += 20
        height += OptionsListView.height(options: options, spacing: 20) + 20
        
        return height
    }
    
    override var accessibilityLabel: String? {
        return strings().starAuctionInfoTitle
    }
    
    public override func viewClass() -> AnyClass {
        return RowView.self
    }
}

private final class RowView: GeneralContainableRowView {
    
    
    private let stickerView = StarsHooks.shared.makeStickerView(NSMakeRect(0, 0, 100, 100))
    private let headerView = TextView()
    
    
    private let optionsView = OptionsListView(frame: .zero)
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(headerView)
        self.addSubview(stickerView)
        
        addSubview(optionsView)
        
        headerView.isSelectable = false
        
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func layout() {
        super.layout()
        stickerView.centerX(y: 0)
        headerView.centerX(y: stickerView.frame.maxY + 20)
        
        optionsView.centerX(y: headerView.frame.maxY + 20)
                
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? RowItem else {
            return
        }
        
        headerView.update(item.headerLayout)
        
        (stickerView as? StarsStickerView)?.updateStarsSticker(file: item.gift.file, size: NSMakeSize(100, 100), context: item.context, colors: [], playback: .standard, animated: animated)
        
        
        
        optionsView.spacing = 20
        optionsView.update(options: item.options)
        
        
        needsLayout = true
    }
}


private let _id_header = InputDataIdentifier("_id_header")

private func entries(_ state: State, arguments: Arguments, gift: StarGift.Gift) -> [InputDataEntry] {
    var entries:[InputDataEntry] = []
    
    var sectionId:Int32 = 0
    let index: Int32 = 0
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
  
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
        return RowItem(initialSize, stableId: stableId, context: arguments.context, gift: gift)
    }))
    
    entries.append(.sectionId(sectionId, type: .customModern(10)))
    sectionId += 1
    
    return entries
}
public func Star_AuctionInfoController(context: (any AccountContextProtocol), gift: StarGift.Gift, ok:@escaping()->Void = { }) -> InputDataModalController {

    let actionsDisposable = DisposableSet()

    let initialState = State()
    
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let _: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify (f))
    }

    let arguments = Arguments(context: context)
    
    var close:(()->Void)? = nil
    
    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments, gift: gift))
    }
    
    let controller = InputDataController(dataSignal: signal, title: "")
    controller.analyticsScreen = .giftsAuctionAbout
    
    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    let modalInteractions = ModalInteractions(acceptTitle: strings().monetizationIntroUnderstood, accept: {
        close?()
        ok()
    }, singleButton: true, customTheme: {
        .init(background: theme.colors.background, grayForeground: theme.colors.background, activeBackground: theme.colors.background, listBackground: theme.colors.background)
    })
    
    
    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(340, 0))
    
    
    close = { [weak modalController] in
        modalController?.close()
    }
    
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modalController] in
        modalController?.close()
    })
    
    controller.getBackgroundColor = {
        theme.colors.background
    }
    
    return modalController
}

import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AvatarUI
import AlertsUI
import LocalAnimations
import SceneEffects
import ObjcUtils
import InlineStickerLayer
import AppAnalytics

private final class HeaderItem : GeneralRowItem {
    fileprivate let program: AffiliateProgram
    fileprivate let peer: EnginePeer
    fileprivate let arguments: Arguments
    fileprivate let headerLayout: TextViewLayout
    fileprivate let infoLayout: TextViewLayout
    public init(_ initialSize: NSSize, stableId: AnyHashable, program: AffiliateProgram, peer: EnginePeer, arguments: Arguments) {
        self.program = program
        self.peer = peer
        self.arguments = arguments
        
        let localizedDuration = program.duration < 12 ? strings().timerMonthsOther(Int(program.duration)) : program.duration == .max ? strings().affiliateProgramDurationLifetime : strings().timerYearsOther(Int(program.duration / 12))

        
        self.headerLayout = .init(.initialize(string: strings().affiliateProgramJoinTitle, color: theme.colors.text, font: .medium(.header)), maximumNumberOfLines: 1)
                
        self.infoLayout = .init(.initialize(string: strings().affiliateProgramJoinSubtitle(program.peer._asPeer().displayTitle, "\(program.commission.decemial)%", localizedDuration), color: theme.colors.text, font: .normal(.text)).detectBold(with: .medium(.text)), alignment: .center)
        
        super.init(initialSize, stableId: stableId)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        infoLayout.measure(width: blockWidth - 40)
        headerLayout.measure(width: blockWidth - 40)
        
        return true
    }
    
    public override var height: CGFloat {
        return 20 + 80 + 20 + headerLayout.layoutSize.height + 10 + infoLayout.layoutSize.height
    }
    
    public override func viewClass() -> AnyClass {
        return HeaderItemView.self
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(headerLayout.attributedString)
    }

    override var accessibilityValue: String? {
        let info = TGUIKitAccessibility.spokenText(infoLayout.attributedString)
        return info.isEmpty ? nil : info
    }
}

private final class HeaderItemView : GeneralRowView {
    
    
    private final class PeerView: Control {
        private let avatarView = AvatarControl(font: .avatar(13))
        private let nameView: TextView = TextView()
        
        private var select: ImageView?
        public required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(avatarView)
            addSubview(nameView)
            
            avatarView.userInteractionEnabled = false
            
            nameView.userInteractionEnabled = false
            self.avatarView.setFrameSize(NSMakeSize(26, 26))
            
            layer?.cornerRadius = 12.5
        }
        
        public required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        public func set(_ peer: EnginePeer, sendas: [SendAsPeer], _ context: (any AccountContextProtocol), maxWidth: CGFloat) {
            self.avatarView.setPeer(account: context.account, peer: peer._asPeer())
            
            let nameLayout = TextViewLayout(.initialize(string: peer._asPeer().displayTitle, color: sendas.isEmpty ? theme.colors.text : theme.colors.accent, font: .normal(.title)), maximumNumberOfLines: 1)
            nameLayout.measure(width: maxWidth)
            
            nameView.update(nameLayout)
            
            self.userInteractionEnabled = !sendas.isEmpty
            self.scaleOnClick = true
            
            if !sendas.isEmpty {
                let current: ImageView
                if let view = self.select {
                    current = view
                } else {
                    current = ImageView()
                    current.isAccessibilityDecorative = true
                    self.select = current
                    addSubview(current)
                }
                current.image = TelegramThemeHooks.shared.image(.iconAffiliateExpand).precomposed(theme.colors.accent)
                current.sizeToFit()
            } else if let select {
                performSubviewRemoval(select, animated: false)
                self.select = nil
            }
            
            if !sendas.isEmpty {
                self.contextMenu = {
                    let menu = ContextMenu()
                    for senda in sendas {
                        menu.addItem(ContextSendAsMenuItem(peer: senda, context: context, isSelected: true))
                    }
                    return menu
                }
            } else {
                self.contextMenu = nil
            }

            setFrameSize(NSMakeSize(avatarView.frame.width + 10 + nameLayout.layoutSize.width + 10 + (sendas.isEmpty ? 0 : 16), 26))
            
            self.background = sendas.isEmpty ? theme.colors.grayForeground : theme.colors.accent.withAlphaComponent(0.2)
        }
        
        public override func layout() {
            super.layout()
            nameView.centerY(x: self.avatarView.frame.maxX + 10, addition: -1)
            
            if let select {
                select.centerY(x: nameView.frame.maxX + 4)
            }
        }
    }
    
    
    private let fromPeer = AvatarControl(font: .avatar(20))
    private let toPeer = AvatarControl(font: .avatar(20))
    private let next = ImageView()
    private let container = View()
    private let badge: ImageView = ImageView()
    
    private let header = TextView()
    private let dismiss = ImageButton()
    private let info = TextView()
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        container.addSubview(fromPeer)
        container.addSubview(toPeer)
        container.addSubview(next)
        container.addSubview(badge)
        addSubview(container)
        next.isAccessibilityDecorative = true
        badge.isAccessibilityDecorative = true
        
        header.userInteractionEnabled = false
        header.isSelectable = false
        
        info.userInteractionEnabled = false
        info.isSelectable = false
        
        addSubview(header)
        addSubview(info)
        addSubview(dismiss)
        
        fromPeer.setFrameSize(NSMakeSize(80, 80))
        toPeer.setFrameSize(NSMakeSize(80, 80))
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? HeaderItem else {
            return
        }
        
        container.layer?.masksToBounds = false
        
        dismiss.set(image: theme.icons.glass_close, for: .Normal)
        dismiss.setAccessibilityLabel(strings().voiceOverCommonClose)
        dismiss.setGlassEffect(size: NSMakeSize(36, 36))
        dismiss.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
        dismiss.scaleOnClick = true
        
        dismiss.setSingle(handler: { [weak item] _ in
            item?.arguments.close()
        }, for: .Click)
        
        next.image = TelegramThemeHooks.shared.image(.iconAffiliateChevron).precomposed(theme.colors.grayIcon)
        next.sizeToFit()
        
        badge.image = generateImage(NSMakeSize(35, 35), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(theme.colors.background.cgColor)
            ctx.round(size, size.width / 2)
            ctx.fill(size.bounds)
            
            let image = TelegramThemeHooks.shared.image(.iconAffiliateBadge).precomposed()
            
            ctx.draw(image, in: size.bounds.focus(image.systemSize))
        })
        badge.sizeToFit()
        
        fromPeer.setPeer(account: item.arguments.context.account, peer: item.program.peer._asPeer())
        toPeer.setPeer(account: item.arguments.context.account, peer: item.peer._asPeer())
        container.setFrameSize(NSMakeSize(fromPeer.frame.width + toPeer.frame.width + 40, 80))
        
        info.update(item.infoLayout)
        header.update(item.headerLayout)

    }
    
    public override func layout() {
        super.layout()
        container.centerX(y: 20)
        fromPeer.centerY(x: 0)
        next.center()
        toPeer.centerY(x: container.frame.width - toPeer.frame.width)
        
        dismiss.setFrameOrigin(NSMakePoint(10, 10))
        
        header.centerX(y: container.frame.maxY + 20)
        info.centerX(y: header.frame.maxY + 10)
        
        badge.setFrameOrigin(NSMakePoint(toPeer.frame.maxX - badge.frame.width, toPeer.frame.height - badge.frame.height))
    }
}


public struct AffiliateProgram : Equatable {
    public struct Connected : Equatable {
        public var url: String
        public var revenue: Int64
        public var participants: Int64
        public init(url: String, revenue: Int64, participants: Int64) {
            self.url = url
            self.revenue = revenue
            self.participants = participants
        }
    }
    public var peer: EnginePeer
    public var commission: Int32
    public var commission2: Int32
    public var duration: Int32
    public var date: Int32
    public var revenue: StarsAmount
    public var connected: Connected?
    public init(peer: EnginePeer, commission: Int32, commission2: Int32, duration: Int32, date: Int32, revenue: StarsAmount, connected: Connected? = nil) {
        self.peer = peer
        self.commission = commission
        self.commission2 = commission2
        self.duration = duration
        self.date = date
        self.revenue = revenue
        self.connected = connected
    }
}

extension AffiliateProgram {
    public init(_ starRefProgram: TelegramStarRefProgram, peer: EnginePeer) {
        self.init(peer: peer, commission: starRefProgram.commissionPermille, commission2: 0, duration: starRefProgram.durationMonths ?? .max, date: 0, revenue: starRefProgram.dailyRevenuePerUser ?? .zero)
    }
    public init(_ program: EngineSuggestedStarRefBotsContext.Item) {
        self.init(peer: program.peer, commission: program.program.commissionPermille, commission2: 0, duration: program.program.durationMonths ?? .max, date: 0, revenue: program.program.dailyRevenuePerUser ?? .zero)
    }
}



private final class Arguments {
    public let context: (any AccountContextProtocol)
    public let close:()->Void
    public let join:()->Void
    public init(context: (any AccountContextProtocol), close:@escaping()->Void, join:@escaping()->Void) {
        self.close = close
        self.context = context
        self.join = join
    }
}

private struct State : Equatable {
    public var program: AffiliateProgram
    public var peer: EnginePeer?
}


private let _id_button = InputDataIdentifier("_id_button")

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries:[InputDataEntry] = []
    
    var sectionId:Int32 = 0
    var index: Int32 = 0

    // entries
    
    if let peer = state.peer {
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: .init("header"), equatable: .init(state), comparable: nil, item: { initialSize, stableId in
            return HeaderItem(initialSize, stableId: stableId, program: state.program, peer: peer, arguments: arguments)
        }))
    }
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    
    _ = strings().affiliateSetupAlertApplyText;
    
    var rows: [InputDataTableBasedItem.Row] = []
    
    if let user = state.program.peer._asPeer() as? TelegramUser, let count = user.subscriberCount {
        rows.append(.init(left: .init(.initialize(string: strings().affiliateProgramMonthlyText, color: theme.colors.text, font: .normal(.text))), right: .init(name: .init(.initialize(string: count.formattedWithSeparator, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1))))
    }
    
    let revenueAttr = NSMutableAttributedString()
    revenueAttr.append(string: state.program.revenue.stringValue, color: theme.colors.text, font: .normal(.text))
    revenueAttr.append(string: " " + clown, font: .normal(.text))
    revenueAttr.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_new.file), for: clown)
    
    let revenueLayout: TextViewLayout = .init(revenueAttr, maximumNumberOfLines: 1)
    
    let revenueToken = "\u{1}"
    let revenueTitle = strings().affiliateProgramDailyRevenueText(revenueToken).components(separatedBy: revenueToken)[0].trimmingCharacters(in: CharacterSet(charactersIn: ":#* ").union(.whitespaces))
    var revenueRight = InputDataTableBasedItem.Row.Right(name: revenueLayout)
    revenueRight.accessibilityName = "\(state.program.revenue.stringValue) \(strings().voiceOverCommonStars)"
    rows.append(.init(left: .init(.initialize(string: revenueTitle, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1), right: revenueRight))

    
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: .init("stats"), equatable: .init(state), comparable: nil, item: { initialSize, stableId in
        return InputDataTableBasedItem(initialSize, stableId: stableId, viewType: .legacy, rows: rows, context: arguments.context)
    }))
  
    entries.append(.sectionId(sectionId, type: .custom(10)))
    sectionId += 1
    
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_button, equatable: .init(state), comparable: nil, item: { initialSize, stableId in
        return GeneralActionButtonRowItem(initialSize, stableId: stableId, text: strings().affiliateProgramActionJoin, viewType: .legacy, action: arguments.join, inset: .init(left: 10, right: 10))
    }))
    
    
    
    entries.append(.desc(sectionId: sectionId, index: index, text: .markdown(strings().affiliateProgramJoinTerms, linkHandler: { link in
        LinkHooks.shared.openExternalLink(link, false)
    }), data: .init(color: theme.colors.listGrayText, viewType: .legacy, centerViewAlignment: true, alignment: .center)))
    index += 1
    
    
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    
    return entries
}



public func Affiliate_ProgramPreview(context: (any AccountContextProtocol), peerId: PeerId, program: AffiliateProgram, joined:@escaping(AffiliateProgram)->Void) -> InputDataModalController {

    let actionsDisposable = DisposableSet()

    let initialState = State(program: program)
    
    var close:(()->Void)? = nil
    
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify (f))
    }
    
    var getController:(()->ViewController?)? = nil
    
    var window:Window {
        get {
            return getController?()?.window ?? context.window
        }
    }

    actionsDisposable.add(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)).startStrict(next: { peer in
        updateState { current in
            var current = current
            current.peer = peer
            return current
        }
    }))
    
    let arguments = Arguments(context: context, close: {
        close?()
    }, join: {
        let signal = context.engine.peers.connectStarRefBot(id: peerId, botId: program.peer.id)
        
        _ = showModalProgress(signal: signal, for: window).startStandalone(next: { value in
            joined(.init(peer: value.peer, commission: value.commissionPermille, commission2: 0, duration: value.durationMonths ?? .max, date: 0, revenue: .zero, connected: .init(url: value.url, revenue: value.revenue, participants: value.participants)))
        })
        showModalText(for: window, text: strings().affiliateProgramAlertConnected)
        close?()
    })
    
    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }
    
    let controller = InputDataController(dataSignal: signal, title: "")
    controller.analyticsScreen = .affiliateProgram
    
    
    getController = { [weak controller] in
        return controller
    }
    
    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    controller.didLoad = { controller, _ in
        controller.tableView.getBackgroundColor = {
            return theme.colors.background
        }
    }
    
    let modalController = InputDataModalController(controller)
    
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modalController] in
        modalController?.close()
    })
    
    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    
    return modalController
}


/*
 
 */




import ObjcUtils; import Foundation; import FoundationUtils
import InAppSettings; import InputDataUI
import LocalAgent
import LocalAuthentication; import Localization; import LoomAppKit
import LoomCore; import LoomUI
import LoomTelegramAPI
import MtProtoKit
import Postbox; import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore; import TelegramTheme; import TelegramUtils
import ThemeSettings
import WalletContext

typealias AppDataSignal = Signal<LoomAppDataUpdate, NoError>
public typealias AppValueSignal = Signal<Value, NoError>

extension LoomAppDataUpdate { static let emptyUpdate = LoomAppDataUpdate(.null) }
public struct LoomLanguageCatalog {
    let current: String, base: String, rtl: Bool, translations: [(String, [String], String)]
    public init(current: String, base: String, rtl: Bool, translations: [(String, [String], String)]) {
        (self.current, self.base, self.rtl, self.translations) = (current, base, rtl, translations)
    }
}
public struct LoomAppDataAccountHooks {
    public typealias ThemeTile = (theme: ChatTheme, wallpaper: Int, image: String, palette: Value, emoji: String?, sticker: String)
    public typealias ChatThemeCatalog = (tiles: [ThemeTile], wallpaper: Int, appearanceBubbled: Bool, kind: String, more: Bool)
    public typealias ChatThemes = (peer: PeerId, title: String, installed: ChatTheme?, bubbled: Bool,
        state: Signal<(ChatTheme?, Int, Int), NoError>, gifts: UniqueGiftChatThemesContext,
        catalog: (Bool) -> Signal<ChatThemeCatalog, NoError>, resolve: (String) -> ChatTheme?,
        preview: (String, Bool) -> Void, finish: () -> Void, wallpaper: (@escaping () -> Void) -> Void)
    public typealias ModerationOrigin = (begin: () -> AnyObject, observe: (AppValueSignal) -> AppValueSignal, run: (Signal<Void, NoError>) -> Void)
    public typealias Moderation = (channel: TelegramChannel, messages: [MessageId], targets: Set<PeerId>,
                                  allowed: Bool, origin: (PeerId?, [PeerId]) -> ModerationOrigin,
                                  didDelete: (Int) -> Void)
    public typealias Composition = (Bool, Int?, Signal<(Value, InstantPage?), NoError>) -> AppValueSignal
    public var chatThemes: (LoomCall) -> ChatThemes? = { _ in nil }
    public var moderation: (LoomCall) -> Moderation? = { _ in nil }
    public var composeRich: (LoomCall) -> Composition? = { _ in nil }
    public var makePollChart: () -> (StatsGraph?) -> Value = { { _ in .null } }
    public var callEntry: (Message, [Message], Peer, String, [String]) -> Value = { _, _, _, _, _ in .null }
    public var redial: (PeerId, MessageId, GroupCallInfo?) -> Signal<Void, String> = { _, _, _ in .fail("failed") }
    public var newConference: (@escaping () -> Signal<EngineCreatedGroupCall, CreateConferenceCallError>) -> Void = { _ in }
    public var recommendation: (EnginePeer, Int32?) -> Value = { _, _ in .null }
    public var copyPollText: (String, [MessageTextEntity]) -> Void = { _, _ in }
    public var callIdentities: ([FoundPeer], Peer, Peer) -> Value = { _, _, _ in .null }
    public var joinConference: (GroupCallInfo, InternalGroupCallReference) -> Void = { _, _ in }
    public var callLogsDirectory: String?
    public var openMiniApp: (EnginePeer) -> Bool = { _ in false }, languageCatalog: () -> Signal<LoomLanguageCatalog, NoError> = { .never() }
    public var sessionEnvironment: () -> Signal<LoomSessionEnvironment, NoError> = { .never() }
    public var renameDevice: (String, LoomCall) -> Void = { _, _ in }
    public var pickAutoremoveChats: (Int32, @escaping ([PeerId]) -> Signal<Never, NoError>) -> Void = { _, _ in }
    public let present: ([Peer], LoomCall) -> Void
    public var displayEntities: ([MessageTextEntity]) -> Value = { _ in .list([]) }

    public static func balance(_ context: StarsContext?, force: Bool = false) -> Signal<StarsContext.State?, NoError> {
        guard let context else { return .single(nil) }
        return Signal { subscriber in
            context.load(force: force)
            return context.state.start(next: subscriber.putNext)
        }
    }

    public let visibility: Signal<LoomTelegramReadVisibility, NoError>, openPeer: (PeerId, LoomCall) -> Void, openMessage: (MessageId, LoomCall) -> Void
    public let openURL: (String, LoomCall) -> Void, share: (String, LoomCall) -> Void, block: (PeerId, Bool, LoomCall) -> Void
    public var textEntities: (String, Value) -> [MessageTextEntity] = { _, _ in [] }
    public var entityRecords: ([MessageTextEntity], [MediaId: Media]) -> Value = { _, _ in .list([]) }
    public var confirmClearHistory: (PeerId, LoomCall, @escaping (Bool) -> Void) -> Void = { _, _, done in done(true) }
    public var countryFlag: (String) -> String = { _ in "" }
    public typealias AttachmentResources = (@escaping () -> (Bool, CGFloat), @escaping (TelegramMediaFile) -> Signal<String, NoError>, @escaping () -> Void) -> Void
    func dialogs(_ call: LoomCall) -> LoomDialogWindow? { hostObject("dialogs", call) as? LoomDialogWindow }
    public var attachments: (LoomCall) -> ((any LoomAttachmentDraft), AttachmentResources)? = { _ in nil }
    public var artwork: (LoomCall) -> LoomShareArtwork? = { _ in nil }
    public var stickerBrowser: (LoomCall) -> LoomStickerBrowser? = { _ in nil }
    public var emojiWindow: (LoomCall) -> LoomEmojiWindow? = { _ in nil }
    public var emojiCatalog: (LoomCall) -> LoomEmojiCatalog? = { _ in nil }
    public var stickerSets: (LoomCall) -> LoomStickerSets? = { _ in nil }
    public typealias GifMedia = (file: (String) -> TelegramMediaFile?, bind: (String, [String: TelegramMediaFile], Bool) -> Void, request: (String, Disposable?) -> Void, restriction: () -> (Int32, Bool)?)
    public var gifMedia: (LoomCall) -> GifMedia? = { _ in nil }
    public typealias Validation = Signal<BotPaymentValidatedFormInfo, ValidateBotPaymentFormError>
    public typealias Shipping = (source: BotPaymentInvoiceSource, initial: Value, preserve: (Validation) -> Validation,
                                 validated: (Int, BotPaymentRequestedInfo, BotPaymentValidatedFormInfo) -> Void)
    public var savedDialogs: () -> Signal<(EngineChatList, Bool, Value), NoError> = { .complete() }
    public var dialogFields: (EngineChatList.Item) -> LoomRecord = { _ in [:] }
    public typealias Downloads = (entries: Signal<([Message], [Message]), NoError>, query: Signal<String, NoError>,
                                  bind: ([String: Message]) -> Void, file: (Message) -> TelegramMediaFile?,
                                  attributes: (Message, TelegramMediaFile) -> (String, String, Bool, Bool, Bool),
                                  status: (Message, TelegramMediaFile) -> Signal<MediaResourceStatus, NoError>, perform: (String, String) -> Void)
    public var downloads: (LoomCall) -> Downloads? = { _ in nil }, communityDialogs: (LoomCall) -> CommunityDialogs? = { _ in nil }
    public var communityPreview: (Message, Int, EnginePeer) -> Value = { _, _, _ in .null }
    public var pickPeerPhoto: (PeerId, LoomCall, @escaping (Double, String?) -> Void, @escaping () -> Void, @escaping () -> Void) -> Disposable = { _, _, _, _, _ in EmptyDisposable }
    public typealias StarsForm = Signal<BotPaymentForm, BotPaymentFormRequestError>
    public typealias StarInvoice = (source: BotPaymentInvoiceSource, fields: LoomRecord, subscription: (Int64?, EnginePeer)?,
                                    load: (StarsForm) -> StarsForm, merchant: (PeerId, Signal<EnginePeer?, NoError>) -> Signal<EnginePeer?, NoError>,
                                    bind: (Int64?, EnginePeer?, Int64?) -> (String, Int), pay: (LoomCall, (Int64) -> BidPayment) -> Void)
    public typealias PremiumOptions = ([Peer], [PremiumGiftCodeOption], PremiumPromoConfiguration) -> Value
    public typealias PremiumOrder = (recipients: [PeerId], offers: Signal<PremiumOptions, NoError>,
                                     begin: (Int) -> ([PeerId], PremiumGiftCodeOption, Bool)?, finish: () -> Void,
                                     checkout: (BotPaymentInvoiceSource, TelegramMediaInvoice, LoomCall, @escaping (String) -> Void) -> Bool,
                                     purchase: (Int, AppStoreTransactionPurpose, Signal<Bool, NoError>, LoomCall) -> Signal<String, NoError>)
    public typealias BidPayment = Signal<SendBotPaymentResult, SendBotPaymentFormError>
    public typealias Bid = (auction: GiftAuctionContext, gift: StarGift.Gift, invoice: (Bool, Int64) -> BotPaymentInvoiceSource,
                            purchase: (BidPayment) -> BidPayment?, failure: (SendBotPaymentFormError) -> Value, reload: () -> Void, account: Signal<Peer?, NoError>)
    public var bid: (LoomCall) -> Bid? = { _ in nil }, walletBalance: () -> Signal<Int64?, NoError> = { .single(nil) }
    public var tokenize: (LoomRecord, LoomCall) -> Void = { _, call in call.fail("failed") }
    public typealias Discovery = (recent: () -> [PeerId], avatars: ([(Account, Peer, Bool)], LoomCall) -> Void, icon: (String, Int32, Bool) -> TelegramMediaFile)
    public var discovery: Discovery?
    public typealias SharedFolder = (peers: [PeerId], slug: String?, updates: ChatFolderUpdates?, filter: ChatListFilter?, managesLinks: Bool,
                                     links: Signal<[ExportedChatFolderLink], NoError>, link: (String) -> ExportedChatFolderLink?,
                                     change: (String?, ExportedChatFolderLink?) -> Void, limits: ([String]) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError>, eligible: (Peer) -> Bool)
    public typealias FolderLink = (id: Int32, link: ExportedChatFolderLink?, included: [PeerId], exposed: [PeerId], eligible: (Peer) -> Bool, result: (ExportedChatFolderLink?) -> Void)
    public typealias CraftSource = (id: Int64, craft: CraftGiftsContext, profile: ProfileGiftsContext, appearance: Signal<Void, NoError>,
        state: (CraftGiftsContext.State?, [StarGift.UniqueGift.Attribute]?, StarGift.Gift?) -> Value, item: (String) -> ProfileGiftsContext.State.StarGift?,
        allowMinted: Bool, busy: (Bool) -> Bool, finish: (ProfileGiftsContext.State.StarGift?) -> Value, now: () -> Int)
    public typealias GiftCatalog = (recipient: PeerId, appearance: Signal<Void, NoError>,
        prepare: (EnginePeer, TelegramDisallowedGifts) -> (String, [Value]), card: (String, StarGift.Gift) -> Value, collectible: GiftCard,
        locked: (String, String, [MessageTextEntity]) -> Void, transfer: (Signal<Never, TransferStarGiftError>) -> Void)
    public typealias Deposit = (slug: String, fee: Signal<Int64?, NoError>, pending: MetaDisposable, prepare: (StarGiftDepositPayload) -> Signal<(Bool, Value), NoError>)
    public var deposit: (LoomCall) -> Deposit? = { _ in nil }
    public var crafting: (LoomCall) -> CraftSource? = { _ in nil }, giftCatalog: (LoomCall) -> GiftCatalog? = { _ in nil }
    public var premiumOrder: (LoomCall) -> PremiumOrder? = { _ in nil }, starInvoice: (LoomCall) -> StarInvoice? = { _ in nil }
    public var shipping: (LoomCall) -> Shipping? = { _ in nil }, paidReaction: (LoomCall) -> PaidReaction? = { _ in nil }
    public var sharedFolder: (LoomCall) -> SharedFolder? = { _ in nil }, folderLink: (LoomCall) -> FolderLink? = { _ in nil }
    public typealias GiftCard = (String, ProfileGiftsContext.State.StarGift) -> Value
    public var giftCard: (LoomCall) -> GiftCard? = { _ in nil }
    public var savedChatChanged: (LoomAppDataAction, PeerId) -> Void = { _, _ in }
    public var selectAuction: (GiftAuctionContext, LoomCall) -> Void = { _, _ in }
    public var prepareUpgrade: (Int64, [StarGift.UniqueGift.Attribute], LoomCall) -> Bool = { _, _, _ in false }
    public var previewEmojiPack: (StickerPackReference, Bool, @escaping () -> Void) -> Void = { _, _, _ in }
    public var createSupergroup: (String, LoomCall, @escaping (PeerId) -> Void) -> Void = { _, _, _ in }
    public typealias PaidReaction = (message: EngineMessage?, stream: EnginePeer?, snapshot: [GroupCallMessagesContext.TopStarsItem], update: (Peer?) -> Void, send: (Int, TelegramPaidReactionPrivacy, String, LoomCall) -> Void)
    public typealias GiftSale = (gift: StarGift.UniqueGift, reference: StarGiftReference, profile: ProfileGiftsContext?, refresh: () -> Void)
    public var giftSale: (LoomCall) -> GiftSale? = { _ in nil }, restrictGiftResaleToStars: () -> Bool = { false }
    public enum MemberList: Equatable { case admins, banned(String), restricted }
    public typealias MemberPage = (participants: [RenderedChannelParticipant], loading: Bool, more: Bool)
    public var members: ((PeerId, MemberList, Int) -> Signal<MemberPage, NoError>)?
    public var peerPhotos: ((PeerId) -> Signal<[TelegramPeerPhoto], NoError>)?
    public var presentAvatarVideo: (LoomAppDataAvatarVideo, LoomCall) -> Void = { _, _ in }
    public var channelAdminHost: () -> ChannelAdminHost? = { nil }, foldersHost: () -> FoldersHost? = { nil }, wallpapersHost: () -> WallpapersHost? = { nil }, giveawayHost: () -> GiveawayHost? = { nil }, audioPlaylistHost: () -> AudioPlaylistHost? = { nil }
    public var canSend: (Peer, Bool, MessageHistoryThreadData?) -> Bool = { _, _, _ in false }
    public var refreshSelection: () -> Void = {}
    public typealias PasscodeForm = (checkNew: (String, Bool, LoomCall) -> Void, verifyCurrent: (String, LoomCall) -> Void, apply: (String, Bool, LoomCall) -> Void)
    public var passcodeForm: (LoomCall) -> PasscodeForm? = { _ in nil }
    public var openStarTransaction: (PeerId, EnginePeer?, StarsContext.State.Transaction, String, Bool, LoomCall) -> Void = { _, _, _, _, _, _ in }
    public var storageUsageHost: () -> StorageUsageHost? = { nil }
    public var channelMembers: ((PeerId, LoomCall) -> Signal<(contacts: [RenderedChannelParticipant]?, recent: [RenderedChannelParticipant]?), NoError>)?
    public var analytics: (LoomCall) -> () -> AnyObject? = { _ in { nil } }
    public var joinRequests: (PeerId) -> PeerInvitationImportersContext? = { _ in nil }
    public typealias CreateWallet = (@escaping (Bool, Value) -> Void) -> Void
    public var createWallet: (LoomCall) -> CreateWallet? = { _ in nil }
    public typealias Card = (id: Int64, name: String, state: Signal<(String?, Value, Int64?, Int64?), NoError>, attach: (LoomCall) -> Void, render: (WalletCard?, Value, Int64?) -> Void)
    public typealias WalletIcons = (update: ([Int64: WalletTonConnectIcon]) -> Void, loaded: Signal<Set<String>, NoError>, operation: MetaDisposable)
    public var walletIcons: (LoomCall) -> WalletIcons? = { _ in nil }
    public var walletCard: (LoomCall) -> Card? = { _ in nil }
    weak var context: (any AccountContextProtocol & LoomWalletAccount)?
    public typealias Signing = (authorize: (@escaping (Bool) -> Void) -> Void, pending: MetaDisposable, finish: (String?) -> Void)
    public var signing: (LoomCall) -> Signing? = { _ in nil }
    public var walletProtection: Signal<(enabled: Bool, biometricsEnabled: Bool)?, NoError> = .single(nil)
    public var chooseToneFiles: (LoomCall, @escaping ([String]) -> Void) -> Void = { _, done in done([]) }
    public var toneTooLarge: (Int, LoomCall) -> Void = { _, _ in }, playSound: (TelegramMediaResource) -> Void = { _ in }
    public var soundToggled: (Bool) -> Void = { _ in }
    public var notificationAuthorization: Signal<String, NoError> = .single("authorized")
    public var messagePreview: (Message) -> Value = { .record(["text": .string($0.text), "marks": .list([])]) }
    public var linkEntities: (String, [MessageTextEntity]) -> Value = { _, _ in .list([]) }
    public var businessCategory: (String) -> (peer: Peer, title: String)? = { _ in nil }
    public var chartData: (String) throws -> LoomAppDataChartData = { _ in throw CocoaError(.fileReadCorruptFile) }
    public var messageText: (Message) -> String = { $0.text }, presentImages: (LoomAppDataImages, LoomCall) -> Void = { _, _ in }
    public typealias ThemePreview = (LoomCall, @escaping (Value) -> Void) -> () -> Void
    public typealias PrivacyRule = (observe: ThemePreview, select: (LoomCall, String) -> Void, exceptions: (LoomCall, String, String) -> Void, save: (LoomCall, LoomRecord) -> Void)
    func host(_ key: String, _ call: LoomCall) -> (any LoomAppDataHost)? { hostObject(key, call) as? any LoomAppDataHost }
    public typealias AIShortcuts = (store: AIShortcutStore, changes: Signal<Int, NoError>, changed: () -> Void, hasContents: () -> Bool, hasChat: () -> Bool, edit: (AIShortcut?, String, LoomCall) -> Void, run: (AIShortcut) -> Void)
    public typealias AIProfile = (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, chatAgents: (Int64) -> [Int], chatAgentHooks: (Int, Int64) -> [LocalAgentHook], agentName: (Int) -> String?, addAgent: (Int, Int64, Int32, @escaping (String?) -> Void) -> Void, removeAgent: (Int, Int64, @escaping (String?) -> Void) -> Void, chatAction: (String, Int32, Value, LoomCall) -> Void, agentAction: (String, LocalAgentCustomAgent?, LocalAgentGroup?, [Int], String?, LoomCall) -> Void, askName: (String, String, LoomCall, @escaping (String) -> Void) -> Void, deleteGroup: (Int32, @escaping (Bool) -> Void) -> Bool, openNav: (String, [String: Value], [String: Any], ((Value) -> Void)?) -> Bool, openAccess: (String, String, @escaping () -> Void) -> Void, close: () -> Void, showError: (LocalAgentError) -> Void, setAnimation: (TelegramMediaFile?, @escaping () -> Void) -> Bool, agent: LocalAgentCustomAgent?, group: LocalAgentGroup?, missingGroupError: (Int) -> String)
    public typealias AISidebar = (store: AIAssistantConversations, changes: Signal<Void, NoError>, taskChanges: Signal<Void, NoError>, groupsSupported: Bool, groupsFeature: String, hooks: () -> [LocalAgentHook], isBlank: (Int32) -> Bool, isBusy: (Int32) -> Bool, group: (AIAssistantConversation) -> LocalAgentGroup?, groupPeer: (AIAssistantConversation) -> Peer?, agentPeers: ([LocalAgentCustomAgent]) -> [Int: Peer], settle: () -> Void, updatePeers: ([Peer]) -> Void, setAnimatedAvatars: ([String: (LocalAgentAvatar, TelegramMediaFile)], @escaping (String) -> Void) -> Void, dragSection: (String, CGFloat, Bool, [String], LoomCall) -> Void, observeTab: (Bool, Bool, LoomCall, @escaping (Value) -> Void) -> () -> Void, setTab: (Bool, Bool) -> Void, uiAction: (String, Value, Value, Any?, LoomCall, @escaping (String, Int) -> Void) -> Void)
    public typealias AIUI = (openAgentCreator: (LoomCall, String) -> Void, createGroup: (LoomCall, String, String, [Int]) -> Void, pickChat: (LoomCall, @escaping (PeerId) -> Void) -> Void, pickEmoji: (LoomCall, String, @escaping (String, Int64?) -> Void) -> Void, openDictatorRelease: (String) -> Void, clearHistory: () -> Void, openHarness: (Bool) -> Void, shortcuts: (LoomCall) -> AIShortcuts?, profile: (LoomCall) -> AIProfile?, animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>, saveAgentEditor: (LoomCall, String, String, Bool, @escaping (LocalAgentError?) -> Void) -> Void, sidebar: (LoomCall) -> AISidebar?)
    public typealias NewsSettings = (observeView: (@escaping (Int) -> Void) -> () -> Void, setView: (Int) -> Void, setArchive: (Bool) -> Void, setFolders: ([Int32]) -> Void, restoreChannel: (Int64) -> Void)
    public typealias NewsFeed = (observe: (String, [Value], LoomCall, @escaping (Value) -> Void) -> (() -> Void)?, perform: (String, [Value], LoomCall) -> Bool, receiveSearch: (String, [EngineFeedEntry]?, [MessageId: Message], [PeerId: Peer], Int) -> Value?, joinTarget: (Int) -> (peerId: Int64, title: String)?)
    public var newsSettings: (LoomCall) -> NewsSettings? = { _ in nil }, newsFeed: (LoomCall) -> NewsFeed? = { _ in nil }
    public var aiUI: AIUI?
    public typealias Passkeys = (initial: (LoomCall) -> [TelegramPasskey], authorize: (LoomCall, String) -> Signal<LoomPasskeyAuthorization, NoError>)
    public var passkeys: Passkeys?, privacyRule: PrivacyRule?
    public typealias Privacy = (observe: ThemePreview, open: (LoomCall, String) -> Void, refresh: (LoomCall) -> Void, timeout: (LoomCall, Signal<Void, NoError>) -> Void)
    public var privacy: Privacy?
    public typealias Profile = (LoomCall, Signal<(TelegramUser?, CachedUserData?, EnginePeer?), NoError>, @escaping (Value) -> Void) -> () -> Void
    public typealias ProfileAccess = (observe: Profile, perform: (LoomCall, LoomProfileCommand) -> Void, birthday: (LoomCall, Int?) -> (Bool, TelegramBirthday?))
    public var profile: ProfileAccess?
    public typealias ThemeCatalog = (LoomCall, Signal<(ThemePaletteSettings, AutoNightThemePreferences, TelegramApplicationIcons, DockSettings), NoError>, @escaping (Value) -> Void) -> () -> Void
    public var themeCatalog: ThemeCatalog = { _, _, _ in {} }
    public var themeCommand: (LoomCall, LoomThemeCommand) -> Void = { call, _ in call.reply() }, previewTheme: ThemePreview = { _, _ in {} }
    public var applyTheme: (LoomCall, Bool) -> Void = { _, _ in }
    public typealias NightThemes = (Signal<(AutoNightThemePreferences, [TelegramTheme]), NoError>) -> Signal<(Value, (LoomCall) -> Void), NoError>
    public var nightThemes: NightThemes = { _ in .complete() }, nightTheme: (LoomCall, String) -> DefaultTheme? = { _, _ in nil }
    public var solarTimes: (Double, Double) -> Value = { _, _ in .null }, nightModeChanged: (Bool) -> Void = { _ in }
    public var locateNight: (LoomCall, @escaping (AutoNightSchedule) -> Void) -> Void = { call, _ in call.fail("unavailable") }
    public typealias SettingsCatalog = (Bool) -> Signal<(Value, (LoomCall) -> Void), NoError>
    public var settingsCatalog: SettingsCatalog = { _ in .complete() }
    public var openSetting: (Int64, Int?, LoomCall) -> Void = { _, _, call in call.reply() }, clearRecentSettings: () -> Void = {}
    public typealias HiddenPhrase = (LoomCall, String, String, Bool?, @escaping (String) -> Void) -> Void
    public var hiddenPhrase: HiddenPhrase = { _, _, _, _, reply in reply("unavailable") }, deleteHiddenSpace: (LoomCall) -> Void = { _ in }
    public typealias ThemeUpload = (cloud: TelegramTheme?, palette: String?, preview: Data?, applied: (TelegramTheme) -> Signal<Void, NoError>)
    public var themeDraft: (LoomCall, String?) -> ThemeUpload? = { _, _ in nil }, choosePalette: (LoomCall) -> Void = { $0.fail("failed") }
    public var messagePrivacy: (LoomCall, GlobalPrivacySettings.NonContactChatsPrivacy?) -> SelectivePrivacySettings? = { _, _ in nil }
    public typealias LoginWidget = (subject: MessageActionUrlSubject, bot: Peer, userIdHint: PeerId?,
                                    animatedEmojies: (Set<String>) -> Signal<[String: StickerPackItem], NoError>,
                                    chooseAccount: ([(Account, Peer, Bool)], String, String, LoomCall) -> Void)
    public var loginWidget: (LoomCall) -> LoginWidget? = { _ in nil }
    public init(context: any AccountContextProtocol & LoomWalletAccount, present: @escaping ([Peer], LoomCall) -> Void,
                visibility: Signal<LoomTelegramReadVisibility, NoError>, openPeer: @escaping (PeerId, LoomCall) -> Void,
                openMessage: @escaping (MessageId, LoomCall) -> Void, openURL: @escaping (String, LoomCall) -> Void,
                share: @escaping (String, LoomCall) -> Void, block: @escaping (PeerId, Bool, LoomCall) -> Void) {
        self.context = context
        (self.present, self.visibility) = (present, visibility)
        (self.openPeer, self.openMessage, self.openURL, self.share, self.block) = (openPeer, openMessage, openURL, share, block)
    }
    var accountManager: AccountManager<TelegramAccountManagerTypes>? { context?.sharedContext.accountManager }
    var ton: Signal<StarsContext.State?, NoError> { Self.balance(context?.tonContext) }
    var languageCode: Signal<String?, NoError> { appearanceSignal |> map { Optional($0.language.baseLanguageCode) } }
    var recentlyOpened: Signal<[PeerId], NoError> { context?.recentlyUserPeerIds ?? .single([]) }
    var accountCount: Signal<Int, NoError> { context.map { $0.sharedContext.activeAccountsWithInfo |> map { $0.accounts.count } } ?? .single(1) }
    var activeAccounts: Signal<[(Account, Peer, Bool)], NoError> { context.map { $0.sharedContext.activeAccountsWithInfo |> map { primary, accounts in accounts.map { ($0.account, $0.peer, $0.account.id == primary) } } } ?? .never() }
    var chatLocation: Signal<(PeerId?, Int64?), NoError> { context.map { $0.globalPeerHandler.get() |> map { ($0?.peerId, $0?.threadId) } } ?? .never() }
    func avatarName(_ id: PeerId) -> String { LoomPeerAvatars.name(id) }
    func isCopyProtected(_ peer: Peer, _ cached: EngineCachedPeerData?) -> Bool { peer.isCopyProtected(cachedData: cached) }
    func stickerName(_ file: TelegramMediaFile) -> String { LoomStickerFiles.name(file) }
    func presentStickers(_ files: [TelegramMediaFile], _ call: LoomCall) { if let stickers = call.ownerScreen?.stickerFiles { files.forEach { stickers.register($0) } } }
    func stickerFile(_ name: String, _ call: LoomCall) -> TelegramMediaFile? { call.ownerScreen?.stickerFiles.file(name) }
    func listDate(_ timestamp: Int32) -> String { DateUtils.string(forMessageListDate: timestamp) ?? "" }
    func localizationRevision() -> Int { ObjectIdentifier(appCurrentLanguage).hashValue }
    func hostObject(_ key: String, _ call: LoomCall) -> AnyObject? { call.ownerScreen?.hostObject(key) }
    func screenHostObject(_ key: String, _ call: LoomCall, _ make: () -> AnyObject) -> AnyObject? { call.ownerScreen?.hostObject(key, make: make) }
    func screenState(_ key: String, _ call: LoomCall) -> Value? { call.ownerScreen?.currentState[key] }
    func workspace(_ call: LoomCall) -> (any LoomWorkspaceEditing)? { (call.ownerScreen?.hostObject("developer.workspace") as AnyObject?) as? any LoomWorkspaceEditing }
    func secretText(_ name: String, _ call: LoomCall) -> String { (call.origin as? LoomView)?.secretField(name).text ?? "" }
    func isModalPresented(_ call: LoomCall) -> Bool { guard let m = call.ownerScreen?.hostModal, let w = m.modal?.window else { return false }; return LoomModals.controllers(in: w).contains { $0 === m } }
    func resetWalletTooltip() -> Signal<Void, NoError> { accountManager.map { ApplicationSpecificNotice.resetWalletGramTooltip(accountManager: $0) } ?? .single(()) }
    func addMembers(_ id: PeerId, _ members: [PeerId]) { _ = context?.peerChannelMemberCategoriesContextsManager.addMembersAllowPartial(peerId: id, memberIds: members).startStandalone() }
    func pendingUpgrade(_ signal: Signal<PeerId?, ConvertGroupToSupergroupError>) -> Signal<PeerId?, ConvertGroupToSupergroupError> { context.map { pendingToast(signal, for: $0.window) } ?? signal }
    func pending(_ signal: Signal<Value?, NoError>, _ call: LoomCall) -> Signal<Value?, NoError> { (((call.origin as? LoomView)?.window as? Window) ?? context?.window).map { pendingToast(signal, for: $0, shouldPresent: { !call.isCancelled }) } ?? signal }
    func moreChannelMembers(_ id: PeerId, _ call: LoomCall) { if let context, let h = (call.ownerScreen?.hostObject("peers.channelMembers.ctrl") as Atomic<PeerChannelMemberCategoryControl?>?)?.with({ $0 }) { context.peerChannelMemberCategoriesContextsManager.loadMore(peerId: id, control: h) } }
    func updateMemberRank(_ id: PeerId, _ member: PeerId, _ rank: String?, _ call: LoomCall) -> Signal<Void, UpdateChatRankError>? { guard let context else { return nil }; if let p = (call.ownerScreen?.hostObject("peers.memberRankParticipant") as Atomic<RenderedChannelParticipant>?)?.with({ $0 }) { return context.peerChannelMemberCategoriesContextsManager.updateChatRank(peerId: id, memberId: member, rank: rank, participant: p) }; return context.engine.peers.updateChatRank(peerId: id, userId: member, rank: rank) |> map { _ in () } }
    func onlineCounts(_ peerId: PeerId, _ recentOnly: Bool) -> Signal<(total: Int32?, recent: Int32)?, NoError> { guard let manager = context?.peerChannelMemberCategoriesContextsManager else { return .single(nil) }; return recentOnly ? (manager.recentOnline(peerId: peerId) |> map { (total: nil, recent: $0) }) : (manager.recentOnlineSmallCounts(peerId: peerId) |> map { (total: $0.total, recent: $0.recent) }) }
    func openPrivacyLimited(_ id: PeerId, _ ids: [PeerId], _ forbidden: [TelegramForbiddenInvitePeer]) { if let context { LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(id.toInt64())), "ids": .list(ids.map { .int(Int($0.toInt64())) })], native: ["forbidden": forbidden], presentation: .modal) } }
    func requestPassword(_ title: String, _ desc: String, _ call: LoomCall, _ check: @escaping (String) -> Signal<Never, LoomPasswordCheckError>) { guard let context else { return }; LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(desc)], native: ["check": { check($0) |> mapError { switch $0 { case .wrong: "wrong" case .generic: "" case let .custom(m): m } } } as (String) -> Signal<Never, String>], window: ((call.origin as? LoomView)?.window as? Window) ?? context.window) }
    func pickCommunityChat(_ title: String, _ excluded: [PeerId], _ event: String, _ call: LoomCall) -> Disposable { guard let context else { return EmptyDisposable }; return (LoomPeerPicker.present(window: context.window, context: context, title: title, source: .communityChats(excludePeerIds: excluded), limit: 1) |> take(1) |> deliverOnMainQueue).start(next: { if let id = $0.first { call.send(event, [.string(String(id.toInt64()))]) } }) }
    func passwordFlow(_ call: LoomCall) -> LoomPasswordFlow? { guard let screen = call.ownerScreen, ["settings.twostep", "settings.twostep.entry", "settings.twostep.reset"].contains(screen.screenId) else { return nil }; let passwords = screen.hostObject("twoStep.credentials") { LoomPasswordFlow.Credentials() }; return screen.hostObject("twoStep.flow") { LoomPasswordFlow(passwords) } }
}

public final class LoomAppDataAccountBackend: LoomAppDataBackend {
    public func observePremium(_ update: @escaping (Bool) -> Void) -> () -> Void {
        update(hooks.context?.isPremium ?? false)
        return (engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId)) |> deliverOnMainQueue).start(next: { [weak context = hooks.context] peer in
            update(peer?.isPremium ?? context?.isPremium ?? false)
        }).dispose
    }

    public let hub = LoomAppDataHub()
    let engine: TelegramEngine, hooks: LoomAppDataAccountHooks
    private lazy var archiveSettings = LoomArchivePreferences(engine: engine)
    private lazy var notificationTones = LoomAppDataNotifications(engine: engine, hooks: hooks)
    private lazy var lockdownPrivacy = LoomAppDataLockdownPrivacy(engine: engine)
    let translateSessions = NSMapTable<AnyObject, LoomTranslateSession>.weakToStrongObjects()
    let locationSessions = NSMapTable<AnyObject, LoomLocationSession>.weakToStrongObjects()
    let shareSessions = NSMapTable<AnyObject, LoomShareSession>.weakToStrongObjects()
    private let networkUsageRevision = ValuePromise<Int>(0, ignoreRepeated: true), archivedRefresh = ValuePromise<Int>(0, ignoreRepeated: true)
    let dataStorageStore = LoomDataStorageState(), storageUsageStore = LoomStorageUsageStore(), audioPlaylistStore = LoomAudioPlaylistStore()
    var monetizationStores: [PeerId: LoomMonetizationStore] = [:]
    private var networkUsageResets = 0, archivedRevision = 0
    private let archivedInfos = Atomic<[Int64: StickerPackCollectionInfo]>(value: [:])
    private let stickerPackInfos = Atomic<[Int64: (info: StickerPackCollectionInfo, value: Value)]>(value: [:])
    weak var currentAgentSettings: AgentSettingsContext?
    var linkAuthorizations: [String: LinkAuthorization] = [:], gameSources: [String: GameSource] = [:]
    var profileMedia: [String: (peer: PeerId, state: AppValueSignal, start: () -> Void)] = [:], openStories: [String: LiveSession] = [:]
    var webPages: [String: LiveSession] = [:], browsers: [String: Browser] = [:], pendingWebApps: [String: () -> Void] = [:]
    var transfers: [String: TransferSource] = [:]
    var sharedMediaSources: [String: SharedMediaSource] = [:], audioSources: [String: AudioSource] = [:], linkPreviews: [String: (String) -> AppValueSignal] = [:]
    var memberLists: [String: MemberList] = [:], boosterLists: [PeerId: ChannelBoostersContext] = [:], postForwards: [String: StoryStatsPublicForwardsContext] = [:]
    private var articles: [String: (String, Double, @escaping (Value) -> Void) -> () -> Void] = [:]
    var rooms: [String: Room] = [:], activeCalls: [String: ActiveCall] = [:], pollComposers: [String: PollComposer] = [:]
    var storyMediaSources: [String: StoryMediaSource] = [:], storyPosts: [String: StoryPost] = [:], viewerSources: [String: StoryAudience] = [:]
    var storyEditors: [String: StoryEditor] = [:], storySearches: [String: StorySearch] = [:], storyAlbums: [String: StoryAlbum] = [:], callHistory: RecentCalls?
    private var commonGroups: [PeerId: GroupsInCommonContext] = [:]
    var voterPages: [MessageId: PollVoterPages] = [:]
    private var pollStats: [MessageId: PollStatsContext] = [:], requestLists: [PeerId: CommunityPeerLinkRequestsContext] = [:]
    let chartStores = NSHashTable<LoomAppDataChartStore>.weakObjects()
    let calendarStore = LoomAppDataCalendarStore()
    let communityEditStore = LoomAppDataCommunityEditStore()
    let channelAdminStore = LoomAppDataChannelAdminStore(), foldersStore = LoomAppDataFoldersStore(), wallpapersStore = LoomAppDataWallpapersStore(), giveawayStore = LoomAppDataGiveawayStore()
    var joinRequestLists: [String: PeerInvitationImportersContext] = [:], inviteLinkStores: [String: LoomAppDataWeakInviteLinkStore] = [:]
    var affiliateStores: [String: LoomAppDataWeakAffiliateStore] = [:], shownInactiveChannels: [PeerId: EnginePeer] = [:]
    private var shownBoosts: [MyBoostStatus.Boost] = [], shownTerms: Set<String> = []
    public init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks) { (self.engine, self.hooks) = (engine, hooks) }
    func register<T>(_ path: ReferenceWritableKeyPath<LoomAppDataAccountBackend, [String: T]>, _ value: T) -> (key: String, close: () -> Void) {
        let key = UUID().uuidString
        self[keyPath: path][key] = value
        return (key, { [weak self] in self?[keyPath: path][key] = nil })
    }
    let ledgers = NSMapTable<AnyObject, StarLedger>.weakToStrongObjects()
    var giftCatalogs: [ObjectIdentifier: RecipientGifts] = [:]
    private final class FeeException {
        let token = UUID().uuidString
        let scope: PeerId, peer: PeerId
        var revenue: Int?
        init(_ scope: PeerId, _ peer: PeerId) { self.scope = scope; self.peer = peer }
    }
    private let feeExceptions = NSMapTable<AnyObject, FeeException>.weakToStrongObjects()
    var loginWidgetAccounts: [ObjectIdentifier: [(Account, Peer, Bool)]] = [:]
    private var destinations: [ObjectIdentifier: AnyObject] = [:]
    private var orders: [ObjectIdentifier: LoomPaymentOrder] = [:]
    private var albums: [ObjectIdentifier: GiftAlbums] = [:]
    private var inventories: [ObjectIdentifier: ProfileGiftsContext] = [:]
    static let filters: [String: ProfileGiftsContext.Filters] = ["unlimited": .unlimited, "limitedNonUpgradable": .limitedNonUpgradable,
        "limitedUpgradable": .limitedUpgradable, "unique": .unique, "displayed": .displayed, "hidden": .hidden]
    public func startScoped(_ requestRead: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let read = requestRead.operation
        if read == .dialogRows {
            return hooks.dialogs(call)?.observe { emit(LoomAppDataUpdate($0)) } ?? {}
        }
        if read == .attachmentDraft {
            guard let (draft, bind) = hooks.attachments(call) else { return {} }
            bind({ (FastSettings.isNeedCollage, FastSettings.photoDimension) }, { [engine] file in
                engine.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> map { $0.path }
            }, { [engine] in
                engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: "image_editor_used", peerId: engine.account.peerId, data: [:])
            })
            return draft.observeDraft(call) { emit(LoomAppDataUpdate($0)) }
        }
        if case let .shareStyle(peer) = requestRead.fields {
            guard let id = peerId(peer) else { emit(.emptyUpdate); return {} }
            return LoomShareArtwork.observe(engine, id, hooks.artwork(call), emit)
        }
        if read.handler == .stickerBrowser {
            return hooks.stickerBrowser(call)?.start(engine, requestRead, emit) ?? {}
        }
        if read == .emojiWindow {
            return hooks.emojiWindow(call)?.start(engine, call, emit) ?? {}
        }
        if read.handler == .emojiCatalog {
            return hooks.emojiCatalog(call)?.start(engine, requestRead, emit) ?? {}
        }
        if read.handler == .stickerSets {
            return hooks.stickerSets(call)?.start(engine, requestRead, emit) ?? {}
        }
        if read.handler == .storageUsage { return startStorageUsage(read, call, emit) }
        if read == .folderEditorState { return startFolderEditor(call, emit) }
        if read == .giveawaySetup { return startGiveawaySetup(call, emit) }
        if read.handler == .gifs { return gifSource(requestRead, call, emit) }
        if read == .resale, let assets = resaleAssets(call) { return observeResale(assets, emit) }
        if read == .walletRecipients, #available(macOS 10.15, *), let target = hooks.hostObject("walletDestination", call) as? any LoomWalletDestination {
            let key = ObjectIdentifier(target)
            let lookup = WalletLookup(engine, hooks, target, emit)
            destinations[key] = lookup
            lookup.start()
            return { [weak self] in
                lookup.cancel()
                if self?.destinations[key] === lookup { self?.destinations[key] = nil }
            }
        }
        if read == .starReceipt, let host = receiptHost(call) { return observeReceipt(host, emit) }
        if read == .collectible, #available(macOS 10.15, *), let slot = collectibleSlot(call) {
            return watchCollectible(slot, emit)
        }
        if read == .collectible { return {} }
        if read == .walletKeys, #available(macOS 10.15, *), let keys = walletKeys(call) {
            return observeKeys(keys, emit)
        }
        if read == .secretWords, let words = protectedWords(call) { return observeWords(words, call, emit) }
        if read == .walletDashboard, #available(macOS 10.15, *), let slot = dashboard(call) {
            slot.attach(call)
            return observeDashboard(slot, emit)
        }
        if read == .walletDashboard { return {} }
        if read == .ledger, let host = ledgerHost(call) { return observeLedger(host, emit) }
        if read == .transferDraft, #available(macOS 10.15, *), let slot = transferDraft(call) { return observeTransfer(slot, emit) }
        if read == .transferDraft { return {} }
        if read == .transferReview, #available(macOS 10.15, *), let review = transferReview(call) { return observeReview(review, emit) }
        if read == .transferReview { return {} }
        if read == .detail, let slot = giftDetails(call) { return observeGiftDetails(slot, emit) }
        if read == .giftOrder, let order = giftOrder(call) { return observeGiftOrder(order, emit) }
        if read == .checkout, let host = hooks.hostObject("paymentSheet", call) as? any LoomPaymentHost {
            let key = ObjectIdentifier(host)
            let order = LoomPaymentOrder(engine: engine, host: host, emit: emit)
            orders[key] = order
            let load = order.load()
            return { [weak self] in
                load.dispose()
                if self?.orders[key] === order {
                    order.dispose()
                    self?.orders[key] = nil
                }
            }
        }
        if read == .walletRequest, #available(macOS 10.15, *), let approval = hooks.hostObject("walletApproval", call) as? any LoomWalletApproval {
            return walletRequest(approval, call: call, emit: emit)
        }
        if read == .walletApps, #available(macOS 10.15, *), let wallet = hooks.context?.walletContext {
            return walletApps(wallet, icons: hooks.walletIcons(call), emit: emit)
        }
        if read == .walletCard, let source = hooks.walletCard(call) {
            source.attach(call)
            let cards = engine.data.subscribe(EngineItem.Peer.CachedData(id: PeerId(source.id)))
            |> map { ($0 as? CachedUserData)?.walletCard } |> distinctUntilChanged
            let accountId = engine.account.peerId.toInt64()
            return combineLatest(queue: .mainQueue(), cards, source.state).start(next: { card, wallet in
                let staked = wallet.2 ?? card?.stakedBalance
                let balance = card?.totalBalance(staked: staked)
                source.render(card, wallet.1, balance)
                emit(LoomAppDataUpdate(["peerId": .integer(source.id), "accountPeerId": .integer(accountId), "name": .string(source.name),
                    "walletAddress": .optionalString(wallet.0), "balance": .optionalInt(balance), "staked": .optionalInt(staked), "reward": .optionalInt(wallet.3 ?? card?.monthlyProfit), "address": .optionalString(card?.address)]))
            }).dispose
        }
        if case let .premiumBoarding(source) = requestRead.fields { return observePremiumBoarding(.record(source), call: call, emit: emit) }
        if case let .channelMembers(peer) = requestRead.fields, let id = peerId(.string(peer)), let source = hooks.channelMembers {
            let channelData = engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.CachedData(id: id), EngineItem.Configuration.App())
            let accountId = engine.account.peerId, timeDiff = { [weak context = hooks.context] in context?.timeDifference ?? 0 }
            let stream = combineLatest(channelData, source(id, call), hooks.visibility) |> deliverOnMainQueue
            return stream.start(next: { view, lists, visibility in
                guard visibility.isVisible(id) else {
                    return emit(LoomAppDataUpdate(["ready": true, "isChannel": true, "canAdd": false, "contacts": [], "recent": []]))
                }
                guard let contactsRaw = lists.contacts, let recentRaw = lists.recent else {
                    return emit(LoomAppDataUpdate(["ready": false, "isChannel": true, "canAdd": false, "contacts": [], "recent": []]))
                }
                guard case let .channel(channel)? = view.0 else {
                    return emit(LoomAppDataUpdate(["ready": true, "isChannel": true, "canAdd": false, "contacts": [], "recent": []]))
                }
                let contacts = contactsRaw.filter { visibility.isVisible($0.peer.id) }
                let recent = recentRaw.filter { visibility.isVisible($0.peer.id) }
                let cached = view.1 as? CachedChannelData
                let isBroadcast: Bool
                if case .broadcast = channel.info { isBroadcast = true } else { isBroadcast = false }
                let minSize = (view.2.data?["hidden_members_group_size_min"] as? String).flatMap(Int.init) ?? (view.2.data?["hidden_members_group_size_min"] as? Double).map(Int.init) ?? 1
                let canAddMembers = channel.hasPermission(.inviteMembers) || channel.flags.contains(.isCreator) || channel.adminRights?.rights.contains(.canInviteUsers) == true
                let fields: LoomRecord = [
                    "ready": true, "isChannel": .bool(isBroadcast), "canAdd": .bool(channel.hasPermission(.inviteMembers)),
                    "canAddMembers": .bool(canAddMembers), "canBanMembers": .bool(channel.hasPermission(.banMembers)),
                    "canAddAdmins": .bool(channel.hasPermission(.addAdmins)), "canManageRanks": .bool(channel.hasPermission(.manageRanks)),
                    "canEditOwnRank": .bool(channel.hasPermission(.editRank)), "isCreator": .bool(channel.flags.contains(.isCreator)),
                    "accountId": .peerKey(accountId), "membersHidden": (cached?.membersHidden.knownValue?.value).map(Value.bool) ?? .null,
                    "memberCount": (cached?.participantsSummary.memberCount).map { .int(Int($0)) } ?? .null,
                    "hiddenMembersMinSize": .int(minSize), "timeDifference": .int(Int(timeDiff())),
                    "contacts": .list(contacts.map(Self.channelMemberRecord)), "recent": .list(recent.map(Self.channelMemberRecord))
                ]
                emit(LoomAppDataUpdate(.record(fields), native: (contacts + recent).map { $0.peer._asPeer() }))
            }).dispose
        }
        if read == .depositFee, let request = hooks.deposit(call) {
            return (request.fee |> take(1) |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate(.optionalInt($0))) }).dispose
        }
        if read == .crafting, let source = hooks.crafting(call) { return crafting(source, emit) }
        if read == .giftCatalog, let origin = call.origin, let assets = hooks.giftCatalog(call) { return catalog(ObjectIdentifier(origin), assets, emit) }
        if case let .giftVariants(id) = requestRead.fields {
            emit(LoomAppDataUpdate(["ready": true, "isLoading": true, "attributes": []]))
            return (engine.payments.getStarGiftUpgradeAttributes(giftId: Int64(id)) |> deliverOnMainQueue).start(next: { [prepare = hooks.prepareUpgrade] traits in
                guard let traits, prepare(Int64(id), traits, call) else { return }
                emit(LoomAppDataUpdate(["ready": true, "isLoading": false, "attributes": .list(traits.map(Self.variant))]))
            }).dispose
        }
        if read == .paidReactions, let source = hooks.paidReaction(call) { return (paidReactions(source) |> deliverOnMainQueue).start(next: emit).dispose }
        if read == .downloadItems, let source = hooks.downloads(call) {
            let difference = { [weak context = hooks.context] in context?.timeDifference ?? 0 }
            let entries = combineLatest(queue: .mainQueue(), source.entries, hooks.visibility) |> mapToSignal { lists, visibility -> Signal<([Value], [Value]), NoError> in
                var messages: [String: Message] = [:], rows: [AppValueSignal] = []
                func append(_ message: Message, active: Bool) {
                    guard visibility.isVisible(message), let file = source.file(message) else { return }
                    let (key, thumb, protected, forward, resume) = source.attributes(message, file), id = (active ? "d" : "r") + key
                    messages[id] = message
                    let fields: LoomRecord = ["id": .string(id), "fileName": .optionalString(file.fileName), "size": .int(Int(file.size ?? 0)),
                                              "timestamp": .int(Int(message.timestamp) - Int(difference())), "thumb": .string(thumb),
                                              "previewCount": .int(file.previewRepresentations.count), "copyProtected": .bool(protected),
                                              "canForward": .bool(forward), "canResume": .bool(resume)]
                    let statuses = Signal<MediaResourceStatus?, NoError>.single(nil) |> then(source.status(message, file) |> map(Optional.some))
                    rows.append(statuses |> map { status -> Value in
                        let (name, progress): (String, Value) = switch status {
                        case .Local?: ("local", 0)
                        case .Remote?: ("remote", 0)
                        case .Paused?: ("paused", 0)
                        case let .Fetching(_, progress)?: ("fetching", .double(Double(progress)))
                        case nil: ("", 0)
                        }
                        return .record(fields.merging(["status": .string(name), "progress": progress]))
                    })
                }
                for message in lists.0 { append(message, active: true) }
                let active = rows.count
                for message in lists.1 { append(message, active: false) }
                source.bind(messages)
                if rows.isEmpty { return .single(([], [])) }
                return combineLatest(rows) |> map { (Array($0.prefix(active)), Array($0.dropFirst(active))) }
            }
            return combineLatest(queue: .mainQueue(), entries, source.query).start(next: { list, query in
                emit(LoomAppDataUpdate(["ready": true, "active": .list(list.0), "recent": .list(list.1), "query": .string(query)]))
            }).dispose
        }
        if read.handler == .communityDialogs, let dialogs = hooks.communityDialogs(call) {
            let signal = read == .communityDialogs ? communityFeed(dialogs) : communitySearch(dialogs, requestRead)
            return (signal |> deliverOnMainQueue).start(next: emit).dispose
        }
        if read == .starsInvoice, let invoice = hooks.starInvoice(call) {
            let form = invoice.load(engine.payments.fetchBotPaymentForm(source: invoice.source, themeParams: nil))
            typealias Merchant = (Int64?, EnginePeer?)
            let merchant: Signal<Merchant, NoError>
            if let subscription = invoice.subscription { merchant = .single(subscription) } else {
                let request = form |> map { Optional($0) } |> `catch` { _ -> Signal<BotPaymentForm?, NoError> in .single(nil) }
                merchant = (request |> then(.single(nil)) |> take(1)) |> mapToSignal { [engine] form -> Signal<Merchant, NoError> in
                    guard let form else { return .single((nil, nil)) }
                    let id: PeerId
                    if let bot = form.paymentBotId { id = bot }
                    else if case let .message(message) = invoice.source { id = message.peerId } else { return .single((nil, nil)) }
                    let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: id))
                    return invoice.merchant(id, peer) |> map { (form.id, $0) }
                }
            }
            return combineLatest(queue: .mainQueue(), merchant, LoomAppDataAccountHooks.balance(hooks.context?.starsContext)).start(next: { [avatar = hooks.avatarName] details, stars in
                let (id, peer) = details, (key, revision) = invoice.bind(id, peer, stars?.balance.value)
                guard id != nil else { return emit(LoomAppDataUpdate(["unavailable": true])) }
                guard let peer, let balance = stars?.balance else { return emit(.emptyUpdate) }
                let fields = invoice.fields.merging(["merchant": LoomAppDataRecords.name(peer), "balance": .integer(balance.value), "balanceNanos": .integer(balance.nanos),
                    "avatar": .string(avatar(peer.id)), "themeKey": .string(key), "localizationRevision": .int(revision)])
                emit(LoomAppDataUpdate(.record(fields), native: [peer._asPeer()]))
            }).dispose
        }
        if read == .premiumOptions, let order = hooks.premiumOrder(call) {
            let requests = EngineDataList(order.recipients.map(EngineItem.Peer.Peer.init(id:))), recipients = engine.data.get(requests)
            let promo = engine.data.get(EngineItem.Configuration.PremiumPromo())
            let state = combineLatest(recipients, engine.payments.premiumGiftCodeOptions(peerId: nil), promo, order.offers)
            return (state |> deliverOnMainQueue).start(next: { recipients, options, promo, offers in
                let peers = recipients.compactMap { $0?._asPeer() }
                emit(LoomAppDataUpdate(offers(peers, options, promo), native: peers))
            }).dispose
        }
        if case let .bidding(custom) = requestRead.fields, let bid = hooks.bid(call) {
            let gift = bid.gift, sticker = hooks.stickerName(gift.file), account = engine.account.peerId, avatar = hooks.avatarName
            let timeDifference = { [weak context = hooks.context] in context?.timeDifference ?? 0 }
            func bidder(_ peer: Peer, _ amount: Int64, _ place: Int32, outbid: Bool = false) -> Value {
                ["id": .peerKey(peer.id), "name": .string(peer.displayTitle), "avatar": .string(avatar(peer.id)),
                 "amount": .int(Int(amount)), "place": .int(Int(place)), "outbid": .bool(outbid)]
            }
            var previous: Int32?
            if !custom { bid.reload() }
            let state = combineLatest(LoomAppDataAccountHooks.balance(hooks.context?.starsContext), bid.auction.state, bid.account) |> deliverOnMainQueue
            return state.start(next: { stars, latest, peer in
                var record: LoomRecord = ["ready": true, "finished": false, "balance": .int(Int(stars?.balance.value ?? 0)),
                                          "giftId": .integer(gift.id), "giftTitle": .string(gift.title ?? ""), "sticker": .string(sticker)]
                var peers = [peer].compactMap { $0 }
                defer { emit(LoomAppDataUpdate(.record(record), native: LoomAppDataNatives(items: [peers, [gift.file]]))) }
                guard let latest else { return }
                guard case let .ongoing(_, start, _, minimum, levels, bidders, nextDrop, _, round, rounds, _, last) = latest.auctionState else {
                    record["finished"] = true
                    return
                }
                if !custom && previous != round { previous = round; bid.reload() }
                let my = latest.myState, size = gift.auctionGiftsPerRound ?? 0
                if let peer {
                    record["me"] = bidder(peer, 0, 0)
                    if let amount = my.bidAmount, my.bidDate != nil, let rank = latest.place { record["mine"] = bidder(peer, amount, rank, outbid: rank > size) }
                }
                record["levels"] = .list(levels.map { ["amount": .integer($0.amount), "position": .integer($0.position), "date": .integer($0.date)] })
                record["top"] = .list(bidders.prefix(3).enumerated().map { index, peer in
                    let position = Int32(index + 1)
                    peers.append(peer._asPeer())
                    return bidder(peer._asPeer(), levels.first { $0.position == position }?.amount ?? 0, position)
                })
                record = record.merging(["round": .integer(round), "rounds": .integer(rounds), "dropSize": .integer(size), "start": .integer(start),
                    "giftStart": .integer(gift.auctionStartDate ?? 0), "nextDrop": .integer(nextDrop), "timeDifference": .double(timeDifference()),
                    "lastGift": .integer(last), "minimum": .integer(minimum), "myMinimum": .integer(my.minBidAmount ?? minimum),
                    "myBid": .integer(my.bidAmount ?? 0), "bidDate": .optionalInt(my.bidDate), "accountPeer": .peerKey(account),
                    "acquired": .integer(my.acquiredCount), "winningMinimum": .optionalInt(levels.first { $0.position == size }?.amount)])
            }).dispose
        }
        if read == .requestedInfo {
            emit(LoomAppDataUpdate(hooks.shipping(call)?.initial ?? .null))
            return {}
        }
        if read == .invitations, let folder = hooks.sharedFolder(call) {
            return folder.links.start(next: { links in
                emit(LoomAppDataUpdate(.list(links.map { link in
                    ["id": .string(link.slug), "title": .string(link.title), "url": .string(link.link), "peerCount": .int(link.peerIds.count), "revoked": .bool(link.isRevoked)]
                })))
            }).dispose
        }
        if read == .folderCounts, let folder = hooks.sharedFolder(call) {
            let items = folder.peers.map { EngineItem.Peer.ParticipantCount(id: $0) }
            return (engine.data.get(EngineDataMap(items)) |> deliverOnMainQueue).start(next: { counts in
                var result: [String: Value] = [:]
                for (id, count) in counts { result[String(id.toInt64())] = count.map(Value.int) }
                emit(LoomAppDataUpdate(.record(result)))
            }).dispose
        }
        if read == .linkPeers, let scope = hooks.folderLink(call) {
            var seen = Set<PeerId>()
            let ids = (scope.exposed + scope.included).filter { seen.insert($0).inserted }
            let list = engine.data.subscribe(EngineDataList(ids.map(EngineItem.Peer.Peer.init(id:))))
            let records = LoomAppDataRecords(accountPeerId: engine.account.peerId, avatarName: hooks.avatarName, entityRecords: hooks.entityRecords)
            return (combineLatest(list, hooks.visibility) |> deliverOnMainQueue).start(next: { items, visibility in
                let peers = items.compactMap { $0 }.filter { visibility.isVisible($0.id) && ($0._asPeer() as? TelegramGroup)?.migrationReference == nil }
                let rows = peers.map { peer in records.peer(peer, presence: nil) { $0["eligible"] = .bool(scope.eligible(peer._asPeer())) } }
                emit(LoomAppDataUpdate(["ready": true, "peers": .list(rows)], native: peers.map { $0._asPeer() }))
            }).dispose
        }
        guard case let .inventory(peer) = requestRead.fields else { return start(requestRead, emit) }
        guard let id = peerId(.string(peer)), let origin = call.origin else { emit(.emptyUpdate); return {} }
        let key = ObjectIdentifier(origin)
        if let host = hooks.hostObject("giftAlbums", call) as? any LoomGiftAlbumHost {
            guard host.peerId == id else { emit(.emptyUpdate); return {} }
            host.bind(call)
            let session = GiftAlbums(engine, host, emit)
            albums[key] = session
            session.start()
            return { [weak self] in
                session.stop()
                if self?.albums[key] === session { self?.albums[key] = nil }
            }
        }
        if let artwork = hooks.artwork(call), let inventory = artwork.inventory(engine, id) {
            inventories[key] = inventory
            let subscription = artwork.observeInventory(inventory, emit)
            return { [weak self] in
                subscription.dispose()
                if self?.inventories[key] === inventory { self?.inventories[key] = nil }
            }
        }
        guard let card = hooks.giftCard(call) else { emit(.emptyUpdate); return {} }
        let inventory = ProfileGiftsContext(account: engine.account, peerId: id, filter: Self.filters.values.reduce([]) { $0.union($1) })
        inventories[key] = inventory
        let subscription = (inventory.state |> deliverOnMainQueue).startStrict(next: { state in
            let rows = state.filteredGifts.compactMap { gift -> Value? in
                guard let reference = gift.reference, case var .record(record) = card(String(describing: reference), gift) else { return nil }
                record["collectionIds"] = gift.collectionIds.map { .list($0.map { .int(Int($0)) }) } ?? .null
                return .record(record)
            }
            let flags = Self.filters.mapValues { Value.bool(state.filter.contains($0)) }
            emit(LoomAppDataUpdate(["ready": true, "gifts": .list(rows), "sorting": .string(state.sorting == .value ? "value" : "date"), "filter": .record(flags)]))
        })
        return { [weak self] in
            subscription.dispose()
            if self?.inventories[key] === inventory { self?.inventories[key] = nil }
        }
    }
    private let savedOrder = MetaDisposable()
    deinit { savedOrder.dispose() }
    public func setting(_ key: String) -> LoomAppSetting? { nil }
    public func linkPreview(existing: String?, prepare: @escaping (String, TelegramMediaWebpage?) -> AppValueSignal) -> (key: String, close: () -> Void) {
        return register(\.linkPreviews, { [engine] url in
            if existing == url { return prepare(url, nil) }
            return .single(url) |> delay(0.45, queue: .mainQueue()) |> mapToSignal { target in webpagePreview(account: engine.account, urls: [target]) }
                |> filter { $0 != .progress } |> take(1) |> timeout(8.45, queue: .mainQueue(), alternate: .single(.result(nil))) |> mapToSignal { result in
                    guard case let .result(resolved) = result else { return .complete() }
                    return prepare(url, resolved?.webpage)
                }
        })
    }

    private struct CatalogBinding { let install: (LoomCall) -> Void }
    public func present(_ native: Any, for call: LoomCall) {
        if let binding = native as? CatalogBinding { binding.install(call) }
        if let peers = native as? [Peer], !peers.isEmpty { hooks.present(peers, call) }
        if let files = native as? [TelegramMediaFile], !files.isEmpty { hooks.presentStickers(files, call) }
        if let images = native as? LoomAppDataImages, !images.isEmpty { hooks.presentImages(images, call) }
        if let video = native as? LoomAppDataAvatarVideo { hooks.presentAvatarVideo(video, call) }
        if let accounts = native as? [(Account, Peer, Bool)], !accounts.isEmpty { hooks.discovery?.avatars(accounts, call) }
        if let natives = native as? LoomAppDataNatives { natives.items.forEach { present($0, for: call) } }
    }
    public func workspace(_ call: LoomCall) -> (any LoomWorkspaceEditing)? { hooks.workspace(call) }
    public func startScoped(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        let read = requestRead.operation
        if case let .transferStatus(session, keys) = requestRead.fields {
            guard let source = transfers[session] else { emit(.record([:])); return {} }
            return source.observe(engine, keys, emit)
        }
        if read == .mediaInfo {
            guard let message = hooks.hostObject("media.message", call) as? Message else { emit(.null); return {} }
            let file = hooks.hostObject("media.file", call) as? TelegramMediaFile
            let player = hooks.hostObject("playback.media", call) as? any LoomMediaPlayback
            let account = engine.account.peerId
            let group: Bool
            if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .group = channel.info { group = true } else { group = false }
            let flags = file?.attributes.compactMap { attribute -> Value? in
                if case let .Audio(voice, _, _, _, _) = attribute { return .bool(voice) }
                return nil
            } ?? []
            emit(["audioVoiceFlags": .list(flags), "incoming": .bool(message.effectivelyIncoming(account)),
                  "supergroup": .bool(group), "own": .bool(message.author?.id == account),
                  "authorized": .bool(file != nil && player?.allowsConsumption == true)])
            return {}
        }
        if read == .mediaExists {
            guard let message = hooks.hostObject("media.message", call) as? Message else { emit(false); return {} }
            let stream = engine.data.subscribe(EngineItem.Messages.Message(id: message.id)) |> deliverOnMainQueue
            let subscription = stream.startStrict(next: { emit(.bool($0 != nil)) })
            return { subscription.dispose() }
        }
        if read.handler == .chatThemes { return observeChatThemes(requestRead, call, emit) }
        if read.handler == .moderation { return observeModeration(read, call, emit) }
        if case let .composeRich(payload, edited) = requestRead.fields, let generate = hooks.composeRich(call) {
            guard case let .record(request) = payload, let id = request["id"]?.asInt, let prompt = request["prompt"]?.asString else {
                return generate(edited, nil, .never()).start(next: emit).dispose
            }
            let result = Signal<(Value, InstantPage?), NoError> { [engine] subscriber in
                var received = false
                let request = engine.messages.composeRichMessageWithAI(instantPage: nil, customPrompt: prompt)
                return (request |> take(1) |> deliverOnMainQueue).start(next: { page in
                    received = true
                    subscriber.putNext((["id": .int(id), "hasPage": true], page))
                }, error: { error in
                    subscriber.putNext((["id": .int(id), "error": .string(String(describing: error))], nil))
                }, completed: {
                    if !received { subscriber.putNext((["id": .int(id)], nil)) }
                })
            }
            return generate(edited, id, result).start(next: emit).dispose
        }
        if read == .workspace { return workspace(call)?.observeWorkspace(emit) ?? {} }
        if read == .newsView { return hooks.newsSettings(call)?.observeView { emit(.int($0)) } ?? {} }
        if let cancel = newsFeedObserve(requestRead, call, emit) ?? aiAssistantObserve(requestRead, call, emit) { return cancel }
        if read.handler == .loginWidget { return startLoginWidget(requestRead, call, emit) }
        if let key = read.hostKey { return hooks.host(key, call)?.observe(requestRead, call: call, update: emit) ?? {} }
        if read == .recentActionsHistory { return startRecentActions(call, emit) }
        if read == .foldersList { return startFoldersList(call, emit) }
        if read == .channelWallpapersState { return startChannelWallpapers(call, emit) }
        if read == .wallpaperGallery { return startWallpaperPicker(call, emit) }
        if read.handler == .locationPicker { return startLocationPicker(requestRead, call, emit) }
        if read.handler == .share { return startShare(requestRead, call, emit) }
        if read == .wallpaperPreviewState { return startWallpaperPreview(call, emit) }
        if read == .giveawayPremiumOptions { return startGiveawayPremiumOptions(call, emit) }
        if read == .giveawayStarOptions { return startGiveawayStarOptions(call, emit) }
        if read.handler == .audioPlaylist { return startAudioPlaylist(call, emit) }
        if read.handler == .passkeys, let passkeys = hooks.passkeys {
            func row(_ key: TelegramPasskey) -> Value { LoomAppData.passkeyRow(id: key.id, name: key.name, date: key.date, emojiId: key.emojiId) }
            if read == .passkeys { emit(.list(passkeys.initial(call).map(row))); return {} }
            guard case let .createPasskey(attempt) = requestRead.fields, attempt > 0 else { return {} }
            var settled = false
            func finish(_ status: String, _ key: TelegramPasskey? = nil) {
                guard !settled else { return }
                settled = true
                emit(LoomAppData.passkeyResult(attempt: attempt, status: status, passkey: key.map(row) ?? .null))
            }
            let registration = engine.auth.requestPasskeyRegistration() |> take(1) |> deliverOnMainQueue
                |> mapToSignal { options in options.map { passkeys.authorize(call, $0) } ?? .single(.failed) }
                |> deliverOnMainQueue |> mapToSignal { [engine] result -> Signal<TelegramPasskey?, NoError> in
                    switch result {
                    case let .authorized(id, clientData, attestation):
                        return engine.auth.requestCreatePasskey(id: id, clientData: clientData, attestationObject: attestation) |> take(1)
                    case .cancelled: finish("cancelled"); return .complete()
                    case .failed: return .complete()
                    }
                }
            let disposable = (registration |> deliverOnMainQueue).start(next: { finish($0 == nil ? "failed" : "created", $0) }, completed: { finish("failed") })
            return { settled = true; disposable.dispose() }
        }
        if read == .privacyRule { return hooks.privacyRule?.observe(call, emit) ?? {} }
        if read == .privacyState { return hooks.privacy?.observe(call, emit) ?? {} }
        if read == .profile, let profile = hooks.profile {
            let id = engine.account.peerId, channel = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: id))
            |> mapToSignal { [engine] value -> Signal<EnginePeer?, NoError> in
                guard case let .known(channel?) = value else { return .single(nil) }
                return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: channel.peerId))
            }
            let user = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id), TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
            return profile.observe(call, combineLatest(user, channel) |> map { pair, channel in (pair.0?._asPeer() as? TelegramUser, pair.1 as? CachedUserData, channel) }, emit)
        }
        if read == .themeCatalog, let manager = hooks.accountManager {
            let data = combineLatest(themeUnmodifiedSettings(accountManager: manager), autoNightSettings(accountManager: manager),
                                     engine.resources.applicationIcons(), dockSettings(accountManager: manager))
            return hooks.themeCatalog(call, data, emit)
        }
        guard read == .themePreview else { return {} }
        return hooks.previewTheme(call, emit)
    }
    public func start(_ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let signal = signal(requestRead) else {
            emit(.emptyUpdate)
            return {}
        }
        return (signal |> deliverOnMainQueue).start(next: emit).dispose
    }
    private static func billingCountries() -> Value {
        guard let url = Bundle.main.url(forResource: "countries", withExtension: nil), let data = try? String(contentsOf: url, encoding: .utf8) else { return .list([]) }
        let countries = data.split(whereSeparator: \.isNewline).compactMap { line -> Value? in
            let fields = line.split(separator: ";", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { return nil }
            return .record(["id": .string(String(fields[1])), "title": .string(String(fields[2]))])
        }
        return .list(countries)
    }
    private static func requestedInfo(_ fields: LoomRecord) -> BotPaymentRequestedInfo {
        let address = fields["address1"]?.asString.map { street in
            BotPaymentShippingAddress(streetLine1: street, streetLine2: fields["address2"]?.text ?? "", city: fields["city"]?.text ?? "", state: fields["region"]?.text ?? "",
                                      countryIso2: fields["country"]?.text ?? "", postCode: fields["postcode"]?.text ?? "")
        }
        return BotPaymentRequestedInfo(name: fields["name"]?.asString, phone: fields["phone"]?.asString, email: fields["email"]?.asString, shippingAddress: address)
    }
    private func peerId(_ value: String) -> PeerId? { LoomAppDataRecords.peerId(value) }
    private func peerId(_ value: Value) -> PeerId? { LoomAppDataRecords.peerId(value) }
    private func signal(_ requestRead: LoomReadRequest) -> AppDataSignal? {
        let read = requestRead.operation
        let accountPeerId = engine.account.peerId
        let records = LoomAppDataRecords(accountPeerId: accountPeerId, avatarName: hooks.avatarName, entityRecords: hooks.entityRecords)
        func updates(_ values: AppValueSignal) -> AppDataSignal { values |> map { LoomAppDataUpdate($0) } }
        func observe(_ start: @escaping (@escaping (Value) -> Void) -> () -> Void) -> AppDataSignal {
            Signal { subscriber in ActionDisposable(action: start { subscriber.putNext(LoomAppDataUpdate($0)) }) }
        }
        func visiblePeer(_ value: String, _ source: (PeerId) -> AppDataSignal) -> AppDataSignal? { peerId(value).map { visible($0, source($0)) } }
        func visiblePeer(_ value: Value, _ source: (PeerId) -> AppDataSignal) -> AppDataSignal? { peerId(value).map { visible($0, source($0)) } }
        switch requestRead.fields {
        case .newsSettings, .newsInterests, .newsHiddenChannels: return newsSettingsRead(requestRead)
        case .connection:
            let updating = engine.account.stateManager.isUpdating |> mapToSignal { busy -> Signal<Bool, NoError> in
                busy ? .single(true) |> delay(1, queue: .mainQueue()) : .single(false)
            }
            let network = engine.account.network.connectionStatus |> mapToSignal { state -> Signal<ConnectionStatus, NoError> in
                if case .online = state { return .single(state) }
                return .single(state) |> delay(1, queue: .mainQueue())
            }
            return combineLatest(queue: .mainQueue(), network, updating) |> map { state, busy in
                let connecting: (Bool) -> Value = { ["state": "connecting", "proxy": .bool($0)] }, updating: Value = ["state": "updating"]
                switch state {
                case .online: return LoomAppDataUpdate(busy ? updating : .null)
                case let .updating(proxy): return LoomAppDataUpdate(busy ? updating : connecting(proxy != nil))
                case let .connecting(proxy, _): return LoomAppDataUpdate(connecting(proxy != nil))
                case .waitingForNetwork: return LoomAppDataUpdate(["state": "waitingForNetwork"])
                }
            }
        case .audioPlaylistSavedIds: return audioPlaylistSavedIds()
        case .savedDialogs: return hooks.savedDialogs() |> map { [fields = hooks.dialogFields] list, isPrivate, clock in
                let rows = list.items.map { Value.record(fields($0)) }, peers = list.items.compactMap { $0.renderedPeer.peer?._asPeer() }
                return LoomAppDataUpdate(["ready": true, "items": .list(rows), "accountPeerId": .peerKey(accountPeerId),
                                          "privateSpace": .bool(isPrivate), "clock": clock], native: peers)
            }
        case .savedSearch(let query):
            guard !query.isEmpty else { return .single(LoomAppDataUpdate(["query": "", "items": []])) }
            let result = engine.messages.searchLocalSavedMessagesPeers(peerId: accountPeerId, query: query, indexNameMapping: [:])
            return combineLatest(result, hooks.visibility) |> map { peers, visibility in
                let visible = peers.filter { visibility.isVisible($0.id) }, items = visible.map { records.namedPeer($0, id: $0.id.toInt64()) }
                return LoomAppDataUpdate(["query": .string(query), "items": .list(items)], native: visible.map { $0._asPeer() })
            }
        case .resaleFloor(let title):
            return engine.payments.cachedStarGifts() |> map { gifts -> LoomAppDataUpdate in
                for case let .generic(gift) in gifts ?? [] where gift.title == title {
                    return LoomAppDataUpdate(gift.availability?.minResaleStars.map { .int(Int($0)) } ?? .null)
                }
                return .emptyUpdate
            }
        case .activeBids: return (hooks.context?.giftAuctionsManager.state ?? .single([])) |> map { [weak clockContext = hooks.context, sticker = hooks.stickerName] states in
                var files: [TelegramMediaFile] = []
                let items = states.compactMap { state -> Value? in
                    guard let amount = state.myState.bidAmount, case let .generic(gift) = state.gift else { return nil }
                    files.append(gift.file)
                    var row: LoomRecord = ["id": .string(String(gift.id)), "title": .string(gift.title ?? ""), "sticker": .string(sticker(gift.file)),
                        "start": .optionalInt(gift.auctionStartDate), "perRound": .int(Int(gift.auctionGiftsPerRound ?? 0)),
                        "amount": .int(Int(amount)), "place": .optionalInt(state.place), "bidPeerId": state.myState.bidPeerId.map { .peerKey($0) } ?? .null]
                    if case let .ongoing(_, _, _, _, _, _, date, _, round, total, _, _) = state.auctionState {
                        row["date"] = .int(Int(date))
                        row["round"] = .int(Int(round))
                        row["totalRounds"] = .int(Int(total))
                    }
                    return .record(row)
                }
                let offset = clockContext?.timeDifference ?? 0
                return LoomAppDataUpdate(["ready": true, "timeDifference": .double(offset), "timestamp": .int(Int(Date().timeIntervalSince1970 + offset)), "items": .list(items)], native: files)
            }
        case .auction(let inputGiftId): return auction(Int64(inputGiftId))
        case .receipt(let inputPeerId, let id):
            guard let peerId = peerId((inputPeerId.map(Value.string) ?? .null)) else { return nil }
            let receipt: Signal<BotPaymentReceipt, NoError> = engine.payments.requestBotPaymentReceipt(messageId: cloudMessage(peerId, id)) |> take(1) |> `catch` { _ in .complete() }
            return visible(peerId, receipt |> mapToSignal { [engine] receipt in
                engine.data.get(EngineItem.Peer.Peer(id: receipt.botPaymentId)) |> map { bot in LoomAppDataUpdate(Self.receipt(receipt, bot: bot)) }
            })
        case .canSend:
            return hooks.chatLocation |> mapToSignal { [data = engine.data, canSend = hooks.canSend] id, thread -> Signal<Bool, NoError> in
                guard let id else { return .single(false) }
                let peer = EngineItem.Peer.Peer(id: id)
                if let thread {
                    return data.subscribe(peer, EngineItem.Peer.ThreadData(id: id, threadId: thread)) |> map { peer, topic in
                        peer.map { canSend($0._asPeer(), true, topic) } ?? false
                    }
                }
                return data.subscribe(peer) |> map { peer in peer.map { canSend($0._asPeer(), false, nil) } ?? false }
            } |> distinctUntilChanged |> map { LoomAppDataUpdate(.bool($0)) }
        case .location:
            var revision = 0
            return hooks.chatLocation |> deliverOnMainQueue |> map { id, thread in
                revision &+= 1
                return LoomAppDataUpdate(["revision": .int(revision), "thread": .bool(thread != nil), "peer": id.map { .peerKey($0) } ?? .null])
            }
        case .names(let inputIds):
            let ids = [accountPeerId] + (inputIds).compactMap(peerId), requests = EngineDataList(ids.map(EngineItem.Peer.Peer.init(id:)))
            return combineLatest(engine.data.get(requests), hooks.visibility) |> take(1) |> map { peers, visibility in
                guard peers.first.flatMap({ $0 })?.id == accountPeerId else { return LoomAppDataUpdate([]) }
                let names = peers.compactMap { peer -> Value? in
                    guard let peer, peer.id == accountPeerId || visibility.isVisible(peer.id) else { return nil }
                    return records.namedPeer(peer, id: peer.id.toInt64())
                }
                return LoomAppDataUpdate(.list(names))
            }
        case .privacyTimer: return engine.privacy.requestAccountPrivacySettings() |> map { settings in
                let timeout = settings.messageAutoremoveTimeout
                return LoomAppDataUpdate(["available": .bool(timeout != nil), "timeout": .int(Int(timeout ?? 0))])
            }
        case .birthdays: return combineLatest(engine.account.stateManager.contactBirthdays, hooks.visibility) |> map { values, visibility in
                let date = Calendar(identifier: .gregorian).dateComponents([.day, .month], from: Date())
                let items = values.compactMap { id, birthday -> Value? in
                    guard visibility.isVisible(id) else { return nil }
                    return ["id": .peerKey(id), "day": .integer(birthday.day), "month": .integer(birthday.month)]
                }
                return LoomAppDataUpdate(["day": .int(date.day ?? 0), "month": .int(date.month ?? 0), "items": .list(items)])
            }
        case .staking(let inputMode, let inputActive):
            guard #available(macOS 10.15, *), let wallet = hooks.context?.walletContext, !inputMode.isEmpty else { return .single(.emptyUpdate) }
            return updates(staking(wallet, history: inputMode == "history", active: inputActive))
        case .walletRate:
            guard #available(macOS 10.15, *), let wallet = hooks.context?.walletContext else { return .single(LoomAppDataUpdate(["unitsPerGram": .null, "currencySymbol": ""])) }
            return wallet.state |> map { state in
                let units = state.fiat.selectedRate?.unitsPerGram, symbol = state.fiat.selectedCurrency.symbol
                return LoomAppDataUpdate(["unitsPerGram": units.flatMap { $0.isFinite ? .double($0) : nil } ?? .null, "currencySymbol": .string(symbol)])
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        case .walletBalance: return hooks.walletBalance() |> map { balance in LoomAppDataUpdate(.optionalInt(balance)) }
        case .paymentCountries: return .single(LoomAppDataUpdate(Self.billingCountries()))
        case .billing: return Signal { subscriber in
                let countries = Self.billingCountries()
                let publish = {
                    let date = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
                    subscriber.putNext(LoomAppDataUpdate(["countries": countries, "month": .int(date.month ?? 0), "year": .int(date.year ?? 0)]))
                }
                let center = NotificationCenter.default
                let observers = [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange].map { name in
                    center.addObserver(forName: name, object: nil, queue: .main) { _ in publish() }
                }
                publish()
                return ActionDisposable { observers.forEach { center.removeObserver($0) } }
            }
        case .discovery(let query, let inputAccounts):
            guard let data = hooks.discovery else { return nil }
            let account = engine.account, engine = engine, avatarName = hooks.avatarName, saved = LoomPeerAvatars.savedLookName(account.peerId, accountPeerId: account.peerId)
            func item(_ peer: Peer, target: PeerId? = nil, owner: Account? = nil, primary: Bool = false) -> Value {
                let owner = owner ?? account, isSelf = owner.peerId == peer.id
                return ["id": .string(String((target ?? peer.id).toInt64())), "peerId": .peerKey(peer.id),
                        "account": .string(String(owner.id.int64)), "primary": .bool(primary), "secret": .bool(target != nil),
                        "title": .string(peer.displayTitle), "forum": .bool(peerIsChannelForum(peer)), "isSelf": .bool(isSelf),
                        "avatar": .string(avatarName(peer.id)), "savedAvatar": .string(isSelf ? saved : ""),
                        "premium": .bool(EnginePeer(peer).isPremium), "isVerified": .bool(EnginePeer(peer).isVerified),
                        "isScam": .bool(EnginePeer(peer).isScam), "isFake": .bool(EnginePeer(peer).isFake),
                        "hasEmojiStatus": .bool(peer.emojiStatus != nil), "hasVerificationIcon": .bool(peer.verificationIconFileId != nil)]
            }
            func result(_ peers: [Value], _ native: Any, recent: [Value] = [], me: Value = .null, blocked: Bool = false) -> LoomAppDataUpdate {
                LoomAppDataUpdate(["ready": true, "accountsLimit": .int(normalAccountsLimit), "premiumBlocked": .bool(blocked),
                                   "recent": .list(recent), "peers": .list(peers), "me": me], native: native)
            }
            if Value.bool(inputAccounts) == true {
                let blocked = hooks.context?.premiumIsBlocked ?? true
                return hooks.activeAccounts |> take(1) |> map { accounts in result(accounts.map { item($0.1, owner: $0.0, primary: $0.2) }, accounts, blocked: blocked) }
            }
            if query.isEmpty {
                let ids = Array(data.recent().prefix(3))
                func lookup(_ ids: [PeerId]) -> Signal<[PeerId: EnginePeer], NoError> {
                    if ids.isEmpty { return .single([:]) }
                    return engine.data.get(EngineDataMap(ids.map { EngineItem.Peer.Peer(id: $0) })) |> map { $0.compactMapValues { $0 } }
                }
                return combineLatest(hooks.visibility, engine.peers.recentPeers() |> take(1), lookup(ids)) |> mapToSignal { visibility, recent, chats -> AppDataSignal in
                    let allowed = ids.filter { visibility.allowsActivity(from: $0) }
                    let partners = allowed.compactMap { (chats[$0]?._asPeer() as? TelegramSecretChat)?.associatedPeerId }
                    return lookup(partners) |> map { users in
                        var peers: [Peer] = []
                        if case let .peers(list) = recent { peers = list.filter { visibility.allowsActivity(from: $0.id) } }
                        let popular = peers.map { item($0) }
                        let rows = allowed.compactMap { id -> Value? in
                            guard let peer = chats[id]?._asPeer() else { return nil }
                            if let secret = peer as? TelegramSecretChat, !partners.isEmpty {
                                guard let userId = secret.associatedPeerId, let user = users[userId]?._asPeer() else { return nil }
                                peers.append(user)
                                return item(user, target: id)
                            }
                            peers.append(peer)
                            return item(peer)
                        }
                        return result(popular, peers, recent: rows)
                    }
                }
            }
            let local = combineLatest(([query.lowercased()] + query.transformKeyboard).uniqueElements.map { engine.contacts.searchLocalPeers(query: $0) })
            let remote = Signal<[EnginePeer], NoError>.single([]) |> then(engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { ($0 + $1).map(\.peer) })
            let me = engine.data.get(EngineItem.Peer.Peer(id: accountPeerId))
            var username = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if username.hasPrefix("@") { username.removeFirst() }
            return combineLatest(local, remote, me, hooks.visibility) |> map { matches, remote, me, visibility in
                let local = matches.flatMap { $0 }.compactMap { $0.chatMainPeer?._asPeer() }.filter { !($0 is TelegramSecretChat) }
                let global = remote.map { $0._asPeer() }, shown = (local + global).filter { visibility.allowsActivity(from: $0.id) }
                let strangers = global.filter { !visibility.isPrivate && visibility.hiddenPeerIds.contains($0.id) && username.count >= 4 && EnginePeer($0).addressName?.lowercased().hasPrefix(username) == true }
                let peers = shown + strangers
                return result(peers.map { item($0) }, peers + [me?._asPeer()].compactMap { $0 }, me: me.map { item($0._asPeer()) } ?? .null)
            }
        case .topics(let spec):
            guard let data = hooks.discovery, let peer = spec["peer"], let generation = spec["generation"] else { return nil }
            guard let id = peerId(peer) else { return .single(LoomAppDataUpdate(["peer": "", "generation": generation, "ready": false, "items": []])) }
            let name = hooks.stickerName, avatar = hooks.avatarName
            return combineLatest(chatListViewForLocation(chatListLocation: .forum(peerId: id), location: .Initial(100, nil), filter: nil, account: engine.account) |> map { $0.list } |> filter { !$0.isLoading } |> take(1), hooks.visibility) |> map { list, visibility in
                var files: [TelegramMediaFile] = [], peers: [Peer] = []
                let items = list.items.compactMap { row -> Value? in
                    guard visibility.allowsActivity(from: id) else { return nil }
                    let thread = Self.topicId(row)
                    var icon = "", image = "", title = ""
                    if let info = row.threadData?.info {
                        title = info.title
                        if let fileId = info.icon { icon = "emoji:\(fileId)" } else {
                            let file = data.icon(title, info.iconColor, thread == 1)
                            files.append(file)
                            icon = name(file) + ":inline"
                        }
                    } else if let peer = row.renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
                        guard visibility.allowsActivity(from: peer.id) else { return nil }
                        peers.append(peer)
                        (image, title) = (avatar(peer.id), peer.displayTitle)
                    }
                    return ["id": .string(String(thread)), "title": .string(title), "icon": .string(icon), "avatar": .string(image)]
                }
                return LoomAppDataUpdate(["peer": peer, "generation": generation, "ready": true, "items": .list(items)], native: LoomAppDataNatives(items: [peers, files]))
            }
        case .frequent:
            let users = engine.peers.recentPeers() |> mapToSignal { [engine] recent -> Signal<([EnginePeer], [PeerId: EnginePeer.Presence?]), NoError> in
                guard case let .peers(list) = recent else { return .single(([], [:])) }
                let peers = Array(list.lazy.map(EnginePeer.init).filter { peer in
                    guard case let .user(user) = peer else { return false }
                    return user.botInfo == nil && peer.id != accountPeerId && !peer.isDeleted
                }.prefix(15))
                return engine.data.subscribe(EngineDataMap(peers.map { EngineItem.Peer.Presence(id: $0.id) })) |> map { (peers, $0) }
            }
            return combineLatest(users, hooks.visibility) |> map { data, visibility in
                let peers = data.0.filter { visibility.isVisible($0.id) }
                return LoomAppDataUpdate(.list(peers.map { records.peer($0, presence: data.1[$0.id] ?? nil, contact: true) }), native: peers.map { $0._asPeer() })
            }
        case .searchPublic(let query):
            guard !query.isEmpty else { return .single(LoomAppDataUpdate(["query": "", "complete": false, "peers": []])) }
            let local = engine.contacts.searchLocalPeers(query: query.lowercased()) |> map { $0.compactMap { $0.chatMainPeer } }
            let remote = Signal<([EnginePeer], Bool), NoError>.single(([], false)) |> then(Signal<Void, NoError>.single(()) |> delay(0.4, queue: .mainQueue())
                |> mapToSignal { [engine] _ in engine.contacts.searchRemotePeers(query: query) } |> map { local, global in ((local + global).map(\.peer), true) })
            return combineLatest(local, remote, hooks.visibility) |> map { local, remote, visibility in
                var seen = Set<PeerId>()
                let peers = (local + remote.0).filter { visibility.isVisible($0.id) && seen.insert($0.id).inserted }
                let results = peers.map { records.peer($0, presence: nil, contact: true) }
                return LoomAppDataUpdate(["query": .string(query), "complete": .bool(remote.1), "peers": .list(results)], native: peers.map { $0._asPeer() })
            }
        case .reactionSenders: return peerList(engine.peers.channelsForPublicReaction(useLocalCache: false), limit: Int.max, records)
        case .publicChannels(let inputRequired):
            let required = inputRequired, slots: Signal<[EnginePeer], NoError> = required ? .single([]) |> then(publicChannelsAtLimit()) : .single([])
            return slots |> map { peers in
                let channels = peers.map { peer in records.peer(peer, presence: nil) { row in
                    if case let .channel(channel) = peer { row["created"] = .integer(channel.creationDate) }
                    row["username"] = .optionalString(peer.addressName)
                } }
                return LoomAppDataUpdate(["ready": true, "requiresUsername": .bool(required), "channels": .list(channels)], native: peers.map { $0._asPeer() })
            }
        case .groupStats(let inputPeerId): return visiblePeer(Value.string(inputPeerId), groupStats)
        case .channelBoosts(let inputPeer): return visiblePeer(inputPeer) { channelBoosts($0, records) }
        case .channelStats(let inputPeer): return visiblePeer(Value.string(inputPeer), channelStats)
        case .starMonetization(let inputPeer): return visiblePeer(Value.string(inputPeer), starMonetization)
        case .monetizationRevenue(let inputPeer, let inputOnlyTon): return visiblePeer(inputPeer) { monetizationRevenue($0, onlyTon: (inputOnlyTon ?? false)) }
        case .monetizationAdControls(let inputPeer, let inputActive): return visiblePeer(inputPeer) { monetizationAdControls($0, active: (inputActive ?? false)) }
        case .postStats(let inputId): return postStats(inputId)
        case .recommendedApps: return engine.peers.recommendedAppPeerIds() |> map { LoomAppDataUpdate(.list(($0 ?? []).map { .peerKey($0) })) }
        case .starsSubscription(let inputId): return starsSubscription(inputId, records)
        case .botUsername(let inputUsername, _):
            let name = inputUsername, checking = LoomAppDataUpdate(["username": .string(name), "status": "checking"])
            return .single(checking) |> then(engine.peers.checkBotUsername(name) |> delay(0.3, queue: .concurrentDefaultQueue()) |> map { result in
                    let status: Value
                    var limit: Value = .null
                    switch result {
                    case .available: status = "valid"
                    case let .suffixLimitExceeded(value): (status, limit) = ("suffixLimit", projectOptional(value, project))
                    case .purchaseAvailable: status = "invalid"
                    default: status = project(result)
                    }
                    return LoomAppDataUpdate(["username": .string(name), "status": status, "limit": limit])
                })
        case .me: return peer(accountPeerId, records)
        case .peer(let inputId): return visiblePeer(inputId) { peer($0, records) }
        case .mainPeer(let inputPeerId):
            guard let id = peerId(inputPeerId) else { return nil }
            return visible(id, combineLatest(engine.data.subscribe(EngineItem.Peer.RenderedPeer(id: id)), hooks.visibility) |> map { rendered, visibility in
                guard let peer = rendered?.chatOrMonoforumMainPeer, peer.id == accountPeerId || visibility.isVisible(peer.id) else { return .emptyUpdate }
                return LoomAppDataUpdate(records.peer(peer, presence: nil), native: [peer._asPeer()])
            })
        case .chat(let inputId): return visiblePeer(Value.string(inputId), chat)
        case .secretChat(let inputId): return visiblePeer(inputId) { id in
            engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.SecretChatKeyFingerprint(id: id))
            |> map { peer, fingerprint in LoomAppDataUpdate(LoomAppDataRecords.secretChat(peer, fingerprint: fingerprint)) }
        }
        case .usernames(let inputId): return visiblePeer(inputId) { id in
            engine.data.subscribe(EngineItem.Peer.Peer(id: id)) |> map { LoomAppDataUpdate($0.map(LoomAppDataRecords.usernames) ?? .null) }
        }
        case .starRating(let inputId): return visiblePeer(inputId) { id in
            engine.loomReadPeerView(id) |> map { LoomAppDataUpdate(LoomAppDataRecords.starRating($0.cachedData as? CachedUserData)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        }
        case .expandedPhoto(let inputId):
            guard let first = Optional(Value.string(inputId)), first != .string(""), let id = peerId(first) else { return .single(.emptyUpdate) }
            return visible(id, expandedPhoto(id))
        case .avatarVideo(let inputId):
            guard let first = Optional(Value.string(inputId)), first != .string(""), let id = peerId(first) else { return .single(.emptyUpdate) }
            return visible(id, avatarVideo(id))
        case .onlineCounts(let inputId, let mode):
            guard !inputId.isEmpty, let id = peerId(inputId), !mode.isEmpty else { return .single(.emptyUpdate) }
            return visible(id, onlineCounts(id, mode: mode))
        case .historyVisibility(let inputId): return visiblePeer(inputId) { id in
            engine.loomProfileView(peerId: id) |> map { view in
                let data = view.cachedData as? CachedChannelData, channel = peerViewMainPeer(view) as? TelegramChannel
                let linked = if case .known(.some)? = data?.linkedDiscussionPeerId { true } else { false }
                return LoomAppDataUpdate(["visible": .bool(data?.flags.contains(.preHistoryEnabled) ?? false), "title": .string(channel?.title ?? ""),
                    "linked": .bool(linked), "canUnlink": .bool(channel?.adminRights != nil && channel?.hasPermission(.pinMessages) == true)])
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        }
        case .communities: return communities()
        case .communityRequests(let inputId): return visiblePeer(Value.string(inputId), communityRequests)
        case .communityView(let inputId): return visiblePeer(Value.string(inputId), communityView)
        case .communityEdit(let inputId): return visiblePeer(Value.string(inputId), communityEdit)
        case .channelAdmins(let inputPeerId): return visiblePeer(Value.string(inputPeerId), channelAdmins)
        case .channelAdminInfo(let inputPeerId, let inputAdminId):
            guard let id = peerId(inputPeerId), let adminId = peerId(inputAdminId) else { return nil }
            return visible(id, channelAdminInfo(id, adminId: adminId))
        case .memberCount(let inputId):
            guard let id = peerId(inputId) else { return nil }
            return visible(id, Signal { [engine] subscriber in
                engine.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
                return (engine.data.subscribe(EngineItem.Peer.ParticipantCount(id: id))
                |> distinctUntilChanged).start(next: { count in subscriber.putNext(LoomAppDataUpdate(count.map(Value.int) ?? .null)) })
            })
        case .admins(let inputId, let limit):
            guard let id = peerId(inputId), let members = hooks.members else { return nil }
            let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: id))
            return visible(id, combineLatest(peer, members(id, .admins, limit), hooks.visibility)
            |> map { peer, page, visibility in LoomAppDataUpdate(records.admins(peer, page: page, limit: limit, visible: visibility.isVisible)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value }))
        case .banned(let peer, _, let limit), .restricted(let peer, let limit):
            let query = if case let .banned(_, text, _) = requestRead.fields { text } else { "" }
            guard let id = peerId(.string(peer)), let members = hooks.members else { return nil }
            return visible(id, combineLatest(members(id, read == .restricted ? .restricted : .banned(query), limit), hooks.visibility)
            |> map { page, visibility in LoomAppDataUpdate(records.banned(page, limit: limit, visible: visibility.isVisible)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value }))
        case .moderation(let inputId): return visiblePeer(inputId) { id in
            engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.CachedData(id: id),
                EngineItem.Configuration.Limits(), EngineItem.Configuration.App()) |> map { peer, cached, limits, config in
                let paid = { (key: String, fallback: Int) in (config.data?[key] as? Double).flatMap(Int.init(exactly:)) ?? fallback }
                return LoomAppDataUpdate(LoomAppDataRecords.moderation(peer?._asPeer(), cachedData: cached, maxMembers: Int(limits.maxSupergroupMemberCount),
                    maxStars: paid("stars_paid_message_amount_max", 10000), commissionPermille: paid("stars_paid_message_commission_permille", 850)))
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        }
        case .forum(let inputId), .permissions(let inputId): return visiblePeer(inputId) { id in
            let record = read == .forum ? LoomAppDataRecords.forum : LoomAppDataRecords.permissions
            return engine.data.subscribe(EngineItem.Peer.Peer(id: id)) |> map { LoomAppDataUpdate(record($0)) } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        }
        case .visibility(let inputId): return visiblePeer(inputId) { self.peerVisibility($0) }
        case .discussionCandidates:
            let groups = engine.peers.availableGroupsForChannelDiscussion() |> `catch` { _ -> Signal<[EnginePeer], NoError> in .single([]) }
            return combineLatest(groups, hooks.visibility) |> map { groups, visibility in
                let peers = groups.map { $0._asPeer() }.filter { visibility.isVisible($0.id) }
                return LoomAppDataUpdate(.list(peers.map { .peerKey($0.id) }), native: peers)
            }
        case .discussionLink(let inputId): return visiblePeer(inputId) { id in
            combineLatest(engine.loomProfileView(peerId: id), hooks.visibility) |> map { view, visibility in
                let main = peerViewMainPeer(view) as? TelegramChannel
                var linked: Peer?
                if case let .known(linkedId?)? = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId, visibility.isVisible(linkedId) {
                    linked = view.peers[linkedId]
                }
                let isBroadcast: Bool
                if case .broadcast = (linked as? TelegramChannel)?.info { isBroadcast = true } else { isBroadcast = false }
                return LoomAppDataUpdate([
                    "id": .string(linked.map { String($0.id.toInt64()) } ?? ""),
                    "channel": .bool(isBroadcast),
                    "mainCanPin": .bool(main?.hasPermission(.pinMessages) ?? false),
                    "linkedCanPin": .bool((linked as? TelegramChannel)?.hasPermission(.pinMessages) ?? false)
                ], native: linked.map { [$0] })
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        }
        case .contactLink(let inputEnabled, _): return updates(inputEnabled ? engine.loomContactLinks() : .single(.null))
        case .nonContactFee(let inputEnabled):
            guard inputEnabled else { return .single(LoomAppDataUpdate(.null)) }
            _ = engine.privacy.updateGlobalPrivacySettings().startStandalone()
            return updates(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()) |> map { settings in
                if case let .paidMessages(amount) = settings.nonContactChatsPrivacy, amount.value > 0 { return .int(Int(amount.value)) }
                return .int(0)
            })
        case .timeDifference: return .single(LoomAppDataUpdate(.int(Int(hooks.context?.timeDifference ?? 0))))
        case .blocked(let limit):
            guard let context = hooks.context?.blockedPeersContext else { return nil }
            return blocked(context, limit: limit, records)
        case .top(let inputLimit):
            guard let limit = inputLimit else { return nil }
            let peers = engine.peers.recentPeers() |> map { recent -> [EnginePeer] in
                if case let .peers(peers) = recent { return peers.map(EnginePeer.init) }
                return []
            }
            return peerList(peers, limit: limit, records)
        case .opened(let inputLimit):
            guard let limit = inputLimit else { return nil }
            let engine = engine
            let peers = hooks.recentlyOpened |> distinctUntilChanged |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
                let unique = ids.reduce(into: [PeerId]()) { list, id in if !list.contains(id) { list.append(id) } }.prefix(LoomAppData.maxPeerList)
                return engine.data.subscribe(EngineDataList(unique.map(EngineItem.Peer.Peer.init))) |> map { $0.compactMap { $0 } }
            }
            return peerList(peers, limit: limit, records)
        case .recommendedBots(let inputPeerId): return visiblePeer(inputPeerId) { id in
            engine.peers.recommendedBots(peerId: id) |> deliverOnMainQueue |> map { [record = hooks.recommendation] result in
                let bots = result?.bots
                return LoomAppDataUpdate(["ready": true, "bots": bots.map { .list($0.map { record($0, nil) }) } ?? .null], native: bots?.map { $0._asPeer() })
            }
        }
        case .recommendedChannels(let inputPeerId): return visiblePeer(inputPeerId) { id in
            engine.peers.recommendedChannels(peerId: id) |> deliverOnMainQueue |> map { [record = hooks.recommendation] result in
                let channels = result?.channels
                return LoomAppDataUpdate(["channels": channels.map { .list($0.map { record($0.peer, $0.subscribers) }) } ?? .null], native: channels?.map { $0.peer._asPeer() })
            }
        }
        case .groupsInCommon(let inputPeerId): return visiblePeer(Value.string(inputPeerId), groupsInCommon)
        case .pollPreset(let inputSession): return pollComposers[inputSession].map { .single(LoomAppDataUpdate($0.preset)) }
        case .pollAttachments(let inputSession): return pollComposers[inputSession].map { updates($0.attachments) }
        case .pollVoters(let inputPeerId, let number), .pollTimeline(let inputPeerId, let number), .message(let inputPeerId, let number):
            guard let peer = peerId(inputPeerId) else { return nil }
            let id = cloudMessage(peer, number)
            if read == .pollVoters { return visible(peer, pollVoters(id)) }
            if read == .pollTimeline { return visible(peer, pollTimeline(id)) }
            return visible(peer, engine.data.subscribe(EngineItem.Messages.Message(id: id)) |> map { LoomAppDataUpdate($0.map(records.message) ?? .null) })
        case .history(let inputPeerId, let inputLimit, let inputCursor):
            guard let id = peerId(inputPeerId), let limit = inputLimit else { return nil }
            let before = inputCursor.flatMap(TelegramReadMessageCursor.init).map(messageIndex)
            guard (inputCursor.map(Value.string) ?? .null) == .null || (before?.id.peerId == id && before?.id.namespace == Namespaces.Message.Cloud) else { return nil }
            return visible(id, history(id, limit: limit, before: before, records))
        case .chatCalendar(let inputPeerId, let inputMonth):
            guard let id = peerId((inputPeerId.map(Value.string) ?? .null)) else { return .single(LoomAppDataUpdate(["canSelect": false, "previews": .record([:])])) }
            return visible(id, chatCalendar(id, month: inputMonth))
        case .unread(let inputPeerId): return visiblePeer(Value.string(inputPeerId), unread)
        case .chats(let group, let size), .chatPage(let group, let size, _):
            guard let folder = group.flatMap(Int32.init(exactly:)), let limit = size else { return nil }
            let cursor: Value = if case let .chatPage(_, _, token?) = requestRead.fields { .string(token) } else { .null }
            let before = cursor.asString.flatMap { LoomChatPosition.index($0, folder: folder) }
            guard cursor == .null || before != nil else { return nil }
            return chats(folder: folder, limit: limit, before: before, paged: read == .chatPage, records)
        case .folders: return combineLatest(engine.peers.updatedChatListFilters(), hooks.visibility) |> map { filters, visibility in
                LoomAppDataUpdate(.list(filters.compactMap { records.folder($0, isVisible: visibility.isVisible) }))
            }
        case .directory, .contacts:
            if case .directory(false) = requestRead.fields { return .never() }
            return combineLatest(engine.data.subscribe(EngineItem.Contacts.List(includePresences: true)), hooks.visibility) |> map { [weak clockContext = hooks.context] list, visibility in
                var seen = Set<PeerId>()
                let peers = list.peers.filter { visibility.isVisible($0.id) && seen.insert($0.id).inserted }
                let items = Value.list(peers.map { records.peer($0, presence: list.presences[$0.id], contact: read == .directory) })
                let data: Value = read == .contacts ? items : ["items": items, "now": .int(Int(Date().timeIntervalSince1970)), "timeDifference": .double(clockContext?.timeDifference ?? 0)]
                return LoomAppDataUpdate(data, native: peers.map { $0._asPeer() })
            }
        case .limits: return engine.data.subscribe( EngineItem.Peer.Peer(id: accountPeerId),
                EngineItem.Configuration.UserLimits(isPremium: false), EngineItem.Configuration.UserLimits(isPremium: true), EngineItem.Configuration.Limits()
            ) |> map { peer, free, premium, chat in
                let isPremium = peer?.isPremium ?? false
                return LoomAppDataUpdate(.record(["premium": .bool(isPremium), "current": records.limits(isPremium ? premium : free), "free": records.limits(free),
                    "max": records.limits(premium), "maxGroupMembers": .integer(chat.maxGroupMemberCount), "maxSupergroupMembers": .integer(chat.maxSupergroupMemberCount)]))
            }
        case .checkThemeSlug(let inputSlug):
            guard let slug = inputSlug else { return .single(LoomAppDataUpdate(.null)) }
            func result(_ status: String) -> LoomAppDataUpdate { LoomAppDataUpdate(["slug": .string(slug), "status": .string(status)]) }
            let check = getTheme(account: engine.account, slug: slug) |> map { _ in result("taken") }
                |> `catch` { error -> AppDataSignal in .single(result(error == .slugInvalid ? "invalid" : "")) }
            return .single(LoomAppDataUpdate(.null)) |> then(check |> delay(0.2, queue: .mainQueue()))
        case .nightSchedule, .nightThemes:
            guard let manager = hooks.accountManager else { return nil }
            let preferences = autoNightSettings(accountManager: manager)
            if read == .nightSchedule {
                return preferences |> map { [solar = hooks.solarTimes] settings in
                    var schedule: Value = .null, sun: Value = .null
                    switch settings.schedule {
                    case let .sunrise(latitude, longitude, geo):
                        schedule = ["kind": "sunrise", "latitude": .double(latitude), "longitude": .double(longitude), "geo": .optionalString(geo)]
                        sun = solar(latitude, longitude)
                    case let .timeSensitive(from, to): schedule = ["kind": "hours", "from": .int(Int(from)), "to": .int(Int(to))]
                    case nil: break
                    }
                    return LoomAppDataUpdate(["ready": true, "schedule": schedule, "system": .bool(settings.systemBased), "sun": sun])
                }
            }
            return hooks.nightThemes(combineLatest(preferences, engine.themes.themes(accountManager: manager)))
                |> map { LoomAppDataUpdate($0.0, native: CatalogBinding(install: $0.1)) }
        case .settingsCatalog(let inputMode):
            guard inputMode != "off" else { return .single(LoomAppDataUpdate(.null)) }
            return hooks.settingsCatalog(inputMode == "recent") |> map { LoomAppDataUpdate($0.0, native: CatalogBinding(install: $0.1)) }
        case .config(let key):
            return engine.data.subscribe(EngineItem.Configuration.App())
            |> map { configuration in LoomAppDataUpdate(LoomAppDataRecords.json(configuration.data?[key], depth: 0)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        case .emojiGame:
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.EmojiGame()) |> map { game in
                guard case let .available(info) = game else { return LoomAppDataUpdate(["parameters": [], "previousStake": .null]) }
                return LoomAppDataUpdate(["parameters": .list(info.parameters.map(Value.integer)), "previousStake": .integer(info.previousStake)])
            }
        case .stars, .ton:
            let force = if case .stars(true) = requestRead.fields { true } else { false }
            return (read == .stars ? LoomAppDataAccountHooks.balance(hooks.context?.starsContext, force: force) : hooks.ton) |> map { state in
                guard let state else { return LoomAppDataUpdate(["available": false, "ready": false, "balance": 0, "nanos": 0]) }
                return LoomAppDataUpdate(.record(["available": true, "ready": .bool(!state.isLoading), "balance": .integer(state.balance.value),
                    "nanos": .integer(state.balance.nanos)]))
            }
        case .countries:
            guard let accountManager = hooks.accountManager else { return nil }
            let flag = hooks.countryFlag
            return hooks.languageCode |> distinctUntilChanged |> mapToSignal { [engine] language in
                engine.localization.getCountriesList(accountManager: accountManager, langCode: language)
            } |> map { countries in LoomAppDataUpdate(.list(countries.map { LoomAppDataRecords.country($0, flag: flag($0.id)) })) }
        case .defaultTimer: return engine.data.subscribe(EngineItem.Configuration.GlobalAutoremoveTimeout()) |> map { LoomAppDataUpdate(["seconds": .int(Int($0 ?? 0))]) }
        case .archiveSettings: return archiveSettings.updates()
        case .sessions, .session:
            guard let sessions = hooks.context?.activeSessionsContext else { return nil }
            let id: Int64? = if case let .session(key) = requestRead.fields { Int64(key) } else { nil }
            return combineLatest(queue: .mainQueue(), sessions.state, hooks.sessionEnvironment()) |> mapToSignal { state, environment -> AppDataSignal in
                if let id {
                    guard let session = state.sessions.first(where: { $0.hash == id }) else { return .complete() }
                    return .single(LoomAppDataUpdate(environment.details(session)))
                }
                return .single(LoomAppDataUpdate(environment.list(state)))
            }
        case .languages:
            guard let manager = hooks.accountManager else { return nil }
            let list = engine.data.subscribe(EngineItem.Configuration.LocalizationList()), me = engine.data.subscribe(EngineItem.Peer.Peer(id: accountPeerId))
            return combineLatest(list, baseAppSettings(accountManager: manager), hooks.languageCatalog(), me, FastSettings.rightToLeftInterfaceEnabledSignal)
            |> map { list, settings, catalog, peer, rtl in
                LoomAppDataUpdate(LoomAppDataRecords.languages(list, settings, catalog, premium: peer?.isPremium ?? false, rtl: rtl))
            }
        case .downloadSettings(let kind):
            let postbox = engine.account.postbox
            return combineLatest(automaticDownloadSettings(postbox: postbox), autoplayMediaSettings(postbox: postbox)) |> map { settings, autoplay in
                let value = settings.categories.loomCategory(kind)
                return LoomAppDataUpdate(.record(["ready": true, "privateChats": .bool(value.privateChats), "groupChats": .bool(value.groupChats),
                    "channels": .bool(value.channels), "fileSize": .optionalInt(value.fileSize), "preload": .bool(autoplay.preloadVideos)]))
            }
        case .blockedPeers:
            guard let blocked = hooks.context?.blockedPeersContext else { return nil }
            return combineLatest(blocked.state, hooks.visibility) |> map { state, visibility in
                let peers = state.peers.compactMap { visibility.isVisible($0.peerId) ? $0.peer : nil }
                return LoomAppDataUpdate(.record(["loading": .bool(state.isLoadingMore), "canLoadMore": .bool(state.canLoadMore),
                    "ids": .list(peers.map { .peerKey($0.id) }), "peers": .list(peers.map { records.namedPeer(EnginePeer($0), id: $0.id.toInt64()) })
                ]), native: peers)
            }
        case .webSessions:
            guard let web = hooks.context?.webSessions else { return nil }
            return combineLatest(web.state, hooks.visibility) |> map { state, visibility in
                var peers: [Peer] = []
                let items = state.sessions.compactMap { session -> Value? in
                    guard visibility.isVisible(session.botId), let peer = state.peers[session.botId] else { return nil }
                    peers.append(peer._asPeer())
                    return records.namedPeer(peer, id: session.hash, fields: ["domain": .string(session.domain), "browser": .string(session.browser),
                        "platform": .string(session.platform), "ip": .string(session.ip), "region": .string(session.region), "dateActive": .integer(session.dateActive)])
                }
                return LoomAppDataUpdate(.record(["ready": true, "loading": .bool(state.isLoadingMore), "count": .int(state.sessions.count), "items": .list(items)
                ]), native: peers)
            }
        case .notificationSounds(let inputTarget): return notificationTones.sounds((inputTarget.map(Value.record) ?? .null))
        case .notificationPreferences: return notificationTones.preferences()
        case .myBoosts: return myBoosts(records)
        case .inactiveChannels: return inactiveChannels(records)
        case .storageExceptions: return storageExceptions(records)
        case .lockdownPrivacy(let inputLoad): return lockdownPrivacy.read(load: (inputLoad ?? false))
        case .termsOfService: return termsOfService()
        case .proxyPing(let inputServer, let checks):
            guard let server = Self.proxyServer(Value.record(inputServer)), checks > 0 else { return .single(.emptyUpdate) }
            return proxyStatus(server) |> map { LoomAppDataUpdate($0) }
        case .checkPublicName, .checkUsername:
            let name: String, target: PeerId?
            switch requestRead.fields {
            case .checkUsername(let text?): (name, target) = (text, nil)
            case .checkPublicName(let text, let peer) where !text.isEmpty: (name, target) = (text, peer.flatMap { peerId(.string($0)) })
            default: return .single(.emptyUpdate)
            }
            let domain: AddressNameDomain = read == .checkUsername ? .account : .peer(target ?? PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0)))
            let check = engine.peers.validateAddressNameInteractive(domain: domain, name: name) |> map { LoomAppDataUpdate(Self.usernameCheck($0, name: name)) }
            return read == .checkUsername ? .single(LoomAppDataUpdate(["username": .string(name)])) |> then(check) : check
        case .reactionNotifications: return notificationTones.reactions()
        case .notificationCategory(let inputCategory): return notificationTones.category(inputCategory, records)
        case .notificationException(let inputPeer, let inputCategory): return visiblePeer(inputPeer) { notificationTones.exception($0, inputCategory) }
        case .passcodeSettings:
            guard let accountManager = hooks.accountManager else { return nil }
            let walletAvailable = engine.data.subscribe(EngineItem.Configuration.App()) |> map { $0.data?["wallet_available"] as? Bool ?? false } |> distinctUntilChanged
            return combineLatest(accountManager.accessChallengeData(), passcodeSettingsView(accountManager), additionalSettings(accountManager: accountManager), hooks.walletProtection, walletAvailable)
            |> map { passcode, settings, additional, wallet, walletAvailable in
                LoomAppDataUpdate(["ready": true, "biometric": true, "useTouchId": .bool(additional.useTouchId), "walletAvailable": .bool(walletAvailable),
                    "hasPasscode": .bool(passcode.data != .none), "timeout": .optionalInt(settings.timeout),
                    "walletProtection": wallet.map { ["enabled": .bool($0.enabled), "biometricsEnabled": .bool($0.biometricsEnabled)] } ?? .null,
                    "walletBiometricsAvailable": .bool(LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil))])
            }
        case .networkUsage:
            let account = engine.account
            networkUsageResets = 0
            networkUsageRevision.set(0)
            return networkUsageRevision.get() |> mapToSignal { resets in accountNetworkUsageStats(account: account, reset: resets > 0 ? [.wifi, .cellular] : []) }
            |> map { stats in
                LoomAppDataUpdate(LoomAppDataRecords.networkUsage(since: stats.resetWifiTimestamp, wifi: [
                    ("messages", stats.generic.wifi), ("photos", stats.image.wifi), ("videos", stats.video.wifi), ("audio", stats.audio.wifi), ("files", stats.file.wifi)]))
            }
        case .dataStorage: return dataStorageState()
        case .linkPreview(let inputSession, let inputUrl): return linkPreviews[inputSession].map { updates($0(inputUrl)) }
        case .game(let inputSource): return gameSources[inputSource]?.updates
        case .profileMedia(let inputSession):
            guard let profile = profileMedia[inputSession] else { return nil }
            profile.start()
            return updates(profile.state)
        case .storyViewer(let inputSession), .webAppPage(let inputSession): return (read == .storyViewer ? openStories : webPages)[inputSession].map { observe($0.state) }
        case .webAppTabs(let inputSession), .webAppFind(let inputSession):
            guard let browser = browsers[inputSession] else { return nil }
            if read == .webAppTabs { browser.start() }
            return updates((read == .webAppTabs ? browser.tabs : browser.find))
        case .sharedMedia(let inputSession), .mediaSensitivity(let inputSession): return sharedMediaSources[inputSession].map { updates(read == .sharedMedia ? $0.state : $0.sensitivity) }
        case .audioTracks(let inputSource): return audioSources[inputSource]?.browse()
        case .searchAudio(let inputSource, let inputQuery): return audioSources[inputSource]?.search(inputQuery)
        case .memberList(let inputSession): return memberLists[inputSession]?.rows
        case .mediaPanel(let inputSession), .mediaBar(let inputSession), .mediaAlbums(let inputSession), .mediaGrid(let inputSession), .mediaPending(let inputSession):
            return storyMediaSources[inputSession]?.signals[read].map { updates($0 |> deliverOnMainQueue) }
        case .postPreferences(let inputSession), .postingAccount(let inputSession), .audienceNames(let inputSession, _), .storyAlbums(let inputSession, _): return storyPosts[inputSession].map { updates($0.read(requestRead)) }
        case .viewerStats(let inputSource): return viewerSources[inputSource].map { .single(LoomAppDataUpdate($0.stats)) }
        case .viewers(let inputSource, let inputMode, let inputSort, let inputQuery): return viewerSources[inputSource]?.page(mode: inputMode, sort: inputSort, query: inputQuery)
        case .storyComposer(let inputSession): return storyEditors[inputSession].map { observe($0.state) }
        case .storyMentions(let inputSession, let inputQuery): return storyEditors[inputSession].map { storyMentions($0, query: inputQuery) }
        case .storySearch(let inputSource):
            guard let search = storySearches[inputSource] else { return nil }
            return combineLatest(search.list.state, hooks.visibility) |> deliverOnMainQueue |> map { page, visibility in
                LoomAppDataUpdate([ "ready": true, "loading": .bool(page.isLoading), "hasCache": .bool(page.hasCache),
                    "hasMore": .bool(page.loadMoreToken != nil), "totalCount": .int(page.totalCount), "accountPeerId": .peerKey(accountPeerId),
                    "items": search.records(page.items.filter { visibility.isVisible($0.id.peerId) })])
            }
        case .albumStories(let inputSource): return storyAlbums[inputSource].map { visible($0.peerId, $0.updates) }
        case .articleDocument(let key), .articleViewport(let key, _, _), .articleAudio(let key), .articleMedia(let key):
            let width = if case .articleViewport(_, let width, _) = requestRead.fields { width } else { 720.0 }
            guard let subscribe = articles[key] else { return nil }
            return observe { subscribe(read.rawValue, width, $0) }
        case .articleSerif: return ivAppearance(postbox: engine.account.postbox) |> map { LoomAppDataUpdate(.bool($0.fontSerif)) }
        case .agentConfiguration(let inputReload): return agentConfiguration(reload: inputReload != 0)
        case .agentModels(let inputProviderId, let inputQuery, let inputOffset, let inputRevision): return agentModels(provider: inputProviderId, query: inputQuery, offset: inputOffset, revision: Value.int(inputRevision))
        case .agentProviders(let inputReload): return agentProviders(reload: inputReload != 0)
        case .recentCalls: return recentCalls()
        case .displayAs(let inputPeerId):
            guard let id = peerId(inputPeerId) else { return nil }
            let identities = hooks.callIdentities
            return visible(id, combineLatest(engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: id),
                engine.data.subscribe(EngineItem.Peer.Peer(id: accountPeerId), EngineItem.Peer.Peer(id: id))) |> map { peers, pair in
                guard let account = pair.0?._asPeer(), let chat = pair.1?._asPeer() else { return .emptyUpdate }
                return LoomAppDataUpdate(identities(peers, account, chat), native: [account] + peers.map { $0.peer._asPeer() })
            })
        case .room(let key, _), .roomLevels(let key), .roomConnection(let key):
            guard let room = rooms[key] else { return nil }
            if case .room(_, let count) = requestRead.fields { return observe { room.state(count, $0) } }
            return observe(read == .roomLevels ? room.levels : room.connection)
        case .groupSettings(let inputSession), .groupCaptions(let inputSession), .groupCredentials(let inputSession):
            guard let active = activeCalls[inputSession] else { return nil }
            if read == .groupCaptions { return updates(active.captions) }
            if read == .groupCredentials {
                return active.credentials.get() |> map { credentials in
                    guard let credentials else { return .emptyUpdate }
                    return LoomAppDataUpdate(LoomAppData.streamCredentials(url: credentials.url, key: credentials.streamKey))
                }
            }
            return updates(active.settings)
        case .streamCredentials(let inputPeerId):
            guard let id = peerId((inputPeerId.map(Value.int) ?? .null)) else { return nil }
            return visible(id, engine.calls.getGroupCallStreamCredentials(peerId: id, isLiveStream: true, revokePreviousCredentials: false)
                |> map { LoomAppDataUpdate(LoomAppData.streamCredentials(url: $0.url, key: $0.streamKey)) } |> `catch` { _ in .single(LoomAppDataUpdate(["failed": true])) })
        case .stealthMode:
            return engine.data.subscribe(EngineItem.Configuration.StoryConfigurationState()) |> map { [weak clockContext = hooks.context] configuration in
                let state = configuration.stealthModeState
                return LoomAppDataUpdate(LoomAppData.stealthMode(activeUntil: state.activeUntilTimestamp,
                    cooldownUntil: state.cooldownUntilTimestamp, timeDifference: clockContext?.timeDifference ?? 0))
            }
        case .stickerPreferences:
            let postbox = engine.account.postbox
            return combineLatest(stickerSettings(postbox: postbox), autoplayMediaSettings(postbox: postbox)) |> map { settings, autoplay in
                let mode = Self.suggestionModes.first { $0.value == settings.emojiStickerSuggestionMode }?.key
                return LoomAppDataUpdate(.record([
                    "suggest": .string(mode ?? ""), "loop": .bool(autoplay.loopAnimatedStickers), "dynamicOrder": .bool(settings.dynamicPackOrder)]))
            }
        case .quickReaction:
            let settings = engine.account.postbox.preferencesView(keys: [PreferencesKeys.reactionSettings]), name = hooks.stickerName
            return combineLatest(settings, engine.stickers.availableReactions()) |> map { preferences, available in
                let value = preferences.values[PreferencesKeys.reactionSettings]?.get(ReactionSettings.self) ?? .default
                var files: [TelegramMediaFile] = []
                func reaction(_ item: AvailableReactions.Reaction?) -> Value {
                    guard let item, case let .builtin(emoji) = item.value else { return .null }
                    let file = item.staticIcon._parse()
                    files.append(file)
                    return ["emoji": .string(emoji), "media": .string(name(file))]
                }
                let selected: Value = switch value.quickReaction {
                case let .custom(id): .record(["custom": .string(String(id))])
                case .builtin: reaction(available?.reactions.first { $0.isEnabled && $0.value == value.quickReaction })
                case .stars: .null
                }
                let fallback = reaction(available?.reactions.first { $0.isEnabled })
                return LoomAppDataUpdate(.record(["selected": selected, "fallback": fallback]), native: files)
            }
        case .availableReactions:
            return engine.stickers.availableReactions() |> map { available in
                guard let available else { return LoomAppDataUpdate(.null) }
                var files: [TelegramMediaFile] = []
                let items = available.reactions.map { item -> Value in
                    files.append(item.activateAnimation._parse())
                    let id: String
                    let reaction: Value
                    switch item.value {
                    case let .builtin(emoji):
                        id = emoji
                        reaction = .record(["builtin": .string(emoji)])
                    case let .custom(fileId):
                        id = "custom:\(fileId)"
                        reaction = .record(["custom": .string(String(fileId))])
                    case .stars:
                        id = "stars"
                        reaction = .record(["stars": .bool(true)])
                    }
                    return .record([
                        "id": .string(id),
                        "title": .string(item.title),
                        "isEnabled": .bool(item.isEnabled),
                        "isPremium": .bool(item.isPremium),
                        "fileId": .string(String(item.activateAnimation.fileId.id)),
                        "reaction": reaction,
                    ])
                }
                return LoomAppDataUpdate(.list(items), native: files)
            }
        case .stickerPacks(let inputKind):
            guard let namespace = Self.stickerNamespace(Value.string(inputKind)) else { return nil }
            let packInfos = stickerPackInfos
            return engine.data.subscribe(EngineItem.ItemCollections.InstalledPackInfos(namespace: namespace)) |> map { [name = hooks.stickerName] entries in
                var files: [TelegramMediaFile] = []
                var cache: [Int64: (info: StickerPackCollectionInfo, value: Value)] = [:]
                let items = entries.compactMap { entry -> Value? in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    let record = LoomAppDataRecords.stickerPack(info, topItem: entry.firstItem as? StickerPackItem, stored: entry.count, installed: nil, name: name, files: &files)
                    cache[info.id.id] = (info, record)
                    return record
                }
                _ = packInfos.modify { current in var next = current; for (k, v) in cache { next[k] = v }; return next }
                return LoomAppDataUpdate(.list(items), native: files)
            }
        case .animatedEmoji(let inputTexts): return animatedEmoji(inputTexts)
        case .groupStickerPack(let inputPeerId):
            let name = hooks.stickerName, packInfos = stickerPackInfos
            return visiblePeer(inputPeerId) { id in
                self.engine.peers.peerSpecificStickerPack(peerId: id) |> map { data in
                    var files: [TelegramMediaFile] = []
                    let pack: Value
                    if let (info, items) = data.packInfo {
                        let parsed = info._parse()
                        let record = LoomAppDataRecords.stickerPack(parsed, topItem: items.first as? StickerPackItem, stored: Int32(items.count), installed: nil, name: name, files: &files)
                        _ = packInfos.modify { var next = $0; next[parsed.id.id] = (parsed, record); return next }
                        pack = record
                    } else {
                        pack = .null
                    }
                    return LoomAppDataUpdate(.record(["ready": .bool(true), "pack": pack]), native: files)
                }
            }
        case .stickerPackById(let inputId, let inputAccessHash):
            guard let id = Int64(inputId), let hash = Int64(inputAccessHash) else { return nil }
            let name = hooks.stickerName, packInfos = stickerPackInfos
            return engine.stickers.loadedStickerPack(reference: .id(id: id, accessHash: hash), forceActualized: false) |> mapToSignal { result -> AppDataSignal in
                guard case let .result(info, items, _) = result else { return .complete() }
                var files: [TelegramMediaFile] = []
                let parsed = info._parse()
                let record = LoomAppDataRecords.stickerPack(parsed, topItem: items.first, stored: Int32(items.count), installed: nil, name: name, files: &files)
                _ = packInfos.modify { var next = $0; next[parsed.id.id] = (parsed, record); return next }
                return .single(LoomAppDataUpdate(record, native: files))
            }
        case .resolveStickerPack(let inputShortName):
            let shortName = inputShortName, name = hooks.stickerName, packInfos = stickerPackInfos
            return engine.stickers.loadedStickerPack(reference: .name(shortName), forceActualized: false) |> map { result in
                switch result {
                case .fetching:
                    return LoomAppDataUpdate(.record(["shortName": .string(shortName), "status": .string("fetching"), "pack": .null]))
                case .none:
                    return LoomAppDataUpdate(.record(["shortName": .string(shortName), "status": .string("none"), "pack": .null]))
                case let .result(info, items, _):
                    var files: [TelegramMediaFile] = []
                    let parsed = info._parse()
                    let record = LoomAppDataRecords.stickerPack(parsed, topItem: items.first, stored: Int32(items.count), installed: nil, name: name, files: &files)
                    _ = packInfos.modify { var next = $0; next[parsed.id.id] = (parsed, record); return next }
                    return LoomAppDataUpdate(.record(["shortName": .string(shortName), "status": .string("result"), "pack": record]), native: files)
                }
            }
        case .searchEmojiPacks(let inputQuery):
            let query = inputQuery, name = hooks.stickerName, packInfos = stickerPackInfos
            return engine.stickers.searchEmojiSetsRemotely(query: query) |> map { result in
                var files: [TelegramMediaFile] = []
                var seen = Set<ItemCollectionId>()
                var cache: [Int64: (info: StickerPackCollectionInfo, value: Value)] = [:]
                let items: [Value] = result.infos.compactMap { id, rawInfo, rawItem, _ in
                    guard let info = rawInfo as? StickerPackCollectionInfo, let item = rawItem as? StickerPackItem, seen.insert(id).inserted else { return nil }
                    let record = LoomAppDataRecords.stickerPack(info, topItem: item, stored: info.count, installed: nil, name: name, files: &files)
                    cache[info.id.id] = (info, record)
                    return record
                }
                _ = packInfos.modify { current in var next = current; for (k, v) in cache { next[k] = v }; return next }
                return LoomAppDataUpdate(.record(["query": .string(query), "items": .list(items)]), native: files)
            }
        case .avatarDefaults(let inputPeerId, let emojiText):
            return visiblePeer(inputPeerId) { id in
                let emojies = self.engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false)
                let stickers = self.engine.account.postbox.itemCollectionsView(
                    orderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudSavedStickers],
                    namespaces: [Namespaces.ItemCollection.CloudStickerPacks],
                    aroundIndex: nil,
                    count: 1
                )
                let wallpapers = self.engine.themes.wallpapers()
                let peer = self.engine.account.postbox.loadedPeerWithId(id)
                let loading = LoomAppDataUpdate(.record(["ready": .bool(false), "names": .list([]), "emojis": .record([:]), "stickers": .record([:]), "patterns": .list([])]))
                return .single(loading) |> then(combineLatest(wallpapers, emojies, peer, stickers) |> mapToSignal { wallpapers, pack, peer, stickers -> AppDataSignal in
                    guard case let .result(_, items, _) = pack else { return .complete() }
                    func fileRecord(_ file: TelegramMediaFile) -> Value {
                        let width: Value = file.dimensions.map { .double(Double($0.width)) } ?? .null
                        let height: Value = file.dimensions.map { .double(Double($0.height)) } ?? .null
                        return .record([
                            "key": .string("\(file.fileId.namespace):\(file.fileId.id)"),
                            "width": width,
                            "height": height,
                        ])
                    }
                    let packFiles = items.lazy.map { $0.file._parse() }
                    let matching = emojiText.isEmpty ? nil : packFiles.first { file in
                        file.attributes.contains { if case let .Sticker(displayText, _, _) = $0 { return displayText == emojiText }; return false }
                    }
                    let emojiFiles = ["matching": matching, "first": packFiles.first].compactMapValues { $0 }
                    let saved = stickers.orderedItemListsViews[1].items.lazy.compactMap { $0.contents.get(SavedStickerItem.self)?.file._parse() }.first
                    let recent = stickers.orderedItemListsViews[0].items.lazy.compactMap { $0.contents.get(RecentMediaItem.self)?.media._parse() }.first
                    let first = (stickers.entries.first?.item as? StickerPackItem)?.file._parse()
                    let stickerFiles = ["saved": saved, "recent": recent, "installed": first].compactMapValues { $0 }
                    let patterns: [Value] = wallpapers.compactMap { wallpaper in
                        guard case let .file(file) = wallpaper, file.isPattern else { return nil }
                        return .record(["key": .string("p\(file.file.fileId.id)-\(file.slug)"), "colorCount": .int(file.settings.colors.count)])
                    }
                    let names: [String?]
                    switch peer {
                    case let user as TelegramUser: names = [user.firstName, user.lastName]
                    case let group as TelegramGroup: names = [group.title]
                    case let channel as TelegramChannel: names = [channel.title]
                    case let community as TelegramCommunity: names = [community.title]
                    default: names = []
                    }
                    let nativeFiles = Array(emojiFiles.values) + Array(stickerFiles.values)
                    let hostObject = self.hooks.hostObject
                    let bindWallpapers = CatalogBinding { call in
                        (hostObject("avatar.wallpapers", call) as? ValuePromise<[TelegramWallpaper]>)?.set(wallpapers)
                    }
                    return .single(LoomAppDataUpdate(.record([
                        "ready": .bool(true),
                        "names": .list(names.map { $0.map(Value.string) ?? .null }),
                        "emojis": .record(emojiFiles.mapValues(fileRecord)),
                        "stickers": .record(stickerFiles.mapValues(fileRecord)),
                        "patterns": .list(patterns),
                    ]), native: LoomAppDataNatives(items: [nativeFiles, bindWallpapers])))
                })
            }
        case .inlineEmoji(let inputFileId):
            guard let id = Int64(inputFileId) else { return .single(.emptyUpdate) }
            return engine.stickers.resolveInlineStickers(fileIds: [id]) |> map { files in LoomAppDataUpdate(files[id].map { .string(String($0.fileId.id)) } ?? .null) }
        case .statusEmoji, .topicEmoji:
            let reference: StickerPackReference = read == .topicEmoji ? .iconTopicEmoji : .iconStatusEmoji
            return engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> mapToSignal { pack -> AppDataSignal in
                switch pack {
                case .fetching: return .complete()
                case .none: return .single(LoomAppDataUpdate(.list([])))
                case let .result(_, items, _): return .single(LoomAppDataUpdate(.list(items.map { .string(String($0.file._parse().fileId.id)) })))
                }
            }
        case .featuredStickers:
            return combineLatest(engine.loomReadSyncedFeaturedStickerPacks(), installedPackIds(Namespaces.ItemCollection.CloudStickerPacks)) |> map { [name = hooks.stickerName] featured, installed in
                var files: [TelegramMediaFile] = []
                let items = featured.map { item -> Value in
                    let info = item.info._parse()
                    var record = LoomAppDataRecords.stickerPack(info, topItem: item.topItems.first, stored: info.count, installed: installed.contains(info.id.id), name: name, files: &files)
                    if case var .record(fields) = record {
                        fields["unread"] = .bool(item.unread)
                        record = .record(fields)
                    }
                    return record
                }
                return LoomAppDataUpdate(.list(items), native: files)
            }
        case .peerList, .inviteLink: return invites(requestRead, records)
        case .limitUsage(let inputKind, let inputGroup): return limitUsage(inputKind, group: inputGroup.asInt ?? 0)
        case .messageFee(let inputId): return visiblePeer(inputId, messageFee)
        case .starsRevenue(let inputId): return visiblePeer(inputId, starsRevenue)
        case .affiliatePrograms(let inputId, let inputDemo): return visiblePeer(inputId) { affiliatePrograms($0, demo: inputDemo, records) }
        case .affiliateProgram(let inputId, let inputBotId):
            guard let id = peerId(inputId), let bot = peerId(inputBotId) else { return nil }
            return visible(id, affiliateProgram(id, bot: bot, records))
        case .starRefProgram(let inputId): return visiblePeer(Value.string(inputId), starRefProgram)
        case .affiliateTargets: return affiliateTargets(records)
        case .joinRequests(let inputId, let inputQuery): return visiblePeer(inputId) { joinRequests($0, query: (inputQuery ?? ""), records) }
        case .inviteLinkDetails(let inputId, let inputLink): return visiblePeer(inputId) { inviteLinkDetails($0, link: inputLink, records) }
        case .inviteLinks(let inputId, let inputAdminId): return visiblePeer(inputId) { inviteLinks($0, admin: Int64((inputAdminId ?? "")).map(PeerId.init), records) }
        case .businessHours, .businessLocation, .timezones, .businessIntro, .greetingSticker, .quickReplies, .businessLinks: return business(read)
        case .businessRecipients(let inputIds): return businessRecipients(inputIds, records)
        case .businessChatbot: return businessChatbot(records)
        case .businessMessage(let inputKind): return businessMessage(inputKind, records)
        case .searchBots(let inputQuery): return searchBots(inputQuery, records)
        case .archivedStickers(let kind):
            guard let namespace = Self.archivedNamespace(kind) else { return nil }
            let name = hooks.stickerName, infos = archivedInfos
            let archived = archivedRefresh.get() |> mapToSignal { [engine] _ in engine.stickers.archivedStickerPacks(namespace: namespace) }
            return combineLatest(archived, installedPackIds(Self.collectionNamespace(namespace))) |> map { packs, installed in
                infos.modify { current in
                    var current = current
                    for pack in packs { current[pack.info.id.id] = pack.info }
                    return current
                }
                var files: [TelegramMediaFile] = []
                let items = packs.map { pack in
                    LoomAppDataRecords.stickerPack(pack.info, topItem: pack.topItems.first, stored: pack.info.count, installed: installed.contains(pack.info.id.id), name: name, files: &files)
                }
                return LoomAppDataUpdate(.list(items), native: files)
            }
        default: return nil
        }
    }
    static func applyToExisting(timeout: Int32, present: (Int32, @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>) -> Void, setTimeouts: @escaping ([EnginePeer.Id], Int32) -> Void, applied: @escaping () -> Void) {
        present(timeout) { peerIds in
            setTimeouts(peerIds, timeout)
            DispatchQueue.main.async(execute: applied)
            return .complete()
        }
    }
    private func installedPackIds(_ namespace: ItemCollectionId.Namespace) -> Signal<Set<Int64>, NoError> {
        engine.data.subscribe(EngineItem.ItemCollections.InstalledPackIds(namespace: namespace)) |> map { Set($0.map(\.id)) } |> distinctUntilChanged
    }
    private static let suggestionModes: [String: EmojiStickerSuggestionMode] = ["all": .all, "installed": .installed, "none": .none]
    static func stickerNamespace(_ kind: Value) -> ItemCollectionId.Namespace? { archivedNamespace(kind.text).map(collectionNamespace) }
    static func collectionNamespace(_ namespace: ArchivedStickerPacksNamespace) -> ItemCollectionId.Namespace {
        switch namespace {
        case .stickers: return Namespaces.ItemCollection.CloudStickerPacks
        case .emoji: return Namespaces.ItemCollection.CloudEmojiPacks
        case .masks: return Namespaces.ItemCollection.CloudMaskPacks
        }
    }
    private static let archivedPacks: [String: ArchivedStickerPacksNamespace] = ["stickers": .stickers, "emoji": .emoji, "masks": .masks]
    static func archivedNamespace(_ kind: String) -> ArchivedStickerPacksNamespace? { archivedPacks[kind] }
    private func paidReactions(_ source: LoomAppDataAccountHooks.PaidReaction) -> AppDataSignal {
        typealias Leader = (id: PeerId?, amount: Int64, mine: Bool, anonymous: Bool)
        let me = engine.account.peerId, records = LoomAppDataRecords(accountPeerId: me, avatarName: hooks.avatarName)
        let messages = source.message.map { engine.data.subscribe(EngineItem.Messages.Message(id: $0.id)) } ?? .single(nil)
        return messages |> mapToSignal { [engine] current -> AppDataSignal in
            let message = current ?? source.message, target = message.flatMap { $0.peers[$0.id.peerId].map(EnginePeer.init) } ?? source.stream
            let leaders: [Leader]
            if let message { leaders = (message._asMessage().reactionsAttribute?.topPeers ?? []).map { ($0.peerId, Int64($0.count), $0.isMy, $0.isAnonymous) } } else {
                leaders = source.snapshot.map { ($0.peerId, $0.amount, $0.isMy, $0.isAnonymous) }
            }
            let ids = Set(leaders.compactMap(\.id)).union([me]), peers = EngineDataMap(ids.map(EngineItem.Peer.Peer.init(id:)))
            return engine.data.get(peers) |> deliverOnMainQueue |> map { results -> LoomAppDataUpdate in
                source.update(target?._asPeer())
                func peer(_ item: EnginePeer?) -> Value { item.map { records.namedPeer($0, id: $0.id.toInt64()) } ?? .null }
                let rows: [Value] = leaders.map { leader in
                    ["peer": peer(leader.id.flatMap { results[$0] ?? nil }), "amount": .integer(leader.amount),
                     "mine": .bool(leader.mine), "anonymous": .bool(leader.anonymous)]
                }
                return LoomAppDataUpdate(["ready": true, "target": peer(target), "own": peer(results[me] ?? nil), "leaders": .list(rows)],
                                         native: results.values.compactMap { $0?._asPeer() })
            }
        }
    }
    static func variant(_ trait: StarGift.UniqueGift.Attribute) -> Value {
        func rarity(_ value: StarGift.UniqueGift.Attribute.Rarity) -> Value {
            switch value {
            case let .permille(number): return .int(Int(number))
            case .uncommon: return "uncommon"
            case .rare: return "rare"
            case .epic: return "epic"
            case .legendary: return "legendary"
            }
        }
        switch trait {
        case let .model(name, file, tier, crafted):
            return ["kind": "model", "name": .string(name), "fileId": project(file.fileId.id), "rarity": rarity(tier), "crafted": .bool(crafted)]
        case let .pattern(name, file, tier): return ["kind": "pattern", "name": .string(name), "fileId": project(file.fileId.id), "rarity": rarity(tier)]
        case let .backdrop(name, _, center, edge, pattern, _, tier):
            return ["kind": "backdrop", "name": .string(name), "rarity": rarity(tier), "rgb": .int(Int(center & 0xffffff)),
                    "center": project(center), "edge": project(edge), "pattern": project(pattern)]
        case .originalInfo: return ["kind": "originalInfo"]
        }
    }
    private func auction(_ id: Int64) -> AppDataSignal {
        return (hooks.context?.giftAuctionsManager.auctionContext(for: .giftId(id)) ?? .single(nil)) |> mapToSignal { [hooks] auction -> AppDataSignal in
            guard let auction, case let .generic(gift) = auction.gift else { return .single(LoomAppDataUpdate(["ready": true, "hasGift": false])) }
            let artwork = hooks.stickerName(gift.file)
            return auction.state |> map { state in
                let linked: StarGift.Gift? = if case let .generic(value)? = state?.gift { value } else { nil }
                var record: [String: Value] = [
                    "ready": true, "hasGift": true, "title": .optionalString(gift.title), "artwork": .string(artwork), "slug": .string(gift.auctionSlug ?? ""),
                    "prefix": .string(hooks.context?.meUrlPrefix ?? "https://t.me/"), "timeDifference": .double(hooks.context?.timeDifference ?? 0), "auctionStart": .integer(gift.auctionStartDate ?? 0),
                    "availability": gift.availability.map { ["remains": .integer($0.remains), "total": .integer($0.total)] } ?? .null,
                    "colors": gift.background.map { [.integer($0.centerColor), .integer($0.edgeColor)] } ?? .null,
                    "footerGift": linked.map { .string(hooks.stickerName($0.file)) } ?? .null, "variantCount": .optionalInt(linked?.upgradeVariantsCount),
                    "dropSize": .optionalInt(gift.auctionGiftsPerRound), "acquiredCount": .integer(state?.myState.acquiredCount ?? 0),
                    "finished": false, "rounds": [], "totalRounds": 0, "currentRound": 0, "averagePrice": 0]
                switch state?.auctionState {
                case let .ongoing(_, start, end, _, _, _, _, remaining, current, total, rounds, _):
                    record.merge(["startDate": .integer(start), "endDate": .integer(end), "giftsLeft": .integer(remaining),
                                  "currentRound": .integer(current), "totalRounds": .integer(total)]) { $1 }
                    record["rounds"] = .list(rounds.map { round in
                        var item: [String: Value] = ["num": .integer(round.num), "duration": .integer(round.duration)]
                        if case let .extendable(_, _, top, window) = round { (item["extendTop"], item["extendWindow"]) = (.integer(top), .integer(window)) }
                        return .record(item)
                    })
                case let .finished(start, end, average, _, _, _):
                    record.merge(["finished": true, "startDate": .integer(start), "endDate": .integer(end), "averagePrice": .integer(average)]) { $1 }
                case nil: break
                }
                return LoomAppDataUpdate(.record(record), native: [gift.file, linked?.file].compactMap { $0 })
            }
        }
    }
    static func prices(_ items: [BotPaymentPrice]) -> Value { .list(items.map { ["label": .string($0.label), "amount": .integer($0.amount)] }) }
    static func shipping(_ option: BotPaymentShippingOption?) -> Value {
        option.map { ["title": .string($0.title), "prices": prices($0.prices)] } ?? .null
    }
    static func requested(_ fields: BotPaymentInvoiceFields) -> Value {
        ["address": .bool(fields.contains(.shippingAddress)), "name": .bool(fields.contains(.name)), "email": .bool(fields.contains(.email)), "phone": .bool(fields.contains(.phone))]
    }
    static func customer(_ info: BotPaymentRequestedInfo?, postal: Bool = false) -> LoomRecord {
        let address: Value = info?.shippingAddress.map { address in
            var result: LoomRecord = ["city": .string(address.city), "state": .string(address.state), "streetLine1": .string(address.streetLine1), "streetLine2": .string(address.streetLine2)]
            if postal {
                result["countryIso2"] = .string(address.countryIso2)
                result["postCode"] = .string(address.postCode)
            }
            return .record(result)
        } ?? .null
        return ["name": .optionalString(info?.name), "email": .optionalString(info?.email), "phone": .optionalString(info?.phone), "address": address]
    }
    private static func receipt(_ value: BotPaymentReceipt, bot: EnginePeer?) -> Value {
        ["botTitle": .string(bot.map { LoomTelegramReadHooks.current.peerDisplayTitle($0._asPeer()) } ?? ""),
         "currency": .string(value.invoice.currency), "prices": prices(value.invoice.prices), "tip": .optionalInt(value.tipAmount),
         "shipping": shipping(value.shippingOption), "credentialsTitle": .string(value.credentialsTitle),
         "requested": requested(value.invoice.requestedFields), "info": .record(customer(value.info))]
    }
    private func visible(_ id: PeerId, _ signal: AppDataSignal) -> AppDataSignal {
        guard id != engine.account.peerId else { return signal }
        return hooks.visibility |> map { $0.isVisible(id) } |> distinctUntilChanged |> mapToSignal { isVisible in isVisible ? signal : .single(.emptyUpdate) }
    }
    private func peer(_ id: PeerId, _ records: LoomAppDataRecords) -> AppDataSignal {
        engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.Presence(id: id)) |> map { peer, presence in
            guard let peer else { return .emptyUpdate }
            return LoomAppDataUpdate(records.peer(peer, presence: presence), native: [peer._asPeer()])
        }
    }
    private func communities() -> AppDataSignal {
        Signal { [engine, hooks] subscriber in
            let ids = combineLatest(engine.peers.updatedCommunitiesState(), hooks.visibility)
            |> map { state, visibility in (state.communityIds ?? []).filter(visibility.isVisible) } |> distinctUntilChanged |> deliverOnMainQueue
            let updates = ids |> mapToSignal { ids -> AppDataSignal in
                guard !ids.isEmpty else { return .single(LoomAppDataUpdate(["ids": [], "details": [:]])) }
                let unique = Set(ids)
                unique.forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
                return combineLatest( engine.data.subscribe(EngineDataMap(unique.map(EngineItem.Peer.Peer.init))),
                    engine.data.subscribe(EngineDataMap(unique.map(EngineItem.Peer.CachedData.init)))
                ) |> map { peers, cached in
                    var details = LoomRecord()
                    for id in unique {
                        guard case let .community(peer)? = peers[id] ?? nil else { continue }
                        let data = (cached[id] ?? nil) as? CachedCommunityData
                        details[String(id.toInt64())] = ["canManage": .bool(peer.hasPermission(.manageLinkedPeers)),
                            "linkedCount": data.map { .int($0.linkedPeers.count) } ?? .null]
                    }
                    return LoomAppDataUpdate(["ids": .list(ids.map { .peerKey($0) }), "details": .record(details)])
                }
            }
            let work = updates.start(next: subscriber.putNext), refresh = engine.peers.joinedCommunities().start()
            return ActionDisposable {
                work.dispose()
                refresh.dispose()
            }
        }
    }
    func scoped<T: AnyObject>(_ path: ReferenceWritableKeyPath<LoomAppDataAccountBackend, T?>, _ make: @escaping (LoomAppDataAccountBackend) -> T,
                               _ updates: @escaping (LoomAppDataAccountBackend, T) -> AppDataSignal) -> AppDataSignal {
        Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            let context = make(self)
            self[keyPath: path] = context
            let work = updates(self, context).start(next: subscriber.putNext)
            return ActionDisposable { [weak self] in
                work.dispose()
                Queue.mainQueue().justDispatch { if self?[keyPath: path] === context { self?[keyPath: path] = nil } }
            }
        }
    }
    private func communityRequests(_ id: PeerId) -> AppDataSignal {
        scoped(\.requestLists[id], { $0.engine.peers.communityPeerLinkRequestsContext(communityId: id) }) { backend, requests in
            let engine = backend.engine
            let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: id)), rows = combineLatest(requests.state, backend.hooks.visibility)
            |> map { state, visibility in (state, state.requests.filter { visibility.isVisible($0.peerId) }, visibility) }
            let counts = rows |> map { _, requests, _ in Set(requests.map(\.peerId)) }
            |> distinctUntilChanged |> deliverOnMainQueue |> mapToSignal { ids -> Signal<[PeerId: Int?], NoError> in
                guard !ids.isEmpty else { return .single([:]) }
                ids.forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
                return engine.data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.ParticipantCount.init)))
            }
            return combineLatest(peer, rows, counts) |> map { peer, rows, counts in
                let (state, requests, visibility) = rows
                let banned: Bool = if case let .community(community) = peer { community.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true } else { false }
                let peers = state.peers.filter { visibility.isVisible($0.key) }
                let values: [Value] = requests.map { request in
                    ["id": .peerKey(request.peerId), "peer": LoomAppDataRecords.name(peers[request.peerId]), "requester": LoomAppDataRecords.name(peers[request.requestedBy]),
                        "members": (counts[request.peerId] ?? nil).map(Value.int) ?? .null, "visible": .bool(request.isVisible)]
                }
                return LoomAppDataUpdate(["hasLoadedOnce": .bool(state.hasLoadedOnce), "banManageLinkedPeers": .bool(banned),
                    "hasMore": .bool(state.canLoadMore), "loading": .bool(state.isLoadingMore), "requests": .list(values),
                ], native: peers.values.map { $0._asPeer() })
            }
        }
    }
    private func peerList(_ peers: Signal<[EnginePeer], NoError>, limit: Int, _ records: LoomAppDataRecords) -> AppDataSignal {
        combineLatest(peers, hooks.visibility) |> map { peers, visibility in
            let shown = Array(peers.filter { visibility.isVisible($0.id) }.prefix(limit))
            return LoomAppDataUpdate(.list(shown.map { records.peer($0, presence: nil) }), native: shown.map { $0._asPeer() })
        }
    }
    private func blocked(_ context: BlockedPeersContext, limit: Int, _ records: LoomAppDataRecords) -> AppDataSignal {
        return Signal { [visibility = hooks.visibility] subscriber in
            var requested: Int?
            return (combineLatest(context.state, visibility) |> deliverOnMainQueue).start(next: { state, visibility in
                let peers = state.peers.compactMap(\.peer).filter { visibility.isVisible($0.id) }
                let shown = Array(peers.prefix(limit)), fetch = state.canLoadMore && !state.isLoadingMore && peers.count < limit && requested != state.peers.count
                subscriber.putNext(LoomAppDataUpdate(.record(["ids": .list(shown.map { .peerKey($0.id) }),
                    "peers": .list(shown.map { records.peer(EnginePeer($0), presence: nil) }), "loading": .bool(state.isLoadingMore || fetch),
                    "more": .bool(limit < LoomAppData.maxPeerList && (state.canLoadMore || peers.count > limit)),
                ]), native: shown))
                if fetch {
                    requested = state.peers.count
                    context.loadMore()
                }
            })
        }
    }
    private func chat(_ id: PeerId) -> AppDataSignal {
        let facts = engine.data.subscribe( EngineItem.Peer.NotificationSettings(id: id), EngineItem.Messages.ChatListGroup(id: id), EngineItem.Messages.ChatListIndex(id: id),
            EngineItem.Messages.PeerReadCounters(id: id), EngineItem.Peer.IsContact(id: id))
        let cached = engine.data.subscribe( EngineItem.Peer.IsBlocked(id: id), EngineItem.Peer.ParticipantCount(id: id), EngineItem.Peer.AboutText(id: id),
            EngineItem.Peer.PeerSettings(id: id))
        let rules = engine.data.subscribe( EngineItem.Peer.Peer(id: id), EngineItem.Peer.CachedData(id: id), EngineItem.Configuration.Limits())
        return combineLatest(facts, cached, rules) |> map { [accountPeerId = engine.account.peerId] facts, cached, rules in
            let (notifications, group, index, counters, contact) = facts, (blocked, members, about, settings) = cached
            var mutedUntil = 0
            if case let .muted(until) = notifications.muteState { mutedUntil = Int(until) }
            var pinned = false
            if case let .chatList(chatIndex)? = index { pinned = chatIndex.pinningIndex != nil }
            var isBlocked = false
            if case let .known(value) = blocked { isBlocked = value }
            var aboutText = ""
            if case let .known(value) = about { aboutText = value ?? "" }
            var archived = false
            if case .archive? = group { archived = true }
            var record = LoomAppDataRecords.chatRules(rules.0, cachedData: rules.1, limits: rules.2, accountPeerId: accountPeerId)
            record.merge([ "id": .peerKey(id), "mutedUntil": .int(mutedUntil), "archived": .bool(archived),
                "pinned": .bool(pinned), "unread": .integer(counters.count), "markedUnread": .bool(counters.markedUnread),
                "contact": .bool(contact), "blocked": .bool(isBlocked), "members": members.map(Value.int) ?? .null,
                "about": .string(aboutText), "needPhoneException": .bool(settings?.contains(.addExceptionWhenAddingContact) == true),
            ]) { _, new in new }
            return LoomAppDataUpdate(.record(LoomRecord(record)))
        }
    }
    private func unread(_ id: PeerId) -> AppDataSignal {
        let mention = MessageCounterKey(peerId: id, threadId: nil, kind: .mention), reaction = MessageCounterKey(peerId: id, threadId: nil, kind: .reaction)
        let vote = MessageCounterKey(peerId: id, threadId: nil, kind: .pollVote)
        return combineLatest(engine.data.subscribe(EngineItem.Messages.PeerReadCounters(id: id)),
                             engine.loomReadMessageCounterStats([mention, reaction, vote])) |> map { counters, stats in
            LoomAppDataUpdate(.record(["unread": .integer(counters.count), "markedUnread": .bool(counters.markedUnread), "muted": .bool(counters.isMuted),
                "mentions": .int(Int(stats[mention]?.count ?? 0)), "reactions": .int(Int(stats[reaction]?.count ?? 0)), "pollVotes": .int(Int(stats[vote]?.count ?? 0))]))
        }
    }
    private func history(_ id: PeerId, limit: Int, before: MessageIndex?, _ records: LoomAppDataRecords) -> AppDataSignal {
        engine.loomReadHistoryView(.peer(peerId: id, threadId: nil), anchor: before.map(MessageHistoryAnchorIndex.message) ?? .upperBound, count: limit + 2)
        |> map { view, _, _ in
            let messages = view.entries.reversed().lazy.map(\.message).filter { message in
                message.id.peerId == id && message.id.namespace == Namespaces.Message.Cloud && (before.map { message.index < $0 } ?? true)
            }
            let page = Array(messages.prefix(limit + 1)), items = page.prefix(limit), more = page.count > limit || view.earlierId != nil || view.holeEarlier
            let cursor = more ? items.last.flatMap(makeMessageCursor)?.string : nil
            return LoomAppDataUpdate(.record(["items": .list(items.map { records.message(EngineMessage($0)) }), "nextCursor": .optionalString(cursor)]))
        }
    }
    private func chats(folder: Int32, limit: Int, before: ChatListIndex?, paged: Bool, _ records: LoomAppDataRecords) -> AppDataSignal {
        hooks.visibility |> mapToSignal { [engine] visibility -> AppDataSignal in
            let group: PeerGroupId = folder == 1 ? Namespaces.PeerGroup.archive : .root, count = paged ? limit + 2 + min(visibility.hiddenPeerIds.count, 200) : limit
            func read(_ filter: ChatListFilterPredicate?) -> AppDataSignal {
                let predicate = visibleChatPredicate(filter, visibility: visibility)
                let views = before.map { engine.loomReadAroundChatList(groupId: group, filterPredicate: predicate, index: $0, count: count) }
                    ?? engine.loomReadTailChatList(groupId: group, filterPredicate: predicate, count: count)
                return views |> map { view, _ in
                    var items: [Value] = [], peers: [Peer] = [], last: ChatListIndex?, more = view.earlierIndex != nil
                    for entry in view.entries.reversed() {
                        guard case let .MessageEntry(data) = entry, let peer = data.renderedPeer.peer, visibility.isVisible(peer.id) else { continue }
                        if let before, data.index >= before { continue }
                        if items.count == limit { more = true; break }
                        items.append(records.chat(data, peer: EnginePeer(peer)))
                        peers.append(peer)
                        last = data.index
                    }
                    guard paged else { return LoomAppDataUpdate(.list(items), native: peers) }
                    let cursor = more ? last.map { LoomChatPosition.token($0, folder: folder) } : nil
                    return LoomAppDataUpdate(.record(["items": .list(items), "nextCursor": .optionalString(cursor)]), native: peers)
                }
            }
            if folder <= 1 { return read(nil) }
            let empty = LoomAppDataUpdate(paged ? .record(["items": .list([]), "nextCursor": .null]) : .list([]))
            return loomFolderRead(engine.peers.updatedChatListFilters(), folderId: folder, missing: empty) { read($0) }
        }
    }
    public func sponsoredHistory(_ peerId: PeerId) -> (
        messages: Signal<(Int32?, [Message]), NoError>, actions: LoomSponsoredActions
    ) {
        let source = engine.messages.adMessages(peerId: peerId)
        let actions = LoomSponsoredActions(viewed: source.markAsSeen, opened: { source.markAction(opaqueId: $0, media: $1, fullscreen: false) }, removed: source.remove)
        let messages = source.state |> map { ($0.interPostInterval, $0.messages) } |> deliverOnMainQueue
        return (Signal { [account = engine.account] subscriber in
            let preload = MetaDisposable()
            var current: PeerId?
            let subscription = messages.start(next: { interval, items in
                if interval == nil, current != items.first?.author?.id {
                    current = items.first?.author?.id
                    let active = DisposableSet()
                    preload.set(active)
                    if let current {
                        active.add(account.viewTracker.polledChannel(peerId: current).start())
                        active.add(account.addAdditionalPreloadHistoryPeerId(peerId: current))
                    }
                }
                subscriber.putNext((interval, items))
            }, completed: subscriber.putCompletion)
            return ActionDisposable {
                subscription.dispose()
                preload.dispose()
            }
        }, actions)
    }

    public func draftMessages() -> (
        load: (MessageId) -> Signal<Message?, NoError>,
        enqueue: (PeerId, EnqueueMessage) -> Signal<[MessageId?], NoError>,
        edit: (MessageId, String, [MessageAttribute], OutgoingScheduleInfoMessageAttribute?) -> Signal<RequestEditMessageResult, RequestEditMessageError>
    ) {
        let engine = self.engine
        return ({ id in
            engine.data.get(EngineItem.Messages.Message(id: id)) |> map { $0?._asMessage() } |> deliverOnMainQueue
        }, { peer, message in
            enqueueMessages(account: engine.account, peerId: peer, messages: [message])
        }, { id, text, attributes, schedule in
            let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first
            let rich = attributes.compactMap { $0 as? RichTextMessageAttribute }.first
            return engine.messages.requestEditMessage(messageId: id, text: text, media: .keep, entities: entities, richText: rich,
                inlineStickers: [:], scheduleInfoAttribute: schedule) |> deliverOnMainQueue
        })
    }

    private func setPinnedTopics(_ peer: PeerId, _ threads: [Int64]) -> Signal<Never, SetForumChannelTopicPinnedError> {
        engine.peers.setForumChannelPinnedTopics(id: peer, threadIds: threads)
    }

    public func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        let action = requestAction.operation
        if action.context == .giftDetails, let slot = giftDetails(call) {
            return detailAction(slot, requestAction, call)
        }
        if newsSettingsPerform(requestAction, call) || newsFeedPerform(requestAction, call) || aiAssistantPerform(requestAction, call) { return }
        switch action.handler {
        case .performChatTheme: return performChatTheme(requestAction, call)
        case .resaleAction: return resaleAction(requestAction, call)
        case .ledgerAction: return ledgerAction(requestAction, call)
        case .performTranslate: return performTranslate(requestAction, call)
        case .performLocationPicker: return performLocationPicker(requestAction, call)
        case .performShare: return performShare(requestAction, call)
        case .dataStorageAction: return dataStorageAction(requestAction)
        case .monetizationAction: return monetizationAction(requestAction, call)
        case .storageCacheSettingAction: return storageCacheSettingAction(requestAction)
        case .performStorageUsageAction: return performStorageUsageAction(requestAction, call)
        case .performBusiness: return performBusiness(requestAction, call)
        case .performAudioPlaylistAction: return performAudioPlaylistAction(requestAction, call)
        case .performChannelAdminAction: return performChannelAdminAction(requestAction, call)
        case .performFoldersAction: return performFoldersAction(requestAction, call)
        case .performWallpapersAction: return performWallpapersAction(requestAction, call)
        case .performGiveawayAction: return performGiveawayAction(requestAction, call)
        case .direct: break
        }
        switch requestAction.fields {
        case .prepareDraft, .commitDraft:
            guard let draft = hooks.hostObject("messages.draft", call) as? any LoomDraftSession else { return }
            if case let .prepareDraft(event) = requestAction.fields {
                let (id, kind) = draft.prepareDraft()
                call.send(event, [.int(id), .string(kind)])
            } else if case let .commitDraft(id, mode) = requestAction.fields {
                draft.commitSend(snapshotId: id, mode: mode)
            }
        case .consumeMedia, .playMedia, .stopMedia, .releaseMedia, .dissolveMedia:
            if case let .playMedia(session?, key?) = requestAction.fields {
                transfers[session]?.activate(key, play: true)
                return
            }
            guard let player = hooks.hostObject("playback.media", call) as? any LoomMediaPlayback else { return }
            switch requestAction.fields {
            case .consumeMedia:
                guard player.allowsConsumption, let message = hooks.hostObject("media.message", call) as? Message else { return }
                _ = engine.messages.markMessageContentAsConsumedInteractively(messageId: message.id).startStandalone()
            case .playMedia:
                let file = hooks.hostObject("media.file", call) as? TelegramMediaFile
                player.play { [weak self, weak player] receive in
                    guard let self, let file, player?.allowsConsumption == true else { return {} }
                    let stream = self.engine.resources.data(resource: EngineMediaResource(file.resource))
                    let subscription = stream.startStrict(next: { data in
                        let path = data.isComplete ? data.storagePath : (file.resource as? LocalFileReferenceMediaResource)?.localFilePath
                        receive(path.map { URL(fileURLWithPath: $0) })
                    })
                    return { subscription.dispose() }
                }
            case .stopMedia: player.stop()
            case .releaseMedia: player.releasePlayback()
            case .dissolveMedia(let element, let excluding): player.dissolve(call.origin, element: element, excluding: excluding)
            default: break
            }
        case .moderate(let selection):
            guard let input = hooks.moderation(call) else { return call.send("applied", ["cancelled"]) }
            call.send("applied", [moderate(input, selection)])
        case .finishFeeException(let inputToken, let inputConfirmed, let inputRefund):
            guard let origin = call.origin, let pending = feeExceptions.object(forKey: origin), pending.token == inputToken, let revenue = pending.revenue else { return }
            feeExceptions.removeObject(forKey: origin)
            guard inputConfirmed else { return }
            _ = engine.peers.addNoPaidMessagesException(scopePeerId: pending.scope, peerId: pending.peer, refundCharged: revenue > 0 && inputRefund).startStandalone()
        case .collapseCommunity(let inputCollapsed):
            guard let dialogs = hooks.communityDialogs(call) else { return }
            _ = engine.peers.toggleCommunityCollapsedInDialogs(communityId: dialogs.id, collapsed: inputCollapsed).startStandalone()
        case .changeCommunityLink(let inputPeerId, let inputVisible):
            guard hooks.context?.isFrozen == false, let dialogs = hooks.communityDialogs(call), dialogs.admin(), let id = peerId(inputPeerId), dialogs.peer(id) != nil else { return }
            let update = engine.peers.toggleCommunityPeerLink(communityId: dialogs.id, peerId: id, action: (inputVisible.map(Value.bool) ?? .null).isNull ? .unlink : .link(visible: (inputVisible ?? false)))
            _ = (update |> deliverOnMainQueue).startStandalone(error: { _ in call.send("communityViewFailed", []) })
        case .rememberCommunityPeer(let inputId, let inputWindow):
            guard let dialogs = hooks.communityDialogs(call), let id = peerId(inputId), dialogs.peer(id) != nil else { return }
            _ = engine.peers.addRecentlySearchedPeer(peerId: id).startStandalone()
            _ = dialogs.remember(id, inputWindow ?? false).startStandalone()
        case .selectShipping, .savePaymentMethod, .preparePayment, .submitPayment:
            guard let host = hooks.hostObject("paymentSheet", call) as? any LoomPaymentHost, let order = orders[ObjectIdentifier(host)] else {
                if action == .preparePayment { call.send("prepared", ["unavailable"]) }
                if action == .submitPayment { call.send("payment", ["retry"]) }
                return
            }
            switch requestAction.fields {
            case .selectShipping(let index): order.selectShipping(index)
            case .savePaymentMethod(let version): order.save(version)
            case .preparePayment: order.prepare(call)
            case .submitPayment(let tip, let accept): order.submit(tip, accept, call)
            default: break
            }
        case .searchRecipients, .walletPeer, .walletRecipient, .walletReceive, .moveToGifts:
            if #available(macOS 10.15, *), case let .walletReceive(anchor) = requestAction.fields, let slot = transferDraft(call) { return slot.deposit(anchor: anchor, call: call) }
            if #available(macOS 10.15, *), action == .walletReceive, let slot = dashboard(call) { return slot.receiveFunds(call) }
            if #available(macOS 10.15, *), case let .walletReceive(address) = requestAction.fields, let slot = collectibleSlot(call) {
                return slot.openTopUp(walletAddress: address ?? "")
            }
            if #available(macOS 10.15, *), let target = hooks.hostObject("walletDestination", call) {
                (destinations[ObjectIdentifier(target)] as? WalletLookup)?.perform(requestAction, call)
            }
        case .selectCollection, .createCollection, .renameCollection, .deleteCollection, .editGiftCollection, .toggleMembership, .receivedGift, .togglePin, .toggleWear, .reorderCollections, .setNotifications:
            if let origin = call.origin { albums[ObjectIdentifier(origin)]?.perform(requestAction, call) }
        case .receiptLink, .paidMedia, .convert, .toggleSaved, .affiliateProgram, .presentTransfer, .messageFee, .deleteReceived:
            if action == .affiliateProgram, let host = ledgerHost(call) { return host.openAffiliate() }
            if let origin = call.origin, let album = albums[ObjectIdentifier(origin)], action == .toggleSaved || action == .presentTransfer {
                return album.perform(requestAction, call)
            }
            receiptAction(requestAction, call)
        case .craftCollectible(let address):
            if #available(macOS 10.15, *) { collectibleSlot(call)?.craftCollectible(address, call) }
        case .selectCollectible, .collectiblesNext, .transferCollectible, .ownListing, .giftTrait, .giftValue, .displayOnProfile, .placeCollectible, .cardCollection:
            if #available(macOS 10.15, *) { collectibleAction(requestAction, call) }
        case .showPhrase, .enterPhrase, .enableBackup, .disableBackup, .deleteWallet, .walletAnswer, .openPrevious:
            if #available(macOS 10.15, *), action == .enterPhrase, let slot = dashboard(call) { return slot.restoreSend(call) }
            if #available(macOS 10.15, *) { keyAction(requestAction, call) }
        case .wordCount, .editWord, .applySuggestion, .pasteWords, .submitWords, .wordSuggestions, .clearWords, .pasteIntoWord, .wordClipboard, .cancelWords:
            protectedWords(call)?.perform(requestAction, call)
        case .walletSend, .hideCollectibles, .staking, .walletTransaction, .walletNext, .showWalletCard, .refreshWalletMedia, .endTransfer, .accountProtection, .walletNotice, .walletFunds, .setFiatCurrency, .openPasscode, .walletSettings, .tonEarnings:
            if #available(macOS 10.15, *), let slot = dashboard(call) { dashboardAction(slot, requestAction, call) }
        case .setTransferAmount, .submitTransfer, .transferComment, .transferDetails, .transferPeer, .cancelTransfer, .dismissTransfer, .prepareTransfer, .launchTransfer, .refractDiamond:
            if #available(macOS 10.15, *), let slot = transferDraft(call) { transferAction(slot, requestAction) }
        case .checkFirstTransfer, .confirmTransfer, .openWallet, .setTransferComment, .toggleEncryption, .decryptComment, .returnTransfer, .sendToCounterparty, .gramInfo:
            if #available(macOS 10.15, *), let review = transferReview(call) { reviewAction(review, requestAction, call) }
        case .trackGiftMode, .dismissGift, .acceptGiftDetail, .craftGift, .giftSender, .giftPeer, .dropOriginal, .giftSale, .editGiftSale, .giftOffer, .giftTheme:
            if let slot = giftDetails(call) { detailAction(slot, requestAction, call) }
        case .giftAuthor, .giftAuctionBid: presentGift(requestAction, call)
        case .prepareOnramp, .openOnramp:
            guard let slot = hooks.hostObject("onramp", call) as? LoomOnramp else { return call.send("buyResult", ["failed"]) }
            if action == .openOnramp { slot.open() } else { prepareOnramp(slot, call) }
        case .approveWalletRequest, .rejectWalletRequest:
            guard #available(macOS 10.15, *), let approval = hooks.hostObject("walletApproval", call) as? any LoomWalletApproval else { return }
            if action == .rejectWalletRequest { approval.reject() }
            else if case let .approveWalletRequest(notices) = requestAction.fields { approval.approve(notices) }
        case .disconnectWallet(let inputId):
            guard #available(macOS 10.15, *), let wallet = hooks.context?.walletContext, let icons = hooks.walletIcons(call) else {
                return call.send("disconnected", [false])
            }
            disconnect(wallet, id: Optional((inputId.map(Value.string) ?? .null)).flatMap { Int64($0.text) }, operation: icons.operation, call: call)
        case .refreshStaking:
            if #available(macOS 10.15, *) { hooks.context?.walletContext?.staking.refresh() }
        case .submitStake(let inputWithdraw, let inputAmount, let inputAll):
            guard #available(macOS 10.15, *), let wallet = hooks.context?.walletContext, let signing = hooks.signing(call), let amount = Value.double(inputAmount).asInt else {
                return call.send("stakingResult", ["cancelled", .null])
            }
            submitStake(wallet, signing, call, withdraw: inputWithdraw, amount: Int64(amount), all: inputAll)
        case .createWallet:
            guard let create = hooks.createWallet(call) else { return call.send("createFailed", [.null]) }
            create { ok, reason in call.send(ok ? "walletCreated" : "createFailed", ok ? [] : [reason]) }
        case .resetWalletTooltip:
            _ = (hooks.resetWalletTooltip() |> deliverOnMainQueue).startStandalone(next: { call.send("walletTooltipReset", []) })
        case .prepareDeposit:
            guard let request = hooks.deposit(call) else { return call.send("moved", [false, .null]) }
            let transfer = engine.payments.depositStarGift(peerId: engine.account.peerId, slug: request.slug, hideSender: false)
            |> mapToSignal { payload in request.prepare(payload) |> castError(DepositStarGiftError.self) }
            request.pending.set((transfer |> deliverOnMainQueue).start(next: { ok, failure in
                call.send("moved", [.bool(ok), failure])
            }, error: { _ in call.send("moved", [false, ["kind": "deposit"]]) }))
        case .payStars:
            guard let invoice = hooks.starInvoice(call) else { return }
            invoice.pay(call) { [engine] id in engine.payments.sendStarsPaymentForm(formId: id, source: invoice.source) }
        case .craft(let inputIds): if let source = hooks.crafting(call) { craft(source, (inputIds).map(\.text), call) }
        case .transferGift(let inputId):
            guard let origin = call.origin, let assets = hooks.giftCatalog(call) else { return }
            assets.transfer(giftCatalogs[ObjectIdentifier(origin)]?.transfer(inputId, from: engine.account.peerId, to: assets.recipient) ?? .fail(.generic))
        case .reactionPrivacy(let key), .sendPaidReaction(_, let key, _):
            guard let target = hooks.paidReaction(call) else { return }
            let identity = key.map(Value.string) ?? .null
            let privacy: TelegramPaidReactionPrivacy = peerId(identity).map { $0 == engine.account.peerId ? .default : .peer($0) } ?? .anonymous
            if case .sendPaidReaction(let amount, _, let origin) = requestAction.fields { target.send(amount, privacy, origin, call) } else if let message = target.message {
                _ = engine.messages.updateStarsReactionPrivacy(id: message.id, privacy: privacy).startStandalone()
            }
        case .refreshSelection: hooks.refreshSelection()
        case .controlDownload(let inputId, let inputCommand): hooks.downloads(call)?.perform(inputCommand, inputId)
        case .deleteDownload(let inputId): hooks.downloads(call)?.perform("delete", inputId)
        case .clearDownloads: hooks.downloads(call)?.perform("clear", "")
        case .reorderFolders(let from, let to):
            _ = engine.peers.updateChatListFiltersInteractively { filters in
                guard filters.indices.contains(from), filters.indices.contains(to) else { return filters }
                var result = filters
                result.insert(result.remove(at: from), at: to)
                return result
            }.startStandalone()
        case .dismissUpdates(let inputFolderId):
            guard let id = inputFolderId.flatMap(Int32.init(exactly:)) ?? hooks.sharedFolder(call)?.updates?.folderId else { return }
            _ = engine.peers.hideChatFolderUpdates(folderId: id).startStandalone()
        case .leaveFolder(let inputIds):
            guard let folder = hooks.sharedFolder(call), let id = folder.filter?.id, folder.updates == nil, !folder.managesLinks else { return }
            let selected = Set((inputIds).compactMap(peerId))
            _ = engine.peers.leaveChatFolder(folderId: id, removePeerIds: folder.peers.filter(selected.contains)).startStandalone()
        case .loadInventory, .sortInventory, .filterInventory:
            guard let origin = call.origin, let inventory = albums[ObjectIdentifier(origin)]?.active ?? inventories[ObjectIdentifier(origin)] else { return }
            if action == .loadInventory { inventory.loadMore() }
            if case let .sortInventory(sorting) = requestAction.fields { inventory.updateSorting(sorting == "value" ? .value : .date) }
            if case let .filterInventory(filters) = requestAction.fields {
                inventory.updateFilter(Self.filters.reduce(into: []) { if filters[$1.key] == true { $0.insert($1.value) } })
            }
        case .unhideSaved(let inputId), .deleteSaved(let inputId):
            guard hooks.context?.isFrozen == false, let id = peerId(inputId) else { return }
            if action == .deleteSaved { _ = engine.peers.removeForumChannelThread(id: engine.account.peerId, threadId: id.toInt64()).startStandalone() }
            hooks.savedChatChanged(action, id)
        case .reorderSaved(let values):
            guard hooks.context?.isFrozen == false else { return }
            let order = values.compactMap { Int64($0.text) }, ids = Set(order)
            guard ids.count == values.count else { return }
            let accountId = engine.account.peerId, signal = engine.peers.getForumChannelPinnedTopics(id: accountId) |> castError(SetForumChannelTopicPinnedError.self)
                |> mapToSignal { [engine] current -> Signal<Never, SetForumChannelTopicPinnedError> in
                    guard ids.isSubset(of: Set(current)) else { return .complete() }
                    var available = order.makeIterator()
                    let merged = current.map { ids.contains($0) ? available.next() ?? $0 : $0 }
                    return engine.peers.setForumChannelPinnedTopics(id: accountId, threadIds: merged)
                }
            savedOrder.set(signal.start())
        case .cancelStarsSubscription(let inputId, let inputCancelled): hooks.context?.starsSubscriptionsContext.updateSubscription(id: inputId, cancel: inputCancelled)
        case .fulfilStarsSubscription(let inputId): _ = engine.payments.fulfillStarsSubscription(peerId: engine.account.peerId, subscriptionId: inputId).startStandalone()
        case .dismissNotice(let inputNotice):
            let suggestions: [String: ServerProvidedSuggestion] = ["premiumGrace": .gracePremium, "setupBirthday": .setupBirthday, "todayBirthdays": .todayBirthdays]
            if let suggestion = suggestions[inputNotice] {
                _ = engine.notices.dismissServerProvidedSuggestion(suggestion: suggestion.id).startStandalone()
            } else if Value.string(inputNotice) == "systemDeprecated", let manager = hooks.accountManager {
                let until = Int32(clamping: Int(Date().timeIntervalSince1970) + 31 * 86400)
                _ = updateInAppNotificationSettingsInteractively(accountManager: manager) { $0.withUpdatedDeprecatedNotice(until) }.startStandalone()
            }
        case .reviewSession(let inputId, let inputAccept):
            guard let id = Int64(inputId), id != 0 else { return }
            _ = (engine.loomPendingLogin() |> take(1) |> deliverOnMainQueue).startStandalone(next: { [engine] pending in
                guard pending == id else { return }
                if inputAccept { _ = engine.privacy.confirmNewSessionReview(id: id).startStandalone() }
                else { _ = engine.privacy.terminateAnotherSession(id: id).startStandalone() }
            })
        case .openURL(let inputUrl): hooks.openURL(inputUrl, call)
        case .share(let inputUrl): hooks.share(inputUrl, call)
        case .developerSet(let key, let on):
            guard let host = hooks.host("developer.settings", call) else { return }
            if key == "network" || key == "downloads" {
                _ = updateNetworkSettingsInteractively(postbox: engine.account.postbox, network: engine.account.network) { value in
                    var value = value
                    if key == "network" { value.useNetworkFramework = on } else { value.useExperimentalDownload = on }
                    return value
                }.startStandalone()
            }
            host.perform(requestAction, call: call)
        case _ where action.hostKey != nil:
            hooks.host(action.hostKey!, call)?.perform(requestAction, call: call)
        case .checkNewPasscode(let inputEvent, let inputWalletResetConfirmed): hooks.passcodeForm(call)?.checkNew(inputEvent, inputWalletResetConfirmed, call)
        case .verifyCurrentPasscode(let inputEvent): hooks.passcodeForm(call)?.verifyCurrent(inputEvent, call)
        case .applyPasscode(let inputEvent, let inputWalletResetConfirmed): hooks.passcodeForm(call)?.apply(inputEvent, inputWalletResetConfirmed, call)
        case .loadCommonGroups(let inputPeerId): if let id = peerId(inputPeerId) { commonGroups[id]?.loadMore() }
        case .createDiscussionGroup(let event, let inputTitle):
            hooks.createSupergroup(inputTitle, call) { call.send(event, [.peerKey($0)]) }
        case .moreChannelMembers(let inputId):
            if let id = peerId(inputId) { hooks.moreChannelMembers(id, call) }
        case .setMembersHidden(let inputId, let inputHidden):
            if let id = peerId(inputId) {
                whenVisible(id) { [engine] in _ = engine.peers.updateChannelMembersHidden(peerId: id, value: inputHidden).startStandalone() }
            }
        case .updateChecklist(let inputPeerId, let id, let inputAppend, let inputDraft):
            guard let peerId = peerId(inputPeerId), case let .record(draft) = inputDraft else { return }
            whenVisible(peerId) { [weak self] in
                guard let self else { return }
                let namespace: Int32 = switch draft["collection"]?.text {
                case "scheduled": Namespaces.Message.ScheduledCloud
                case "quickReply": Namespaces.Message.QuickReplyCloud
                default: Namespaces.Message.Cloud
                }
                self.updateChecklist(MessageId(peerId: peerId, namespace: namespace, id: Int32(id)), append: inputAppend, draft: draft)
            }
        case .uploadPollMedia(let inputSession, _), .removePollMedia(let inputSession, _), .rewritePoll(let inputSession, _, _), .sendPoll(let inputSession, _, _), .addPollOption(let inputSession, _), .cancelPollRewrite(let inputSession):
            pollComposers[inputSession]?.perform(requestAction, call)
        case .loadPollVoters(let inputPeerId, let id, let inputOption), .copyPollText(let inputPeerId, let id, let inputOption):
            guard let peerId = peerId(inputPeerId), let pages = voterPages[cloudMessage(peerId, id)] else { return }
            if action == .loadPollVoters { pages.load(inputOption) } else { pages.copy(inputOption, using: hooks.copyPollText) }
        case .loadPollTimeline(let inputPeerId, let id): if let peerId = peerId(inputPeerId) { pollStats[cloudMessage(peerId, id)]?.loadVotesGraph() }
        case .loadPostForwards(let inputId): postForwards[inputId]?.loadMore()
        case .newConference: newConference()
        case .deleteRecentCalls(let inputMessageIds, let inputForEveryone):
            guard let history = callHistory else { return }
            let ids = inputMessageIds.compactMap { history.messages[$0] }
            guard ids.count == inputMessageIds.count else { return }
            _ = engine.messages.deleteMessagesInteractively(messageIds: ids, type: inputForEveryone ? .forEveryone : .forLocalPeer).startStandalone()
        case .authorizeLink(let inputSource, let inputRequest): linkAuthorizations[inputSource]?.start(inputRequest)
        case .shareGameScore(let inputSource): gameSources[inputSource]?.shareScore()
        case .setMainTab(let inputSession, let inputTab):
            let tabs: [String: TelegramProfileTab] = ["media": .media, "files": .files, "links": .links, "music": .music, "voice": .voice, "gifs": .gifs, "posts": .posts, "gifts": .gifts]
            guard let peer = profileMedia[inputSession]?.peer, let tab = tabs[inputTab] else { return }
            _ = engine.peers.setMainProfileTab(peerId: peer, tab: tab).startStandalone()
        case .roomLeave(let inputSession, _), .roomToggleSpeaker(let inputSession), .roomStartVoiceChat(let inputSession), .roomToggleReminder(let inputSession, _), .roomStopRecording(let inputSession), .roomInvitePeer(let inputSession, _), .roomSendMessage(let inputSession, _, _), .roomLoadMore(let inputSession), .roomRaiseHand(let inputSession, _), .roomSendStripReaction(let inputSession, _, _), .roomMutePeer(let inputSession, _, _), .roomSetVolume(let inputSession, _, _, _), .roomRemoveFromCall(let inputSession, _), .roomDiscardInvite(let inputSession, _):
            if let room = rooms[inputSession] { requestAction.performRoom(room.perform) }
        case .viewerMessage(let inputSession, let key), .viewerPeer(let inputSession, let key), .viewerLink(let inputSession, let key), .viewerDelete(let inputSession, let key), .viewerPin(let inputSession, let key), .viewerReact(let inputSession, let key), .viewerStealth(let inputSession, let key), .viewerArchive(let inputSession, let key), .viewerOpenPost(let inputSession, let key):
            openStories[inputSession]?.requests.start(action, key)
        case .webBiometry(let inputSession, let key), .webSetBiometry(let inputSession, let key), .webActiveAttachment(let inputSession, let key), .webRequestedButton(let inputSession, let key), .webReadStorage(let inputSession, let key), .webWriteStorage(let inputSession, let key), .webClearStorage(let inputSession, let key), .webCanSend(let inputSession, let key), .webAllowSend(let inputSession, let key), .webBlocked(let inputSession, let key), .webShareContact(let inputSession, let key), .webCustomMethod(let inputSession, let key), .webSendData(let inputSession, let key), .webEnableSensitive(let inputSession, let key):
            webPages[inputSession]?.requests.start(action, key)
        case .launchWebApp(let inputRequest): pendingWebApps.removeValue(forKey: inputRequest)?()
        case .setSponsoredEnabled(let inputEnabled): _ = engine.accountData.updateAdMessagesEnabled(enabled: inputEnabled).startStandalone()
        case .pageSharedMedia(let key, let provider): sharedMediaSources[key]?.page(provider)
        case .fetchSharedMedia(let key, let item):
            if let source = transfers[key] { source.activate(item, play: false, cancel: false) }
            else { sharedMediaSources[key]?.fetch?(item) }
        case .cancelSharedMedia(let key, let item, let delete):
            if let source = transfers[key] { source.activate(item, play: false, cancel: true) }
            else { sharedMediaSources[key]?.cancel?(item, delete) }
        case .enableSensitiveMedia(let key):
            if sharedMediaSources[key]?.save != nil { engine.enableSensitiveMedia() }
        case .loadAudio(let inputSource, let inputSearching, let section): audioSources[inputSource]?.loadMore(searching: inputSearching, section: section)
        case .loadMoreMembers(let inputSession): memberLists[inputSession]?.loadMore()
        case .refreshMemberStories(let inputSession, let inputPeerIds): memberLists[inputSession]?.refresh((inputPeerIds).compactMap(peerId))
        case .removeMember(let inputSession, let inputPeerId, let inputFailed): if let id = peerId(inputPeerId) { memberLists[inputSession]?.remove(id, { call.send(inputFailed, []) }) }
        case .mediaSetPinned(let inputSession, _, _, _), .mediaArchiveSelected(let inputSession, _), .mediaPrepareDeleteStories(let inputSession, _, _), .mediaDeleteStories(let inputSession, _, _), .mediaPrepareDelete(let inputSession, _, _), .mediaDeleteAlbum(let inputSession, _, _), .mediaReorderAlbums(let inputSession, _, _), .mediaLoadMore(let inputSession), .mediaStoryAction(let inputSession, _, _):
            storyMediaSources[inputSession]?.perform(requestAction, call)
        case .savePostPreferences(let inputSession, _), .checkStorySender(let inputSession, _, _), .postStory(let inputSession, _, _, _, _, _, _), .cancelStoryPost(let inputSession): storyPosts[inputSession]?.perform(requestAction, call)
        case .loadViewers(let inputSource): viewerSources[inputSource]?.loadMore()
        case .updateViewer(let inputSource, let inputPeerId, let inputAction, let inputEvent): if let id = peerId(inputPeerId) { viewerSources[inputSource]?.update(id, action: inputAction, event: inputEvent, call: call) }
        case .loadStorySearch(let inputSource): storySearches[inputSource]?.list.loadMore(completion: nil)
        case .loadAlbumStories(let inputSource): storyAlbums[inputSource]?.loadMore()
        case .retryAlbumStories(let inputSource): storyAlbums[inputSource]?.retry()
        case .submitAlbumStories(let inputSource, let inputEvent, let inputAdd, let inputRemove):
            guard let source = storyAlbums[inputSource] else { return }
            let done = source.submit(inputAdd, inputRemove)
            call.send(inputEvent, [.string(done ? "done" : "wait")])
        case .setArticleSerif(let serif):
            _ = updateInstantViewAppearanceSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedFontSerif(serif) }.startStandalone()
        case .setGroupTitle(let session, _, _), .joinGroupAs(let session, _), .setGroupComments(let session, _), .recordGroup(let session, _, _, _), .muteNewMembers(let session, _), .setInputMode(let session, _), .setNoiseSuppression(let session, _), .setGroupCaptions(let session, _), .resetGroupLink(let session):
            guard let active = activeCalls[session] else { return }
            switch requestAction.fields {
            case .setGroupTitle(_, let title, let force): active.edit(.title(title, force))
            case .joinGroupAs(_, let key): if let id = peerId(.string(key)) { active.edit(.identity(id)) }
            case .setGroupComments(_, let on): active.edit(.comments(on))
            case .recordGroup(_, let on, let title, let portrait): active.edit(.record(on, title, portrait))
            case .muteNewMembers(_, let muted): active.edit(.mute(muted))
            case .setInputMode(_, let mode): active.edit(.input(mode))
            case .setNoiseSuppression(_, let on): active.edit(.noise(on))
            case .setGroupCaptions(_, let on): active.edit(.captions(on))
            case .resetGroupLink: active.edit(.resetLink)
            default: break
            }
        case .rateCall: rateCall(requestAction)
        case .renameDevice(let inputName): hooks.renameDevice(inputName, call)
        case .dismissPremiumPerk(let inputId): FastSettings.dismissPremiumPerk(inputId)
        case .logPremiumAccept: engine.accountData.addAppLogEvent(type: "promo_screen_accept")
        case .setStorageExceptionTimeout, .removeStorageExceptions, .addStorageExceptions: storageAction(requestAction)
        case .deleteStyle: deleteStyle(requestAction, call)
        case .loginWidgetChooseAccount, .loginWidgetDecline: performLoginWidget(requestAction, call)
        case .addProxy(let inputServer):
            guard let accountManager = hooks.accountManager, let server = Self.proxyServer(Value.record(inputServer)) else { return }
            Self.connectProxy(server, accountManager: accountManager)
        case .twoStepConfiguration, .twoStepCheck, .twoStepConfirmEmail, .twoStepDisable, .twoStepAbort, .twoStepRecoveryCode, .twoStepRecover,
             .twoStepReset, .twoStepDeclineReset, .twoStepForgetNew, .twoStepHoldPassword, .twoStepMatchPassword, .twoStepSetPassword, .twoStepSetEmail:
            hooks.passwordFlow(call)?.perform(requestAction, call, engine, hooks.secretText)
        case .selectPrivacyMode(let inputMode): hooks.privacyRule?.select(call, inputMode)
        case .privacyExceptions(let inputList, let inputTitle): hooks.privacyRule?.exceptions(call, inputList, inputTitle)
        case .savePrivacyRule(let inputSelection): hooks.privacyRule?.save(call, inputSelection)
        case .openPrivacy(let inputKind): hooks.privacy?.open(call, inputKind)
        case .refreshTwoStep: hooks.privacy?.refresh(call)
        case .setAccountTimeout(let inputSeconds): hooks.privacy?.timeout(call, engine.privacy.updateAccountRemovalTimeout(timeout: Int32(inputSeconds)))
        case .setSensitiveContent(let inputOn): engine.setSensitiveContent(inputOn)
        case .setSecretPreview(let inputOn): FastSettings.setSecretChatWebPreviewAvailable(for: engine.account.id.int64, value: inputOn)
        case .setSuggestions(let enabled):
            _ = (engine.peers.updateRecentPeersEnabled(enabled: enabled) |> then(enabled ? (engine.peers.managedUpdatedRecentPeers() |> take(1)) : Signal<Void, NoError>.complete())).start()
        case .openProfileColors: hooks.profile?.perform(call, .colors)
        case .openBirthdayPrivacy: hooks.profile?.perform(call, .birthdayPrivacy)
        case .pickBirthday: hooks.profile?.perform(call, .pickBirthday)
        case .profileLimit(let inputKind, let inputLength): hooks.profile?.perform(call, .limit(about: inputKind == "about", length: inputLength))
        case .pickAvatar(let inputKind, let inputVideoTitle): hooks.profile?.perform(call, .pickAvatar(inputKind, (inputVideoTitle ?? "")))
        case .cancelAvatar: hooks.profile?.perform(call, .cancelAvatar)
        case .setAvatarActive(let inputActive): hooks.profile?.perform(call, .active(inputActive))
        case .disposeAvatar: hooks.profile?.perform(call, .dispose)
        case .toggleDark(let inputDisableAutoNight): hooks.themeCommand(call, .dark(confirmed: inputDisableAutoNight))
        case .themeBubbles, .themeFontSize, .themeFontFamily, .themeMonochrome:
            guard let manager = hooks.accountManager else { return }
            _ = updateThemeInteractivetly(accountManager: manager) { current in
                switch requestAction.fields {
                case .themeBubbles(let on): return current.withUpdatedBubbled(on)
                case .themeFontSize(let size): return current.withUpdatedFontSize(CGFloat(size))
                case .themeMonochrome(let on): return current.withUpdatedContentFilter(on ? .monochrome : .none)
                case .themeFontFamily(let family): return current.withUpdatedFontFamily(.init(rawValue: family) ?? current.fontFamily)
                default: return current
                }
            }.startStandalone()
        case .removeTheme(let inputId): hooks.themeCommand(call, .remove(inputId))
        case .dockIcon(let inputId): hooks.themeCommand(call, .dockIcon(inputId))
        case .resetTheme: hooks.themeCommand(call, .reset)
        case .applyThemePreview(let inputBubbled): hooks.applyTheme(call, inputBubbled)
        case .setNightTheme(let inputId):
            guard let manager = hooks.accountManager, let theme = hooks.nightTheme(call, inputId) else { return }
            _ = updateAutoNightSettingsInteractively(accountManager: manager) { $0.withUpdatedTheme(theme) }.startStandalone()
        case .setNightMode, .setNightHours:
            guard let manager = hooks.accountManager else { return }
            _ = updateAutoNightSettingsInteractively(accountManager: manager) { [changed = hooks.nightModeChanged] current in
                if case let .setNightMode(mode) = requestAction.fields {
                    if mode == "sunrise" { return current.withUpdatedSchedule(.sunrise(latitude: 0, longitude: 0, localizedGeo: nil)) }
                    let system = mode == "system"
                    if current.systemBased != system { changed(system) }
                    return current.withUpdatedSchedule(nil).withUpdatedSystemBased(system)
                }
                guard case let .setNightHours(start, end) = requestAction.fields else { return current }
                if let from = start, let to = end {
                    return current.withUpdatedSchedule(.timeSensitive(from: Int32(from), to: Int32(to))).withUpdatedSystemBased(false)
                }
                guard case let .timeSensitive(from, to) = current.schedule else { return current }
                return current.withUpdatedSchedule(.timeSensitive(from: start.map(Int32.init) ?? from, to: end.map(Int32.init) ?? to))
            }.startStandalone()
        case .clearRecentSettings: hooks.clearRecentSettings()
        case .deleteHiddenSpace: hooks.deleteHiddenSpace(call)
        case .setMessagePrivacy(let inputSelection):
            var selection: GlobalPrivacySettings.NonContactChatsPrivacy?
            if let rule = inputSelection, let mode = rule["mode"]?.asString, let price = rule["price"]?.asInt, let nanos = rule["nanos"]?.asInt {
                selection = mode == "paid" ? .paidMessages(.init(value: Int64(price), nanos: Int32(nanos))) : mode == "contacts" ? .requirePremium : .everybody
            }
            if let selection { _ = engine.privacy.updateNonContactChatsPrivacy(value: selection).startStandalone() }
            guard let exceptions = hooks.messagePrivacy(call, selection) else { return }
            _ = engine.privacy.updateSelectiveAccountPrivacySettings(type: .noPaidMessages, settings: exceptions).startStandalone()
        case .setUsername(let inputName): _ = engine.peers.updateAddressName(domain: .account, name: (inputName ?? "")).startStandalone()
        case .setStickerSuggestion(let inputMode):
            guard let mode = Self.suggestionModes[inputMode] else { return }
            _ = updateStickerSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedEmojiStickerSuggestionMode(mode) }.startStandalone()
        case .setStickerLoop(let inputEnabled):
            _ = updateAutoplayMediaSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedLoopAnimatedStickers(inputEnabled) }.startStandalone()
        case .setNotificationTone(let inputTarget, let inputId): notificationTones.setTone(Value.record(inputTarget), inputId)
        case .playNotificationTone(let inputId): notificationTones.play(inputId)
        case .toggleNotification, .setReactionNotifications, .toggleReactionSender, .resetNotifications, .toggleNotificationCategory, .toggleImportantStories,
             .toggleCategoryPreviews, .muteException, .muteExceptionUntil, .setExceptionStories, .setExceptionSender, .setExceptionPreviews, .keepException,
             .removeExceptions, .saveException:
            notificationTones.perform(requestAction)
        case .setPasscodeTimeout(let seconds):
            guard let accountManager = hooks.accountManager else { return }
            _ = updatePasscodeSettings(accountManager, { $0.withUpdatedTimeout(seconds < 0 ? nil : Int32(seconds)) }).start()
        case .setPasscodeTouchId(let inputOn):
            guard let accountManager = hooks.accountManager else { return }
            _ = updateAdditionalSettingsInteractively(accountManager: accountManager, { $0.withUpdatedTouchId(inputOn) }).start()
        case .resetNetworkUsage:
            networkUsageResets += 1
            networkUsageRevision.set(networkUsageResets)
        case .togglePackOrder:
            _ = updateStickerSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedDynamicPackOrder(!$0.dynamicPackOrder) }.startStandalone()
        case .pageDialogs(let inputDirection): hooks.dialogs(call)?.page(inputDirection == "top")
        case .movePinned(let from, let to):
            guard let window = hooks.dialogs(call), let move = window.move(from, to) else { return }
            switch move {
            case let .topics(peer, threads):
                window.cancel = setPinnedTopics(PeerId(peer), threads).start().dispose
            case let .chat(folder, archived, peer, anchor, after):
                let location: TogglePeerChatPinnedLocation = folder.map { .filter($0) } ?? .group(archived ? Namespaces.PeerGroup.archive : .root)
                let item = PinnedItemId.peer(PeerId(peer))
                let reference = anchor.map { PinnedItemId.peer(PeerId($0)) }
                window.cancel = (engine.peers.getPinnedItemIds(location: location) |> mapToSignal { [engine] ids -> Signal<Bool, NoError> in
                    guard ids.contains(item) else { return .single(false) }
                    var order = ids.filter { $0 != item }
                    let index = reference.flatMap { order.firstIndex(of: $0) }.map { $0 + (after ? 1 : 0) }
                    order.insert(item, at: index ?? (after ? order.count : 0))
                    return engine.peers.reorderPinnedItemIds(location: location, itemIds: order)
                }).start().dispose
            }
        case .prepareAttachments(let inputEvent): hooks.attachments(call)?.0.prepareSend(event: inputEvent, call: call)
        case .sendAttachments(let inputEvent, let inputSilent, let inputSchedule, let inputSpoiler, let inputVia):
            hooks.attachments(call)?.0.send(event: inputEvent, silent: inputSilent, schedule: inputSchedule,
                                             asSpoiler: (inputSpoiler.map(Value.bool) ?? .null) == .null ? nil : (inputSpoiler ?? false), viaName: inputVia, call: call)
        case .setEmojiStatus(let inputEvent, let inputItemId):
            hooks.emojiWindow(call)?.setStatus(engine, hooks, inputItemId, inputEvent, call)
        case .setSkinTone, .forgetEmoji, .forgetAnimatedEmoji, .searchEmoji, .moreEmoji:
            LoomEmojiWindow.perform(engine, hooks.emojiWindow(call), requestAction)
        case .stageShareStyle(let inputStyle):
            if let style = LoomShareStyle(Value.record(inputStyle)) { hooks.artwork(call)?.stage(style) }
        case .saveShareStyle: hooks.artwork(call)?.save(engine)
        case .clearRecentStickers: _ = engine.stickers.clearRecentlyUsedStickers().startStandalone()
        case .searchStickers, .cancelStickerSearch, .retainStickerSearch, .removeRecentSticker, .favoriteSticker, .unfavoriteSticker:
            hooks.stickerBrowser(call)?.perform(engine, requestAction, call)
        case .clearReactions: _ = engine.stickers.clearRecentlyUsedReactions().startStandalone()
        case .chooseMedia, .copyEmoji, .setFocusEmoji:
            if action == .setFocusEmoji, let window = hooks.emojiWindow(call) { LoomEmojiWindow.perform(engine, window, requestAction) }
            else { hooks.emojiCatalog(call)?.perform(engine, requestAction, call) }
        case .installSets, .deleteSet, .renameSet, .editSticker, .deleteSticker, .moveSticker:
            if action == .installSets, let window = hooks.emojiWindow(call) { LoomEmojiWindow.perform(engine, window, requestAction) }
            else if action == .installSets, let catalog = hooks.emojiCatalog(call) { catalog.perform(engine, requestAction, call) }
            else { hooks.stickerSets(call)?.perform(engine, requestAction, call) }
        case .searchGifs, .cancelGifSearch, .setGifSaved: performGif(requestAction, call)
        case .setQuickReaction(let inputReaction): if let reaction = Self.reaction(Value.record(inputReaction)) { _ = engine.stickers.updateQuickReaction(reaction: reaction).startStandalone() }
        case .previewEmojiPack(let inputId, let remove):
            guard let id = Int64(inputId), let entry = stickerPackInfos.with({ $0[id] }) else { return }
            hooks.previewEmojiPack(.id(id: entry.info.id.id, accessHash: entry.info.accessHash), remove) {
                call.send("previewApplied", [entry.value, .bool(remove)])
            }
        case .setDefaultTimer(let inputSeconds):
            if let seconds = Int32(Value.int(inputSeconds).text) { _ = engine.privacy.updateGlobalMessageRemovalTimeout(timeout: seconds == 0 ? nil : seconds).startStandalone() }
        case .setArchiveField(let inputKey, let inputOn): archiveSettings.set(inputKey, inputOn)
        case .reloadSessions: hooks.context?.activeSessionsContext.loadMore()
        case .removeLanguage(let inputCode): _ = engine.localization.removeSavedLocalization(languageCode: inputCode).startStandalone()
        case .toggleRTL: FastSettings.rightToLeftInterfaceEnabled.toggle()
        case .toggleTranslation, .toggleIgnoredLanguage:
            guard let manager = hooks.accountManager else { return }
            _ = updateBaseAppSettingsInteractively(accountManager: manager) { settings in
                if action == .toggleTranslation { return settings.withUpdatedTranslateChannels(!settings.translateChats) }
                var ignored = settings.doNotTranslate
                if case let .toggleIgnoredLanguage(code) = requestAction.fields, !ignored.insert(code).inserted { ignored.remove(code) }
                return settings.withUpdatedDoNotTranslate(ignored)
            }.startStandalone()
        case .setPreload(let inputOn):
            _ = updateAutoplayMediaSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedAutoplayPreloadVideos(inputOn) }.startStandalone()
        case .toggleDownload(let kind, _), .setDownloadSize(let kind, _):
            _ = updateMediaDownloadSettingsInteractively(postbox: engine.account.postbox) { settings in
                let categories = settings.categories, previous = categories.loomCategory(kind), value: AutomaticMediaDownloadCategoryPeers
                switch requestAction.fields {
                case .toggleDownload(_, "privateChats"): value = previous.withUpdatedPrivateChats(!previous.privateChats)
                case .toggleDownload(_, "groupChats"): value = previous.withUpdatedGroupChats(!previous.groupChats)
                case .toggleDownload(_, "channels"): value = previous.withUpdatedChannels(!previous.channels)
                case .setDownloadSize(_, let bytes): value = previous.withUpdatedSizeLimit(Int32(clamping: bytes))
                default: return settings
                }
                switch kind {
                case "video": return settings.withUpdatedCategories(categories.withUpdatedVideo(value))
                case "file": return settings.withUpdatedCategories(categories.withUpdatedFiles(value))
                case "photo": return settings.withUpdatedCategories(categories.withUpdatedPhoto(value))
                default: return settings
                }
            }.startStandalone()
        case .loadBlockedPeers: hooks.context?.blockedPeersContext.loadMore()
        case .sendInviteLink: sendInviteLink(requestAction)
        case .setChatbot(let inputConfig): setChatbot(inputConfig)
        case .setBusinessMessage(let inputKind, let inputDraft): setBusinessMessage(inputKind, inputDraft)
        case .dismissLanguageSuggestion(let inputCode):
            _ = engine.localization.markSuggestedLocalizationAsSeenInteractively(languageCode: inputCode).startStandalone()
        case .toggleManagingBot(let inputId), .removeManagingBot(let inputId), .setDefaultRights(let inputId, _), .setBoostsToUnrestrict(let inputId, _), .setPaidMessagePrice(let inputId, _), .moreCommunityRequests(let inputId), .moreBoosters(let inputId), .reviewCommunityRequest(let inputId, _, _), .reviewAllCommunityRequests(let inputId, _), .refreshCommunity(let inputId), .pickCommunityChat(let inputId, _, _), .pickCommunityPhoto(let inputId, _), .cancelCommunityPhoto(let inputId), .moreJoinRequests(let inputId, _), .reviewJoinRequest(let inputId, _, _), .reviewAllJoinRequests(let inputId, _), .moreInviteImporters(let inputId, _, _), .moreInviteLinks(let inputId, _), .moreAffiliatePrograms(let inputId, _), .leaveAffiliateProgram(let inputId, _), .setStarRefProgram(let inputId, _, _), .openPeer(let inputId), .openBotApp(let inputId), .openMessage(let inputId, _), .mute(let inputId, _), .archive(let inputId, _), .pin(let inputId, _), .markRead(let inputId), .block(let inputId, _):
            if let id = peerId(inputId) { whenVisible(id) { [weak self] in self?.perform(on: id, requestAction, call) } }
        default: break
        }
    }
    public func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        let write = requestWrite.operation
        if aiAssistantWrite(requestWrite, call) { return }
        if let key = write.hostKey {
            if let host = hooks.host(key, call) { host.write(requestWrite, call: call); return }
            switch write {
            case .colorOffer, .openSettingsWallet, .openSettingsHelp: call.reply()
            case .confirmColorGift: call.reply(false)
            case .payColorGift, .applyColors: call.fail("cancelled")
            default: call.fail("unavailable")
            }
            return
        }
        switch requestWrite.fields {
        case .prepareFeeException(let inputScope, let inputId):
            guard let origin = call.origin, let scope = peerId(inputScope), let peer = peerId(inputId) else { return call.fail("invalid") }
            let pending = FeeException(scope, peer)
            feeExceptions.setObject(pending, forKey: origin)
            call.waiveTimeout()
            let request = hooks.visibility |> take(1) |> mapToSignal { [engine] visibility -> Signal<StarsAmount?, NoError> in
                guard (scope == engine.account.peerId || visibility.isVisible(scope)), visibility.isVisible(peer) else { return .complete() }
                return engine.peers.getPaidMessagesRevenue(scopePeerId: scope, peerId: peer) |> take(1)
            }
            let disposable = (request |> deliverOnMainQueue).start(next: { [weak self] amount in
                guard let origin = call.origin, !call.isCancelled, self?.feeExceptions.object(forKey: origin) === pending else { return }
                let revenue = Int(amount?.value ?? 0)
                pending.revenue = revenue
                call.reply(["token": .string(pending.token), "revenue": .int(revenue)])
            }, completed: { if pending.revenue == nil { call.reply(.null) } })
            call.onCancel { disposable.dispose() }
        case .refreshNewsInterests: refreshNewsInterests(call)
        case .newsListJoin: newsListJoin(requestWrite, call)
        case .tokenize(let card):
            hooks.tokenize(card, call)
        case .loginWidgetRefresh, .loginWidgetVerify, .loginWidgetAccept:
            writeLoginWidget(requestWrite, call)
        case .authApplyLanguage:
            call.fail("unsupported")
        case .validatePayment(let request):
            guard let shipping = hooks.shipping(call), let id = request["id"]?.asInt,
                  case let .record(fields)? = request["info"] else { return call.fail("generic") }
            let info = Self.requestedInfo(fields)
            let signal = engine.payments.validateBotPaymentForm(saveInfo: request["saveInfo"]?.isTruthy == true, source: shipping.source, formInfo: info)
            complete(call, shipping.preserve(signal), value: { result in
                shipping.validated(id, info, result)
                return .int(id)
            }, error: { error in
                switch error {
                case .shippingNotAvailable: return "shippingNotAvailable"
                case .addressStateInvalid: return "stateInvalid"
                case .addressPostcodeInvalid: return "postcodeInvalid"
                case .addressCityInvalid: return "cityInvalid"
                case .nameInvalid: return "nameInvalid"
                case .emailInvalid: return "emailInvalid"
                case .phoneInvalid: return "phoneInvalid"
                case .generic: return "generic"
                }
            })
        case .firstVisibleContact(let inputIds):
            let candidates = (inputIds).compactMap(peerId), contacts = engine.data.get(EngineItem.Contacts.List(includePresences: false))
            complete(call, combineLatest(contacts, hooks.visibility) |> take(1), value: { list, visibility in
                let ids = Set(list.peers.map(\.id))
                return candidates.first { ids.contains($0) && visibility.isVisible($0) }.map { .peerKey($0) } ?? .null
            })
        case .snapshotPeer(let peer):
            guard let request = LoomReadRequest(.peer, [.string(peer)]), let snapshot = signal(request) else { return call.reply(.null) }
            complete(call, snapshot |> take(1), value: { [weak self] result in
                if let native = result.native { self?.present(native, for: call) }
                return result.value
            })
        case .cachePeers(let inputIds):
            let ids = (inputIds).compactMap(peerId)
            let cached = (hooks.hostObject("peers.picker.cache", call) as? Atomic<[PeerId: Peer]>)?.with { $0 } ?? [:]
            let peers = ids.compactMap { cached[$0] }.filter {
                $0 is TelegramUser || $0 is TelegramGroup || $0 is TelegramChannel || $0 is TelegramSecretChat || $0 is TelegramCommunity
            }
            guard !peers.isEmpty else { return call.reply(.null) }
            complete(call, engine.account.postbox.transaction { updatePeersCustom(transaction: $0, peers: peers, update: { _, updated in updated }) })
        case .joinFolderInvite(let inputIds):
            guard let folder = hooks.sharedFolder(call) else { return call.fail("generic") }
            let selected = Set((inputIds).compactMap(peerId)), ids = folder.peers.filter(selected.contains)
            func failure(_ error: JoinChatFolderLinkError) -> String {
                switch error {
                case .dialogFilterLimitExceeded: return "folders"
                case .sharedFolderLimitExceeded: return "sharedFolders"
                case .tooManyChannels: return "inactiveChannels"
                case .tooManyChannelsInAccount: return "channels"
                case .generic: return "generic"
                }
            }
            if let slug = folder.slug {
                complete(call, engine.peers.joinChatFolderLink(slug: slug, peerIds: ids), value: {
                    ["folderId": .integer($0.folderId), "name": .string($0.title.text), "joinedCount": .int($0.newChatCount)]
                }, error: failure)
            } else if let updates = folder.updates {
                complete(call, engine.peers.joinAvailableChatsInFolder(updates: updates, peerIds: ids), error: failure, completed: {
                    let name: Value = if case let .filter(_, title, _, _)? = folder.filter { .string(title.text) } else { .null }
                    return ["folderId": .null, "name": name, "joinedCount": .int(ids.count)]
                })
            } else { call.fail("generic") }
        case .exportLink, .removeLink:
            guard let folder = hooks.sharedFolder(call), folder.managesLinks, case let .filter(id, _, _, data)? = folder.filter else { return call.fail("generic") }
            if case let .removeLink(slug) = requestWrite.fields {
                guard let link = folder.link(slug) else { return call.fail("generic") }
                complete(call, engine.peers.deleteChatFolderLink(filterId: id, link: link), error: { _ in "generic" }, completed: {
                    folder.change(link.slug, nil)
                    return .null
                })
                return
            }
            let ids = data.includePeers.peers, peers = engine.data.get(EngineDataList(ids.map(EngineItem.Peer.Peer.init(id:))))
            guard case let .exportLink(deleting) = requestWrite.fields else { return call.fail("generic") }
            let limits = folder.limits(deleting.map(\.text))
            let request = combineLatest(peers, limits) |> take(1) |> deliverOnMainQueue |> castError(String.self)
            |> mapToSignal { [engine] peers, limits -> Signal<ExportedChatFolderLink?, String> in
                guard peers.contains(where: { $0.map { folder.eligible($0._asPeer()) } == true }) else { return .single(nil) }
                if limits.limitFilters { return .fail("sharedFolders") }
                if limits.limitInvites { return .fail("sharedInvites") }
                return engine.peers.exportChatFolder(filterId: id, title: "", peerIds: ids) |> map { Optional($0) } |> mapError { error -> String in
                    switch error {
                    case .limitExceeded: return "sharedInvites"
                    case .sharedFolderLimitExceeded: return "sharedFolders"
                    case .tooManyChannels: return "inactiveChannels"
                    case .tooManyChannelsInAccount: return "channels"
                    case .someUserTooManyChannels: return "someUserTooManyChannels"
                    case .generic: return "generic"
                    }
                }
            }
            complete(call, request, value: { link in
                guard let link else { return .null }
                folder.change(nil, link)
                return .string(link.slug)
            }, error: { $0 })
        case .editLink, .deleteLink:
            guard let scope = hooks.folderLink(call), let link = scope.link else { return call.fail("failed") }
            if write == .deleteLink {
                complete(call, engine.peers.deleteChatFolderLink(filterId: scope.id, link: link), completed: {
                    scope.result(nil)
                    return "deleted"
                })
                return
            }
            call.waiveTimeout()
            guard case let .editLink(title, peers) = requestWrite.fields else { return call.fail("failed") }
            let selected = Set(peers.compactMap(peerId)), original = Set(link.peerIds), additions = selected.subtracting(original)
            guard !selected.isEmpty, additions.isSubset(of: scope.included), selected.intersection(original).isSubset(of: scope.exposed) else { return call.fail("failed") }
            let chosen = selected.union(original.subtracting(scope.exposed))
            let changed = chosen == original ? nil : link.peerIds.filter(chosen.contains) + additions.sorted()
            let items = (changed ?? []).map(EngineItem.Peer.Peer.init(id:)), resolved = engine.data.get(EngineDataMap(items))
            let request = combineLatest(resolved, hooks.visibility) |> take(1) |> castError(String.self)
            |> mapToSignal { [engine] peers, visibility -> Signal<ExportedChatFolderLink, String> in
                for id in changed ?? [] {
                    guard let peer = peers[id] ?? nil, PeerReference(peer._asPeer()) != nil else { return .fail("unresolved") }
                    if additions.contains(id) && (!visibility.isVisible(id) || !scope.eligible(peer._asPeer())) { return .fail("failed") }
                }
                return engine.peers.editChatFolderLink(filterId: scope.id, link: link, title: title, peerIds: changed, revoke: false) |> mapError { _ in "failed" }
            }
            call.onCancel((request |> deliverOnMainQueue).start(next: { saved in
                scope.result(saved)
                call.reply("saved")
            }, error: { call.fail(.string($0)) }).dispose)
        case .revokePublicName(let inputPeerId):
            guard let id = peerId(inputPeerId) else { return call.fail("failed") }
            let eligible = combineLatest(engine.peers.adminedPublicChannels(), hooks.visibility) |> take(1)
            let request = eligible |> mapToSignal { [engine] list, visibility -> Signal<Bool, NoError> in
                guard visibility.isVisible(id), list.contains(where: { $0.peer.id == id }) else { return .single(false) }
                return (engine.peers.updateAddressName(domain: .peer(id), name: nil) |> map { _ in true } |> then(.single(true)) |> take(1)) |> `catch` { _ in .single(false) }
            }
            complete(call, request, value: Value.bool)
        case .createChannel(let inputTitle, let inputAbout, let inputUsername):
            let username = inputUsername, request = engine.peers.createChannel(title: inputTitle, description: inputAbout.isEmpty ? nil : inputAbout)
            |> mapToSignal { [engine] id -> Signal<PeerId, CreateChannelError> in
                guard !username.isEmpty else { return .single(id) }
                return engine.peers.updateAddressName(domain: .peer(id), name: username) |> map { _ in id } |> `catch` { _ in .single(id) }
            }
            call.waiveTimeout()
            call.onCancel((request |> deliverOnMainQueue).start(next: { id in call.reply(.peerKey(id)) }, error: { error in
                switch error {
                case .tooMuchJoined: call.fail("limit")
                case let .serverProvided(text): call.fail(["message": .string(text)])
                default: call.fail("failed")
                }
            }, completed: { call.fail("failed") }).dispose)
        case .createGroup(let inputTitle, let inputIds, let inputTtl, let inputUsername, let inputForum, let inputSupergroup):
            let title = inputTitle, members = (inputIds).compactMap(peerId), name = inputUsername.isEmpty ? nil : inputUsername
            let request: Signal<PeerId?, CreateGroupError>
            if inputSupergroup {
                request = engine.peers.createSupergroup(title: title, description: nil, username: name, isForum: inputForum) |> mapError { error -> CreateGroupError in
                    switch error {
                    case .tooMuchJoined: return .tooMuchJoined
                    case let .serverProvided(text): return .serverProvided(text)
                    default: return .generic
                    }
                } |> map { Optional($0) }
            } else { request = engine.peers.createGroup(title: title, peerIds: members, ttlPeriod: inputTtl.asInt.flatMap(Int32.init(exactly:))) |> map { $0?.peerId } }
            call.waiveTimeout()
            call.onCancel((request |> take(1) |> deliverOnMainQueue).start(next: { [engine, hooks] id in
                guard let id else { return call.fail("failed") }
                if inputSupergroup {
                    if let name { _ = engine.peers.updateAddressName(domain: .peer(id), name: name).startStandalone() }
                    if !members.isEmpty { hooks.addMembers(id, members) }
                }
                call.reply(.peerKey(id))
            }, error: { error in
                switch error {
                case .privacy: call.fail("privacy")
                case .tooMuchJoined: call.fail("limit")
                case let .serverProvided(text): call.fail(["message": .string(text)])
                default: call.fail("failed")
                }
            }, completed: { call.fail("failed") }).dispose)
        case .toggleSavedPin(let inputId):
            guard hooks.context?.isFrozen == false, let id = peerId(inputId) else { return call.fail("failed") }
            complete(call, engine.peers.toggleForumChannelTopicPinned(id: engine.account.peerId, threadId: id.toInt64()), error: { error in
                if case let .limitReached(limit) = error { return String(limit) }
                return "failed"
            })
        case .chartDetail: chartDetail(requestWrite, call)
        case .giftLock(let key):
            guard let origin = call.origin, let gift = giftCatalogs[ObjectIdentifier(origin)]?.available[key], let assets = hooks.giftCatalog(call) else { return call.fail("cancelled") }
            guard let unlock = gift.lockedUntilDate, Double(unlock) > Date().timeIntervalSince1970 else { return call.reply("available") }
            complete(call, engine.payments.checkCanSendStarGift(giftId: gift.id), value: { result in
                switch result {
                case .available: return "available"
                case .failed: return "failed"
                case let .unavailable(text, entities):
                    assets.locked(key, text, entities)
                    return "locked"
                }
            })
        case .prepareGift(let id):
            let prepare = hooks.prepareUpgrade
            complete(call, engine.payments.getStarGiftUpgradeAttributes(giftId: Int64(id)), value: { attributes in
                .bool(attributes.map { prepare(Int64(id), $0, call) } ?? false)
            })
        case .nextUpgrade, .unlist, .upgradeGift, .wear:
            guard let slot = giftDetails(call) else { return call.fail("cancelled") }
            detailWrite(slot, requestWrite, call)
        case .purchaseStars(let inputOptionId):
            purchaseStars(inputOptionId, call)
        case .resaleUnlisted(let offerable, let offset): unlisted(offerable, offset, call)
        case .usernameTargets(let username):
            guard #available(macOS 10.15, *), let slot = collectibleSlot(call) else { return call.reply(.null) }
            slot.usernameTargets(username, call)
        case .assignUsername(let username, let target):
            guard #available(macOS 10.15, *), let slot = collectibleSlot(call) else { return call.reply(.null) }
            slot.assignUsername(username, target, call)
        case .cardCollections:
            guard #available(macOS 10.15, *), let slot = collectibleSlot(call) else { return call.reply(.list([])) }
            cardCollections(slot, call)
        case .sendGift, .premiumWithStars, .previewUpgrade: submitGift(requestWrite, call)
        case .buyPremium(let months, let text, let inputEntities):
            let entities = text.map { hooks.textEntities($0, (inputEntities.map(Value.list) ?? .null)) }
            guard let order = hooks.premiumOrder(call), let (users, option, store) = order.begin(months) else { return call.fail("cancelled") }
            call.waiveTimeout()
            var active = true
            let finish: (String) -> Void = { status in
                guard active else { return }
                active = false
                order.finish()
                call.reply(.string(status))
            }
            let disposable: Disposable
            if store {
                let purpose = AppStoreTransactionPurpose.giftCode(peerIds: users, boostPeer: nil, currency: option.currency, amount: option.amount, text: text, entities: entities)
                let allowed = engine.payments.canPurchasePremium(purpose: purpose)
                disposable = (order.purchase(months, purpose, allowed, call) |> deliverOnMainQueue).start(next: finish, completed: { finish("cancelled") })
            } else {
                let source = BotPaymentInvoiceSource.giftCode(users: users, currency: option.currency, amount: option.amount, option: option, text: text, entities: entities)
                var presented = false
                disposable = (engine.payments.fetchBotPaymentInvoice(source: source) |> take(1) |> deliverOnMainQueue).start(next: { invoice in
                    presented = order.checkout(source, invoice, call, finish)
                    if presented && active { call.send("checkoutShown", []) }
                }, error: { _ in finish("invoiceMissing") }, completed: { if !presented { finish("cancelled") } })
            }
            call.onCancel {
                disposable.dispose()
                if active {
                    active = false
                    order.finish()
                }
            }
        case .submitBid(let amount):
            guard let bid = hooks.bid(call), amount > 0 else { return call.fail("invalid") }
            let payment = bid.auction.state |> take(1) |> castError(SendBotPaymentFormError.self) |> mapToSignal { [engine] current -> LoomAppDataAccountHooks.BidPayment in
                guard let current, case .ongoing = current.auctionState else { return .fail(.generic) }
                let source = bid.invoice(current.myState.bidAmount != nil, Int64(amount))
                return engine.payments.fetchBotPaymentForm(source: source, themeParams: nil) |> `catch` { error -> Signal<BotPaymentForm, SendBotPaymentFormError> in
                    switch error {
                    case .disallowedStarGift: return .fail(.disallowedStarGift)
                    case .starGiftUserLimit: return .fail(.starGiftUserLimit)
                    default: return .fail(.generic)
                    }
                } |> mapToSignal { engine.payments.sendStarsPaymentForm(formId: $0.id, source: source) }
            }
            guard let purchase = bid.purchase(payment) else { return call.fail("busy") }
            call.waiveTimeout()
            var replied = false
            call.onCancel((purchase |> deliverOnMainQueue).start(next: { _ in
                replied = true
                bid.reload()
                call.reply(.null)
            }, error: { call.fail(bid.failure($0)) }, completed: { if !replied { call.fail(["key": "UnknownError"]) } }).dispose)
        case .bidStatus(let inputGiftId):
            guard let id = inputGiftId.asInt else { return call.fail("invalid") }
            complete(call, (hooks.context?.giftAuctionsManager.auctionContext(for: .giftId(Int64(id))) ?? .single(nil)) |> take(1), value: { [select = hooks.selectAuction] auction in
                guard let auction, case let .generic(gift) = auction.gift, gift.id == Int64(id) else { return .null }
                select(auction, call)
                return ["giftId": .int(id), "active": .bool(auction.isActive), "hasVariants": .bool(gift.upgradeVariantsCount != nil),
                        "bidPeerId": auction.currentBidPeerId.map { .peerKey($0) } ?? .null]
            })
        case .acquiredGifts(let id):
            complete(call, engine.payments.getGiftAuctionAcquiredGifts(giftId: Int64(id)), value: { gifts in
                .list(gifts.map { ["round": .integer($0.round), "position": .integer($0.position), "number": .optionalInt($0.number), "peerId": .peerKey($0.peer.id), "date": .integer($0.date), "bidAmount": .integer($0.bidAmount)] })
            })
        case .listForSale(let amount, let inputCurrency):
            guard let sale = hooks.giftSale(call) else { return call.fail("invalid") }
            let ton = Value.string(inputCurrency) == "ton", restricted = hooks.restrictGiftResaleToStars()
            if ton && restricted { return call.fail("failed") }
            if case .address = sale.gift.owner, !restricted && !ton { return call.fail("failed") }
            let price = CurrencyAmount(amount: .init(value: Int64(amount), nanos: 0), currency: ton ? .ton : .stars)
            let request = sale.profile?.updateStarGiftResellPrice(reference: sale.reference, price: price, id: sale.gift.id)
                ?? engine.payments.updateStarGiftResalePrice(reference: sale.reference, price: price)
            call.waiveTimeout()
            _ = (request |> deliverOnMainQueue).startStandalone(error: { error in
                if sale.profile != nil, case let .starGiftResellTooEarly(timestamp) = error { return call.fail(["tooEarly": .int(Int(timestamp))]) }
                call.fail("failed")
            }, completed: {
                sale.refresh()
                call.reply(.null)
            })
        case .roomRemoveParticipant(let inputSession, let inputPeerId):
            guard let room = rooms[inputSession], let id = room.peer, let member = peerId(inputPeerId) else { return call.fail("peer") }
            if id.namespace == Namespaces.Peer.CloudChannel {
                room.ban(id, member)
                call.reply()
            } else { complete(call, engine.peers.removePeerMember(peerId: id, memberId: member)) }
        case .reportSponsored(let inputId, let inputOption):
            guard let id = Data(base64Encoded: inputId) else { return call.fail("invalid") }
            let option = inputOption.flatMap { Data(base64Encoded: $0) }
            guard (inputOption.map(Value.string) ?? .null) == .null || option != nil else { return call.fail("invalid") }
            complete(call, engine.messages.reportAdMessage(opaqueId: id, option: option), value: { result in
                switch result {
                case .reported: return "reported"
                case .adsHidden: return "hidden"
                case let .options(title, options):
                    return ["title": .string(title), "options": .list(options.map { ["text": .string($0.text), "id": .string($0.option.base64EncodedString())] })]
                }
            }, error: { if case .premiumRequired = $0 { return "premium" }; return "failed" })
        case .saveSharedMedia(let inputSession, let inputId, let inputQuality):
            guard let save = sharedMediaSources[inputSession]?.save else { return call.reply("") }
            save(inputId, inputQuality) { call.reply(.string($0)) }
        case .showSenderBoost(let inputSession, _), .blockedAudience(let inputSession), .saveAudience(let inputSession, _, _):
            guard let post = storyPosts[inputSession] else { return call.fail("cancelled") }
            post.write(requestWrite, call, backend: self)
        case .setBanned(let key, let user, _), .addMember(let key, let user):
            guard let id = peerId(.string(key)), let member = peerId(.string(user)) else { return call.fail("failed") }
            let banned = if case .setBanned(_, _, true) = requestWrite.fields { true } else { false }
            let rights = banned ? TelegramChatBannedRights(flags: [.banReadMessages], untilDate: Int32.max) : nil
            let manager = hooks.context?.peerChannelMemberCategoriesContextsManager
            let signal = write == .addMember ? manager?.addMember(peerId: id, memberId: member) : manager?.updateMemberBannedRights(peerId: id, memberId: member, bannedRights: rights)
            call.waiveTimeout()
            whenVisible(id, otherwise: { call.fail("failed") }) { [weak self] in self?.complete(call, signal ?? .complete()) }
        case .setSlowMode(let key, _), .setMemberRights(let key, _, _, _):
            guard let id = peerId(.string(key)) else { return call.fail("failed") }
            let operation: (PeerId) -> Signal<Void, ConvertGroupToSupergroupError>
            if case .setSlowMode(_, let timeout) = requestWrite.fields {
                let seconds = Int32(clamping: timeout)
                operation = { [engine] target in engine.peers.updateChannelSlowModeInteractively(peerId: target, timeout: seconds) |> mapError { _ in .generic } }
            } else {
                guard case let .setMemberRights(_, user, flags, until) = requestWrite.fields, let member = peerId(.string(user)) else { return call.fail("failed") }
                let rights = TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: Int32(clamping: flags)), untilDate: Int32(clamping: until))
                operation = { [weak context = hooks.context] target in
                    let signal = context?.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: target, memberId: member, bannedRights: rights)
                    return (signal ?? .complete()) |> castError(ConvertGroupToSupergroupError.self)
                }
            }
            let upgrade: Signal<PeerId?, ConvertGroupToSupergroupError> = id.namespace == Namespaces.Peer.CloudGroup
                ? engine.peers.convertGroupToSupergroup(peerId: id) |> mapToSignal { upgraded in operation(upgraded) |> mapToSignal { _ in .complete() } |> then(.single(Optional(upgraded))) }
                : operation(id) |> map { _ in nil }
            let signal = write == .setMemberRights ? hooks.pendingUpgrade(upgrade) : upgrade
            call.waiveTimeout()
            whenVisible(id, otherwise: { call.fail("failed") }) { [weak self] in
                self?.complete(call, signal, value: { $0.map { .peerKey($0) } ?? .null }, error: { $0 == .tooManyChannels ? "tooManyChannels" : "failed" })
            }
        case .applyTimer(let inputSeconds):
            guard let seconds = Int32(Value.int(inputSeconds).text) else { return call.reply(false) }
            call.waiveTimeout()
            Self.applyToExisting(timeout: seconds, present: hooks.pickAutoremoveChats, setTimeouts: { [engine] ids, timeout in
                _ = engine.peers.setChatMessageAutoremoveTimeouts(peerIds: ids, timeout: timeout).startStandalone()
            }, applied: { call.reply(true) })
        case .importContact(let inputFirstName, let inputLastName, let inputPhone, let note, let inputNoteEntities):
            complete(call, engine.contacts.importContact(firstName: inputFirstName, lastName: inputLastName, phoneNumber: inputPhone,
                                                         noteText: note, noteEntities: hooks.textEntities(note, Value.list(inputNoteEntities))) |> take(1),
                     value: { peerId in peerId.map { .peerKey($0) } ?? .null })
        case .configureAgent(let inputProviderId, let inputKind, let inputId): configureAgent(provider: inputProviderId, kind: inputKind, id: inputId, call)
        case .connectAgent(let inputProviderId, let inputKey): connectAgent(provider: inputProviderId, key: inputKey, call)
        case .endGroup(let inputSession):
            guard let active = activeCalls[inputSession] else { return call.fail("call") }
            complete(call, active.end())
        case .revokeGroupKey(let inputSession):
            guard let active = activeCalls[inputSession], let peerId = active.streamPeer else { return call.fail("peer") }
            complete(call, engine.calls.getGroupCallStreamCredentials(peerId: peerId, isLiveStream: false, revokePreviousCredentials: true)
                |> afterNext { active.credentials.set(.single($0)) })
        case .redial(let inputId): redial(inputId, call)
        case .joinConference(let key): conference(key, revoke: nil, call)
        case .revokeConferenceLink(let key, let link): conference(key, revoke: link, call)
        case .joinInvite(let inputHash): joinInvite(inputHash, call)
        case .revokeInviteLink(let inputId, _), .deleteInviteLink(let inputId, _), .deleteRevokedInviteLinks(let inputId, _), .createInviteLink(let inputId, _), .editInviteLink(let inputId, _, _):
            guard let id = peerId(inputId) else { return call.fail("invalid") }
            writeInviteLink(id, requestWrite, call)
        case .resolve(let inputUsername):
            let visibility = hooks.visibility
            complete(call, engine.peers.resolvePeerByName(name: inputUsername, referrer: nil) |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                    if case let .result(peer) = result { return .single(peer) }
                    return .complete()
                } |> take(1) |> mapToSignal { peer in visibility |> take(1) |> map { visibility in peer.flatMap { visibility.isVisible($0.id) ? $0 : nil } } }
                |> castError(String.self) |> mapToSignal { peer -> Signal<String, String> in peer.map { .single(String($0.id.toInt64())) } ?? .fail("notFound") },
                value: { .string($0) }, error: { $0 })
        case .setSavedTagTitle(let inputReaction, let inputTitle):
            guard let reaction = Self.reaction(Value.record(inputReaction)) else { return call.fail("invalid") }
            complete(call, engine.stickers.setSavedMessageTagTitle(reaction: reaction, title: inputTitle.asString))
        case .uploadNotificationTone: notificationTones.upload(call)
        case .removeNotificationTone(let inputId): notificationTones.remove(inputId, call)
        case .applyGiftCode(let inputSlug):
            call.waiveTimeout()
            _ = (engine.payments.applyPremiumGiftCode(slug: inputSlug) |> deliverOnMainQueue).startStandalone(error: { error in
                switch error {
                case .waitForExpiration: call.fail("premiumActive")
                case .generic: call.fail("generic")
                }
            }, completed: { call.reply() })
        case .applyBoosts: applyBoosts(requestWrite, call)
        case .boost: applyFreeBoost(requestWrite, call)
        case .addBotAdmin: addBotAdmin(requestWrite, call)
        case .setDataSensitive: setDataSensitive(requestWrite, call)
        case .checkStarsWithdrawal: checkStarsWithdrawal(call)
        case .createBusinessLink: createBusinessLink(call)
        case .locateNight:
            guard let manager = hooks.accountManager else { return call.fail("unavailable") }
            hooks.locateNight(call) { schedule in _ = updateAutoNightSettingsInteractively(accountManager: manager) { $0.withUpdatedSchedule(schedule) }.startStandalone() }
        case .openSetting(let inputId, let inputIndex):
            guard let id = Int64(inputId) else { return call.reply() }
            hooks.openSetting(id, inputIndex, call)
        case .hiddenSpaceOpen: complete(call, hooks.visibility |> take(1), value: { .bool($0.isPrivate) })
        case .checkHiddenPhrase, .saveHiddenPhrase:
            let change: Bool? = if case .saveHiddenPhrase(let change) = requestWrite.fields { change } else { nil }
            if change != nil { call.waiveTimeout() }
            hooks.hiddenPhrase(call, hooks.secretText("hiddenchats.phrase", call), hooks.secretText("hiddenchats.repeat", call), change) { result in
                if change == nil { call.reply(.string(result)) }
                else if result == "ok" { call.reply() }
                else { call.fail(.string(result)) }
            }
        case .sendLoginEmailCode, .verifyLoginEmail, .nextResetCode, .cancelReset: loginWrite(requestWrite, call)
        case .leaveChannels: leaveChannels(requestWrite, call)
        case .chooseThemePalette: hooks.choosePalette(call)
        case .removeFallbackPhoto: complete(call, engine.accountData.removeFallbackPhoto(reference: nil))
        case let .clearPaymentInfo(includeShipping, payment):
            let shipping: BotPaymentInfo = includeShipping ? .shippingInfo : []
            complete(call, engine.payments.clearBotPaymentInfo(info: payment ? shipping.union(.paymentInfo) : shipping))
        case .clearDrafts: complete(call, engine.messages.clearCloudDraftsInteractively())
        case .updateProfile(let inputFirstName, let inputLastName, let inputAbout): complete(call, engine.accountData.updateProfile(firstName: inputFirstName, lastName: inputLastName, about: inputAbout))
        case .setBirthday(let inputDate):
            guard let (allowed, birthday) = hooks.profile?.birthday(call, inputDate), allowed else { return call.fail("cancelled") }
            complete(call, engine.accountData.updateBirthday(birthday: birthday), error: { $0 == .flood ? "flood" : "failed" })
        case .pickTheme(let inputId, let inputConfirmed): hooks.themeCommand(call, .pick(inputId, confirmed: inputConfirmed))
        case .editTheme(let inputId): hooks.themeCommand(call, .edit(inputId))
        case .selectAccent(let inputId): hooks.themeCommand(call, .accent(inputId))
        case .deletePasskey(let inputId): complete(call, engine.auth.deletePasskey(id: inputId) |> take(1), value: Value.bool)
        case .updateTheme(let title, let slug): saveTheme(title, slug: slug, call)
        case .createTheme(let title): saveTheme(title, slug: nil, call)
        case .customStyleSlugs, .styleExample, .createStyle, .editStyle: styleWrite(requestWrite, call)
        case .setContactsOnly(let inputOn): lockdownPrivacy.setContactsOnly(inputOn, call: call) { complete(call, $0) }
        case .acceptTerms(let inputId):
            guard shownTerms.contains(inputId) else { return call.fail("invalid") }
            complete(call, engine.accountData.acceptTermsOfService(id: inputId))
        case .declineTerms:
            guard !shownTerms.isEmpty, let accountManager = hooks.accountManager else { return call.fail("invalid") }
            let account = engine.account.id
            complete(call, engine.auth.deleteAccount(reason: "GDPR", password: nil) |> afterCompleted {
                _ = logoutFromAccount(id: account, accountManager: accountManager, alreadyLoggedOutRemotely: true).start()
            })
        case .exportMessageLink(let inputTemporary, let inputRevoke):
            let network = engine.account.network
            complete(call, engine.peers.exportNoPaidMessagesToken(revoke: inputRevoke, temporary: inputTemporary), value: { token in
                guard let token else { return .null }
                return ["url": .string(token.url), "token": .string(token.token), "expires": token.expires.map { .int(Int($0)) } ?? .null,
                        "remaining": token.expires.map { .int(max(1, Int($0) - Int(network.getApproximateRemoteTimestamp()))) } ?? .null]
            })
        case .installSet(let inputPackId):
            guard let result = hooks.stickerBrowser(call)?.install(engine, inputPackId) else { return call.fail("pack") }
            complete(call, result, value: Value.string)
        case .removeStickerPack(let inputKind, let inputId, let inputArchive):
            guard let namespace = Self.stickerNamespace(Value.string(inputKind)), let id = Int64(inputId) else { return call.fail("invalid") }
            complete(call, engine.stickers.removeStickerPackInteractively(id: ItemCollectionId(namespace: namespace, id: id), option: (inputArchive ?? false) ? .archive : .delete))
        case .reorderStickerPacks(let inputKind, let items):
            guard let namespace = Self.stickerNamespace(Value.string(inputKind)) else { return call.fail("invalid") }
            let ids = items.compactMap { Int64($0.text) }
            complete(call, engine.loomReorderStickerPacks(namespace: namespace, ids: ids))
        case .removeArchivedStickerPack(let inputKind, let inputId):
            guard let namespace = Self.archivedNamespace(inputKind), let id = Int64(inputId) else { return call.fail("invalid") }
            let cached: Signal<StickerPackCollectionInfo?, NoError>
            if let info = archivedInfos.with({ $0[id] }) { cached = .single(info) } else {
                cached = engine.stickers.archivedStickerPacks(namespace: namespace) |> take(1) |> map { packs in packs.first(where: { $0.info.id.id == id })?.info }
            }
            let engine = self.engine
            let removal = cached |> castError(Void.self) |> mapToSignal { info -> Signal<Void, Void> in
                guard let info else { return .fail(Void()) }
                return engine.stickers.removeArchivedStickerPack(info: info) |> castError(Void.self)
            }
            complete(call, removal |> afterCompleted { [weak self] in
                Queue.mainQueue().async {
                    guard let self else { return }
                    self.archivedRevision += 1
                    self.archivedRefresh.set(self.archivedRevision)
                }
            })
        case .setGroupStickerPack(let inputPeerId, let inputId):
            guard let peerId = peerId(inputPeerId) else { return call.fail("invalid") }
            whenVisible(peerId, otherwise: { call.fail("hidden") }) { [weak self] in
                guard let self else { return }
                let idText = (inputId ?? "")
                let info: StickerPackCollectionInfo?
                if idText.isEmpty {
                    info = nil
                } else {
                    guard let id = Int64(idText), let cached = self.stickerPackInfos.with({ $0[id]?.info }) else { return call.fail("invalid") }
                    info = cached
                }
                self.complete(call, self.engine.peers.updateGroupSpecificStickerset(peerId: peerId, info: info))
            }
        case .setSessionTTL, .terminateOthers, .terminateSession, .setAcceptance:
            guard let sessions = hooks.context?.activeSessionsContext else { return call.fail("unsupported") }
            let request: Signal<Never, String>
            switch requestWrite.fields {
            case .setSessionTTL(let days):
                request = sessions.updateAuthorizationTTL(days: Int32(clamping: days)) |> mapError { _ in "error" }
            case .terminateOthers:
                request = sessions.removeOther() |> mapError { $0 == .freshReset ? "freshReset" : "error" }
            case .terminateSession(let key), .setAcceptance(let key, _, _):
                guard let id = Int64(key), id != 0 else { return call.fail("invalid") }
                request = sessions.state |> take(1) |> deliverOnMainQueue |> castError(String.self) |> mapToSignal { state -> Signal<Never, String> in
                    guard let session = state.sessions.first(where: { $0.hash == id && !$0.isCurrent }) else { return .fail("error") }
                    if write == .terminateSession { return sessions.remove(hash: id) |> mapError { $0 == .freshReset ? "freshReset" : "error" } }
                    guard case let .setAcceptance(_, setting, accepts) = requestWrite.fields else { return .fail("invalid") }
                    let change = setting == "secret"
                        ? sessions.updateSessionAcceptsSecretChats(session, accepts: accepts)
                        : sessions.updateSessionAcceptsIncomingCalls(session, accepts: accepts)
                    return change |> mapError { _ in "error" }
                }
            default: return call.fail("invalid")
            }
            call.waiveTimeout()
            call.onCancel((request |> deliverOnMainQueue).start(error: { error in
                if write == .setSessionTTL { sessions.loadMore() }
                call.fail(.string(error))
            }, completed: { call.reply() }).dispose)
        case .verifyAge:
            let bot = engine.data.get(EngineItem.Configuration.App()) |> castError(String.self) |> mapToSignal { [engine] config -> Signal<EnginePeer, String> in
                guard let name = config.data?["verify_age_bot_username"] as? String, !name.isEmpty else { return .fail("failed") }
                return engine.peers.resolvePeerByName(name: name, referrer: nil) |> castError(String.self) |> mapToSignal { result -> Signal<EnginePeer, String> in
                    switch result {
                    case .progress: return .complete()
                    case let .result(peer): return peer.map { .single($0) } ?? .fail("failed")
                    }
                }
            } |> take(1) |> deliverOnMainQueue
            let open = hooks.openMiniApp
            call.onCancel(bot.start(next: { peer in if open(peer) { call.reply() } else { call.fail("failed") } }, error: { call.fail(.string($0)) }).dispose)
        case .removeWebSession, .removeAllWebSessions:
            guard let sessions = hooks.context?.webSessions else { return call.fail("unsupported") }
            let removal: Signal<Bool, NoError>
            if write == .removeAllWebSessions { removal = sessions.removeAll() } else if case let .removeWebSession(hash?) = requestWrite.fields {
                removal = sessions.remove(hash: hash)
            } else { return call.fail("invalid") }
            complete(call, removal |> castError(String.self) |> mapToSignal { success -> Signal<Bool, String> in
                success ? .single(true) : .fail("failed")
            }, value: Value.bool)
        case .applyLanguage(let code):
            guard let accountManager = hooks.accountManager else { return call.fail("unsupported") }
            complete(call, engine.localization.downloadAndApplyLocalization(accountManager: accountManager, languageCode: code))
        case .sendGiftOffer: sendGiftOffer(requestWrite, call)
        case .checkOwnershipTransfer(let inputAdminId):
            guard let id = peerId(inputAdminId) else { return call.fail("invalid") }
            complete(call, engine.peers.checkOwnershipTranfserAvailability(memberId: id), error: Self.ownershipTransferErrorCode)
        case .recentActionsOpenFilters: openRecentActionsFilters(requestWrite, call)
        case .folderEditorSave: saveFolderEditor(call)
        case .foldersSidebarAllMuted(let inputId): checkFoldersSidebarAllMuted(inputId, call)
        case .aiAcceptPairing, .aiProfileAddAgent, .aiProfileRemoveAgent: call.fail("unsupported")
        case .toggleAntispam(let inputPeerId, _), .createBot(let inputPeerId, _, _, _), .unblock(let inputPeerId), .addContact(let inputPeerId, _, _, _, _, _, _), .convertToBroadcastGroup(let inputPeerId), .setFactCheck(let inputPeerId, _, _, _), .removeFactCheck(let inputPeerId, _), .prepareCalendarClear(let inputPeerId, _, _), .clearCalendarRange(let inputPeerId, _, _, _), .setAutoremove(let inputPeerId, _), .setPinnedTopics(let inputPeerId, _), .setDirectMessages(let inputPeerId, _, _), .clearHistory(let inputPeerId, _), .createCommunity(let inputPeerId, _, _), .linkCommunity(let inputPeerId, _, _), .setCommunityAdmin(let inputPeerId, _, _), .setCommunityCollapsed(let inputPeerId, _), .setCommunityLink(let inputPeerId, _, _), .saveCommunity(let inputPeerId, _, _), .deleteCommunity(let inputPeerId), .upgradeGroup(let inputPeerId), .unlinkDiscussion(let inputPeerId), .setDiscussionLink(let inputPeerId, _, _), .setHistoryVisible(let inputPeerId, _), .setForum(let inputPeerId, _, _, _), .createForumTopic(let inputPeerId, _, _, _), .editForumTopic(let inputPeerId, _, _, _, _), .setVisibility(let inputPeerId, _), .setBlocked(let inputPeerId, _), .setUsernameActive(let inputPeerId, _, _), .reorderUsernames(let inputPeerId, _), .setPeerDirectMessages(let inputPeerId, _, _), .connectAffiliate(let inputPeerId, _), .setMemberRank(let inputPeerId, _, _), .addMembers(let inputPeerId, _), .setReactions(let inputPeerId, _):
            guard let id = peerId(inputPeerId) else { return call.fail("invalid") }
            call.waiveTimeout()
            whenVisible(id, otherwise: { call.fail("hidden") }) { [weak self] in self?.write(on: id, requestWrite, call) }
        default: call.fail("unsupported")
        }
    }
    private func write(on id: PeerId, _ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        switch requestWrite.fields {
        case .createBot(_, let inputName, let inputUsername, let inputViaDeeplink):
            let request = engine.peers.createBot(name: inputName, username: inputUsername, managerPeerId: id, viaDeeplink: inputViaDeeplink)
            call.onCancel((request |> take(1) |> deliverOnMainQueue).start(next: { peer in call.reply(.peerKey(peer.id)) }, error: { error in
                switch error {
                case .limitExceeded: call.fail("limitExceeded")
                case .occupied: call.fail("taken")
                case .suffixNotAllowed: call.fail("suffixNotAllowed")
                case .premiumRequired: call.fail("premiumRequired")
                case let .suffixLimitExceeded(limit): call.fail(.record(["code": "suffixLimit", "limit": .optionalInt(limit)]))
                case .generic: call.fail("failed")
                }
            }).dispose)
        case .unblock, .setBlocked:
            guard let blocked = hooks.context?.blockedPeersContext else { return call.fail("unsupported") }
            if case .setBlocked(_, true) = requestWrite.fields { complete(call, blocked.add(peerId: id)) } else { complete(call, blocked.remove(peerId: id)) }
        case .addContact(_, let inputFirstName, let inputLastName, let inputPhone, let note, let inputSharePhone, let inputNoteEntities):
            complete(call, engine.contacts.addContactInteractively(peerId: id, firstName: inputFirstName, lastName: inputLastName, phoneNumber: inputPhone,
                                                                  noteText: note, noteEntities: hooks.textEntities(note, (inputNoteEntities.map(Value.list) ?? .null)), addToPrivacyExceptions: inputSharePhone))
        case .convertToBroadcastGroup: complete(call, convertGroupToGigagroup(account: engine.account, peerId: id))
        case .connectAffiliate(_, let inputBotId):
            guard let bot = peerId(inputBotId) else { return call.fail("invalid") }
            connectAffiliate(id, bot: bot, call)
        case .setFactCheck(_, let message, let text, let inputEntities):
            complete(call, engine.messages.editMessageFactCheck(messageId: cloudMessage(id, message), text: text, entities: hooks.textEntities(text, (inputEntities.map(Value.list) ?? .null))))
        case .removeFactCheck(_, let message):
            complete(call, engine.messages.deleteMessageFactCheck(messageId: cloudMessage(id, message)))
        case .prepareCalendarClear(_, let start, let end):
            prepareCalendarClear(id, start: start, end: end, call)
        case .clearCalendarRange(_, let start, let end, let inputEveryone):
            clearCalendarRange(id, start: start, end: end, everyone: Value.bool(inputEveryone) == true, call)
        case .setAutoremove(_, let seconds):
            withChatRules(id) { [weak self] rules in
                guard let self, rules["canSetAutoremove"] == true, id != engine.account.peerId else { return call.fail("failed") }
                complete(call, engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: id, timeout: seconds == 0 ? nil : Int32(clamping: seconds)))
            }
        case .setPinnedTopics(_, let values):
            let ids = values.compactMap { $0.asInt.map(Int64.init) }
            guard ids.count == values.count else { return call.fail("invalid") }
            complete(call, setPinnedTopics(id, ids))
        case .setDirectMessages(_, let inputEnabled, let stars):
            complete(call, engine.peers.updateChannelPaidMessagesStars(peerId: id, stars: stars == 0 ? nil : StarsAmount(value: Int64(stars), nanos: 0), broadcastMessagesAllowed: Value.bool(inputEnabled) == true))
        case .clearHistory(_, let inputForEveryone):
            let forEveryone = (inputForEveryone.map(Value.bool) ?? .null) == true
            withChatRules(id) { [engine, hooks] rules in
                guard rules["canClearHistory"] == true, !forEveryone || rules["canClearForEveryone"] == true else { return call.fail("failed") }
                hooks.confirmClearHistory(id, call) { authorized in
                    guard authorized else { return call.fail("denied") }
                    _ = engine.messages.clearHistoryInteractively(peerId: id, threadId: nil, type: forEveryone ? .forEveryone : .forLocalPeer).startStandalone()
                    call.reply()
                }
            }
        case .setUsernameActive(_, let inputName, let inputActive):
            let name = inputName, active = inputActive
            complete(call, usernamePeer(id, ToggleAddressNameActiveError.generic) |> mapToSignal { [engine] peer, domain in
                engine.peers.toggleAddressNameActive(domain: domain, name: name, active: active)
            }, error: { error in error == .activeLimitReached ? "limit" : "failed" })
        case .reorderUsernames(_, let names):
            complete(call, usernamePeer(id, ReorderAddressNamesError.generic) |> mapToSignal { [engine] peer, domain -> Signal<Void, ReorderAddressNamesError> in
                let byName = Dictionary(peer.usernames.map { ($0.username, $0) }, uniquingKeysWith: { first, _ in first })
                let ordered = names.compactMap { byName[$0] }
                guard ordered.count == names.count, ordered.count == peer.usernames.count else { return .fail(.generic) }
                return engine.peers.reorderAddressNames(domain: domain, names: ordered)
            })
        case .setPeerDirectMessages(_, let inputEnabled, let stars):
            complete(call, engine.peers.updateChannelPaidMessagesStars(peerId: id, stars: stars == 0 ? nil : StarsAmount(value: Int64(stars), nanos: 0), broadcastMessagesAllowed: inputEnabled))
        case .createCommunity(_, let inputTitle, let inputVisible):
            complete(call, engine.peers.createCommunity(title: inputTitle, about: nil, peerId: id, visible: inputVisible), value: { .peerKey($0) }, error: {
                if case .adminRequired = $0 { return "adminRequired" }
                return "failed"
            })
        case .linkCommunity(_, let inputPeerId, let inputVisible):
            guard let peer = peerId(inputPeerId) else { return call.fail("invalid") }
            whenVisible(peer, otherwise: { call.fail("hidden") }) { [weak self] in
                guard let self else { return }
                let signal = self.engine.peers.toggleCommunityPeerLink(communityId: id, peerId: peer, action: .link(visible: inputVisible))
                call.onCancel((signal |> deliverOnMainQueue).start(error: { error in
                    switch error {
                    case .requestCreated: call.reply(["status": "requested"])
                    case .peersTooMuch: call.fail("peersTooMuch")
                    case .adminRequired: call.fail("adminRequired")
                    case .generic: call.fail("failed")
                    case let .serverProvided(text): call.reply(["status": "rejected", "text": .string(text)])
                    }
                }, completed: { call.reply(["status": "linked"]) }).dispose)
            }
        case .setCommunityCollapsed(_, let inputCollapsed): setCommunityCollapsed(id, collapsed: inputCollapsed, call)
        case .setCommunityLink(_, let inputPeerId, let inputVisible):
            guard let target = peerId(inputPeerId) else { return call.fail("invalid") }
            setCommunityLink(id, peerId: target, visible: (inputVisible.map(Value.bool) ?? .null) == .null ? nil : (inputVisible ?? false), call)
        case .saveCommunity(_, let inputTitle, let inputAdminsOnly): saveCommunity(id, title: inputTitle, adminsOnly: (inputAdminsOnly.map(Value.bool) ?? .null) == .null ? nil : (inputAdminsOnly ?? false), call)
        case .deleteCommunity: deleteCommunity(id, call)
        case .setCommunityAdmin(_, let inputMember, let inputRights):
            guard let member = peerId(inputMember) else { return call.fail("invalid") }
            whenVisible(member, otherwise: { call.fail("hidden") }) { [weak self] in
                guard let self else { return }
                let rights = LoomAppDataRecords.communityRights(inputRights)
                let request = self.engine.data.get(EngineItem.Peer.Peer(id: id)) |> castError(UpdateChannelAdminRightsError.self)
                |> mapToSignal { [weak context = self.hooks.context] peer -> Signal<PeerId, UpdateChannelAdminRightsError> in
                    guard case .community? = peer else { return .fail(.generic) }
                    return context?.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: id, memberId: member, adminRights: rights, rank: nil) ?? .fail(.generic)
                }
                self.complete(call, request, error: Self.adminError)
            }
        case .toggleAntispam(_, let inputEnabled): complete(call, engine.peers.toggleAntiSpamProtection(peerId: id, enabled: inputEnabled))
        case .upgradeGroup: complete(call, engine.peers.convertGroupToSupergroup(peerId: id), value: { .peerKey($0) }, error: {
                if case .tooManyChannels = $0 { return "tooManyChannels" }
                return "failed"
            })
        case .setHistoryVisible(_, let inputVisible):
            complete(call, engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: id, historyAvailableForNewMembers: inputVisible))
        case .unlinkDiscussion: complete(call, engine.loomProfileView(peerId: id) |> take(1) |> castError(ChannelDiscussionGroupError.self)
            |> mapToSignal { [engine] view -> Signal<Bool, ChannelDiscussionGroupError> in
                guard case let .known(linked?)? = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId else { return .fail(.generic) }
                return engine.peers.updateGroupDiscussionForChannel(channelId: linked, groupId: nil)
            })
        case .setDiscussionLink(_, let inputGroup, let inputMakeHistoryVisible):
            let target = inputGroup.isEmpty ? nil : peerId(inputGroup)
            let run: () -> Void = { [weak self] in
                guard let self else { return }
                let engine = self.engine
                func update(_ group: PeerId?) -> Signal<Bool, (String, PeerId?)> {
                    engine.peers.updateGroupDiscussionForChannel(channelId: id, groupId: group) |> mapError { error in
                        switch error {
                        case .groupHistoryIsCurrentlyPrivate: return ("privateHistory", group)
                        case .hasNotPermissions: return ("noPermission", group)
                        default: return ("error", group)
                        }
                    }
                }
                let signal: Signal<Bool, (String, PeerId?)>
                if let target, target.namespace == Namespaces.Peer.CloudGroup {
                    signal = engine.peers.convertGroupToSupergroup(peerId: target)
                        |> mapError { ($0 == .tooManyChannels ? "channelLimit" : "error", target) }
                        |> mapToSignal(update)
                } else if inputMakeHistoryVisible, let target {
                    signal = engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: target, historyAvailableForNewMembers: true)
                        |> mapError { ($0 == .hasNotPermissions ? "noPermission" : "error", target) }
                        |> mapToSignal { _ in update(target) }
                } else {
                    signal = update(target)
                }
                call.onCancel((signal |> deliverOnMainQueue).start(next: {
                    call.reply(.bool($0))
                }, error: { reason, group in
                    call.fail(.record(["reason": .string(reason), "group": .string(group.map { String($0.toInt64()) } ?? "")]))
                }).dispose)
            }
            if let target { whenVisible(target, otherwise: { call.fail(.record(["reason": "error", "group": ""])) }, run) } else { run() }
        case .setForum(_, let inputEnabled, let inputTabs, let inputSidebar):
            complete(call, engine.peers.setChannelForumMode(id: id, isForum: inputEnabled, displayForumAsTabs: inputTabs, displayForumAsSidebar: inputSidebar))
        case .createForumTopic(_, let inputTitle, let inputIcon, let inputColor):
            let colors: [Int32] = [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F]
            let color = inputColor.flatMap(Int32.init(exactly:)) ?? colors.randomElement()!
            let icon = inputIcon.flatMap(Int64.init)
            complete(call, engine.peers.createForumChannelTopic(id: id, title: inputTitle, iconColor: color, iconFileId: icon), value: { .string(String($0)) }, error: { "\($0)" })
        case .editForumTopic(_, let inputThreadId, let inputTitle, let inputIcon, let inputHidden):
            guard let threadId = Int64(inputThreadId) else { return call.fail("invalid") }
            let icon = inputIcon.flatMap(Int64.init)
            let edit = inputTitle.map { engine.peers.editForumChannelTopic(id: id, threadId: threadId, title: $0, iconFileId: icon) } ?? .complete()
            let hidden: Bool?
            if case let .bool(flag) = (inputHidden.map(Value.bool) ?? .null) { hidden = flag } else { hidden = nil }
            let visibility = hidden.map { engine.peers.setForumChannelTopicHidden(id: id, threadId: threadId, isHidden: $0) } ?? .complete()
            complete(call, edit |> then(visibility), error: { "\($0)" })
        case .setVisibility(_, let inputSettings):
            setPeerVisibility(id, Value.record(inputSettings), call)
        case .setMemberRank(_, let inputMember, let inputRank):
            guard let member = peerId(inputMember) else { return call.fail("invalid") }
            let rank = inputRank.isEmpty ? nil : inputRank
            whenVisible(member, otherwise: { call.fail("hidden") }) { [weak self] in
                guard let self else { return }
                let request = self.hooks.updateMemberRank(id, member, rank, call) ?? (self.engine.peers.updateChatRank(peerId: id, userId: member, rank: rank) |> map { _ in () })
                self.complete(call, request)
            }
        case .setReactions(_, let fields):
            let allowed: PeerAllowedReactions
            if fields["allowed"] == .string("all") {
                allowed = .all
            } else if fields["allowed"] == .string("empty") {
                allowed = .empty
            } else if case let .list(items)? = fields["allowed"] {
                allowed = .limited(items.compactMap(Self.reaction))
            } else {
                return call.fail("invalid")
            }
            let stars: Bool?
            if case let .bool(flag)? = fields["starsAllowed"] { stars = flag } else { stars = nil }
            let settings = PeerReactionSettings(
                allowedReactions: allowed,
                maxReactionCount: fields["maxReactionCount"]?.asInt.flatMap(Int32.init(exactly:)),
                starsAllowed: stars
            )
            complete(call, engine.peers.updatePeerReactionSettings(peerId: id, reactionSettings: settings), error: { $0 == .boostRequired ? "boostRequired" : "failed" })
        case .addMembers(_, let inputIds):
            let memberIds = (inputIds).compactMap(peerId)
            guard !memberIds.isEmpty else { return call.fail("invalid") }
            let openLimited = hooks.openPrivacyLimited
            let request = (hooks.context?.peerChannelMemberCategoriesContextsManager.addMembersAllowPartial(peerId: id, memberIds: memberIds) ?? .single([])) |> deliverOnMainQueue |> map { failures -> String? in
                var forbidden: [TelegramForbiddenInvitePeer] = [], privacyLimited: [PeerId] = [], botId: PeerId?
                for (memberId, error) in failures {
                    switch error {
                    case let .restricted(peer): if let peer { forbidden.append(peer) }; privacyLimited.append(memberId)
                    case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked: privacyLimited.append(memberId)
                    case let .bot(b): if botId == nil { botId = b }
                    default: break
                    }
                }
                if !privacyLimited.isEmpty {
                    openLimited(id, privacyLimited, forbidden)
                    return nil
                }
                return botId.map { String($0.toInt64()) }
            }
            complete(call, request, value: { $0.map(Value.string) ?? .null })
        default: call.fail("invalid")
        }
    }
    private static func channelMemberRecord(_ participant: RenderedChannelParticipant) -> Value {
        let (role, promotedBy, invitedAt): (String, PeerId?, Int32?) = switch participant.participant {
        case .creator: ("owner", nil, nil)
        case let .member(_, date, adminInfo, _, _, _): (adminInfo != nil ? "admin" : "member", adminInfo?.promotedBy, date)
        }
        let presence: Value
        if let raw = participant.presences[participant.peer.id] as? TelegramUserPresence {
            switch raw.status {
            case .none: presence = ["status": "none"]
            case let .present(until): presence = ["status": "present", "timestamp": .int(Int(until))]
            case .recently: presence = ["status": "recently", "lastActivity": .int(Int(raw.lastActivity))]
            case .lastWeek: presence = ["status": "lastWeek"]
            case .lastMonth: presence = ["status": "lastMonth"]
            }
        } else {
            presence = .null
        }
        return .record([
            "id": .peerKey(participant.peer.id),
            "title": .string(LoomTelegramReadHooks.current.peerDisplayTitle(participant.peer._asPeer())),
            "presence": presence,
            "isBot": .bool((participant.peer._asPeer() as? TelegramUser)?.botInfo != nil),
            "role": .string(role),
            "rank": participant.participant.rank.map(Value.string) ?? .null,
            "promotedBy": promotedBy.map { .peerKey($0) } ?? .null,
            "invitedAt": invitedAt.map { .int(Int($0)) } ?? .null,
        ])
    }

    private func withChatRules(_ id: PeerId, _ body: @escaping ([String: Value]) -> Void) {
        let accountPeerId = engine.account.peerId
        _ = (engine.data.get(EngineItem.Peer.Peer(id: id), EngineItem.Peer.CachedData(id: id), EngineItem.Configuration.Limits())
        |> deliverOnMainQueue).start(next: { peer, cachedData, limits in
            body(LoomAppDataRecords.chatRules(peer, cachedData: cachedData, limits: limits, accountPeerId: accountPeerId))
        })
    }
    private func groupsInCommon(_ id: PeerId) -> AppDataSignal {
        scoped(\.commonGroups[id], { GroupsInCommonContext(account: $0.engine.account, peerId: id) }) { backend, context in
            return (combineLatest(context.state, backend.hooks.visibility) |> deliverOnMainQueue) |> map { groups, visibility in
                let peers = groups.peers.filter { visibility.isVisible($0.peerId) }.compactMap(\.chatMainPeer)
                var more: Value = .null
                if case let .ready(canLoadMore) = groups.dataState { more = .bool(canLoadMore) }
                let rows: [Value] = peers.map { ["id": .peerKey($0.id), "title": .string(LoomTelegramReadHooks.current.peerDisplayTitle($0))] }
                return LoomAppDataUpdate(["peers": .list(rows), "hasMore": more], native: peers)
            }
        }
    }
    private func pollTimeline(_ id: MessageId) -> AppDataSignal {
        scoped(\.pollStats[id], { PollStatsContext(account: $0.engine.account, messageId: id) }) { backend, context in
            let chart = backend.hooks.makePollChart()
            return (context.state |> map { $0.stats?.votesGraph } |> distinctUntilChanged |> deliverOnMainQueue) |> map { graph in
                let state: Value = switch graph {
                case nil: .null
                case .OnDemand?: "onDemand"
                default: "available"
                }
                return LoomAppDataUpdate(["graphState": state, "chart": chart(graph)])
            }
        }
    }
    private func cloudMessage(_ peerId: PeerId, _ id: Int) -> MessageId { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: id)) }
    static func adminError(_ error: UpdateChannelAdminRightsError) -> String {
        switch error {
        case .notMemberCannotInvite: return "notMember"
        case .userBlocked, .addMemberError(.restricted): return "blocked"
        case .addMemberError(.notMutualContact): return "notMutual"
        case .addMemberError(.limitExceeded): return "memberLimit"
        case .addMemberError(.botDoesntSupportGroups): return "botUnsupported"
        case .addMemberError(.tooMuchBots): return "botLimit"
        case .addMemberError(.tooMuchJoined): return "channelLimit"
        case .addMemberError(.kicked): return "kicked"
        case .adminsTooMuch, .generic, .addMemberError(.bot), .addMemberError(.generic): return "failed"
        }
    }
    private func usernamePeer<E>(_ id: PeerId, _ missing: E) -> Signal<(EnginePeer, AddressNameDomain), E> {
        return engine.data.get(EngineItem.Peer.Peer(id: id)) |> castError(E.self) |> mapToSignal { [accountPeerId = engine.account.peerId] peer -> Signal<(EnginePeer, AddressNameDomain), E> in
            guard let peer else { return .fail(missing) }
            if peer.id == accountPeerId { return .single((peer, .account)) }
            if case let .user(user) = peer, user.botInfo != nil { return .single((peer, .bot(peer.id))) }
            return .single((peer, .peer(peer.id)))
        }
    }
    private func joinInvite(_ hash: String, _ call: LoomCall) {
        let presentation = hooks.analytics(call), held = presentation()
        var replied = false
        let reply: (Value) -> Void = { value in
            let delivery = presentation()
            withExtendedLifetime((held, delivery)) {
                guard !replied else { return }
                replied = true
                call.reply(value)
            }
        }
        call.waiveTimeout()
        call.onCancel((engine.peers.joinChatInteractively(with: hash) |> take(1) |> deliverOnMainQueue).start(next: { result in
            switch result {
            case let .joined(peer): reply(.record(["status": "joined", "peer": peer.map { .peerKey($0.id) } ?? .null]))
            case let .webView(webView): reply(.record(["status": "webView", "webView": .record(["bot": .peerKey(webView.botPeer.id), "url": .optionalString(webView.url),
                    "queryId": .string(String(webView.queryId)), "peer": webView.peerId.map { .peerKey($0) } ?? .null])]))
            }
        }, error: { error in
            let status: String = switch error {
            case .requestSent: "requestSent"
            case .tooMuchJoined: "tooMuchJoined"
            case .tooMuchUsers: "tooMuchUsers"
            case .flood: "flood"
            case .generic: "generic"
            }
            reply(.record(["status": .string(status)]))
        }, completed: { reply(.record(["status": "empty"])) }).dispose)
    }
    func complete<T, E>(_ call: LoomCall, _ signal: Signal<T, E>, value: @escaping (T) -> Value = { _ in .null }, error: @escaping (E) -> String = { _ in "failed" }, completed: @escaping () -> Value = { .null }) {
        call.waiveTimeout()
        call.onCancel((signal |> deliverOnMainQueue).start(next: { call.reply(value($0)) }, error: { call.fail(.string(error($0))) }, completed: { call.reply(completed()) }).dispose)
    }
    public static func reaction(_ value: Value) -> MessageReaction.Reaction? {
        guard case let .record(fields) = value else { return nil }
        if case let .string(emoji)? = fields["builtin"] { return .builtin(emoji) }
        if let custom = fields["custom"]?.asInt { return .custom(Int64(custom)) }
        if let custom = fields["custom"]?.asString.flatMap(Int64.init), custom != 0 { return .custom(custom) }
        if fields["stars"] == true { return .stars }
        return nil
    }
    private func whenVisible(_ id: PeerId, otherwise: @escaping () -> Void = {}, _ perform: @escaping () -> Void) {
        guard id != engine.account.peerId else { return perform() }
        _ = (hooks.visibility |> take(1) |> deliverOnMainQueue).start(next: { visibility in if visibility.isVisible(id) { perform() } else { otherwise() } })
    }
    private func perform(on id: PeerId, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .toggleManagingBot: engine.peers.toggleChatManagingBotIsPaused(chatId: id)
        case .removeManagingBot: engine.peers.removeChatManagingBot(chatId: id)
        case .setDefaultRights(_, let inputFlags):
            guard let flags = Int32(exactly: inputFlags) else { return }
            _ = engine.peers.updateDefaultChannelMemberBannedRights(peerId: id, rights: TelegramChatBannedRights(flags: .init(rawValue: flags), untilDate: .max)).startStandalone()
        case .setBoostsToUnrestrict(_, let inputBoosts): _ = engine.peers.updateChannelBoostsToUnlockRestrictions(peerId: id, boosts: Int32(inputBoosts ?? 0)).startStandalone()
        case .setPaidMessagePrice(_, let inputStars):
            let stars = inputStars.map { StarsAmount(value: Int64($0), nanos: 0) }
            _ = engine.peers.updateChannelPaidMessagesStars(peerId: id, stars: stars, broadcastMessagesAllowed: false).startStandalone()
        case .moreJoinRequests(_, let inputQuery): joinRequestLists[Self.joinRequestsKey(id, inputQuery)]?.loadMore()
        case .moreInviteImporters(_, let inputLink, let inputRequested): moreInviteImporters(id, link: inputLink, requested: inputRequested)
        case .moreInviteLinks(_, let inputAdminId): moreInviteLinks(id, admin: Int64(inputAdminId).map(PeerId.init))
        case .moreAffiliatePrograms(_, let inputSort): moreAffiliatePrograms(id, sort: inputSort)
        case .leaveAffiliateProgram(_, let inputUrl): leaveAffiliateProgram(id, url: inputUrl)
        case .setStarRefProgram: setStarRefProgram(id, requestAction)
        case .moreBoosters: boosterLists[id]?.loadMore()
        case .reviewJoinRequest(_, let inputPeerId, let inputApprove):
            if let target = peerId(inputPeerId) { joinRequestLists[Self.joinRequestsKey(id, "")]?.update(target, action: inputApprove ? .approve : .deny) }
        case .reviewAllJoinRequests(_, let inputApprove): joinRequestLists[Self.joinRequestsKey(id, "")]?.updateAll(action: inputApprove ? .approve : .deny)
        case .moreCommunityRequests: requestLists[id]?.loadMore()
        case .reviewAllCommunityRequests(_, let inputApprove): requestLists[id]?.updateAll(action: inputApprove ? .approve : .deny)
        case .refreshCommunity: engine.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
        case .pickCommunityChat(_, let inputTitle, let inputEvent): pickCommunityChatAction(id, title: inputTitle, event: inputEvent, call)
        case .pickCommunityPhoto(_, let inputEvent): pickCommunityPhotoAction(id, event: inputEvent, call)
        case .cancelCommunityPhoto: cancelCommunityPhotoAction(id)
        case .reviewCommunityRequest(_, let inputPeerId, let inputApprove):
            guard let requests = requestLists[id], let target = peerId(inputPeerId) else { return }
            whenVisible(target) {
                _ = (requests.state |> take(1) |> deliverOnMainQueue).startStandalone(next: { state in
                    guard state.hasLoadedOnce, let request = state.requests.first(where: { $0.peerId == target }) else { return }
                    requests.update(request, action: inputApprove ? .approve : .deny)
                })
            }
        case .openPeer: hooks.openPeer(id, call)
        case .openBotApp:
            _ = (engine.data.get(EngineItem.Peer.Peer(id: id)) |> deliverOnMainQueue).startStandalone(next: { [open = hooks.openMiniApp] peer in
                if case let .user(bot)? = peer, bot.botInfo != nil { _ = open(.user(bot)) }
            })
        case .openMessage(_, let inputId): hooks.openMessage(cloudMessage(id, inputId), call)
        case .mute(_, let inputSeconds):
            guard let seconds = inputSeconds else { return }
            let interval: Int32 = seconds < 0 ? Int32.max : Int32(clamping: seconds)
            _ = engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: interval).startStandalone()
        case .archive(_, let inputOn):
            _ = engine.peers.updatePeersGroupIdInteractively(peerIds: [id], groupId: inputOn ? .archive : .root).startStandalone()
        case .pin(_, let inputOn):
            let pin = inputOn, engine = self.engine
            _ = (engine.data.get(EngineItem.Messages.ChatListGroup(id: id), EngineItem.Messages.ChatListIndex(id: id))
            |> mapToSignal { group, index -> Signal<TogglePeerChatPinnedResult, NoError> in
                var pinned = false
                if case let .chatList(chatIndex)? = index { pinned = chatIndex.pinningIndex != nil }
                guard pinned != pin else { return .complete() }
                let location: TogglePeerChatPinnedLocation = .group(group == .archive ? Namespaces.PeerGroup.archive : .root)
                return engine.peers.toggleItemPinned(location: location, itemId: .peer(id))
            }).startStandalone()
        case .markRead: _ = engine.messages.togglePeersUnreadMarkInteractively(peerIds: [id], setToValue: false).startStandalone()
        case .block(_, let inputOn): hooks.block(id, inputOn, call)
        default: return
        }
    }
}

private extension AutomaticMediaDownloadCategories {
    func loomCategory(_ kind: String) -> AutomaticMediaDownloadCategoryPeers {
        switch kind {
        case "video": return video
        case "file": return files
        default: return photo
        }
    }
}

private final class LoomArchivePreferences {
    private let engine: TelegramEngine
    private var edits: [WritableKeyPath<GlobalPrivacySettings, Bool>: Bool]?
    private static let fields: [String: WritableKeyPath<GlobalPrivacySettings, Bool>] = [
        "keepArchivedUnmuted": \.keepArchivedUnmuted, "keepArchivedFolders": \.keepArchivedFolders,
        "automaticallyArchiveAndMuteNonContacts": \.automaticallyArchiveAndMuteNonContacts]
    init(engine: TelegramEngine) { self.engine = engine }
    func updates() -> AppDataSignal {
        let item = EngineItem.Configuration.GlobalPrivacy()
        if edits == nil {
            edits = [:]
            _ = (engine.privacy.updateGlobalPrivacySettings() |> map { _ -> GlobalPrivacySettings in } |> then(engine.data.get(item)) |> deliverOnMainQueue).startStandalone(next: { [self] settings in
                let merged = applyingEdits(to: settings)
                edits = nil
                if merged != settings { save(merged) }
            })
        }
        return engine.data.subscribe(item) |> deliverOnMainQueue |> map { [self] settings in
            let merged = applyingEdits(to: settings)
            return LoomAppDataUpdate(.record(Self.fields.mapValues { .bool(merged[keyPath: $0]) }))
        }
    }
    private func applyingEdits(to settings: GlobalPrivacySettings) -> GlobalPrivacySettings {
        var merged = settings
        for (key, on) in edits ?? [:] { merged[keyPath: key] = on }
        return merged
    }
    func set(_ key: String, _ on: Bool) {
        guard let field = Self.fields[key] else { return }
        edits?[field] = on
        _ = (engine.data.get(EngineItem.Configuration.GlobalPrivacy()) |> deliverOnMainQueue).startStandalone(next: { [self] settings in
            var changed = applyingEdits(to: settings)
            changed[keyPath: field] = on
            save(changed)
        })
    }
    private func save(_ settings: GlobalPrivacySettings) { _ = engine.privacy.updateGlobalPrivacySettings(settings: settings).startStandalone() }
}

extension LoomAppDataAccountBackend {
    private func myBoosts(_ records: LoomAppDataRecords) -> AppDataSignal {
        combineLatest(engine.peers.getMyBoostStatus(), hooks.visibility |> take(1)) |> deliverOnMainQueue |> map { [weak self] status, visibility in
            let boosts = (status?.boosts ?? []).filter { $0.peer.map { visibility.allowsActivity(from: $0.id) } ?? true }
            self?.shownBoosts = boosts
            let slots: [Value] = boosts.map { boost in
                let fields: [String: Value] = [ "slot": .integer(boost.slot), "expires": .integer(boost.expires), "cooldownUntil": .optionalInt(boost.cooldownUntil)]
                guard let peer = boost.peer else { return .record(fields) }
                return records.namedPeer(peer, id: peer.id.toInt64(), fields: fields.merging(["peerId": .peerKey(peer.id)]) { own, _ in own })
            }
            return LoomAppDataUpdate(.record(["ready": true, "slots": .list(slots)]), native: boosts.compactMap { $0.peer?._asPeer() })
        }
    }
    private func applyBoosts(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .applyBoosts(let inputPeer, let inputSlots) = requestWrite.fields else { return }
        guard let target = peerId(inputPeer) else { return call.reply(false) }
        let slots = (inputSlots).compactMap { $0.asInt.flatMap(Int32.init(exactly:)) }
        let now = Date().timeIntervalSince1970, shown = shownBoosts
        guard !slots.isEmpty, slots.allSatisfy({ slot in shown.contains { $0.slot == slot && $0.peer != nil && Double($0.cooldownUntil ?? 0) <= now } }) else {
            return call.reply(false)
        }
        call.waiveTimeout()
        call.onCancel((engine.peers.applyChannelBoost(peerId: target, slots: slots) |> map { $0 != nil } |> then(.single(false)) |> take(1) |> deliverOnMainQueue).start(next: { call.reply(.bool($0)) }).dispose)
    }
    private func applyFreeBoost(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .boost(let inputPeer, let inputSlot) = requestWrite.fields else { return }
        guard let target = peerId(inputPeer), let slot = Int32(exactly: inputSlot) else { return call.reply(.null) }
        call.waiveTimeout()
        let peers = engine.peers
        let request = peers.applyChannelBoost(peerId: target, slots: [slot]) |> then(.single(nil)) |> take(1)
            |> mapToSignal { updated -> Signal<(ChannelBoostStatus?, MyBoostStatus?), NoError> in
                guard let updated else { return .single((nil, nil)) }
                return (peers.getChannelBoostStatus(peerId: target) |> then(.single(nil)) |> take(1)) |> map { ($0, updated) }
            }
        call.onCancel((request |> deliverOnMainQueue).start(next: { boosts, myStatus in
            guard let myStatus else { return call.reply(.null) }
            var fields: [String: Value] = ["slots": .list(myStatus.boosts.map { .record(["id": .int(Int($0.slot)), "peerId": $0.peer.map { .string(String($0.id.toInt64())) } ?? .null]) })]
            if let boosts {
                fields["level"] = .int(boosts.level); fields["count"] = .int(boosts.boosts); fields["floor"] = .int(boosts.currentLevelBoosts)
                fields["next"] = boosts.nextLevelBoosts.map(Value.int) ?? .null; fields["boosted"] = .bool(boosts.boostedByMe)
            }
            call.reply(.record(fields))
        }).dispose)
    }
    private func addBotAdmin(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .addBotAdmin(let inputId, let inputBot, let inputAdmin, let inputRights, let inputRank) = requestWrite.fields else { return }
        guard let chatId = peerId(inputId), let botId = peerId(inputBot) else { return call.fail(["ok": false, "memberError": "generic"]) }
        let isAdmin = inputAdmin, flags = Self.adminRightFlags(Value.list(inputRights)), rank = inputRank
        enum AddError: Error { case group, member(AddChannelMemberError), convert(ConvertGroupToSupergroupError), rights(UpdateChannelAdminRightsError, PeerId?) }
        let request: Signal<PeerId, AddError>
        if isAdmin {
            let promote: (PeerId, PeerId?) -> Signal<PeerId, AddError> = { [weak context = hooks.context] target, upgraded in
                (context?.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: target, memberId: botId, adminRights: .init(rights: flags), rank: rank) ?? .fail(.generic)) |> map { _ in target } |> mapError { AddError.rights($0, upgraded) }
            }
            if chatId.namespace == Namespaces.Peer.CloudGroup {
                request = engine.peers.convertGroupToSupergroup(peerId: chatId) |> mapError(AddError.convert) |> deliverOnMainQueue
                    |> mapToSignal { upgraded in promote(upgraded, upgraded) }
            } else {
                request = promote(chatId, nil)
            }
        } else if chatId.namespace == Namespaces.Peer.CloudGroup {
            request = engine.peers.addGroupMember(peerId: chatId, memberId: botId) |> mapError { _ in AddError.group } |> map { chatId }
        } else {
            request = (hooks.context?.peerChannelMemberCategoriesContextsManager.addMembers(peerId: chatId, memberIds: [botId]) ?? .fail(.generic)) |> map { _ in chatId } |> mapError(AddError.member)
        }
        call.waiveTimeout()
        call.onCancel((request |> deliverOnMainQueue).start(next: { id in
            call.reply(["ok": true, "peerId": .string(String(id.toInt64()))])
        }, error: { error in
            switch error {
            case .convert(.tooManyChannels): call.fail(["ok": false, "inactive": true])
            case let .rights(error, upgraded):
                var fields: [String: Value] = ["ok": false, "rightsError": .string(Self.detailedAdminError(error))]
                if let upgraded { fields["peerId"] = .string(String(upgraded.toInt64())) }
                call.fail(.record(fields))
            case let .member(error): call.fail(["ok": false, "memberError": .string(Self.detailedMemberError(error))])
            case .group, .convert(.generic): call.fail(["ok": false, "memberError": "generic"])
            }
        }).dispose)
    }
    static func adminRightFlags(_ value: Value) -> TelegramChatAdminRightsFlags {
        let map: [String: TelegramChatAdminRightsFlags] = [
            "changeInfo": .canChangeInfo, "postMessages": .canPostMessages, "editMessages": .canEditMessages, "deleteMessages": .canDeleteMessages,
            "banUsers": .canBanUsers, "inviteUsers": .canInviteUsers, "pinMessages": .canPinMessages, "addAdmins": .canAddAdmins,
            "anonymous": .canBeAnonymous, "manageCalls": .canManageCalls, "manageTopics": .canManageTopics, "postStories": .canPostStories,
            "editStories": .canEditStories, "deleteStories": .canDeleteStories, "manageDirect": .canManageDirect, "manageRanks": .canManageRanks,
            "manageLinkedPeers": .canManageLinkedPeers, "welcome": .canManageWelcomeMessages, "manageWelcomeMessages": .canManageWelcomeMessages,
        ]
        return (value.asList ?? []).reduce(into: []) { if let flag = map[$1.text] { $0.insert(flag) } }
    }
    static func detailedAdminError(_ error: UpdateChannelAdminRightsError) -> String {
        switch error {
        case .notMemberCannotInvite: "notMemberCannotInvite"
        case .userBlocked: "userBlocked"
        case .adminsTooMuch, .generic, .addMemberError(.bot): "generic"
        case let .addMemberError(error): detailedMemberError(error)
        }
    }
    static func detailedMemberError(_ error: AddChannelMemberError) -> String {
        switch error {
        case .notMutualContact: "notMutualContact"
        case .limitExceeded: "limitExceeded"
        case .botDoesntSupportGroups: "botDoesntSupportGroups"
        case .tooMuchBots: "tooMuchBots"
        case .tooMuchJoined: "tooMuchJoined"
        case .restricted: "restricted"
        case .kicked: "kicked"
        case .bot: "bot"
        case .generic: "generic"
        }
    }
    private func termsOfService() -> AppDataSignal {
        var pinned: TermsOfServiceUpdate?
        return engine.account.stateManager.termsOfServiceUpdate |> deliverOnMainQueue |> map { [weak self] current in
            if pinned == nil, let current {
                pinned = current
                self?.shownTerms.insert(current.id)
            }
            guard let terms = pinned else { return LoomAppDataUpdate(["id": "", "text": "", "entities": .list([]), "age": .null, "active": false]) }
            return LoomAppDataUpdate(.record(["id": .string(terms.id), "text": .string(terms.text), "entities": .list(terms.entities.compactMap(Self.termsEntity)),
                "age": .optionalInt(terms.ageConfirmation), "active": .bool(current != nil)]))
        }
    }
    private static func termsEntity(_ entity: MessageTextEntity) -> Value? {
        let kind: String
        var fields: [String: Value] = ["start": .int(entity.range.lowerBound), "end": .int(entity.range.upperBound)]
        switch entity.type {
        case .Bold: kind = "bold"
        case .Italic: kind = "italic"
        case let .TextUrl(url):
            kind = "url"
            fields["url"] = .string(url)
        case .Mention: kind = "mention"
        default: return nil
        }
        fields["kind"] = .string(kind)
        return .record(fields)
    }
    private static func usernameCheck(_ status: AddressNameValidationStatus, name: String) -> Value {
        var fields: [String: Value] = ["username": .string(name)]
        switch status {
        case .checking: fields["kind"] = "checking"
        case let .invalidFormat(error):
            fields["kind"] = "invalidFormat"
            switch error {
            case .startsWithUnderscore: fields["format"] = "underscoreStart"
            case .endsWithUnderscore: fields["format"] = "underscoreEnd"
            case .startsWithDigit: fields["format"] = "digitStart"
            case .invalidCharacters: fields["format"] = "invalidCharacters"
            case .tooShort: fields["format"] = "tooShort"
            }
        case let .availability(availability):
            fields["kind"] = .string("availability")
            fields["availability"] = project(availability)
        }
        return .record(fields)
    }
    public static func giftCodeRecord(_ info: PremiumGiftCodeInfo) -> Value {
        ["slug": .string(info.slug), "fromPeerId": info.fromPeerId.map { .peerKey($0) } ?? .null, "toPeerId": info.toPeerId.map { .peerKey($0) } ?? .null,
            "messagePeerId": info.messageId.map { .peerKey($0.peerId) } ?? .null,
            "messageId": info.messageId.map { .integer($0.id) } ?? .null, "date": .integer(info.date),
            "months": .integer(info.months), "usedDate": .optionalInt(info.usedDate), "isGiveaway": .bool(info.isGiveaway)]
    }
    public static func connectProxy(_ server: ProxyServerSettings, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        _ = updateProxySettingsInteractively(accountManager: accountManager) { current in
            ProxySettings(enabled: true, servers: current.servers.contains(server) ? current.servers : current.servers + [server], activeServer: server, useForCalls: current.useForCalls)
        }.startStandalone()
    }

    public static func proxyServerRecord(_ server: ProxyServerSettings) -> Value {
        var record: [String: Value] = ["host": .string(server.host), "port": .integer(server.port)]
        switch server.connection {
        case let .socks5(username, password):
            record["kind"] = "socks5"
            record["username"] = username.map(Value.string)
            record["password"] = password.map(Value.string)
        case let .mtp(secret):
            record["kind"] = "mtp"
            record["secret"] = MTProxySecret.parseData(secret).map { .string($0.serializeToString()) }
        case let .web(secret, path):
            record["kind"] = "web"
            record["address"] = server.webProxyAddress.map(Value.string)
            record["secret"] = .string(webProxySecretString(secret))
            record["path"] = .string(path)
        }
        return .record(record)
    }
    static func proxyServer(_ value: Value) -> ProxyServerSettings? {
        guard case let .record(fields) = value, let host = fields["host"]?.asString, let port = fields["port"]?.asInt else { return nil }
        switch fields["kind"]?.asString {
        case "socks5":
            return ProxyServerSettings(host: host, port: Int32(port), connection: .socks5(username: fields["username"]?.asString, password: fields["password"]?.asString))
        case "mtp":
            guard let secret = fields["secret"]?.asString.flatMap(MTProxySecret.parse)?.serialize() else { return nil }
            return ProxyServerSettings(host: host, port: Int32(port), connection: .mtp(secret: secret))
        case "web":
            return ProxyServerSettings(host: host, port: Int32(port), connection: .web(secret: dataWithHexString(fields["secret"]?.asString ?? ""), path: fields["path"]?.asString ?? ""))
        default: return nil
        }
    }
    private func proxyStatus(_ server: ProxyServerSettings) -> Signal<Value, NoError> {
        let settings: MTSocksProxySettings
        switch server.connection {
        case let .socks5(username, password):
            settings = MTSocksProxySettings(ip: server.host, port: UInt16(clamping: server.port), username: username, password: password, secret: nil)
        case let .mtp(secret):
            settings = MTSocksProxySettings(ip: server.host, port: UInt16(clamping: server.port), username: nil, password: nil, secret: secret)
        case .web: return .single(["state": "unavailable"])
        }
        return Signal { [network = engine.account.network] subscriber in
            subscriber.putNext(["state": "checking"])
            let disposable = MTProxyConnectivity.pingProxy(with: network.context, datacenterId: network.datacenterId, settings: settings).start(next: { result in
                if let result = result as? MTProxyConnectivityStatus {
                    subscriber.putNext(result.reachable ? ["state": "available", "seconds": .double(result.roundTripTime)] : ["state": "unavailable"])
                }
            })
            return ActionDisposable { disposable?.dispose() }
        }
    }
}

extension LoomAppDataAccountBackend {
    public func article<State: Codable>(_ type: State.Type, subscribe: @escaping (String, Double, @escaping (Value) -> Void) -> () -> Void) -> (
        String, () -> Void, Signal<InstantViewAppearance, NoError>, (TelegramMediaWebpage) -> Signal<State?, NoError>, (TelegramMediaWebpage) -> Signal<TelegramMediaWebpage, NoError>
    ) {
        let (key, close) = register(\.articles, subscribe)
        return (key, close, ivAppearance(postbox: engine.account.postbox),
                { [engine] in engine.storedArticleState($0.webpageId.id, type) }, { [engine] in actualizedWebpage(account: engine.account, webpage: $0) })
    }
}

private extension TelegramEngine {
    func storedArticleState<State: Codable>(_ id: Int64, _ type: State.Type) -> Signal<State?, NoError> {
        account.postbox.transaction { transaction in
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: id)
            return transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: ApplicationSpecificItemCacheCollectionId.instantPageStoredState, key: key))?.get(type)
        }
    }
    func setSensitiveContent(_ enabled: Bool) {
        _ = updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: enabled).startStandalone()
    }
}

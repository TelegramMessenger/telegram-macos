import Foundation
import LoomCore

public struct LoomSkinManifest: Codable, Equatable {
    public let id, name, author: String
    public let version: Int
    public let release: String
    public let platform: String
    public let extends: String?
    public let contracts: [String: Int]
    public let abstract: Bool
    public let minimumBuild, maximumBuild: Int
    public let minimumLoom, maximumLoom: UInt16

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        author = try container.decode(String.self, forKey: .author)
        if let text = try? container.decode(String.self, forKey: .version) {
            guard let parsed = Self.semver(text) else {
                throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Use a semantic version such as 1.2.0")
            }
            version = parsed.major
            release = text
        } else {
            version = try container.decode(Int.self, forKey: .version)
            release = try container.decodeIfPresent(String.self, forKey: .release) ?? "\(version).0.0"
        }
        platform = try container.decodeIfPresent(String.self, forKey: .platform) ?? "macos"
        extends = try container.decodeIfPresent(String.self, forKey: .extends)
        contracts = try container.decodeIfPresent([String: Int].self, forKey: .contracts) ?? [:]
        abstract = try container.decodeIfPresent(Bool.self, forKey: .abstract) ?? false
        minimumBuild = try container.decode(Int.self, forKey: .minimumBuild)
        maximumBuild = try container.decode(Int.self, forKey: .maximumBuild)
        minimumLoom = try container.decode(UInt16.self, forKey: .minimumLoom)
        maximumLoom = try container.decode(UInt16.self, forKey: .maximumLoom)
    }

    public static func semver(_ text: String) -> (major: Int, minor: Int, patch: Int)? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, text.utf8.count <= 32 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.count <= 6, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        guard numbers.count == 3, numbers[0] > 0 || numbers[1] > 0 || numbers[2] > 0 else { return nil }
        return (numbers[0], numbers[1], numbers[2])
    }
}

public struct LoomSkinTheme: Codable, Equatable {
    public let icons: [String: String]

    public static let roles: Set<String> = ["accent", "accentIcon", "grayIcon", "grayText", "text", "link", "redUI", "greenUI", "accentSelect",
                                            "listGrayText", "darkGrayText", "underSelectedColor", "badge", "badgeMuted"]
}

public struct LoomSkinAsset: Codable {
    public let width: Int
    public let height: Int
    public let rgba: Data
}

public struct LoomSkinStyle: Codable {
    public struct Motion: Codable {
        public static let curves = ["standard", "easeOut", "easeInOut", "desktop", "easeOutCirc"]

        public let duration: Int?
        public let curve: String?
        public let layer, section, sectionShift, header, menuShow, menuHide: Int?
    }

    public struct Titlebar: Codable {
        public let style: String
        public let color, text: String?
        public let unread: Bool?
    }

    public struct Palette: Codable {
        public let day, night: [String: String]?
    }

    public struct ChatHeader: Codable {
        public let layout: String?
        public let avatar: Bool?
        public let panels: String?
    }

    public struct Composer: Codable {
        public let layout, panels: String?
    }

    public struct Menu: Codable {
        public let radius, padding, itemHeight: Int?
        public let day, night, stage: [String: String]?
    }

    public struct Scrollbar: Codable {
        public let width, radius, inset, top, bottom, hoverWidth, hold, fade: Int?
        public let day, night: String?
    }

    public struct Toast: Codable, Equatable {
        public let fadeIn, fadeOut, duration: Int?
    }

    public struct Wallpaper: Codable {
        public let colors: [String]
        public let rotation: Int?
        public let pattern: Bool?
        public let intensity: Int?
    }

    public struct Wallpapers: Codable {
        public let day, night: Wallpaper?
    }

    public struct Presentation: Codable, Equatable {
        public static let kinds: Set<String> = ["modal", "layer", "default"]
        public static let keys: Set<String> = ["kind", "width", "height", "margin", "verticalMargin", "top", "anchor", "animation", "dim"]
        public static let maximumScreens = 64
        public static let pushes = "*"

        public let kind: String
        public let width, height, margin, verticalMargin: Int?
        public let top: [Int]?
        public let anchor, animation, dim: String?

        private enum CodingKeys: String, CodingKey { case kind, width, height, margin, verticalMargin, top, anchor, animation, dim }

        public init(kind: String, width: Int? = nil, height: Int? = nil, margin: Int? = nil, verticalMargin: Int? = nil, top: [Int]? = nil, anchor: String? = nil, animation: String? = nil, dim: String? = nil) {
            self.kind = kind
            self.width = width
            self.height = height
            self.margin = margin
            self.verticalMargin = verticalMargin
            self.top = top
            self.anchor = anchor
            self.animation = animation
            self.dim = dim
        }

        public init(from decoder: Decoder) throws {
            if let kind = try? decoder.singleValueContainer().decode(String.self) {
                self.init(kind: kind)
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(kind: try container.decode(String.self, forKey: .kind), width: try container.decodeIfPresent(Int.self, forKey: .width),
                      height: try container.decodeIfPresent(Int.self, forKey: .height), margin: try container.decodeIfPresent(Int.self, forKey: .margin),
                      verticalMargin: try container.decodeIfPresent(Int.self, forKey: .verticalMargin), top: try container.decodeIfPresent([Int].self, forKey: .top),
                      anchor: try container.decodeIfPresent(String.self, forKey: .anchor), animation: try container.decodeIfPresent(String.self, forKey: .animation),
                      dim: try container.decodeIfPresent(String.self, forKey: .dim))
        }

        public func encode(to encoder: Encoder) throws {
            guard width != nil || height != nil || margin != nil || verticalMargin != nil || top != nil || anchor != nil || animation != nil || dim != nil else {
                var container = encoder.singleValueContainer()
                try container.encode(kind)
                return
            }
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(kind, forKey: .kind)
            try container.encodeIfPresent(width, forKey: .width)
            try container.encodeIfPresent(height, forKey: .height)
            try container.encodeIfPresent(margin, forKey: .margin)
            try container.encodeIfPresent(verticalMargin, forKey: .verticalMargin)
            try container.encodeIfPresent(top, forKey: .top)
            try container.encodeIfPresent(anchor, forKey: .anchor)
            try container.encodeIfPresent(animation, forKey: .animation)
            try container.encodeIfPresent(dim, forKey: .dim)
        }

        public var record: Value {
            var fields = LoomRecord()
            fields["kind"] = .string(kind)
            if let width { fields["width"] = .int(width) }
            if let height { fields["height"] = .int(height) }
            if let margin { fields["margin"] = .int(margin) }
            if let verticalMargin { fields["verticalMargin"] = .int(verticalMargin) }
            if let top { fields["top"] = .list(top.map { .int($0) }) }
            if let anchor { fields["anchor"] = .string(anchor) }
            if let animation { fields["animation"] = .string(animation) }
            if let dim { fields["dim"] = .string(dim) }
            return .record(fields)
        }

        public var isValid: Bool {
            let topValid = top.map { $0.count == 3 && (1...120).contains($0[0]) && (0...120).contains($0[1]) && ($0[1]...120).contains($0[2]) } ?? true
            return Self.kinds.contains(kind) && (240...720).contains(width ?? 392) && (240...1200).contains(height ?? 700)
                && (0...120).contains(margin ?? 48) && (0...120).contains(verticalMargin ?? 28) && topValid
                && ["top", "bottom"].contains(anchor ?? "top") && ["slide", "fade"].contains(animation ?? "slide")
                && (dim.map { [9, 19].contains($0.utf8.count) && $0.split(separator: "|").allSatisfy { $0.utf8.count == 9 && LoomSkinPackage.isPaletteColor(String($0)) } } ?? true)
        }
    }

    public let titlebar: Titlebar?
    public let fontFamily: String?
    public let palette: Palette?
    public let accents: [String: [String]]?
    public let presentations: [String: Presentation]?
    public let motion: Motion?
    public let tokens: [String: Int]?
    public let day, night: [String: String]?
    public let glass, sidebar, folders: String?
    public let foldersWidth, sidebarWidth: Int?
    public let bubbles: Bool?
    public let bubbleTail: String?
    public let settingsOrder: [String]?
    public let chatHeader: ChatHeader?
    public let composer: Composer?
    public let menu: Menu?
    public let scrollbar: Scrollbar?
    public let wallpaper: Wallpapers?
    public let tabBar, chatListButtons, modal: String?
    public let toast: Toast?

    public static let fontFamilies: Set<String> = ["system", "rounded", "serif", "monospaced", "helveticaNeue", "avenirNext", "openSans"]
}

public struct LoomSkinPackage: Codable {
    public static let formatVersion = 2
    public static let formatVersions: ClosedRange<Int> = 1...2
    public static let chainMagic = Data("TGSKINCHAIN1\n".utf8)
    public static let needsParent = "needs-parent:"

    @_spi(CompilerService) public static func isValidID(_ id: String) -> Bool { LoomScreenID.isValid(id) }

    public static func chain(_ layers: [(bytes: Data, official: Bool)]) throws -> Data {
        struct Layer: Codable { let bytes: Data; let official: Bool }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return chainMagic + (try encoder.encode(layers.map { Layer(bytes: $0.bytes, official: $0.official) }))
    }

    public static func missingParent(_ error: Error) -> String? {
        let text = String(describing: error)
        guard let range = text.range(of: needsParent) else { return nil }
        let id = String(text[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" })
        return LoomScreenID.isValid(id) ? id : nil
    }
    public static let maxInput = LoomCompilerXPCInterface.maximumSkinBytes
    public static let maxChainInput = LoomCompilerXPCInterface.maximumSkinChainBytes
    public static let maxReply = LoomCompilerXPCInterface.maximumSkinReplyBytes
    public static let maxComponents = 2048
    public static let maxSourceBytes = 128 << 10
    public static let maxCheckSteps = 6_000_000
    public let manifest: LoomSkinManifest
    public var style: LoomSkinStyle?
    public let assets: [String: LoomSkinAsset]
    public let slots: [String: String]
    public let prelude, protectedPrelude: String?
    public let replacements: [String: Data]
    public let screens: [String: Data]
    public let failures: [String: String]
    public let chain: [String]
    public let theme: LoomSkinTheme?
    public let implementations: [String: String]?
    public let icons: Data?
    public let probes: Int?

    @_spi(CompilerService) public init(manifest: LoomSkinManifest, style: LoomSkinStyle?, assets: [String: LoomSkinAsset], slots: [String: String], prelude: String?,
                                       protectedPrelude: String? = nil, replacements: [String: Data], screens: [String: Data], failures: [String: String],
                                       chain: [String] = [], theme: LoomSkinTheme? = nil, implementations: [String: String]? = nil, icons: Data? = nil, probes: Int? = nil) {
        self.manifest = manifest
        self.style = style
        self.assets = assets
        self.slots = slots
        self.prelude = prelude
        self.protectedPrelude = protectedPrelude
        self.replacements = replacements
        self.screens = screens
        self.failures = failures
        self.chain = chain.isEmpty ? [manifest.id] : chain
        self.theme = theme
        self.implementations = implementations
        self.icons = icons
        self.probes = probes
    }

    public static func compiled(_ reply: Data, build: Int) throws -> LoomSkinPackage {
        guard reply.count <= maxReply else { throw LoomCompilationFailure(message: "Invalid skin response") }
        let result = try PropertyListDecoder().decode(LoomSkinPackage.self, from: reply).sharingPreludes
        try result.validate(build: build)
        return result
    }

    public static let ranges = [
        "windowControlsInset": 64...128, "windowControlsX": 0...36, "windowControlsY": 0...18,
        "panelControlsX": 0...36, "panelControlsY": 0...18,
        "navigationDepth": 1...8, "modalShadowRadius": 0...48, "modalShadowOpacity": 0...80,
        "navigationBarHeight": 40...100, "navigationContentInset": 0...100, "navigationDuration": 1...600,
        "navigationGlassShadow": 0...1, "navigationGlassBorder": 0...1, "navigationGlassTint": 0...60,
        "modalBorderOpacity": 0...60, "modalCancelOpacity": 0...40, "modalHighlightOpacity": 0...60,
        "modalSourceCoverage": 50...100, "modalFadeFrequency": 15...40, "modalFadeDamping": 80...120, "modalMorphCornerRadius": 0...36,
        "modalButtonSize": 24...48, "modalDimOpacity": 0...90,
        "pagerDuration": 1...600, "modalResize": 1...600, "modalDismiss": 1...600, "modalFade": 1...600,
        "modalLiftDuration": 1...600, "modalStartOpacity": 0...100, "modalStartScale": 1...100,
        "modalSpring": 1...600, "modalExpand": 1...600, "modalReveal": 1...600, "modalLift": 0...240,
        "focusPulse": 1...1000, "patternSpawn": 1...1000, "patternScale": 50...150, "patternFade": 1...600, "handoffFade": 1...600,
        "morphFade": 1...600,
        "qrFade": 1...600,
        "qrReveal": 1...1500,
        "navigationCornerRadius": 0...36, "splitHandleWidth": 6...24, "splitContentMinimum": 240...600,
        "splitOverlayInset": 24...120, "splitCollapseWidth": 48...200, "splitParallax": 0...100,
        "splitSlide": 1...600, "splitReplace": 1...600, "splitDim": 0...80,
        "pageInset": 0...48, "infoInset": 0...48, "rowInset": 0...40, "headerInset": 0...88,
        "sectionGap": 0...60, "listRowHeight": 32...72, "cardCornerRadius": 0...36, "newsInterestLeading": 0...24, "newsInterestSemibold": 0...1, "newsInterestGap": 0...24, "newsRowInset": 0...32, "newsRowRuleEnd": 0...32, "newsRowPadding": 0...32, "newsRowMargin": 0...24, "newsRowSpacing": 0...16, "newsAuthorGap": 0...24, "newsThumbGap": 0...32, "newsPreviewLines": 1...3, "newsThumbSize": 0...120,
        "pickerRowHeight": 32...72, "pickerRowPhoto": 24...56, "pickerRowInset": 0...24, "pickerHeadingHeight": 0...48, "pickerSearchHeight": 24...40, "pickerSearchTop": 0...24, "pickerSearchBottom": 0...24, "pickerTabWidth": 28...48, "pickerTabsInset": 0...12, "pickerMoreHeight": 0...40, "menuIconGap": 4...24, "menuReaderPhoto": 18...40, "menuReadersPhoto": 18...28, "menuReadersStep": 10...28, "tooltipPadH": 2...24, "tooltipPadV": 0...16, "tooltipGap": 0...24, "tooltipEdge": 0...40, "profileCardWidth": 320...1600, "profileCardRadius": 0...36, "profileColoredBody": 0...1,
        "profileValueLeading": 0...100, "alertShowsAppName": 0...1, "profileValueSize": 10...24, "profileCompactHeader": 0...1, "storyFilesFirst": 0...1, "profileAvatarSize": 60...120, "profileMediaList": 0...1, "fileRowPhoto": 32...80, "fileRowGap": 4...24, "fileRowTop": 0...20, "fileRowBottom": 0...20, "fileRowTitleTop": 0...12, "fileRowDate": 0...1, "memberRowHeight": 48...80, "memberPhoto": 32...56, "memberRowInset": 8...28, "memberRowGap": 8...24, "memberHeaderHeight": 48...72, "memberHeaderIcon": 20...40, "profileFieldLayout": 0...1, "profileContactDialog": 0...1, "profileGiftGlass": 0...1, "walletCardFlight": 0...1, "walletCardInset": 0...80, "walletCardFold": 0...1, "walletActionInset": 0...80, "walletRowInset": 8...30, "walletRowAvatar": 32...48, "walletRowText": 12...15, "walletRowGap": 0...6, "giftDetailWidth": 0...480, "modalCloseTrailing": 0...1, "toastMeasureInWindow": 0...1, "chatStackBack": 0...1, "messageMenuLayout": 0...1, "compactPlayer": 0...1, "chatDateCalendar": 0...1, "datePillFullWidth": 0...1, "messageShareAlways": 0...1, "datePillFullDate": 0...1, "folderSettingsLayout": 0...1, "proxySettingsLayout": 0...1, "languagePackLayout": 0...1, "accountInfoLayout": 0...1, "dataStorageLayout": 0...1, "notificationSettingsLayout": 0...1, "mediaSendDialog": 0...1,
        "fontSize": 11...20, "rowFontSize": 12...22, "density": 80...125,
        "viewerControlsHeight": 120...200, "viewerContentInset": 54...200, "viewerFade": 0...500, "viewerDirect": 0...1, "viewerArrowReach": 60...120, "viewerThumbWidth": 24...80, "viewerThumbGap": 0...12, "viewerThumbRoom": 0...24,
        "viewerIdleDelay": 0...10000, "viewerHideDuration": 0...1000, "viewerShowDuration": 0...1000,
        "viewerBackdropWhite": 0...255, "viewerBackdropAlpha": 128...255,
        "menuStartWidth": 0...100, "menuStartHeight": 0...100, "menuStartOpacity": 0...100, "menuFadeBand": 0...100, "menuRim": 0...1, "menuConsumeOutsideClick": 0...1, "menuAtPointer": 0...1, "menuKeyboardSubmenus": 0...1, "menuFolderMaxHeight": 100...600, "buttonPointer": 0...1, "buttonFeedback": 0...1, "buttonHoverFallback": 0...1, "buttonPressScale": 0...1,
        "menuWidthDuration": 1...100, "menuHeightDuration": 1...100, "menuOpacityDuration": 1...100,
        "storyStripHeight": 60...100, "storyStripCompactHeight": 24...44, "storyStripPhoto": 32...56,
        "storyStripCompactPhoto": 16...28, "storyStripStep": 12...24, "storyStripGap": 4...24,
        "storyStripLeading": 0...24, "storyStripPhotoTop": 3...16, "storyStripTitleTop": 42...76,
        "storyStripTitleSize": 9...14, "storyStripExtra": 0...14,
        "searchTabsHeight": 28...44, "chatRowHeight": 48...84, "chatRowForumHeight": 48...120, "chatRowTaggedHeight": 48...100, "forumRailWidth": 64...96, "forumBarHeight": 40...80, "chatTopicRowHeight": 40...84, "chatTopicIcon": 16...48, "chatTopicTextLeading": 28...100, "chatArchiveBarHeight": 24...60, "searchOverlay": 0...1, "searchSectionHeight": 16...40, "searchRowHeight": 40...72, "searchPhoto": 28...56, "searchTopPeersHeight": 60...100, "searchTopPeerPhoto": 32...56, "bubbleRadius": 0...24, "bubbleRadiusSmall": 0...24, "bubbleLinkUnderline": 0...1, "bubblePadding": 4...24,
        "chatHeaderHeight": 40...80, "composerHeight": 40...80, "historyInset": 0...32,
        "modalCornerRadius": 0...24, "modalHeaderHeight": 40...72, "modalFooterHeight": 44...72, "alertWidth": 280...480, "alertOptionsWidth": 280...560, "chatNameFontSize": 11...18, "metaFontSize": 9...16, "nameFontWeight": 400...700, "channelPostName": 0...1,
        "headerTitleLeading": 0...1, "archiveSearch": 0...1, "dockedBars": 0...1, "topicColumnWidth": 56...120, "scrollButtonDistance": 80...1000, "scrollButtonRight": 0...40, "scrollButtonBottom": 0...40, "scrollButtonStep": 44...80, "bubbleCodeColor": 0...1,
        "allChatsUnread": 0...1, "chatListBarHeight": 0...80, "chatListSearchHeight": 24...48, "chatListSearchInset": 0...24, "chatListSearchLead": 30...80, "chatHeaderSearchFirst": 0...1, "chatHeaderStartsCall": 0...1,
        "headerIconOpacity": 0...100, "headerTitleX": 0...40, "headerTitleTop": 0...40, "headerStatusTop": 0...40, "headerMenuOverlap": 0...10, "peerSidebarWidth": 292...392, "pinnedContentInset": 8...40,
        "storiesCollapsedSize": 16...40, "storiesCollapsedShift": 8...24, "storiesCollapsedMax": 1...5, "storiesBelowSearch": 0...1,
        "chatRowAvatar": 28...64, "chatRowTextLeading": 40...100, "chatRowTitleTop": 0...30, "chatRowTextTop": 16...50, "drawerWidth": 200...360,
        "chatRowDraftDetails": 0...1, "chatRowSenderAvatar": 0...1, "chatRowPostAuthor": 0...1, "chatRowMarkGap": 0...12, "chatRowMentionShift": 0...12, "chatRowTopicPitch": 16...30, "chatRowTopicIconSpaces": 1...4, "chatRowTopicIconShift": 0...8, "chatRowTypingLift": 0...6, "searchMessageHeight": 40...90,
        "pinnedPanelHeight": 32...64, "pinnedButtonHeight": 0...36, "callPanelHeight": 32...64, "requestsPanelHeight": 28...64, "translatePanelHeight": 28...64,
        "callBarHeight": 32...48, "callBarInset": 0...16,
        "composerEdge": 0...24, "composerGap": 0...20, "composerTextInset": 0...24, "composerSendAsGap": 0...16, "composerRule": 0...2, "composerIconOpacity": 0...100,
        "composerBotMenuHeight": 24...40, "composerBotMenuInset": 0...16, "composerBotMenuGap": 0...16, "composerBotMenuPadding": 16...64, "replyKeyHeight": 28...48, "replyKeyGap": 0...12, "replyKeyFont": 11...17, "replyKeyPadding": 0...16, "paidStarSize": 8...24,
        "emojiPanelWidth": 280...480, "emojiPanelMinHeight": 200...640, "emojiPanelMaxHeight": 300...900, "emojiPanelHeightRatio": 30...100,
        "emojiPanelOverhang": -40...80, "emojiPanelGap": -40...40, "emojiPanelReveal": 0...1, "emojiSidebarInset": 0...16, "emojiCellWidth": 30...64, "emojiCellHeight": 30...64, "emojiGridInset": 0...24, "stickerCellSize": 0...120,
        "bubbleMaxWidth": 320...600, "avatarColumn": 28...56, "historyWideWidth": 0...1600, "historyColumn": 0...1200, "servicePill": 0...1, "servicePillHorizontalInset": 4...20, "forwardHeaderAccent": 0...1, "reactionFileTint": 0...1, "reactionIcon": 14...24, "reactionLeading": 2...16, "reactionTrailing": 2...16, "reactionPadding": 1...8, "reactionCounterGap": 0...10,
        "reactionGap": 0...12, "reactionAvatarStep": 8...20, "reactionOutset": 0...8, "servicePhotoSize": 60...240, "linkCardPadding": 0...8, "quoteRadius": 0...10, "serviceTopMargin": 0...20, "inlineButtonHeight": 28...44, "inlineButtonInset": 2...16, "dateRowHeight": 24...48, "datePillTop": 0...20, "datePillBottomInset": 0...20, "unreadRowHeight": 24...64, "historyBottomInset": 0...40, "suggestionsLayout": 0...1, "pickerLayout": 0...1,
        "statusGap": 0...12, "statusIconGap": 0...12, "statusViewsGap": 0...16, "statusIconRise": 0...6, "selectionInHeader": 0...1, "searchInHeader": 0...1, "chatThemePanelHeight": 160...320, "chatThemePreviewWidth": 60...120, "chatThemePreviewHeight": 60...140, "groupNamePalette": 0...1, "themePreviewHeight": 55...120, "similarChannelsLayout": 0...1, "callWindowLayout": 0...1, "authLayout": 0...1,
        "bubbleGap": 2...16, "bubbleGroupGap": 2...32, "avatarSize": 24...48, "avatarLeft": 0...32, "avatarLift": 0...8,
        "fileButton": 32...56, "fileButtonGap": 4...20, "wideAvatars": 0...2,
        "visibilityIcon": 12...22, "visibilityInset": 0...12, "visibilityGap": 0...10, "visibilityHeight": 16...32,
        "visibilityBottom": 0...16, "visibilityFont": 11...16, "visibilityWeight": 500...600,
        "pollMaxWidth": 240...440, "pollAnswerLeading": 40...56, "pollAnswerTrailing": 12...48,
        "pollAnswerPadding": 8...28, "pollAnswerMinimum": 32...56, "pollMediaReserve": 42...64,
        "pollMediaPadding": 8...24, "pollMediaMinimum": 44...60, "pollMediaHeight": 100...240,
        "pollBarHeight": 3...8, "pollVoterSize": 14...20, "pollVoterStep": 10...18,
        "photoBubbleMinimum": 100...240, "photoMinimumHeight": 40...160, "videoMaxWidth": 240...480, "mediaAdaptiveWidth": 0...1,
        "mediaCornerInset": 0...3, "mediaDateGap": 4...24, "mediaCaptionGap": 4...16, "mediaReactionGap": 0...16, "stickerReactionGap": 0...16, "bareMediaReactionGap": 0...16,
        "mediaOverlayInset": 0...16, "albumMaxWidth": 240...480, "albumMaxHeight": 240...480, "albumGap": 0...8, "albumBareGap": 0...8,
        "mediaMaxSize": 240...480, "stickerSize": 128...320, "roundVideoSize": 160...360,
        "commentsTextWidthInset": 0...80, "commentsRowHeight": 24...64, "servicePillVerticalInset": 0...10,
        "bubbleEmptySpacerHeight": 0...80, "plainEmptySpacerHeight": 0...80,
        "unreadHorizontalInset": 0...36, "unreadVerticalInset": 0...10, "unreadRadius": 0...32,
        "serviceBubbleInset": 0...160, "serviceActionInset": 0...80, "serviceListInset": 0...120,
        "serviceProfileInset": 0...120, "serviceTopicInset": 0...160, "serviceListWidth": 320...1600,
        "serviceVerticalTopicOffset": 0...80, "serviceReactionWidth": 160...600, "serviceTextTop": 0...20,
        "serviceWalletOverlap": 0...16, "serviceWalletBottom": 0...32,
        "userInfoCardWidth": 200...480, "userInfoCardHeightInset": 0...12, "userInfoRowFooterSpace": 14...48,
        "userInfoSectionInset": 2...20, "userInfoAttributeSpacing": 0...16, "userInfoRadius": 0...36,
        "userInfoTitleFont": 12...24, "userInfoFont": 11...20,
        "historyHeaderFont": 11...20, "newThreadTitleFont": 11...24,
        "repliesTopInset": 0...48, "repliesBottomInset": 0...48, "repliesHorizontalInset": 0...64, "repliesMaximumWidth": 160...960,
        "repliesContentHorizontalInset": 0...40, "repliesContentVerticalInset": 0...40, "repliesCornerRadius": 0...36,
        "newThreadCardWidth": 160...400, "newThreadContentInset": 0...48, "newThreadRadius": 0...36,
        "commentsHeight": 32...56, "commentsAvatar": 16...32, "commentsAvatarStep": 8...32, "commentsAvatarCut": 0...8, "groupWindow": 60...3600, "groupRoundVideos": 0...1, "selectionCheckBottom": 0...20, "selectionCheckOffset": 0...60,
        "replyThumbnailSize": 18...36, "replyThumbnailLeft": 4...20, "replyThumbnailGap": 2...12,
        "replyThumbnailTop": 0...8, "replyThumbnailRadius": 0...8,
        "replyLeadingInset": 4...20, "replyTrailingInset": 2...16, "replyVerticalInset": 0...8, "replyMinimumHeight": 30...48
    ]

    public static let maxThemeKeys = 96
    public static let translucentThemeKeys: Set<String> = ["shadowLine", "dangerHover", "toast", "serviceBackground"]

    public static let menuRanges = ["radius": 0...16, "padding": 0...16, "itemHeight": 22...44]
    public static let scrollbarRanges = ["width": 2...12, "radius": 0...6, "inset": 0...8, "top": 0...16, "bottom": 0...16, "hoverWidth": 2...12, "hold": 300...5000, "fade": 0...1000]
    public static let toastRanges = ["fadeIn": 0...1000, "fadeOut": 0...2000, "duration": 1000...10000]
    public static let motionRanges = ["duration": 0...350, "layer": 0...600, "section": 0...600, "sectionShift": 0...400, "header": 0...600, "menuShow": 0...600, "menuHide": 0...600]
    public static let menuColors: Set<String> = ["background", "separator", "text", "icon", "hover"]

    public static let paletteKeys: Set<String> = [
        "basicAccent", "background", "text", "grayText", "link", "accent", "redUI", "greenUI", "blackTransparent", "grayTransparent", "grayUI", "darkGrayText",
        "accentSelect", "selectText", "border", "grayBackground", "grayForeground", "grayIcon", "accentIcon", "badgeMuted", "badge", "indicatorColor", "selectMessage",
        "monospacedPre", "monospacedCode", "monospacedPreBubble_incoming", "monospacedPreBubble_outgoing", "monospacedCodeBubble_incoming", "monospacedCodeBubble_outgoing",
        "selectTextBubble_incoming", "selectTextBubble_outgoing", "bubbleBackground_incoming", "bubbleBackground_outgoing", "bubbleBorder_incoming", "bubbleBorder_outgoing",
        "grayTextBubble_incoming", "grayTextBubble_outgoing", "grayIconBubble_incoming", "grayIconBubble_outgoing", "accentIconBubble_incoming", "accentIconBubble_outgoing",
        "linkBubble_incoming", "linkBubble_outgoing", "textBubble_incoming", "textBubble_outgoing", "selectMessageBubble",
        "fileActivityBackground", "fileActivityForeground", "fileActivityBackgroundBubble_incoming", "fileActivityBackgroundBubble_outgoing", "fileActivityForegroundBubble_incoming", "fileActivityForegroundBubble_outgoing",
        "waveformBackground", "waveformForeground", "waveformBackgroundBubble_incoming", "waveformBackgroundBubble_outgoing", "waveformForegroundBubble_incoming", "waveformForegroundBubble_outgoing",
        "webPreviewActivity", "webPreviewActivityBubble_incoming", "webPreviewActivityBubble_outgoing", "redBubble_incoming", "redBubble_outgoing", "greenBubble_incoming", "greenBubble_outgoing",
        "chatReplyTitle", "chatReplyTextEnabled", "chatReplyTextDisabled", "chatReplyTitleBubble_incoming", "chatReplyTitleBubble_outgoing",
        "chatReplyTextEnabledBubble_incoming", "chatReplyTextEnabledBubble_outgoing", "chatReplyTextDisabledBubble_incoming", "chatReplyTextDisabledBubble_outgoing",
        "groupPeerNameRed", "groupPeerNameOrange", "groupPeerNameViolet", "groupPeerNameGreen", "groupPeerNameCyan", "groupPeerNameLightBlue", "groupPeerNameBlue",
        "peerAvatarRedTop", "peerAvatarRedBottom", "peerAvatarOrangeTop", "peerAvatarOrangeBottom", "peerAvatarVioletTop", "peerAvatarVioletBottom",
        "peerAvatarGreenTop", "peerAvatarGreenBottom", "peerAvatarCyanTop", "peerAvatarCyanBottom", "peerAvatarBlueTop", "peerAvatarBlueBottom", "peerAvatarPinkTop", "peerAvatarPinkBottom",
        "bubbleBackgroundHighlight_incoming", "bubbleBackgroundHighlight_outgoing", "chatDateActive", "chatDateText",
        "revealAction_neutral1_background", "revealAction_neutral1_foreground", "revealAction_neutral2_background", "revealAction_neutral2_foreground",
        "revealAction_destructive_background", "revealAction_destructive_foreground", "revealAction_constructive_background", "revealAction_constructive_foreground",
        "revealAction_accent_background", "revealAction_accent_foreground", "revealAction_warning_background", "revealAction_warning_foreground",
        "revealAction_inactive_background", "revealAction_inactive_foreground",
        "chatBackground", "listBackground", "listGrayText", "grayHighlight", "focusAnimationColor", "premium", "vibrant"
    ]

    public var preview: Value { Self.preview(style) }

    public static func preview(_ style: LoomSkinStyle?) -> Value {
        func pick(_ colors: [String: String]?, _ keys: [String]) -> Value {
            var fields = LoomRecord()
            for key in keys {
                if let value = colors?[key], isPaletteColor(value) { fields[key] = .string(value) }
            }
            return .record(fields)
        }
        func look(_ colors: [String: String]?, _ palette: [String: String]?, _ wallpaper: LoomSkinStyle.Wallpaper?) -> Value {
            ["colors": pick(colors, ["background", "card", "accent", "separator", "secondary"]),
             "palette": pick(palette, ["bubbleBackground_incoming", "bubbleBackground_outgoing", "bubbleBorder_incoming", "bubbleBorder_outgoing", "chatBackground"]),
             "wallpaper": .list((wallpaper?.colors ?? []).filter(isPaletteColor).prefix(4).map(Value.string)),
             "rotation": .int(wallpaper?.rotation ?? 0)]
        }
        return ["day": look(style?.day, style?.palette?.day, style?.wallpaper?.day),
                "night": look(style?.night, style?.palette?.night, style?.wallpaper?.night),
                "bubbleRadius": style?.tokens?["bubbleRadius"].map(Value.int) ?? .null]
    }

    public static func isPaletteColor(_ value: String) -> Bool {
        let digits = value.utf8.dropFirst()
        return value.utf8.first == UInt8(ascii: "#") && (digits.count == 6 || digits.count == 8) &&
            digits.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    public func validate(build: Int, manifest checked: LoomSkinManifest? = nil) throws {
        let info = checked ?? manifest
        func label(_ string: String) -> Bool {
            (1...100).contains(string.utf8.count) && !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            string.rangeOfCharacter(from: .controlCharacters) == nil
        }
        let valid = LoomScreenID.isValid
        guard valid(info.id), info.id.lowercased() == info.id, !["builtin", "add"].contains(info.id), label(info.name), label(info.author),
              info.version >= 0, LoomSkinManifest.semver(info.release) != nil, info.minimumBuild >= 0,
              info.extends.map({ valid($0) && $0 != info.id }) ?? true else {
            throw LoomCompilationFailure(message: "Use a lowercase skin id, a short name and author, a semantic version and a different parent id.")
        }
        guard info.contracts.count <= Self.maxComponents else {
            throw LoomCompilationFailure(message: "Name at most \(Self.maxComponents) contract versions in manifest.contracts.")
        }
        guard info.platform == "macos" else {
            throw LoomCompilationFailure(message: "Incompatible skin. It is made for \(info.platform.prefix(16)); this app is macos.")
        }
        if let icons = theme?.icons {
            guard icons.count <= 256, icons.allSatisfy({ valid($0.key) && LoomSkinTheme.roles.contains($0.value) }) else {
                throw LoomCompilationFailure(message: "Map theme.icons keys to a role: \(LoomSkinTheme.roles.sorted().joined(separator: ", ")).")
            }
        }
        guard info.minimumBuild <= build, build <= info.maximumBuild,
              info.minimumLoom <= Document.formatVersion, Document.formatVersion <= info.maximumLoom else {
            throw LoomCompilationFailure(message: "Incompatible skin. Requires Telegram build \(info.minimumBuild)–\(info.maximumBuild) and Loom \(info.minimumLoom)–\(info.maximumLoom). Installed build \(build), Loom \(Document.formatVersion). Get an updated skin.")
        }
        for (key, value) in style?.tokens ?? [:] {
            guard let range = Self.ranges[key] else { throw LoomCompilationFailure(message: "Remove unknown token \(key). See loom_docs telegram-skins.") }
            guard range.contains(value) else { throw LoomCompilationFailure(message: "Set tokens.\(key) to an integer in \(range).") }
        }
        if let bar = style?.titlebar {
            guard ["system", "filled"].contains(bar.style), valid(bar.color ?? "card"),
                  ["Telegram", "Telegram Desktop"].contains(bar.text ?? "Telegram") else {
                throw LoomCompilationFailure(message: "Use a system or filled titlebar, a palette key and Telegram or Telegram Desktop as text.")
            }
        }
        guard LoomSkinStyle.fontFamilies.contains(style?.fontFamily ?? "system") else {
            throw LoomCompilationFailure(message: "Use fontFamily \(LoomSkinStyle.fontFamilies.sorted().joined(separator: ", ")).")
        }
        let presentations = style?.presentations ?? [:]
        guard presentations.count <= LoomSkinStyle.Presentation.maximumScreens,
              presentations.allSatisfy({ ($0.key == LoomSkinStyle.Presentation.pushes || LoomScreenID.isValid($0.key)) && $0.value.isValid }) else {
            throw LoomCompilationFailure(message: "Key presentations by screen id or \"*\" for every screen pushed into the main column, at most \(LoomSkinStyle.Presentation.maximumScreens), each modal, default or a record (kind modal or layer, width 240–720, height 240–1200, margin and verticalMargin 0–120, top [ratio, min, max], anchor top or bottom, animation slide or fade, dim #RRGGBBAA).")
        }
        if let motion = style?.motion {
            let values = ["duration": motion.duration, "layer": motion.layer, "section": motion.section, "sectionShift": motion.sectionShift, "header": motion.header, "menuShow": motion.menuShow, "menuHide": motion.menuHide]
            guard values.allSatisfy({ key, value in value.map { Self.motionRanges[key]?.contains($0) == true } ?? true }),
                  LoomSkinStyle.Motion.curves.contains(motion.curve ?? "standard") else {
                throw LoomCompilationFailure(message: "Use motion.duration 0–350 ms, motion.layer, motion.section, motion.header, motion.menuShow and motion.menuHide 0–600 ms, motion.sectionShift 0–400 and curve standard, easeOut, easeInOut, desktop or easeOutCirc.")
            }
        }
        guard ["ios", "tdesktop", "none"].contains(style?.bubbleTail ?? "ios") else {
            throw LoomCompilationFailure(message: "Use bubbleTail ios, tdesktop or none.")
        }
        guard ["chrome", "flat", "classic", "default"].contains(style?.glass ?? "default"),
              ["leading", "trailing"].contains(style?.sidebar ?? "leading"),
              ["leading", "trailing"].contains(style?.folders ?? "leading"),
              (48...160).contains(style?.foldersWidth ?? 90), (240...480).contains(style?.sidebarWidth ?? 320) else {
            throw LoomCompilationFailure(message: "Unsupported skin style or size")
        }
        if let order = style?.settingsOrder {
            let allowed: Set<String> = ["general", "notifications", "privacy", "data", "sessions", "appearance", "language", "stickers", "filters"]
            guard order.count == allowed.count, Set(order) == allowed else {
                throw LoomCompilationFailure(message: "Expected all settings sections exactly once")
            }
        }
        try validateChrome()
        for palette in [style?.palette?.day, style?.palette?.night].compactMap({ $0 }) {
            guard palette.allSatisfy({ Self.paletteKeys.contains($0.key) && Self.isPaletteColor($0.value) }) else {
                throw LoomCompilationFailure(message: "Use palette keys from loom_docs telegram-skins with #RRGGBB or #RRGGBBAA colours.")
            }
        }
        for palette in [style?.day, style?.night].compactMap({ $0 }) {
            guard palette.count <= Self.maxThemeKeys, palette.allSatisfy({ key, value in
                valid(key) && Self.isPaletteColor(value) && (value.utf8.count == 7 || Self.translucentThemeKeys.contains(key))
            }) else {
                throw LoomCompilationFailure(message: "Use up to \(Self.maxThemeKeys) theme keys per theme with #RRGGBB colours; only \(Self.translucentThemeKeys.sorted().joined(separator: ", ")) take #RRGGBBAA.")
            }
        }
        guard assets.count <= 32, assets.allSatisfy({ key, asset in
            valid(key) && (1...256).contains(asset.width) && (1...256).contains(asset.height) &&
            asset.rgba.count == asset.width * asset.height * 4
        }), assets.values.reduce(0, { $0 + $1.rgba.count }) <= 1 << 20 else {
            throw LoomCompilationFailure(message: "Invalid RGBA skin assets")
        }
        guard (icons?.count ?? 0) <= LoomVectorTable.maxIconSetBytes else {
            throw LoomCompilationFailure(message: "Simplify the skin icons.")
        }
        guard screens.count + replacements.count <= 32, failures.count <= 2 * Self.maxComponents + LoomVectorTable.maxIconSetEntries,
              (prelude?.utf8.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes,
              slots.keys.allSatisfy({ ["chatList.leading", "settings"].contains($0) }),
              slots.values.allSatisfy(valid), Set(screens.keys).isDisjoint(with: replacements.keys),
              [screens, replacements].allSatisfy({ $0.allSatisfy { valid($0.key) && $0.value.count <= 512 << 10 } }) else {
            throw LoomCompilationFailure(message: "Invalid skin screen or slot")
        }
    }

    private func validateChrome() throws {
        guard ["floating", "hidden"].contains(style?.tabBar ?? "floating") else {
            throw LoomCompilationFailure(message: "Use tabBar floating or hidden.")
        }
        guard ["search", "title", "sidebar"].contains(style?.chatListButtons ?? "search") else {
            throw LoomCompilationFailure(message: "Use chatListButtons search, title or sidebar.")
        }
        guard ["default", "box"].contains(style?.modal ?? "default") else {
            throw LoomCompilationFailure(message: "Use modal default or box.")
        }
        if let header = style?.chatHeader {
            guard ["bubbles", "bar"].contains(header.layout ?? "bubbles"), ["bubbles", "bar"].contains(header.panels ?? "bubbles") else {
                throw LoomCompilationFailure(message: "Use chatHeader.layout and chatHeader.panels bubbles or bar and a boolean chatHeader.avatar.")
            }
        }
        if let composer = style?.composer {
            guard ["bubbles", "bar"].contains(composer.layout ?? "bubbles"), ["bubbles", "bar"].contains(composer.panels ?? "bubbles") else {
                throw LoomCompilationFailure(message: "Use composer.layout and composer.panels bubbles or bar.")
            }
        }
        if let menu = style?.menu {
            let values = ["radius": menu.radius, "padding": menu.padding, "itemHeight": menu.itemHeight]
            guard values.allSatisfy({ key, value in value.map { Self.menuRanges[key]?.contains($0) == true } ?? true }),
                  menu.day?["hover"] == nil, menu.night?["hover"] == nil, [menu.day, menu.night, menu.stage].allSatisfy({ ($0 ?? [:]).allSatisfy { Self.menuColors.contains($0.key) && Self.isPaletteColor($0.value) } }) else {
                throw LoomCompilationFailure(message: "Use menu.radius 0–16, menu.padding 0–16, menu.itemHeight 22–44 and day, night or stage background, separator, text and icon as #RRGGBB or #RRGGBBAA; stage also takes hover.")
            }
        }
        if let bar = style?.scrollbar {
            let values = ["width": bar.width, "radius": bar.radius, "inset": bar.inset, "top": bar.top, "bottom": bar.bottom, "hoverWidth": bar.hoverWidth, "hold": bar.hold, "fade": bar.fade]
            guard values.allSatisfy({ key, value in value.map { Self.scrollbarRanges[key]?.contains($0) == true } ?? true }),
                  [bar.day, bar.night].allSatisfy({ $0.map(Self.isPaletteColor) ?? true }) else {
                throw LoomCompilationFailure(message: "Use scrollbar.width 2–12, scrollbar.radius 0–6, scrollbar.inset 0–8, scrollbar.top and scrollbar.bottom 0–16, scrollbar.hoverWidth 2–12, scrollbar.hold 300–5000, scrollbar.fade 0–1000 and day or night as #RRGGBB or #RRGGBBAA.")
            }
        }
        if let toast = style?.toast {
            let values = ["fadeIn": toast.fadeIn, "fadeOut": toast.fadeOut, "duration": toast.duration]
            guard values.allSatisfy({ key, value in value.map { Self.toastRanges[key]?.contains($0) == true } ?? true }) else {
                throw LoomCompilationFailure(message: "Use toast.fadeIn 0–1000 ms, toast.fadeOut 0–2000 ms and toast.duration 1000–10000 ms.")
            }
        }
        guard (style?.accents ?? [:]).values.allSatisfy({ (1...12).contains($0.count) && $0.allSatisfy { $0.utf8.count == 7 && Self.isPaletteColor($0) } }) else {
            throw LoomCompilationFailure(message: "Use accents.day or accents.night with 1–12 #RRGGBB colors, the skin's own accent first.")
        }
        for wallpaper in [style?.wallpaper?.day, style?.wallpaper?.night].compactMap({ $0 }) {
            guard (1...4).contains(wallpaper.colors.count), wallpaper.colors.allSatisfy({ $0.utf8.count == 7 && Self.isPaletteColor($0) }),
                  (0...359).contains(wallpaper.rotation ?? 0), (0...100).contains(wallpaper.intensity ?? 50) else {
                throw LoomCompilationFailure(message: "Use wallpaper day or night with 1–4 #RRGGBB colors, rotation 0–359, intensity 0–100 and a boolean pattern.")
            }
        }
    }

    public var sharingPreludes: LoomSkinPackage {
        guard let prelude, let protectedPrelude, protectedPrelude.utf8.count == prelude.utf8.count, protectedPrelude == prelude else { return self }
        return LoomSkinPackage(manifest: manifest, style: style, assets: assets, slots: slots, prelude: prelude, protectedPrelude: prelude, replacements: replacements,
                               screens: screens, failures: failures, chain: chain, theme: theme, implementations: implementations, icons: icons, probes: probes)
    }

    public var withoutCompileInputs: LoomSkinPackage {
        LoomSkinPackage(manifest: manifest, style: style, assets: assets, slots: slots, prelude: nil, protectedPrelude: nil, replacements: replacements,
                        screens: screens, failures: failures, chain: chain, theme: theme, implementations: nil, icons: icons)
    }

    public func document(_ id: String, replacing: Bool = false) -> Document? {
        guard let bytes = (replacing ? replacements : screens)[id],
              LoomPageRules.violation(bytes, set: replacing ? "skinReplacement" : "skin") == nil else { return nil }
        return try? Document(data: bytes)
    }
}

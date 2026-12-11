import Cocoa
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import FoundationUtils
import InlineStickerLayer
import MessageUtils
import Localization
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

struct ChatCompactPollCard {
    struct OptionSource {
        let option: TelegramMediaPollOption
        let name: NSAttributedString
        let percent: Float?
        let realPercent: Float
        let voteCount: Int32
        let isSelected: Bool
        let isCorrect: Bool?
        let isMultipleSelected: Bool
        let isLoading: Bool
        let hideResults: Bool
        let recentVoters: [PeerId]
        let media: Media?
    }

    struct AttachedSource {
        let media: Media
        let layout: WPMediaLayout?
    }

    struct Option {
        let source: OptionSource
        let name: ChatDrawnSelectableText
        let voteCount: ChatHostSelectableText?
        let contentSize: CGSize
    }

    struct RichStyle {
        let selectText: NSColor
        let strokeLinks: Bool
        let mayItems: Bool
        let spoilerColor: NSColor
        let spoilerRevealed: Bool

        func strokingLinks(_ value: Bool) -> RichStyle {
            RichStyle(selectText: selectText, strokeLinks: value, mayItems: mayItems, spoilerColor: spoilerColor, spoilerRevealed: spoilerRevealed)
        }
    }

    struct ExplanationSource {
        let string: NSAttributedString
        let activity: PeerNameColors.Colors
        let linkIsText: Bool
        let webpage: WPLayout?
    }

    struct Source {
        let poll: TelegramMediaPoll
        let message: Message
        let isIncoming: Bool
        let isBubbled: Bool
        let grayColor: NSColor
        let identifiers: [Data]
        let isLoading: Bool
        let isClosed: Bool
        let title: NSAttributedString
        let description: NSAttributedString?
        var descriptionRich: ChatCompactCaption.Rich? = nil
        let style: RichStyle?
        let type: NSAttributedString
        let total: NSAttributedString?
        let actionText: String?
        let actionEnabled: Bool
        let options: [OptionSource]
        let showsSolution: Bool
        let solutionRevealed: Bool
        let explanation: ExplanationSource?
        let showResultsIn: Bool
        let deadlineEnd: Int32?
        let canAddOption: Bool
        let isBotQuiz: Bool
        let isTranslateLoading: Bool
        let attached: AttachedSource?
        let account: Account?
        let timeDifference: TimeInterval

        var voteState: ChatPollActions.VoteState {
            ChatPollActions.VoteState(poll: poll, message: message, identifiers: identifiers, hasSelected: options.contains(where: { $0.isSelected }),
                                   isLoading: isLoading, isClosed: isClosed, isBotQuiz: isBotQuiz)
        }
    }

    static let maxWidth: CGFloat = 300
    static let leftOptionInset: CGFloat = 46
    static let optionMediaInset: CGFloat = 42
    static let minOptionHeight: CGFloat = 44
    static let bubbleContentInset: CGFloat = 11
    static let solutionTextInset: CGFloat = 10
    static let explanationInsets = NSEdgeInsets(left: 8, right: 6, top: 3, bottom: 5)
    static let explanationMaxWidth: CGFloat = 300
    static let explanationMaxLines = 10

    let source: Source
    let width: CGFloat
    let title: ChatDrawnSelectableText
    let description: ChatDrawnSelectableText?
    let foldedDescription: ChatCompactCaption.Layout?
    let type: ChatDrawnSelectableText
    let total: ChatDrawnSelectableText?
    let options: [Option]
    let explanation: ChatLoomDrawnPoll.Explanation?
    let attached: ChatLoomDrawnPoll.Attached?
    let contentSize: CGSize

    var attachedOffset: CGFloat {
        attached.map { $0.size.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
    }

    var explanationOffset: CGFloat {
        explanation.map { $0.size.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
    }

    var descriptionOffset: CGFloat {
        (foldedDescription?.size ?? description?.layoutSize).map { $0.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
    }

    static func handles(_ message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol) -> Bool {
        guard let poll = message.media.first as? TelegramMediaPoll, !poll.options.isEmpty, !poll.text.isEmpty, !poll.title.isEmpty else { return false }
        return poll.options.allSatisfy { !$0.text.isEmpty || drawsOptionMedia($0.media) }
    }

    static func drawsOptionMedia(_ media: Media?) -> Bool {
        if let file = media as? TelegramMediaFile {
            return file.isSticker || file.isAnimatedSticker || file.isVideoSticker || file.isVideo
        }
        return media is TelegramMediaImage || media is TelegramMediaMap
    }

    static func source(_ message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol, interaction: ChatInteraction,
                       presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool = true) -> Source? {
        guard handles(message, entry: entry, context: context), var poll = message.media.first as? TelegramMediaPoll else { return nil }
        var isTranslateLoading = false
        if let translate = entry.additionalData.translate {
            switch translate {
            case .loading:
                isTranslateLoading = true
            case let .complete(toLang):
                if let attribute = message.translationAttribute(toLang: toLang) {
                    poll = poll.translated(attribute)
                }
            }
        }
        let isBotQuiz = poll.isQuiz && coreMessageMainPeer(message)?.isBot == true
        let chat = presentation.chat
        let textColor = chat.textColor(isIncoming, isBubbled)
        let grayColor = chat.grayText(isIncoming, isBubbled)
        let isClosed = isPollEffectivelyClosed(message: message, poll: poll)
        let state = entry.additionalData.pollStateData
        let displayOptions = ChatPollActions.displayOptions(poll)
        let pending = Set(state.identifiers)
        let votes = displayOptions.map { option in Int(poll.results.voters?.first(where: { $0.opaqueIdentifier == option.opaqueIdentifier })?.count ?? 0) }
        let percents = countNicePercent(votes: votes, total: Int(poll.results.totalVoters ?? 0))
        let maximum = percents.max() ?? 0
        let hideResults = poll.hideResultsUntilClose && !isClosed
        let voted = poll.results.voters?.first(where: { $0.selected }) != nil
        var options: [OptionSource] = []
        for (i, option) in displayOptions.enumerated() {
            let percent: Float?
            let realPercent: Float
            let isSelected: Bool
            let isCorrect: Bool?
            var voteCount: Int32 = 0
            var recentVoters: [PeerId] = []
            if hideResults {
                isSelected = poll.results.voters?.first(where: { $0.opaqueIdentifier == option.opaqueIdentifier })?.selected ?? false
                percent = nil
                realPercent = 0
                isCorrect = nil
            } else if let vote = poll.results.voters?.first(where: { $0.opaqueIdentifier == option.opaqueIdentifier }), let totalVoters = poll.results.totalVoters,
                      voted || isClosed {
                percent = maximum == 0 ? 0 : Float(percents[i]) / Float(maximum)
                realPercent = totalVoters == 0 ? 0 : Float(percents[i])
                isSelected = vote.selected
                voteCount = vote.count ?? 0
                recentVoters = vote.recentVoters
                isCorrect = poll.isQuiz ? vote.isCorrect : nil
            } else {
                percent = poll.results.totalVoters == nil || poll.results.totalVoters == 0 ? (isClosed ? 0 : nil) : voted ? 0 : (isClosed ? 0 : nil)
                realPercent = 0
                isSelected = false
                isCorrect = nil
            }
            let name = NSMutableAttributedString()
            name.append(string: option.text.isEmpty ? " " : option.text, color: textColor, font: .normal(.text))
            InlineStickerItem.apply(to: name, associatedMedia: message.associatedMedia, entities: option.entities, isPremium: context.isPremium)
            options.append(OptionSource(option: option, name: name, percent: percent,
                                        realPercent: realPercent, voteCount: voteCount, isSelected: isSelected, isCorrect: isCorrect,
                                        isMultipleSelected: pending.contains(option.opaqueIdentifier),
                                        isLoading: state.isLoading && pending.contains(option.opaqueIdentifier),
                                        hideResults: hideResults && voted, recentVoters: recentVoters, media: option.media))
        }
        let hasSelected = options.contains(where: { $0.isSelected })
        let actionText = ChatPollActions.actionButtonText(poll: poll, isClosed: isClosed, isBotQuiz: isBotQuiz, hasSelected: hasSelected)
        var total: NSAttributedString?
        if actionText == nil, !isBotQuiz {
            let totalCount = poll.results.totalVoters ?? 0
            let text: String
            if totalCount > 0 {
                let format = poll.isQuiz ? L.chat.quizTotalVotes(Int(totalCount)) : L.chat.pollTotalVotes1(Int(totalCount))
                text = format.replacingOccurrences(of: "\(totalCount)", with: Int(totalCount).separatedNumber)
            } else if poll.isQuiz {
                text = isClosed ? L.chat.quizTotalVotesResultEmpty : L.chat.quizTotalVotesEmpty
            } else {
                text = isClosed ? L.chat.pollTotalVotesResultEmpty : L.chat.pollTotalVotesEmpty
            }
            total = .initialize(string: text, color: grayColor, font: .normal(12))
        }
        let enabled = ChatPollActions.actionButtonIsEnabled(poll: poll, message: message,
                                                         hasSelected: hasSelected || options.contains(where: { $0.isMultipleSelected }))
        let solution = poll.results.solution
        let showsSolution = Self.showsSolution(poll, hasSelected: hasSelected, isClosed: isClosed)
        let revealed = entry.additionalData.solutionRevealed
        var explanation: ExplanationSource?
        if revealed, let solution {
            explanation = explanationSource(solution, message: message, entry: entry, context: context, interaction: interaction, presentation: presentation,
                                            isIncoming: isIncoming, isBubbled: isBubbled)
        }
        let title = NSMutableAttributedString()
        title.append(string: poll.text, color: textColor, font: .medium(.text))
        InlineStickerItem.apply(to: title, associatedMedia: message.associatedMedia, entities: poll.textEntities, isPremium: context.isPremium)
        var description: NSAttributedString?
        if !message.text.isEmpty {
            description = ChatCompactCaption.string(message, entry: entry, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: isBubbled)
        }
        let descriptionRich = description.flatMap {
            ChatCompactCaption.Rich.make($0, message: message, entry: entry, interaction: interaction, presentation: presentation,
                                         incoming: isIncoming, bubbled: isBubbled, interactions: LinkHooks.shared.globalLinkExecutor(), expandableQuotesOnly: true)
        }
        let style = RichStyle(selectText: chat.selectText(isIncoming, isBubbled), strokeLinks: chat.strokeLinks(isIncoming, isBubbled),
                              mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData),
                              spoilerColor: isBubbled ? chat.grayText(isIncoming, true) : chat.textColor(isIncoming, false),
                              spoilerRevealed: interaction.presentation.interfaceState.revealedSpoilers.contains(message.id))
        return Source(poll: poll, message: message, isIncoming: isIncoming, isBubbled: isBubbled, grayColor: grayColor, identifiers: state.identifiers, isLoading: state.isLoading, isClosed: isClosed,
                      title: title, description: description, descriptionRich: descriptionRich, style: style,
                      type: .initialize(string: isBotQuiz ? L.chat.quizTextType : poll.title, color: grayColor, font: .normal(12)),
                      total: total, actionText: actionText, actionEnabled: enabled, options: options,
                      showsSolution: showsSolution, solutionRevealed: revealed, explanation: explanation,
                      showResultsIn: showResultsIn(poll, isClosed: isClosed, hasVoted: hasSelected),
                      deadlineEnd: deadlineEnd(poll, message: message),
                      canAddOption: canAddOption(poll, message: message, isClosed: isClosed, limit: Int(context.appConfiguration.getGeneralValue("poll_answers_max", orElse: 10))),
                      isBotQuiz: isBotQuiz, isTranslateLoading: isTranslateLoading,
                      attached: attachedSource(poll, message: message, entry: entry, context: context, interaction: interaction, presentation: presentation,
                                               isIncoming: isIncoming, isBubbled: isBubbled),
                      account: context.account, timeDifference: context.timeDifference)
    }

    static func mediaProtected(_ message: Message, cachedData: CachedPeerData?) -> Bool {
        message.containsSecretMedia || message.isCopyProtected(cachedData: cachedData)
    }

    private static func attachedSource(_ poll: TelegramMediaPoll, message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol, interaction: ChatInteraction,
                                       presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> AttachedSource? {
        guard let media = poll.attachedMedia else { return nil }
        if media is TelegramMediaMap { return AttachedSource(media: media, layout: nil) }
        let image = media as? TelegramMediaImage
        let file = media as? TelegramMediaFile
        guard image != nil || file != nil else { return nil }
        let chat = presentation.chat
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil,
                                                        embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: file,
                                                        story: nil, attributes: [], instantPage: nil)
        let wp = WPLayoutPresentation(text: chat.textColor(isIncoming, isBubbled), activity: .init(main: chat.linkColor(isIncoming, isBubbled)),
                                      link: chat.linkColor(isIncoming, isBubbled), selectText: chat.selectText(isIncoming, isBubbled),
                                      ivIcon: chat.instantPageIcon(isIncoming, isBubbled, presentation: presentation), renderType: isBubbled ? .bubble : .list, pattern: nil)
        let layout = WPMediaLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                   approximateSynchronousValue: false, downloadSettings: entry.additionalData.automaticDownload.settings, autoplayMedia: entry.autoplayMedia,
                                   theme: presentation, mayCopyText: !message.isCopyProtected(cachedData: interaction.presentation.cachedData), entities: nil)
        layout.parameters?.isProtected = mediaProtected(message, cachedData: interaction.presentation.cachedData)
        return AttachedSource(media: media, layout: layout)
    }

    static func canAddOption(_ poll: TelegramMediaPoll, message: Message, isClosed: Bool, limit: Int) -> Bool {
        !message.isScheduledMessage && message.forwardInfo == nil && canAddOption(poll, isClosed: isClosed, limit: limit)
    }

    static func canAddOption(_ poll: TelegramMediaPoll, isClosed: Bool, limit: Int) -> Bool {
        poll.openAnswers && !isClosed && poll.pollId.namespace == Namespaces.Media.CloudPoll && poll.options.count < limit
    }

    static func showResultsIn(_ poll: TelegramMediaPoll, isClosed: Bool, hasVoted: Bool) -> Bool {
        guard poll.deadlineTimeout != nil, !isClosed else { return false }
        return poll.hideResultsUntilClose || !hasVoted
    }

    static func deadlineEnd(_ poll: TelegramMediaPoll, message: Message) -> Int32? {
        guard let timeout = poll.deadlineTimeout else { return nil }
        return (message.forwardInfo?.date ?? message.timestamp) + timeout
    }

    static func showsSolution(_ poll: TelegramMediaPoll, hasSelected: Bool, isClosed: Bool) -> Bool {
        poll.results.solution != nil && (hasSelected || isClosed)
    }

    private static func explanationSource(_ solution: TelegramMediaPollResults.Solution, message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol,
                                          interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> ExplanationSource {
        let chat = presentation.chat
        let activity = chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: isBubbled)
        let textColor = chat.textColor(isIncoming, isBubbled)
        let string = NSMutableAttributedString()
        string.append(.initialize(string: L.chatPoll.explanation, color: activity.main, font: .medium(.text)))
        if !solution.text.trimmed.isEmpty {
            string.append(string: "\n", font: .normal(.text))
            let attributed = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: solution.entities)], for: solution.text, message: nil,
                                                                  context: context, fontSize: presentation.fontSize, openInfo: interaction.openInfo,
                                                                  botCommand: interaction.sendPlainText, hashtag: interaction.hashtag, applyProxy: interaction.applyProxy,
                                                                  textColor: textColor, linkColor: chat.linkColor(isIncoming, isBubbled),
                                                                  monospacedPre: textColor, monospacedCode: textColor, openBank: interaction.openBank,
                                                                  isDark: false, bubbled: false,
                                                                  openPhoneNumber: interaction.openPhoneNumberContextMenu,
                                                                  openTonAddress: interaction.openTonAddressContextMenu)
            let body = NSMutableAttributedString(attributedString: attributed)
            InlineStickerItem.apply(to: body, associatedMedia: message.associatedMedia, entities: solution.entities, isPremium: context.isPremium)
            ChatHistoryLink.detectLinks(body, type: [.Links], context: context, color: chat.linkColor(isIncoming, isBubbled), openInfo: interaction.openInfo)
            string.append(trimmed(body))
        }
        return ExplanationSource(string: string, activity: activity, linkIsText: chat.linkColor(isIncoming, isBubbled) == textColor,
                                 webpage: mediaExplanation(solution, message: message, entry: entry, context: context, interaction: interaction, presentation: presentation,
                                                           isIncoming: isIncoming, isBubbled: isBubbled, activity: activity))
    }

    private static func mediaExplanation(_ solution: TelegramMediaPollResults.Solution, message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol,
                                         interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool,
                                         activity: PeerNameColors.Colors) -> WPLayout? {
        let image = solution.media as? TelegramMediaImage
        let file = solution.media as? TelegramMediaFile
        guard image != nil || file != nil else { return nil }
        let chat = presentation.chat
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: L.chatPoll.explanation, title: nil, text: solution.text,
                                                        embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil,
                                                        imageIsVideoCover: false, image: image, file: file, story: nil, attributes: [], instantPage: nil)
        let wp = WPLayoutPresentation(text: chat.textColor(isIncoming, isBubbled), activity: activity, link: chat.linkColor(isIncoming, isBubbled),
                                      selectText: chat.selectText(isIncoming, isBubbled),
                                      ivIcon: chat.instantPageIcon(isIncoming, isBubbled, presentation: presentation), renderType: isBubbled ? .bubble : .list, pattern: nil)
        let settings = entry.additionalData.automaticDownload.settings
        let layout = WPMediaLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                   approximateSynchronousValue: false, downloadSettings: settings, autoplayMedia: entry.autoplayMedia, theme: presentation,
                                   mayCopyText: !message.isCopyProtected(cachedData: interaction.presentation.cachedData), entities: solution.entities)
        layout.parameters?.isProtected = mediaProtected(message, cachedData: interaction.presentation.cachedData)
        return layout
    }

    private static func hasLink(_ string: NSAttributedString) -> Bool {
        var found = false
        string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length), options: []) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    static func shimmerLayout(_ string: NSAttributedString, maxWidth: CGFloat, style: RichStyle) -> TextViewLayout? {
        let layout = TextViewLayout(string, selectText: style.selectText, alwaysStaticItems: true, mayItems: false)
        layout.measure(width: maxWidth)
        layout.maskBlockImage = layout.generateBlock(backgroundColor: .blackTransparent)
        return ChatLoomTextBubble.textFamilies(layout) != nil ? layout : nil
    }

    static func trimmed(_ string: NSAttributedString) -> NSAttributedString {
        let ns = string.string as NSString
        var start = 0
        var end = ns.length
        let blanks = CharacterSet.whitespacesAndNewlines
        while start < end, let scalar = Unicode.Scalar(ns.character(at: start)), blanks.contains(scalar) { start += 1 }
        while end > start, let scalar = Unicode.Scalar(ns.character(at: end - 1)), blanks.contains(scalar) { end -= 1 }
        return string.attributedSubstring(from: NSRange(location: start, length: end - start))
    }

    static func stripped(_ string: NSAttributedString) -> NSAttributedString {
        let allowed = ChatLoomTextBubble.AttributeKeys.base.union(ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]))
        let copy = NSMutableAttributedString(attributedString: string)
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: []) { attributes, range, _ in
            for key in attributes.keys where !allowed.contains(key.rawValue) {
                copy.removeAttribute(key, range: range)
            }
        }
        return copy
    }

    static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        let width = min(blockWidth, maxWidth)
        let textWidth = width - bubbleContentInset
        let headerWidth = textWidth - (source.showsSolution ? solutionTextInset : 0)
        guard let plainTitle = text(source.title, maxWidth: headerWidth, maxLines: nil, style: source.style),
              let type = text(source.type, maxWidth: headerWidth, singleLine: true) else { return nil }
        var title = plainTitle
        if source.isTranslateLoading, let style = source.style, let layout = shimmerLayout(source.title, maxWidth: headerWidth, style: style) {
            title = layout
        }
        var description: ChatDrawnSelectableText?
        var foldedDescription: ChatCompactCaption.Layout?
        if let string = source.description {
            if let rich = source.descriptionRich {
                guard let layout = rich.body(string, width: headerWidth) else { return nil }
                foldedDescription = layout
            } else {
                guard let layout = text(string, maxWidth: headerWidth, maxLines: nil, interactions: LinkHooks.shared.globalLinkExecutor(), style: source.style) else { return nil }
                description = layout
            }
        }
        var total: ChatDrawnSelectableText?
        if let string = source.total {
            guard let layout = text(string, maxWidth: textWidth, singleLine: true) else { return nil }
            total = layout
        }
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        var explanation: ChatLoomDrawnPoll.Explanation?
        var attached: ChatLoomDrawnPoll.Attached?
        if let value = source.attached {
            let mediaWidth = width - bubbleContentInset * 2
            if let map = value.media as? TelegramMediaMap {
                attached = ChatLoomDrawnPoll.Attached(layout: nil, map: map, size: CGSize(width: mediaWidth, height: 120))
            } else if let layout = value.layout {
                layout.measure(width: mediaWidth + layout.insets.left + layout.insets.right)
                if let kind = ChatLoomDrawnWebpageMedia.kind(layout) {
                    let interactive: Bool
                    switch kind {
                    case .photo, .stillVideo, .hiddenVideo: interactive = true
                    default: interactive = false
                    }
                    let size = interactive
                        ? CGSize(width: mediaWidth, height: min(ChatLayoutUtils.contentSize(for: value.media, with: mediaWidth).height, 150))
                        : CGSize(width: min(layout.mediaSize.width, mediaWidth), height: layout.mediaSize.height)
                    if ChatLoomDrawnChrome.valid(CGRect(origin: .zero, size: size)), size.width > 0, size.height > 0 {
                        attached = ChatLoomDrawnPoll.Attached(layout: layout, map: nil, size: size)
                    }
                }
            }
        }
        var textExplanation: ChatLoomDrawnPoll.Explanation?
        if let block = source.explanation {
            let blockWidth = width - inner * 2
            let textMax = min(blockWidth - explanationInsets.left - explanationInsets.right, explanationMaxWidth)
            if let layout = text(block.string, maxWidth: textMax, maxLines: explanationMaxLines, interactions: LinkHooks.shared.globalLinkExecutor(),
                                 style: source.style?.strokingLinks(source.isBubbled || block.linkIsText)) {
                let size = CGSize(width: textMax + explanationInsets.left + explanationInsets.right,
                                  height: layout.layoutSize.height + explanationInsets.top + explanationInsets.bottom)
                if ChatLoomDrawnChrome.valid(CGRect(origin: .zero, size: size)),
                   ChatLoomReplyBar.image(colors: block.activity, size: NSMakeSize(3, size.height), scale: System.backingScale) != nil {
                    textExplanation = ChatLoomDrawnPoll.Explanation(text: layout, webpage: nil, size: size, activity: block.activity, fallback: nil)
                }
            }
        }
        explanation = textExplanation
        if attached?.layout == nil, let block = source.explanation, let webpage = block.webpage {
            webpage.measure(width: width - inner * 2)
            if ChatLoomDrawnWebpage.eligible(webpage), webpage.size.width > 0, webpage.size.height > 0,
               ChatLoomDrawnChrome.valid(CGRect(origin: .zero, size: webpage.size)) {
                explanation = ChatLoomDrawnPoll.Explanation(text: nil, webpage: webpage, size: webpage.size, activity: block.activity, fallback: textExplanation)
            }
        }
        var options: [Option] = []
        var maxOption: CGFloat = 0
        for option in source.options {
            let nameWidth = width - leftOptionInset - optionMediaInset
            let loading = source.isTranslateLoading ? source.style.flatMap { shimmerLayout(option.name, maxWidth: nameWidth, style: $0) } : nil
            guard let name = loading ?? text(option.name, maxWidth: nameWidth, maxLines: nil, style: source.style) else { return nil }
            var voteCount: ChatHostSelectableText?
            if option.percent != nil, option.voteCount > 0 {
                let string = NSAttributedString.initialize(string: Int(option.voteCount).separatedNumber, color: source.grayColor, font: .normal(.small))
                guard let layout = text(string, maxWidth: 10_000, singleLine: true) else { return nil }
                voteCount = layout
            }
            let size = CGSize(width: name.layoutSize.width + leftOptionInset + optionMediaInset, height: max(10 + name.layoutSize.height, minOptionHeight))
            maxOption = max(maxOption, size.width)
            options.append(Option(source: option, name: name, voteCount: voteCount, contentSize: size))
        }
        var height = title.layoutSize.height + inner + type.layoutSize.height + inner
        if let attached {
            height += attached.size.height + inner
        }
        let descriptionSize = foldedDescription?.size ?? description?.layoutSize
        if let descriptionSize {
            height += descriptionSize.height + inner
        }
        if let explanation {
            height += explanation.size.height + inner
        }
        height += options.reduce(0) { $0 + $1.contentSize.height }
        if let total {
            height += inner + total.layoutSize.height
        }
        if source.canAddOption {
            height += options.first?.contentSize.height ?? ChatLoomDrawnPoll.addOptionFallbackHeight
        }
        if source.showResultsIn {
            height += 16
        }
        if source.actionText != nil {
            height += inner + 15
        }
        let contentWidth = max(maxOption, title.layoutSize.width, type.layoutSize.width, descriptionSize?.width ?? 0)
        return Self(source: source, width: width, title: title, description: description, foldedDescription: foldedDescription, type: type, total: total, options: options, explanation: explanation, attached: attached,
                    contentSize: CGSize(width: max(width, contentWidth), height: height))
    }

    private static func text(_ string: NSAttributedString, maxWidth: CGFloat, singleLine: Bool) -> ChatHostSelectableText? {
        text(string, maxWidth: maxWidth, maxLines: singleLine ? 1 : nil).flatMap { $0 as? ChatHostSelectableText }
    }

    private static func text(_ string: NSAttributedString, maxWidth: CGFloat, maxLines lines: Int?, interactions: TextViewInteractions = TextViewInteractions(),
                             style: RichStyle? = nil) -> ChatDrawnSelectableText? {
        guard maxWidth > 0 else { return nil }
        func richLayout() -> ChatDrawnSelectableText? {
            guard let style else { return nil }
            let layout = TextViewLayout(string, maximumNumberOfLines: lines.map(Int32.init) ?? Int32.max, selectText: style.selectText, strokeLinks: style.strokeLinks,
                                        alwaysStaticItems: true, disableTooltips: false, mayItems: style.mayItems, spoilerColor: style.spoilerColor,
                                        isSpoilerRevealed: style.spoilerRevealed)
            layout.measure(width: maxWidth)
            guard ChatLoomDrawnHostText.admissible(layout), ChatLoomTextBubble.textFamilies(layout) != nil else { return nil }
            layout.interactions = interactions
            return layout
        }
        if ChatCompactRichBody.applies(to: string), let layout = richLayout() { return layout }
        var decorations: ChatCompactTextLayout.Decorations?
        if let style, style.strokeLinks, hasLink(string) {
            decorations = .init(strokeLinks: true, isDomainLink: interactions.isDomainLink, vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]),
                                highlight: nil)
        }
        if let host = ChatCompactTextLayout.body(string, maxWidth: maxWidth, decorations: decorations, maxLines: lines) {
            let rich = ChatHostSelectableText(host: host, string: string, interactions: interactions, mayItems: false)
            if ChatLoomTextBubble.textFamilies(rich) != nil { return rich }
        }
        if let layout = richLayout() { return layout }
        let plain = stripped(string)
        guard let host = ChatCompactTextLayout.body(plain, maxWidth: maxWidth, maxLines: lines) else { return nil }
        return ChatHostSelectableText(host: host, string: plain, interactions: interactions, mayItems: false)
    }

    func forceRightLine(_ content: CGSize, right: CGSize) -> Bool {
        let size: CGSize
        if let action = source.actionText {
            size = TextButton.size(with: action, font: .normal(.text))
        } else if let total {
            size = total.layoutSize
        } else {
            size = .zero
        }
        if source.isBotQuiz { return true }
        guard size.width > 0 else { return false }
        return content.width - (content.width / 2 + size.width / 2) < right.width + 10
    }

    var mediaLayout: WPLayout? {
        attached?.layout ?? explanation?.webpage
    }

    func activateWebpage(_ anchor: String, morph: (() -> NSView?)?) -> Bool {
        ChatLoomDrawnRichActions.webpage(anchor, layout: mediaLayout, morph: morph ?? { nil })
    }

    static func isGalleryMedia(_ media: Media) -> Bool {
        if media is TelegramMediaImage { return true }
        guard let file = media as? TelegramMediaFile else { return false }
        return file.isGraphicFile || file.isVideoFile
    }

    func galleryMedias(opening identifier: Data) -> (medias: [Media], index: Int)? {
        var medias: [Media] = []
        var index: Int?
        if let attached = source.poll.attachedMedia, Self.isGalleryMedia(attached) { medias.append(attached) }
        for option in options {
            guard let media = option.source.media, Self.isGalleryMedia(media) else { continue }
            if option.source.option.opaqueIdentifier == identifier { index = medias.count }
            medias.append(media)
        }
        return index.map { (medias, $0) }
    }

    func openOptionMedia(_ identifier: Data, interaction: ChatInteraction) -> Bool {
        guard let option = options.first(where: { $0.source.option.opaqueIdentifier == identifier }), let media = option.source.media else { return false }
        let message = source.message
        let context = interaction.interactionContext
        if let map = media as? TelegramMediaMap {
            openLocationPreview(context: context, map: map, peer: message.effectiveAuthor, messageId: message.id)
        } else if let gallery = galleryMedias(opening: identifier) {
            showGalleryMedia(context: context, medias: gallery.medias, parent: message, firstIndex: gallery.index,
                             firstStableId: ChatHistoryEntryId.mediaId(gallery.index, message))
        } else if let file = media as? TelegramMediaFile, !(file.isSticker || file.isAnimatedSticker || file.isVideoSticker) {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, file, message.chatStableId, nil)
        } else {
            return false
        }
        return true
    }

    func activateSolution(_ parts: [String], interaction: ChatInteraction) -> Bool {
        guard parts.count >= 2, parts[0] == "poll" else { return false }
        switch parts[1] {
        case "solution":
            guard parts.count == 2 else { return false }
            interaction.togglePollSolution(source.message.id)
            return true
        case "explanation":
            if parts.count == 2 { return true }
            guard parts.count == 3, parts[2] == "close" else { return false }
            interaction.togglePollSolution(source.message.id)
            return true
        case "media":
            guard parts.count == 2, let map = attached?.map ?? (source.poll.attachedMedia as? TelegramMediaMap) else { return false }
            let message = source.message
            openLocationPreview(context: interaction.interactionContext, map: map, peer: message.effectiveAuthor, messageId: message.id)
            return true
        case "addOption":
            guard parts.count == 2, source.canAddOption else { return false }
            let message = source.message
            if message.flags.contains(.Failed) || message.flags.contains(.Unsent) || message.flags.contains(.Sending) { return true }
            let existing = source.poll.options.map { $0.text }
            ChatNavigationHooks.shared.showNewPoll(interaction, .addOption(messageId: message.id, existingOptions: existing), interaction.interactionContext.window, nil)
            return true
        default:
            return false
        }
    }

    func optionIndex(at point: CGPoint) -> Int? {
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        var y = explanationOffset + attachedOffset + title.layoutSize.height + inner + descriptionOffset + type.layoutSize.height + (source.isBubbled ? inner : 0)
        for (index, option) in options.enumerated() {
            if CGRect(x: 0, y: y, width: contentSize.width, height: option.contentSize.height).contains(point) { return index }
            y += option.contentSize.height
        }
        return nil
    }

    func drawn(presentation: TelegramPresentationTheme) -> ChatLoomDrawnPoll.Card {
        let poll = source.poll
        let anyOptionHasMedia = poll.options.contains(where: { $0.media != nil })
        let isIncoming = source.isIncoming
        let options = options.map { option in
            let value = option.source
            return ChatLoomPollOption(identifier: value.option.opaqueIdentifier, nameText: option.name, percent: value.percent, realPercent: value.realPercent, voteCount: value.voteCount,
                                      isSelected: value.isSelected, isIncoming: isIncoming, isBubbled: source.isBubbled, isLoading: value.isLoading, isCorrect: value.isCorrect,
                                      isQuiz: poll.isQuiz, isMultipleSelected: value.isMultipleSelected, isMultipleChoice: poll.isMultiple,
                                      isTranslateLoading: source.isTranslateLoading, recentVoters: value.recentVoters, voteCountText: option.voteCount, hasMedia: value.media != nil, media: value.media,
                                      anyOptionHasMedia: anyOptionHasMedia, hideResults: value.hideResults, contentHeight: option.contentSize.height,
                                      leftOptionInset: Self.leftOptionInset,
                                      percentImage: presentation.chat.pollPercentAnimatedIcon(isIncoming, source.isBubbled, value: Int(value.realPercent)),
                                      presentation: presentation)
        }
        return ChatLoomDrawnPoll.Card(message: source.message, poll: poll, presentation: presentation, isIncoming: isIncoming, isBubbled: source.isBubbled,
                                      options: options, optionMedia: options.map { $0.media }, title: title, description: description, foldedDescription: foldedDescription, type: type, total: total,
                                      actionText: source.actionText, actionEnabled: source.actionEnabled, canAddOption: source.canAddOption, showResultsIn: source.showResultsIn,
                                      isClosed: source.isClosed, solutionRevealed: explanation != nil, showsSolution: source.showsSolution,
                                      explanation: explanation, attached: attached, account: source.account, timeDifference: source.timeDifference, deadlineEnd: source.deadlineEnd, isBotQuiz: source.isBotQuiz)
    }
}

extension TelegramMediaPoll {
    func translated(_ attribute: TranslationMessageAttribute) -> TelegramMediaPoll {
        var options = self.options
        if attribute.additional.count == options.count {
            for (index, option) in options.enumerated() {
                options[index] = TelegramMediaPollOption(text: attribute.additional[index].text, entities: attribute.additional[index].entities,
                                                         opaqueIdentifier: option.opaqueIdentifier, media: option.media, date: option.date, addedBy: option.addedBy)
            }
        }
        let solution: TelegramMediaPollResults.Solution?
        if let value = attribute.pollSolution {
            solution = .init(text: value.text, entities: value.entities, media: results.solution?.media)
        } else {
            solution = results.solution
        }
        let translatedResults = TelegramMediaPollResults(voters: results.voters, totalVoters: results.totalVoters, recentVoters: results.recentVoters, solution: solution,
                                                         hasUnseenVotes: results.hasUnseenVotes, canViewStats: results.canViewStats)
        return TelegramMediaPoll(pollId: pollId, publicity: publicity, kind: kind, text: attribute.text, textEntities: attribute.entities, options: options,
                                 correctAnswers: correctAnswers, results: translatedResults, isClosed: isClosed, deadlineTimeout: deadlineTimeout, deadlineDate: deadlineDate,
                                 pollHash: pollHash, openAnswers: openAnswers, revotingDisabled: revotingDisabled, shuffleAnswers: shuffleAnswers,
                                 hideResultsUntilClose: hideResultsUntilClose, isCreator: isCreator, attachedMedia: attachedMedia,
                                 restrictToSubscribers: restrictToSubscribers, countries: countries)
    }
}

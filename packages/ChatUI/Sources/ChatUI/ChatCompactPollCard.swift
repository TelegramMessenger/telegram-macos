import Cocoa
import ChatCore
import LoomCore
import ChatCompactRows
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import FoundationUtils
import InlineStickerLayer
import InputTextView
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors
import InputView
import InputDataUI

struct ChatCompactPollCard {
    struct OptionSource {
        let option: TelegramMediaPollOption
        let name: ChatCardText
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
        let nameShimmer: CGImage?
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
        let spans: ChatTextSpans
        var richSpans = false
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
        let title: ChatCardText
        let description: ChatCompactCaption.Text?
        var descriptionRich: ChatCompactCaption.Rich? = nil
        let style: RichStyle?
        let type: ChatTextSpans
        let total: ChatTextSpans?
        let actionText: String?
        let actionEnabled: Bool
        let options: [OptionSource]
        let showsSolution: Bool
        let explanation: ExplanationSource?
        let showResultsIn: Bool
        let deadlineEnd: Int32?
        let canAddOption: Bool
        let isBotQuiz: Bool
        let isTranslateLoading: Bool
        let attached: AttachedSource?
        let account: Account?
        let timeDifference: TimeInterval

        var mediaLayouts: [WPMediaLayout] {
            [attached?.layout, explanation?.webpage as? WPMediaLayout].compactMap { $0 }
        }

        var voteState: ChatPollActions.VoteState {
            ChatPollActions.VoteState(poll: poll, message: message, identifiers: identifiers, hasSelected: options.contains(where: { $0.isSelected }),
                                   isLoading: isLoading, isClosed: isClosed, isBotQuiz: isBotQuiz)
        }
    }

    static var maxWidth: CGFloat { ChatHistoryMetrics.current.pollMaxWidth }
    static let explanationInsets = NSEdgeInsets(left: 8, right: 6, top: 3, bottom: 5)
    static let explanationMaxWidth: CGFloat = 300
    static let explanationMaxLines = 10

    let source: Source
    let width: CGFloat
    let title: ChatDrawnSelectableText
    let titleShimmer: CGImage?
    let description: ChatDrawnSelectableText?
    let foldedDescription: ChatCompactCaption.Layout?
    let type: ChatDrawnSelectableText
    let total: ChatDrawnSelectableText?
    let options: [Option]
    let explanation: ChatLoomDrawnPoll.Explanation?
    let attached: ChatLoomDrawnPoll.Attached?
    let contentSize: CGSize

    let answerFrames: [CGRect]

    static func handles(_ message: Message) -> Bool {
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
        guard handles(message), var poll = message.media.first as? TelegramMediaPoll else { return nil }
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
        let bubble = chat.bubble(isIncoming, isBubbled)
        let textColor = bubble.text
        let grayColor = bubble.grayText
        let isClosed = poll.isClosed
        let state = entry.additionalData.pollStateData
        let displayOptions = ChatPollActions.displayOptions(poll)
        let pending = Set(state.identifiers)
        var votersById: [Data: TelegramMediaPollOptionVoters] = [:]
        var voted = false
        if let resultVoters = poll.results.voters {
            votersById.reserveCapacity(resultVoters.count)
            for voter in resultVoters {
                if votersById[voter.opaqueIdentifier] == nil {
                    votersById[voter.opaqueIdentifier] = voter
                }
                if voter.selected {
                    voted = true
                }
            }
        }
        let votes = displayOptions.map { option in Int(votersById[option.opaqueIdentifier]?.count ?? 0) }
        let percents = countNicePercent(votes: votes, total: Int(poll.results.totalVoters ?? 0))
        let maximum = percents.max() ?? 0
        let hideResults = poll.hideResultsUntilClose && !isClosed
        var options: [OptionSource] = []
        options.reserveCapacity(displayOptions.count)
        var hasSelected = false
        var hasMultipleSelected = false
        for (i, option) in displayOptions.enumerated() {
            let percent: Float?
            let realPercent: Float
            let isSelected: Bool
            let isCorrect: Bool?
            var voteCount: Int32 = 0
            var recentVoters: [PeerId] = []
            let voter = votersById[option.opaqueIdentifier]
            if hideResults {
                isSelected = voter?.selected ?? false
                percent = nil
                realPercent = 0
                isCorrect = nil
            } else if let vote = voter, let totalVoters = poll.results.totalVoters,
                      voted || isClosed {
                percent = maximum == 0 ? 0 : Float(percents[i]) / Float(maximum)
                realPercent = totalVoters == 0 ? 0 : Float(percents[i])
                isSelected = vote.selected
                voteCount = vote.count ?? 0
                recentVoters = vote.recentVoters
                isCorrect = poll.isQuiz ? vote.isCorrect : nil
            } else {
                percent = isClosed || (voted && (poll.results.totalVoters ?? 0) != 0) ? 0 : nil
                realPercent = 0
                isSelected = false
                isCorrect = nil
            }
            if isSelected {
                hasSelected = true
            }
            let optionIsMultiple = pending.contains(option.opaqueIdentifier)
            if optionIsMultiple {
                hasMultipleSelected = true
            }
            let name = ChatCardText(option.text.isEmpty ? " " : option.text, color: textColor, font: .normal(.text), entities: option.entities,
                                                       associatedMedia: message.associatedMedia, isPremium: context.isPremium)
            options.append(OptionSource(option: option, name: name, percent: percent,
                                        realPercent: realPercent, voteCount: voteCount, isSelected: isSelected, isCorrect: isCorrect,
                                        isMultipleSelected: optionIsMultiple,
                                        isLoading: state.isLoading && optionIsMultiple,
                                        hideResults: hideResults && voted, recentVoters: recentVoters, media: option.media))
        }
        let actionText = ChatLoomDrawnPoll.actionLabel(closed: isClosed, multiple: poll.isMultiple, selected: hasSelected, botQuiz: isBotQuiz, isPublic: poll.publicity != .anonymous, count: poll.results.totalVoters ?? 0)
        var total: ChatTextSpans?
        if actionText == nil, !isBotQuiz {
            let totalCount = poll.results.totalVoters ?? 0
            let text: String
            if totalCount > 0 {
                let format = poll.isQuiz ? L.chat.quizTotalVotes(Int(totalCount)) : L.chat.pollTotalVotes1(Int(totalCount))
                text = format.replacingOccurrences(of: "\(totalCount)", with: Int(totalCount).separatedNumber)
            } else {
                text = poll.isQuiz
                    ? (isClosed ? L.chat.quizTotalVotesResultEmpty : L.chat.quizTotalVotesEmpty)
                    : (isClosed ? L.chat.pollTotalVotesResultEmpty : L.chat.pollTotalVotesEmpty)
            }
            total = .init(text, color: grayColor, font: .normal(12))
        }
        let enabled = ChatPollActions.actionButtonIsEnabled(poll: poll, message: message,
                                                         hasSelected: hasSelected || hasMultipleSelected)
        let solution = poll.results.solution
        let showsSolution = Self.showsSolution(poll, hasSelected: hasSelected, isClosed: isClosed)
        let revealed = entry.additionalData.solutionRevealed
        var explanation: ExplanationSource?
        if revealed, let solution {
            explanation = explanationSource(solution, message: message, entry: entry, context: context, interaction: interaction, presentation: presentation,
                                            isIncoming: isIncoming, isBubbled: isBubbled)
        }
        let title = ChatCardText(poll.text, color: textColor, font: .medium(.text), entities: poll.textEntities,
                                                   associatedMedia: message.associatedMedia, isPremium: context.isPremium)
        var description: ChatCompactCaption.Text?
        if !message.text.isEmpty {
            description = ChatCompactCaption.text(message, entry: entry, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: isBubbled)
        }
        let descriptionRich = description.flatMap {
            ChatCompactCaption.Rich.make($0, message: message, entry: entry, interaction: interaction, presentation: presentation,
                                         incoming: isIncoming, bubbled: isBubbled, interactions: LinkHooks.shared.globalLinkExecutor(), expandableQuotesOnly: true)
        }
        let style = RichStyle(selectText: bubble.selectText, strokeLinks: bubble.strokeLinks,
                              mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData),
                              spoilerColor: isBubbled ? bubble.grayText : bubble.text,
                              spoilerRevealed: interaction.presentation.interfaceState.revealedSpoilers.contains(message.id))
        return Source(poll: poll, message: message, isIncoming: isIncoming, isBubbled: isBubbled, grayColor: grayColor, identifiers: state.identifiers, isLoading: state.isLoading, isClosed: isClosed,
                      title: title, description: description, descriptionRich: descriptionRich, style: style,
                      type: .init(isBotQuiz ? L.chat.quizTextType : poll.title, color: grayColor, font: .normal(12)),
                      total: total, actionText: actionText, actionEnabled: enabled, options: options,
                      showsSolution: showsSolution, explanation: explanation,
                      showResultsIn: showResultsIn(poll, isClosed: isClosed, hasVoted: hasSelected),
                      deadlineEnd: deadlineEnd(poll, message: message),
                      canAddOption: !message.isScheduledMessage && message.forwardInfo == nil && ChatPollActions.canAddOption(poll: poll, isClosed: isClosed, appConfiguration: context.appConfiguration),
                      isBotQuiz: isBotQuiz, isTranslateLoading: isTranslateLoading,
                      attached: attachedSource(poll, message: message, entry: entry, context: context, interaction: interaction, presentation: presentation,
                                               isIncoming: isIncoming, isBubbled: isBubbled),
                      account: context.account, timeDifference: context.timeDifference)
    }

    private static func wpMediaLayout(_ media: Media?, websiteName: String?, text: String?, entities: [MessageTextEntity]?, activity: PeerNameColors.Colors,
                                      message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol, interaction: ChatInteraction,
                                      presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> WPMediaLayout? {
        let image = media as? TelegramMediaImage
        let file = media as? TelegramMediaFile
        guard image != nil || file != nil else { return nil }
        let chat = presentation.chat
        let bubble = chat.bubble(isIncoming, isBubbled)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: websiteName, title: nil, text: text, embedUrl: nil, embedType: nil,
                                                        embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: file,
                                                        story: nil, attributes: [], instantPage: nil)
        let wp = WPLayoutPresentation(text: bubble.text, activity: activity, link: bubble.link, selectText: bubble.selectText,
                                      ivIcon: chat.instantPageIcon(isIncoming, isBubbled, presentation: presentation), renderType: isBubbled ? .bubble : .list, pattern: nil)
        let layout = WPMediaLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                   approximateSynchronousValue: false, downloadSettings: entry.additionalData.automaticDownload.settings, autoplayMedia: entry.autoplayMedia,
                                   theme: presentation, mayCopyText: !message.isCopyProtected(cachedData: interaction.presentation.cachedData), entities: entities)
        layout.parameters?.isProtected = ChatCompactRowHelpers.mediaProtected(message, cachedData: interaction.presentation.cachedData)
        return layout
    }

    private static func attachedSource(_ poll: TelegramMediaPoll, message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol, interaction: ChatInteraction,
                                       presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> AttachedSource? {
        guard let media = poll.attachedMedia else { return nil }
        if media is TelegramMediaMap { return AttachedSource(media: media, layout: nil) }
        let activity = PeerNameColors.Colors(main: presentation.chat.bubble(isIncoming, isBubbled).link)
        guard let layout = wpMediaLayout(media, websiteName: nil, text: nil, entities: nil, activity: activity, message: message, entry: entry, context: context,
                                         interaction: interaction, presentation: presentation, isIncoming: isIncoming, isBubbled: isBubbled) else { return nil }
        return AttachedSource(media: media, layout: layout)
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
        return Int32(clamping: Int64(message.forwardInfo?.date ?? message.timestamp) + Int64(timeout))
    }

    static func showsSolution(_ poll: TelegramMediaPoll, hasSelected: Bool, isClosed: Bool) -> Bool {
        poll.results.solution != nil && (hasSelected || isClosed)
    }

    private static func explanationSource(_ solution: TelegramMediaPollResults.Solution, message: Message, entry: ChatHistoryEntry, context: any AccountContextProtocol,
                                          interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, isBubbled: Bool) -> ExplanationSource {
        let chat = presentation.chat
        let bubble = chat.bubble(isIncoming, isBubbled)
        let activity = chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: isBubbled)
        let spans = explanationSpans(solution, message: message, context: context, interaction: interaction, presentation: presentation, activity: activity,
                                     isIncoming: isIncoming, isBubbled: isBubbled)
        return ExplanationSource(spans: spans.text, richSpans: spans.rich, activity: activity, linkIsText: bubble.link == bubble.text,
                                 webpage: wpMediaLayout(solution.media, websiteName: L.chatPoll.explanation, text: solution.text, entities: solution.entities,
                                                        activity: activity, message: message, entry: entry, context: context, interaction: interaction,
                                                        presentation: presentation, isIncoming: isIncoming, isBubbled: isBubbled))
    }

    static func explanationSpans(_ solution: TelegramMediaPollResults.Solution, message: Message, context: any AccountContextProtocol, interaction: ChatInteraction,
                                 presentation: TelegramPresentationTheme, activity: PeerNameColors.Colors, isIncoming: Bool, isBubbled: Bool) -> (text: ChatTextSpans, rich: Bool) {
        let bubble = presentation.chat.bubble(isIncoming, isBubbled)
        var spans = ChatTextSpans(segments: [.init(L.chatPoll.explanation, color: activity.main, font: .medium(.text))], color: bubble.text, font: .normal(presentation.fontSize))
        guard !solution.text.trimmed.isEmpty else { return (spans, false) }
        let blocks = ChatTextSpans.Blocks(quote: .init(main: presentation.colors.accent), code: presentation.chat.bubble(false, false).activity, pre: bubble.text,
                                          isDark: presentation.colors.isDark)
        let body = ChatMessageEntities.entitySpans(solution.text, entities: solution.entities, message: nil, context: context, fontSize: presentation.fontSize,
                                                   textColor: bubble.text, linkColor: bubble.link, codeColor: bubble.text, emoji: .embedded(message.associatedMedia),
                                                   blocks: blocks) { type, text in
            ChatMessageEntities.linkValue(type, text: text, message: nil, context: context, openInfo: interaction.openInfo, botCommand: interaction.sendPlainText,
                                          hashtag: interaction.hashtag, applyProxy: interaction.applyProxy, openBank: interaction.openBank,
                                          openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu, confirm: true)
        }
        let detected = ChatHistoryLink.linkValues(in: body.string, type: [.Url], context: context, openInfo: interaction.openInfo)
        let linked = body.overlaying(links: detected, color: bubble.link) ?? body
        let ns = linked.string as NSString
        var start = 0
        var end = ns.length
        let blanks = CharacterSet.whitespacesAndNewlines
        while start < end, let scalar = Unicode.Scalar(ns.character(at: start)), blanks.contains(scalar) { start += 1 }
        while end > start, let scalar = Unicode.Scalar(ns.character(at: end - 1)), blanks.contains(scalar) { end -= 1 }
        spans = spans.appending(ChatTextSpans(segments: [.init("\n", font: .normal(.text))], color: bubble.text, font: .normal(presentation.fontSize)))
            .appending(linked.slice(NSRange(location: start, length: end - start)))
        let rich = !detected.isEmpty || solution.entities.contains { entity in
            switch entity.type {
            case .Spoiler, .CustomEmoji, .Pre, .BlockQuote, .FormattedDate: return true
            default: return false
            }
        }
        return (spans, rich)
    }

    static func shimmeringText(_ spans: ChatTextSpans, maxWidth: CGFloat) -> (text: TelegramTextLayout, shimmer: CGImage?)? {
        let label = spans.paragraph.layout(width: maxWidth).selectable(alwaysStaticItems: true)
        guard label.lineCount > 0 else { return nil }
        return (label, label.blockMask(color: .blackTransparent))
    }


    static func make(_ source: Source, blockWidth: CGFloat) -> Self? {
        let metrics = ChatHistoryMetrics.current
        guard let widths = ChatHistoryStatus.plan("pollWidths", [
            "m": metrics.pollLayout, "block": .double(blockWidth), "solution": .bool(source.showsSolution),
            "media": .bool(source.poll.options.contains(where: { $0.media != nil }))
        ]), let width = widths["width"]?.asFiniteDouble, let textWidth = widths["text"]?.asFiniteDouble,
           let headerWidth = widths["header"]?.asFiniteDouble, let mediaWidth = widths["media"]?.asFiniteDouble,
           let nameWidth = widths["option"]?.asFiniteDouble, headerWidth > 0 else { return nil }
        func translatable(_ value: ChatCardText, maxWidth: CGFloat) -> (text: ChatDrawnSelectableText, shimmer: CGImage?)? {
            guard maxWidth > 0 else { return nil }
            switch value {
            case let .spans(sourceText):
                if source.isTranslateLoading, let loading = ChatHostSelectableText(sourceText, width: maxWidth, mode: .textView, mayItems: true, alwaysStaticItems: true),
                   loading.host.lines.count > 0 {
                    return (loading, loading.blockMask(color: .blackTransparent))
                }
                guard let layout = ChatHostSelectableText(sourceText, width: maxWidth) else { return nil }
                return (layout, nil)
            case let .emoji(spans):
                if source.isTranslateLoading, let loading = shimmeringText(spans, maxWidth: maxWidth) { return loading }
                return text(spans, rich: true, maxWidth: maxWidth, maxLines: nil, interactions: TextViewInteractions(), style: source.style).map { ($0, nil) }
            }
        }
        guard let (title, titleShimmer) = translatable(source.title, maxWidth: headerWidth),
              let type = ChatHostSelectableText(source.type, width: headerWidth, lines: 1) else { return nil }
        var description: ChatDrawnSelectableText?
        var foldedDescription: ChatCompactCaption.Layout?
        if let caption = source.description {
            if let rich = source.descriptionRich {
                guard let layout = rich.body(caption, width: headerWidth) else { return nil }
                foldedDescription = layout
            } else {
                guard let layout = descriptionText(caption, maxWidth: headerWidth, interactions: LinkHooks.shared.globalLinkExecutor(), style: source.style) else { return nil }
                description = layout
            }
        }
        var total: ChatDrawnSelectableText?
        if let string = source.total {
            guard let layout = ChatHostSelectableText(string, width: textWidth, lines: 1) else { return nil }
            total = layout
        }
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        var explanation: ChatLoomDrawnPoll.Explanation?
        var attached: ChatLoomDrawnPoll.Attached?
        if let value = source.attached {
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
                        ? CGSize(width: mediaWidth, height: min(ChatLayoutUtils.contentSize(for: value.media, with: mediaWidth).height, metrics.pollMediaHeight))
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
            if let layout = explanationText(block, maxWidth: textMax, style: source.style?.strokingLinks(source.isBubbled || block.linkIsText)) {
                let size = CGSize(width: textMax + explanationInsets.left + explanationInsets.right,
                                  height: layout.layoutSize.height + explanationInsets.top + explanationInsets.bottom)
                if ChatLoomDrawnChrome.valid(CGRect(origin: .zero, size: size)),
                   ChatLoomReplyBar(colors: block.activity, frame: CGRect(x: 0, y: 0, width: 3, height: size.height)) != nil {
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
        options.reserveCapacity(source.options.count)
        for option in source.options {
            guard let (name, nameShimmer) = translatable(option.name, maxWidth: nameWidth) else { return nil }
            var voteCount: ChatHostSelectableText?
            if option.percent != nil, option.voteCount > 0 {
                let string = ChatTextSpans(Int(option.voteCount).separatedNumber, color: source.grayColor, font: .normal(.small))
                guard let layout = ChatHostSelectableText(string, width: 10_000, lines: 1) else { return nil }
                voteCount = layout
            }
            guard let measure = ChatHistoryStatus.plan("pollAnswerSize", [
                "width": .double(name.layoutSize.width), "height": .double(name.layoutSize.height), "metrics": .record(widths)
            ]), let w = measure["w"]?.asFiniteDouble, let h = measure["h"]?.asFiniteDouble else { return nil }
            let size = CGSize(width: w, height: h)
            options.append(Option(source: option, name: name, nameShimmer: nameShimmer, voteCount: voteCount, contentSize: size))
        }
        guard let layout = ChatHistoryStatus.plan("pollMeasure", [
            "width": .double(width), "spacing": .double(inner), "title": ChatHistoryStatus.size(title.layoutSize),
            "type": ChatHistoryStatus.size(type.layoutSize), "attached": ChatHistoryStatus.size(attached?.size),
            "description": ChatHistoryStatus.size(foldedDescription?.size ?? description?.layoutSize),
            "explanation": ChatHistoryStatus.size(explanation?.size), "total": ChatHistoryStatus.size(total?.layoutSize),
            "options": .list(options.map { ChatHistoryStatus.size($0.contentSize) }), "bubbled": .bool(source.isBubbled),
            "add": .bool(source.canAddOption), "deadline": .bool(source.showResultsIn), "action": .bool(source.actionText != nil)
        ]), let contentWidth = layout["width"]?.asFiniteDouble, let height = layout["height"]?.asFiniteDouble,
           let frames = layout["answers"]?.asList?.compactMap({ ChatHistoryStatus.rect($0) }), frames.count == options.count else { return nil }
        return Self(source: source, width: width, title: title, titleShimmer: titleShimmer, description: description, foldedDescription: foldedDescription, type: type, total: total, options: options, explanation: explanation, attached: attached,
                    contentSize: CGSize(width: contentWidth, height: height), answerFrames: frames)
    }

    static func explanationText(_ block: ExplanationSource, maxWidth: CGFloat, style: RichStyle?) -> ChatDrawnSelectableText? {
        let interactions = LinkHooks.shared.globalLinkExecutor()
        return text(block.spans, rich: block.richSpans, maxWidth: maxWidth, maxLines: explanationMaxLines, interactions: interactions, style: style)
    }

    static func text(_ spans: ChatTextSpans, rich: Bool, maxWidth: CGFloat, maxLines lines: Int?, interactions: TextViewInteractions, style: RichStyle?) -> ChatDrawnSelectableText? {
        guard maxWidth > 0 else { return nil }
        let strokes = style?.strokeLinks == true && !spans.links.isEmpty
        let plain = spans.links.isEmpty && !spans.marks.contains { item in
            switch item.mark {
            case .textUrl, .textMention: return true
            default: return false
            }
        }
        if rich || !(strokes || plain), let style {
            let layout = spans.paragraph.layout(width: maxWidth, lineLimit: lines ?? 0)
            guard !layout.lines.isEmpty else { return nil }
            interactions.isDomainLink = { _, _ in true }
            return layout.selectable(interactions: interactions, mayItems: style.mayItems, alwaysStaticItems: true, strokeLinks: style.strokeLinks, spoilerColor: style.spoilerRevealed ? nil : style.spoilerColor, selectText: style.selectText)
        }
        guard let layout = spans.layout(width: maxWidth, lines: lines ?? 0, mode: .compact), layout.selectionText != nil else { return nil }
        let host = spans.decorated(layout.host, strokesLink: strokes ? { interactions.isDomainLink($0, $1) } : nil)
        return ChatHostSelectableText(host: host, value: spans, interactions: interactions, mayItems: false)
    }

    static func descriptionText(_ caption: ChatCompactCaption.Text, maxWidth: CGFloat, interactions: TextViewInteractions, style: RichStyle?) -> ChatDrawnSelectableText? {
        let spans = caption.spans
        let dated = spans.marks.contains { if case .formattedDate = $0.mark { return true } else { return false } }
        let rich = dated || spans.hasBlocks || !spans.spoilerRanges.isEmpty || !spans.emojis.isEmpty
        return text(spans, rich: rich, maxWidth: maxWidth, maxLines: nil, interactions: interactions, style: style)
    }

    func forceRightLine(_ content: CGSize, right: CGSize) -> Bool {
        let width = source.actionText.map { ChatLoomDrawnPoll.actionStyle($0, color: source.grayColor).size.width } ?? total?.layoutSize.width ?? 0
        return ChatHistoryStatus.plan("pollNeedsLine", [
            "bot": .bool(source.isBotQuiz), "footer": .double(width), "width": .double(content.width), "right": .double(right.width)
        ])?["wrap"]?.isTruthy == true
    }

    var mediaLayout: WPLayout? {
        attached?.layout ?? explanation?.webpage
    }

    func activateWebpage(_ anchor: String, morph: (() -> ModalMorphRegion?)?) -> Bool {
        ChatLoomDrawnRichActions.webpage(anchor, layout: mediaLayout, morph: morph)
    }

    static func isGalleryMedia(_ media: Media) -> Bool {
        if media is TelegramMediaImage { return true }
        guard let file = media as? TelegramMediaFile else { return false }
        return file.isGraphicFile || file.isVideoFile
    }

    func galleryMedias() -> (medias: [Media], optionIndexes: [Data: Int]) {
        var medias: [Media] = []
        var optionIndexes: [Data: Int] = [:]
        if let attached = source.poll.attachedMedia, Self.isGalleryMedia(attached) { medias.append(attached) }
        for option in options {
            guard let media = option.source.media, Self.isGalleryMedia(media) else { continue }
            optionIndexes[option.source.option.opaqueIdentifier] = medias.count
            medias.append(media)
        }
        return (medias, optionIndexes)
    }

    private func openMedia(_ media: Media, index: Int?, interaction: ChatInteraction) -> Bool {
        let message = source.message
        let context = interaction.interactionContext
        if let index {
            showGalleryMedia(context: context, medias: galleryMedias().medias, parent: message, firstIndex: index, firstStableId: ChatHistoryEntryId.mediaId(index, message))
        } else if Self.isGalleryMedia(media) {
            showGalleryMedia(context: context, medias: [media], parent: message, firstIndex: 0, firstStableId: ChatHistoryEntryId.mediaId(0, message))
        } else if let file = media as? TelegramMediaFile, !(file.isSticker || file.isAnimatedSticker || file.isVideoSticker) {
            ChatMediaUIHooks.shared.showQuickLookPreview(context, file, message.chatStableId, nil)
        } else {
            return false
        }
        return true
    }

    func openLayoutMedia(interaction: ChatInteraction) {
        guard let layout = mediaLayout as? WPMediaLayout else { return }
        let isAttached = attached?.layout === layout && Self.isGalleryMedia(layout.media)
        _ = openMedia(layout.media, index: isAttached ? 0 : nil, interaction: interaction)
    }

    func openOptionMedia(_ identifier: Data, interaction: ChatInteraction) -> Bool {
        guard let option = options.first(where: { $0.source.option.opaqueIdentifier == identifier }), let media = option.source.media else { return false }
        if let map = media as? TelegramMediaMap {
            let message = source.message
            openLocationPreview(context: interaction.interactionContext, map: map, peer: message.effectiveAuthor, messageId: message.id)
            return true
        }
        return openMedia(media, index: galleryMedias().optionIndexes[identifier], interaction: interaction)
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
        answerFrames.firstIndex { $0.contains(point) }
    }

    func drawn(presentation: TelegramPresentationTheme) -> ChatLoomDrawnPoll.Card {
        let poll = source.poll
        let anyOptionHasMedia = poll.options.contains(where: { $0.media != nil })
        let isIncoming = source.isIncoming
        let options = options.map { option in
            let value = option.source
            return ChatLoomPollOption(identifier: value.option.opaqueIdentifier, nameText: option.name, nameShimmer: option.nameShimmer, percent: value.percent, realPercent: value.realPercent,
                                      isSelected: value.isSelected, isIncoming: isIncoming, isBubbled: source.isBubbled, isLoading: value.isLoading, isCorrect: value.isCorrect,
                                      isQuiz: poll.isQuiz, isMultipleSelected: value.isMultipleSelected, isMultipleChoice: poll.isMultiple,
                                      recentVoters: value.recentVoters, voteCountText: option.voteCount, media: value.media,
                                      anyOptionHasMedia: anyOptionHasMedia, hideResults: value.hideResults, contentHeight: option.contentSize.height,
                                      leftOptionInset: ChatHistoryMetrics.current.pollAnswerLeading,
                                      percentImage: presentation.chat.pollPercentAnimatedIcon(isIncoming, source.isBubbled, value: Int(value.realPercent)),
                                      presentation: presentation)
        }
        return ChatLoomDrawnPoll.Card(message: source.message, poll: poll, presentation: presentation, isIncoming: isIncoming, isBubbled: source.isBubbled,
                                      options: options, optionMedia: options.map { $0.media }, title: title, titleShimmer: titleShimmer, description: description, foldedDescription: foldedDescription, type: type, total: total,
                                      actionText: source.actionText, actionEnabled: source.actionEnabled, canAddOption: source.canAddOption, showResultsIn: source.showResultsIn,
                                      showsSolution: source.showsSolution,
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

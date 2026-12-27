import Postbox
import TelegramCore

public extension Message {
    var audioTranscription: AudioTranscriptionMessageAttribute? { attributes.lazy.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first }
    var summarizeAttribute: SummarizationMessageAttribute? { attributes.lazy.compactMap { $0 as? SummarizationMessageAttribute }.first }

    func translationAttribute(toLang: String) -> TranslationMessageAttribute? {
        attributes.lazy.compactMap { $0 as? TranslationMessageAttribute }.first { $0.toLang == toLang }
    }

    func translatedText(toLang: String) -> (text: String, entities: [MessageTextEntity])? {
        guard let translation = translationAttribute(toLang: toLang), !translation.text.isEmpty else { return nil }
        let line = 0 ..< translation.text.utf16.count, open = translation.entities.filter { $0.type != .Spoiler }
        let hidden = attributes.lazy.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities.filter { $0.type == .Spoiler } ?? []
        let known = translation.entities.filter { $0.type == .Spoiler && $0.range.overlaps(line) }
        return (translation.text, known.count < hidden.count ? open + [MessageTextEntity(range: line, type: .Spoiler)] : translation.entities)
    }

    func hasTranslationAttribute(toLang: String) -> Bool {
        guard let attribute = translationAttribute(toLang: toLang) else { return false }
        return (media.first as? TelegramMediaPoll)?.results.solution == nil || attribute.pollSolution != nil
    }
}

public extension TelegramMediaPoll {
    var textForTranslation: (text: String, entities: [MessageTextEntity]) {
        var text = self.text + "\n"
        var entities = textEntities
        for option in options {
            text += "\n🔘 \(option.text)"
            let start = text.utf16.count - option.text.utf16.count
            entities += option.entities.map { .init(range: $0.range.lowerBound + start ..< $0.range.upperBound + start, type: $0.type) }
        }
        return (text, entities)
    }

    func translated(_ attribute: TranslationMessageAttribute) -> TelegramMediaPoll {
        let options = attribute.additional.count != self.options.count ? self.options : zip(self.options, attribute.additional).map { option, value in
            TelegramMediaPollOption(text: value.text, entities: value.entities, opaqueIdentifier: option.opaqueIdentifier, media: option.media, date: option.date, addedBy: option.addedBy)
        }
        let solution = attribute.pollSolution.map { .init(text: $0.text, entities: $0.entities, media: results.solution?.media) } ?? results.solution
        let translatedResults = TelegramMediaPollResults(voters: results.voters, totalVoters: results.totalVoters, recentVoters: results.recentVoters, solution: solution,
                                                         hasUnseenVotes: results.hasUnseenVotes, canViewStats: results.canViewStats)
        return TelegramMediaPoll(pollId: pollId, publicity: publicity, kind: kind, text: attribute.text, textEntities: attribute.entities, options: options,
                                 correctAnswers: correctAnswers, results: translatedResults, isClosed: isClosed, deadlineTimeout: deadlineTimeout, deadlineDate: deadlineDate,
                                 pollHash: pollHash, openAnswers: openAnswers, revotingDisabled: revotingDisabled, shuffleAnswers: shuffleAnswers,
                                 hideResultsUntilClose: hideResultsUntilClose, isCreator: isCreator, attachedMedia: attachedMedia,
                                 restrictToSubscribers: restrictToSubscribers, countries: countries)
    }
}

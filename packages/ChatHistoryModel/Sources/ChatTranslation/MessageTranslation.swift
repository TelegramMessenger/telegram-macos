import Postbox
import TelegramCore

public extension Message {
    var audioTranscription: AudioTranscriptionMessageAttribute? { attributes.lazy.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first }
    var summarizeAttribute: SummarizationMessageAttribute? { attributes.lazy.compactMap { $0 as? SummarizationMessageAttribute }.first }

    func translationAttribute(toLang: String) -> TranslationMessageAttribute? {
        attributes.lazy.compactMap { $0 as? TranslationMessageAttribute }.first { $0.toLang == toLang }
    }

    func hasTranslationAttribute(toLang: String) -> Bool {
        guard let attribute = translationAttribute(toLang: toLang) else { return false }
        return (media.first as? TelegramMediaPoll)?.results.solution == nil || attribute.pollSolution != nil
    }
}

public extension TelegramMediaPoll {
    var textForTranslation: (text: String, entities: [MessageTextEntity]) {
        var text = self.text
        var entities = textEntities
        text += "\n"
        for option in options {
            text += "\n🔘 \(option.text)"
            for entity in option.entities {
                var current = entity
                current.range = entity.range.lowerBound + text.utf16.count - option.text.utf16.count ..< entity.range.upperBound + text.utf16.count - option.text.utf16.count
                entities.append(current)
            }
        }
        return (text, entities)
    }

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

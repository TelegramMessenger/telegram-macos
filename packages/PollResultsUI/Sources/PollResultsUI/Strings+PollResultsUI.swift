import Foundation
import Localization

enum L {
    enum chat {
        static func pollTotalVotes1(_ p1: Int) -> String { Localization.translate(key: "Chat.Poll.TotalVotes1_other", pluralHashes: .init(zeroHolder: 0x83d06bd2d391b3ac, zero: 0x548c6899c5f6f8ff, one: 0xb8fdf71fe1f1735b, two: 0xa686a9826bbd5a16, few: 0x3da41b8df0c47972, many: 0x56e2df188c2f9de3, other: 0xe12fc76fa7187cf9), [p1]) }
        static func quizTotalVotes(_ p1: Int) -> String { Localization.translate(key: "Chat.Quiz.TotalVotes_other", pluralHashes: .init(zeroHolder: 0x1da4a956bea0b5b7, zero: 0xf0121ae1c7cc257f, one: 0xaf03905d00a4d4e4, two: 0xe9ebf536d69d5533, few: 0xb6744416c800b485, many: 0xf04d533cf95523a9, other: 0xa2f4bb49eb31c138), [p1]) }
    }

    enum messagePollStats {
        static var title: String { Localization.translate(key: "MessagePollStats.Title", hash: 0xae360ffa423da05d) }
        static var voteTimeline: String { Localization.translate(key: "MessagePollStats.VoteTimeline", hash: 0xb64fda29bf51d5bd) }
    }

    enum modal {
        static var send: String { Localization.translate(key: "Modal.Send", hash: 0xdd61767489acc34f) }
    }

    enum newPoll {
        static var allowAddingDesc: String { Localization.translate(key: "NewPoll.AllowAddingDesc", hash: 0xf74cb8de42c7909e) }
        static var allowAddingOptions: String { Localization.translate(key: "NewPoll.AllowAddingOptions", hash: 0xe69dfe74d9729df2) }
        static var allowMultipleAnswers: String { Localization.translate(key: "NewPoll.AllowMultipleAnswers", hash: 0x4c504a0bb87fb4b4) }
        static var allowMultipleDesc: String { Localization.translate(key: "NewPoll.AllowMultipleDesc", hash: 0x4b698f12eae4714d) }
        static var allowRevoting: String { Localization.translate(key: "NewPoll.AllowRevoting", hash: 0xa446ec2ce2322c7c) }
        static var allowRevotingDesc: String { Localization.translate(key: "NewPoll.AllowRevotingDesc", hash: 0x4dbea2bd2f14e7c9) }
        static var allowedCountries: String { Localization.translate(key: "NewPoll.AllowedCountries", hash: 0x268df7447f314bfd) }
        static var attachDelete: String { Localization.translate(key: "NewPoll.AttachDelete", hash: 0x1730a443254be002) }
        static var attachFile: String { Localization.translate(key: "NewPoll.AttachFile", hash: 0x3e8b9381704886a2) }
        static var attachLocation: String { Localization.translate(key: "NewPoll.AttachLocation", hash: 0x05258589b56a65d1) }
        static var attachPhotoVideo: String { Localization.translate(key: "NewPoll.AttachPhotoVideo", hash: 0xc90cdacb5099937d) }
        static var attachSticker: String { Localization.translate(key: "NewPoll.AttachSticker", hash: 0x89253c4481c7f302) }
        static var correctAnswerDescMultiple: String { Localization.translate(key: "NewPoll.CorrectAnswerDescMultiple", hash: 0x4835a0577b75173e) }
        static var correctAnswerDescSingle: String { Localization.translate(key: "NewPoll.CorrectAnswerDescSingle", hash: 0x84216f6de4679053) }
        static func countriesCount(_ p1: Int) -> String { Localization.translate(key: "NewPoll.CountriesCount_other", pluralHashes: .init(zeroHolder: 0xc215126fda767940, zero: 0xe09eb4573ad4a476, one: 0xcb5bc84d2a98769c, two: 0x5659df4e590dece4, few: 0x1e12b5b467782df3, many: 0xcbc5612199237c78, other: 0x0a518a2363ecc847), [p1]) }
        static var countriesNone: String { Localization.translate(key: "NewPoll.CountriesNone", hash: 0xed398b9d7904f868) }
        static var custom: String { Localization.translate(key: "NewPoll.Custom", hash: 0xb777be144fe99f53) }
        static var dateFormat: String { Localization.translate(key: "NewPoll.DateFormat", hash: 0xaf770b7badf39fa6) }
        static var deadline: String { Localization.translate(key: "NewPoll.Deadline", hash: 0xb7f91d736a794127) }
        static var descriptionPlaceholder: String { Localization.translate(key: "NewPoll.DescriptionPlaceholder", hash: 0x9330779d14cfa0fe) }
        static var disacardConfirm: String { Localization.translate(key: "NewPoll.DisacardConfirm", hash: 0xb92b3e4f6e53053b) }
        static var disacardConfirmHeader: String { Localization.translate(key: "NewPoll.DisacardConfirmHeader", hash: 0xbaab2bcd4e451831) }
        static var disacardConfirmNo: String { Localization.translate(key: "NewPoll.DisacardConfirm.No", hash: 0x974d313e0cbc844a) }
        static var disacardConfirmYes: String { Localization.translate(key: "NewPoll.DisacardConfirm.Yes", hash: 0x15fc8fbdd1ff9f97) }
        static var duration: String { Localization.translate(key: "NewPoll.Duration", hash: 0x473d4e705b619893) }
        static var duration1Hour: String { Localization.translate(key: "NewPoll.Duration.1Hour", hash: 0xc774a3cca543e46e) }
        static var duration24Hours: String { Localization.translate(key: "NewPoll.Duration.24Hours", hash: 0xe8433afcc8a9359a) }
        static var duration3Hours: String { Localization.translate(key: "NewPoll.Duration.3Hours", hash: 0x7ee176ce7abc7d8a) }
        static var duration72Hours: String { Localization.translate(key: "NewPoll.Duration.72Hours", hash: 0xf2b4423826a624dc) }
        static var duration8Hours: String { Localization.translate(key: "NewPoll.Duration.8Hours", hash: 0xb7a322bf69238ae3) }
        static func durationHours(_ p1: Int) -> String { Localization.translate(key: "NewPoll.Duration.Hours_other", pluralHashes: .init(zeroHolder: 0x5300d957a02cddbb, zero: 0x9ff24ec5a8d66cab, one: 0x9a48d243545cc718, two: 0x4d30c371b0943100, few: 0xd2f7544fc3c36d49, many: 0x9a694f9c73b9ace4, other: 0x12fed42e30127885), [p1]) }
        static var explanationDesc: String { Localization.translate(key: "NewPoll.Explanation.Desc", hash: 0xd856ec7cb14dc645) }
        static var explanationHeader: String { Localization.translate(key: "NewPoll.Explanation.Header", hash: 0xf764bb312548e422) }
        static var explanationPlaceholder: String { Localization.translate(key: "NewPoll.Explanation.Placeholder", hash: 0x70c18f6000698b93) }
        static var hideResults: String { Localization.translate(key: "NewPoll.HideResults", hash: 0x60891546ea88907c) }
        static var hideResultsDesc: String { Localization.translate(key: "NewPoll.HideResultsDesc", hash: 0xbe2fe6a6c0aaa0fe) }
        static var limitByCountry: String { Localization.translate(key: "NewPoll.LimitByCountry", hash: 0x3350f29bb94cf0a3) }
        static var limitByCountryDesc: String { Localization.translate(key: "NewPoll.LimitByCountryDesc", hash: 0x2002da77b61ed973) }
        static var limitDuration: String { Localization.translate(key: "NewPoll.LimitDuration", hash: 0x0541344f4ddfc7b5) }
        static var limitDurationDesc: String { Localization.translate(key: "NewPoll.LimitDurationDesc", hash: 0xe5b8a7bd190a434d) }
        static var mediaUploading: String { Localization.translate(key: "NewPoll.MediaUploading", hash: 0xdec6ddf19cce8fe2) }
        static var optionsAddOption: String { Localization.translate(key: "NewPoll.OptionsAddOption", hash: 0x8925cfdc35e24c0e) }
        static func optionsDescription(_ p1: Int) -> String { Localization.translate(key: "NewPoll.OptionsDescription_other", pluralHashes: .init(zeroHolder: 0xde4cc9fe2866e31a, zero: 0x825e9ad9624182ca, one: 0x771a76b70ce060d4, two: 0xcf92ff272b1307d2, few: 0x00779603780e940a, many: 0x06ae620531587261, other: 0x22ddcbc6b1c4e775), [p1]) }
        static var optionsDescriptionLimitReached: String { Localization.translate(key: "NewPoll.OptionsDescriptionLimitReached", hash: 0xaaf3f685df677fb1) }
        static func optionsDescriptionMinimum(_ p1: Int) -> String { Localization.translate(key: "NewPoll.OptionsDescriptionMinimum_other", pluralHashes: .init(zeroHolder: 0x226c628fb4ac4a5d, zero: 0xaa48599c66e4870a, one: 0xda1332e14ab5cd3a, two: 0xd07dc9e097e324c8, few: 0xe71c0ea731ada1d7, many: 0xea84146059be5dcd, other: 0xd7288825dbb92253), [p1]) }
        static var optionsHeader: String { Localization.translate(key: "NewPoll.OptionsHeader", hash: 0x4819b0fb176e4393) }
        static var optionsPlaceholder: String { Localization.translate(key: "NewPoll.OptionsPlaceholder", hash: 0xe63e1573b2b86741) }
        static var pollEnds: String { Localization.translate(key: "NewPoll.PollEnds", hash: 0xd04a749665e50195) }
        static var questionHeader: String { Localization.translate(key: "NewPoll.QuestionHeader", hash: 0xbc0d2a3dab61e7b8) }
        static func questionHeaderLimit(_ p1: Int) -> String { Localization.translate(key: "NewPoll.QuestionHeaderLimit", hash: 0xff038e60a33e5e39, [p1]) }
        static var questionPlaceholder: String { Localization.translate(key: "NewPoll.QuestionPlaceholder", hash: 0x6f7fcf163d09db99) }
        static var quizTooltip: String { Localization.translate(key: "NewPoll.QuizTooltip", hash: 0x81ce0112252229ad) }
        static var restrictToSubscribers: String { Localization.translate(key: "NewPoll.RestrictToSubscribers", hash: 0x877e893acc56695a) }
        static var restrictToSubscribersDesc: String { Localization.translate(key: "NewPoll.RestrictToSubscribersDesc", hash: 0x3e58c7b2e11f7de9) }
        static var setCorrectAnswer: String { Localization.translate(key: "NewPoll.SetCorrectAnswer", hash: 0xda5da00d6a530e31) }
        static var setDeadline: String { Localization.translate(key: "NewPoll.SetDeadline", hash: 0x2e8a34f4a00ecb08) }
        static var settingsHeader: String { Localization.translate(key: "NewPoll.SettingsHeader", hash: 0x3ef701ad65e4f916) }
        static var showWhoVoted: String { Localization.translate(key: "NewPoll.ShowWhoVoted", hash: 0x9ab67479a0a41eb2) }
        static var showWhoVotedDesc: String { Localization.translate(key: "NewPoll.ShowWhoVotedDesc", hash: 0x515911cc810e50b3) }
        static var shuffleDesc: String { Localization.translate(key: "NewPoll.ShuffleDesc", hash: 0x5d1ab65d258818b0) }
        static var shuffleOptions: String { Localization.translate(key: "NewPoll.ShuffleOptions", hash: 0x76ca9ba70067ac2b) }
        static var title: String { Localization.translate(key: "NewPoll.Title", hash: 0x55c653a82347963f) }
    }

    enum newTodo {
        static var actionSend: String { Localization.translate(key: "NewTodo.Action.Send", hash: 0x7b4ad7a9263240dd) }
        static var inputTaskPlaceholder: String { Localization.translate(key: "NewTodo.Input.Task.Placeholder", hash: 0xba9c104489c57d29) }
        static var inputTitlePlaceholder: String { Localization.translate(key: "NewTodo.Input.Title.Placeholder", hash: 0x796bedd6f4f8bcb9) }
        static var optionAdd: String { Localization.translate(key: "NewTodo.Option.Add", hash: 0x15c323a7fadd6584) }
        static var sectionChecklist: String { Localization.translate(key: "NewTodo.Section.Checklist", hash: 0xa67120d47d1e904a) }
        static var titleCreate: String { Localization.translate(key: "NewTodo.Title.Create", hash: 0xd495672599bebdc8) }
        static var toggleOthersCanAppend: String { Localization.translate(key: "NewTodo.Toggle.OthersCanAppend", hash: 0xc17af694e254c87e) }
        static var toggleOthersCanComplete: String { Localization.translate(key: "NewTodo.Toggle.OthersCanComplete", hash: 0x3db14ab9a75b2c46) }
    }

    enum pollResults {
        static var collapse: String { Localization.translate(key: "PollResults.Collapse", hash: 0x6f1fdafa9cdc1d35) }
        static func loadMore(_ p1: Int) -> String { Localization.translate(key: "PollResults.LoadMore_other", pluralHashes: .init(zeroHolder: 0xaa8e1148dcd3ba5c, zero: 0x86334df12c9ffa51, one: 0xf740e2ae8caafeec, two: 0xa885bf95ed3af0f6, few: 0x43bfb9d62b625720, many: 0x84fa5ca4884153f2, other: 0x2d33a496bb2bb522), [p1]) }
    }

    enum text {
        static var copy: String { Localization.translate(key: "Text.Copy", hash: 0x20da3902280f6905) }
    }

    enum voiceOver {
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonFile: String { Localization.translate(key: "VoiceOver.Common.File", hash: 0x9918581b0ebd50e4) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonLocation: String { Localization.translate(key: "VoiceOver.Common.Location", hash: 0xac6aef8d5fba7039) }
        static var commonOptions: String { Localization.translate(key: "VoiceOver.Common.Options", hash: 0xe98848e19e09cbd9) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonSelect: String { Localization.translate(key: "VoiceOver.Common.Select", hash: 0xcbf0d0cb93fe14de) }
        static var commonSticker: String { Localization.translate(key: "VoiceOver.Common.Sticker", hash: 0x061db21fe4377450) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
    }
}

import Foundation

public enum TelegramVocabulary {
    static let strongPrefixes: [String] = [
        "unread", "telegram",
        "ungelesen", "verpasst",
        "leido", "ongelezen", "gemist",
        "okunmam", "kacird", "kacır",
        "nieprzeczytan", "przegapil", "przegapił",
        "непрочитан", "пропустив", "пропустила", "пропустил",
        "neprecten", "zmeskal",
        "olast", "missat", "ulaest", "ulæst", "ulest",
        "lukemat", "olvasatlan", "necitit",
        "αδιαβαστ", "अपठित", "dibaca"
    ]

    static let strongWords: Set<String> = ["manque", "perdi", "perso", "persi", "lus", "lidas", "lidos"]

    static let strongFragments: [String] = [
        "未読", "見逃", "未读", "未讀", "错过", "錯過",
        "읽지", "안읽은", "놓친",
        "ยังไม่ได้อ่าน",
        "مقروء", "فاتني",
        "פספס"
    ]

    static let weakPrefixes: [String] = [
        "messag", "msgs", "chat", "nachricht", "discussion", "conversation",
        "mensaj", "conversacion", "messaggi", "mensage", "conversa",
        "bericht", "mesaj", "sohbet", "wiadomos", "czat",
        "повідомлен", "сообщ", "чат", "письм",
        "zprav", "meddelande", "chatt", "besked", "melding",
        "viest", "keskustelu", "uzenet", "cseveg",
        "μηνυμα", "συνομιλ",
        "संदेश", "मैसेज", "चैट", "বার্তা", "মেসেজ",
        "obrolan"
    ]

    static let weakWords: Set<String> = ["msg", "dm", "dms", "pesan", "nhan", "chuyen", "đoc"]

    static let weakFragments: [String] = [
        "メッセージ", "チャット", "消息", "信息", "聊天", "訊息",
        "메시지", "채팅",
        "ข้อความ", "แชท",
        "رساله", "رسالة", "رسائل", "محادث",
        "הודע", "צאט",
        "پیام", "چت"
    ]

    static let excluded: [String] = ["chatgpt", "chatbot"]
    static let telegramNames: [String] = ["telegram", "телеграм", "телеграмм", "телега", "テレグラム", "电报", "電報", "텔레그램", "تلگرام", "تيليجرام", "تلغرام", "טלגרם", "τελεγκραμ", "टेलीग्राम"]

    public static func namesTelegram(_ text: String) -> Bool {
        let packed = compact(text)
        return telegramNames.contains { packed.contains(compact($0)) }
    }

    static let mailWords: [String] = ["mail", "email", "correo", "courriel", "posta", "почт", "письм", "лист", "邮件", "郵件", "メール", "이메일", "بريد", "מייל", "inbox"]
    static let unreadExceptions: [String] = ["unreadab"]
    static let instantWords = 6

    struct InstantLanguage {
        enum Order {
            case any
            case unreadFirst
            case messageFirst
        }

        let code: String
        let unread: [String]
        let nouns: [String]
        let phrases: [String]
        let messages: [String]
        let messagePrefixes: [String]
        let show: [String]
        let count: [String]
        let glue: [String]
        let order: Order
    }

    static let instantLanguages: [InstantLanguage] = [
        InstantLanguage(code: "en", unread: ["unread"], nouns: [], phrases: [], messages: ["messages", "msgs", "chats", "dms", "conversations"], messagePrefixes: [], show: ["show", "list", "show me"], count: ["how many"], glue: ["my", "all", "any", "the", "in"], order: .any),
        InstantLanguage(code: "de", unread: ["ungelesen"], nouns: [], phrases: [], messages: ["nachrichten", "chats", "unterhaltungen"], messagePrefixes: [], show: ["zeig", "zeige", "zeigen", "liste", "zeig mir", "zeige mir"], count: ["wie viele", "wie viel"], glue: ["meine", "meinen", "mein", "habe", "ich", "gibt", "es", "in", "im", "die"], order: .any),
        InstantLanguage(code: "fr", unread: [], nouns: [], phrases: ["non lu", "non lus", "non lue", "non lues"], messages: ["messages", "discussions", "conversations", "chats"], messagePrefixes: [], show: ["montre", "montre moi", "affiche", "liste"], count: ["combien"], glue: ["mes", "les", "de", "des", "tous", "quels", "quelles", "il y a", "j ai", "y a t il"], order: .any),
        InstantLanguage(code: "es", unread: [], nouns: [], phrases: ["no leído", "no leídos", "no leída", "no leídas", "sin leer"], messages: ["mensajes", "chats", "conversaciones"], messagePrefixes: [], show: ["muestra", "muéstrame", "muéstreme", "lista"], count: ["cuántos", "cuántas"], glue: ["mis", "los", "las", "hay", "tengo", "todos", "todas", "mi"], order: .any),
        InstantLanguage(code: "pt", unread: [], nouns: [], phrases: ["não lida", "não lidas", "não lido", "não lidos"], messages: ["mensagens", "conversas", "chats"], messagePrefixes: [], show: ["mostra", "mostre", "mostrar", "lista"], count: ["quantos", "quantas"], glue: ["meus", "minhas", "as", "os", "tenho", "há", "todas", "todos"], order: .any),
        InstantLanguage(code: "it", unread: [], nouns: [], phrases: ["non letto", "non letti", "non letta", "non lette"], messages: ["messaggi", "chat", "conversazioni"], messagePrefixes: [], show: ["mostra", "mostrami", "elenca"], count: ["quanti", "quante"], glue: ["miei", "mie", "i", "gli", "le", "ho", "ci sono", "tutti", "ancora"], order: .any),
        InstantLanguage(code: "nl", unread: ["ongelezen"], nouns: [], phrases: [], messages: ["berichten", "chats", "gesprekken"], messagePrefixes: [], show: ["toon", "laat zien"], count: ["hoeveel"], glue: ["mijn", "heb", "ik", "alle"], order: .any),
        InstantLanguage(code: "tr", unread: ["okunmamış"], nouns: [], phrases: [], messages: ["sohbet", "sohbetler"], messagePrefixes: ["mesaj"], show: ["göster"], count: ["kaç"], glue: ["var", "benim", "tüm"], order: .any),
        InstantLanguage(code: "pl", unread: ["nieprzeczytan"], nouns: [], phrases: [], messages: ["wiadomości", "czaty", "czatach"], messagePrefixes: [], show: ["pokaż"], count: ["ile"], glue: ["moje", "mam", "wszystkie", "w"], order: .any),
        InstantLanguage(code: "uk", unread: ["непрочитан"], nouns: [], phrases: [], messages: ["повідомлення", "повідомлень", "чати", "чатах", "чатів"], messagePrefixes: [], show: ["покажи"], count: ["скільки"], glue: ["мої", "всі", "є", "у мене", "в"], order: .any),
        InstantLanguage(code: "ru", unread: ["непрочитан"], nouns: [], phrases: [], messages: ["сообщения", "сообщений", "чаты", "чатах", "чатов"], messagePrefixes: [], show: ["покажи"], count: ["сколько"], glue: ["мои", "все", "есть", "у меня", "в"], order: .any),
        InstantLanguage(code: "cs", unread: ["nepřečten"], nouns: [], phrases: [], messages: ["zprávy", "zpráv", "chaty"], messagePrefixes: [], show: ["ukaž"], count: ["kolik"], glue: ["moje", "mám", "všechny", "v"], order: .any),
        InstantLanguage(code: "sv", unread: ["oläst"], nouns: [], phrases: [], messages: ["meddelande", "meddelanden", "chattar"], messagePrefixes: [], show: ["visa"], count: ["hur många"], glue: ["mina", "har", "jag", "alla"], order: .any),
        InstantLanguage(code: "da", unread: ["ulæst"], nouns: [], phrases: [], messages: ["beskeder", "chats"], messagePrefixes: [], show: ["vis"], count: ["hvor mange"], glue: ["mine", "har", "jeg", "alle"], order: .any),
        InstantLanguage(code: "no", unread: ["ulest"], nouns: [], phrases: [], messages: ["meldinger", "chatter"], messagePrefixes: [], show: ["vis"], count: ["hvor mange"], glue: ["mine", "har", "jeg", "alle"], order: .any),
        InstantLanguage(code: "fi", unread: ["lukematon", "lukemattomat", "lukemattomien"], nouns: [], phrases: [], messages: ["viestit", "viestien", "keskustelut"], messagePrefixes: [], show: ["näytä"], count: ["kuinka monta"], glue: ["minun", "kaikki"], order: .any),
        InstantLanguage(code: "hu", unread: ["olvasatlan"], nouns: [], phrases: [], messages: ["üzenetek", "üzeneteim", "csevegések"], messagePrefixes: [], show: ["mutasd", "mutasd meg"], count: ["hány", "mennyi"], glue: ["az", "van", "vannak"], order: .any),
        InstantLanguage(code: "ro", unread: ["necitit"], nouns: [], phrases: [], messages: ["mesaje", "mesajele", "conversații", "chaturi"], messagePrefixes: [], show: ["arată"], count: ["câte", "câți"], glue: ["mele", "am", "toate"], order: .any),
        InstantLanguage(code: "el", unread: ["αδιάβαστ"], nouns: [], phrases: [], messages: ["μηνύματα", "συνομιλίες"], messagePrefixes: [], show: ["δείξε"], count: ["πόσα"], glue: ["τα", "μου", "έχω"], order: .any),
        InstantLanguage(code: "id", unread: [], nouns: [], phrases: ["belum dibaca", "belum terbaca"], messages: ["pesan", "obrolan", "chat"], messagePrefixes: [], show: ["tampilkan", "lihat"], count: ["berapa"], glue: ["yang", "ada", "semua"], order: .messageFirst),
        InstantLanguage(code: "hi", unread: ["अपठित"], nouns: [], phrases: [], messages: ["संदेश", "मैसेज", "चैट"], messagePrefixes: [], show: ["दिखाओ", "दिखाएं", "दिखाइए"], count: ["कितने", "कितनी"], glue: ["मेरे", "सभी"], order: .any),
        InstantLanguage(code: "zh", unread: [], nouns: ["未读", "未讀"], phrases: [], messages: ["消息", "信息", "聊天", "訊息", "会话", "對話"], messagePrefixes: [], show: ["显示", "顯示", "给我看", "看看", "列出"], count: ["多少条", "多少个", "多少個", "多少", "几条", "几个", "幾條", "幾個"], glue: ["的", "我", "有", "我的"], order: .unreadFirst),
    ]

    static let exactUnread: [String] = [
        "未読", "未読メッセージ", "未読のメッセージ", "未読メッセージを見せて", "未読メッセージを表示", "未読メッセージを表示して", "未読メッセージはありますか",
        "未読のチャット", "未読チャット", "未読ありますか", "未読はありますか", "未読メッセージを確認して", "未読を見せて",
        "안 읽은 메시지", "안읽은 메시지", "읽지 않은 메시지", "안 읽은 메시지 보여줘", "읽지 않은 메시지 보여줘", "안 읽은 채팅", "안 읽은 메시지 알려줘",
        "الرسائل غير المقروءة", "رسائل غير مقروءة", "اعرض الرسائل غير المقروءة", "المحادثات غير المقروءة", "هل لدي رسائل غير مقروءة", "هل توجد رسائل غير مقروءة", "أرني الرسائل غير المقروءة",
        "tin nhắn chưa đọc", "các tin nhắn chưa đọc", "xem tin nhắn chưa đọc", "hiển thị tin nhắn chưa đọc", "có tin nhắn chưa đọc không", "có tin nhắn nào chưa đọc không", "cho tôi xem tin nhắn chưa đọc",
        "ข้อความที่ยังไม่ได้อ่าน", "ข้อความที่ยังไม่อ่าน", "แสดงข้อความที่ยังไม่ได้อ่าน", "มีข้อความที่ยังไม่ได้อ่านไหม", "มีข้อความที่ยังไม่ได้อ่านไหมครับ", "มีข้อความที่ยังไม่ได้อ่านไหมคะ",
        "有未读消息吗", "有没有未读消息", "查看未读消息", "显示未读消息",
        "afficher les messages non lus", "est ce que j ai des messages non lus", "mostrar mensajes no leídos", "ver mensajes no leídos",
        "me mostra as mensagens não lidas", "do i have any unread messages", "do i have unread messages",
        "הודעות שלא נקראו", "הצג הודעות שלא נקראו", "האם יש לי הודעות שלא נקראו", "پیام های خوانده نشده", "پیام‌های خوانده نشده", "پیام های نخوانده",
        "was habe ich verpasst", "qu est ce que j ai manqué", "qu ai je manqué", "qué me perdí", "que me perdí", "o que eu perdi",
        "cosa mi sono perso", "cosa mi sono persa", "wat heb ik gemist", "neler kaçırdım", "ne kaçırdım", "co przegapiłem", "co przegapiłam",
        "що я пропустив", "що я пропустила", "co jsem zmeškal", "co jsem zmeškala", "vad har jag missat", "hvad har jeg gået glip af",
        "hva har jeg gått glipp av", "mitä olen missannut", "miről maradtam le", "ce am ratat", "τι έχασα", "मैंने क्या मिस किया",
        "apa yang saya lewatkan", "tôi đã bỏ lỡ gì", "何か見逃した", "見逃したメッセージ", "我错过了什么", "我錯過了什麼", "내가 뭘 놓쳤어",
        "ฉันพลาดอะไรไป", "ماذا فاتني", "מה פספסתי"
    ]
    static let exactUnreadCount: [String] = [
        "未読件数", "未読は何件", "未読メッセージは何件", "未読メッセージは何件ありますか", "未読は何件ありますか",
        "안 읽은 메시지 몇 개", "안 읽은 메시지 몇 개야", "읽지 않은 메시지 몇 개",
        "كم رسالة غير مقروءة", "كم عدد الرسائل غير المقروءة",
        "bao nhiêu tin nhắn chưa đọc", "có bao nhiêu tin nhắn chưa đọc",
        "มีข้อความที่ยังไม่ได้อ่านกี่ข้อความ", "ข้อความที่ยังไม่ได้อ่านมีกี่ข้อความ",
        "quantas mensagens não lidas eu tenho", "kaç tane okunmamış mesaj var",
        "כמה הודעות שלא נקראו", "כמה הודעות שלא נקראו יש לי", "چند پیام خوانده نشده دارم", "چند پیام نخوانده دارم"
    ]
    static let exactChats: [String] = [
        "meine chats", "zeig meine chats", "zeige meine chats", "liste meine chats", "meine unterhaltungen",
        "mes discussions", "mes conversations", "affiche mes discussions", "montre mes discussions", "liste mes discussions", "montre mes conversations",
        "mis chats", "mis conversaciones", "muestra mis chats", "muéstrame mis chats", "lista mis chats", "muéstrame mis conversaciones",
        "meus chats", "minhas conversas", "mostra minhas conversas", "mostre minhas conversas", "mostrar minhas conversas",
        "le mie chat", "mostra le mie chat", "mostrami le mie chat", "elenca le mie chat", "le mie conversazioni",
        "mijn chats", "toon mijn chats", "mijn gesprekken", "sohbetlerim", "sohbetlerimi göster",
        "moje czaty", "pokaż moje czaty", "moje rozmowy", "pokaż moje rozmowy", "мої чати", "покажи мої чати",
        "moje chaty", "ukaž moje chaty", "mina chattar", "visa mina chattar", "mine chats", "vis mine chats", "mine samtaler", "vis mine samtaler",
        "keskusteluni", "näytä keskusteluni", "csevegéseim", "mutasd a csevegéseimet", "conversațiile mele", "arată conversațiile mele",
        "οι συνομιλίες μου", "δείξε τις συνομιλίες μου", "obrolan saya", "tampilkan chat saya", "daftar chat saya",
        "các cuộc trò chuyện của tôi", "danh sách chat", "मेरी चैट", "मेरे चैट दिखाओ", "محادثاتي", "اعرض محادثاتي", "قائمة المحادثات",
        "הצ'אטים שלי", "چت های من", "チャット一覧", "トーク一覧", "チャット一覧を見せて", "我的聊天", "聊天列表", "显示聊天列表",
        "채팅 목록", "내 채팅", "채팅 목록 보여줘", "대화 목록", "แชทของฉัน", "รายการแชท"
    ]
    static let foldedExactChats = Set(exactChats.map(exactKey))
    static let foldedExactUnread = Set(exactUnread.map(exactKey))
    static let foldedExactUnreadCount = Set(exactUnreadCount.map(exactKey))

    static func exactKey(_ text: String) -> String {
        let marks = String(String.UnicodeScalarView(text.unicodeScalars.filter { !(0x064B...0x065F).contains($0.value) && ![0x0670, 0x0640, 0x200C, 0x200D].contains($0.value) }))
        return marks.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public static func instantUnread(_ text: String) -> TelegramIntent? {
        if text.count <= shortCharacters, !text.hasPrefix("/"), text.allSatisfy({ $0.isLetter || $0.isNumber || $0.isWhitespace || $0.isPunctuation }) {
            let key = exactKey(text)
            if foldedExactUnreadCount.contains(key) {
                return .unreadCount
            }
            if foldedExactUnread.contains(key) {
                return .unread
            }
            if foldedExactChats.contains(key) {
                return .listChats
            }
        }
        let folded = fold(text)
        guard text.count <= shortCharacters, !text.hasPrefix("/"), !mailWords.contains(where: { folded.contains(fold($0)) }) else {
            return nil
        }
        let base = " " + String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ") + " "
        for language in instantLanguages {
            if let intent = instantUnread(base, in: language) {
                return intent
            }
        }
        return nil
    }

    static func instantUnread(_ base: String, in language: InstantLanguage) -> TelegramIntent? {
        let unreadPrefixes = language.unread.map(fold).filter { !$0.isEmpty }
        let baseTokens = base.split(separator: " ").map(String.init)
        let named = language.nouns.contains { base.contains(fold($0)) } || language.phrases.contains { contains(base, fold($0)) } || baseTokens.contains { token in unreadPrefixes.contains { token.hasPrefix($0) } }
        guard named else {
            return nil
        }
        var rest = base
        func strip(_ entries: [String]) -> Bool {
            var found = false
            for entry in entries.map(fold).filter({ isPiece($0) }).sorted(by: { $0.count > $1.count }) {
                let wanted = isJoined(entry) ? entry : " " + entry + " "
                while let range = rest.range(of: wanted) {
                    rest.replaceSubrange(range, with: "  ")
                    found = true
                }
            }
            return found
        }
        let noun = strip(language.nouns)
        let phrase = strip(language.phrases)
        var counting = strip(language.count)
        var message = strip(language.messages)
        var show = strip(language.show)
        var telegram = strip(telegramNames)
        _ = strip(language.glue)
        let tokens = rest.split(separator: " ").map(String.init)
        guard tokens.count <= instantWords else {
            return nil
        }
        var unread = false
        let words = { (entries: [String]) in Set(entries.map(fold).filter { !isPiece($0) }) }
        let countWords = words(language.count)
        let messageWords = words(language.messages)
        let messagePrefixes = language.messagePrefixes.map(fold)
        let showWords = words(language.show)
        let glueWords = words(language.glue)
        for token in tokens {
            if foldedUnreadExceptions.contains(where: { token.hasPrefix($0) }) {
                return nil
            } else if unreadPrefixes.contains(where: { token.hasPrefix($0) }) {
                unread = true
            } else if countWords.contains(token) {
                counting = true
            } else if messageWords.contains(token) || messagePrefixes.contains(where: { token.hasPrefix($0) }) {
                message = true
            } else if showWords.contains(token) {
                show = true
            } else if foldedTelegramNames.contains(where: { token.hasPrefix($0) }) {
                telegram = true
            } else if !glueWords.contains(token) {
                return nil
            }
        }
        guard unread || noun || phrase && (message || show || counting || telegram) else {
            return nil
        }
        if language.order != .any, message, let unreadAt = position(of: language.nouns + language.phrases, in: base), let messageAt = position(of: language.messages, in: base) {
            guard language.order == .unreadFirst ? unreadAt < messageAt : messageAt < unreadAt else {
                return nil
            }
        }
        return counting ? .unreadCount : .unread
    }

    static func contains(_ base: String, _ entry: String) -> Bool {
        return base.contains(isJoined(entry) ? entry : " " + entry + " ")
    }

    static func position(of entries: [String], in base: String) -> String.Index? {
        return entries.map(fold).compactMap { entry in base.range(of: isJoined(entry) ? entry : " " + entry + " ")?.lowerBound }.min()
    }

    static func isPiece(_ entry: String) -> Bool {
        return entry.contains(" ") || isJoined(entry)
    }

    static let foldedUnreadExceptions = unreadExceptions.map(fold)
    static let foldedTelegramNames = telegramNames.map(fold)

    static func isJoined(_ piece: String) -> Bool {
        return piece.unicodeScalars.contains { (0x2E80...0xABFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) || (0x0E00...0x0E7F).contains($0.value) || (0x0590...0x06FF).contains($0.value) }
    }

    static let shortWords = 5
    static let shortCharacters = 60

    static func fold(_ text: String) -> String {
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    static func compact(_ text: String) -> String {
        return fold(text).filter { $0.isLetter || $0.isNumber }
    }

    static let foldedStrongPrefixes = strongPrefixes.map(fold)
    static let foldedStrongWords = Set(strongWords.map(fold))
    static let foldedStrongFragments = strongFragments.map(compact)
    static let foldedWeakPrefixes = weakPrefixes.map(fold)
    static let foldedWeakWords = Set(weakWords.map(fold))
    static let foldedWeakFragments = weakFragments.map(compact)

    public static func mentionsTelegram(_ text: String) -> Bool {
        let folded = fold(text)
        let packed = compact(text)
        let tokens = folded.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init).filter { token in
            !excluded.contains(where: { token.hasPrefix($0) })
        }
        if foldedStrongFragments.contains(where: { packed.contains($0) }) || tokens.contains(where: { token in foldedStrongWords.contains(token) || foldedStrongPrefixes.contains(where: { token.hasPrefix($0) }) }) {
            return true
        }
        guard tokens.count <= shortWords, text.count <= shortCharacters else {
            return false
        }
        return foldedWeakFragments.contains(where: { packed.contains($0) }) || tokens.contains(where: { token in foldedWeakWords.contains(token) || foldedWeakPrefixes.contains(where: { token.hasPrefix($0) }) })
    }
}

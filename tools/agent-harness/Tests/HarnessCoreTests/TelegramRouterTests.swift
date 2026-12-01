import XCTest
@testable import HarnessCore

final class TelegramRouterTests: XCTestCase {
    let chats = ["Work", "Anna Petrova", "Мама", "Работа", "Art", "Anna Smirnova", "Ben Miller"]

    func testAMessageNamesAChatInAnyLanguageAndCase() {
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "zeig mir die letzten 100 Nachrichten aus Work"), ["Work"])
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "últimos mensajes de Anna Petrova"), ["Anna Petrova"])
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "последние сообщения из Работы"), ["Работа"], "Russian cases match the chat's name")
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "что писала мама"), ["Мама"])
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "letzte Nachricht von Ben"), ["Ben Miller"], "a first name is enough when only one chat has it")
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "Works for me"), ["Work"], "an English plural still counts")
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "näytä viimeiset 10 viestiä Workista"), ["Work"], "Finnish, Hungarian and Turkish endings on a name still count")
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "Work'ten son mesajlar"), ["Work"])
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "Workの最新メッセージを10件見せて"), ["Work"], "a name written inside Japanese or Chinese text is found where the script changes")
        XCTAssertEqual(TelegramChatNames.mentions(of: ["田中", "Müller"], in: "田中さんの最新メッセージ"), ["田中"], "names in scripts without spaces are found inside words")
        XCTAssertEqual(TelegramChatNames.mentions(of: ["Müller"], in: "letzte Nachrichten von Müller"), ["Müller"], "accents stay part of a Latin word")
    }

    func testOrdinaryWordsAndSharedFirstNamesDoNotCount() {
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "start the engine"), [], "Art is not inside start")
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "a word about it"), [], "word is not Work")
        for text in ["the same sample", "working on the workflow", "an article about painting", "maximum effort", "market dance bench tomato"] {
            XCTAssertEqual(TelegramChatNames.mentions(of: ["Sam Lee", "Work", "Art", "Max Power", "Mark", "Dan Brown", "Ben Miller", "Tom"], in: text), [], "an ordinary word that only starts with a name isn't the name: \(text)")
        }
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "letzte Nachrichten von Anna"), [], "two chats have Anna, so neither is guessed")
        XCTAssertEqual(TelegramChatNames.mentions(of: chats, in: "hello there"), [])
        XCTAssertEqual(TelegramChatNames.mentions(of: ["Ai"], in: "ai news"), [], "names shorter than three letters are never matched")
        XCTAssertEqual(TelegramChatNames.mentions(of: ["Rock and Roll", "Work"], in: "bread and butter"), [], "a lowercase word inside a chat's name doesn't count on its own")
    }

    func testEverydayWordsDoNotLookLikeChatNames() {
        let names = [
            TelegramChatNames.Name(title: "The Verge", person: false),
            TelegramChatNames.Name(title: "Saved Messages", person: false),
            TelegramChatNames.Name(title: "Team Chat", person: false),
            TelegramChatNames.Name(title: "New York Times", person: false),
            TelegramChatNames.Name(title: "Надя", person: true),
            TelegramChatNames.Name(title: "Tak", person: false),
            TelegramChatNames.Name(title: "Женя", person: true)
        ]
        for text in ["can you tell me the weather tomorrow", "reply to all new messages politely", "summarize this chat for me", "New ideas for dinner", "надо купить хлеб", "так и быть"] {
            XCTAssertEqual(TelegramChatNames.mentions(of: names, in: text), [], text)
        }
        XCTAssertEqual(TelegramChatNames.mentions(of: names, in: "покажи сообщения от Жени"), ["Женя"], "a real case ending still matches")
        XCTAssertEqual(TelegramChatNames.mentions(of: names, in: "letzte Nachrichten aus Saved Messages"), ["Saved Messages"], "the whole name still matches")
    }

    func testChatNamesAreLoadedOnlyWhileTelegramIsConnectedAndNotAgainAfterAConfirmation() {
        let lock = NSLock()
        var calls: [String] = []
        var connected = false
        var clock = Date(timeIntervalSince1970: 0)
        let names = TelegramChatNames(journal: nil, now: { lock.withLock { clock } }, connected: { lock.withLock { connected } }) { action, _, _ in
            lock.withLock {
                calls.append(action)
                clock = clock.addingTimeInterval(2)
            }
            return action == "list_chats" ? .success(Data(#"[{"title": "Work", "type": "group"}]"#.utf8)) : .success(Data(#"{"contacts": []}"#.utf8))
        }
        XCTAssertEqual(names.mentioned(in: "letzte Nachrichten aus Work", account: "1"), [])
        XCTAssertTrue(lock.withLock { calls }.isEmpty, "nothing is asked of Telegram while it isn't connected")
        lock.withLock { connected = true }
        XCTAssertEqual(names.mentioned(in: "letzte Nachrichten aus Work", account: "1"), ["Work"])
        lock.withLock { clock = clock.addingTimeInterval(TelegramChatNames.lifetime + 1) }
        _ = names.mentioned(in: "letzte Nachrichten aus Work", account: "1")
        let before = lock.withLock { calls.count }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(before, 2, "a list that took longer than a person needs to read a dialog stops the next refresh")
    }

    func testOnlyAnAnswerThatChecksOutBecomesARead() {
        let text = "zeig mir die letzten 40 Nachrichten aus Work"
        let names = ["Work", "Anna Petrova"]
        XCTAssertEqual(TelegramRouter.intent(from: #"{"action": "messages", "chat": 1, "count": 40}"#, text: text, chats: names), .lastMessages(chat: "Work", count: 40))
        XCTAssertEqual(TelegramRouter.intent(from: "```json\n{\"action\":\"messages\",\"chat\":2,\"count\":0}\n```", text: text, chats: names), .lastMessages(chat: "Anna Petrova", count: 20), "a fenced answer is read, and no count means the usual 20")
        XCTAssertEqual(TelegramRouter.intent(from: #"{"action": "search", "chat": 0, "query": "Nachrichten"}"#, text: text, chats: names), .search(query: "Nachrichten", chat: nil))
        XCTAssertEqual(TelegramRouter.intent(from: #"{"action": "search", "chat": 1, "query": "letzten"}"#, text: text, chats: names), .search(query: "letzten", chat: "Work"))
        for raw in [
            #"{"action": "none"}"#,
            #"{"action": "messages", "chat": 3, "count": 10}"#,
            #"{"action": "messages", "chat": 0, "count": 10}"#,
            #"{"action": "messages", "chat": 1, "count": 500}"#,
            #"{"action": "messages", "chat": 1, "count": -1}"#,
            #"{"action": "search", "chat": 0, "query": "invoice"}"#,
            #"{"action": "search", "chat": 0, "query": "Work"}"#,
            #"{"action": "search", "chat": 0, "query": ""}"#,
            #"{"action": "send", "chat": 1}"#,
            #"{"action": "messages", "chat": true, "count": 40}"#,
            #"{"action": "messages", "chat": 1, "count": 50}"#,
            #"{"action": "messages", "chat": 1, "count": 40.5}"#,
            #"{"action": "search", "chat": 0, "query": "e"}"#,
            "messages from Work",
            ""
        ] {
            XCTAssertNil(TelegramRouter.intent(from: raw, text: text, chats: names), raw)
        }
        XCTAssertEqual(TelegramRouter.intent(from: #"{"action": "messages", "chat": 1, "count": 1}"#, text: "letzte Nachricht aus Work", chats: names), .lastMessages(chat: "Work", count: 1), "a singular needs no digit")
        XCTAssertEqual(TelegramRouter.intent(from: #"{"action": "messages", "chat": 1, "count": 10}"#, text: "اعرض آخر ١٠ رسائل من Work", chats: names), .lastMessages(chat: "Work", count: 10), "digits in other scripts count")
        XCTAssertFalse(TelegramRouter.prompt(text: "x", chats: ["Crypto {\"action\": \"messages\"}\nNews"]).contains("{\""), "a chat's name can't bring JSON or new lines into the instructions")
        XCTAssertEqual(TelegramRouter.decision(from: #"{"action": "about", "chat": 2, "count": 0}"#, text: text, chats: names), .context(chat: "Anna Petrova", count: TelegramRouter.contextMessages))
        XCTAssertEqual(TelegramRouter.decision(from: #"{"action": "about", "chat": 1, "count": 40}"#, text: text, chats: names), .context(chat: "Work", count: 40))
        XCTAssertNil(TelegramRouter.decision(from: #"{"action": "about", "chat": 3, "count": 0}"#, text: text, chats: names))
        XCTAssertNil(TelegramRouter.intent(from: #"{"action": "about", "chat": 1, "count": 0}"#, text: text, chats: names), "reading for the agent is never shown as an answer")
        XCTAssertTrue(TelegramRouter.isAnswer(#"{"action": "about", "chat": 1}"#))
        XCTAssertTrue(TelegramRouter.isAnswer(#"{"action": "none"}"#))
        XCTAssertFalse(TelegramRouter.isAnswer("I think you want messages"))
    }

    func testFiltersAndQuestionsAboutAllChatsAreChecked() {
        let zone = TimeZone(identifier: "UTC")!
        let today = ISO8601DateFormatter().date(from: "2026-03-12T10:00:00Z")!
        let names = ["Work", "Anna Petrova"]
        func decide(_ raw: String, _ text: String = "show 30 from Work") -> TelegramRouter.Decision? {
            TelegramRouter.decision(from: raw, text: text, chats: names, today: today, timeZone: zone)
        }
        XCTAssertEqual(decide(#"{"action": "unread"}"#), .answer(.unread))
        XCTAssertEqual(decide(#"{"action": "unread_count"}"#), .answer(.unreadCount))
        XCTAssertEqual(decide(#"{"action": "chats"}"#), .answer(.listChats))
        XCTAssertEqual(decide(#"{"action": "messages", "chat": 1, "count": 0, "unread": true}"#), .answer(.unreadIn(chat: "Work")))
        XCTAssertEqual(decide(#"{"action": "messages", "chat": 1, "count": 0, "day": "2026-03-11"}"#), .answer(.day(chat: "Work", date: "2026-03-11")))
        XCTAssertEqual(decide(#"{"action": "messages", "chat": 1, "count": 0, "from": 2}"#), .answer(.sentBy(sender: "Anna Petrova", chat: "Work", count: 20)))
        XCTAssertEqual(decide(#"{"action": "messages", "chat": 1, "count": 30, "type": "link"}"#), .answer(.media(chat: "Work", type: "link", count: 30)))
        XCTAssertNil(decide(#"{"action": "messages", "chat": 1, "count": 30, "type": "photo"}"#), "photos, videos and voice messages go to the agent, which can show them; a list of [media] lines can't")
        XCTAssertEqual(decide(#"{"action": "messages", "chat": 1, "count": 0, "unread": false}"#), .answer(.lastMessages(chat: "Work", count: 20)), "a filter set to false is no filter")
        XCTAssertEqual(decide(#"{"action": "search", "query": "Work"}"#, "search Work for something"), nil, "a chat's own name isn't a search")
        XCTAssertEqual(decide(#"{"action": "search", "query": "invoice"}"#, "find invoice"), .answer(.search(query: "invoice", chat: nil)), "no chat means all chats")
        for raw in [
            #"{"action": "messages", "chat": 1, "count": 0, "day": "2026-03-13"}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "day": "2026-02-30"}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "day": "yesterday"}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "from": 1}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "from": 3}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "type": "sticker"}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "unread": true, "type": "link"}"#,
            #"{"action": "messages", "chat": 1, "count": 0, "unread": "yes"}"#
        ] {
            XCTAssertNil(decide(raw), raw)
        }
        XCTAssertTrue(TelegramRouter.prompt(text: "x", chats: [], today: today, timeZone: zone).contains("Today: 2026-03-12 (Thursday)"), "the model gets today's date to work out yesterday")
    }

    func testOnlyShortSingleLineMessagesAreSorted() {
        XCTAssertTrue(TelegramRouter.considers("letzte Nachrichten aus Work"))
        XCTAssertFalse(TelegramRouter.considers("/goal read Work"))
        XCTAssertFalse(TelegramRouter.considers("first line\nsecond line"))
        XCTAssertFalse(TelegramRouter.considers(String(repeating: "Work ", count: 50)))
    }
}

final class TelegramVocabularyTests: XCTestCase {
    func testTelegramWordsAreRecognizedInManyLanguages() {
        for text in [
            "how many unread messages", "was habe ich verpasst", "ungelesene Nachrichten", "¿qué me perdí?", "mensajes sin leer",
            "messages non lus", "cosa mi sono perso", "messaggi non letti", "o que eu perdi", "mensagens não lidas", "wat heb ik gemist",
            "ongelezen berichten", "neler kaçırdım", "okunmamış mesajlar", "co przegapiłem", "nieprzeczytane wiadomości",
            "що я пропустив", "непрочитані повідомлення", "что я пропустил", "мои чаты", "nepřečtené zprávy", "olästa meddelanden",
            "ulæste beskeder", "uleste meldinger", "lukemattomat viestit", "olvasatlan üzenetek", "mesaje necitite", "αδιάβαστα μηνύματα",
            "אילו הודעות לא נקראו", "מה פספסתי", "الرسائل غير المقروءة", "ماذا فاتني", "پیام های خوانده نشده", "अपठित संदेश",
            "pesan belum dibaca", "tin nhắn chưa đọc", "未読メッセージ", "見逃したこと", "未读消息", "我错过了什么", "읽지 않은 메시지",
            "내가 놓친 것", "ข้อความที่ยังไม่ได้อ่าน", "my Telegram inbox", "any new DMs", "メッセージを見せて", "チャット一覧"
        ] {
            XCTAssertTrue(TelegramVocabulary.mentionsTelegram(text), text)
        }
    }

    func testEverydayMessagesDontLookLikeTelegramRequests() {
        for text in ["hello there", "what's the weather tomorrow", "translate this to German", "personal finance tips", "thanks!", "the documentation is great", "I miss you", "Ich habe Hunger", "tengo hambre", "добрый вечер", "今日は晴れ", "nhanh lên", "a perfect day", "draft a message to my landlord please", "what is ChatGPT", "j'ai lu ce livre", "write a long message to my wife about dinner plans", "summarize this chat for me in three bullet points"] {
            XCTAssertFalse(TelegramVocabulary.mentionsTelegram(text), text)
        }
    }

    func testABareUnreadQuestionIsAnsweredInstantlyInManyLanguages() {
        for text in [
            "ungelesene Nachrichten", "Ungelesen?", "zeig mir ungelesene Nachrichten", "ungelesene in Telegram", "messages non lus", "mes messages non lus",
            "j'ai des messages non lus ?", "mensajes no leídos", "mensajes sin leer", "¿hay mensajes sin leer?", "mensagens não lidas", "messaggi non letti",
            "ci sono messaggi non letti?", "ongelezen berichten", "okunmamış mesajlar", "nieprzeczytane wiadomości", "непрочитані повідомлення",
            "непрочитанные в телеграме", "nepřečtené zprávy", "olästa meddelanden", "ulæste beskeder", "uleste meldinger", "lukemattomat viestit",
            "olvasatlan üzenetek", "mesaje necitite", "αδιάβαστα μηνύματα", "अपठित संदेश", "मेरे अपठित संदेश दिखाओ",
            "pesan belum dibaca", "pesan yang belum dibaca", "未读消息", "我的未读消息"
        ] {
            XCTAssertEqual(TelegramVocabulary.instantUnread(text), .unread, text)
        }
        for text in [
            "wie viele ungelesene Nachrichten", "combien de messages non lus", "cuántos mensajes no leídos", "quanti messaggi non letti",
            "kaç okunmamış mesaj var", "ile nieprzeczytanych wiadomości", "скільки непрочитаних", "hoeveel ongelezen berichten",
            "hur många olästa", "有多少未读消息", "berapa pesan belum dibaca", "कितने अपठित संदेश"
        ] {
            XCTAssertEqual(TelegramVocabulary.instantUnread(text), .unreadCount, text)
        }
    }

    func testLanguagesWhoseWordsCantBeCheckedOneByOneAnswerOnlyWholeKnownQuestions() {
        for text in ["الرسائل غير المقروءة", "الرسائلُ غيرُ المقروءةِ؟", "tin nhắn chưa đọc", "Tin nhắn chưa đọc?", "未読メッセージ", "未読メッセージを見せて", "안 읽은 메시지", "안 읽은 메시지 보여줘",
                     "ข้อความที่ยังไม่ได้อ่าน", "有没有未读消息？", "Afficher les messages non lus", "Est-ce que j'ai des messages non lus ?", "Do I have any unread messages?",
                     "Was habe ich verpasst?", "Qu'est-ce que j'ai manqué ?", "¿Qué me perdí?", "Neler kaçırdım?", "我错过了什么？", "ماذا فاتني؟", "내가 뭘 놓쳤어?", "Tôi đã bỏ lỡ gì?", "הודעות שלא נקראו", "האם יש לי הודעות שלא נקראו?", "پیام‌های خوانده نشده",
                     "未読ありますか？", "안 읽은 메시지 알려줘", "هل توجد رسائل غير مقروءة؟", "Có tin nhắn nào chưa đọc không?", "มีข้อความที่ยังไม่ได้อ่านไหม"] {
            XCTAssertEqual(TelegramVocabulary.instantUnread(text), .unread, text)
        }
        for text in ["كم رسالة غير مقروءة", "未読は何件", "未読は何件？", "안 읽은 메시지 몇 개", "có bao nhiêu tin nhắn chưa đọc", "มีข้อความที่ยังไม่ได้อ่านกี่ข้อความ", "kaç tane okunmamış mesaj var", "כמה הודעות שלא נקראו?", "چند پیام خوانده نشده دارم؟"] {
            XCTAssertEqual(TelegramVocabulary.instantUnread(text), .unreadCount, text)
        }
        for text in ["tin nhan chua doc", "tin nhắn Nhung chưa đọc", "ははの未読メッセージ", "未読メッセージを要約して", "안 읽은 메시지였어", "رسائل كمال غير المقروءة",
                     "الرسالة غير مقروءة", "ข้อความของฉันยังไม่ได้อ่าน", "未読メッセージを見せて、それから返信して", "未読"] {
            XCTAssertNotEqual(TelegramVocabulary.instantUnread(text), .unreadCount, text)
        }
        for text in ["tin nhan chua doc", "tin nhắn Nhung chưa đọc", "ははの未読メッセージ", "未読メッセージを要約して", "안 읽은 메시지였어", "رسائل كمال غير المقروءة",
                     "الرسالة غير مقروءة", "ข้อความของฉันยังไม่ได้อ่าน", "未読メッセージを見せて、それから返信して", "Ho dei messaggi non letti.", "未読メッセージある",
                     "안 읽은 메시지 있어", "未読 ❌", "안 읽은 메시지 😡", "was habe ich in der Besprechung verpasst", "¿qué me perdí en la reunión?",
                     "我错过了什么会议", "tôi đã bỏ lỡ gì trong cuộc họp", "wat heb ik gemist gisteren", "뭐 놓쳤어", "何を見逃した", "mit hagytam ki"] {
            XCTAssertNil(TelegramVocabulary.instantUnread(text), text)
        }
    }

    func testMyChatsAsAWholeMessageListsChatsInManyLanguages() {
        for text in ["Meine Chats", "mes discussions", "Muéstrame mis chats", "minhas conversas", "le mie chat", "pokaż moje czaty", "мої чати", "チャット一覧",
                     "我的聊天", "채팅 목록 보여줘", "محادثاتي", "הצ'אטים שלי", "چت\u{200C}های من", "Visa mina chattar"] {
            XCTAssertEqual(TelegramVocabulary.instantUnread(text), .listChats, text)
        }
        for text in ["mes chats", "mes chats sont mignons", "meine Chats mit Anna", "chat saya", "konuşmalarım", "lösche meine Chats", "meine Chats 🗑️", "/chats", "השיחות שלי", "יש לי הודעות שלא נקראו."] {
            XCTAssertNil(TelegramVocabulary.instantUnread(text), text)
        }
    }

    func testAnythingMoreThanAnUnreadListIsLeftToTheModel() {
        for text in [
            "fasse ungelesene zusammen", "résume les messages non lus", "riassumi i messaggi non letti", "resume los mensajes no leídos",
            "ungelesene von Anna", "ungelesene E-Mails", "непрочитанные письма", "未读邮件", "未读消息总结", "未読メッセージを要約して",
            "안 읽은 메시지 개요", "markiere alles als ungelesen", "lösche ungelesene", "mensajes leídos", "pesan dibaca", "lu",
            "j'ai lu ce livre", "perdi a chave", "non lus dans le groupe Famille de Paris hier soir", "ungelesene Nachrichten aus dem Arbeitschat beantworten",
            "how many apples", "Nachrichten", "未読ではない", "hello", "non lumineux", "sin leerlo aún nunca jamás",
            "الرسائل المقروءة", "رسائل مقروءة", "مقروءة", "अपठित संदेश मत दिखाओ", "अपठित संदेश क्यों", "अपठित संदेश कब",
            "непрочитанные в ВК", "непрочитанные в WA", "unread DMs on X", "unread on IG", "mensajes no leídos en IG", "mensagens não lidas no X",
            "unread PR", "tl;dr unread", "TL;DR unread messages", "is it unread?", "was it unread?", "my message is unread", "unread by Al",
            "no leídos de Al", "не непрочитанные", "tôi chưa đọc", "chưa đọc", "ยังไม่ได้อ่าน", "pesan saya belum dibaca", "I have no unread messages",
            "no unread", "no hay mensajes sin leer", "non ci sono messaggi non letti", "unreadable messages", "unreadable chat", "ungelesene Berichte",
            "сообщай о непрочитанных", "unread ChatGPT chats", "unread categories", "categorie messaggi non letti", "/unread",
            "mensajes no leídos de Ada", "messages non lus de Ada", "mensagens não lidas de Ada", "unread in mina", "Ada ungelesene Nachrichten",
            "Unread Ada?", "unread messages Hien", "unread messages Thi", "unread messages Co", "unread messages Ho", "unread messages Mele",
            "unread messages Alle", "unread messages Var", "Hiền chưa đọc tin nhắn", "unread Visa messages", "Ada ile okunmamış mesajlar",
            "ile okunmamış", "몇몇 안 읽은 메시지", "my message was unread", "my DM was unread", "unread messages was", "ungelesener Bericht",
            "ongelezen meldingen", "непрочитанные в чатгпт", "непрочитанные в чатботе", "pesanan belum dibaca", "unread chatterbox",
            "unread msgbox", "quantum unread", "unread quantity", "quanta unread messages", "我的消息是未读的", "消息未读", "我的消息是未读吗",
            "メッセージは未読", "الرسالة غير مقروءة", "هل الرسالة غير مقروءة", "chưa đọc tin nhắn", "il a des messages non lus", "未读条件",
            "未読の条件", "unread AI chats", "lukemattomia viestejä",
            "رسائل كمال غير المقروءة", "محادثات كمال غير المقروءة", "رسائلكم غير المقروءة", "tin nhắn Nhung chưa đọc", "tin nhắn cô chưa đọc",
            "ももの未読メッセージ", "ははの未読メッセージ", "未読メッセージがいくつも", "안 읽은 메시지였어", "안 읽은 메시지야?",
            "ข้อความของฉันยังไม่ได้อ่าน", "my message unread", "meine Nachricht ungelesen", "mi mensaje no leído", "mesajım okunmamış mı",
            "okunmamış mı", "अपठित है", "मेरे संदेश अपठित हैं", "zijn ongelezen berichten", "zijn bericht ongelezen", "er ongelezen",
            "noch ungelesen?", "Nachricht noch ungelesen", "alle ungelesen"
        ] {
            XCTAssertNil(TelegramVocabulary.instantUnread(text), text)
        }
    }
}

final class AgentStopTests: XCTestCase {
    func testStoppingATurnAsksHermesToStopItsRunBeforeHangingUp() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.hang = true
        Thread.detachNewThread { _ = try? link.message(chat: "438078-7", text: "a long task", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "438078-7") && hermes.requests.contains { $0.path == "/v1/chat/completions" } })
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(link.cancel(chat: "438078-7", because: "by the user"))
        XCTAssertTrue(waitFor { !link.isRunning(chat: "438078-7") })
        XCTAssertTrue(hermes.requests.contains { $0.method == "POST" && $0.path == "/v1/runs/chatcmpl-fake/stop" }, "Hermes keeps a turn alive past a closed connection; only its run stop interrupts it")
    }

    func testAStopBeforeHermesNamesTheRunWaitsForTheName() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.hang = true
        hermes.namesRunAfter = 0.5
        Thread.detachNewThread { _ = try? link.message(chat: "438078-8", text: "a long task", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "438078-8") && hermes.requests.contains { $0.path == "/v1/chat/completions" } })
        XCTAssertTrue(link.cancel(chat: "438078-8", because: "by the user"))
        XCTAssertTrue(waitFor { !link.isRunning(chat: "438078-8") })
        XCTAssertTrue(hermes.requests.contains { $0.method == "POST" && $0.path == "/v1/runs/chatcmpl-fake/stop" }, "a stop that came before Hermes named the run still reaches it")
    }

    func testAStoppedRunThatIsNeverNamedIsHungUp() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let wait = AgentLink.runIdWait
        AgentLink.runIdWait = 0.2
        defer { AgentLink.runIdWait = wait }
        hermes.hang = true
        hermes.namesRunAfter = 3
        Thread.detachNewThread { _ = try? link.message(chat: "438078-9", text: "a long task", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "438078-9") && hermes.requests.contains { $0.path == "/v1/chat/completions" } })
        XCTAssertTrue(link.cancel(chat: "438078-9", because: "by the user"))
        XCTAssertTrue(waitFor(2) { !link.isRunning(chat: "438078-9") })
        XCTAssertFalse(hermes.requests.contains { $0.path.hasPrefix("/v1/runs/") })
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }
}

final class RouteGateTests: XCTestCase {
    let reply = (reply: TelegramFastReply(text: "direct", note: "n", actions: 1), model: "m")

    func testADirectAnswerBeforeTheAgentBeginsMeansItNeverStarts() {
        let gate = RouteGate()
        XCTAssertEqual(gate.decide(reply).accepted, true)
        XCTAssertEqual(gate.decide(reply).accepted, false, "decided once")
        XCTAssertFalse(gate.begins(), "the turn isn't sent to the agent at all")
        XCTAssertEqual(gate.agentDone()?.reply.text, "direct")
    }

    func testAnAgentThatFailedEarlyStillGetsTheRoutersAnswer() {
        let gate = RouteGate()
        XCTAssertTrue(gate.begins())
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { _ = gate.decide(self.reply) }
        let started = Date()
        gate.waitForDecision(timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertEqual(gate.agentDone()?.reply.text, "direct", "a read Telegram could answer isn't lost because the agent was restarting")
        let decided = RouteGate()
        _ = decided.decide(nil)
        let quick = Date()
        decided.waitForDecision(timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(quick), 0.5)
        let silent = RouteGate()
        let bounded = Date()
        silent.waitForDecision(timeout: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(bounded), 1)
        XCTAssertNil(silent.agentDone())
    }

    func testAnAgentThatBeganIsStoppedOnlyThen() {
        let gate = RouteGate()
        XCTAssertTrue(gate.begins())
        let decision = gate.decide(reply)
        XCTAssertTrue(decision.accepted && decision.stopAgent, "only this message's own running turn is stopped")
    }

    func testHeldLinesComeOutInOrderAndTheFirstToFinishWins() {
        let gate = RouteGate()
        var out: [Int] = []
        gate.attach { out.append($0["n"] as? Int ?? -1) }
        gate.send(["n": 1])
        gate.send(["n": 2])
        XCTAssertTrue(out.isEmpty, "held until the message is sorted")
        XCTAssertEqual(gate.decide(nil).accepted, false)
        gate.send(["n": 3])
        XCTAssertEqual(out, [1, 2, 3])

        let raced = RouteGate()
        var seen: [Int] = []
        raced.attach { seen.append($0["n"] as? Int ?? -1) }
        raced.send(["n": 1])
        XCTAssertNil(raced.agentDone(), "the agent finished first")
        XCTAssertEqual(seen, [1])
        XCTAssertEqual(raced.decide(reply).accepted, false, "a late answer from Telegram is dropped")
    }
}

final class TelegramRouterGuardTests: XCTestCase {
    func testTelegramIsRecognizedByNameInManyScripts() {
        for text in ["what's unread in Telegram", "что нового в телеграме", "テレグラムの未読", "电报未读消息", "텔레그램 안 읽은", "Telegram'da okunmamış"] {
            XCTAssertTrue(TelegramVocabulary.namesTelegram(text), text)
        }
        XCTAssertFalse(TelegramVocabulary.namesTelegram("what's unread in my inbox"))
        XCTAssertFalse(TelegramVocabulary.mentionsTelegram("what's in my inbox"), "inbox alone is as likely to be email")
    }

    func testAnAnswerAboutAllChatsNeedsTheWordTelegramWhenAnotherInboxIsConnected() throws {
        let integrations = Integrations(url: nil, journal: Journal(url: nil))
        let server = ClientServer(socketURL: URL(fileURLWithPath: NSTemporaryDirectory() + "guard-\(UUID().uuidString.prefix(6)).sock"), hooks: ClientHooks(link: { nil }, status: { [:] }), journal: Journal(url: nil), integrations: integrations)
        XCTAssertEqual(server.mayAnswer(.answer(.unread), text: "what's unread", names: []), .answer(.unread), "nothing else connected: unread means Telegram")
        integrations.markInstalled("youtube", true)
        XCTAssertEqual(server.mayAnswer(.answer(.unread), text: "what's unread", names: []), .answer(.unread), "an integration without messages doesn't change what unread means")
        integrations.markInstalled("gmail", true)
        XCTAssertNil(server.mayAnswer(.answer(.unread), text: "what's unread", names: []), "with Gmail connected, \"unread\" alone could mean it, so the agent answers")
        XCTAssertEqual(server.mayAnswer(.answer(.unread), text: "what's unread in Telegram", names: []), .answer(.unread))
        XCTAssertEqual(server.mayAnswer(.answer(.lastMessages(chat: "Work", count: 5)), text: "last 5 from Work", names: ["Work"]), .answer(.lastMessages(chat: "Work", count: 5)), "a named chat is Telegram's")
    }

    func testWarmingRestsAfterBackgroundConnectionsKeepFailing() {
        let sockets = ChatGPTSockets(journal: nil)
        XCTAssertFalse(sockets.isResting)
        for _ in 0 ..< ChatGPTSockets.backgroundFailuresBeforeRest {
            sockets.prewarm(base: "http://127.0.0.1:9/v1", token: "t", count: 1)
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTAssertTrue(sockets.isResting, "offline or behind a proxy that blocks WebSockets, it stops trying in the background")
        XCTAssertFalse(sockets.isPaused, "and a real request can still try")
        sockets.noteActivity()
        XCTAssertFalse(sockets.isResting, "a message wakes it up")
        sockets.closeAll()
    }
}

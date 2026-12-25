import Foundation
import XCTest
@testable import PlatformServices

final class PortableLanguageRecognitionTests: XCTestCase {
    private let recognition = HeadlessPlatform().languageRecognition
    private let certain = 0.9

    private static let greetings: [(language: String, text: String)] = [
        ("am", "ሰላም፣ ዛሬ እንዴት ነህ? ነገ እንገናኝ።"),
        ("ar", "مرحبا، كيف حالك اليوم؟ هل يمكننا أن نلتقي غدا؟"),
        ("bg", "Здравей, как си днес? Ще се видим утре вечерта."),
        ("bn", "তুমি আজ কেমন আছো? কাল দেখা হবে।"),
        ("bo", "བཀྲ་ཤིས་བདེ་ལེགས། ཁྱེད་རང་སྐུ་གཟུགས་བདེ་པོ་ཡིན་པས།"),
        ("ca", "Hola, com estàs avui? Ens veiem demà al vespre."),
        ("chr", "ᎣᏏᏲ, ᏙᎯᏧ?"),
        ("cs", "Ahoj, jak se dnes máš? Uvidíme se zítra večer."),
        ("da", "Hej, hvordan har du det i dag? Vi ses i morgen aften."),
        ("de", "Hallo, wie geht es dir heute? Wir sehen uns morgen Abend."),
        ("el", "Γεια σου, τι κάνεις σήμερα; Θα τα πούμε αύριο."),
        ("en", "Hi, how are you today? See you tomorrow evening."),
        ("es", "Hola, ¿cómo estás hoy? Nos vemos mañana por la noche."),
        ("fa", "سلام، امروز حالت چطور است؟ فردا می‌بینمت."),
        ("fi", "Hei, mitä sinulle kuuluu tänään? Nähdään huomenna illalla."),
        ("fr", "Salut, comment vas-tu aujourd’hui ? On se voit demain soir."),
        ("gu", "કેમ છો? આજે તમે શું કરો છો?"),
        ("he", "שלום, מה שלומך היום? נתראה מחר."),
        ("hi", "नमस्ते, आज आप कैसे हैं? हम कल मिलेंगे।"),
        ("hr", "Bok, kako si danas? Vidimo se sutra navečer."),
        ("hu", "Szia, hogy vagy ma? Holnap este találkozunk."),
        ("hy", "Բարև, ինչպե՞ս ես այսօր։ Վաղը կհանդիպենք։"),
        ("id", "Halo, apa kabar hari ini? Kita bertemu besok malam ya."),
        ("is", "Hæ, hvernig hefur þú það í dag? Við sjáumst annað kvöld."),
        ("it", "Ciao, come stai oggi? Ci vediamo domani sera."),
        ("ja", "こんにちは、今日は元気ですか？明日会いましょう。"),
        ("ka", "გამარჯობა, როგორ ხარ დღეს? ხვალ შევხვდეთ."),
        ("kk", "Сәлем, бүгін қалайсың? Ертең кешке кездесеміз."),
        ("km", "សួស្តី តើអ្នកសុខសប្បាយទេ?"),
        ("kn", "ನಮಸ್ಕಾರ, ಇಂದು ಹೇಗಿದ್ದೀರಿ? ನಾಳೆ ಸಿಗೋಣ."),
        ("ko", "안녕하세요, 오늘 어떻게 지내세요? 내일 만나요."),
        ("lo", "ສະບາຍດີ, ມື້ນີ້ເຈົ້າເປັນແນວໃດ?"),
        ("ml", "നമസ്കാരം, ഇന്ന് സുഖമാണോ? നാളെ കാണാം."),
        ("mn", "Сайн байна уу, өнөөдөр юу хийж байна? Маргааш уулзъя."),
        ("mr", "नमस्कार, आज तुम्ही कसे आहात? आपण उद्या भेटू."),
        ("ms", "Hai, apa khabar hari ini? Kita jumpa malam esok ya."),
        ("my", "မင်္ဂလာပါ၊ နေကောင်းလား။ မနက်ဖြန် တွေ့ကြမယ်။"),
        ("nb", "Hei, hvordan har du det i dag? Vi ses i morgen kveld."),
        ("nl", "Hoi, hoe gaat het vandaag met je? Tot morgenavond."),
        ("or", "ନମସ୍କାର, ଆପଣ ଆଜି କେମିତି ଅଛନ୍ତି?"),
        ("pa", "ਸਤ ਸ੍ਰੀ ਅਕਾਲ, ਅੱਜ ਤੁਸੀਂ ਕਿਵੇਂ ਹੋ?"),
        ("pl", "Cześć, jak się dzisiaj masz? Widzimy się jutro wieczorem."),
        ("pt", "Oi, como você está hoje? A gente se vê amanhã à noite."),
        ("ro", "Bună, ce mai faci azi? Ne vedem mâine seară."),
        ("ru", "Привет, как у тебя дела сегодня? Увидимся завтра вечером."),
        ("si", "ආයුබෝවන්, අද කොහොමද? හෙට හමුවෙමු."),
        ("sk", "Ahoj, ako sa dnes máš? Uvidíme sa zajtra večer."),
        ("sv", "Hej, hur mår du i dag? Vi ses i morgon kväll."),
        ("ta", "வணக்கம், இன்று எப்படி இருக்கிறீர்கள்? நாளை சந்திப்போம்."),
        ("te", "నమస్కారం, ఈ రోజు ఎలా ఉన్నారు? రేపు కలుద్దాం."),
        ("th", "สวัสดี วันนี้เป็นอย่างไรบ้าง เจอกันพรุ่งนี้"),
        ("tr", "Merhaba, bugün nasılsın? Yarın akşam görüşürüz."),
        ("uk", "Привіт, як у тебе справи сьогодні? Побачимося завтра ввечері."),
        ("ur", "السلام علیکم، آج آپ کیسے ہیں؟ کل ملتے ہیں۔"),
        ("vi", "Chào bạn, hôm nay bạn thế nào? Hẹn gặp lại tối mai."),
        ("zh-Hans", "你好，今天过得怎么样？我们明天见。"),
        ("zh-Hant", "你好，今天過得怎麼樣？我們明天見。")
    ]

    private static let messages: [(language: String, text: String)] = [
        ("ar", "لا أستطيع الحضور إلى العمل اليوم لأنني مريض."),
        ("bg", "Днес не мога да дойда на работа, защото съм болен."),
        ("ca", "Avui no puc venir a la feina perquè estic malalt."),
        ("cs", "Dnes nemůžu přijít do práce, protože jsem nemocný."),
        ("da", "Jeg kan ikke komme på arbejde i dag, fordi jeg er syg."),
        ("de", "Ich kann heute nicht zur Arbeit kommen, weil ich krank bin."),
        ("en", "I can't come to work today because I am ill."),
        ("es", "Hoy no puedo ir al trabajo porque estoy enfermo."),
        ("fa", "امروز نمی‌توانم سر کار بیایم چون مریض هستم."),
        ("fi", "En voi tulla tänään töihin, koska olen sairas."),
        ("fr", "Je ne peux pas venir au travail aujourd’hui parce que je suis malade."),
        ("hi", "मैं आज काम पर नहीं आ सकता क्योंकि मैं बीमार हूँ।"),
        ("hr", "Danas ne mogu doći na posao jer sam bolestan."),
        ("hu", "Ma nem tudok munkába menni, mert beteg vagyok."),
        ("id", "Saya tidak bisa masuk kerja hari ini karena sedang sakit."),
        ("is", "Ég get ekki komið í vinnuna í dag því ég er veikur."),
        ("it", "Oggi non posso venire al lavoro perché sono malato."),
        ("kk", "Мен бүгін жұмысқа келе алмаймын, себебі ауырып тұрмын."),
        ("mn", "Би өнөөдөр ажилдаа ирж чадахгүй, учир нь өвчтэй байна."),
        ("mr", "मी आज कामावर येऊ शकत नाही कारण मी आजारी आहे."),
        ("ms", "Saya tidak boleh datang kerja hari ini kerana saya sakit."),
        ("nb", "Jeg kan ikke komme på jobb i dag fordi jeg er syk."),
        ("nl", "Ik kan vandaag niet naar mijn werk komen omdat ik ziek ben."),
        ("pl", "Nie mogę dzisiaj przyjść do pracy, bo jestem chory."),
        ("pt", "Hoje não posso ir ao trabalho porque estou doente."),
        ("ro", "Nu pot să vin la serviciu astăzi pentru că sunt bolnav."),
        ("ru", "Сегодня не могу прийти на работу, потому что я заболел."),
        ("sk", "Dnes nemôžem prísť do práce, pretože som chorý."),
        ("sv", "Jag kan inte komma till jobbet i dag eftersom jag är sjuk."),
        ("tr", "Bugün işe gelemiyorum çünkü hastayım."),
        ("uk", "Сьогодні не можу прийти на роботу, бо захворів."),
        ("ur", "میں آج کام پر نہیں آ سکتا کیونکہ میں بیمار ہوں۔"),
        ("vi", "Hôm nay tôi không thể đi làm vì tôi bị ốm.")
    ]

    private func best(_ text: String) -> (language: String, value: Double)? {
        recognition.hypotheses(for: text, maximum: 1).first.map { ($0.key.rawValue, $0.value) }
    }

    private func check(_ language: String, _ text: String, line: UInt = #line) {
        let found = best(text)
        XCTAssertEqual(found?.language, language, text, line: line)
        XCTAssertGreaterThanOrEqual(found?.value ?? 0, certain, text, line: line)
    }

    func testEveryLanguageOfTheMacIsRecognizedWithCertainty() {
        XCTAssertEqual(recognition.languages.map(\.rawValue).sorted(), Self.greetings.map(\.language))
        for (language, text) in Self.greetings { check(language, text) }
    }

    func testLanguagesThatShareAnAlphabetAreToldApart() {
        for (language, text) in Self.messages { check(language, text) }
    }

    func testLettersTypedWithoutAccentsKeepTheLanguage() {
        check("cs", "Dobry vecer, prosim te, muzes mi zitra zavolat?")
        check("de", "Koennen wir uns morgen fruh vor der Schule treffen?")
        check("es", "Manana por la manana te llamo y hablamos de todo")
        check("fr", "Ca va etre complique, je suis desole pour hier")
        check("pl", "Czesc, prosze zadzwon do mnie jak bedziesz w domu")
        check("tr", "Aksam eve gelince beni arar misin, cok onemli")
    }

    func testLongWordsOutsideTheListsAreRecognizedByTheirSpelling() {
        for (language, text) in [
            ("cs", "Nejneobhospodařovávatelnější"), ("de", "Donaudampfschifffahrtsgesellschaft"), ("fi", "Lentokonesuihkuturbiinimoottori räjähti"), ("hu", "Megszentségteleníthetetlenség"),
            ("is", "Vaðlaheiðarvegavinnuverkfærageymsluskúr"), ("kk", "Қанағаттандырылмағандықтарыңыздан"), ("nl", "Aansprakelijkheidsverzekering"), ("pl", "Szczebrzeszyński"), ("tr", "Çekoslovakyalılaştıramadıklarımızdan")
        ] {
            XCTAssertEqual(best(text)?.language, language, text)
        }
    }

    func testCapitalsRepeatedLettersAndSpecialFormsDoNotMatter() {
        check("ru", "ПОЧЕМУ ТЫ НЕ ОТВЕЧАЕШЬ НА МОИ СООБЩЕНИЯ")
        check("en", "Thaaaaank youuuuuu sooooo muuuuuch")
        check("en", "Ｗｅ ｃａｎ ｍｅｅｔ ａｔ ｔｈｅ ｓｔａｔｉｏｎ ｔｏｍｏｒｒｏｗ")
        check("vi", "Hôm nay trời đẹp quá, mình đi chơi nhé".decomposedStringWithCanonicalMapping)
    }

    func testAddressesNamesAndCodeAreNotLanguage() {
        check("ru", "Вот статья, почитай вечером: https://example.com/the-weather-is-nice-today-and-we-go-for-a-walk")
        check("de", "Schreib mir bitte an the.weather.is.nice@example.com oder @the_weather_is_nice")
        check("uk", "Ми з John Smith зустрічаємося завтра біля Central Station")
        check("ja", "新しいiPhoneをAmazonで買いました")
        check("de", "Das Meeting mit dem Customer Support ist leider cancelled worden")
        for text in ["https://example.com/the/weather/is/nice", "www.example.com/how-are-you", "someone@example.com", "@how_are_you", "#howareyou /start", "example.com", "h264 1080p mp4 x86"] {
            XCTAssertEqual(recognition.hypotheses(for: text, maximum: 4), [:], text)
        }
    }

    func testShortOrUnclearTextIsNeverCertain() {
        for text in ["ok", "haha", "lol", "Anna", "Hmm", "a", "я", "가", "ок", "R2D2", "no", "Merci", "Déjà vu", "John Smith", "New York", "Buenos Aires", "+1 (555) 010-0199", "😂😂😂", "!!!", "", "   \n"] {
            XCTAssertLessThan(best(text)?.value ?? 0, certain, text)
        }
        for text in ["Kaixo, zer moduz zaude gaur? Bihar arratsaldean ikusiko gara.", "Sveiks, kā tev šodien iet? Tiksimies rīt vakarā.", "Përshëndetje, si je sot? Shihemi nesër në mbrëmje."] {
            XCTAssertLessThan(best(text)?.value ?? 0, certain, text)
        }
    }

    func testTextInTwoLanguagesNamesBoth() {
        let found = recognition.hypotheses(for: "The meeting is moved to Thursday. Встречу перенесли на четверг.", maximum: 4)
        XCTAssertGreaterThan(found[PlatformLanguage(rawValue: "en")] ?? 0, 0.2)
        XCTAssertGreaterThan(found[PlatformLanguage(rawValue: "ru")] ?? 0, 0.2)
        XCTAssertLessThan(found.values.max() ?? 1, certain)
    }

    func testChineseWritingsAndJapaneseWithoutKanaAreToldApart() {
        check("zh-Hans", "请问这个多少钱")
        check("zh-Hant", "請問這個多少錢")
        check("ja", "駅前広場")
        let shared = recognition.hypotheses(for: "你好", maximum: 4)
        XCTAssertGreaterThan(shared[PlatformLanguage(rawValue: "zh-Hans")] ?? 0, shared[PlatformLanguage(rawValue: "zh-Hant")] ?? 1)
        XCTAssertLessThan(shared.values.max() ?? 1, certain)
    }

    func testTheAnswerHoldsAtMostTheAskedNumberOfProbabilities() {
        let text = "Internet problem"
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: 0), [:])
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: -1), [:])
        let all = recognition.hypotheses(for: text, maximum: 100), top = all.sorted { $0.value > $1.value }
        XCTAssertGreaterThan(all.count, 2)
        XCTAssertLessThanOrEqual(all.values.reduce(0, +), 1.000001)
        XCTAssertTrue(all.keys.allSatisfy(recognition.languages.contains))
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: 1), [top[0].key: top[0].value])
        XCTAssertEqual(recognition.hypotheses(for: text, maximum: 2), [top[0].key: top[0].value, top[1].key: top[1].value])
    }

    func testSentencesKeepEveryCharacter() {
        let expected: [[String]] = [
            ["One. ", "Two."],
            ["  Hi there! ", "How are you?  ", "Fine.\n\n", "Bye"],
            ["你好！", "今天天气很好。", "我们走吧"],
            ["यह ठीक है। ", "चलो चलें।"],
            ["آج موسم اچھا ہے۔ ", "کیا آپ آئیں گے؟ ", "ہاں"],
            ["“Really?” ", "She left (at last.) ", "Good."],
            ["First line\n", "second line\r\n", "third"],
            ["no mark at all"]
        ]
        for sentences in expected { XCTAssertEqual(recognition.sentences(in: sentences.joined()), sentences) }
        XCTAssertEqual(recognition.sentences(in: ""), [])
        XCTAssertEqual(recognition.sentences(in: " \n "), [])
    }

    func testNumbersInitialsAndAddressesDoNotEndASentence() {
        for text in ["Version 3.5 is out... and it works.", "J. R. R. Tolkien wrote it.", "Open example.com/a.b?c=d!e now", "Приду к 10.30, т. е. скоро."] {
            XCTAssertEqual(recognition.sentences(in: text), [text])
        }
    }

    func testJoinedSentencesInDifferentScripts() {
        let cases = [
            ["Hello my friend!", "Привет, как дела?"], ["Добрый вечер!", "How are you?"],
            ["Hello my friend?", "你好世界。"], ["Okay!", "오늘 날씨가 정말 좋네요."],
            ["Where are you?", "давай встретимся сегодня"], ["Que\u{301}?!»", "привет"],
            ["go!?...", "界"], ["go!", "界?", "да"], ["α!", "가"], ["Hello!", "пример."],
            ["example.com?да Hi!", "мир x?я#tag"], ["example。", "com?привет"]
        ]
        for expected in cases {
            let text = expected.joined(), parts = recognition.sentences(in: text)
            XCTAssertEqual(parts, expected)
            XCTAssertTrue(parts.joined().utf8.elementsEqual(text.utf8))
        }
    }

    func testJoinedSentencesKeepAddressesAndRelatedScriptsTogether() {
        for text in [
            "你!かな", "かな?世界", "字?ㄅ", "ㄅ!字", "go!\u{FE0F}界", "go?🙂界", "go?٣", "×!界",
            "go!now", "go.да", "go…да", "1?2", "https://example.com/a?привет", "пример.рф?Hello",
            "person@example.com!Привет", "Hi!домен.рф", "go?да#тег", "a?б:в", "example．com?привет",
            "name＠example!Привет", "go?да@\u{301}tag", "Hello my friend example．com?Привет, как дела?"
        ] {
            XCTAssertEqual(recognition.sentences(in: text), [text])
        }
        for marker in ["＠", "＃", "：", "／", "＼", "．", "｡", "\\", "/"] {
            let text = "Hi!да" + marker + "host"
            XCTAssertEqual(recognition.sentences(in: text), [text])
        }
        let repeated = "a" + String(repeating: "\u{301}", count: 1000) + String(repeating: "!б?a", count: 1000)
        let parts = recognition.sentences(in: repeated)
        XCTAssertEqual(parts.count, 2001)
        XCTAssertTrue(parts.joined().utf8.elementsEqual(repeated.utf8))
        XCTAssertEqual(recognition.sentences(in: repeated + "#tag"), [repeated + "#tag"])
    }

    func testJoinedSentencesReachTheTranslationThreshold() {
        for (text, targets) in [("Hello my friend!Привет, как дела?", ["en", "ru"]), ("Добрый вечер!How are you?", ["en", "ru"]), ("Hello my friend?你好世界。", ["en"])] {
            for target in targets {
                XCTAssertLessThan(probabilityOfAnotherLanguage(in: text, than: target), certain)
                XCTAssertTrue(recognition.sentences(in: text).contains { probabilityOfAnotherLanguage(in: $0, than: target) >= certain })
            }
        }
        for text in ["Hello my friend!How are you?", "Hello my friend example．com?Привет, как дела?"] {
            XCTAssertFalse(recognition.sentences(in: text).contains { probabilityOfAnotherLanguage(in: $0, than: "en") >= certain })
        }
    }

    func testLongTextWithoutSpacesIsReadInOnePass() {
        let start = DispatchTime.now().uptimeNanoseconds
        for part in ["a", "-", "a.", "A1."] {
            XCTAssertLessThanOrEqual(WrittenWord.words(in: String(repeating: part, count: 16_000 / part.count) + " end").count, 8_001, part)
        }
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9, 4)
    }

    func testOnlyWholeAddressesAreLeftOut() {
        for (text, words) in [
            ("one http://two three", "one three"), ("one 1http://two three", "one three"), ("one HTTPS://Two?q=three four", "one four"), ("one ://two three", "one two three"),
            ("one www.two three", "one three"), ("one two@three four", "one four"), ("one two@ three @four", "one two three"), ("one #two three", "one three"), ("one #twoé three", "one twoé three"),
            ("one#two three", "one two three"), ("one /two three", "one three"), ("one/two three", "one two three"), ("one $two three", "one three"),
            ("one two.three four", "one four"), ("one two.three/four five", "one five"), ("one two.t three", "one two t three"), ("one two.three-four five", "one four five"),
            ("one two..three four", "one two three four"), ("one two.three.f four", "one f four"), ("one -two.three, four", "one four"), ("один.two three", "один two three"),
            ("one.два три", "one два три"), ("one two.threeé four", "one two threeé four"), ("one two+three.four five", "one two five"), ("one two.three_four five", "one two three four five"), ("one two.three?four five", "one five")
        ] {
            XCTAssertEqual(WrittenWord.words(in: text).map(\.text).joined(separator: " "), words, text)
        }
    }

    func testProbabilitiesKeepTheirValues() {
        for (text, expected) in [
            ("Internet problem", ["nb": 0.27798822749330426, "de": 0.2586799582515694]), ("Merci", ["fr": 0.768898229374038, "it": 0.010721053716517324]),
            ("до завтра", ["uk": 0.6147204837992114, "ru": 0.3534896295892953]), ("dobar dan", ["hr": 0.850690475961954, "id": 0.05095181458431129]),
            ("नमस्ते दोस्त", ["hi": 0.9956788935913103]), ("سلام دوست", ["fa": 0.5101551599805119, "ur": 0.4867131135311733]),
            ("你好", ["zh-Hans": 0.640495867768595, "zh-Hant": 0.340909090909091]), ("Muzes prijit zitra?", ["cs": 0.9999444421636648]),
            ("The meeting is moved to Thursday. Встречу перенесли на четверг.", ["ru": 0.7125673500116281, "en": 0.26468826138517904])
        ] {
            let found = recognition.hypotheses(for: text, maximum: 2)
            XCTAssertEqual(Set(found.keys.map(\.rawValue)), Set(expected.keys), text)
            for (language, value) in expected { XCTAssertEqual(found[PlatformLanguage(rawValue: language)] ?? 0, value, accuracy: 1e-9, "\(text) \(language)") }
        }
    }

    private func probabilityOfAnotherLanguage(in text: String, than language: String) -> Double {
        recognition.probabilityOfAnotherLanguage(in: text) { $0.rawValue == language }
    }

    func testATextBetweenTwoCloseLanguagesIsStillForeignToOtherReaders() {
        for (language, relative, text) in [
            ("id", "ms", "Saya pergi keluar sebentar."), ("da", "nb", "Jeg kommer hjem om en time."), ("cs", "sk", "Budu doma za hodinu."), ("ru", "uk", "Мама дома, приходи.")
        ] {
            XCTAssertLessThan(best(text)?.value ?? 1, certain, text)
            XCTAssertGreaterThanOrEqual(probabilityOfAnotherLanguage(in: text, than: "en"), certain, text)
            XCTAssertLessThan(probabilityOfAnotherLanguage(in: text, than: language), certain, text)
            XCTAssertLessThan(probabilityOfAnotherLanguage(in: text, than: relative), certain, text)
        }
    }

    func testNamesAndWordsOfManyLanguagesAreNotForeign() {
        for text in ["Tom", "Anna", "Hallo Tom", "ok", "taxi", "12:30", ""] {
            for language in ["en", "ru", "cs"] {
                XCTAssertLessThan(probabilityOfAnotherLanguage(in: text, than: language), certain, "\(text) for \(language)")
            }
        }
    }

    func testARecognitionWithoutItsOwnRuleTakesTheBestLanguage() {
        final class Recognition: PlatformLanguageRecognition {
            let languages = ["da", "nb"].map(PlatformLanguage.init)
            func sentences(in text: String) -> [String] { [text] }
            func hypotheses(for text: String, maximum: Int) -> [PlatformLanguage: Double] {
                Dictionary(uniqueKeysWithValues: [("da", 0.6), ("nb", 0.4)].prefix(maximum).map { (PlatformLanguage(rawValue: $0.0), $0.1) })
            }
        }
        XCTAssertEqual(Recognition().probabilityOfAnotherLanguage(in: "Hej") { $0.rawValue == "en" }, 0.6)
        XCTAssertEqual(Recognition().probabilityOfAnotherLanguage(in: "Hej") { $0.rawValue == "da" }, 0)
    }

    func testLetterTablesAgreeWithUnicode() {
        var different: [UInt32] = []
        for scalar in (0 ... UInt32(0x1FFFF)).compactMap(Unicode.Scalar.init) {
            let kind: WrittenWord.Kind
            switch scalar.properties.generalCategory {
            case .decimalNumber: kind = .digit
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark: kind = .letter
            default: kind = .other
            }
            if WrittenWord.kind(of: scalar) != kind { different.append(scalar.value) }
            guard WrittenWord.isSimple(scalar) else { continue }
            let text = String(scalar), lowercased = String(WrittenWord.lowercased(scalar))
            if !text.precomposedStringWithCompatibilityMapping.unicodeScalars.elementsEqual(text.unicodeScalars) || !text.lowercased().unicodeScalars.elementsEqual(lowercased.unicodeScalars) { different.append(scalar.value) }
        }
        XCTAssertEqual(different, [])
    }

    func testConcurrentCallersGetTheSameAnswers() {
        let expected = Self.greetings.map { recognition.hypotheses(for: $0.text, maximum: 4) }
        var different = 0
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 400) { iteration in
            let index = iteration % expected.count
            if recognition.hypotheses(for: Self.greetings[index].text, maximum: 4) != expected[index] { lock.withLock { different += 1 } }
        }
        XCTAssertEqual(different, 0)
    }

    func testWordListsAreCleanAndHaveNoRepeats() {
        for (lists, system) in [(LanguageWords.latin, WritingSystem.latin), (LanguageWords.cyrillic, .cyrillic), (LanguageWords.arabic, .arabic), (LanguageWords.devanagari, .devanagari)] {
            for (language, list) in lists {
                let words = list.split(separator: " ").map(String.init)
                XCTAssertGreaterThan(words.count, 200, language)
                XCTAssertEqual(Set(words).count, words.count, language)
                for word in words {
                    let read = WrittenWord.words(in: word)
                    XCTAssertEqual(read.map(\.text), [word], language)
                    XCTAssertEqual(read.first?.system, system, "\(language) \(word)")
                }
            }
        }
    }
}

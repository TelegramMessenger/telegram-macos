use std::sync::LazyLock;
use std::thread;

use telegram_language_model::{LANGUAGES, Sample, hypotheses_into, sentences};

const CERTAIN: f64 = 0.9;

const GREETINGS: [(&str, &str); 57] = [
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
    ("fa", "سلام، امروز حالت چطور است؟ فردا می\u{200c}بینمت."),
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
    ("zh-Hant", "你好，今天過得怎麼樣？我們明天見。"),
];

const MESSAGES: [(&str, &str); 33] = [
    ("ar", "لا أستطيع الحضور إلى العمل اليوم لأنني مريض."),
    ("bg", "Днес не мога да дойда на работа, защото съм болен."),
    ("ca", "Avui no puc venir a la feina perquè estic malalt."),
    ("cs", "Dnes nemůžu přijít do práce, protože jsem nemocný."),
    ("da", "Jeg kan ikke komme på arbejde i dag, fordi jeg er syg."),
    ("de", "Ich kann heute nicht zur Arbeit kommen, weil ich krank bin."),
    ("en", "I can't come to work today because I am ill."),
    ("es", "Hoy no puedo ir al trabajo porque estoy enfermo."),
    ("fa", "امروز نمی\u{200c}توانم سر کار بیایم چون مریض هستم."),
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
    ("vi", "Hôm nay tôi không thể đi làm vì tôi bị ốm."),
];

static SIMPLE: LazyLock<Vec<u32>> = LazyLock::new(|| {
    let row = include_str!("classification.txt").lines().find_map(|line| line.strip_prefix("simple ")).unwrap();
    row.split(' ').map(|edge| u32::from_str_radix(edge, 16).unwrap()).collect()
});

fn compatible(text: &str) -> String {
    text.replace('և', "եւ").chars().map(|c| if matches!(c, '！'..='～') { (c as u8 + 32) as char } else { c }).collect()
}

fn hypotheses(text: &str, maximum: usize) -> Vec<(&'static str, f64)> {
    let mut found = vec![(0, 0.0); maximum];
    let is_simple = text.chars().all(|c| SIMPLE.partition_point(|&edge| edge <= c.into()) % 2 == 1);
    let count = if is_simple {
        hypotheses_into(Sample::Simple(text), &mut found)
    } else {
        hypotheses_into(Sample::NormalizedLowercase(&compatible(text).to_lowercase()), &mut found)
    };
    found[..count].iter().map(|&(index, value)| (LANGUAGES[index], value)).collect()
}

fn best(text: &str) -> (&'static str, f64) {
    hypotheses(text, 1).first().copied().unwrap_or_default()
}

fn check(rows: &[(&str, &str)]) {
    for &(language, text) in rows {
        let (found, value) = best(text);
        assert_eq!(found, language, "{text}");
        assert!(value >= CERTAIN, "{text}: {value}");
    }
}

fn value(found: &[(&str, f64)], language: &str) -> f64 {
    found.iter().find(|(code, _)| *code == language).map_or(0.0, |(_, value)| *value)
}

fn another(text: &str, than: &str) -> f64 {
    hypotheses(text, 2).into_iter().filter(|(code, _)| *code != than).map(|(_, value)| value).sum()
}

fn parts(text: &str) -> Vec<&str> {
    sentences(text).into_iter().map(|range| &text[range]).collect()
}

#[test]
fn every_language_of_the_mac_is_recognized_with_certainty() {
    let mut languages = LANGUAGES.to_vec();
    languages.sort_unstable();
    assert_eq!(languages, GREETINGS.map(|(language, _)| language));
    check(&GREETINGS);
}

#[test]
fn languages_that_share_an_alphabet_are_told_apart() {
    check(&MESSAGES);
}

#[test]
fn letters_typed_without_accents_keep_the_language() {
    check(&[
        ("cs", "Dobry vecer, prosim te, muzes mi zitra zavolat?"),
        ("de", "Koennen wir uns morgen fruh vor der Schule treffen?"),
        ("es", "Manana por la manana te llamo y hablamos de todo"),
        ("fr", "Ca va etre complique, je suis desole pour hier"),
        ("pl", "Czesc, prosze zadzwon do mnie jak bedziesz w domu"),
        ("tr", "Aksam eve gelince beni arar misin, cok onemli"),
    ]);
}

#[test]
fn long_words_outside_the_lists_are_recognized_by_their_spelling() {
    for (language, text) in [
        ("cs", "Nejneobhospodařovávatelnější"),
        ("de", "Donaudampfschifffahrtsgesellschaft"),
        ("fi", "Lentokonesuihkuturbiinimoottori räjähti"),
        ("hu", "Megszentségteleníthetetlenség"),
        ("is", "Vaðlaheiðarvegavinnuverkfærageymsluskúr"),
        ("kk", "Қанағаттандырылмағандықтарыңыздан"),
        ("nl", "Aansprakelijkheidsverzekering"),
        ("pl", "Szczebrzeszyński"),
        ("tr", "Çekoslovakyalılaştıramadıklarımızdan"),
    ] {
        assert_eq!(best(text).0, language, "{text}");
    }
}

#[test]
fn addresses_names_and_code_are_not_language() {
    check(&[
        ("ru", "Вот статья, почитай вечером: https://example.com/the-weather-is-nice-today-and-we-go-for-a-walk"),
        ("de", "Schreib mir bitte an the.weather.is.nice@example.com oder @the_weather_is_nice"),
        ("uk", "Ми з John Smith зустрічаємося завтра біля Central Station"),
        ("ja", "新しいiPhoneをAmazonで買いました"),
        ("de", "Das Meeting mit dem Customer Support ist leider cancelled worden"),
    ]);
    for text in [
        "https://example.com/the/weather/is/nice",
        "www.example.com/how-are-you",
        "someone@example.com",
        "@how_are_you",
        "#howareyou /start",
        "example.com",
        "h264 1080p mp4 x86",
    ] {
        assert_eq!(hypotheses(text, 4), [], "{text}");
    }
}

#[test]
fn short_or_unclear_text_is_never_certain() {
    for text in [
        "ok",
        "haha",
        "lol",
        "Anna",
        "Hmm",
        "a",
        "я",
        "가",
        "ок",
        "R2D2",
        "no",
        "Merci",
        "Déjà vu",
        "John Smith",
        "New York",
        "Buenos Aires",
        "+1 (555) 010-0199",
        "😂😂😂",
        "!!!",
        "",
        "   \n",
        "Kaixo, zer moduz zaude gaur? Bihar arratsaldean ikusiko gara.",
        "Sveiks, kā tev šodien iet? Tiksimies rīt vakarā.",
        "Përshëndetje, si je sot? Shihemi nesër në mbrëmje.",
    ] {
        assert!(best(text).1 < CERTAIN, "{text}");
    }
}

#[test]
fn text_in_two_languages_names_both() {
    let found = hypotheses("The meeting is moved to Thursday. Встречу перенесли на четверг.", 4);
    assert!(value(&found, "en") > 0.2 && value(&found, "ru") > 0.2);
    assert!(found.iter().all(|(_, value)| *value < CERTAIN));
}

#[test]
fn chinese_writings_and_japanese_without_kana_are_told_apart() {
    check(&[("zh-Hans", "请问这个多少钱"), ("zh-Hant", "請問這個多少錢"), ("ja", "駅前広場")]);
    let shared = hypotheses("你好", 4);
    assert!(value(&shared, "zh-Hans") > value(&shared, "zh-Hant") && value(&shared, "zh-Hant") > 0.0);
    assert!(!shared.is_empty() && shared.iter().all(|(_, value)| *value < CERTAIN));
}

#[test]
fn names_and_words_of_many_languages_are_not_foreign() {
    for text in ["Tom", "Anna", "Hallo Tom", "ok", "taxi", "12:30", ""] {
        for language in ["en", "ru", "cs"] {
            assert!(another(text, language) < CERTAIN, "{text} for {language}");
        }
    }
}

#[test]
fn sentences_keep_every_character() {
    let rows: [&[&str]; 8] = [
        &["One. ", "Two."],
        &["  Hi there! ", "How are you?  ", "Fine.\n\n", "Bye"],
        &["你好！", "今天天气很好。", "我们走吧"],
        &["यह ठीक है। ", "चलो चलें।"],
        &["آج موسم اچھا ہے۔ ", "کیا آپ آئیں گے؟ ", "ہاں"],
        &["“Really?” ", "She left (at last.) ", "Good."],
        &["First line\n", "second line\r\n", "third"],
        &["no mark at all"],
    ];
    for expected in rows {
        assert_eq!(parts(&expected.concat()), expected);
    }
    assert!(parts("").is_empty() && parts(" \n ").is_empty());
}

#[test]
fn numbers_initials_and_addresses_do_not_end_a_sentence() {
    for text in [
        "Version 3.5 is out... and it works.",
        "J. R. R. Tolkien wrote it.",
        "Open example.com/a.b?c=d!e now",
        "Приду к 10.30, т. е. скоро.",
    ] {
        assert_eq!(parts(text), [text]);
    }
}

#[test]
fn joined_sentences_in_different_scripts() {
    let rows: [&[&str]; 12] = [
        &["Hello my friend!", "Привет, как дела?"],
        &["Добрый вечер!", "How are you?"],
        &["Hello my friend?", "你好世界。"],
        &["Okay!", "오늘 날씨가 정말 좋네요."],
        &["Where are you?", "давай встретимся сегодня"],
        &["Que\u{301}?!»", "привет"],
        &["go!?...", "界"],
        &["go!", "界?", "да"],
        &["α!", "가"],
        &["Hello!", "пример."],
        &["example.com?да Hi!", "мир x?я#tag"],
        &["example。", "com?привет"],
    ];
    for expected in rows {
        assert_eq!(parts(&expected.concat()), expected);
    }
}

#[test]
fn joined_sentences_keep_addresses_and_related_scripts_together() {
    for text in [
        "你!かな",
        "かな?世界",
        "字?ㄅ",
        "ㄅ!字",
        "go!\u{FE0F}界",
        "go?🙂界",
        "go?٣",
        "×!界",
        "go!now",
        "go.да",
        "go…да",
        "1?2",
        "https://example.com/a?привет",
        "пример.рф?Hello",
        "person@example.com!Привет",
        "Hi!домен.рф",
        "go?да#тег",
        "a?б:в",
        "example．com?привет",
        "name＠example!Привет",
        "go?да@\u{301}tag",
        "Hello my friend example．com?Привет, как дела?",
    ] {
        assert_eq!(parts(text), [text]);
    }
    for marker in ["＠", "＃", "：", "／", "＼", "．", "｡", "\\", "/"] {
        let text = format!("Hi!да{marker}host");
        assert_eq!(parts(&text), [&text]);
    }
    let repeated = format!("a{}{}", "\u{301}".repeat(1000), "!б?a".repeat(1000));
    let found = parts(&repeated);
    assert_eq!(found.len(), 2001);
    assert_eq!(found.concat(), repeated);
    let tagged = format!("{repeated}#tag");
    assert_eq!(parts(&tagged), [&tagged]);
}

#[test]
fn joined_sentences_reach_the_translation_threshold() {
    for (text, targets) in [
        ("Hello my friend!Привет, как дела?", &["en", "ru"][..]),
        ("Добрый вечер!How are you?", &["en", "ru"]),
        ("Hello my friend?你好世界。", &["en"]),
    ] {
        for target in targets {
            assert!(another(text, target) < CERTAIN, "{text} {target}");
            assert!(parts(text).into_iter().any(|part| another(part, target) >= CERTAIN), "{text} {target}");
        }
    }
    let address = "Hello my friend example．com?Привет, как дела?";
    assert_eq!(parts(address), [address]);
    for part in parts("Hello my friend!How are you?").into_iter().chain([address]) {
        assert!(another(part, "en") < CERTAIN, "{part}");
    }
}

#[test]
fn concurrent_callers_get_the_same_answers() {
    let expected = GREETINGS.map(|(_, text)| hypotheses(text, 4));
    thread::scope(|scope| {
        for first in 0..8 {
            let expected = &expected;
            scope.spawn(move || {
                for index in (first..400).step_by(8).map(|iteration| iteration % GREETINGS.len()) {
                    assert_eq!(hypotheses(GREETINGS[index].1, 4), expected[index]);
                }
            });
        }
    });
}

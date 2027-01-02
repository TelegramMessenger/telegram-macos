use std::borrow::Cow;
use std::collections::HashMap;
use std::sync::LazyLock;
use telegram_screen_updates::json::Document;

const UNOFFERED: [&str; 3] = ["zh-CN", "iw", "fil"];

const USER_AGENTS: [&str; 6] = [
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.45 Safari/537.36",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.110 Safari/537.36",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:94.0) Gecko/20100101 Firefox/94.0",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:95.0) Gecko/20100101 Firefox/95.0",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.93 Safari/537.36",
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.55 Safari/537.36",
];

/// The languages a text can be translated to, with their codes. The first code of a language stands for the others.
pub const LANGUAGES: [(&str, &[&str]); 108] = [
    ("Afrikaans", &["af"]),
    ("Albanian", &["sq"]),
    ("Amharic", &["am"]),
    ("Arabic", &["ar"]),
    ("Armenian", &["hy"]),
    ("Azerbaijani", &["az"]),
    ("Basque", &["eu"]),
    ("Belarusian", &["be"]),
    ("Bengali", &["bn"]),
    ("Bosnian", &["bs"]),
    ("Bulgarian", &["bg"]),
    ("Catalan", &["ca"]),
    ("Cebuano", &["ceb"]),
    ("Chinese (Simplified)", &["zh-CN", "zh"]),
    ("Chinese (Traditional)", &["zh-TW"]),
    ("Corsican", &["co"]),
    ("Croatian", &["hr"]),
    ("Czech", &["cs"]),
    ("Danish", &["da"]),
    ("Dutch", &["nl"]),
    ("English", &["en"]),
    ("Esperanto", &["eo"]),
    ("Estonian", &["et"]),
    ("Finnish", &["fi"]),
    ("French", &["fr"]),
    ("Frisian", &["fy"]),
    ("Galician", &["gl"]),
    ("Georgian", &["ka"]),
    ("German", &["de"]),
    ("Greek", &["el"]),
    ("Gujarati", &["gu"]),
    ("Haitian Creole", &["ht"]),
    ("Hausa", &["ha"]),
    ("Hawaiian", &["haw"]),
    ("Hebrew", &["he", "iw"]),
    ("Hindi", &["hi"]),
    ("Hmong", &["hmn"]),
    ("Hungarian", &["hu"]),
    ("Icelandic", &["is"]),
    ("Igbo", &["ig"]),
    ("Indonesian", &["id"]),
    ("Irish", &["ga"]),
    ("Italian", &["it"]),
    ("Japanese", &["ja"]),
    ("Javanese", &["jv"]),
    ("Kannada", &["kn"]),
    ("Kazakh", &["kk"]),
    ("Khmer", &["km"]),
    ("Kinyarwanda", &["rw"]),
    ("Korean", &["ko"]),
    ("Kurdish", &["ku"]),
    ("Kyrgyz", &["ky"]),
    ("Lao", &["lo"]),
    ("Latvian", &["lv"]),
    ("Lithuanian", &["lt"]),
    ("Luxembourgish", &["lb"]),
    ("Macedonian", &["mk"]),
    ("Malagasy", &["mg"]),
    ("Malay", &["ms"]),
    ("Malayalam", &["ml"]),
    ("Maltese", &["mt"]),
    ("Maori", &["mi"]),
    ("Marathi", &["mr"]),
    ("Mongolian", &["mn"]),
    ("Myanmar (Burmese)", &["my"]),
    ("Nepali", &["ne"]),
    ("Norwegian", &["no"]),
    ("Nyanja (Chichewa)", &["ny"]),
    ("Odia (Oriya)", &["or"]),
    ("Pashto", &["ps"]),
    ("Persian", &["fa"]),
    ("Polish", &["pl"]),
    ("Portuguese (Portugal, Brazil)", &["pt"]),
    ("Punjabi", &["pa"]),
    ("Romanian", &["ro"]),
    ("Russian", &["ru"]),
    ("Samoan", &["sm"]),
    ("Scots Gaelic", &["gd"]),
    ("Serbian", &["sr"]),
    ("Sesotho", &["st"]),
    ("Shona", &["sn"]),
    ("Sindhi", &["sd"]),
    ("Sinhala (Sinhalese)", &["si"]),
    ("Slovak", &["sk"]),
    ("Slovenian", &["sl"]),
    ("Somali", &["so"]),
    ("Spanish", &["es"]),
    ("Sundanese", &["su"]),
    ("Swahili", &["sw"]),
    ("Swedish", &["sv"]),
    ("Tagalog (Filipino)", &["tl", "fil"]),
    ("Tajik", &["tg"]),
    ("Tamil", &["ta"]),
    ("Tatar", &["tt"]),
    ("Telugu", &["te"]),
    ("Thai", &["th"]),
    ("Turkish", &["tr"]),
    ("Turkmen", &["tk"]),
    ("Ukrainian", &["uk"]),
    ("Urdu", &["ur"]),
    ("Uyghur", &["ug"]),
    ("Uzbek", &["uz"]),
    ("Vietnamese", &["vi"]),
    ("Welsh", &["cy"]),
    ("Xhosa", &["xh"]),
    ("Yiddish", &["yi"]),
    ("Yoruba", &["yo"]),
    ("Zulu", &["zu"]),
];

pub fn language_key(name: &str) -> String {
    let words: Vec<&str> = name.split(|c: char| !c.is_ascii_alphanumeric()).filter(|word| !word.is_empty()).collect();
    format!("Translate.Language.{}", words.join("_"))
}

static PLACES: LazyLock<HashMap<&str, usize>> = LazyLock::new(|| {
    let places = LANGUAGES.iter().enumerate();
    places.flat_map(|(place, (_, codes))| codes.iter().map(move |code| (*code, place))).collect()
});

fn place(code: &str) -> Option<usize> {
    PLACES.get(code).copied()
}

pub fn is_offered(code: &str) -> bool {
    place(code).is_some() && !UNOFFERED.contains(&code)
}

pub fn normalized(code: &str) -> &str {
    if place(code).is_some() {
        return code;
    }
    let has = |names: &[&str]| code.split('-').any(|part| names.iter().any(|name| part.eq_ignore_ascii_case(name)));
    let base = code.split('-').next().unwrap_or(code);
    if base.eq_ignore_ascii_case("zh") && !has(&["hans"]) && has(&["hant", "tw", "hk", "mo"]) {
        return "zh-TW";
    }
    if base == "nb" { "no" } else { base }
}

/// The place of a code's language in `LANGUAGES`.
pub fn known_language(code: &str) -> Option<usize> {
    place(normalized(code))
}

fn canonical(code: &str) -> &str {
    known_language(code).map_or(code, |place| LANGUAGES[place].1[0])
}

pub fn is_language(code: &str, languages: &[&str]) -> bool {
    let code = canonical(code);
    languages.iter().any(|language| canonical(language) == code)
}

/// The most likely language that a text can be translated from.
pub fn guessed<'a>(guesses: &[(&'a str, f64)]) -> Option<&'a str> {
    let is_translated = |code: &str| match code.split_once('-') {
        Some((base, _)) => is_offered(base),
        None => is_offered(if code == "nb" { "no" } else { code }),
    };
    let mut best: Option<(&str, f64)> = None;
    for &(code, share) in guesses.iter().filter(|(code, _)| is_translated(code)) {
        if best.is_none_or(|(_, most)| share > most) {
            best = Some((code, share));
        }
    }
    best.map(|(code, _)| code)
}

/// The address that translates a text, and the browser to ask it as.
pub fn translation_request(text: &str, from: &str, to: &str, chance: usize) -> (String, &'static str) {
    let question = [
        "https://translate.goo",
        "gleapis.com/transl",
        "ate_a",
        "/singl",
        "e?client=gtx&sl=",
        from,
        "&tl=",
        to,
        "&dt=t&ie=UTF-8&oe=UTF-8&otf=1&ssel=0&tsel=0&kc=7&dt=at&dt=bd&dt=ex&dt=ld&dt=md&dt=qca&dt=rw&dt=rm&dt=ss&q=",
    ];
    let mut address = question.concat();
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~!$'()*,:@/?".contains(&byte) {
            address.push(byte.into());
        } else {
            address.push('%');
            address.extend([byte >> 4, byte & 15].map(|half| char::from(b"0123456789ABCDEF"[usize::from(half)])));
        }
    }
    (address, USER_AGENTS[chance % USER_AGENTS.len()])
}

/// The translated text and the language it was translated from.
pub fn translation(answer: &[u8]) -> Option<(String, Option<String>)> {
    let answer = Document::read(answer)?;
    let mut parts = answer.root().items()?;
    let blocks = parts.next()?.items().into_iter().flatten();
    let texts = blocks.filter_map(|block| block.items()?.next()?.text()).filter(|text| text != "null");
    let text = texts.collect::<String>();
    Some((text, parts.nth(1).and_then(|language| language.text()).map(Cow::into_owned)))
}

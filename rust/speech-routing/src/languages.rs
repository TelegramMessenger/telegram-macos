use std::borrow::Cow;
use telegram_screen_updates::json::Document;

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
    const PREFIX: &str = "Translate.Language.";
    let mut out = String::with_capacity(PREFIX.len() + name.len());
    out.push_str(PREFIX);
    let mut need_sep = false;
    let mut start = None;
    for (i, b) in name.bytes().enumerate() {
        if b.is_ascii_alphanumeric() {
            if start.is_none() {
                if need_sep {
                    out.push('_');
                }
                start = Some(i);
            }
        } else if let Some(s) = start.take() {
            out.push_str(&name[s..i]);
            need_sep = true;
        }
    }
    if let Some(s) = start {
        out.push_str(&name[s..]);
    }
    out
}

const fn eq_bytes(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut i = 0;
    while i < a.len() {
        if a[i] != b[i] {
            return false;
        }
        i += 1;
    }
    true
}

const fn find_code(code: &[u8]) -> usize {
    let mut place = 0;
    while place < LANGUAGES.len() {
        let codes = LANGUAGES[place].1;
        let mut i = 0;
        while i < codes.len() {
            if eq_bytes(codes[i].as_bytes(), code) {
                return place;
            }
            i += 1;
        }
        place += 1;
    }
    panic!("missing code")
}

const CEB_PLACE: usize = find_code(b"ceb");
const FIL_PLACE: usize = find_code(b"fil");
const HAW_PLACE: usize = find_code(b"haw");
const HMN_PLACE: usize = find_code(b"hmn");
const ZH_CN_PLACE: usize = find_code(b"zh-CN");
const ZH_TW_PLACE: usize = find_code(b"zh-TW");

const PLACES_2: [[u8; 26]; 26] = {
    let mut table = [[0u8; 26]; 26];
    let mut place = 0;
    while place < LANGUAGES.len() {
        let codes = LANGUAGES[place].1;
        let mut i = 0;
        while i < codes.len() {
            let b = codes[i].as_bytes();
            if b.len() == 2 {
                table[(b[0] - b'a') as usize][(b[1] - b'a') as usize] = (place + 1) as u8;
            } else {
                assert!(
                    eq_bytes(b, b"ceb")
                        || eq_bytes(b, b"fil")
                        || eq_bytes(b, b"haw")
                        || eq_bytes(b, b"hmn")
                        || eq_bytes(b, b"zh-CN")
                        || eq_bytes(b, b"zh-TW")
                );
            }
            i += 1;
        }
        place += 1;
    }
    table
};

fn place(code: &str) -> Option<usize> {
    let bytes = code.as_bytes();
    match bytes.len() {
        2 => {
            let a = bytes[0].wrapping_sub(b'a');
            let b = bytes[1].wrapping_sub(b'a');
            if a < 26 && b < 26 {
                let entry = PLACES_2[usize::from(a)][usize::from(b)];
                if entry != 0 {
                    return Some(usize::from(entry - 1));
                }
            }
            None
        }
        3 => match bytes {
            b"ceb" => Some(CEB_PLACE),
            b"fil" => Some(FIL_PLACE),
            b"haw" => Some(HAW_PLACE),
            b"hmn" => Some(HMN_PLACE),
            _ => None,
        },
        5 => match bytes {
            b"zh-CN" => Some(ZH_CN_PLACE),
            b"zh-TW" => Some(ZH_TW_PLACE),
            _ => None,
        },
        _ => None,
    }
}

pub fn is_offered(code: &str) -> bool {
    !matches!(code, "zh-CN" | "iw" | "fil") && place(code).is_some()
}

pub fn normalized(code: &str) -> &str {
    if place(code).is_some() {
        return code;
    }
    let mut parts = code.split('-');
    let base = parts.next().unwrap_or(code);
    if base.eq_ignore_ascii_case("zh") {
        let mut is_hant = false;
        let mut is_hans = false;
        for part in parts {
            if part.eq_ignore_ascii_case("hans") {
                is_hans = true;
                break;
            }
            if part.eq_ignore_ascii_case("hant")
                || part.eq_ignore_ascii_case("tw")
                || part.eq_ignore_ascii_case("hk")
                || part.eq_ignore_ascii_case("mo")
            {
                is_hant = true;
            }
        }
        if !is_hans && is_hant {
            return "zh-TW";
        }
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

const SAFE_URL_BYTE: [bool; 256] = {
    let mut table = [false; 256];
    let mut b = 0usize;
    while b < 256 {
        let byte = b as u8;
        table[b] = byte.is_ascii_alphanumeric()
            || matches!(
                byte,
                b'-' | b'.'
                    | b'_'
                    | b'~'
                    | b'!'
                    | b'$'
                    | b'\''
                    | b'('
                    | b')'
                    | b'*'
                    | b','
                    | b':'
                    | b'@'
                    | b'/'
                    | b'?'
            );
        b += 1;
    }
    table
};

const HEX_UPPER: [u8; 16] = *b"0123456789ABCDEF";
const PCT_BYTES: [u8; 256 * 3] = {
    let mut table = [0u8; 256 * 3];
    let mut b = 0usize;
    while b < 256 {
        table[b * 3] = b'%';
        table[b * 3 + 1] = HEX_UPPER[b >> 4];
        table[b * 3 + 2] = HEX_UPPER[b & 15];
        b += 1;
    }
    table
};
const PCT_STR: &str = match std::str::from_utf8(&PCT_BYTES) {
    Ok(s) => s,
    Err(_) => unreachable!(),
};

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
    let total = question.iter().map(|s| s.len()).sum::<usize>() + text.len();
    let mut address = String::with_capacity(total);
    for part in question {
        address.push_str(part);
    }
    let bytes = text.as_bytes();
    let mut run_start = 0;
    for (i, &byte) in bytes.iter().enumerate() {
        if !SAFE_URL_BYTE[usize::from(byte)] {
            if run_start < i {
                address.push_str(&text[run_start..i]);
            }
            let at = usize::from(byte) * 3;
            address.push_str(&PCT_STR[at..at + 3]);
            run_start = i + 1;
        }
    }
    if run_start < bytes.len() {
        address.push_str(&text[run_start..]);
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

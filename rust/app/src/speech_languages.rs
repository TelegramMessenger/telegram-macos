use crate::speech_routing::{counted, push_str, push_strs, push_u32, read_f64, read_str, read_strs, read_u32};
use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_speech_routing::{
    LANGUAGES, Locales, flag, guessed, is_language, is_offered, known_language, language_key, normalized, translation,
    translation_request,
};

fn languages() -> Option<Vec<u8>> {
    let mut out = Vec::new();
    push_u32(&mut out, LANGUAGES.len())?;
    for (name, codes) in LANGUAGES {
        push_str(&mut out, name)?;
        push_str(&mut out, &language_key(name))?;
        push_strs(&mut out, codes)?;
    }
    let codes = LANGUAGES.iter().flat_map(|(_, codes)| *codes).copied();
    push_strs(&mut out, &codes.filter(|code| is_offered(code)).collect::<Vec<_>>())?;
    Some(out)
}

/// What is known of a code: whether it is among the languages, the number of its language from one, and its base code.
fn language(input: &mut &[u8]) -> Option<Vec<u8>> {
    let (code, languages) = (read_str(input)?, read_strs(input)?);
    let mut out = vec![u8::from(is_language(code, &languages))];
    push_u32(&mut out, known_language(code).map_or(0, |place| place + 1))?;
    push_str(&mut out, normalized(code))?;
    Some(out)
}

fn guess(input: &mut &[u8]) -> Option<Vec<u8>> {
    let count = read_u32(input)?;
    if count > input.len() / 12 {
        return None;
    }
    let guesses = (0..count).map(|_| Some((read_str(input)?, read_f64(input)?))).collect::<Option<Vec<_>>>()?;
    counted(guessed(&guesses)?)
}

fn request(input: &mut &[u8]) -> Option<Vec<u8>> {
    let chance = read_u32(input)?;
    let (text, from, to) = (read_str(input)?, read_str(input)?, read_str(input)?);
    let (address, agent) = translation_request(text, from, to, chance);
    let mut out = counted(&address)?;
    push_str(&mut out, agent)?;
    Some(out)
}

fn answer(input: &mut &[u8]) -> Option<Vec<u8>> {
    let (text, language) = translation(std::mem::take(input))?;
    let mut out = counted(&text)?;
    if let Some(language) = language {
        push_str(&mut out, &language)?;
    }
    Some(out)
}

/// The locale of the chosen language, if any, and the locales to listen in when none is chosen.
fn locales(input: &mut &[u8]) -> Option<Vec<u8>> {
    let (supported, system, suggested) = (read_strs(input)?, read_strs(input)?, read_strs(input)?);
    let (chat, chosen) = (read_str(input)?, read_str(input)?);
    let locales = Locales::new(&supported, &system);
    let mut out = Vec::new();
    push_strs(&mut out, locales.of_language(&[chosen]).as_slice())?;
    push_strs(&mut out, &locales.automatic(&suggested, chat))?;
    Some(out)
}

fn menu(input: &mut &[u8]) -> Option<Vec<u8>> {
    let (supported, system) = (read_strs(input)?, read_strs(input)?);
    let mut out = Vec::new();
    for (place, locale) in Locales::new(&supported, &system).menu() {
        push_u32(&mut out, place)?;
        push_str(&mut out, locale)?;
        push_str(&mut out, &flag(locale).unwrap_or_default())?;
    }
    Some(out)
}

pub fn run(operation: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let out = match operation {
            7 => languages(),
            8 => language(&mut input),
            9 => guess(&mut input),
            10 => request(&mut input),
            11 => answer(&mut input),
            12 => locales(&mut input),
            13 => menu(&mut input),
            _ => None,
        };
        out.filter(|_| input.is_empty())
    })
}

#[cfg(test)]
mod tests {
    use crate::speech_models::tests::{text, told, told_whole};

    fn list(texts: &[&str]) -> Vec<u8> {
        let texts = texts.iter().map(|item| text(item));
        [(texts.len() as u32).to_le_bytes().to_vec(), texts.collect::<Vec<_>>().concat()].concat()
    }

    #[test]
    fn the_languages_are_told_once_with_their_codes() {
        let languages = told_whole(7, &[]);
        let first =
            [&108u32.to_le_bytes()[..], &text("Afrikaans"), &text("Translate.Language.Afrikaans"), &list(&["af"])];
        assert!(languages.starts_with(&first.concat()));
        let last =
            [text("Zulu"), text("Translate.Language.Zulu"), list(&["zu"]), 108u32.to_le_bytes().to_vec(), text("af")];
        assert!(languages.windows(last.concat().len()).any(|part| part == last.concat()));
        assert!(languages.ends_with(&[text("yo"), text("zu")].concat()));
    }

    #[test]
    fn a_code_has_a_language_and_a_base() {
        let asked = |code: &str, among: &[&str]| told_whole(8, &[text(code), list(among)].concat());
        assert_eq!(asked("zh-Hant", &["ru", "zh-hk"]), [&[1, 15, 0, 0, 0][..], &text("zh-TW")].concat());
        assert_eq!(asked("xx-YY", &["ru"]), [&[0; 5][..], &text("xx")].concat());

        let guess = |code: &str, share: f64| [&text(code)[..], &share.to_le_bytes()].concat();
        let guesses = [&2u32.to_le_bytes()[..], &guess("en", 0.2), &guess("zh-Hans", 0.7)].concat();
        assert_eq!(told_whole(9, &guesses), text("zh-Hans"));
        assert_eq!(told(9, &[&1u32.to_le_bytes()[..], &guess("xx", 1.0)].concat()), None);
    }

    #[test]
    fn a_text_is_asked_for_and_its_translation_read() {
        let question = [&3u32.to_le_bytes()[..], &text("a b"), &text("auto"), &text("ru")].concat();
        let asked = String::from_utf8_lossy(&told_whole(10, &question)).into_owned();
        assert!(asked.contains("&sl=auto&tl=ru&") && asked.contains("&q=a%20b") && asked.contains("rv:95.0"));

        let answer = r#"[[["при","a"],["вет","b"]],null,"en"]"#;
        assert_eq!(told_whole(11, answer.as_bytes()), [text("привет"), text("en")].concat());
        assert_eq!(told(11, br#"[[["a","b"]]]"#), Some(text("a")));
    }

    #[test]
    fn speech_is_heard_in_the_locales_of_the_system() {
        let system = [list(&["en_US", "ru_RU", "de_DE"]), list(&["ru-RU"])].concat();
        let asked = |chosen: &str| told_whole(12, &[&system[..], &list(&["de"]), &text("en"), &text(chosen)].concat());
        let automatic = list(&["de_DE", "en_US", "ru_RU"]);
        assert_eq!(asked("ru"), [list(&["ru_RU"]), automatic.clone()].concat());
        assert_eq!(asked(""), [list(&[]), automatic].concat());

        let row = |place: u32, locale, flag| [&place.to_le_bytes()[..], &text(locale), &text(flag)].concat();
        let menu = [row(20, "en_US", "🇺🇸"), row(28, "de_DE", "🇩🇪"), row(75, "ru_RU", "🇷🇺")];
        assert_eq!(told_whole(13, &system), menu.concat());
    }
}

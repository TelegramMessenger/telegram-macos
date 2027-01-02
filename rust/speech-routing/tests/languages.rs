#[path = "support/cases.rs"]
mod cases;

use cases::{number, text};
use telegram_speech_routing::{
    LANGUAGES, Locales, flag, guessed, is_language, is_offered, known_language, language_key, normalized, translation,
    translation_request,
};

fn list(field: &str) -> Vec<String> {
    field.split(';').filter(|item| !item.is_empty()).map(text).collect()
}

fn borrowed(list: &[String]) -> Vec<&str> {
    list.iter().map(String::as_str).collect()
}

pub fn answer(case: &[&str]) -> String {
    match *case {
        ["all"] => {
            let coded = |code: &&str| if is_offered(code) { code.to_string() } else { format!("{code}-") };
            let codes = |codes: &[&str]| codes.iter().map(coded).collect::<Vec<_>>().join(",");
            let all = LANGUAGES.iter().map(|(name, list)| format!("{name}={}={}", language_key(name), codes(list)));
            all.collect::<Vec<_>>().join(";")
        }
        ["code", code] => {
            let code = text(code);
            let name = known_language(&code).map_or("~", |place| LANGUAGES[place].0);
            format!("{}|{name}", normalized(&code))
        }
        ["same", code, languages] => is_language(&text(code), &borrowed(&list(languages))).to_string(),
        ["guess", guesses] => {
            let guesses = guesses.split(';').filter_map(|guess| guess.split_once('='));
            let guesses: Vec<(&str, f64)> = guesses.map(|(code, bits)| (code, number(bits).unwrap())).collect();
            guessed(&guesses).unwrap_or("~").to_owned()
        }
        ["ask", question, from, to] => translation_request(&text(question), from, to, 0).0,
        ["translated", reply] => translation(text(reply).as_bytes())
            .map_or("~".into(), |(text, language)| format!("{text}|{}", language.as_deref().unwrap_or("~"))),
        ["locales", supported, system, suggested, chat, chosen] => {
            let (supported, system, suggested) = (list(supported), list(system), list(suggested));
            let locales = Locales::new(&borrowed(&supported), &borrowed(&system));
            let automatic = locales.automatic(&borrowed(&suggested), &text(chat));
            format!("{}|{}", locales.of_language(&[&text(chosen)]).unwrap_or("~"), automatic.join(";"))
        }
        ["menu", supported, system] => {
            let (supported, system) = (list(supported), list(system));
            let menu = Locales::new(&borrowed(&supported), &borrowed(&system)).menu().into_iter();
            let shown =
                |(place, id): (usize, &str)| format!("{}={id}={}", LANGUAGES[place].0, flag(id).unwrap_or_default());
            menu.map(shown).collect::<Vec<_>>().join(";")
        }
        _ => panic!("an unknown case: {case:?}"),
    }
}

#[test]
fn languages_are_what_they_were_in_swift() {
    cases::repeat(include_str!("languages.txt"), answer);
}

#[test]
fn reserved_signs_of_the_text_stay_inside_the_question() {
    let (address, _) = translation_request("a&b+c=d;e #f", "auto", "en", 0);
    let (_, question) = address.rsplit_once("&q=").unwrap();
    assert_eq!(question, "a%26b%2Bc%3Dd%3Be%20%23f");
    assert!(address.contains("&sl=auto&tl=en&"));
}

#[test]
fn every_browser_is_named_in_turn() {
    let browsers: Vec<&str> = (0..12).map(|chance| translation_request("", "auto", "en", chance).1).collect();
    assert_eq!(browsers[..6], browsers[6..]);
    assert!(
        (1..6)
            .all(|place| browsers[place].starts_with("Mozilla/5.0 (") && !browsers[..place].contains(&browsers[place]))
    );
}

#[test]
fn a_preferred_locale_gives_a_supported_one() {
    for (preferred, supported, expected) in [
        (&["en-US"][..], &["en_GB", "en_US"][..], Some("en_US")),
        (&["ru-US"], &["en_US", "ru_RU"], Some("ru_RU")),
        (&["en-RU"], &["en_AU", "en_GB", "en_US"], Some("en_US")),
        (&["de-CH"], &["de_AT", "de_CH", "de_DE"], Some("de_CH")),
        (&["en-RU", "ru_RU"], &["en_US", "ru_RU"], Some("en_US")),
        (&["ru_RU@rg=dezzzz"], &["en_US", "ru_RU"], Some("ru_RU")),
        (&["xx-YY", "fr_FR"], &["fr-CA", "fr-FR"], Some("fr-FR")),
        (&["xx-YY"], &["en_US"], None),
        (&[], &["en_US"], None),
    ] {
        assert_eq!(Locales::new(supported, preferred).automatic(&[], "").first().copied(), expected, "{preferred:?}");
    }
}

#[test]
fn a_language_is_heard_in_the_region_of_the_system() {
    let supported = ["en_AU", "en_GB", "en_US", "ru_RU", "zh_CN", "zh_HK", "zh_TW", "nb_NO", "he_IL"];
    for (codes, system, expected) in [
        (&["en"][..], &["ru-RU", "en-GB"][..], Some("en_GB")),
        (&["en"], &["ru-RU"], Some("en_US")),
        (&["ru"], &[], Some("ru_RU")),
        (&["ru_RU"], &["en-GB"], Some("ru_RU")),
        (&["zh-CN", "zh"], &["zh-Hant-TW"], Some("zh_CN")),
        (&["zh-TW"], &["zh-Hans-CN"], Some("zh_TW")),
        (&["no"], &[], Some("nb_NO")),
        (&["he", "iw"], &[], Some("he_IL")),
        (&["eo"], &["en-GB"], None),
    ] {
        assert_eq!(Locales::new(&supported, system).of_language(codes), expected, "{codes:?}");
    }
}

#[test]
fn the_language_of_an_identifier_is_its_first_part() {
    let supported = ["en_GB", "en_US", "ru_RU", "ru_UA", "zh_CN", "zh_TW"];
    for (system, language, expected) in
        [("ru_UA", "RU", "ru_UA"), ("en-US@rg=gbzzzz", "EN", "en_US"), ("zh-Hant-TW", "ZH", "zh_TW")]
    {
        assert_eq!(Locales::new(&supported, &[system]).of_language(&[language]), Some(expected));
    }
}

#[test]
fn each_language_is_listened_to_once() {
    let supported = ["en_US", "en_GB", "ru_RU", "de_DE"];
    let automatic = |system: &[&'static str]| Locales::new(&supported, system).automatic(&[], "");
    assert_eq!(automatic(&["ru-RU", "en-RU", "en-GB", "ru"]), ["ru_RU", "en_US"]);
    assert_eq!(automatic(&["en-GB", "ru-RU", "de-DE"]), ["en_GB", "ru_RU", "de_DE"]);
    assert!(automatic(&["xx"]).is_empty());
}

#[test]
fn suggested_languages_keep_their_order_before_the_language_of_the_chat() {
    let locales = Locales::new(&["de_DE", "en_US", "fr_FR", "ru_RU", "uz_UZ"], &["de-DE"]);
    assert_eq!(locales.automatic(&["ru-RU", "en-US", "uz-UZ"], "fr"), ["ru_RU", "en_US", "uz_UZ", "fr_FR", "de_DE"]);
}

#[test]
fn norwegian_filipino_and_hebrew_are_listened_to_by_their_old_codes() {
    let locales = Locales::new(&["en_US", "fil_PH", "he_IL", "nb_NO"], &["en-US"]);
    assert_eq!(locales.automatic(&["no"], "iw"), ["nb_NO", "he_IL", "en_US"]);
    assert_eq!(locales.automatic(&[], "tl"), ["fil_PH", "en_US"]);
}

#[test]
fn a_flag_is_of_the_region() {
    for (id, expected) in [("en_GB", "🇬🇧"), ("ru-RU", "🇷🇺"), ("zh-Hant-TW", "🇹🇼"), ("zh_CN", "🇨🇳")]
    {
        assert_eq!(flag(id).as_deref(), Some(expected));
    }
    assert_eq!([flag("en"), flag("es-419")], [None, None]);
}

fn is_target(code: &str) -> bool {
    LANGUAGES.iter().any(|(_, codes)| codes.contains(&code))
}

fn canonical(code: &str) -> &str {
    known_language(code).map_or(code, |place| LANGUAGES[place].1[0])
}

#[test]
fn regional_and_bokmal_codes_normalize_to_their_targets() {
    assert!(!is_target("pt-br"));
    assert_eq!(normalized("pt-br"), "pt");
    assert_eq!(normalized("zh-hans"), "zh");
    assert_eq!(normalized("nb"), "no");
    for code in ["zh-Hant", "zh-hant", "zh-hant-raw", "zh-Hant-TW", "zh-tw", "zh-hk", "zh-mo"] {
        assert_eq!(normalized(code), "zh-TW", "{code}");
    }
    assert!(is_offered("zh-TW"));
    assert_eq!(known_language("zh-Hans").map(|place| LANGUAGES[place].0), Some("Chinese (Simplified)"));
}

#[test]
fn canonical_codes_and_language_matching() {
    for (detected, selected) in
        [("zh-Hans", "zh-CN"), ("zh-Hant", "zh-TW"), ("nb", "no"), ("pt", "pt-br"), ("he", "iw")]
    {
        assert_eq!(canonical(detected), canonical(selected), "{detected}");
    }
    assert_ne!(canonical("zh-Hant"), canonical("zh-CN"));
    assert_eq!(canonical("xx"), "xx");
    for (detected, code) in [
        ("zh-Hans", "zh-hans"),
        ("zh-Hans", "zh-CN"),
        ("zh-Hant", "zh-hant"),
        ("zh-Hant", "zh-TW"),
        ("nb", "no"),
        ("pt", "pt-br"),
        ("en", "en-GB"),
    ] {
        assert!(is_language(detected, &["ru", code]), "{detected} {code}");
    }
    for (detected, code) in
        [("zh-Hans", "zh-TW"), ("zh-Hans", "zh-hk"), ("zh-Hant", "zh-CN"), ("nb", "da"), ("en", "xx"), ("en", "")]
    {
        assert!(!is_language(detected, &["ru", code]), "{detected} {code}");
    }
}

#[test]
fn supported_and_interface_codes_resolve_to_targets() {
    for (_, codes) in LANGUAGES {
        for &code in codes {
            assert_eq!(normalized(code), code);
        }
    }
    let interface_languages = [
        "en", "ar", "be", "ca", "hr", "cs", "nl", "fi", "fr", "de", "he", "hu", "id", "it", "kk", "ko", "ms", "nb",
        "fa", "pl", "pt-br", "ru", "sr", "sk", "es", "sv", "tr", "uk", "uz",
    ];
    for language in interface_languages {
        assert!(is_target(normalized(language)), "{language}");
    }
    assert_eq!(known_language("pt-br").map(|place| LANGUAGES[place].1), Some(&["pt"][..]));
    assert_eq!(known_language("nb").map(|place| LANGUAGES[place].1), Some(&["no"][..]));
    assert_eq!(known_language("zh-TW").map(|place| LANGUAGES[place].1), Some(&["zh-TW"][..]));
    assert_eq!(known_language("fil").map(|place| LANGUAGES[place].0), Some("Tagalog (Filipino)"));
}

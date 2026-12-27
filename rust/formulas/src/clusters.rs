use telegram_characters::combining_class;

fn composing_letters(mark: char) -> &'static str {
    match mark {
        '\u{300}' | '\u{340}' => "AEINOUWYaeinouwyЕИеи",
        '\u{301}' | '\u{341}' => "ACEGIKLMNOPRSUWYZacegiklmnoprsuwyzГКгк",
        '\u{302}' => "ACEGHIJOSUWYZaceghijosuwyz",
        '\u{303}' => "AEINOUVYaeinouvy",
        '\u{304}' => "AEGIOUYaegiouyИУиу",
        '\u{306}' => "AEGIOUaegiouАЕЖУаежу",
        '\u{307}' => "ABCDEFGHIMNOPRSTWXYZabcdefghmnoprstwxyz",
        '\u{308}' | '\u{344}' => "AEHIOUWXYaehiotuwxyАЕЖЗИОУЧЫЭаежзиоучыэ",
        '\u{309}' => "AEIOUYaeiouy",
        '\u{30A}' => "AUauwy",
        '\u{30B}' => "OUouУу",
        '\u{30C}' => "ACDEGHIKLNORSTUZacdeghijklnorstuz",
        '\u{30F}' | '\u{311}' => "AEIORUaeioru",
        '\u{31B}' => "OUou",
        '\u{323}' => "ABDEHIKLMNORSTUVWYZabdehiklmnorstuvwyz",
        '\u{324}' => "Uu",
        '\u{325}' => "Aa",
        '\u{326}' => "STst",
        '\u{327}' => "CDEGHKLNRSTcdeghklnrst",
        '\u{328}' => "AEIOUaeiou",
        '\u{32D}' => "DELNTUdelntu",
        '\u{32E}' => "Hh",
        '\u{330}' => "EIUeiu",
        '\u{331}' => "BDKLNRTZbdhklnrtz",
        _ => "",
    }
}

fn composes(letter: char, marks: &str) -> bool {
    let mut seen = [false; 256];
    for mark in marks.chars() {
        let class = combining_class(mark);
        if class == 0 {
            return false;
        }
        if !std::mem::replace(&mut seen[usize::from(class)], true) && composing_letters(mark).contains(letter) {
            return true;
        }
    }
    false
}

pub(crate) fn sorts_within(cluster: &str, first: char, last: char) -> bool {
    let mut characters = cluster.chars();
    let letter = match characters.next() {
        Some('\u{212A}') => 'K',
        Some(letter) => letter,
        None => return false,
    };
    let marks = characters.as_str();
    first <= letter && letter <= last && (marks.is_empty() || (letter != last && !composes(letter, marks)))
}

use std::collections::HashMap;
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Form {
    Zero,
    One,
    Two,
    Few,
    Many,
    Other,
}

#[derive(Clone, Copy)]
enum Rule {
    One,
    OneAndMillions,
    ZeroOrOne,
    Filipino,
    OneTwo,
    ZeroOne,
    EastSlavic,
    SouthSlavic,
    Czech,
    Icelandic,
    Romanian,
    Portuguese,
    EuropeanPortuguese,
    Arabic,
    Breton,
    French,
    Irish,
    Gaelic,
    Latvian,
    Lithuanian,
    Maltese,
    Manx,
    Cornish,
    Polish,
    Samogitian,
    Slovenian,
    Tachelhit,
    Tamazight,
    Welsh,
}

pub fn language_hash(code: &str) -> u32 {
    code.bytes().take_while(|&b| b != 0).fold(0u32, |hash, b| (hash << 8).wrapping_add_signed(i32::from(b as i8)))
}

static RULES: LazyLock<HashMap<u32, Rule>> = LazyLock::new(|| {
    use Rule::*;
    [
        ("af an asa ast az bal bem bez bg brx ce cgg chr ckb da de dv ee el en eo et eu fi fo fur fy gsw ha haw hu ia ie io jgo jmc ka kaj kcg kk kkj kl ks ksb ku ky lb lg lij mas mgo ml mn mr nah nb nd ne nl nn nnh no nr ny nyn om or os pap ps rm rof rwk saq sc sd sdh seh sn so sq ss ssy st sv sw syr ta te teo tig tk tn tr ts ug ur uz ve vo vun wae xh xog yi", One),
        ("ca es gl it lld scn vec", OneAndMillions),
        ("ak am as bh bho bn csw doi fa ff gu guw hi hy kab kn kok ln mg nso pa pcm si tg ti wa zu", ZeroOrOne),
        ("ceb fil tl", Filipino),
        ("he iu naq sat se sma smi smj smn sms", OneTwo),
        ("ksh lag", ZeroOne),
        ("be ru uk", EastSlavic),
        ("bs hr sh sr", SouthSlavic),
        ("cs sk", Czech),
        ("is mk", Icelandic),
        ("mo ro", Romanian),
        ("pt", Portuguese),
        ("pt-pt", EuropeanPortuguese),
        ("ar", Arabic),
        ("br", Breton),
        ("fr", French),
        ("ga", Irish),
        ("gd", Gaelic),
        ("lv prg", Latvian),
        ("lt", Lithuanian),
        ("mt", Maltese),
        ("gv", Manx),
        ("kw", Cornish),
        ("pl", Polish),
        ("sgs", Samogitian),
        ("dsb hsb sl", Slovenian),
        ("shi", Tachelhit),
        ("tzm", Tamazight),
        ("cy", Welsh),
    ]
    .into_iter()
    .flat_map(|(codes, rule)| codes.split_ascii_whitespace().map(move |code| (language_hash(code), rule)))
    .collect()
});

pub fn plural_form(language: u32, n: i32) -> Form {
    use Form::*;
    use Rule as R;
    let Some(&rule) = RULES.get(&language) else { return Other };
    let ten = n % 10;
    let hundred = n % 100;
    let millions = n != 0 && n % 1_000_000 == 0;
    match rule {
        R::OneAndMillions | R::Portuguese | R::EuropeanPortuguese | R::French | R::Breton if millions => Many,
        R::One | R::OneAndMillions => match n {
            1 => One,
            _ => Other,
        },
        R::ZeroOrOne | R::French => match n {
            0 | 1 => One,
            _ => Other,
        },
        R::Portuguese | R::EuropeanPortuguese => match n {
            -1 | 1 => One,
            0 if matches!(rule, R::Portuguese) => One,
            _ => Other,
        },
        R::OneTwo => match n {
            1 => One,
            2 => Two,
            _ => Other,
        },
        R::ZeroOne => match n {
            0 => Zero,
            1 => One,
            _ => Other,
        },
        R::Czech => match n {
            1 => One,
            2..=4 => Few,
            _ => Other,
        },
        R::Icelandic | R::Latvian => match ten {
            _ if matches!(rule, R::Latvian) && n >= 0 && (ten == 0 || (11..=19).contains(&hundred)) => Zero,
            1 if hundred != 11 => One,
            _ => Other,
        },
        R::Filipino => match ten {
            4 | 6 | 9 => Other,
            _ => One,
        },
        R::Manx => match ten {
            1 => One,
            2 => Two,
            _ if hundred % 20 == 0 => Few,
            _ => Other,
        },
        R::Tamazight => match n {
            0 | 1 | 11..=99 => One,
            _ => Other,
        },
        R::Tachelhit => match n {
            0 | 1 => One,
            2..=10 => Few,
            _ => Other,
        },
        R::Slovenian => match hundred {
            1 => One,
            2 => Two,
            3 | 4 => Few,
            _ => Other,
        },
        R::Samogitian if n == 2 => Two,
        R::Samogitian | R::Lithuanian => match ten {
            _ if (11..=19).contains(&hundred) => Other,
            1 => One,
            2..=9 => Few,
            _ => Other,
        },
        R::Irish => match n {
            1 => One,
            2 => Two,
            3..=6 => Few,
            7..=10 => Many,
            _ => Other,
        },
        R::Romanian => match n {
            1 => One,
            0 => Few,
            _ if (1..=19).contains(&hundred) => Few,
            _ => Other,
        },
        R::EastSlavic | R::SouthSlavic | R::Polish => match ten {
            1 if n == 1 || (!matches!(rule, R::Polish) && hundred != 11) => One,
            2..=4 if !(12..=14).contains(&hundred) => Few,
            0.. if !matches!(rule, R::SouthSlavic) => Many,
            _ => Other,
        },
        R::Gaelic => match n {
            1 | 11 => One,
            2 | 12 => Two,
            3..=10 | 13..=19 => Few,
            _ => Other,
        },
        R::Welsh => match n {
            0 => Zero,
            1 => One,
            2 => Two,
            3 => Few,
            6 => Many,
            _ => Other,
        },
        R::Maltese | R::Arabic => match n {
            0 if matches!(rule, R::Arabic) => Zero,
            0 => Few,
            1 => One,
            2 => Two,
            _ => match hundred {
                3..=10 => Few,
                11..=19 => Many,
                20..=99 if matches!(rule, R::Arabic) => Many,
                _ => Other,
            },
        },
        R::Cornish => match n {
            0 => Zero,
            1 => One,
            _ if n % 1_000_000 == 100_000 => Two,
            _ if n % 1_000 == 0 && matches!(n % 100_000, 1_000..=20_000 | 40_000 | 60_000 | 80_000) => Two,
            _ => match hundred % 20 {
                1 => Many,
                2 => Two,
                3 => Few,
                _ => Other,
            },
        },
        R::Breton => match ten {
            _ if matches!(hundred, 10..=19 | 70..=79 | 90..=99) => Other,
            1 => One,
            2 => Two,
            3 | 4 | 9 => Few,
            _ => Other,
        },
    }
}

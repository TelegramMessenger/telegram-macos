#![forbid(unsafe_code)]

use xkb_rules::{Error, Registry};

fn rules(body: &str) -> String {
    format!(
        "<xkbConfigRegistry><layoutList><layout>{body}</layout></layoutList></xkbConfigRegistry>"
    )
}

fn parse(body: &str) -> Registry {
    Registry::parse(rules(body).as_bytes()).unwrap()
}

const US: &str =
    "<configItem><name>us</name><languageList><iso639Id>eng</iso639Id></languageList></configItem>";

#[test]
fn empty_filtered_and_missing_variants_inherit() {
    let r = parse(&format!(
        "{US}<variantList>
        <variant><configItem><name>empty</name><languageList/></configItem></variant>
        <variant><configItem><name>none</name></configItem></variant>
        <variant><configItem><name>skip</name><languageList>
        <iso639Id>und</iso639Id><iso639Id>mul</iso639Id><iso639Id>zxx</iso639Id>
        <iso639Id>mis</iso639Id><iso639Id>ENg</iso639Id><iso639Id>en</iso639Id>
        <iso639Id>abcx</iso639Id><iso639Id>e1g</iso639Id><iso639Id/>
        </languageList></configItem></variant></variantList>"
    ));
    assert_eq!(r.entries().len(), 1);
    for id in ["us", "us+empty", "us+none", "us+skip", "us+unknown"] {
        assert_eq!(r.languages(id), ["en"]);
    }
    assert!(r.languages("us+\u{301}x").is_empty());
    assert!(r.languages("us+\u{301}+x").is_empty());
}

#[test]
fn groups_keep_positions_and_deduplicate_only_on_resolution() {
    let r = parse(&format!(
        "{US}<variantList><variant><configItem><name>ru</name>
        <languageList><iso639Id>rus</iso639Id></languageList></configItem></variant></variantList>
        </layout><layout><configItem><name>ca</name><languageList>
        <iso639Id>und</iso639Id><iso639Id> fra </iso639Id><iso639Id>eng</iso639Id>
        <iso639Id>fra</iso639Id><iso639Id>zzz</iso639Id></languageList></configItem>"
    ));
    assert_eq!(r.languages("ca"), ["fr", "en", "fr", "zzz"]);
    assert_eq!(
        r.resolve("us,us,ca", ",ru,", 1),
        (vec!["en", "ru", "fr", "zzz"], Some("ru"))
    );
    for i in [-1, 0, 1, 4, isize::MAX] {
        assert_eq!(
            r.resolve("unknown,,ca,us", "", i),
            (vec!["fr", "en", "zzz"], None)
        );
    }
    assert_eq!(r.resolve("unknown,,ca,us", "", 2).1, Some("fr"));
}

#[test]
fn markup_and_entities() {
    let r = parse(
        "<configItem popularity='a > b' label=\"&quot;\"><shortDescription />
        <name> a&amp;&lt;&gt;&quot;&apos;&#98;&#x63; </name>
        <languageList><!-- > <iso639Id>spa</iso639Id> --><iso639Id>e<!-- -->n&#103;</iso639Id>
        <iso639Id>ignored<!-- -->fra</iso639Id>
        <iso639Id><![CDATA[rus]]></iso639Id></languageList></configItem>",
    );
    assert_eq!(r.entries()["a&amp;&lt;&gt;&quot;&apos;&#98;&#x63;"], ["fr"]);
}

#[test]
fn only_matching_paths_write_entries() {
    let r = parse(&format!(
        "<other>{US}</other><configItem><wrapper><name>bad</name></wrapper></configItem>
        {US}<configItem><name>us</name></configItem></layout><layout>
        <variantList><variant>{US}</variant></variantList>"
    ));
    assert_eq!(r.entries().len(), 1);
    assert!(r.entries()["us"].is_empty());
}

#[test]
fn rejects_partial_unrelated_and_damaged_input() {
    let xml = rules(US);
    for n in 0..xml.len() {
        assert!(Registry::parse(&xml.as_bytes()[..n]).is_err(), "{n}");
    }
    assert_eq!(
        Registry::parse(b"<rules/>").unwrap_err(),
        Error::EmptyRegistry
    );
    for bad in [
        "<",
        "<>",
        "</>",
        "< tag>",
        "</variant>",
        "<tag",
        "<!--",
        "<tag / >",
        "<a></b>",
    ] {
        assert_eq!(
            Registry::parse(format!("{xml}{bad}").as_bytes()).unwrap_err(),
            Error::InvalidXml,
            "{bad}"
        );
    }
    for accepted in [
        "<!-- -- bad -->",
        "<tag a='x/>",
        "<tag a='b' a='c'/>",
        "<tag x/>",
        "<tag a='&bad;'/>",
        "<tag/x></tag ignored>",
        "<tag\x01x></tag>",
        "&bad;",
        "&#0;",
        "\0",
        "<?pi>",
        "<another/>",
        "junk",
    ] {
        assert_eq!(
            Registry::parse(format!("{xml}{accepted}").as_bytes())
                .unwrap()
                .entries()["us"],
            ["en"],
            "{accepted}"
        );
    }
}

#[test]
fn damaged_files_match_swift() {
    let cases: &[(&str, &[u8], &[u8], Option<&str>)] = &[
        ("", b"u\xffs", b"", Some("u�s")),
        ("<!DOCTYPE other [<!ENTITY x 'y'>]>", b"us", b"", Some("us")),
        (
            "<?xml version='1.0' encoding='UTF-16'?>",
            b"us",
            b"",
            Some("us"),
        ),
        ("", b"u&bad; & s", b"A & B", Some("u&bad; & s")),
        ("", b"us", b"broken \xff & &#0; ]]> \0", Some("us")),
        ("", b"us", b"<bad>", None),
        ("", b"us", b"<!-- unfinished", None),
        ("", "\u{200b}".as_bytes(), b"", None),
    ];
    for &(prefix, name, description, expected) in cases {
        let input = [
            prefix.as_bytes(),
            b"<xkbConfigRegistry><layoutList><layout><configItem><name>",
            name,
            b"</name><description>",
            description,
            b"</description><languageList><iso639Id>eng</iso639Id></languageList>",
            b"</configItem></layout></layoutList></xkbConfigRegistry>",
        ]
        .concat();
        let result = Registry::parse(&input);
        if let Some(id) = expected {
            let registry = result.unwrap();
            assert_eq!(registry.entries().len(), 1);
            assert_eq!(registry.entries()[id], ["en"]);
        } else {
            assert!(result.is_err(), "{input:?}");
        }
    }
}

#[test]
fn deep_ignored_elements_use_no_recursion() {
    let body = format!("{US}{}{}", "<x>".repeat(10000), "</x>".repeat(10000));
    assert_eq!(parse(&body).languages("us"), ["en"]);
}

#[test]
fn each_group_gets_only_its_own_layout_and_variant() {
    let r = parse(US);
    assert_eq!(r.resolve("us,,us,us", "missing,,,", 2), (vec!["en"], Some("en")));
    assert_eq!(r.resolve("us,,us", "missing,,", 1), (vec!["en"], None));
    assert_eq!(r.resolve("us,us", ",\u{301}", 1), (vec!["en"], None));
}

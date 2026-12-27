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
        <iso639Id><![CDATA[rus]]></iso639Id></languageList></configItem>",
    );
    assert_eq!(r.languages("a&<>\"'bc"), ["en", "ru"]);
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
    let mut bytes = xml.into_bytes();
    bytes.push(0xff);
    assert_eq!(Registry::parse(&bytes).unwrap_err(), Error::InvalidUtf8);
    for bad in [
        "<",
        "<>",
        "</variant>",
        "<tag",
        "<!--",
        "<!-- -- bad -->",
        "<tag / >",
        "<a></b>",
        "<tag a='x/>",
        "<tag a='b' a='c'/>",
        "<tag x/>",
        "<tag a='&bad;'/>",
        "&bad;",
        "&#0;",
        "\0",
        "<?pi>",
    ] {
        assert_eq!(
            Registry::parse(rules(&format!("{US}{bad}")).as_bytes()).unwrap_err(),
            Error::InvalidXml,
            "{bad}"
        );
    }
    for tail in ["<", "<another/>", "junk", "<!--", "</layout>"] {
        assert!(Registry::parse((rules(US) + tail).as_bytes()).is_err());
    }
}

#[test]
fn deep_ignored_elements_use_no_recursion() {
    let body = format!("{US}{}{}", "<x>".repeat(10000), "</x>".repeat(10000));
    assert_eq!(parse(&body).languages("us"), ["en"]);
}

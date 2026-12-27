#![forbid(unsafe_code)]

use std::fs;
use xkb_rules::Registry;

const ANSWERS: &str = include_str!("evdev.txt");

fn rows() -> impl Iterator<Item = [&'static str; 4]> {
    ANSWERS.lines().map(|line| {
        line.split_whitespace()
            .collect::<Vec<_>>()
            .try_into()
            .unwrap()
    })
}

fn check(registry: Registry) {
    assert_eq!(registry.entries().len(), 290);
    assert_eq!(rows().count(), 601);
    for [id, _, raw, resolved] in rows() {
        let expected = |s: &'static str| {
            if s == "[]" {
                Vec::new()
            } else {
                s.split(',').collect()
            }
        };
        if raw == "-" {
            assert!(!registry.entries().contains_key(id), "{id}");
        } else {
            assert_eq!(registry.entries()[id], expected(raw), "{id}");
        }
        let (layout, variant) = id.split_once('+').unwrap_or((id, ""));
        let codes = expected(resolved);
        assert_eq!(
            registry.resolve(layout, variant, 0),
            (codes.clone(), codes.first().copied()),
            "{id}"
        );
    }
}

#[test]
fn all_swift_layouts_and_variants() {
    let mut xml = String::from("<xkbConfigRegistry><layoutList>");
    for (index, [id, source, _, _]) in rows().enumerate() {
        let variant = id.split_once('+');
        let name = if let Some((_, name)) = variant {
            xml.push_str("<variant>");
            name
        } else {
            if index != 0 {
                xml.push_str("</variantList></layout>");
            }
            xml.push_str("<layout>");
            id
        };
        xml.push_str(&format!("<configItem><name>{name}</name><languageList>"));
        if source != "-" {
            for code in source.split(',') {
                xml.push_str(&format!("<iso639Id>{code}</iso639Id>"));
            }
        }
        xml.push_str("</languageList></configItem>");
        xml.push_str(if variant.is_some() {
            "</variant>"
        } else {
            "<variantList>"
        });
    }
    xml.push_str("</variantList></layout></layoutList></xkbConfigRegistry>");
    check(Registry::parse(xml.as_bytes()).unwrap());
}

#[test]
fn system_evdev() {
    let path = "/usr/share/X11/xkb/rules/evdev.xml";
    let bytes = match fs::read(path) {
        Ok(data) => data,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return,
        Err(e) => panic!("{e}"),
    };
    let registry = Registry::parse(&bytes).unwrap();
    let (codes, current) = registry.resolve("us,de,ru", "intl,,phonetic", 2);
    assert_eq!(current, Some("ru"));
    assert!(codes.starts_with(&["en", "de", "ru"]));
    let fingerprint = bytes.iter().fold(0u64, |hash, &b| {
        hash.wrapping_mul(31).wrapping_add(u64::from(b))
    });
    if fingerprint == 0x16abb5be7800831e {
        check(registry);
    }
}

#[test]
fn swift_random_lists_and_every_truncation() {
    for line in include_str!("samples.txt").lines() {
        let (input, expected) = line.split_once(' ').unwrap();
        let codes: String = input
            .split(',')
            .map(|c| format!("<iso639Id>{c}</iso639Id>"))
            .collect();
        let xml = format!(
            "<xkbConfigRegistry><layoutList><layout><configItem><name>x</name><languageList>{codes}</languageList></configItem></layout></layoutList></xkbConfigRegistry>"
        );
        let bytes = xml.as_bytes();
        let registry = Registry::parse(bytes).unwrap();
        assert_eq!(registry.languages("x").join(","), expected, "{input}");
        for end in 0..bytes.len() {
            assert!(Registry::parse(&bytes[..end]).is_err(), "{input} at {end}");
        }
    }
}

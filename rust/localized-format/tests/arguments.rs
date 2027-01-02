#![forbid(unsafe_code)]

use std::collections::BTreeMap;
use std::ops::Range;
use telegram_localized_format::format;

fn quoted(line: &str) -> (String, &str) {
    let mut letters = line.chars();
    let mut value = String::new();
    while let Some(letter) = letters.next().filter(|letter| *letter != '"') {
        value.push(match letter {
            '\\' => match letters.next().unwrap() {
                'n' => '\n',
                'U' | 't' => panic!("an unknown escape in {line}"),
                other => other,
            },
            other => other,
        });
    }
    (value, letters.as_str())
}

fn english_catalog() -> BTreeMap<String, String> {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../Telegram-Mac/en.lproj/Localizable.strings");
    let bytes = std::fs::read(path).unwrap();
    let units: Vec<_> = bytes.chunks_exact(2).map(|pair| u16::from_le_bytes([pair[0], pair[1]])).collect();
    let text = String::from_utf16(&units).unwrap();
    let entries = text.lines().filter_map(|line| line.trim_start_matches('\u{feff}').strip_prefix('"'));
    let entry = |line| {
        let (key, rest) = quoted(line);
        (key, quoted(rest.split_once('"').unwrap().1).0)
    };
    entries.map(entry).collect()
}

fn catalog_formats() -> Vec<String> {
    let mut formats: Vec<_> = english_catalog().into_values().filter(|value| value.contains('%')).collect();
    formats.sort();
    formats
}

fn after_position(letters: &[char], start: usize) -> [usize; 2] {
    let is_digit = |letter: &&char| matches!(letter, '0'..='9' | '\u{660}'..='\u{669}');
    let end = start + letters[start..].iter().take_while(is_digit).count();
    if end > start && letters.get(end) == Some(&'$') { [end + 1, start] } else { [start, start] }
}

fn placeholder_end(letters: &[char], start: usize) -> Option<usize> {
    let closed = |at: usize| matches!(letters.get(at), Some('@' | 'd' | 'f')).then_some(at + 1);
    let compound = |at: usize| {
        let joined = matches!(letters.get(at..at + 2), Some(['0'..='9', '%']));
        joined.then(|| after_position(letters, at + 2).into_iter().find_map(closed)).flatten()
    };
    let places = after_position(letters, start + 1);
    places.into_iter().find_map(compound).or_else(|| places.into_iter().find_map(closed))
}

fn placeholders(letters: &[char]) -> Vec<(Range<usize>, i64)> {
    let mut found = Vec::new();
    let mut at = 0;
    while at < letters.len() {
        let end = if letters[at] == '%' { placeholder_end(letters, at) } else { None };
        if let Some(end) = end {
            let number = letters.get(at + 1..end - 2).map(|digits| digits.iter().collect::<String>());
            let number = number.and_then(|digits| digits.parse().ok());
            found.push((at..end, number.unwrap_or(found.len() as i64)));
            at = end;
        } else {
            at += 1;
        }
    }
    found
}

fn reference(format: &str, arguments: &[&str]) -> String {
    let mut letters: Vec<_> = format.chars().collect();
    let found = placeholders(&letters);
    let mut positions: Vec<_> = found.iter().map(|part| part.1).collect();
    positions.sort();
    let mut distinct = positions.clone();
    distinct.dedup();
    let count = arguments.len();
    let is_numbered =
        |(range, position): &(Range<usize>, i64)| range.len() > 3 && (1..=count as i64).contains(position);
    let mut arguments: Vec<_> = if found.iter().all(is_numbered) {
        positions.iter().map(|position| arguments[*position as usize - 1]).collect()
    } else if (distinct.len()..positions.len()).contains(&count) {
        let after = |position: &i64| distinct.iter().filter(|other| *other >= position).count();
        positions.iter().map(|position| arguments[count - after(position)]).collect()
    } else {
        arguments.to_vec()
    };
    while !arguments.is_empty() && arguments.len() != found.len() {
        arguments.remove(0);
    }
    let mut order: Vec<_> = (0..found.len()).collect();
    order.sort_by_key(|place| found[*place].1);
    let mut values = vec![""; found.len()];
    for (place, argument) in order.into_iter().zip(arguments) {
        values[place] = argument;
    }
    for ((range, _), value) in found.into_iter().zip(values).rev() {
        letters.splice(range, value.chars());
    }
    letters.into_iter().collect()
}

fn check(source: &str, arguments: &[&str], wanted: &str) -> bool {
    let result = format(source, arguments);
    let expected = reference(source, arguments);
    assert_eq!(result.text, expected, "{source} {arguments:?}");
    let range = result.range_of(arguments, wanted);
    if let Some(range) = &range {
        let units: Vec<_> = expected.encode_utf16().skip(range.start).take(range.len()).collect();
        assert_eq!(String::from_utf16(&units).unwrap(), wanted, "{source} {arguments:?}");
    }
    range.is_some()
}

fn check_first(source: &str, arguments: &[&str]) {
    let found = check(source, arguments, "Zoë");
    let expected = reference(source, arguments);
    let range = expected.find("Zoë").map(|at| {
        let start = expected[..at].encode_utf16().count();
        start..start + 3
    });
    assert_eq!(found, range.is_some(), "{source} {arguments:?}");
    assert_eq!(format(source, arguments).range_of(arguments, "Zoë"), range, "{source} {arguments:?}");
}

#[test]
fn positions_of_numbered_and_compound_formats() {
    for source in [
        "%10$d %% %01$@ %10$f",
        "%000000001$@ %0$d %100$@",
        "🪄 %10$@\u{301} %%@ %",
        "%10$@ %3$0%2$d",
        "%10$@ %1%d",
        "%10$@ %٣$@",
        "%10$@ %1$%2$d",
        "%10$@ %💡 %@",
        "%123456789012345678901234567890$@ %10$@ %1$f",
        "%10$@ %2$@ %3",
        "%10$@ %2$",
    ] {
        check_first(source, &["A", "👋", "Zoë"]);
    }
}

#[test]
fn reordered_arguments_keep_ties_and_the_first_inserted_match() {
    for source in [
        "%3$@ %1$@ %2$@",
        "%2$@ %1$@ %1$@",
        "%9$d %@ %0$f",
        "%3$@ %@ %2$@ %@",
        "%@% %Z %2$@ %1$@%",
        "%%@ %%2$d%",
        "%0%2$@ %3$@",
        "%2$%1$@%d",
        "%٢$@%@",
        "%4$2%1$@ %2$d",
        "%1$@ %100$@ %f",
        "35% done",
        "100% 中文",
        "📬 100%",
        "%8$@%7$@%6$@%5$@%4$@%3$@%2$@%1$@",
        "%2$@ %1$@ %@ %@ %@ %@ %@ %@ %@",
    ] {
        for count in 0..=10 {
            let arguments: Vec<_> =
                (0..count).map(|i| if i % 3 == 0 { "Zoë".to_owned() } else { format!("👋{i}") }).collect();
            check_first(source, &arguments.iter().map(String::as_str).collect::<Vec<_>>());
        }
    }
}

#[test]
fn ordered_and_fallback_formats_keep_bytes_and_ranges() {
    let mut many = vec!["👋"; 8];
    many.push("Zoë");
    for source in [
        "%1$@%",
        "%0$@",
        "%02$d",
        "%4$f",
        "%%@",
        "%1$@%d",
        "%2$@\u{301}",
        "100% of %@",
        "%@ %%",
        "%1$0%2$d",
        "👋🏼 %d",
        "%@",
        "%0%d",
        "%d%",
        "%3$@ %@",
        "%@\u{301}%@",
        "%1$@ %1$@",
        "%2$@ %1$@",
        &"%@".repeat(8),
        &"%@".repeat(9),
    ] {
        for arguments in [&[][..], &["Zoë"], &["A", "Zoë"], &many] {
            check_first(source, arguments);
        }
    }
}

#[test]
fn a_replacement_beside_marks_keeps_bytes_and_offsets() {
    for source in [
        "%@\u{301} after",
        "👨🏾‍💻 %@\u{fe0f}",
        "\u{600}%@!",
        "🇨🇦\r\n%2$@\u{301} %1$@\u{301}",
        "Café %@\u{200D}🛠️ %@",
        "A\u{301}%@%@\u{301}",
        "👋 %2$@ %1$@ 👋",
        "%@\u{0} %@",
    ] {
        let arguments = ["Zoë", "👨🏽‍🎤"];
        let count = if source.matches('%').count() == 1 { 1 } else { 2 };
        check_first(source, &arguments[..count]);
    }
}

#[test]
fn a_repeated_placeholder_uses_the_same_argument() {
    for (source, expected) in [
        ("%1$@ joined. %1$@ created %2$@.", "Zoë joined. Zoë created Team."),
        ("%2$@: %1$@, %1$@", "Team: Zoë, Zoë"),
        ("%1$@ %1$@ %10$@", "Zoë Zoë Team"),
        (&("%1$@".repeat(8) + "%2$@"), &("Zoë".repeat(8) + "Team")),
    ] {
        check_first(source, &["Zoë", "Team"]);
        assert_eq!(format(source, &["Zoë", "Team"]).text, expected);
    }
    assert_eq!(format("%1$@ %1$@ %2$@", &["Zoë"]).text, "  ");
    assert_eq!(format("%1$@ %1$@", &["Bob", "Zoë"]).text, "Bob Bob");
    assert_eq!(format("%1$@ %1$@ %1$@", &["Bob", "Zoë"]).text, "Bob Bob Bob");

    let catalog = english_catalog();
    for key in ["UserTag.Info.AdminTagDesc", "UserTag.Info.OwnerTagDesc"] {
        let text = format(&catalog[key], &["Zoë", "Team"]).text;
        assert_eq!(text.matches("Zoë").count(), 2, "{key}");
        assert_eq!(text.matches("Team").count(), 1, "{key}");
    }
    let author = format(&catalog["TranslateModal.StyleByAuthor"], &["zoe"]).text;
    assert!(author.contains("[@zoe](https://t.me/zoe)"));
    let author = format(&catalog["AiStylePreview.AddByAuthor"], &["@zoe"]).text;
    assert!(author.contains("[@zoe](@zoe)"));
}

#[test]
fn arguments_match_the_reference_in_the_english_catalog() {
    let mut formats: Vec<String> = [
        "",
        "plain",
        "%@",
        "%d",
        "%f",
        "%@ %@",
        "%1$@ %2$@",
        "%2$@ %1$@",
        "%2$@ and %1$@ and %3$@",
        "%1$@ %1$@",
        "%@ then %1$@",
        "%1$@ %@ %@",
        "%%",
        "100%% of %@",
        "%3$@%1$@%2$@",
        "👩🏽‍💻 %@ café %2$@ مرحبا %1$@",
        "%1$d%2$@",
        "%d%%",
        "%10$@ %2$@",
        "%@%@%@%@",
    ]
    .map(str::to_owned)
    .to_vec();
    formats.extend(catalog_formats());
    let sets: [&[&str]; 9] = [
        &[],
        &["A"],
        &["A", "B"],
        &["A", "B", "C"],
        &["A", "B", "C", "D"],
        &["1"],
        &["1", "B"],
        &["👩🏽‍💻", "café", "مرحبا"],
        &["3.5", "7"],
    ];
    for source in &formats {
        for arguments in sets {
            check(source, arguments, "");
        }
    }
    assert!(formats.len() * sets.len() > 1000);
}

#[test]
fn a_recorded_range_points_at_the_inserted_value_in_the_english_catalog() {
    let mut formats: Vec<String> = [
        "%@ created the group «%@»",
        "%2$@ joined %1$@",
        "%1$@ and %1$@",
        "%@ took a screenshot",
        "no arguments",
        "%d of %@",
    ]
    .map(str::to_owned)
    .to_vec();
    formats.extend(catalog_formats());
    let sets: [(&[&str], &str); 5] = [
        (&["Alice"], "Alice"),
        (&["Alice", "Alice’s party"], "Alice"),
        (&["Bob", "Carol", "Dave"], "Bob"),
        (&["3", "👩🏽‍💻 café"], "👩🏽‍💻 café"),
        (&[], "Alice"),
    ];
    let found = formats.iter().flat_map(|source| sets.map(|(arguments, wanted)| check(source, arguments, wanted)));
    assert!(found.filter(|found| *found).count() > 500);
    assert!(formats.len() * sets.len() > 1000);
}

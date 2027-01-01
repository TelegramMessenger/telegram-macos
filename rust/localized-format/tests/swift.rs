use telegram_localized_format::{Formatted, Inserted, format};

fn plain(hex: &str) -> String {
    let bytes = (0..hex.len() / 2).map(|i| u8::from_str_radix(&hex[2 * i..2 * i + 2], 16).unwrap()).collect();
    String::from_utf8(bytes).unwrap()
}

#[test]
fn recorded_swift_answers() {
    for line in include_str!("swift.txt").lines() {
        let fields: Vec<&str> = line.split('\t').collect();
        let values: Vec<String> =
            fields[1].split(',').filter(|field| !field.is_empty()).map(|field| plain(&field[1..])).collect();
        let arguments: Vec<&str> = values.iter().map(String::as_str).collect();
        let wanted = plain(fields[2]);
        let result = format(&plain(fields[0]), &arguments);
        let range = result
            .range_of(&arguments, &wanted)
            .map_or("-".to_owned(), |range| format!("{}+{}", range.start, range.len()));
        assert_eq!((result.text, range.as_str()), (plain(fields[3]), fields[4]), "{line}");
    }
}

#[test]
fn places_count_in_utf16_and_follow_the_numbers() {
    let result = format("👋 %2$@, %1$@", &["Ann", "Zoë"]);
    assert_eq!(result.text, "👋 Zoë, Ann");
    let inserted = vec![Inserted { argument: Some(1), utf16: 3..6 }, Inserted { argument: Some(0), utf16: 8..11 }];
    assert_eq!(result.inserted, inserted);
}

#[test]
fn the_wanted_value_is_found_however_its_letters_are_written() {
    let arguments = ["Ann", "\u{e9}"];
    let result = format("%@ %@", &arguments);
    assert_eq!(result.range_of(&arguments, "e\u{301}"), Some(4..5));
    assert_eq!(result.range_of(&arguments, "e"), None);
    assert_eq!(result.range_of(&arguments, ""), None);
}

#[test]
fn a_repeated_number_takes_one_argument() {
    assert_eq!(format("%1$@ %1$@ %2$@", &["Bob", "Zoë"]).text, "Bob Bob Zoë");
    assert_eq!(
        format("%1$@ %1$@", &[]),
        Formatted {
            text: " ".into(),
            inserted: vec![Inserted { argument: None, utf16: 0..0 }, Inserted { argument: None, utf16: 1..1 },]
        }
    );
}

#[test]
fn long_broken_formats_return() {
    for piece in ["%", "%1", "%1$", "%1%", "1", "%1$0%", "%@"] {
        for size in [1 << 20, 2 << 20] {
            let text = piece.repeat(size / piece.len());
            format(&text, &["a"]);
            format(&format!("%{text}"), &[]);
        }
    }
}

#[test]
fn equal_positions_always_share_the_numbered_argument() {
    let source = "%2$@|%1$@|%2$@";
    let check = |args: &[&str], text: &str, expected: [Option<usize>; 3]| {
        let result = format(source, args);
        assert_eq!(result.text, text);
        assert_eq!(result.inserted.iter().map(|part| part.argument).collect::<Vec<_>>(), expected);
    };
    check(&["A", "B", "C", "D"], "B|A|B", [Some(1), Some(0), Some(1)]);
    check(&["A", "B", "C"], "B|A|B", [Some(1), Some(0), Some(1)]);
    check(&["A", "B"], "B|A|B", [Some(1), Some(0), Some(1)]);
    check(&["A"], "||", [None; 3]);
    check(&[], "||", [None; 3]);
}

#[test]
fn omitted_positions_do_not_shift_the_remaining_arguments() {
    let arguments = ["Work 👋", "1"];
    let result = format("%1$@", &arguments);
    assert_eq!(result.text, "Work 👋");
    assert_eq!(result.range_of(&arguments, "Work 👋"), Some(0..7));
    assert_eq!(result.range_of(&arguments, "1"), None);
    let result = format("%1$@+%3$d+%3$d", &["A", "B", "C", "D"]);
    assert_eq!(result.text, "A+C+C");
    assert_eq!(format("%3$f:%1$@", &["A", "B", "C", "D"]).text, "C:A");
    assert_eq!(format("%@", &arguments).text, "1");
}

#[test]
fn an_out_of_range_slot_keeps_the_last_argument_fallback() {
    let source = "😀%42$@!";
    let full = format(source, &["skip", "Zoë👋"]);
    assert_eq!(full.text, "😀Zoë👋!");
    assert_eq!(full.inserted, [Inserted { argument: Some(1), utf16: 2..7 }]);
    let missing = format(source, &[]);
    assert_eq!(missing.text, "😀!");
    assert_eq!(missing.inserted, [Inserted { argument: None, utf16: 2..2 }]);
}

#[test]
fn compound_positions_and_unicode_digits_keep_swifts_order() {
    for (source, expected) in [
        ("%1$0%2$@|%1%3$d|%0%f", "A|C|B"),
        ("%1%@|%0$@", "C|B"),
        ("%٣$@|%１$d|%𝟙$f", "A|B|C"),
        ("%1٣$@|%0$d", "B|C"),
        ("%999999999999999999999$@|%1$d", "B|C"),
        ("%1$0%2$q|%1$@", "%1$0%2$q|A"),
    ] {
        assert_eq!(format(source, &["A", "B", "C"]).text, expected, "{source}");
    }
}

#[test]
fn a_plural_form_without_the_count_keeps_the_shown_values() {
    for (source, arguments, expected) in [
        (
            "بدأ %1$@ للتو سحبًا على نجمة واحدة لمتابعيه.",
            &["Example", "1"][..],
            "بدأ Example للتو سحبًا على نجمة واحدة لمتابعيه.",
        ),
        (
            "الاشتراك في **%1$@** في **%2$@** مقابل **نجمة** شهريًا؟",
            &["Plan", "Shop", "1"],
            "الاشتراك في **Plan** في **Shop** مقابل **نجمة** شهريًا؟",
        ),
        (
            "%1$d gåva släpps med varierande intervall till den högsta budgivaren efter budbelopp.",
            &["1", "3 top bidders"],
            "1 gåva släpps med varierande intervall till den högsta budgivaren efter budbelopp.",
        ),
        ("%1$@ %3$@ хатын жойды [бәрін жасыру](s)", &["Ann", "1", "Bob"], "Ann Bob хатын жойды [бәрін жасыру](s)"),
        ("%1$@/%2$@ issued", &["12,345", "100,000", "12345"], "12,345/100,000 issued"),
        ("%1$@ gives %2$@ Stars", &["Example", "2 500", "2500"], "Example gives 2 500 Stars"),
    ] {
        assert_eq!(format(source, arguments).text, expected);
    }
}

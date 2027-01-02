use telegram_palette_file::{Color, color, read};

fn shade([red, green, blue]: [f64; 3], alpha: f64) -> Option<Color> {
    Some(Color { red, green, blue, alpha })
}

#[test]
fn the_color_grammar() {
    for (text, expected) in [
        ("#3366CC", shade([0.2, 0.4, 0.8], 1.0)),
        ("#3366cc", shade([0.2, 0.4, 0.8], 1.0)),
        ("#3366cc:0.25", shade([0.2, 0.4, 0.8], 0.25)),
        ("#3366cc:1", shade([0.2, 0.4, 0.8], 1.0)),
        ("darker(#3366cc, 0.1)", shade([0.17999999999999994, 0.3600000000000004, 0.7200000000000001], 1.0)),
        ("darker(#3366cc:0.5,0.2)", shade([0.15999999999999995, 0.32000000000000034, 0.6400000000000001], 0.5)),
    ] {
        assert_eq!(color(text), expected, "{text}");
    }
    for invalid in [
        "",
        "#",
        "3366cc",
        "#3366c",
        "#3366ccd",
        "#3366cg",
        "#3366cc:",
        "#3366cc:1.5",
        "#3366cc:-0.1",
        "#3366cc:x",
        "#3366cc;0.5",
        "darker(,#3366cc,0.1)",
        "darker(#3366cc,,0.1)",
        "darker(#3366cc,0.1,)",
        "darker(#3366cc,NaN)",
        "darker(#3366cc,inf)",
        "darker(#3366cc,-1e999)",
        "darker(#3366cc)",
        "darker(#33, 0.1)",
        "darker(#3366cc, x)",
        "lighter(#3366cc, 0.1)",
        "red",
    ] {
        assert_eq!(color(invalid), None, "{invalid}");
    }
}

#[test]
fn mistakes_are_errors_not_silent_defaults() {
    for (text, place) in [
        (r#"{"colors": {}}"#, "name"),
        (r#"{"name": "A", "nmae": "B"}"#, "nmae"),
        (r#"{"name": "A", "isDark": "yes"}"#, "isDark"),
        (r#"{"name": "A", "wallpaper": "somewhere"}"#, "wallpaper"),
        (r##"{"name": "A", "colors": {"text": "#12345"}}"##, "text"),
        (r##"{"name": "A", "colors": {"text": ["#123456"]}}"##, "text"),
        (
            r##"{"name": "A", "colors": {"bubbleBackground_outgoing": ["#123456", "blue"]}}"##,
            "bubbleBackground_outgoing",
        ),
        (r##"{"name": "A", "accentList": [{"accent": "#123456", "message": []}]}"##, "accentList"),
        (r#"{"name": "A",}"#, "json"),
        (r#"{"name": "A" "isDark": true}"#, "json"),
        (r#"{"name": "A", "isDark": 1}"#, "json"),
        (r#"{"name": "A"} x"#, "json"),
        (r#"["name"]"#, "json"),
        (r#"{"name": "A\q"}"#, "json"),
        ("{\"name\": \"A\nB\"}", "json"),
    ] {
        let error = read(text.as_bytes()).expect_err(text);
        assert!(error.starts_with(place), "{text}: {error}");
    }
}

#[test]
fn a_file_that_ends_early_is_refused() {
    let text = r##"{"name": "Short", "accentList": ["#112233", {"accent": "#445566", "messages": ["#778899"]}], "colors": {"text": "#123456"}}"##;
    assert_eq!(read(text.as_bytes()).expect("read").accent_list.len(), 2);
    for length in 0..text.len() {
        assert!(read(&text.as_bytes()[..length]).is_err(), "{length}");
    }
}

#[test]
fn strings_understand_json_escapes() {
    let text = r#"{"name": "Caf\u00e9 \"Noir\" \\ \/ \ud83c\udf19", "copyright": "line\nnext\ttab"}"#;
    let file = read(text.as_bytes()).expect("read");
    assert_eq!(file.name, "Café \"Noir\" \\ / 🌙");
    assert_eq!(file.copyright, "line\nnext\ttab");
    assert!(read(br#"{"name": "\ud83c"}"#).is_err());
    assert!(read(br#"{"name": "\u00e"}"#).is_err());
}

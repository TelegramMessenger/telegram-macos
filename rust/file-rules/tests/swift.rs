mod common;

fn bytes(hex: &str) -> Vec<u8> {
    let pair = |place| u8::from_str_radix(&hex[place..place + 2], 16).expect("hex");
    (0..hex.len()).step_by(2).map(pair).collect()
}

#[test]
fn media_filters_keep_dialog_order_and_refuse_mixed_unknown_types() {
    use telegram_file_rules::media_kinds;

    let types = ["public.movie", "public.image", "public.audio", "public.movie"];
    assert_eq!(media_kinds(&types), Some(vec![0, 1, 2]));
    assert_eq!(media_kinds(&["public.audio", "public.audio"]), Some(vec![2]));
    assert_eq!(media_kinds(&["public.movie", "Public.image"]), None);
    assert_eq!(media_kinds(&[]), None);
}

#[test]
fn answers_of_swift() {
    let recorded = include_str!("recorded.txt");
    assert!(recorded.lines().count() > 90);
    for line in recorded.lines() {
        let (input, answer) = line.split_once(' ').expect("an input and an answer");
        assert_eq!(common::answers(&bytes(input)).expect("framed"), format!("{answer}\n"), "{input}");
    }
}

#[test]
fn long_names_and_extensions() {
    let long = "a.".repeat(1_000_000);
    let marks = "\u{301}".repeat(1_000_000);
    for text in [&long, &marks] {
        for rules in [telegram_file_rules::Rules::Linux, telegram_file_rules::Rules::Windows] {
            telegram_file_rules::suggested_name(rules, text, &["png", text]);
        }
    }
}

#[test]
fn media_kinds_duplicates_and_misses() {
    assert_eq!(telegram_file_rules::media_kinds(&[]), None);
    assert_eq!(telegram_file_rules::media_kinds(&["public.image", "public.image"]), Some(vec![0]));
    assert_eq!(
        telegram_file_rules::media_kinds(&["public.audio", "public.image", "public.movie"]),
        Some(vec![0, 1, 2])
    );
    assert_eq!(telegram_file_rules::media_kinds(&["public.image", "public.png"]), None);
}

#[test]
fn usable_spillover_beyond_small_limit() {
    let exts = [
        "e00", "e01", "e02", "e03", "e04", "e05", "e06", "e07", "e08", "e09", "e10", "e11", "e12", "e13", "e14", "e15",
        "e16", "E00", "E16", "e17",
    ];
    let kept = telegram_file_rules::usable(telegram_file_rules::Rules::Windows, &exts);
    assert_eq!(kept.len(), 18);
    assert_eq!(kept[16], "e16");
    assert_eq!(kept[17], "e17");
}

#[test]
fn edge_cases_for_fast_paths() {
    use telegram_file_rules::{Rules, filter, suggested_name, usable};
    assert_eq!(suggested_name(Rules::Windows, "\r\n", &["png"]), Some("_.png".into()));
    assert_eq!(suggested_name(Rules::Windows, "CON.txt", &["png"]), Some("_CON.txt.png".into()));
    assert_eq!(suggested_name(Rules::Windows, "com1  .a", &["b"]), Some("_com1  .a.b".into()));
    assert_eq!(suggested_name(Rules::Windows, "LPT9 ", &["png"]), Some("_LPT9.png".into()));
    assert_eq!(suggested_name(Rules::Windows, "conin$", &["png"]), Some("_conin$.png".into()));
    assert_eq!(suggested_name(Rules::Windows, "conout$", &["png"]), Some("_conout$.png".into()));
    assert_eq!(suggested_name(Rules::Windows, "COM¹", &["png"]), Some("_COM¹.png".into()));
    assert_eq!(suggested_name(Rules::Windows, "фото.PNG", &["png", "jpg"]), Some("фото.PNG".into()));
    assert_eq!(suggested_name(Rules::Windows, "photo.\u{212a}pg", &["kpg"]), Some("photo.\u{212a}pg".into()));
    assert_eq!(suggested_name(Rules::Linux, "photo.\u{212a}pg", &["kpg"]), Some("photo.\u{212a}pg.kpg".into()));
    let long_ext = "x".repeat(70);
    assert_eq!(
        suggested_name(Rules::Windows, &format!("фото.{long_ext}"), &[long_ext.as_str()]),
        Some(format!("фото.{long_ext}"))
    );
    assert_eq!(usable(Rules::Linux, &["a\u{0d4e}."]), vec!["a\u{0d4e}."]);
    assert_eq!(usable(Rules::Linux, &["a."]), Vec::<&str>::new());
    assert_eq!(filter(Rules::Linux, &["png", "jpg"]), Some(("*.png, *.jpg".into(), vec!["png", "jpg"])));
    assert_eq!(filter(Rules::Linux, &["", "."]), None);
}

#[test]
fn short_linux_extension_lists_agree_with_the_large_list() {
    use telegram_file_rules::{Rules, usable};
    let mut extensions = vec![".JPG", "jpg", "..Png", "pNG", "Ж", "ж", "a/b", "bad.", "a b"];
    let expected = ["JPG", "Png", "Ж", "ж"];
    for size in [9, 16, 17, 40] {
        extensions.resize(size, "Jpg");
        assert_eq!(usable(Rules::Linux, &extensions), expected);
    }
}

#[test]
fn linux_component_checks_both_ascii_separators_and_unicode_controls() {
    use telegram_file_rules::{Rules, suggested_name};
    let name = |s: &str| suggested_name(Rules::Linux, s, &[]);
    assert_eq!(name("a/b\0c").as_deref(), Some("a_b_c"));
    assert_eq!(name("я\u{202e}a").as_deref(), Some("я_a"));
    assert_eq!(name(".."), None);
    assert_eq!(name("a 2.jpg").as_deref(), Some("a 2.jpg"));
}

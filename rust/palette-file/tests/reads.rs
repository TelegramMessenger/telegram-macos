//! The expected answers were recorded from the Swift reader by `compare.py`.

use telegram_palette_file::{Color, Theme, Wallpaper, color, patched, read};

const fn opaque(red: f64, green: f64, blue: f64) -> Color {
    Color { red, green, blue, alpha: 1.0 }
}

fn refusal(text: &str) -> String {
    read(text.as_bytes()).expect_err("refused")
}

#[test]
fn reads_the_palettes_of_the_app() {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/ColorPalette/Sources/ColorPalette/Palettes");
    for name in ["dark", "day", "dayClassic", "monochrome", "monochromeDark", "nightAccent", "system"] {
        let data = std::fs::read(format!("{folder}/{name}.json")).expect("a palette");
        let file = read(&data).expect("read");
        let keys: Vec<&str> = file.entries.iter().map(|entry| entry.0.as_str()).collect();
        assert!(keys.len() > 100);
        assert_eq!(file.check_builtin(&keys), Ok(()));
    }
}

#[test]
fn reads_every_part() {
    let text = r##"{"name":"a\u0041","parent":"Night Blue","isDark":true,"tinted":false,"wallpaper":"t.me/bg/x",
        "accentList":["#ff0000:0.5",{"accent":"#000000","messages":["#ffffff"]}],
        "colors":{"text":"#ff0000:0.25","bubbleBackground_outgoing":["darker(#ffffff, 0.5)"]}}"##;
    let file = read(text.as_bytes()).expect("read");
    assert_eq!((file.name.as_str(), file.parent, file.is_dark), ("aA", Theme::NightAccent, true));
    assert_eq!(file.wallpaper, Some(Wallpaper::Url("t.me/bg/x".to_owned())));
    assert_eq!(file.copyright, "Telegram");
    assert_eq!(file.accent_list[0].accent, opaque(1.0, 0.0, 0.0));
    assert_eq!(file.accent_list[1].messages, Some(vec![opaque(1.0, 1.0, 1.0)]));
    assert_eq!(file.entries, [("text".to_owned(), Color { alpha: 0.25, ..opaque(1.0, 0.0, 0.0) })]);
    assert_eq!(file.outgoing, [opaque(0.5, 0.5, 0.5)]);
}

#[test]
fn refuses_as_swift_does() {
    assert_eq!(refusal("[]"), "json");
    assert_eq!(refusal("{}"), "name");
    assert_eq!(refusal(r#"{"name":"a",}"#), "json at byte 12");
    assert_eq!(refusal(r#"{"name":1}"#), "json at byte 8");
    assert_eq!(refusal(r#"{"other":"a"}"#), "other");
    assert_eq!(refusal(r##"{"colors":{"text":"#12345"}}"##), "text");
    assert_eq!(refusal(r##"{"accentList":[{"messages":[]}]}"##), "accentList");
}

#[test]
fn compares_whole_characters() {
    assert!(color("darker(#ffffff, 0.5)").is_some());
    assert_eq!(color("darker(#ffffff, 0.5)\u{301}"), None);
    assert_eq!(color("darker(\u{301}#ffffff, 0.5)"), None);
    assert_eq!(color("darker(#ffffff,\u{301} 0.5)"), None);
    assert_eq!(color("#ffffff:0x1p-1").map(|value| value.alpha), Some(0.5));
    assert_eq!(color("#ffffff:2"), None);
}

#[test]
fn patches_with_eight_digits() {
    let colors = [("a", "#ff000000"), ("b", "#ff0000"), ("c", "red"), ("d", "#ff00000g"), ("e", "#ff0000\u{301}00")];
    let red = opaque(1.0, 0.0, 0.0);
    // Eight digits with a bad last one are read as six, and what follows them refuses the value.
    assert_eq!(patched(&colors), [("a", Color { alpha: 0.0, ..red }), ("b", red)]);
}

#[test]
fn a_zero_character_ends_no_number() {
    assert_eq!(color("#ffffff:1.\0"), None);
}

#[test]
fn a_capital_x_starts_no_number() {
    assert_eq!(color("#C910dd:0X1"), None);
    assert_eq!(color("darker(#C910dd,+0Xf)"), None);
    assert!(color("darker(#C910dd,+0xf)").is_some());
}

#[test]
fn reads_wallpaper_links_in_any_case() {
    for url in [
        "HTTPS://t.me/bg/Sample?mode=blur",
        "HTTP://t.me/bg/Sample",
        "T.ME/BG/Sample",
        "HtTpS://T.Me/Bg/Sample",
    ] {
        let json = format!(r#"{{"name":"Upper","wallpaper":"{url}","colors":{{}}}}"#);
        let file = read(json.as_bytes()).expect("read");
        assert_eq!(file.wallpaper, Some(Wallpaper::Url(url.to_owned())), "{url}");
    }
    for bad in ["HTTPS://t.me/bg", "HTTP://t.me/bga", "HTTPS://t.me/bg/\u{301}Sample", "T.ME/bg/\u{200d}Sample"] {
        let json = format!(r#"{{"name":"Bad","wallpaper":"{bad}","colors":{{}}}}"#);
        assert_eq!(refusal(&json), "wallpaper", "{bad:?}");
    }
}

#[test]
fn long_and_unclosed_parts_are_refused_at_once() {
    for size in [1 << 20, 2 << 20] {
        for start in [r#"{"name":""#, r#"{"name":"\"#, "[", "{"] {
            let text = format!("{start}{}", "a".repeat(size));
            assert!(read(text.as_bytes()).is_err());
        }
        assert!(read("[".repeat(size).as_bytes()).is_err());
        for start in ["darker(", "#ffffff:", "t.me"] {
            assert_eq!(color(&format!("{start}{}", ",".repeat(size))), None);
        }
    }
}

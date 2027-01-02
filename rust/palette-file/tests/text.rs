use telegram_palette_file::{Color, PaletteFile, Shade, Sheet, Theme, Wallpaper, read_text};

fn file(text: &str) -> PaletteFile {
    read_text(text).expect("read")
}

fn rgb(rgb: u32, alpha: f64) -> Color {
    let [_, red, green, blue] = rgb.to_be_bytes().map(|byte| f64::from(byte) / 255.0);
    Color { red, green, blue, alpha }
}

fn entries(lines: &str) -> Vec<(String, Color)> {
    file(&format!("name = a\n{lines}")).entries
}

fn one(key: &str, rgb_value: u32, alpha: f64) -> Vec<(String, Color)> {
    vec![(key.to_owned(), rgb(rgb_value, alpha))]
}

#[test]
fn reads_every_part() {
    let file = file(
        "  // name = ignored\n  name = Custom=Night\n  parent = Night Blue\n  isDark = 1\n  tinted = 1\n\
         copyright = Me\nwallpaper = https://t.me/bg/sample?mode=blur\ntext = #123456:0.5\n\
         bubbleBackground_outgoing = #112233,#445566,red, #778899",
    );
    assert_eq!((file.name.as_str(), file.copyright.as_str(), file.parent), ("Custom=Night", "Me", Theme::NightAccent));
    assert!(file.is_dark && file.tinted);
    assert_eq!(file.wallpaper, Some(Wallpaper::Url("https://t.me/bg/sample?mode=blur".to_owned())));
    assert_eq!(file.entries, one("text", 0x123456, 0.5));
    assert_eq!(file.outgoing, [rgb(0x112233, 1.0), rgb(0x445566, 1.0)]);
}

#[test]
fn what_is_missing_has_a_default() {
    let file = file("name = a\nparent = unknown\nisDark = 0\ntinted = 2\nwallpaper = http://example.org");
    assert_eq!((file.parent, file.is_dark, file.tinted), (Theme::DayClassic, false, false));
    assert_eq!((file.wallpaper, file.copyright.as_str()), (None, "Telegram"));
    assert!(file.entries.is_empty() && file.outgoing.is_empty() && file.accent_list.is_empty());
}

#[test]
fn reads_the_colors_people_write() {
    assert_eq!(entries("link = 0x112233"), one("link", 0x112233, 1.0));
    assert_eq!(entries("link = #ff112233"), one("link", 0x112233, 1.0));
    assert_eq!(entries("link = #abc"), []);
    assert_eq!(entries("link = bad"), one("link", 0xbad, 1.0));
    assert_eq!(entries("link = -00000"), one("link", 0, 1.0));
    assert_eq!(entries("link = -00001"), []);
    assert_eq!(entries("link = "), []);
    assert_eq!(entries("link"), []);
    assert_eq!(entries("link = #112233:2"), one("link", 0x112233, 1.0));
    assert_eq!(entries("link = #112233:-0.5"), one("link", 0x112233, 0.0));
    assert_eq!(entries("link = #112233:nan"), one("link", 0x112233, 1.0));
    assert_eq!(entries("link = #112233:0.1"), one("link", 0x112233, f64::from(0.1f32)));
    assert_eq!(entries("link = #112233:bad"), []);
    assert_eq!(entries("link = #112233 : 0.5"), one("link", 0x112233, 0.5));
    assert_eq!(entries("\u{b}link\u{85}=\u{2029}#112233\u{c}"), one("link", 0x112233, 1.0));
    assert_eq!(entries("link = #112233:0.5:0.5"), []);
}

#[test]
fn a_mark_with_something_joined_to_it_is_another_character() {
    assert_eq!(entries("link =\u{301} #112233"), []);
    assert_eq!(entries("link = #112233:\u{301}0.5"), []);
    assert_eq!(entries("link = \u{600}112233"), []);
    assert_eq!(file("name = a\u{2028}b\u{2028}\u{301}c").name, "a\nb\u{2028}\u{301}c");
}

#[test]
fn lines_end_with_a_line_feed() {
    let file = file("name = First\r\nname = Last\r\n\r\nlink = #112233\r\nlink = #445566\r\nlink = red\r\n");
    assert_eq!(file.name, "Last");
    assert_eq!(file.entries, one("link", 0x445566, 1.0));
}

#[test]
fn a_long_line_is_left_out_and_a_large_file_refused() {
    let line = |count: usize| format!("link = {}112233", "0".repeat(count - 13));
    assert_eq!(entries(&line(1024)), one("link", 0x112233, 1.0));
    assert_eq!(entries(&line(1025)), []);
    let large = |count: usize| format!("name = a{}", "\n".repeat(count - 8));
    assert!(read_text(&large(1 << 20)).is_ok());
    assert_eq!(read_text(&large((1 << 20) + 1)), Err("size".to_owned()));
}

#[test]
fn reads_wallpaper_links_in_any_case() {
    for url in ["HTTPS://t.me/bg/Sample?mode=blur", "https://T.ME/bg/Sample", "T.ME/bg/Sample"] {
        let wallpaper = file(&format!("name = Upper\nwallpaper = {url}")).wallpaper;
        assert_eq!(wallpaper, Some(Wallpaper::Url(url.to_owned())));
    }
}

#[test]
fn what_is_not_a_palette_is_refused() {
    for text in
        ["", "\n", "=", "// name = a", "name", "{\"name\":\"a\"}", "<html><body class=\"a\"></html>", "\0\u{fffd}=\0"]
    {
        assert_eq!(read_text(text), Err("name".to_owned()), "{text:?}");
    }
}

#[test]
fn a_cut_file_gives_what_was_left() {
    let text = "name = a\nlink = #112233:0.5\nbubbleBackground_outgoing = #112233,#445566\nwallpaper = none\n";
    for end in 0..=text.len() {
        let read = read_text(&text[..end]);
        assert_eq!(read.is_ok(), end >= "name =".len(), "{end}");
        assert!(read.is_err() || read.is_ok_and(|file| file.entries.len() <= 1 && file.outgoing.len() <= 2));
    }
}

#[test]
fn writes_what_it_reads() {
    let link = Shade::from(rgb(0x112233, 1.0));
    let sheet = Sheet {
        is_dark: true,
        tinted: false,
        name: "a",
        parent: "day",
        copyright: "Me",
        wallpaper: "none",
        colors: vec![("link", link), ("chatBackground", link.with_alpha(0.126)), ("text", link.with_alpha(-1.0))],
        outgoing: vec![Shade::WHITE, Shade::BLACK.blended(0.5, &Shade::WHITE)],
    };
    let text = sheet.text();
    assert_eq!(text, WRITTEN);
    let file = file(&text);
    assert_eq!((file.name.as_str(), file.copyright.as_str(), file.parent, file.is_dark), ("a", "Me", Theme::Day, true));
    assert_eq!(file.wallpaper, Some(Wallpaper::None));
    assert_eq!(file.entries[0], ("chatBackground".to_owned(), rgb(0x112233, f64::from(0.13f32))));
    assert_eq!(file.outgoing, [rgb(0xffffff, 1.0), rgb(0x929292, 1.0)]);
    assert!(!Sheet { outgoing: Vec::new(), ..sheet }.text().contains("outgoing"));
}

const WRITTEN: &str = "isDark = 1
tinted = 0
name = a
//Fallback for parameters which didn't define. Available values: day, dayClassic, dark, nightAccent
parent = day
copyright = Me
link = #112233
//Parameter is usually using for minimalistic chat mode, but also works as fallback for bubbles if wallpaper not installed
chatBackground = #112233:0.13
text = #112233:0.00
bubbleBackground_outgoing = #ffffff,#929292
//Parameter only affects bubble chat mode. Available values: none, builtin, hexColor or url to cloud backgound like a t.me/bg/%slug%
wallpaper = none
";

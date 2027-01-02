use telegram_export_text::{ExportName, LengthUnit};

use LengthUnit::{Bytes, DecomposedUtf16, Windows};

const FAMILY: &str = "👨‍👩‍👧";

fn file(name: &str, prefix: &str, unit: LengthUnit) -> String {
    ExportName::file(name, prefix, "").component(unit, "")
}

fn folder(name: &str, prefix: &str, unit: LengthUnit) -> String {
    ExportName::folder(name, prefix).component(unit, "")
}

#[test]
fn the_neutral_name_keeps_the_prefix_and_only_a_plain_extension() {
    let neutral = |name: &str| ExportName::file(name, "12_", "").neutral().component(Bytes, "");
    assert_eq!(neutral("a\u{378}b.PDF"), "12_file.PDF");
    assert_eq!(neutral("a\u{378}b.library-ms"), "12_file.library-ms");
    assert_eq!(neutral(&format!("a.{}", "x".repeat(32))), format!("12_file.{}", "x".repeat(32)));
    for name in ["report", "a.t\u{378}t", "a.b c", &format!("a.{}", "x".repeat(33))] {
        assert_eq!(neutral(name), "12_file");
    }
    assert_eq!(ExportName::folder("a\u{378}b.pdf", "12_").neutral().component(Bytes, ""), "12_chat");
}

#[test]
fn long_names_fit_and_keep_their_extension() {
    for unit in [Bytes, DecomposedUtf16, Windows] {
        for character in ["a", "ж", "й", "😀", FAMILY] {
            let name = file(&(character.repeat(255) + ".pdf"), "-2147483648_", unit);
            assert!(name.starts_with(&format!("-2147483648_{character}")), "{name}");
            assert!(name.ends_with(&format!("{character}.pdf")), "{name}");
            let folder = ExportName::folder(&character.repeat(255), "ChatExport_").component(unit, "_999");
            assert!(folder.ends_with(&format!("{character}_999")), "{folder}");
        }
    }
}

#[test]
fn names_are_valid_on_windows() {
    let named = |name: &str, prefix: &str| ExportName::file(name, prefix, "txt").component(Windows, "");
    assert_eq!(named("NUL", ""), "_NUL.txt");
    assert_eq!(named("com1.tar.gz", ""), "_com1.tar.gz");
    assert_eq!(named("lpt³", ""), "_lpt³.txt");
    assert_eq!(named("COM0", ""), "COM0.txt");
    assert_eq!(named("NUL", "7_"), "7_NUL.txt");
    assert_eq!(named("a\u{1}b\u{202E}gnp.exe", "7_"), "7_a_b_gnp.exe");
    assert_eq!(folder("Tom & Co. . ", "ChatExport_", Windows), "ChatExport_Tom & Co");
    assert_eq!(folder("...", "", Windows), "_");
    let long = "a".repeat(243);
    assert_eq!(folder(&format!("{long}. tail"), "ChatExport_", Windows), format!("ChatExport_{long}"));
    for character in ["a", "ж", "😀", FAMILY] {
        let fitted = named(&(character.repeat(300) + ".pdf"), "7_");
        let length = fitted.encode_utf16().count();
        assert!(length <= 255 && length > 255 - character.encode_utf16().count());
        assert!(fitted.ends_with(&format!("{character}.pdf")), "{fitted}");
    }
}

#[test]
fn the_space_of_the_prefix_and_the_extension_is_counted() {
    let stem = "a".repeat(255 - "1_.presentationformat".len());
    let fitting = format!("1_{stem}.presentationformat");
    assert_eq!(file(&format!("{stem}.presentationformat"), "1_", Bytes), fitting);
    let long = ExportName::file(&format!("{stem}x"), "1_", "presentationformat");
    assert_eq!(long.component(Bytes, ""), fitting);
    assert_eq!(ExportName::file("a/b: c/\u{301}d", "1_", "txt").component(Bytes, ""), "1_a_b_ c_\u{301}d.txt");
}

#[test]
fn letters_apart_count_as_the_volume_counts_them() {
    let stem = "a".repeat(240);
    let name = ExportName::folder(&format!("{stem}жжж"), "ChatExport_");
    assert_eq!(name.component(DecomposedUtf16, ""), format!("ChatExport_{stem}жжж"));
    let tails = ["жж", "ж_2", "ж_3", "ж_4", "ж_5", "ж_6", "ж_7", "ж_8", "ж_9", "_10"];
    let expected = tails.map(|tail| format!("ChatExport_{stem}{tail}"));
    assert_eq!(name.names(Bytes).take(10).collect::<Vec<_>>(), expected);
    let composed = file(&"é".repeat(200), "", DecomposedUtf16);
    assert_eq!(composed, "é".repeat(127));
    assert_eq!(file(&"e\u{301}".repeat(200), "", DecomposedUtf16), "e\u{301}".repeat(127));
    assert_eq!(file(&"é".repeat(200), "", Windows), "é".repeat(200));
}

#[test]
fn a_longer_number_takes_whole_characters_away() {
    let title = "a".repeat(255) + ".chat";
    let name = ExportName::folder(&title, "ChatExport_").names(Bytes).nth(999);
    assert_eq!(name, Some(format!("ChatExport_{}_1000", "a".repeat(239))));
    for (unit, prefix, glyph, width) in [(Bytes, "export_", "👩‍💻", 11), (DecomposedUtf16, "x_", "é", 2)] {
        let name = ExportName::file(&(glyph.repeat(150) + ".pdf"), prefix, "");
        for (index, name) in name.names(unit).take(100).enumerate() {
            let suffix = if index == 0 { String::new() } else { format!("_{}", index + 1) };
            let count = (255 - prefix.len() - suffix.len() - 4) / width;
            assert_eq!(name, format!("{prefix}{}{suffix}.pdf", glyph.repeat(count)));
        }
    }
}

#[test]
fn a_first_character_without_room_gives_a_plain_name() {
    let letter = format!("a{}", "\u{301}".repeat(300));
    let name = ExportName::file(&format!("{letter}first.pdf"), "1_", "");
    assert_eq!(name.names(Bytes).take(2).collect::<Vec<_>>(), ["1_chat.pdf", "1_chat_2.pdf"]);
    for (length, name) in [(248, "1_chat."), (249, "1__."), (251, "1__.")] {
        let extension = "x".repeat(length);
        assert_eq!(file(&format!("{letter}.{extension}"), "1_", Bytes), format!("{name}{extension}"));
    }
    assert_eq!(file(&format!("abc.{}", "x".repeat(252)), "1_", Bytes), "1_abc");
    assert_eq!(file("a", &"p".repeat(300), Bytes), format!("{}_", "p".repeat(300)));
}

#[test]
fn only_short_names_fit_everywhere() {
    let fits = |name: &str| ExportName::folder(name, "1_").fits_everywhere();
    assert!(fits(&"a".repeat(233)) && !fits(&"a".repeat(234)));
    assert!(fits(&"ᄀ".repeat(77)) && !fits(&"\u{1D15E}".repeat(59)));
}

#[test]
fn no_name_leaves_its_folder() {
    let pieces = ["..", ".", "/", "\\", ":", "\0", " ", "a", "\u{301}", "\u{200D}", "\u{600}", "~", "%2F", "C:", "NUL"];
    for first in pieces {
        for second in pieces {
            for third in pieces {
                let name = [first, second, third].concat();
                for unit in [Bytes, DecomposedUtf16, Windows] {
                    for component in [file(&name, "", unit), folder(&name, "", unit)] {
                        assert!(!component.contains(['/', '\\', ':', '\0']), "{name:?} {component:?}");
                        assert!(!["", ".", ".."].contains(&&*component), "{name:?} {component:?}");
                    }
                }
            }
        }
    }
}

#[test]
fn bidirectional_control_characters_are_replaced_on_every_system() {
    let bidi = [
        '\u{061C}', '\u{200E}', '\u{200F}', '\u{202A}', '\u{202B}', '\u{202C}', '\u{202D}', '\u{202E}',
        '\u{2066}', '\u{2067}', '\u{2068}', '\u{2069}',
    ];
    for unit in [Bytes, DecomposedUtf16, Windows] {
        assert_eq!(file("invoice\u{202E}fdp.command", "1_", unit), "1_invoice_fdp.command");
        assert_eq!(file("\u{202E}gpj.exe", "", unit), "_gpj.exe");
        assert_eq!(folder("chat\u{202E}gpj", "ChatExport_", unit), "ChatExport_chat_gpj");
        assert_eq!(ExportName::file("note", "", "\u{202E}txt").component(unit, ""), "note._txt");
        for mark in bidi {
            let raw = format!("a{mark}b.pdf");
            let got = file(&raw, "1_", unit);
            assert_eq!(got, "1_a_b.pdf", "{unit:?} U+{:04X}", mark as u32);
            assert!(!got.contains(mark), "{unit:?} U+{:04X}", mark as u32);
        }
    }
}

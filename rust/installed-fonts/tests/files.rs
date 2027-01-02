#[allow(dead_code)]
#[path = "../../pdf-writer/tests/cases/font.rs"]
mod font;

use font::TestFont;
use std::fs;
use std::path::PathBuf;
use telegram_installed_fonts::{InstalledFonts, Preferences, Style};

const PLAIN: Style = Style { bold: false, italic: false };

struct Folder(PathBuf);

impl Folder {
    fn new(name: &str, files: &[(&str, Vec<u8>)]) -> Self {
        let root = std::env::temp_dir().join(format!("installed-fonts-{name}-{}", std::process::id()));
        for (file, bytes) in files {
            let path = root.join(file);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, bytes).unwrap();
        }
        Self(root)
    }

    fn fonts(&self, folders: &[&str]) -> InstalledFonts {
        let names = |names: &[&str]| names.iter().map(|&name| name.to_owned()).collect();
        InstalledFonts::new(Preferences {
            directories: folders.iter().map(|folder| format!("{}/{folder}", self.0.to_str().unwrap())).collect(),
            emoji: names(&["Own Emoji"]),
            text: names(&["Body", "Spare"]),
            fallbacks: names(&["Nobody", "Signs", "Letters"]),
            printed: names(&["Body", "Spare"]),
            monospaced: names(&["Body Mono"]),
        })
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn font(name: &'static str, style: &'static str, characters: &str) -> Vec<u8> {
    TestFont { name, style, ..TestFont::new(characters) }.bytes()
}

fn hollow(name: &'static str, characters: &str) -> Vec<u8> {
    let mut bytes = font(name, "", characters);
    let record = (12..).step_by(16).find(|&at| bytes[at..].starts_with(b"glyf")).unwrap();
    bytes[record] = b'x';
    bytes
}

fn name(fonts: &InstalledFonts, file: Option<usize>) -> Option<String> {
    Some(fonts.path(file?)?.file_name()?.to_str()?.to_owned())
}

#[test]
fn a_page_gets_the_file_of_the_family_and_style() {
    let folder = Folder::new(
        "page",
        &[
            ("system/plain.ttf", font("Body", "Book", "a")),
            ("system/deep/heavy.TTF", font("Body", "Bold", "a")),
            ("system/leaning.ttf", font("Body", "Oblique", "a")),
            ("system/mono.ttf", font("Body Mono", "Book", "a")),
            ("system/other.ttf", font("Zed", "Regular", "a漢")),
            ("system/hollow.ttf", hollow("Spare", "aб")),
            ("system/cubic.otf", font("Cubic", "Regular", "aб")),
            ("system/notes.txt", font("Notes", "Regular", "aб")),
            ("own/own.ttf", font("Own", "", "a")),
            ("é/fonts/last.ttf", font("Last", "", "a")),
        ],
    );
    let fonts = folder.fonts(&["missing", "system", "own"]);
    let file = |name_: Option<&str>, mono, style| name(&fonts, fonts.file(name_, mono, style));
    let (bold, italic) = (Style { bold: true, ..PLAIN }, Style { italic: true, ..PLAIN });
    assert_eq!(file(None, false, PLAIN).as_deref(), Some("plain.ttf"));
    assert_eq!(file(Some("Nobody"), false, bold).as_deref(), Some("heavy.TTF"));
    assert_eq!(file(None, false, italic).as_deref(), Some("leaning.ttf"));
    assert_eq!(file(None, true, PLAIN).as_deref(), Some("mono.ttf"));
    assert_eq!(file(Some("Zed"), false, PLAIN).as_deref(), Some("other.ttf"));
    assert_eq!(file(Some("Own"), false, PLAIN).as_deref(), Some("own.ttf"));
    for name in ["Spare", "Cubic", "Notes"] {
        assert_eq!(file(Some(name), false, PLAIN).as_deref(), Some("plain.ttf"), "{name}");
    }
    let covering = |scalar| name(&fonts, fonts.covering(scalar, false, PLAIN));
    assert_eq!(
        ["漢", "б", "б", "漢"].map(|text| covering(text.chars().next().unwrap())),
        [Some("other.ttf".to_owned()), None, None, Some("other.ttf".to_owned())]
    );
    assert_eq!(covering('a').as_deref(), Some("plain.ttf"));
    assert_eq!(folder.fonts(&["missing"]).file(None, false, PLAIN), None);
    let slashed = folder.fonts(&["/////////////é//fonts"]);
    let last = slashed.file(Some("Last"), false, PLAIN);
    assert_eq!(name(&slashed, last).as_deref(), Some("last.ttf"));
    assert!(slashed.open(last.unwrap()).is_some());
}

#[test]
fn a_printed_font_is_read_in_parts() {
    let whole = font("Body", "", "ab");
    let folder = Folder::new("parts", &[("a.ttf", whole.clone())]);
    let fonts = folder.fonts(&[""]);
    let font = fonts.open(fonts.file(None, false, PLAIN).unwrap()).unwrap();
    let faces = open_type::Face::faces(&whole);
    let (tables, outlines) = (font.tables(), faces[0].table(b"glyf").unwrap());
    let packed = open_type::Face::faces(&tables);
    for tag in [b"head", b"maxp", b"hhea", b"hmtx", b"cmap", b"OS/2", b"name", b"loca"] {
        assert_eq!(packed[0].table(tag), faces[0].table(tag));
    }
    assert!(packed[0].has(b"glyf") && packed[0].table(b"glyf").is_none());
    assert_eq!(font.outline(0, outlines.len()).as_deref(), Some(outlines));
    assert_eq!(font.outline(34, 5).as_deref(), Some(&outlines[34..39]));
    for (start, count) in [(0, 0), (0, outlines.len() + 1), (1, outlines.len()), (usize::MAX, 2), (2, usize::MAX)] {
        assert_eq!(font.outline(start, count), None, "{start} {count}");
    }
    assert!(fonts.open(1).is_none());
}

#[test]
fn a_letter_comes_from_the_first_font_that_has_it() {
    let folder = Folder::new(
        "letters",
        &[
            ("body.ttf", font("Body", "", "ab1❤⌚")),
            ("emoji.ttf", font("Own Emoji", "", "1😀❤\u{20E3}⌚")),
            ("letters.ttf", font("Letters", "", "⟟한")),
            ("signs.ttf", font("Signs", "", "⟟")),
        ],
    );
    let fonts = folder.fonts(&[""]);
    let runs = |name, text| fonts.text(name, text).unwrap().runs;
    assert_eq!(
        runs(None, "ab😀❤❤\u{FE0E}"),
        [("Body", vec![1, 2]), ("AppleColorEmoji", vec![2]), ("Body", vec![4, 4])]
    );
    assert_eq!(runs(None, "1\u{20E3}⟟한"), [("AppleColorEmoji", vec![1, 4]), ("Signs", vec![1]), ("Letters", vec![2])]);
    assert_eq!(runs(None, "⌚⌚\u{FE0E}"), [("AppleColorEmoji", vec![5]), ("Body", vec![5])]);
    assert_eq!(runs(Some("AppleColorEmoji"), "❤b"), [("AppleColorEmoji", vec![3]), ("Body", vec![2])]);
    assert_eq!(runs(Some("Letters"), "⟟a"), [("Letters", vec![1]), ("LastResort", vec![1])]);
    assert_eq!(runs(None, "漢🏽\u{FE0F}"), [("LastResort", vec![1, 1])]);
    assert_eq!(runs(None, "\u{FE0F}"), []);
    assert_eq!(fonts.text(None, "a漢b").unwrap().width, 0.537 + 1.0 + 0.574);
    assert_eq!(fonts.glyph_names(Some("AppleColorEmoji")).unwrap().get(2), Some("u1F600"));
    assert_eq!(fonts.glyph_names(None).unwrap().len(), 6);
    let empty = folder.fonts(&["missing"]);
    assert!(empty.text(None, "a").is_none() && empty.glyph_names(None).is_none());
}

#[test]
fn a_broken_file_hides_only_itself() {
    let whole = font("Body", "", "a");
    let folder = Folder::new(
        "broken",
        &[("a.ttf", whole[..200].to_vec()), ("b.ttf", Vec::new()), ("c.ttf", font("Spare", "", "a"))],
    );
    fs::create_dir_all(folder.0.join("folder.ttf")).unwrap();
    let fonts = folder.fonts(&[""]);
    assert_eq!(fonts.text(None, "a").unwrap().runs, [("Spare", vec![1])]);
    fs::write(folder.0.join("c.ttf"), &whole[..200]).unwrap();
    assert!(fonts.open(fonts.file(Some("Spare"), false, PLAIN).unwrap()).is_some_and(|font| font.tables().len() < 400));
}

#[test]
fn the_faces_of_a_collection_are_found_by_their_names() {
    let (first, second) = (font("Body", "", "ab"), font("Own Emoji", "", "a😀"));
    let start = |index: usize| 20 + index * first.len();
    let mut faces = [&b"ttcf"[..], &[0, 1, 0, 0, 0, 0, 0, 2]].concat();
    faces.extend([start(0), start(1)].into_iter().flat_map(|start| (start as u32).to_be_bytes()));
    for (index, face) in [&first, &second].into_iter().enumerate() {
        let mut face = face.clone();
        for record in face.clone()[12..].chunks(16).take(face[5].into()).enumerate() {
            let place = u32::from_be_bytes(record.1[8..12].try_into().unwrap()) + start(index) as u32;
            face[20 + record.0 * 16..][..4].copy_from_slice(&place.to_be_bytes());
        }
        faces.extend(face);
    }
    let folder = Folder::new("collection", &[("own/fonts/all.ttc", faces)]);
    let fonts = folder.fonts(&["own/fonts"]);
    assert_eq!(fonts.text(None, "ab").unwrap().runs, [("Body", vec![1, 2])]);
    assert_eq!(fonts.text(Some("AppleColorEmoji"), "😀").unwrap().runs, [("AppleColorEmoji", vec![2])]);
}

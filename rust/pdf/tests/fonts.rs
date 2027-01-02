#![forbid(unsafe_code)]
use std::cell::Cell;
use telegram_pdf::{
    File, Lexer, Object,
    budget::{Budget, MOST_HELD, PAGE_WORK},
    font::{Family, Font, FontSource, Fonts, Style},
    matrix::Matrix,
};

struct Source(Cell<usize>);
impl FontSource for Source {
    fn replacements(&self, style: Style) -> Vec<&[u8]> {
        assert_eq!(style, Style { family: Family::Mono, bold: true, italic: true });
        self.0.set(self.0.get() + 1);
        vec![&[], include_bytes!("../../../skins/OfficialSkins/Fonts/OpenSans-Regular.ttf")]
    }
}

fn font<'a>(data: &'a [u8], file: &mut File<'a>, fonts: &mut Fonts<'a>) -> Option<Font<'a>> {
    let Object::Dictionary(dict) = Lexer::new(data, true).next()? else { return None };
    Font::read(&dict, file, fonts)
}

const PDF: &[u8] = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>";

#[test]
fn replacements_are_shared_and_width_scales_only_x() {
    let source = Source(Cell::new(0));
    let mut fonts = Fonts::new(&source);
    let mut file = File::open(PDF).unwrap();
    let mut full = font(b"<</BaseFont/Subset+Courier-BoldOblique>>", &mut file, &mut fonts).unwrap();
    let mut narrow =
        font(b"<</BaseFont/Mono/FontDescriptor<</Flags 262208>>/Widths[200]/FirstChar 65>>", &mut file, &mut fonts)
            .unwrap();
    let b = &mut file.budget;
    let advance = full.letter(b"A", &mut 0, b).unwrap().advance;
    let a = full.outline(65, b);
    let scaled = narrow.outline(65, b);
    assert!(!a.is_empty() && advance > 0.2);
    assert_eq!(a.len(), scaled.len());
    for (&[x, y], p) in a.points().iter().zip(scaled.points()) {
        assert_eq!(*p, [x * (0.2 / advance), y]);
    }
    assert_eq!(source.0.get(), 1);
}

#[test]
fn a_well_known_face_keeps_its_family_when_marked_as_fixed_pitch() {
    struct Seen(Cell<Option<Family>>);
    impl FontSource for Seen {
        fn replacements(&self, style: Style) -> Vec<&[u8]> {
            self.0.set(Some(style.family));
            vec![]
        }
    }
    for (name, family) in [("Helvetica", Family::Sans), ("Times-Roman", Family::Serif), ("Other", Family::Mono)] {
        let source = Seen(Cell::new(None));
        let mut file = File::open(PDF).unwrap();
        let data = format!("<</BaseFont/{name}/FontDescriptor<</Flags 33>>>>");
        assert!(font(data.as_bytes(), &mut file, &mut Fonts::new(&source)).is_some());
        assert_eq!(source.0.get(), Some(family), "{name}");
    }
}

#[test]
fn latin_numbers_of_a_collection_are_drawn_when_the_font_is_not_embedded() {
    struct Sans;
    impl FontSource for Sans {
        fn replacements(&self, _: Style) -> Vec<&[u8]> {
            vec![include_bytes!("../../../skins/OfficialSkins/Fonts/OpenSans-Regular.ttf")]
        }
    }
    let shape = |encoding: &str, code: u8| {
        let mut file = File::open(PDF).unwrap();
        let data = format!(
            "<</Subtype/Type0/BaseFont/A/Encoding/{encoding}/DescendantFonts[<</CIDSystemInfo<</Ordering(Japan1)>>>>]>>"
        );
        let mut font = font(data.as_bytes(), &mut file, &mut Fonts::new(&Sans)).unwrap();
        let b = &mut file.budget;
        let code = font.letter(&[0, code], &mut 0, b).unwrap().code;
        font.outline(code, b).points().to_vec()
    };
    let named = shape("UniJIS-UCS2-H", b'A');
    assert!(!named.is_empty());
    assert_eq!(shape("Identity-H", 34), named);
}

#[test]
fn vertical_ranges_origins_and_cache_work() {
    let mut file = File::open(PDF).unwrap();
    let data=b"<</Subtype/Type0/Encoding/Identity-V/DescendantFonts[<</W[5 7 750 8[300]]/W2[6[-999 50 100]]/DW2[900 -777]>>]>>";
    let mut font = font(data, &mut file, &mut Fonts::new(&())).unwrap();
    let bytes = [0, 5, 0, 6, 0, 8, 0, 5, 32];
    let mut at = 0;
    let b = &mut file.budget;
    let a = font.letter(&bytes, &mut at, b).unwrap();
    assert_eq!((a.advance, a.origin), (-0.777, [0.375, 0.9]));
    let c = font.letter(&bytes, &mut at, b).unwrap();
    assert_eq!((c.advance, c.origin), (-0.999, [0.05, 0.1]));
    assert_eq!(font.letter(&bytes, &mut at, b).unwrap().origin, [0.15, 0.9]);
    let before = b.left();
    assert_eq!(font.letter(&bytes, &mut at, b).unwrap().code, 5);
    assert_eq!(b.left(), before - 32);
    assert!(font.letter(&bytes, &mut at, b).unwrap().is_space);
    assert!(font.letter(&bytes, &mut at, b).is_none());
}

#[test]
fn codes_are_characters_when_the_map_to_unicode_is_an_identity() {
    let source = Source(Cell::new(0));
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&source);
    let data = b"<</Subtype/Type0/BaseFont/Courier-BoldOblique/Encoding/Identity-H/ToUnicode/Identity-H/DescendantFonts[<<>>]>>";
    let mut keyed = font(data, &mut file, &mut fonts).unwrap();
    let data = b"<</BaseFont/Courier-BoldOblique/Encoding/WinAnsiEncoding>>";
    let mut simple = font(data, &mut file, &mut fonts).unwrap();
    for character in "A\u{ed}g".chars() {
        let code = character as u8;
        let letter = keyed.letter(&[0, code], &mut 0, &mut file.budget).unwrap();
        assert_eq!(letter.text.as_deref(), Some(&*character.to_string()));
        let drawn = keyed.outline(letter.code, &mut file.budget).len();
        assert!(drawn > 0);
        assert_eq!(drawn, simple.outline(code.into(), &mut file.budget).len());
    }
}

#[test]
fn letters_of_common_windows_fonts_have_the_places_of_these_fonts() {
    let source = Source(Cell::new(0));
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&source);
    let data = b"<</Subtype/Type0/BaseFont/CourierNewPS-BoldItalicMT/Encoding/Identity-H/DescendantFonts[<<>>]>>";
    let mut placed = font(data, &mut file, &mut fonts).unwrap();
    let data = b"<</BaseFont/Courier-BoldOblique/Encoding<</Differences[1/A/emdash/Sacute/rcaron/uni0416/uni0491]>>>>";
    let mut named = font(data, &mut file, &mut fonts).unwrap();
    for (code, glyph) in (1..).zip([36u16, 178, 285, 284, 576, 649]) {
        let letter = placed.letter(&glyph.to_be_bytes(), &mut 0, &mut file.budget).unwrap();
        let drawn = placed.outline(letter.code, &mut file.budget).iter().map(<[_]>::len).collect::<Vec<_>>();
        let expected = named.outline(code, &mut file.budget).iter().map(<[_]>::len).collect::<Vec<_>>();
        assert!(!expected.is_empty());
        assert_eq!(drawn, expected, "{glyph}");
    }
}

#[test]
fn signs_of_zapf_dingbats_have_their_own_names() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/ZapfDingbats/Encoding<</Differences[65/a109/a110/a111/a112/a20/a1/a207/b1/space]>>>>";
    let mut signs = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| signs.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (65..74).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|sign| &**sign).collect::<String>(), "♠♥♦♣✔✁ ");
    assert_eq!(found[6..8], [None, None]);
}

#[test]
fn cyrillic_letters_named_by_acrobat_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/afii10017/afii10018/afii10023/afii10050/afii10065/afii10071/afii10097/afii10098/afii10099/afii10145/afii10193]>>>>";
    let mut russian = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| russian.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..203).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "АБЁҐаёяґђЏџ");
}

#[test]
fn hebrew_letters_named_by_acrobat_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/afii57664/afii57665/afii57690/afii57674/afii57677/afii57658/afii57799/afii57645]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=199).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{5d0}\u{5d1}\u{5ea}\u{5da}\u{5dd}\u{5c3}\u{5b0}\u{5be}");
}

#[test]
fn arabic_letters_named_by_acrobat_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/afii57415/afii57416/afii57444/afii57433/afii57388/afii57392/afii57506/afii57454]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=199).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{627}\u{628}\u{644}\u{639}\u{60c}\u{660}\u{67e}\u{64e}");
}

#[test]
fn greek_letters_with_tonos_and_latin_aliases_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/Alphatonos/alphatonos/Iotadieresis/epsilontonos/omegatonos/tonos/sigmafinal/Omegagreek/middot/softhyphen/nonbreakingspace]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=202).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{386}\u{3ac}\u{3aa}\u{3ad}\u{3ce}\u{384}\u{3c2}\u{3a9}\u{b7}\u{ad}\u{a0}");
}

#[test]
fn latin_extended_letters_named_by_acrobat_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/Gcommaaccent/Lcommaaccent/Scommaaccent/Tcedilla/Cdot/Hbar/hbar/Ccircumflex/Gcircumflex/Eng/Ubreve/Udblacute/Ucaron/Udieresiscaron]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=205).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{122}\u{13b}\u{218}\u{162}\u{10a}\u{126}\u{127}\u{108}\u{11c}\u{14a}\u{16c}\u{170}\u{1d3}\u{1d9}");
}

#[test]
fn vietnamese_letters_named_by_acrobat_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/Abreveacute/acircumflexhookabove/Ohornacute/uhorndotbelow/Ecircumflexacute/ydotbelow/Ytilde/Bdotaccent]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=199).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{1eae}\u{1ea9}\u{1eda}\u{1ef1}\u{1ebe}\u{1ef5}\u{1ef8}\u{1e02}");
}

#[test]
fn cyrillic_letter_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/Acyrillic/Zhecyrillic/IAcyrillic/softsigncyrillic/iocyrillic/yicyrillic/gheupturncyrillic/Schwacyrillic]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=199).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{410}\u{416}\u{42f}\u{44c}\u{451}\u{457}\u{491}\u{4d8}");
}

#[test]
fn punctuation_and_money_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/euro/figuredash/horizontalbar/overline/zerosuperior/twoinferior/lira/peseta/sheqel/dong/numero/onethird/enspace/afii299/afii301]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=206).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{20ac}\u{2012}\u{2015}\u{203e}\u{2070}\u{2082}\u{20a4}\u{20a7}\u{20aa}\u{20ab}\u{2116}\u{2153}\u{2002}\u{200e}\u{200d}");
}

#[test]
fn arrow_and_math_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/Twelveroman/arrowupright/carriagereturn/arrowleftdbl/forall/thereexists/nabla/notelementof/parallel/approximatelyequal/notidentical/subsetorequal/pluscircle/ellipsisvertical]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=205).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{216b}\u{2197}\u{21b5}\u{21d0}\u{2200}\u{2203}\u{2207}\u{2209}\u{2225}\u{2245}\u{2262}\u{2286}\u{2295}\u{22ee}");
}

#[test]
fn box_and_sign_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/SF100000/SF110000/SF010000/SF440000/blacksquare/triagup/whitecircle/invbullet/blackstar/whitesmilingface/house/onecircle/aparen/Acircle]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=205).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{2500}\u{2502}\u{250c}\u{256c}\u{25a0}\u{25b2}\u{25cb}\u{25d8}\u{2605}\u{263a}\u{2302}\u{2460}\u{249c}\u{24b6}");
}

#[test]
fn hebrew_letter_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/etnahtafoukhhebrew/merkhahebrew/hatafsegol30/hiriqquarterhebrew/qamats10/qubutshebrew/vavhebrew/finalpe/shinsindot/finalkafdageshhebrew/kafrafehebrew]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=202).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{591}\u{5a5}\u{5b1}\u{5b4}\u{5b8}\u{5bb}\u{5d5}\u{5e3}\u{fb2b}\u{fb3a}\u{fb4d}");
}

#[test]
fn arabic_letter_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/commaarabic/dadarabic/dammalowarabic/decimalseparatorarabic/sixpersian/hehfinalaltonearabic/lamjeeminitialarabic/tehfinalarabic/sadfinalarabic/kafinitialarabic/lamalefhamzaabovefinalarabic]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=202).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{60c}\u{636}\u{64f}\u{66b}\u{6f6}\u{fba7}\u{fcc9}\u{fe96}\u{feba}\u{fedb}\u{fef8}");
}

#[test]
fn thai_letter_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/kokaithai/chochingthai/thonangmonthothai/nonuthai/momathai/sorusithai/maihanakatthai/sarauuthai/lakkhangyaothai/nikhahitthai/fivethai]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=202).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{e01}\u{e09}\u{e11}\u{e19}\u{e21}\u{e29}\u{e31}\u{e39}\u{e45}\u{e4d}\u{e55}");
}

#[test]
fn kana_letter_names_of_the_glyph_list_are_read() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let names = b"<</BaseFont/Arial/Encoding<</Differences[192/asmallhiragana/kohiragana/duhiragana/puhiragana/rahiragana/ismallkatakana/sakatakana/dekatakana/bekatakana/rukatakana/iterationkatakana]>>>>";
    let mut simple = font(names, &mut file, &mut fonts).unwrap();
    let text = |code| simple.letter(&[code], &mut 0, &mut file.budget).unwrap().text;
    let found = (192..=202).map(text).collect::<Vec<_>>();
    assert_eq!(found.iter().flatten().map(|letter| &**letter).collect::<String>(), "\u{3041}\u{3053}\u{3065}\u{3077}\u{3089}\u{30a3}\u{30b5}\u{30c7}\u{30d9}\u{30eb}\u{30fd}");
}

#[test]
fn type_three_procedures_and_matrix() {
    let data = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<</Length 3>>stream\nq Q\nendstream\nendobj";
    let mut file = File::open(data).unwrap();
    let info=b"<</Subtype/Type3/Encoding<</Differences[65/A]>>/CharProcs<</A 2 0 R>>/FirstChar 65/Widths[555]/FontMatrix[.001 0 0 .002 2 3]>>";
    let mut face = font(info, &mut file, &mut Fonts::new(&())).unwrap();
    assert!(face.is_painted);
    let letter = face.letter(b"A", &mut 0, &mut file.budget).unwrap();
    assert_eq!(letter.text.as_deref(), Some("A"));
    assert_eq!(letter.advance, 555.);
    assert_eq!(face.matrix.apply([1000., 1000.]), [3., 5.]);
    assert_eq!(&*face.procedure(65, &mut file).unwrap().bytes, b"q Q");
    assert!(face.procedure(66, &mut file).is_none());
    let matrix = Matrix([0., 1., -1., 0., 6., 8.]);
    assert_eq!(matrix * matrix.inverse().unwrap(), Matrix::default());
    assert!(Matrix([0.; 6]).inverse().is_none());
}

#[test]
fn a_long_text_of_one_code_is_paid_for_every_time() {
    let map = [b"<01> <01> <".to_vec(), b"0041".repeat(5000), b"> endbfrange".to_vec()].concat();
    let mut data = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<<>>stream\n".to_vec();
    data.extend(map);
    data.extend(b"\nendstream endobj");
    let mut file = File::open(&data).unwrap();
    let mut face = font(b"<</ToUnicode 2 0 R/Widths[500]/FirstChar 1>>", &mut file, &mut Fonts::new(&())).unwrap();
    let mut budget = Budget::new(20_000, &|| false);
    let mut texts = Vec::new();
    for _ in 0..5 {
        let letter = face.letter(&[1], &mut 0, &mut budget).unwrap();
        assert_eq!(letter.advance, 0.5);
        texts.push(letter.text.map_or(0, |text| text.len()));
    }
    assert_eq!(texts, [5000, 5000, 5000, 0, 0]);
    assert_eq!(budget.left(), 0);
}

#[test]
fn failed_fonts_release_memory_and_preserve_cancellation() {
    let mut file = File::open(PDF).unwrap();
    let mut fonts = Fonts::new(&());
    let lock = file.budget.hold(MOST_HELD - 4095).unwrap();
    assert!(font(b"<<>>", &mut file, &mut fonts).is_none());
    drop(lock);
    assert!(file.budget.hold(MOST_HELD).is_some());
    file.budget = Budget::new(65536, &|| false);
    assert!(font(b"<<>>", &mut file, &mut fonts).is_none());
    file.budget = Budget::new(PAGE_WORK, &|| true);
    assert!(font(b"<<>>", &mut file, &mut fonts).is_none());
    assert!(file.budget.stopped());
}

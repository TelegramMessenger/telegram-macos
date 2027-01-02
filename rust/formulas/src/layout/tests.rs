use super::Typesetter;
use super::line::Line;
use crate::font::{Constant, Font};
use crate::formula::LineStyle;
use crate::reader::read;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

fn typesetter(font: &Font) -> Typesetter<'_> {
    Typesetter::new(read("").unwrap(), font, Box::leak(Box::new(|_: &str, _: f64| None)))
}

#[test]
fn sizes_scale_metrics_and_places_of_accents() {
    let font = font();
    let typesetter = typesetter(&font);
    let accent = |letter, size| typesetter.top_accent(font.glyph_of(letter), size);
    for size in [12.0, 20.0, 27.5] {
        assert_eq!(typesetter.points(1000.0, size), size);
        assert_eq!(typesetter.units(Constant::AxisHeight, size), size / 4.0);
        assert!((accent('B', size) - 0.256 * size).abs() < 0.00001);
        assert!((accent('+', size) - 0.389 * size).abs() < 0.00001);
    }
}

#[test]
fn an_accent_at_zero_is_not_a_missing_one() {
    let mut font = font();
    let [plus, letter] = ['+', 'B'].map(|character| font.glyph_of(character));
    font.glyphs[usize::from(plus)].top_accent = Some(0);
    font.glyphs[usize::from(letter)].top_accent = Some(500);
    let typesetter = typesetter(&font);
    let script = typesetter.style_size(Line { size: 20.0, nominal: 20.0, style: LineStyle::Script, is_final: true });
    assert_eq!([20.0, script].map(|size| typesetter.top_accent(plus, size)), [0.0, 0.0]);
    assert_eq!(typesetter.top_accent(letter, script), 7.0);
}

#[test]
fn wider_signs_have_the_order_of_the_font() {
    let font = font();
    let [arrow, long, letter] = ['\u{2194}', '\u{27F7}', 'B'].map(|character| font.glyph_of(character));
    assert_eq!((arrow, long), (1217, 1218));
    assert_eq!(font.wider_or_same(&arrow), [arrow, long]);
    assert_eq!(font.wider_or_same(&letter), [letter]);
}

#[test]
fn taller_brackets_and_their_parts_have_the_order_of_the_font() {
    let font = font();
    let left = font.glyph_of('(');
    let typesetter = typesetter(&font);
    assert_eq!([false, true].map(|is_display| typesetter.larger(left, is_display)), [1645, 1711]);
    let parts = font.parts(left).iter().map(|part| (part.glyph, part.repeats));
    let characters = ['\u{239D}', '\u{239C}', '\u{239B}'].map(|character| font.glyph_of(character));
    assert_eq!(characters, [1781, 1782, 1783]);
    assert!(parts.eq(characters.into_iter().zip([false, true, false])));
}

#[test]
fn a_brace_repeats_its_middle_on_both_sides_only_beyond_the_limit_of_the_connectors() {
    const EXTENDER: u16 = 1796;
    let font = font();
    let [lower, middle, upper] = ['\u{23A9}', '\u{23A8}', '\u{23A7}'].map(|character| font.glyph_of(character));
    let once: &[f32] = &[0.0, 730.0, 1084.0, 1812.0, 3292.0, 3646.0, 4374.0];
    let twice: &[f32] = &[0.0, 641.625, 907.25, 1172.875, 1812.5, 3204.125, 3469.75, 3735.375, 4375.0];
    for (height, places) in [(5124.0, once), (5125.0, twice)] {
        let mut typesetter = typesetter(&font);
        let brace = typesetter.tall_glyph(font.glyph_of('{'), height, 1000.0);
        let extenders = vec![EXTENDER; (places.len() - 3) / 2];
        let glyphs = [&[lower], extenders.as_slice(), &[middle], &extenders, &[upper]].concat();
        assert!(typesetter.pieces.iter().map(|piece| piece.glyph).eq(glyphs));
        assert!(typesetter.pieces.iter().map(|piece| piece.up).eq(places.iter().copied()), "{:?}", typesetter.pieces);
        assert_eq!((brace.ascent, brace.descent), (height, 0.0));
    }
}

use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use open_type::{FormulaFont, Rect};
use std::collections::HashMap;
use telegram_characters::cluster_end;
use telegram_formulas::{
    Bounds, Font, Layout, MAXIMUM_BYTES, MAXIMUM_SIDE, Mode, Shape, TextPlace, TextSize,
    lay_out_measured, read, read_for_authoring,
};

const MAXIMUM_MARKS: usize = 1 << 16;
const METRIC_BYTES: usize = 5 * size_of::<f64>();
const LONGEST_FOREIGN_PART: usize = 512;
const IS_TEXT: u8 = 1;
const IS_AUTHORING: u8 = 2;
const HAS_SYSTEM_TEXT: u8 = 4;
const DRAWING: u8 = 0;
const UNKNOWN_SIZES: u8 = 1;
const TEXT: u8 = 0;
const SIGN: u8 = 1;
const LINE: u8 = 2;
const ROUND_LINE: u8 = 3;
const FOREIGN: u8 = 4;
const RIGHT_TO_LEFT: u8 = 1;

pub struct Typeface {
    layout: Font,
    pub outlines: Option<FormulaFont<'static>>,
}

pub fn font(measures_control_points: u64, file: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || match measures_control_points {
            0 => Some(Typeface {
                layout: Font::read(file).ok()?,
                outlines: Some(FormulaFont::from_owned(file.to_vec())?),
            }),
            1 => Some(Typeface {
                layout: Font::read_with_control_boxes(file).ok()?,
                outlines: None,
            }),
            _ => None,
        },
    )
}

pub fn draw(font: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let font = find::<Typeface>(font)?;
        let ([options, count @ ..], rest) = input.split_first_chunk::<5>()?;
        let (size, rest) = rest.split_first_chunk()?;
        let size = f64::from_le_bytes(*size);
        let count = usize::try_from(u32::from_le_bytes(*count)).ok()?;
        if options & !(IS_TEXT | IS_AUTHORING | HAS_SYSTEM_TEXT) != 0
            || !(size > 0.0 && size <= MAXIMUM_SIDE)
            || count > MAXIMUM_MARKS
        {
            return None;
        }
        let (sizes, latex) = rest.split_at_checked(count.checked_mul(METRIC_BYTES)?)?;
        if latex.len() > MAXIMUM_BYTES {
            return None;
        }
        let sizes = sizes
            .as_chunks::<METRIC_BYTES>()
            .0
            .iter()
            .map(text_size)
            .collect::<Option<Vec<_>>>()?;
        let latex = str::from_utf8(latex).ok()?;
        let formula = if options & IS_AUTHORING == 0 {
            read(latex).ok()
        } else {
            read_for_authoring(latex)
        };
        let mode = if options & IS_TEXT == 0 {
            Mode::Display
        } else {
            Mode::Text
        };
        let mut words = Words {
            font: font.outlines.as_ref(),
            has_system_text: options & HAS_SYSTEM_TEXT != 0,
            sizes: sizes.into_iter(),
            known: HashMap::new(),
            unknown: Vec::new(),
            is_too_large: false,
        };
        let layout = lay_out_measured(formula?, &font.layout, size, mode, &mut |text, size| {
            words.size(text, size)
        });
        match words.unknown.len() {
            0 if words.sizes.len() == 0 && !words.is_too_large => drawing(&layout, &mut words),
            1..=MAXIMUM_MARKS if count == 0 => unknown_sizes(&words.unknown),
            _ => None,
        }
    })
}

struct Word<'t> {
    text: &'t str,
    is_foreign: bool,
    size: TextSize,
}

struct Words<'a> {
    font: Option<&'a FormulaFont<'static>>,
    has_system_text: bool,
    sizes: std::vec::IntoIter<TextSize>,
    known: HashMap<(u8, String, u64), Option<TextSize>>,
    unknown: Vec<(u8, String, f64)>,
    is_too_large: bool,
}

fn own_size(font: &FormulaFont, text: &str, size: f64) -> TextSize {
    let metrics = font.metrics_of_text(text, size);
    let Rect {
        x,
        y,
        width,
        height,
    } = metrics.bounds;
    TextSize {
        advance: metrics.advance,
        bounds: Bounds {
            x,
            y,
            width,
            height,
        },
    }
}

fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let end = (start < text.len()).then(|| cluster_end(text, start))?;
        Some(&text[std::mem::replace(&mut start, end)..end])
    })
}

impl Words<'_> {
    fn ask(&mut self, kind: u8, text: &str, size: f64) -> Option<TextSize> {
        *self
            .known
            .entry((kind, text.to_owned(), size.to_bits()))
            .or_insert_with(|| {
                let answer = self.sizes.next();
                if answer.is_none() {
                    self.unknown.push((kind, text.to_owned(), size));
                }
                answer
            })
    }

    fn split<'t>(&mut self, text: &'t str, size: f64) -> Option<Vec<Word<'t>>> {
        let Some(font) = self.font else {
            let size = self.ask(TEXT, text, size)?;
            return Some(vec![Word {
                text,
                is_foreign: false,
                size,
            }]);
        };
        let is_missing = |letter: &str| letter.chars().any(|scalar| font.glyph_index(scalar) == 0);
        if !self.has_system_text {
            let is_foreign = clusters(text)
                .any(|letter| !letter.starts_with(char::is_whitespace) && is_missing(letter));
            return Some(vec![Word {
                text,
                is_foreign,
                size: own_size(font, text, size),
            }]);
        }
        let mut ranges: Vec<(std::ops::Range<usize>, bool)> = Vec::new();
        for letter in clusters(text) {
            let is_foreign = !letter.is_ascii() && is_missing(letter);
            match ranges.last_mut() {
                Some((range, last))
                    if *last == is_foreign
                        && (!is_foreign || range.len() < LONGEST_FOREIGN_PART) =>
                {
                    range.end += letter.len();
                }
                last => {
                    let start = last.map_or(0, |(range, _)| range.end);
                    ranges.push((start..start + letter.len(), is_foreign));
                }
            }
        }
        let is_styled = |scalar| matches!(scalar, '\u{210E}' | '\u{1D400}'..='\u{1D7FF}');
        let is_mixed =
            ranges.len() > 1 && text.len() <= 2 * LONGEST_FOREIGN_PART && !text.contains(is_styled);
        let whole = is_mixed.then(|| self.ask(RIGHT_TO_LEFT, text, size));
        let mut words = Vec::with_capacity(ranges.len());
        for (range, is_foreign) in ranges {
            let text = &text[range];
            let size = if is_foreign {
                self.ask(TEXT, text, size)
            } else {
                Some(own_size(font, text, size))
            };
            words.push(size.map(|size| Word {
                text,
                is_foreign,
                size,
            }));
        }
        match whole {
            Some(None) => None,
            Some(Some(size)) if size.advance >= 0.0 => Some(vec![Word {
                text,
                is_foreign: true,
                size,
            }]),
            _ => words.into_iter().collect(),
        }
    }

    fn size(&mut self, text: &str, size: f64) -> Option<TextSize> {
        let words = self.split(text, size)?;
        if self.font.is_none() || !self.has_system_text {
            return words.first().map(|word| word.size);
        }
        let (mut advance, mut low, mut high) = (0.0, [f64::INFINITY; 2], [f64::NEG_INFINITY; 2]);
        for Word { size, .. } in words {
            let Bounds {
                x,
                y,
                width,
                height,
            } = size.bounds;
            if width > 0.0 && height > 0.0 {
                let start = [advance + x, y];
                low = [low[0].min(start[0]), low[1].min(start[1])];
                high = [
                    high[0].max(start[0] + width),
                    high[1].max(start[1] + height),
                ];
            }
            advance += size.advance;
        }
        let [width, height] = [high[0] - low[0], high[1] - low[1]];
        let has_ink = width > 0.0 && height > 0.0;
        let [x, y, width, height] = if has_ink {
            [low[0], low[1], width, height]
        } else {
            [0.0; 4]
        };
        self.is_too_large |= ![advance, x, y, width, height]
            .iter()
            .all(|v| v.abs() <= MAXIMUM_SIDE);
        Some(TextSize {
            advance,
            bounds: Bounds {
                x,
                y,
                width,
                height,
            },
        })
    }
}

fn text_size(bytes: &[u8; METRIC_BYTES]) -> Option<TextSize> {
    let values: &[[u8; 8]; 5] = bytes.as_chunks().0.try_into().ok()?;
    let [advance, x, y, width, height] = values.map(f64::from_le_bytes);
    if ![advance, x, y, width, height]
        .iter()
        .all(|v| v.abs() <= MAXIMUM_SIDE)
        || width < 0.0
        || height < 0.0
    {
        return None;
    }
    Some(TextSize {
        advance,
        bounds: Bounds {
            x,
            y,
            width,
            height,
        },
    })
}

fn put(answer: &mut Vec<u8>, kind: u8, values: &[f64]) -> Option<()> {
    if !values.iter().all(|v| v.is_finite())
        || answer.len() + 1 + size_of_val(values) > MAXIMUM_BYTES
    {
        return None;
    }
    answer.push(kind);
    answer.extend(values.iter().flat_map(|value| value.to_le_bytes()));
    Some(())
}

fn put_text(answer: &mut Vec<u8>, text: &str) -> Option<()> {
    if answer.len() + 4 + text.len() > MAXIMUM_BYTES {
        return None;
    }
    answer.extend(u32::try_from(text.len()).ok()?.to_le_bytes());
    answer.extend_from_slice(text.as_bytes());
    Some(())
}

fn unknown_sizes(texts: &[(u8, String, f64)]) -> Option<Vec<u8>> {
    let mut answer = vec![UNKNOWN_SIZES];
    for (kind, text, size) in texts {
        put(&mut answer, *kind, &[*size])?;
        put_text(&mut answer, text)?;
    }
    Some(answer)
}

fn drawing(layout: &Layout, words: &mut Words) -> Option<Vec<u8>> {
    let drawing = layout.drawing.as_ref()?;
    let [width, height] = drawing.canvas;
    if drawing.shapes.len() > MAXIMUM_MARKS {
        return None;
    }
    let mut answer = Vec::with_capacity(41 + drawing.shapes.len() * 48);
    put(
        &mut answer,
        DRAWING,
        &[
            drawing.width,
            drawing.ascent,
            drawing.descent,
            width,
            height,
        ],
    )?;
    let mut places = drawing.text_places.iter();
    for shape in &drawing.shapes {
        match shape {
            Shape::Text {
                text,
                letters,
                size,
                ..
            } => {
                let TextPlace { list, in_list } = places.next()?;
                let text = layout.text.get(text.start as usize..text.end as usize)?;
                let letters = layout
                    .letters
                    .get(letters.start as usize..letters.end as usize)?;
                let is_split =
                    words.font.is_some() && letters.iter().any(|letter| letter.glyph == 0);
                let mut parts = if is_split {
                    words.split(text, *size)?
                } else {
                    Vec::new()
                };
                if !parts.iter().any(|part| part.is_foreign) {
                    put(
                        &mut answer,
                        TEXT,
                        &[*size, list.x, list.y, in_list.x, in_list.y],
                    )?;
                    put_text(&mut answer, text)?;
                    parts.clear();
                }
                let (mut x, y) = (list.x + in_list.x, list.y + in_list.y);
                for part in parts {
                    let kind = if part.is_foreign { FOREIGN } else { TEXT };
                    put(&mut answer, kind, &[*size, 0.0, 0.0, x, y])?;
                    put_text(&mut answer, part.text)?;
                    x += part.size.advance;
                }
            }
            Shape::Sign {
                pieces,
                size,
                stretch,
                at,
            } => {
                put(&mut answer, SIGN, &[*size, *stretch, at.x, at.y])?;
                let pieces = layout
                    .pieces
                    .get(pieces.start as usize..pieces.end as usize)?;
                if pieces.is_empty() || answer.len() + 4 + pieces.len() * 6 > MAXIMUM_BYTES {
                    return None;
                }
                answer.extend(u32::try_from(pieces.len()).ok()?.to_le_bytes());
                for piece in pieces {
                    if !piece.up.is_finite() {
                        return None;
                    }
                    answer.extend(piece.glyph.to_le_bytes());
                    answer.extend(piece.up.to_le_bytes());
                }
            }
            Shape::Line {
                from,
                to,
                thickness,
                has_round_ends,
            } => {
                let kind = if *has_round_ends { ROUND_LINE } else { LINE };
                put(&mut answer, kind, &[from.x, from.y, to.x, to.y, *thickness])?;
            }
        }
    }
    places.next().is_none().then_some(answer)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        (answer.state == 0 && answer.id != 0).then_some(answer.id)
    }

    fn result(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let id = id(answer)?;
        let bytes = find::<Vec<u8>>(id);
        assert!(loom_bridge::loom_bridge_free(id));
        bytes.map(|answer| answer.to_vec())
    }

    fn file() -> Vec<u8> {
        let package = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/SwiftMath");
        std::fs::read(format!(
            "{package}/Sources/SwiftMath/Resources/latinmodern-math.otf"
        ))
        .unwrap()
    }

    fn drawn(font: u64, options: u8, sizes: &[[f64; 5]], latex: &str) -> Option<Vec<u8>> {
        let mut input = vec![options];
        input.extend((sizes.len() as u32).to_le_bytes());
        input.extend(20f64.to_le_bytes());
        input.extend(
            sizes
                .as_flattened()
                .iter()
                .flat_map(|value| value.to_le_bytes()),
        );
        input.extend(latex.bytes());
        result(draw(font, &input))
    }

    fn number(answer: &[u8], at: usize) -> f64 {
        f64::from_le_bytes(answer[at..at + 8].try_into().unwrap())
    }

    #[test]
    fn a_drawing_has_its_size_and_shapes() {
        let font = id(font(0, &file())).unwrap();
        let answer = drawn(font, 0, &[], r"\underline{1}").unwrap();
        assert_eq!(answer.len(), 41 + 46 + 41);
        assert_eq!(
            [number(&answer, 1), number(&answer, 25), number(&answer, 33)],
            [10.0, 10.0, 18.0]
        );
        assert_eq!(
            (answer[0], answer[41], &answer[82..87]),
            (DRAWING, TEXT, &[1, 0, 0, 0, b'1'][..])
        );
        assert_eq!((answer[87], number(&answer, 120)), (LINE, 0.8));
        assert!(drawn(font, 0, &[], r"\frac{1").is_none());
        assert!(drawn(font, 0, &[], r"1\\[4pt]2").is_some());
        assert!(drawn(font, IS_AUTHORING, &[], r"1\\[4pt]2").is_none());
        assert!(loom_bridge::loom_bridge_free(font));
    }

    #[test]
    fn foreign_letters_are_measured_by_the_host() {
        let font = id(font(1, &file())).unwrap();
        let answer = drawn(font, 0, &[], "\\text{\u{436}}").unwrap();
        assert_eq!(
            (answer[0], answer.len(), number(&answer, 2)),
            (UNKNOWN_SIZES, 16, 20.0)
        );
        assert_eq!(&answer[14..], "\u{436}".as_bytes());
        let answer = drawn(font, 0, &[[30.0, 0.0, -5.0, 30.0, 15.0]], "\\text{\u{436}}").unwrap();
        assert_eq!([1, 9, 17].map(|at| number(&answer, at)), [30.0, 10.0, 5.0]);
        assert!(loom_bridge::loom_bridge_free(font));
    }

    #[test]
    fn broken_input_is_refused() {
        assert!(id(font(0, &[0; 100])).is_none());
        assert!(id(font(2, &file())).is_none());
        let font = id(font(0, &file())).unwrap();
        assert!(id(draw(font, &[0; 12])).is_none());
        assert!(id(draw(font, &[0, 255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0])).is_none());
        assert!(id(draw(0, &[0; 14])).is_none());
        let mut input = [0; 14];
        input[5..13].copy_from_slice(&20f64.to_le_bytes());
        input[13] = b'1';
        assert!(result(draw(font, &input)).is_some());
        input[13] = 0xff;
        assert!(id(draw(font, &input)).is_none());
        assert!(loom_bridge::loom_bridge_free(font));
    }

    #[test]
    fn draw_checks_lengths_flags_and_metrics_before_layout() {
        let font = id(font(0, &file())).unwrap();
        let mut input = [0; 14];
        input[13] = b'1';
        for size in [0.0, -1.0, f64::NAN, f64::INFINITY, MAXIMUM_SIDE + 1.0] {
            input[5..13].copy_from_slice(&size.to_le_bytes());
            assert!(id(draw(font, &input)).is_none());
        }
        input[5..13].copy_from_slice(&20f64.to_le_bytes());
        for length in 0..13 {
            assert!(id(draw(font, &input[..length])).is_none());
        }
        for count in [1, MAXIMUM_MARKS as u32 + 1, u32::MAX] {
            input[1..5].copy_from_slice(&count.to_le_bytes());
            assert!(id(draw(font, &input)).is_none());
        }
        assert!(drawn(font, 8, &[], "x").is_none());
        assert!(drawn(font, 0, &[[0.0; 5]], "x").is_none());
        let foreign = r"\text{ж}";
        for index in 0..5 {
            let mut values = [1.0; 5];
            values[index] = f64::NAN;
            assert!(drawn(font, HAS_SYSTEM_TEXT, &[values], foreign).is_none());
        }
        assert!(
            drawn(
                font,
                HAS_SYSTEM_TEXT,
                &[[0.0, 0.0, 0.0, -1.0, 1.0]],
                foreign
            )
            .is_none()
        );
        assert!(drawn(font, HAS_SYSTEM_TEXT, &[[1.0; 5]; 2], foreign).is_none());
        assert!(drawn(font, HAS_SYSTEM_TEXT, &[[1.0; 5]], foreign).is_some());
        assert!(drawn(font, 0, &[], &"{".repeat(65)).is_none());
        assert!(loom_bridge::loom_bridge_free(font));
        assert!(drawn(font, 0, &[], "x").is_none());
    }

    #[test]
    fn new_commands_and_wide_spaces_reach_the_app() {
        let font = id(font(0, &file())).unwrap();
        for latex in [
            r"\int_0^1 x",
            r"\frac{1}{2}",
            r"\underbrace{x+y}_n",
            r"\cancel{x}",
            r"\left(x\middle|y\right)",
            r"\begin{matrix}\hline x\\y\end{matrix}",
            r"x\phantom{y}",
        ] {
            let answer = drawn(font, 0, &[], latex).unwrap();
            assert_eq!(answer[0], DRAWING);
            assert!(answer.len() > 45, "{latex}");
        }
        assert!(drawn(font, 0, &[], r"\left({1\right)").is_none());
        assert_eq!(
            drawn(font, HAS_SYSTEM_TEXT, &[], r"\text{总和}=5").unwrap()[0],
            UNKNOWN_SIZES
        );
        let answer = drawn(font, 0, &[], r"1\hspace{9em}1").unwrap();
        assert_eq!(number(&answer, 1), 200.0);
        assert!(loom_bridge::loom_bridge_free(font));
    }

    fn words(font: &FormulaFont<'static>, text: &str, size: f64) -> (Vec<String>, TextSize) {
        let (mut sizes, mut asked) = (Vec::new(), 1);
        while asked > 0 {
            let mut words = Words {
                font: Some(font),
                has_system_text: true,
                sizes: std::mem::take(&mut sizes).into_iter(),
                known: HashMap::new(),
                unknown: Vec::new(),
                is_too_large: false,
            };
            let total = words.size(text, size);
            let split = words.split(text, size);
            asked = words.unknown.len();
            assert_eq!(
                (split.is_some(), total.is_some(), words.sizes.len()),
                (asked == 0, asked == 0, 0)
            );
            if let Some(split) = split {
                let sign = |word: &Word| if word.is_foreign { "+" } else { "-" };
                return (
                    split
                        .iter()
                        .map(|word| sign(word).to_owned() + word.text)
                        .collect(),
                    total.unwrap(),
                );
            }
            sizes.extend(words.unknown.iter().map(|(kind, text, size)| {
                let is_right_to_left =
                    text.contains(|scalar| matches!(scalar, '\u{590}'..='\u{8FF}'));
                let width = text.chars().count() as f64 * size;
                let advance = if *kind == TEXT || is_right_to_left {
                    width
                } else {
                    -1.0
                };
                TextSize {
                    advance,
                    bounds: Bounds {
                        x: 0.0,
                        y: -size / 4.0,
                        width,
                        height: *size,
                    },
                }
            }));
        }
        unreachable!()
    }

    #[test]
    fn a_foreign_word_is_shaped_in_one_part() {
        let font = FormulaFont::from_owned(file()).unwrap();
        for (text, parts) in [
            ("", &[][..]),
            ("if x, 5 > 0", &["-if x, 5 > 0"]),
            ("да, 5 нет.", &["+да", "-, 5 ", "+нет", "-."]),
            ("مرحبا بك", &["+مرحبا بك"]),
            ("x д y 中文", &["-x ", "+д", "- y ", "+中文"]),
            ("abc אב 25 (x)", &["+abc אב 25 (x)"]),
            ("\u{1D44E}א", &["-\u{1D44E}", "+א"]),
        ] {
            assert_eq!(words(&font, text, 20.0).0, parts, "{text}");
        }
        let long = words(&font, &("д".repeat(300) + " д"), 20.0).0;
        assert_eq!(
            long.iter()
                .map(|part| part.chars().count() - 1)
                .collect::<Vec<_>>(),
            [256, 44, 1, 1]
        );
        let long = words(&font, &("א".repeat(512) + " "), 20.0).0;
        assert_eq!(long.len(), 3);
    }

    #[test]
    fn letters_outside_the_font_have_the_size_of_the_system_text() {
        let font = FormulaFont::from_owned(file()).unwrap();
        for (text, advance, edges) in [
            ("да", 40.0, [0.0, -5.0, 40.0, 15.0]),
            ("((", 15.56, [2.02, -4.96, 14.42, 14.96]),
            ("(д(", 35.56, [2.02, -5.0, 34.42, 15.0]),
            (" ", 6.64, [0.0; 4]),
        ] {
            let TextSize {
                advance: found,
                bounds,
            } = words(&font, text, 20.0).1;
            let found = [
                found,
                bounds.x,
                bounds.y,
                bounds.x + bounds.width,
                bounds.y + bounds.height,
            ];
            let wanted = [advance, edges[0], edges[1], edges[2], edges[3]];
            assert!(
                found
                    .iter()
                    .zip(wanted)
                    .all(|(found, wanted)| (found - wanted).abs() < 1e-9),
                "{text} {found:?}"
            );
        }
    }

    #[test]
    fn a_text_with_foreign_letters_is_drawn_in_parts() {
        let font = id(font(0, &file())).unwrap();
        let marks = |options, sizes: &[[f64; 5]]| {
            let answer = drawn(font, options, sizes, r"\text{(д(}").unwrap();
            let (mut at, mut marks) = (41, Vec::new());
            while answer[0] == DRAWING && at < answer.len() {
                let length = answer[at + 41] as usize;
                let text = str::from_utf8(&answer[at + 45..at + 45 + length])
                    .unwrap()
                    .to_owned();
                marks.push((
                    answer[at],
                    number(&answer, at + 9) + number(&answer, at + 25),
                    text,
                ));
                at += 45 + length;
            }
            marks
        };
        let wanted = [(TEXT, 0.0, "("), (FOREIGN, 7.78, "д"), (TEXT, 27.78, "(")];
        let wanted = wanted.map(|(kind, x, text)| (kind, x, text.to_owned()));
        assert!(marks(HAS_SYSTEM_TEXT, &[]).is_empty());
        let found = drawn(font, HAS_SYSTEM_TEXT, &[], r"\text{(д(}").unwrap();
        assert_eq!(
            (found[1], &found[14..18], found[18]),
            (RIGHT_TO_LEFT, "(д(".as_bytes(), TEXT)
        );
        assert_eq!(
            marks(
                HAS_SYSTEM_TEXT,
                &[[-1.0, 0.0, 0.0, 0.0, 0.0], [20.0, 0.0, -5.0, 20.0, 20.0]]
            ),
            wanted
        );
        let whole = (FOREIGN, 0.0, "(д(".to_owned());
        assert_eq!(
            marks(
                HAS_SYSTEM_TEXT,
                &[[30.0, 0.0, -5.0, 30.0, 20.0], [20.0, 0.0, -5.0, 20.0, 20.0]]
            ),
            std::slice::from_ref(&whole)
        );
        assert_eq!(marks(0, &[]), [whole]);
        let missing_space = drawn(font, 0, &[], "\\text{x\u{3000}}").unwrap();
        assert_eq!((missing_space[0], missing_space[41]), (DRAWING, TEXT));
        assert!(loom_bridge::loom_bridge_free(font));
    }
}

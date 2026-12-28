use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_formulas::{
    Bounds, Font, Layout, MAXIMUM_BYTES, MAXIMUM_SIDE, Mode, Shape, TextPlace, TextSize, lay_out,
    read, read_for_authoring,
};

const MAXIMUM_MARKS: usize = 1 << 16;
const METRIC_BYTES: usize = 5 * size_of::<f64>();
const IS_TEXT: u8 = 1;
const IS_AUTHORING: u8 = 2;
const DRAWING: u8 = 0;
const UNKNOWN_SIZES: u8 = 1;
const TEXT: u8 = 0;
const SIGN: u8 = 1;
const LINE: u8 = 2;
const ROUND_LINE: u8 = 3;

pub fn font(measures_control_points: u64, file: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || match measures_control_points {
            0 => Font::read(file).ok(),
            1 => Font::read_with_control_boxes(file).ok(),
            _ => None,
        },
    )
}

pub fn draw(font: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let font = find::<Font>(font)?;
        let ([options, count @ ..], rest) = input.split_first_chunk::<5>()?;
        let (size, rest) = rest.split_first_chunk()?;
        let size = f64::from_le_bytes(*size);
        let count = usize::try_from(u32::from_le_bytes(*count)).ok()?;
        if options & !(IS_TEXT | IS_AUTHORING) != 0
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
        let layout = lay_out(formula?, &font, size, mode, &sizes);
        match layout.foreign.len() {
            n if n == count => drawing(&layout),
            n if count == 0 && n <= MAXIMUM_MARKS => unknown_sizes(&layout),
            _ => None,
        }
    })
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

fn unknown_sizes(layout: &Layout) -> Option<Vec<u8>> {
    let mut answer = vec![UNKNOWN_SIZES];
    for foreign in &layout.foreign {
        put(&mut answer, TEXT, &[foreign.size])?;
        put_text(
            &mut answer,
            layout
                .text
                .get(foreign.text.start as usize..foreign.text.end as usize)?,
        )?;
    }
    Some(answer)
}

fn drawing(layout: &Layout) -> Option<Vec<u8>> {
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
            Shape::Text { text, size, .. } => {
                let TextPlace { list, in_list } = places.next()?;
                put(
                    &mut answer,
                    TEXT,
                    &[*size, list.x, list.y, in_list.x, in_list.y],
                )?;
                put_text(
                    &mut answer,
                    layout.text.get(text.start as usize..text.end as usize)?,
                )?;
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
        assert!(drawn(font, 4, &[], "x").is_none());
        assert!(drawn(font, 0, &[[0.0; 5]], "x").is_none());
        let foreign = r"\text{ж}";
        for index in 0..5 {
            let mut values = [1.0; 5];
            values[index] = f64::NAN;
            assert!(drawn(font, 0, &[values], foreign).is_none());
        }
        assert!(drawn(font, 0, &[[0.0, 0.0, 0.0, -1.0, 1.0]], foreign).is_none());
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
            drawn(font, 0, &[], r"\text{总和}=5").unwrap()[0],
            UNKNOWN_SIZES
        );
        let answer = drawn(font, 0, &[], r"1\hspace{9em}1").unwrap();
        assert_eq!(number(&answer, 1), 200.0);
        assert!(loom_bridge::loom_bridge_free(font));
    }
}

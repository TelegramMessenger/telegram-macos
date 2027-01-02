use crate::formulas::Typeface;
use loom_bridge::find;
use open_type::{FormulaFont, FormulaOutlineElement};
use path_raster::{Bend, Cap, Contours, Join, Lines, Point, Stroke, area};
use telegram_formula_raster::{Mask, raster_into};

const TOLERANCE: f64 = 0.1;
const MAXIMUM_WORK: usize = 1 << 23;
const MAXIMUM_MARKS: usize = 1 << 16;
const MAXIMUM_CONTOURS: usize = 1 << 20;
const TEXT: u8 = 0;
const SIGN: u8 = 1;
const LINE: u8 = 2;
const ROUND_LINE: u8 = 3;
const MASK: u8 = 4;

pub fn raster(font: u64, input: &[u8], output: &mut [u8]) -> bool {
    find::<Typeface>(font).is_some_and(|font| {
        font.outlines
            .as_ref()
            .is_some_and(|font| painted(font, input, output).is_some())
    })
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(head)
    }

    fn word(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?))
    }

    fn count(&mut self) -> Option<usize> {
        usize::try_from(self.word()?).ok()
    }

    fn integer(&mut self) -> Option<i64> {
        Some(i64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }

    fn numbers<const N: usize>(&mut self) -> Option<[f64; N]> {
        let (words, _) = self.take(N * 8)?.as_chunks::<8>();
        Some(std::array::from_fn(|index| {
            f64::from_le_bytes(words[index])
        }))
    }
}

fn painted(font: &FormulaFont, input: &[u8], output: &mut [u8]) -> Option<()> {
    let mut input = Reader(input);
    let (width, height) = (input.count()?, input.count()?);
    let [scale] = input.numbers()?;
    let mut color = [0.0; 4];
    for component in &mut color {
        *component = f32::from_bits(input.word()?);
    }
    let mut canvas = Canvas {
        font,
        height: height as f64,
        scale,
        contours: Contours::new(),
        masks: Vec::new(),
        lines: Lines::new(),
        outline: Vec::new(),
        steps: 0,
        work: MAXIMUM_WORK,
    };
    let mut count = 0;
    while !input.0.is_empty() {
        canvas.draw(&mut input)?;
        count += 1;
    }
    let Canvas {
        contours,
        masks,
        work,
        ..
    } = canvas;
    (count <= MAXIMUM_MARKS && contours.len() <= MAXIMUM_CONTOURS)
        .then(|| raster_into(width, height, &contours, &masks, color, work, output))?
}

struct Canvas<'a> {
    font: &'a FormulaFont<'a>,
    height: f64,
    scale: f64,
    contours: Contours,
    masks: Vec<Mask<'a>>,
    lines: Lines,
    outline: Vec<FormulaOutlineElement>,
    steps: usize,
    work: usize,
}

impl<'a> Canvas<'a> {
    fn draw(&mut self, input: &mut Reader<'a>) -> Option<()> {
        let units = self.font.units_per_em() as f64;
        match input.take(1)?[0] {
            TEXT => {
                let [size, x, y] = input.numbers()?;
                let length = input.count()?;
                let text = str::from_utf8(input.take(length)?).ok()?;
                let (unit, mut advance) = (size / units, 0);
                for scalar in text.chars() {
                    let glyph = self.font.glyph_index(scalar);
                    let step = self.font.advance(glyph)?;
                    self.glyph(glyph, [x + advance as f64 * unit, y], unit, 1.0)?;
                    advance += step;
                }
                Some(())
            }
            SIGN => {
                let [size, stretch, x, y] = input.numbers()?;
                if !(stretch.is_finite() && stretch > 0.0) {
                    return None;
                }
                for _ in 0..input.count()? {
                    let glyph = u16::from_le_bytes(input.take(2)?.try_into().ok()?);
                    let [right, up] = input.numbers()?;
                    self.glyph(glyph, [x + stretch * right, y + up], size / units, stretch)?;
                }
                Some(())
            }
            kind @ (LINE | ROUND_LINE) => {
                let [from_x, from_y, to_x, to_y, thickness] = input.numbers()?;
                let (from, to) = (self.device([from_x, from_y])?, self.device([to_x, to_y])?);
                let width = thickness * self.scale;
                if !(width.is_finite() && width >= 0.0) {
                    return None;
                }
                self.lines.clear();
                self.lines.start(from);
                self.lines.line(to, false);
                let cap = if kind == ROUND_LINE {
                    Cap::Round
                } else {
                    Cap::Butt
                };
                let mut pieces = Contours::new();
                for line in self.lines.iter() {
                    Stroke::new(width, 10.0, cap, Join::Miter, TOLERANCE).outline(
                        line,
                        self.work / 16,
                        &mut pieces,
                    );
                }
                self.add(&pieces, true)
            }
            MASK => {
                let [x, y] = input.numbers()?;
                let baseline = self.device([x, y])?[1].round();
                if !(f64::from(i32::MIN)..=f64::from(i32::MAX)).contains(&baseline) {
                    return None;
                }
                let (left, top) = (input.integer()?, input.integer()?);
                let (width, height, channels) = (input.count()?, input.count()?, input.count()?);
                let length = input.count()?;
                let bytes = input.take(length)?;
                if !matches!(channels, 1 | 4) {
                    return None;
                }
                self.work = self.work.checked_sub(bytes.len() / 8)?;
                let y = (baseline as i64).checked_add(top)?;
                self.masks.push(Mask {
                    x: left,
                    y,
                    width,
                    height,
                    rgba: channels == 4,
                    bytes,
                });
                Some(())
            }
            _ => None,
        }
    }

    fn device(&self, [x, y]: Point) -> Option<Point> {
        let point = [x * self.scale, self.height - y * self.scale];
        point.iter().all(|value| value.is_finite()).then_some(point)
    }

    fn glyph(&mut self, glyph: u16, origin: Point, unit: f64, stretch: f64) -> Option<()> {
        let is_placed =
            unit.is_finite() && unit > 0.0 && origin.iter().all(|value| value.is_finite());
        if !is_placed
            || !self
                .font
                .outline_into(glyph, &mut self.steps, &mut self.outline)
        {
            return None;
        }
        let mut lines = std::mem::take(&mut self.lines);
        lines.clear();
        let place =
            |[x, y]: Point| self.device([origin[0] + unit * stretch * x, origin[1] + unit * y]);
        for element in &self.outline {
            match *element {
                FormulaOutlineElement::Move(to) => lines.start(place(to)?),
                FormulaOutlineElement::Line(_) if lines.is_empty() => return None,
                FormulaOutlineElement::Line(to) => lines.line(place(to)?, false),
                FormulaOutlineElement::Curve(first, second, to) => {
                    let start = lines.end()?;
                    lines.curve(&Bend::new(
                        start,
                        place(first)?,
                        place(second)?,
                        place(to)?,
                        TOLERANCE,
                    ));
                }
            }
        }
        let is_reversed = lines.contours().iter().map(area).sum::<f64>() > 0.0;
        self.add(lines.contours(), is_reversed)?;
        self.lines = lines;
        Some(())
    }

    fn add(&mut self, contours: &Contours, is_reversed: bool) -> Option<()> {
        self.work = self.work.checked_sub(8 * contours.points().len())?;
        if is_reversed {
            for contour in contours.iter() {
                self.contours.push(contour.iter().rev().copied());
            }
        } else {
            self.contours.append(contours);
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const BLOCK: u16 = 0;

    fn file() -> Vec<u8> {
        let package = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/SwiftMath");
        std::fs::read(format!(
            "{package}/Sources/SwiftMath/Resources/latinmodern-math.otf"
        ))
        .unwrap()
    }

    fn mark(kind: u8, numbers: &[f64], rest: &[u8]) -> Vec<u8> {
        let numbers = numbers.iter().flat_map(|number| number.to_le_bytes());
        [kind]
            .into_iter()
            .chain(numbers)
            .chain(rest.iter().copied())
            .collect()
    }

    fn text(numbers: [f64; 3], text: &str) -> Vec<u8> {
        mark(
            TEXT,
            &numbers,
            &[&(text.len() as u32).to_le_bytes(), text.as_bytes()].concat(),
        )
    }

    fn signs(numbers: [f64; 4], signs: &[(u16, f64, f64)]) -> Vec<u8> {
        let places = signs.iter().flat_map(|(glyph, x, y)| {
            [&glyph.to_le_bytes()[..], &x.to_le_bytes(), &y.to_le_bytes()].concat()
        });
        let count = (signs.len() as u32).to_le_bytes();
        mark(
            SIGN,
            &numbers,
            &count.into_iter().chain(places).collect::<Vec<_>>(),
        )
    }

    fn mask(place: [f64; 2], corner: [i64; 2], size: [u32; 3], bytes: &[u8]) -> Vec<u8> {
        let corner = corner.iter().flat_map(|value| value.to_le_bytes());
        let size = size.iter().flat_map(|value| value.to_le_bytes());
        let length = (bytes.len() as u32).to_le_bytes();
        mark(
            MASK,
            &place,
            &corner
                .chain(size)
                .chain(length)
                .chain(bytes.iter().copied())
                .collect::<Vec<_>>(),
        )
    }

    fn picture(size: [u32; 2], scale: f64, marks: &[Vec<u8>]) -> Vec<u8> {
        let words = size.into_iter().flat_map(u32::to_le_bytes);
        let color = [1f32, 1.0, 1.0, 1.0].into_iter().flat_map(f32::to_le_bytes);
        words
            .chain(scale.to_le_bytes())
            .chain(color)
            .chain(marks.concat())
            .collect()
    }

    fn alphas(
        font: &FormulaFont,
        size: [u32; 2],
        scale: f64,
        marks: &[Vec<u8>],
    ) -> Option<Vec<u8>> {
        let mut pixels = vec![0; (size[0] * size[1] * 4) as usize];
        painted(font, &picture(size, scale, marks), &mut pixels)?;
        Some(pixels.chunks(4).map(|pixel| pixel[3]).collect())
    }

    #[test]
    fn a_sign_has_its_own_offset_and_width() {
        let font = FormulaFont::from_owned(file()).unwrap();
        let bar = font.glyph_index('\u{2015}');
        let bounds = font.metrics_of_glyph(bar, 1.0).bounds;
        let size = 2.0 / bounds.height;
        let (x, y, width) = (bounds.x * size, bounds.y * size, bounds.width * size);
        let stretch = 4.0 / width;
        let pair = signs(
            [size, stretch, 1.0 - x * stretch, -y],
            &[(bar, 0.0, 0.0), (bar, 6.0 / stretch, 1.0)],
        );
        let rule = mark(LINE, &[1.0, 1.0, 5.0, 1.0, 1.0], &[]);
        let found = alphas(&font, [12, 3], 1.0, &[pair, rule]).unwrap();
        for (index, alpha) in found.into_iter().enumerate() {
            let (x, y) = (index % 12, index / 12);
            let is_filled = y > 0 && (1..5).contains(&x) || y < 2 && (7..11).contains(&x);
            assert_eq!(alpha > 127, is_filled, "{x} {y} {alpha}");
        }
    }

    #[test]
    fn letters_stand_where_their_signs_would() {
        let font = FormulaFont::from_owned(file()).unwrap();
        let [first, second] = ['x', '('].map(|letter| font.glyph_index(letter));
        let advance = font.advance(first).unwrap() as f64 / 1000.0 * 20.0;
        let letters = alphas(&font, [60, 50], 2.0, &[text([20.0, 3.0, 7.0], "x(")]).unwrap();
        let placed = signs(
            [20.0, 1.0, 3.0, 7.0],
            &[(first, 0.0, 0.0), (second, advance, 0.0)],
        );
        assert_eq!(
            Some(&letters),
            alphas(&font, [60, 50], 2.0, &[placed]).as_ref()
        );
        assert!(letters.contains(&255));
        assert_eq!(
            alphas(&font, [8, 8], 1.0, &[text([20.0, 1.0, 1.0], "漢")]),
            Some(vec![0; 64])
        );
    }

    #[test]
    fn letters_of_the_system_stand_on_the_line() {
        let font = FormulaFont::from_owned(file()).unwrap();
        let rows = |marks: &[Vec<u8>]| {
            let found = alphas(&font, [4, 4], 1.0, marks).unwrap();
            found
                .chunks(4)
                .map(|row| row.iter().map(|&alpha| alpha / 85).sum::<u8>())
                .collect::<Vec<_>>()
        };
        let (full, pale) = ([255; 4], [85, 0, 0, 85]);
        assert_eq!(
            rows(&[mask([0.0, 1.0], [1, -2], [2, 2, 1], &full)]),
            [0, 6, 6, 0]
        );
        assert_eq!(
            rows(&[mask([0.0, 1.4], [3, -1], [2, 2, 1], &full)]),
            [0, 0, 3, 3]
        );
        assert_eq!(
            rows(&[mask([0.0, 1.5], [-1, -1], [2, 2, 1], &full)]),
            [0, 0, 3, 3]
        );
        assert_eq!(
            rows(&[mask([0.0, 1.0], [0, 0], [1, 1, 4], &pale)]),
            [0, 0, 0, 1]
        );
    }

    #[test]
    fn a_broken_picture_is_not_drawn() {
        let font = FormulaFont::from_owned(file()).unwrap();
        let marks = [
            text([20.0, 1.0, 2.0], "1漢"),
            signs([20.0, 1.0, 1.0, 1.0], &[(BLOCK, 0.0, 0.0)]),
            mark(ROUND_LINE, &[0.0, 0.0, 3.0, 3.0, 1.0], &[]),
            mask([0.0, 1.0], [0, 0], [1, 1, 1], &[255]),
        ];
        let whole = picture([4, 4], 1.0, &marks);
        let is_drawn = |input: &[u8]| painted(&font, input, &mut [0; 64]).is_some();
        assert!(is_drawn(&whole) && !is_drawn(&[&whole[..], &[0]].concat()));
        let ends = (0..=marks.len())
            .map(|count| picture([4, 4], 1.0, &marks[..count]).len())
            .collect::<Vec<_>>();
        assert!((0..whole.len()).all(|end| is_drawn(&whole[..end]) == ends.contains(&end)));
        assert!(painted(&font, &whole, &mut [0; 60]).is_none());
        let broken = [
            text([f64::INFINITY, 0.0, 0.0], "x"),
            text([0.0, 0.0, 0.0], "x"),
            text([1.0, f64::NAN, 0.0], "x"),
            signs([1.0, 0.0, 0.0, 0.0], &[]),
            signs([1.0, 1.0, 0.0, 0.0], &[(u16::MAX, 0.0, 0.0)]),
            mark(LINE, &[0.0, 0.0, f64::NAN, 2.0, 1.0], &[]),
            mark(LINE, &[0.0, 0.0, 1.0, 2.0, -1.0], &[]),
            mark(LINE, &[0.0, 0.0, 1.0, 2.0, f64::NAN], &[]),
            mask([0.0, 1e300], [0, 0], [1, 1, 1], &[255]),
            mask([0.0, 0.0], [0, 0], [1, 1, 2], &[255; 2]),
            mask([0.0, 0.0], [0, 0], [1, 2, 1], &[255]),
            mask([0.0, 0.0], [0, i64::MAX], [1, 1, 1], &[255]),
            mark(5, &[0.0; 5], &[]),
        ];
        for (index, broken) in broken.into_iter().enumerate() {
            assert!(!is_drawn(&picture([4, 4], 1.0, &[broken])), "{index}");
        }
        for scale in [0.0, f64::NAN] {
            assert!(!is_drawn(&picture(
                [4, 4],
                scale,
                &[text([1.0, f64::INFINITY, 0.0], "x")]
            )));
        }
    }

    #[test]
    fn a_picture_has_a_limit_of_work() {
        let font = FormulaFont::from_owned(file()).unwrap();
        let sum = font.glyph_index('\u{2211}');
        let drawn = |count: usize| {
            alphas(
                &font,
                [1, 1],
                1.0,
                &[signs([1e4, 1.0, 9.0, 9.0], &vec![(sum, 0.0, 0.0); count])],
            )
        };
        assert!(drawn(1 << 10).is_some());
        assert!(drawn(1 << 17).is_none());
        let letters = vec![mask([0.0, 0.0], [5, 5], [1 << 12, 1 << 12, 1], &vec![0; 1 << 24]); 5];
        assert!(alphas(&font, [1, 1], 1.0, &letters[..4]).is_some());
        assert!(alphas(&font, [1, 1], 1.0, &letters).is_none());
        let sign = signs([1.0, 1.0, 9.0, 9.0], &[(sum, 0.0, 0.0)]);
        let marks = [&letters[..4], &[sign]].concat();
        assert!(alphas(&font, [1, 1], 1.0, &marks[3..]).is_some());
        assert!(alphas(&font, [1, 1], 1.0, &marks).is_none());
    }
}

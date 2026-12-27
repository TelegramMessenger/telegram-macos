use super::words::{Kind, Name};
use crate::number::{Reach, larger, pixels, starts_number};
use crate::scan::{byte, find_byte, is_separator};
use path_raster::Point;

pub struct ClipShape {
    pub kind: Kind,
    pub attributes: Vec<(Name, String)>,
    pub is_even_odd: bool,
}

struct Reader {
    low: Point,
    size: Point,
    font_size: f32,
}

type Word<'a> = &'a [u8];

impl ClipShape {
    pub fn parse(text: &[u8], low: Point, high: Point, font_size: f32) -> Option<Self> {
        let open = find_byte(text, 0, b'(')?;
        let end = text.iter().rposition(|&byte| byte == b')').filter(|&end| open < end)?;
        let words: Vec<Word> =
            text[open + 1..end].split(|&byte| is_separator(byte)).filter(|word| !word.is_empty()).collect();
        let reader = Reader { low, size: [high[0] - low[0], high[1] - low[1]], font_size };
        match text[..open].to_ascii_lowercase().as_slice() {
            b"circle" => reader.oval(&words, true),
            b"ellipse" => reader.oval(&words, false),
            b"inset" => reader.inset(&words),
            b"polygon" => reader.polygon(&words),
            _ => None,
        }
    }

    fn new(kind: Kind, attributes: impl IntoIterator<Item = (Name, f64)>) -> Self {
        let attributes = attributes.into_iter().map(|(name, value)| (name, described(value))).collect();
        Self { kind, attributes, is_even_odd: false }
    }
}

fn is(word: Word, name: &[u8]) -> bool {
    word.eq_ignore_ascii_case(name)
}

fn split<'a, 'b>(words: &'b [Word<'a>], name: &[u8]) -> (&'b [Word<'a>], &'b [Word<'a>]) {
    let place = words.iter().position(|word| is(word, name)).unwrap_or(words.len());
    (&words[..place], words.get(place + 1..).unwrap_or_default())
}

impl Reader {
    fn value(&self, word: Word, whole: f64) -> Option<f64> {
        if !starts_number(byte(word, 0)) {
            return None;
        }
        Some(f64::from(pixels(word, self.font_size, Reach::of(whole as f32)))).filter(|value| value.is_finite())
    }

    fn place(&self, word: Word, names: [&[u8]; 3], whole: f64) -> Option<f64> {
        match names.iter().position(|name| is(word, name)) {
            Some(index) => Some(whole * index as f64 / 2.0),
            None => self.value(word, whole),
        }
    }

    fn radius(&self, word: Option<&Word>, gaps: &[f64], whole: f64) -> Option<f64> {
        let word = word.copied().unwrap_or(b"closest-side");
        if is(word, b"closest-side") {
            gaps.iter().copied().reduce(|least, gap| if gap < least { gap } else { least })
        } else if is(word, b"farthest-side") {
            gaps.iter().copied().reduce(|most, gap| if most < gap { gap } else { most })
        } else {
            self.value(word, whole).filter(|&radius| radius >= 0.0)
        }
    }

    fn oval(&self, words: &[Word], is_round: bool) -> Option<ClipShape> {
        const COLUMNS: [&[u8]; 3] = [b"left", b"center", b"right"];
        const ROWS: [&[u8]; 3] = [b"top", b"center", b"bottom"];
        let (sizes, spot) = split(words, b"at");
        let (mut column, mut row) = match *spot {
            [] => (COLUMNS[1], ROWS[1]),
            [column] => (column, ROWS[1]),
            [column, row] => (column, row),
            _ => return None,
        };
        if !sizes.is_empty() && sizes.len() != if is_round { 1 } else { 2 } {
            return None;
        }
        if ROWS.iter().any(|name| is(column, name)) && COLUMNS.iter().any(|name| is(row, name)) {
            (column, row) = (row, column);
        }
        let [width, height] = self.size;
        let x = self.place(column, COLUMNS, width)?;
        let y = self.place(row, ROWS, height)?;
        let gaps = [x.abs(), (width - x).abs(), y.abs(), (height - y).abs()];
        let (wide, high) = if is_round {
            let radius = self.radius(sizes.first(), &gaps, ((width * width + height * height) / 2.0).sqrt())?;
            (radius, radius)
        } else {
            (self.radius(sizes.first(), &gaps[..2], width)?, self.radius(sizes.last(), &gaps[2..], height)?)
        };
        let [left, top] = self.low;
        let values = [(Name::Cx, left + x), (Name::Cy, top + y), (Name::Rx, wide), (Name::Ry, high)];
        Some(ClipShape::new(Kind::Ellipse, values))
    }

    fn inset(&self, words: &[Word]) -> Option<ClipShape> {
        let (gaps, round) = split(words, b"round");
        let [top, right, bottom, left] = match *gaps {
            [all] => [all; 4],
            [ends, sides] => [ends, sides, ends, sides],
            [top, sides, bottom] => [top, sides, bottom, sides],
            [top, right, bottom, left] => [top, right, bottom, left],
            _ => return None,
        };
        let [width, height] = self.size;
        let (top, right) = (self.value(top, height)?, self.value(right, width)?);
        let (bottom, left) = (self.value(bottom, height)?, self.value(left, width)?);
        let radius = |whole| round.first().and_then(|word| self.value(word, whole)).unwrap_or(0.0);
        let values = [
            (Name::X, self.low[0] + left),
            (Name::Y, self.low[1] + top),
            (Name::Width, larger(0.0, width - left - right)),
            (Name::Height, larger(0.0, height - top - bottom)),
            (Name::Rx, radius(width)),
            (Name::Ry, radius(height)),
        ];
        Some(ClipShape::new(Kind::Rect, values))
    }

    fn polygon(&self, words: &[Word]) -> Option<ClipShape> {
        let rule = words.first().filter(|word| is(word, b"nonzero") || is(word, b"evenodd"));
        let words = &words[usize::from(rule.is_some())..];
        if words.is_empty() || !words.len().is_multiple_of(2) {
            return None;
        }
        let point = |(index, word): (usize, &Word)| {
            let axis = index % 2;
            Some(described(self.value(word, self.size[axis])? + self.low[axis]))
        };
        let points = words.iter().enumerate().map(point).collect::<Option<Vec<String>>>()?.join(" ");
        let is_even_odd = rule.is_some_and(|rule| is(rule, b"evenodd"));
        Some(ClipShape { kind: Kind::Polygon, attributes: vec![(Name::Points, points)], is_even_odd })
    }
}

fn described(value: f64) -> String {
    let text = format!("{value:?}");
    let Some((digits, power)) = text.split_once('e') else {
        return text;
    };
    let (sign, power) = power.strip_prefix('-').map_or(('+', power), |power| ('-', power));
    format!("{digits}e{sign}{power:0>2}")
}

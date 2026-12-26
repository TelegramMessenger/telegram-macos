pub const HEADER: usize = 8;
const MOST: f32 = 1_000_000.0;

pub const FILL_STYLE: u8 = 1;
pub const STROKE_STYLE: u8 = 2;
pub const BEGIN_PATH: u8 = 3;
pub const MOVE: u8 = 4;
pub const LINE: u8 = 5;
pub const CURVE: u8 = 6;
pub const CLOSE: u8 = 7;
pub const EVEN_ODD_FILL: u8 = 8;
pub const FILL: u8 = 9;
pub const STROKE: u8 = 10;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Command {
    FillStyle(u8),
    StrokeStyle { opacity: u8, miter_limit: f32, width: f32, cap: u8, join: u8 },
    BeginPath,
    Move([f32; 2]),
    Line([f32; 2]),
    Curve([f32; 6]),
    Close,
    EvenOddFill,
    Fill,
    Stroke,
}

pub struct Playback<'a> {
    pub width: i32,
    pub height: i32,
    rest: &'a [u8],
}

impl<'a> Playback<'a> {
    pub fn new(data: &'a [u8]) -> Option<Self> {
        let (header, rest) = data.split_first_chunk::<HEADER>()?;
        let [a, b, c, d, e, f, g, h] = *header;
        let width = i32::from_le_bytes([a, b, c, d]);
        let height = i32::from_le_bytes([e, f, g, h]);
        (width > 0 && height > 0).then_some(Self { width, height, rest })
    }

    pub fn is_at_end(&self) -> bool {
        self.rest.is_empty()
    }

    fn skip_curves(&mut self, most: f32) {
        while let Some(([CURVE, curve @ ..], rest)) = self.rest.split_first_chunk::<25>()
            && are_within(curve.as_chunks().0, most)
        {
            self.rest = rest;
        }
    }

    fn next_within(&mut self, most: f32) -> Option<Command> {
        let (&operation, rest) = self.rest.split_first()?;
        let (command, rest) = match operation {
            FILL_STYLE => {
                let (&opacity, rest) = rest.split_first()?;
                (Command::FillStyle(opacity), rest)
            }
            STROKE_STYLE => {
                let (&[opacity, a, b, c, d, e, f, g, h, cap, join], rest) = rest.split_first_chunk()?;
                if cap > 2 || join > 2 {
                    return None;
                }
                let [miter_limit, width] = scalars([[a, b, c, d], [e, f, g, h]], most)?;
                let command = Command::StrokeStyle { opacity, miter_limit, width, cap, join };
                (command, rest)
            }
            MOVE => point(rest, most).map(|(point, rest)| (Command::Move(point), rest))?,
            LINE => point(rest, most).map(|(point, rest)| (Command::Line(point), rest))?,
            CURVE => point(rest, most).map(|(curve, rest)| (Command::Curve(curve), rest))?,
            BEGIN_PATH => (Command::BeginPath, rest),
            CLOSE => (Command::Close, rest),
            EVEN_ODD_FILL => (Command::EvenOddFill, rest),
            FILL => (Command::Fill, rest),
            STROKE => (Command::Stroke, rest),
            _ => return None,
        };
        self.rest = rest;
        Some(command)
    }
}

impl Iterator for Playback<'_> {
    type Item = Command;

    fn next(&mut self) -> Option<Command> {
        self.next_within(f32::MAX)
    }
}

fn is_within(value: [u8; 4], most: f32) -> bool {
    i32::from_le_bytes(value) & i32::MAX <= most.to_bits() as i32
}

fn are_within(values: &[[u8; 4]], most: f32) -> bool {
    values.iter().fold(true, |are_within, &value| are_within & is_within(value, most))
}

fn scalars<const COUNT: usize>(bytes: [[u8; 4]; COUNT], most: f32) -> Option<[f32; COUNT]> {
    are_within(&bytes, most).then(|| bytes.map(f32::from_le_bytes))
}

fn point<const COUNT: usize>(bytes: &[u8], most: f32) -> Option<([f32; COUNT], &[u8])> {
    let (words, _) = bytes.as_chunks::<4>();
    let values = scalars(*words.first_chunk::<COUNT>()?, most)?;
    Some((values, &bytes[COUNT * 4..]))
}

pub fn prepared_size(data: &[u8]) -> Option<(i32, i32)> {
    let mut playback = Playback::new(data)?;
    while !playback.is_at_end() {
        playback.skip_curves(MOST);
        if !playback.is_at_end() {
            playback.next_within(MOST)?;
        }
    }
    Some((playback.width, playback.height))
}

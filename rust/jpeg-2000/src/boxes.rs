use crate::codestream::{Input, MOST_COMPONENTS};

const START: [u8; 4] = [0xff, 0x4f, 0xff, 0x51];

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Kind {
    Gray,
    Rgb,
    Ycc,
    Cmyk,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Use {
    Color(usize),
    Opacity { premultiplied: bool },
    Other,
}

pub(crate) struct Palette {
    pub depths: Vec<u32>,
    pub values: Vec<u16>,
}

#[derive(Default)]
pub(crate) struct Container<'a> {
    pub kind: Option<Kind>,
    pub palette: Option<Palette>,
    pub channels: Vec<(usize, Option<usize>)>,
    pub uses: Vec<(usize, Use)>,
    stream: Option<&'a [u8]>,
}

impl<'a> Container<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<(Self, &'a [u8])> {
        let mut container = Self::default();
        if !bytes.starts_with(&START) {
            container.boxes(bytes, 0);
        }
        let stream = container.stream.or_else(|| {
            let at = bytes.windows(4).position(|w| w == START)?;
            Some(&bytes[at..])
        })?;
        Some((container, stream))
    }

    fn boxes(&mut self, bytes: &'a [u8], depth: usize) {
        let mut input = Input(bytes);
        while self.stream.is_none()
            && let Some((kind, body)) = next(&mut input)
        {
            match &kind {
                b"jp2h" if depth == 0 => self.boxes(body, 1),
                b"jp2c" if depth == 0 => self.stream = Some(body),
                b"colr" if depth == 1 && self.kind.is_none() => self.kind = color(body),
                b"pclr" if depth == 1 && self.palette.is_none() => self.palette = palette(body),
                b"cmap" if depth == 1 && self.channels.is_empty() => {
                    self.channels = body
                        .as_chunks::<4>()
                        .0
                        .iter()
                        .take(MOST_COMPONENTS)
                        .map(|&[high, low, mapped, column]| {
                            (usize::from(u16::from_be_bytes([high, low])), (mapped == 1).then_some(column.into()))
                        })
                        .collect();
                }
                b"cdef" if depth == 1 && self.uses.is_empty() => self.uses = uses(body),
                _ => {}
            }
        }
    }
}

fn next<'a>(input: &mut Input<'a>) -> Option<([u8; 4], &'a [u8])> {
    let size = input.long()? as usize;
    let kind = input.array::<4>()?;
    let left = input.0.len();
    let size = match size {
        0 => left,
        1 => usize::try_from(u64::from(input.long()?) << 32 | u64::from(input.long()?)).ok()?.checked_sub(16)?,
        _ => size.checked_sub(8)?,
    };
    let size = size.min(input.0.len());
    Some((kind, input.take(size)?))
}

fn color(body: &[u8]) -> Option<Kind> {
    if *body.first()? != 1 {
        return None;
    }
    match Input(body.get(3..)?).long()? {
        12 => Some(Kind::Cmyk),
        16 => Some(Kind::Rgb),
        17 => Some(Kind::Gray),
        18 => Some(Kind::Ycc),
        _ => None,
    }
}

fn palette(body: &[u8]) -> Option<Palette> {
    let mut input = Input(body);
    let count = usize::from(input.word()?);
    let columns = usize::from(input.byte()?);
    if !(1..=1024).contains(&count) || columns == 0 {
        return None;
    }
    let depths: Vec<_> = input.take(columns)?.iter().map(|&b| u32::from(b & 127) + 1).collect();
    if depths.iter().any(|&depth| depth > 16) {
        return None;
    }
    let mut values = Vec::with_capacity(count * columns);
    for _ in 0..count {
        for &depth in &depths {
            values.push(if depth > 8 { input.word()? } else { input.byte()?.into() });
        }
    }
    Some(Palette { depths, values })
}

fn uses(body: &[u8]) -> Vec<(usize, Use)> {
    let words = |entry: &[u8; 6]| [0, 2, 4].map(|i| u16::from_be_bytes([entry[i], entry[i + 1]]));
    body.get(2..)
        .unwrap_or_default()
        .as_chunks::<6>()
        .0
        .iter()
        .take(MOST_COMPONENTS)
        .map(words)
        .map(|[channel, kind, target]| {
            let used = match (kind, target) {
                (0, 1..=0xfffe) => Use::Color(usize::from(target) - 1),
                (0, _) => Use::Color(channel.into()),
                (1 | 2, 0) => Use::Opacity { premultiplied: kind == 2 },
                _ => Use::Other,
            };
            (channel.into(), used)
        })
        .collect()
}

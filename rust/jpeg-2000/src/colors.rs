use crate::{
    Limits, Options,
    boxes::{Container, Kind, Use},
    codestream::Codestream,
    threads::each,
    tile::{Plane, threads},
};

const BAND: usize = 32;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Colors {
    Gray,
    Rgb,
    Cmyk,
}

pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub channels: usize,
    pub colors: Option<Colors>,
    pub samples: Vec<u8>,
    pub opacity: Option<Vec<u8>>,
    pub premultiplied: bool,
}

struct Channel<'a> {
    plane: &'a Plane,
    levels: Vec<u8>,
}

impl Channel<'_> {
    fn write(&self, (x, y): (usize, usize), (width, height): (usize, usize), output: &mut [u8], step: usize) {
        let area = self.plane.area;
        let (wide, high) = (area.width(), area.height());
        if wide * high == 0 {
            return;
        }
        let row = &self.plane.samples[y * high / height * wide..][..wide];
        let level = |value: u16| self.levels.get(usize::from(value)).copied().unwrap_or(255);
        let output = output.iter_mut().skip(x).step_by(step);
        if wide == width {
            output.zip(row).for_each(|(out, &value)| *out = level(value));
        } else {
            output.enumerate().for_each(|(x, out)| *out = level(row[x * wide / width]));
        }
    }
}

fn scaled(value: usize, depth: u32) -> u8 {
    let most = (1 << depth) - 1;
    ((value.min(most) * 255 + most / 2) / most) as u8
}

fn rgb(pixel: &mut [u8]) {
    if let [y, u, v] = pixel {
        let (luma, blue, red) = (f32::from(*y), f32::from(*u) - 128., f32::from(*v) - 128.);
        *y = (luma + 1.402 * red + 0.5) as u8;
        *u = (luma - 0.344_136 * blue - 0.714_136 * red + 0.5) as u8;
        *v = (luma + 1.772 * blue + 0.5) as u8;
    }
}

pub(crate) fn picture(
    stream: &Codestream<'_>,
    container: &Container<'_>,
    halvings: usize,
    options: Options,
    planes: Vec<Plane>,
    limits: &mut impl Limits,
) -> Option<Picture> {
    let size = stream.size(halvings);
    let count = size.0.checked_mul(size.1)?;
    let palette = container.palette.as_ref().filter(|_| !options.indices && !container.channels.is_empty());
    let channel = |index: usize, column: Option<usize>| {
        let depth = stream.components.get(index)?.depth.min(16);
        let levels = match (palette, column) {
            (Some(palette), Some(column)) => {
                let depth = *palette.depths.get(column)?;
                let values = palette.values.iter().skip(column).step_by(palette.depths.len());
                values.map(|&value| scaled(value.into(), depth)).collect()
            }
            _ if options.indices => (0..256.min(1 << depth)).map(|value| value as u8).collect(),
            _ => (0..1 << depth).map(|value| scaled(value, depth)).collect(),
        };
        Some(Channel { plane: planes.get(index)?, levels })
    };
    let channels = if palette.is_some() {
        container.channels.iter().map(|&(index, column)| channel(index, column)).collect::<Option<Vec<_>>>()?
    } else {
        (0..planes.len()).map(|index| channel(index, None)).collect::<Option<Vec<_>>>()?
    };
    let mut colors = Vec::new();
    let mut opacity = None;
    for (index, channel) in channels.iter().enumerate() {
        match container.uses.iter().find(|used| used.0 == index).map_or(Use::Color(index), |used| used.1) {
            Use::Color(place) => colors.push((place, channel)),
            Use::Opacity { premultiplied } => opacity = opacity.or(Some((channel, premultiplied))),
            Use::Other => {}
        }
    }
    colors.sort_by_key(|&(place, _)| place);
    let subsampled = |index: usize| planes[index].area.width() < size.0;
    let guessed = colors.len() == 3 && planes.len() >= 3 && palette.is_none() && !subsampled(0) && subsampled(1);
    let kind = container.kind.filter(|&kind| colors.len() >= needed(kind)).or(match colors.len() {
        1 | 2 => Some(Kind::Gray),
        3 if guessed && subsampled(2) => Some(Kind::Ycc),
        3 => Some(Kind::Rgb),
        4 => Some(Kind::Cmyk),
        _ => None,
    });
    let own = kind.map_or(colors.len(), needed);
    let wanted = options.channels.filter(|&wanted| wanted > 0 && wanted <= colors.len());
    colors.truncate(wanted.unwrap_or(own));
    let step = colors.len();
    if step == 0 {
        return None;
    }
    let bytes = count.checked_mul(step + usize::from(opacity.is_some()))?;
    let held = planes.iter().map(|plane| plane.samples.len() * 2).sum::<usize>();
    if !limits.hold(held + bytes) || !limits.spend(bytes) {
        return None;
    }
    let mixed = kind == Some(Kind::Ycc) && step == 3 && !options.indices;
    let write = |channels: &[&Channel<'_>], mixed: bool| {
        let step = channels.len();
        let mut samples = vec![0; count * step];
        let bands = samples.chunks_mut(size.0 * step * BAND).enumerate();
        each(bands, threads(count * step, 1 << 18), || {}, |(band, output)| {
            for (row, output) in output.chunks_exact_mut(size.0 * step).enumerate() {
                for (x, channel) in channels.iter().enumerate() {
                    channel.write((x, band * BAND + row), size, output, step);
                }
                if mixed {
                    output.chunks_exact_mut(3).for_each(rgb);
                }
            }
        });
        samples
    };
    let colors: Vec<_> = colors.into_iter().map(|(_, channel)| channel).collect();
    Some(Picture {
        width: size.0,
        height: size.1,
        channels: step,
        colors: kind.filter(|&kind| needed(kind) == step).map(|kind| match kind {
            Kind::Gray => Colors::Gray,
            Kind::Rgb | Kind::Ycc => Colors::Rgb,
            Kind::Cmyk => Colors::Cmyk,
        }),
        samples: write(&colors, mixed),
        opacity: opacity.map(|(channel, _)| write(&[channel], false)),
        premultiplied: opacity.is_some_and(|(_, premultiplied)| premultiplied),
    })
}

fn needed(kind: Kind) -> usize {
    match kind {
        Kind::Gray => 1,
        Kind::Rgb | Kind::Ycc => 3,
        Kind::Cmyk => 4,
    }
}

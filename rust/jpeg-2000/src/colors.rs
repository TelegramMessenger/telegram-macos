use crate::{
    Limits, Options,
    boxes::{Container, Kind, Use},
    codestream::Codestream,
    threads::each,
    tile::{Plane, threads},
    wavelet::Wave,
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

enum Levels {
    Table(Vec<u8>),
    Index(usize),
    Scaled { most: u32, half: u32 },
}

struct Channel<'a> {
    plane: &'a Plane,
    levels: Levels,
}

fn write_row(
    row: &[u16],
    wide: usize,
    width: usize,
    x: usize,
    output: &mut [u8],
    step: usize,
    level: impl Fn(u16) -> u8,
) {
    let output = output.iter_mut().skip(x).step_by(step);
    if wide == width {
        output.zip(row).for_each(|(out, &value)| *out = level(value));
    } else {
        output.enumerate().for_each(|(x, out)| *out = level(row[x * wide / width]));
    }
}

impl Channel<'_> {
    fn write(&self, (x, y): (usize, usize), (width, height): (usize, usize), output: &mut [u8], step: usize) {
        let area = self.plane.area;
        let (wide, high) = (area.width(), area.height());
        if wide * high == 0 {
            return;
        }
        let row = &self.plane.samples[y * high / height * wide..][..wide];
        match &self.levels {
            Levels::Table(table) => write_row(row, wide, width, x, output, step, |value| {
                table.get(usize::from(value)).copied().unwrap_or(255)
            }),
            &Levels::Index(limit) => {
                write_row(
                    row,
                    wide,
                    width,
                    x,
                    output,
                    step,
                    |value| {
                        if usize::from(value) < limit { value as u8 } else { 255 }
                    },
                )
            }
            &Levels::Scaled { most, half } => write_row(row, wide, width, x, output, step, |value| {
                ((u32::from(value).min(most) * 255 + half) / most) as u8
            }),
        }
    }
}

fn scaled(value: usize, depth: u32) -> u8 {
    let most = (1 << depth) - 1;
    ((value.min(most) * 255 + most / 2) / most) as u8
}

fn rgb(pixel: &mut [u8; 3]) {
    let [luma, blue, red] = pixel.map(f32::from);
    *pixel = f32::mix([luma, blue - 128., red - 128.]).map(|value| (value + 0.5) as u8);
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
    let count = size.0.checked_mul(size.1).filter(|&count| count > 0)?;
    let palette = container.palette.as_ref().filter(|_| !options.indices && !container.channels.is_empty());
    let channel = |index: usize, column: Option<usize>| {
        let depth = stream.components.get(index)?.depth.min(16);
        let plane = planes.get(index)?;
        let levels = match (palette, column) {
            (Some(palette), Some(column)) => {
                let depth = *palette.depths.get(column)?;
                let values = palette.values.iter().skip(column).step_by(palette.depths.len());
                Levels::Table(values.map(|&value| scaled(value.into(), depth)).collect())
            }
            _ if options.indices => Levels::Index(256.min(1 << depth)),
            _ if depth == 8 => Levels::Index(256),
            _ if plane.samples.len() < (1 << depth) => {
                let most = (1u32 << depth) - 1;
                Levels::Scaled { most, half: most / 2 }
            }
            _ => Levels::Table((0..1 << depth).map(|value| scaled(value, depth)).collect()),
        };
        Some(Channel { plane, levels })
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
        each(
            bands,
            threads(count * step, 1 << 18),
            || {},
            |(band, output)| {
                for (row, output) in output.chunks_exact_mut(size.0 * step).enumerate() {
                    for (x, channel) in channels.iter().enumerate() {
                        channel.write((x, band * BAND + row), size, output, step);
                    }
                    if mixed {
                        output.as_chunks_mut().0.iter_mut().for_each(rgb);
                    }
                }
            },
        );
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn direct_levels_match_table_for_all_depths_and_samples() {
        for depth in 1..=16u32 {
            let scaled_table: Vec<u8> = (0..1 << depth).map(|value| scaled(value, depth)).collect();
            let most = (1u32 << depth) - 1;
            let direct = Levels::Scaled { most, half: most / 2 };
            let index_limit = 256.min(1 << depth);
            let index_table: Vec<u8> = (0..index_limit).map(|value| value as u8).collect();
            let index_direct = Levels::Index(index_limit);
            let mut row = [0u16; 256];
            let mut expected = [0u8; 256];
            let mut actual = [0u8; 256];
            for chunk in 0..256u32 {
                for i in 0..256u32 {
                    row[i as usize] = (chunk * 256 + i) as u16;
                }
                write_row(&row, 256, 256, 0, &mut expected, 1, |v| {
                    scaled_table.get(usize::from(v)).copied().unwrap_or(255)
                });
                match &direct {
                    &Levels::Scaled { most, half } => {
                        write_row(&row, 256, 256, 0, &mut actual, 1, |v| {
                            ((u32::from(v).min(most) * 255 + half) / most) as u8
                        });
                    }
                    _ => unreachable!(),
                }
                assert_eq!(actual, expected, "scaled depth {depth} chunk {chunk}");
                if depth == 8 {
                    write_row(&row, 256, 256, 0, &mut actual, 1, |v| if usize::from(v) < 256 { v as u8 } else { 255 });
                    assert_eq!(actual, expected, "byte depth 8 chunk {chunk}");
                }
                write_row(&row, 256, 256, 0, &mut expected, 1, |v| {
                    index_table.get(usize::from(v)).copied().unwrap_or(255)
                });
                match &index_direct {
                    &Levels::Index(limit) => {
                        write_row(&row, 256, 256, 0, &mut actual, 1, |v| {
                            if usize::from(v) < limit { v as u8 } else { 255 }
                        });
                    }
                    _ => unreachable!(),
                }
                assert_eq!(actual, expected, "index depth {depth} chunk {chunk}");
            }
        }
    }
}

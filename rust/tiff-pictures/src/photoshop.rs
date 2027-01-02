use crate::canvas::{Plan, Size, turned};
use crate::directory::{Directory, FileBytes, Tag};
use crate::host::Host;
use crate::lab::{Lab, LabEncoding};
use crate::limits::{MAXIMUM_RAW_BYTES, PROFILE_BYTES, SPARE_BYTES, is_valid_source};
use crate::pack_bits::PackBitsReader;
use crate::paint::{Blend, Colors, PackedTones, Painter, opaque};
use crate::poll::Poll;
use crate::prediction::{undo_float, undo_integers};
use crate::profile::{Profile, Reader, ink_table};
use crate::table::{Levels, Table};
use crate::unpack::{Kind, Values, unpack_bytes, unpack_words};
use std::ops::Range;

const MOST_CHANNELS: usize = 56;
const PALETTE_BYTES: usize = 768;
const ROW_PIXEL_BYTES: usize = 64;
const POLL_ROWS: usize = 32;

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Bitmap,
    Gray,
    Indexed,
    Rgb,
    Cmyk,
    Duotone,
    Lab,
}

impl Mode {
    fn new(number: usize) -> Option<Self> {
        Some(match number {
            0 => Self::Bitmap,
            1 => Self::Gray,
            2 => Self::Indexed,
            3 => Self::Rgb,
            4 => Self::Cmyk,
            8 => Self::Duotone,
            9 => Self::Lab,
            _ => return None,
        })
    }

    fn channels(self) -> usize {
        match self {
            Self::Cmyk => 4,
            Self::Rgb | Self::Lab => 3,
            _ => 1,
        }
    }

    fn depths(self) -> &'static [usize] {
        match self {
            Self::Bitmap => &[1],
            Self::Indexed | Self::Duotone => &[8],
            Self::Cmyk | Self::Lab => &[8, 16],
            Self::Gray | Self::Rgb => &[8, 16, 32],
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Packing {
    Raw,
    PackBits,
    Zip { is_predicted: bool },
}

pub struct PhotoshopPicture<'a> {
    pub width: usize,
    pub height: usize,
    pub orientation: usize,
    pub has_alpha: bool,
    bytes: &'a [u8],
    mode: Mode,
    depth: usize,
    count_bytes: usize,
    palette: &'a [u8],
    channels: usize,
    samples: usize,
    packing: Packing,
    composite: &'a [u8],
    profile: Option<&'a [u8]>,
    transparent_index: Option<u8>,
}

fn section(file: Reader, offset: usize, length_bytes: usize) -> Option<Range<usize>> {
    let start = offset + length_bytes;
    let end = start.checked_add(file.integer(offset, length_bytes)?)?;
    (end <= file.bytes.len()).then_some(start..end)
}

fn resource(file: Reader, offset: usize, end: usize) -> Option<(usize, Range<usize>)> {
    if offset >= end || file.text(offset)? != b"8BIM" {
        return None;
    }
    let number = file.integer(offset + 4, 2)?;
    let name = file.integer(offset + 6, 1)?;
    let content = section(file, offset + 6 + (name + 1).next_multiple_of(2), 4)?;
    (content.end <= end).then_some((number, content))
}

fn orientation(exif: &[u8]) -> Option<usize> {
    let file = FileBytes::new(exif, false)?;
    let directory = Directory::new(&file, file.integer(4, 4)?, exif.len())?;
    directory.value(&file, Tag::Orientation).filter(|turn| (1..=8).contains(turn))
}

fn has_zlib_header(bytes: &[u8]) -> bool {
    let Some([method, flags, ..]) = bytes.first_chunk::<8>() else {
        return false;
    };
    method >> 4 <= 7 && method & 15 == 8 && flags & 32 == 0 && u16::from_be_bytes([*method, *flags]).is_multiple_of(31)
}

impl<'a> PhotoshopPicture<'a> {
    pub fn matches(bytes: &[u8]) -> bool {
        matches!(bytes, [b'8', b'B', b'P', b'S', 0, 1 | 2, ..])
    }

    pub fn new(bytes: &'a [u8]) -> Option<Self> {
        let file = Reader { bytes };
        let channels = file.integer(12, 2)?;
        let (height, width) = (file.integer(14, 4)?, file.integer(18, 4)?);
        let depth = file.integer(22, 2)?;
        let mode = Mode::new(file.integer(24, 2)?)?;
        let is_valid = Self::matches(bytes)
            && (mode.channels()..=MOST_CHANNELS).contains(&channels)
            && is_valid_source(width, height)
            && mode.depths().contains(&depth);
        if !is_valid {
            return None;
        }
        let count_bytes = 2 * file.integer(4, 2)?;
        let palette = section(file, 26, 4)?;
        if mode == Mode::Indexed && palette.len() != PALETTE_BYTES {
            return None;
        }
        let resources = section(file, palette.end, 4)?;
        let layers = section(file, resources.end, 2 * count_bytes)?;
        let packing = match file.integer(layers.end, 2)? {
            0 => Packing::Raw,
            1 => Packing::PackBits,
            2 => Packing::Zip { is_predicted: false },
            3 if depth != 1 => Packing::Zip { is_predicted: true },
            _ => return None,
        };
        let mut picture = Self {
            width,
            height,
            orientation: 1,
            has_alpha: false,
            bytes,
            mode,
            depth,
            count_bytes,
            palette: &bytes[palette],
            channels,
            samples: mode.channels(),
            packing,
            composite: &bytes[layers.end + 2..],
            profile: None,
            transparent_index: None,
        };
        let has_room = match packing {
            Packing::Raw => picture.composite.len() >= picture.composite_bytes(),
            Packing::PackBits => picture.composite.len() >= channels * height * count_bytes,
            Packing::Zip { .. } => has_zlib_header(picture.composite) && picture.inflate_bytes() <= MAXIMUM_RAW_BYTES,
        };
        if !has_room {
            return None;
        }
        let count = 2 * count_bytes;
        let mut is_transparent = layers.len() > count + 1 && bytes[layers.start + count] >= 0x80;
        picture.read_resources(resources, &mut is_transparent)?;
        if is_transparent && channels > mode.channels() {
            picture.samples += 1;
        }
        picture.has_alpha = picture.has_alpha_plane() || picture.transparent_index.is_some();
        Some(picture)
    }

    fn read_resources(&mut self, resources: Range<usize>, is_transparent: &mut bool) -> Option<()> {
        let file = Reader { bytes: self.bytes };
        let mut place = resources.start;
        while let Some((number, content)) = resource(file, place, resources.end) {
            let bytes = &self.bytes[content.clone()];
            match number {
                1039 => self.profile = Some(bytes),
                1047 if self.mode == Mode::Indexed => {
                    if let [0, index] = bytes {
                        self.transparent_index = Some(*index);
                    }
                }
                1053 => *is_transparent = file.integer(content.start, 4) == Some(0),
                1057 if bytes.get(4) == Some(&0) => return None,
                1058 => self.orientation = orientation(bytes).unwrap_or(1),
                _ => {}
            }
            place = content.end + content.len() % 2;
        }
        Some(())
    }

    fn has_alpha_plane(&self) -> bool {
        self.samples > self.mode.channels()
    }

    fn row_bytes(&self) -> usize {
        (self.width * self.depth).div_ceil(8)
    }

    fn composite_bytes(&self) -> usize {
        self.channels * self.height * self.row_bytes()
    }

    fn inflate_bytes(&self) -> usize {
        3 * self.composite_bytes() + 2 * SPARE_BYTES
    }

    pub fn needs_decoder(&self) -> bool {
        matches!(self.packing, Packing::Zip { .. })
    }

    pub fn buffer_bytes(&self) -> usize {
        let base = self.width * ROW_PIXEL_BYTES + self.profile.map_or(0, |bytes| bytes.len() + PROFILE_BYTES);
        base + match self.packing {
            Packing::Raw => 0,
            Packing::PackBits => self.samples * self.height * 8,
            Packing::Zip { .. } => self.inflate_bytes(),
        }
    }

    pub fn premultiplied_bgra(&self, target: Size, is_turned: bool, host: &dyn Host) -> Option<Vec<u8>> {
        let poll = Poll::new(host);
        if !(1..=self.width).contains(&target.width) || !(1..=self.height).contains(&target.height) {
            return None;
        }
        poll.go_on()?;
        let inflated = match self.packing {
            Packing::Zip { .. } => {
                let size = self.composite_bytes();
                Some(host.inflated_zlib(self.composite, size).filter(|bytes| bytes.len() == size)?)
            }
            _ => None,
        };
        let source = inflated.as_deref().unwrap_or(self.composite);
        let places = if self.packing == Packing::PackBits { self.packed_rows() } else { Vec::new() };
        let painter = self.painter();
        let tones = (self.depth == 1 && self.samples == 1).then(|| PackedTones::new(&painter.tones(), 1));
        let row_bytes = self.row_bytes();
        let kind = if self.depth == 32 { Kind::ShortFloat } else { Kind::Words { is_little_endian: false } };
        let is_direct = self.samples == 1 && self.depth <= 8;
        let start = || (vec![0; row_bytes], Vec::new(), Values::default(), Values::default());
        let pixels = Plan::rows(Size { width: self.width, height: self.height }, target).render(
            start,
            |(line, scratch, bytes, words), part| {
                part.start_band(part.rows());
                for y in part.rows() {
                    if y.is_multiple_of(POLL_ROWS) {
                        poll.go_on()?;
                    }
                    for channel in 0..self.samples {
                        let index = channel * self.height + y;
                        match self.packing {
                            Packing::PackBits => {
                                let packed = &self.composite[places[index]..places[index + 1]];
                                let count = PackBitsReader::new(packed, &poll).read(line);
                                line[count..].fill(0);
                            }
                            _ => line.copy_from_slice(&source[index * row_bytes..(index + 1) * row_bytes]),
                        }
                        if self.packing == (Packing::Zip { is_predicted: true }) {
                            match self.depth {
                                32 => undo_float(line, scratch, 4, 1, false),
                                _ => undo_integers(line, self.depth, 1, false),
                            }
                        }
                        if self.mode == Mode::Cmyk && channel < 4 {
                            for value in line.iter_mut() {
                                *value = !*value;
                            }
                        }
                        if is_direct {
                            break;
                        }
                        if self.depth <= 8 {
                            unpack_bytes(line, self.depth, bytes.plane(channel, self.samples, self.width));
                        } else {
                            unpack_words(line, kind, words.plane(channel, self.samples, self.width));
                        }
                    }
                    part.paint(0..self.width, y, |output| {
                        if self.depth > 8 {
                            let (values, lifted) = words.pixels(self.samples);
                            return painter.paint(values, lifted, output);
                        }
                        let (values, lifted) = bytes.pixels(self.samples);
                        let values = if is_direct { &line[..] } else { values };
                        match &tones {
                            Some(tones) => tones.paint(values, output),
                            None => painter.paint(values, lifted, output),
                        }
                        if let Some(index) = self.transparent_index {
                            let indexes = values.iter().step_by(self.samples);
                            for (pixel, value) in output.as_chunks_mut::<4>().0.iter_mut().zip(indexes) {
                                if *value == index {
                                    *pixel = [0; 4];
                                }
                            }
                        }
                    });
                }
                part.finish_band();
                Some(())
            },
        )?;
        Some(if is_turned { turned(pixels, target, self.orientation) } else { pixels })
    }

    fn packed_rows(&self) -> Vec<usize> {
        let counts = self.composite[..self.samples * self.height * self.count_bytes].chunks_exact(self.count_bytes);
        let mut place = self.channels * self.height * self.count_bytes;
        let mut places = Vec::with_capacity(counts.len() + 1);
        places.push(place);
        for count in counts {
            place += count.iter().fold(0, |value, byte| value << 8 | usize::from(*byte));
            places.push(place.min(self.composite.len()));
        }
        places
    }

    fn painter(&self) -> Painter {
        let levels = match self.depth {
            1 => 2,
            8 => 256,
            _ => 65536,
        };
        let used = Levels { count: levels, uses: self.width * self.height };
        let channels = self.mode.channels();
        let profile = || {
            self.profile
                .and_then(|bytes| Profile::read(bytes, used, false))
                .filter(|profile| profile.channels == channels)
        };
        let painted = |profile| Colors::profile(profile, used, false);
        let colors = match self.mode {
            Mode::Bitmap => Colors::Gray { is_inverted: true },
            Mode::Gray | Mode::Duotone => profile().map_or(Colors::Gray { is_inverted: false }, painted),
            Mode::Indexed => {
                let tones = (0..256).map(|index| opaque([0, 256, 512].map(|offset| self.palette[offset + index])));
                Colors::Tones(Table::Full(tones.collect()))
            }
            Mode::Rgb => profile().map_or(Colors::Rgb, painted),
            Mode::Cmyk => self
                .profile
                .and_then(|bytes| ink_table(bytes, used))
                .map_or(Colors::Ink, |table| Colors::Table(Box::new(table))),
            Mode::Lab => Colors::Lab(Lab::new(levels, LabEncoding::Photoshop)),
        };
        let is_managed = self.mode == Mode::Cmyk && matches!(colors, Colors::Table(_));
        let blend = match (self.has_alpha_plane(), is_managed) {
            (false, _) => Blend::Opaque,
            (true, true) => Blend::Associated,
            (true, false) => Blend::OverWhite,
        };
        Painter { colors, blend, samples: self.samples, channels, alpha_channel: channels, levels, is_managed }
    }
}

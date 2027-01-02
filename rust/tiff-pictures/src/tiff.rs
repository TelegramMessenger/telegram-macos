use crate::canvas::{MOST_THREADS, Part, Plan, Size, enlarged, turned};
use crate::cells::{Cell, Stop};
use crate::directory::{Directory, FileBytes, Tag, word_size};
use crate::host::Host;
use crate::jpeg::joined;
use crate::lab::{Lab, LabEncoding};
use crate::limits::{MAXIMUM_RAW_BYTES, MAXIMUM_SOURCE_PIXELS, PROFILE_BYTES, SPARE_BYTES, is_valid_source};
use crate::pack_bits::PackBitsReader;
use crate::paint::{Blend, Colors, PackedTones, Painter, opaque};
use crate::poll::Poll;
use crate::prediction::{undo_bytes, undo_float, undo_integers};
use crate::profile::{Profile, ink_table};
use crate::table::{Levels, Table};
use crate::unpack::{Kind, Values, unpack_bytes, unpack_words};
use crate::ycbcr::Ycbcr;
use std::ops::Range;
use telegram_picture_compression::{Codes, FaxReader, Layout, LzwReader, Scheme};

const POLL_ROWS: usize = 32;

#[derive(Clone, Copy, PartialEq)]
enum Model {
    White,
    Black,
    Rgb,
    Palette,
    Cmyk,
    Ycc,
    CieLab,
    IccLab,
}

impl Model {
    fn new(number: usize) -> Option<Self> {
        Some(match number {
            0 => Self::White,
            1 => Self::Black,
            2 => Self::Rgb,
            3 => Self::Palette,
            5 => Self::Cmyk,
            6 => Self::Ycc,
            8 => Self::CieLab,
            9 => Self::IccLab,
            _ => return None,
        })
    }

    fn is_lab(self) -> bool {
        matches!(self, Self::CieLab | Self::IccLab)
    }

    fn is_gray(self) -> bool {
        matches!(self, Self::White | Self::Black)
    }

    fn channels(self) -> usize {
        match self {
            Self::White | Self::Black | Self::Palette => 1,
            Self::Rgb | Self::Ycc | Self::CieLab | Self::IccLab => 3,
            Self::Cmyk => 4,
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Compression {
    None,
    Rle,
    Group3,
    Group4,
    Lzw,
    Jpeg,
    Deflate,
    RleWords,
    PackBits,
}

impl Compression {
    fn new(number: usize) -> Option<Self> {
        Some(match number {
            1 => Self::None,
            2 => Self::Rle,
            3 => Self::Group3,
            4 => Self::Group4,
            5 => Self::Lzw,
            7 => Self::Jpeg,
            8 | 32946 => Self::Deflate,
            32771 => Self::RleWords,
            32773 => Self::PackBits,
            _ => return None,
        })
    }

    fn allows_predictor(self) -> bool {
        matches!(self, Self::Lzw | Self::Deflate)
    }

    fn is_fax(self) -> bool {
        matches!(self, Self::Rle | Self::Group3 | Self::Group4 | Self::RleWords)
    }
}

pub struct TiffPicture<'a> {
    pub width: usize,
    pub height: usize,
    pub orientation: usize,
    pub page_count: usize,
    pub has_alpha: bool,
    file: FileBytes<'a>,
    directory: Directory,
    model: Model,
    blend: Blend,
    alpha_channel: usize,
    kind: Kind,
    bits: usize,
    samples: usize,
    is_planar: bool,
    compression: Compression,
    predictor: usize,
    is_tiled: bool,
    cell: Size,
    ycbcr: Option<Box<Ycbcr>>,
}

impl<'a> TiffPicture<'a> {
    pub fn matches(bytes: &[u8]) -> bool {
        word_size(bytes).is_some()
    }

    pub fn new(bytes: &'a [u8], page: usize) -> Option<Self> {
        let file = FileBytes::new(bytes, true)?;
        let pages = file.directories()?;
        let directory = Directory::new(&file, *pages.get(page)?, bytes.len())?;
        let value = |tag| directory.value(&file, tag);
        let value_or = |tag, standard| directory.value_or(&file, tag, standard);
        let (width, height) = (value(Tag::Width)?, value(Tag::Height)?);
        let model = Model::new(value(Tag::Photometric)?)?;
        let samples = value_or(Tag::SamplesPerPixel, 1)?;
        let depths = directory.values(&file, Tag::BitsPerSample, 8)?;
        let bits = depths.first().copied().unwrap_or(1);
        let formats = directory.values(&file, Tag::SampleFormat, 8)?;
        let compression = Compression::new(value_or(Tag::Compression, 1)?)?;
        let predictor = value_or(Tag::Predictor, 1)?;
        let planar = value_or(Tag::PlanarConfiguration, 1)?;
        let extra = directory.values(&file, Tag::ExtraSamples, 8)?;
        let is_valid = is_valid_source(width, height)
            && (model.channels()..=8).contains(&samples)
            && [1, 2, 4, 8, 12, 16, 32].contains(&bits)
            && depths.iter().take(samples).all(|depth| *depth == bits)
            && (model != Model::Palette || bits <= 8)
            && (!model.is_lab() || bits >= 8 && samples == 3 && compression != Compression::Jpeg)
            && (!compression.is_fax() || bits == 1 && samples == 1 && model.is_gray())
            && (1..=2).contains(&planar)
            && (extra.is_empty() || extra.len() == samples - model.channels());
        if !is_valid {
            return None;
        }
        let is_float = formats.first() == Some(&3);
        let is_supported = if is_float || bits == 32 {
            formats.iter().all(|format| if is_float { *format == 3 } else { *format == 1 || *format == 4 })
                && (bits == 16 || bits == 32)
                && !matches!(model, Model::Palette | Model::Ycc)
                && !model.is_lab()
                && compression != Compression::Jpeg
                && !compression.is_fax()
        } else if bits == 12 {
            (model.is_gray() || model == Model::Rgb)
                && samples == model.channels()
                && formats.iter().all(|format| *format == 1)
                && predictor == 1
        } else {
            formats.iter().all(|format| [1, 2, 4].contains(format))
        };
        if !is_supported {
            return None;
        }
        let mut ycbcr = None;
        if compression == Compression::Jpeg {
            if bits != 8
                || samples != model.channels()
                || !matches!(samples, 1 | 3)
                || model == Model::Palette
                || planar != 1
            {
                return None;
            }
        } else if model == Model::Ycc {
            if compression.is_fax() || bits != 8 || samples != 3 {
                return None;
            }
            ycbcr = Some(Ycbcr::new(&directory, &file)?);
        }
        let is_planar = planar == 2 && samples > 1;
        if compression.allows_predictor() {
            let is_whole = ycbcr.as_ref().is_none_or(|ycbcr| is_planar || ycbcr.sub_x == 1 && ycbcr.sub_y == 1);
            match predictor {
                1 => {}
                2 if !is_float && bits >= 8 && is_whole => {}
                3 if is_float => {}
                _ => return None,
            }
        }
        let alpha_offset = match extra.first() {
            Some(0) => extra.iter().position(|&kind| matches!(kind, 1 | 2)).unwrap_or(0),
            _ => 0,
        };
        let blend = match extra.get(alpha_offset) {
            None | Some(0) if samples - model.channels() == 1 => Blend::Unassociated,
            None | Some(0) => Blend::Opaque,
            Some(1) => Blend::Associated,
            Some(2) => Blend::Unassociated,
            _ => return None,
        };
        let is_tiled = directory.has(Tag::TileWidth);
        let cell = if is_tiled {
            let cell = Size { width: value(Tag::TileWidth)?, height: value(Tag::TileHeight)? };
            if !cell.width.is_multiple_of(16)
                || !cell.height.is_multiple_of(16)
                || !is_valid_source(cell.width, cell.height)
            {
                return None;
            }
            cell
        } else {
            let rows = value_or(Tag::RowsPerStrip, height).filter(|rows| *rows > 0)?;
            Size { width, height: rows.min(height) }
        };
        if let Some(ycbcr) = &ycbcr
            && !is_tiled
            && height > cell.height
            && cell.height % ycbcr.sub_y != 0
        {
            return None;
        }
        let orientation = value_or(Tag::Orientation, 1).filter(|turn| (1..=8).contains(turn)).unwrap_or(1);
        let is_jpeg = compression == Compression::Jpeg;
        let picture = Self {
            width,
            height,
            orientation,
            page_count: pages.len(),
            has_alpha: blend != Blend::Opaque,
            alpha_channel: model.channels() + alpha_offset,
            file,
            model,
            blend,
            kind: Kind::new(bits, is_float, file.is_little_endian),
            bits,
            samples: if is_jpeg { 4 } else { samples },
            is_planar,
            compression,
            predictor: if compression.allows_predictor() { predictor } else { 1 },
            is_tiled,
            cell,
            ycbcr,
            directory,
        };
        let (offsets, counts) = picture.tags();
        let has_places = picture.directory.has(offsets) && (picture.directory.has(counts) || picture.has_one_cell());
        (has_places && picture.has_room() && picture.packed_bytes_fit()).then_some(picture)
    }

    fn tags(&self) -> (Tag, Tag) {
        if self.is_tiled && self.directory.has(Tag::TileOffsets) {
            (Tag::TileOffsets, Tag::TileByteCounts)
        } else {
            (Tag::StripOffsets, Tag::StripByteCounts)
        }
    }

    fn has_room(&self) -> bool {
        let (columns, bands) = (self.columns(), self.bands());
        let total_rows = if self.is_tiled { bands * self.cell.height } else { self.height };
        let raw_bytes = self.row_bytes() * self.planes() * columns * total_rows;
        let block_bytes = self.ycbcr.as_ref().map_or(0, |ycbcr| {
            let last = if self.is_tiled { self.cell.height } else { self.height - (bands - 1) * self.cell.height };
            let bytes = |rows| ycbcr.total_cell_bytes(self.cell.width, rows, self.is_planar);
            columns * ((bands - 1) * bytes(self.cell.height) + bytes(last))
        });
        columns * self.cell.width * bands * self.cell.height <= 2 * MAXIMUM_SOURCE_PIXELS
            && raw_bytes.max(block_bytes) <= MAXIMUM_RAW_BYTES
    }

    fn row_bytes(&self) -> usize {
        let samples = if self.is_planar && self.ycbcr.is_none() { 1 } else { self.samples };
        (self.cell.width * samples * self.bits).div_ceil(8)
    }

    fn columns(&self) -> usize {
        self.width.div_ceil(self.cell.width)
    }

    fn bands(&self) -> usize {
        self.height.div_ceil(self.cell.height)
    }

    fn planes(&self) -> usize {
        if self.is_planar && self.ycbcr.is_none() { self.model.channels() + usize::from(self.has_alpha) } else { 1 }
    }

    fn cell_count(&self) -> usize {
        self.columns() * self.bands() * if self.is_planar { self.samples } else { 1 }
    }

    fn has_one_cell(&self) -> bool {
        self.cell_count() == 1
    }

    fn is_reversed(&self) -> bool {
        self.directory.value(&self.file, Tag::FillOrder) == Some(2)
    }

    pub fn corrected_size(&self) -> Option<(f64, f64)> {
        let mut x = self.directory.ratio(&self.file, Tag::XResolution)?;
        let mut y = self.directory.ratio(&self.file, Tag::YResolution)?;
        if self.directory.value(&self.file, Tag::ResolutionUnit) == Some(3) {
            (x, y) = ((x * 2.54).round(), (y * 2.54).round());
        }
        if x < 1.0 || y < 1.0 || x == y {
            return None;
        }
        let (width, height) = (self.width as f64, self.height as f64);
        let stretched = height * x / y;
        let scale = width.max(height) / width.max(stretched);
        Some((width * scale, stretched * scale))
    }

    pub fn cell_size(&self) -> Size {
        self.cell
    }

    pub fn needs_decoder(&self) -> bool {
        matches!(self.compression, Compression::Jpeg | Compression::Deflate)
    }

    pub fn buffer_bytes(&self) -> usize {
        self.buffer_bytes_with_lzw_copies(1)
    }

    pub fn reserved_bytes(&self) -> usize {
        self.buffer_bytes_with_lzw_copies(2)
    }

    fn buffer_bytes_with_lzw_copies(&self, lzw_copies: usize) -> usize {
        let copies = match self.compression {
            Compression::None => usize::from(self.is_reversed()),
            Compression::Lzw => lzw_copies,
            Compression::PackBits => 1,
            Compression::Jpeg => 5,
            _ => 3,
        };
        let columns = self.columns();
        let spare = if self.compression == Compression::Deflate {
            let planes = if self.is_planar && self.ycbcr.is_some() { self.samples } else { self.planes() };
            2 * SPARE_BYTES * planes * columns
        } else {
            0
        };
        let needs_source =
            self.compression == Compression::Jpeg || self.compression != Compression::None && self.is_reversed();
        let source = if needs_source { self.file.bytes.len() } else { 0 };
        let profile = self.profile_bytes().map_or(0, |bytes| bytes.len() + PROFILE_BYTES);
        let row_bytes = self.row_bytes();
        let expanded_band = row_bytes * self.cell.height * columns;
        let (raw_band, expanded_band) = match &self.ycbcr {
            Some(ycbcr) => {
                (ycbcr.total_cell_bytes(self.cell.width, self.cell.height, self.is_planar) * columns, expanded_band)
            }
            None => (expanded_band * self.planes(), 0),
        };
        let scratch = if self.predictor == 3 { row_bytes } else { 0 };
        raw_band * copies + expanded_band + spare + source + profile + (self.width + self.cell.width) * 64 + scratch
    }

    fn profile_bytes(&self) -> Option<&'a [u8]> {
        self.directory.bytes(&self.file, Tag::Profile)
    }

    fn packed_bytes_fit(&self) -> bool {
        if self.compression == Compression::None && !self.file.is_big() {
            return true;
        }
        let mut room = self.file.bytes.len();
        (0..self.cell_count()).all(|index| {
            let count = self.packed(index, usize::MAX).len();
            let fits = count <= room && !(self.file.is_big() && count == 0);
            room -= count.min(room);
            fits
        })
    }

    fn packed(&self, index: usize, raw_bytes: usize) -> Range<usize> {
        let end = self.file.bytes.len();
        let (offsets, counts) = self.tags();
        let Some(offset) = self.directory.value_at(&self.file, offsets, index).filter(|offset| *offset < end) else {
            return end..end;
        };
        if self.compression == Compression::None && !self.file.is_big() {
            return offset..offset + raw_bytes.min(end - offset);
        }
        let mut count = self.directory.value_at(&self.file, counts, index).unwrap_or(0);
        let directory = &self.directory.range;
        if self.file.is_big() {
            let is_outside = offset < self.file.header_size() || count > end - offset;
            if is_outside || count == 0 || directory.start < offset + count && offset < directory.end {
                return end..end;
            }
        } else if count == 0 && self.has_one_cell() {
            count = end.saturating_sub(self.file.header_size() + directory.len());
        }
        offset..offset + count.min(end - offset)
    }

    pub fn premultiplied_bgra(&self, target: Size, is_turned: bool, host: &dyn Host) -> Option<Vec<u8>> {
        let sides = 1..=self.width.max(self.height);
        if !sides.contains(&target.width) || !sides.contains(&target.height) {
            return None;
        }
        let painter = self.painter()?;
        let tones = (self.bits < 8 && self.samples == 1).then(|| PackedTones::new(&painter.tones(), self.bits));
        let source = Size { width: self.width, height: self.height };
        let reduced = Size { width: self.width.min(target.width), height: self.height.min(target.height) };
        let is_plain = self.compression == Compression::None;
        let is_reversed = self.is_reversed() && !is_plain && self.compression != Compression::Jpeg;
        let reversed: Vec<u8> =
            if is_reversed { self.file.bytes.iter().map(|byte| byte.reverse_bits()).collect() } else { Vec::new() };
        let columns = self.columns();
        let plan = Plan {
            source,
            target: reduced,
            cell_width: self.cell.width,
            cell_height: match &self.ycbcr {
                _ if !is_plain || columns > 1 => self.cell.height,
                Some(ycbcr) => ycbcr.sub_y,
                None => 1,
            },
            threads: match self.compression {
                Compression::Jpeg => 1,
                Compression::Deflate => MOST_THREADS.min(3 * columns),
                _ => MOST_THREADS,
            },
        };
        let poll = Poll::new(host);
        let stop = || poll.is_stopped();
        let start = || Worker {
            picture: self,
            source: if is_reversed { &reversed } else { self.file.bytes },
            painter: &painter,
            tones: tones.as_ref(),
            host,
            poll: &poll,
            stop: &stop,
            cells: Vec::new(),
            line: Vec::new(),
            scratch: Vec::new(),
            lifted: Vec::new(),
            bytes: Values::default(),
            words: Values::default(),
            blocks: Blocks::default(),
            blank: Vec::new(),
        };
        let pixels = plan.render(start, Worker::draw)?;
        let pixels = enlarged(pixels, reduced, target);
        Some(if is_turned { turned(pixels, target, self.orientation) } else { pixels })
    }

    fn painter(&self) -> Option<Painter> {
        let levels = 1 << self.bits.min(16);
        let used = Levels { count: levels, uses: self.width * self.height };
        let bytes = self.profile_bytes();
        let channels = self.model.channels();
        let is_float = matches!(self.kind, Kind::Half { .. } | Kind::Float { .. });
        let profile = |levels, keeps_standard| {
            let wanted = if self.model == Model::Palette { 3 } else { channels };
            bytes
                .and_then(|bytes| Profile::read(bytes, levels, keeps_standard))
                .filter(|profile| profile.channels == wanted)
        };
        let mut is_managed = false;
        let colors = match self.model {
            Model::White | Model::Black => {
                let is_inverted =
                    self.model == Model::White && (self.samples == 1 || self.compression == Compression::Jpeg);
                match profile(used, false) {
                    Some(profile) => {
                        is_managed = true;
                        Colors::profile(profile, used, is_inverted)
                    }
                    None => Colors::Gray { is_inverted },
                }
            }
            Model::Palette => {
                let map = self.directory.values(&self.file, Tag::ColorMap, 3 * levels)?;
                if map.len() != 3 * levels || map.iter().any(|value| *value > 65535) {
                    return None;
                }
                let profile = profile(Levels { count: 65536, uses: levels }, false);
                Colors::Tones(Table::Full(palette(&map, levels, profile)))
            }
            Model::Rgb | Model::Ycc => match profile(used, is_float) {
                Some(profile) => {
                    is_managed = true;
                    Colors::profile(profile, used, false)
                }
                None if is_float => {
                    is_managed = true;
                    Colors::linear(used)
                }
                None => Colors::Rgb,
            },
            Model::Cmyk => match bytes.and_then(|bytes| ink_table(bytes, used)) {
                Some(table) => {
                    is_managed = true;
                    Colors::Table(Box::new(table))
                }
                None => Colors::Ink,
            },
            Model::CieLab => Colors::Lab(Lab::new(levels, LabEncoding::Cie)),
            Model::IccLab => Colors::Lab(Lab::new(levels, LabEncoding::Icc)),
        };
        let samples = if self.is_planar && self.ycbcr.is_none() { self.planes() } else { self.samples };
        let alpha_channel = if self.is_planar { channels } else { self.alpha_channel };
        Some(Painter { colors, blend: self.blend, samples, channels, alpha_channel, levels, is_managed })
    }
}

fn palette(map: &[usize], levels: usize, profile: Option<Profile>) -> Vec<[u8; 4]> {
    (0..levels)
        .map(|index| {
            let color = [map[index], map[index + levels], map[index + 2 * levels]];
            opaque(match &profile {
                Some(profile) => profile.color(color[0], color[1], color[2]),
                None => color.map(|value| ((value + 128) / 257) as u8),
            })
        })
        .collect()
}

#[derive(Default)]
struct Blocks {
    bytes: Vec<u8>,
    luma: Vec<u8>,
    blues: Vec<u8>,
    reds: Vec<u8>,
    has_bytes: bool,
}

struct Worker<'a> {
    picture: &'a TiffPicture<'a>,
    source: &'a [u8],
    painter: &'a Painter,
    tones: Option<&'a PackedTones>,
    host: &'a dyn Host,
    poll: &'a Poll<'a>,
    stop: Stop<'a>,
    cells: Vec<Cell<'a>>,
    line: Vec<u8>,
    scratch: Vec<u8>,
    lifted: Vec<u8>,
    bytes: Values<u8>,
    words: Values<u16>,
    blocks: Blocks,
    blank: Vec<u8>,
}

fn all_zero(bytes: &[u8]) -> bool {
    let (blocks, tail) = bytes.as_chunks::<128>();
    blocks.iter().all(|block| *block == [0; 128]) && tail.iter().all(|byte| *byte == 0)
}

fn codes(bytes: &[u8]) -> Codes {
    if matches!(bytes, [0, second, ..] if second & 1 == 1) { Codes::Reversed } else { Codes::Early }
}

impl<'a> Worker<'a> {
    fn draw(&mut self, part: &mut Part) -> Option<()> {
        let Size { width: cell_width, height: cell_height } = self.picture.cell;
        let rows = part.rows();
        let columns = self.picture.columns();
        let group = if columns == 1 { rows.len() } else { cell_height };
        for start in rows.clone().step_by(group.max(1)) {
            let band = start..rows.end.min(start + group);
            part.start_band(band.clone());
            for column in 0..columns {
                let places = column * cell_width..self.picture.width.min((column + 1) * cell_width);
                for y in band.clone() {
                    let row = y % cell_height;
                    if row == 0 || y == start {
                        self.open(y / cell_height, column, row)?;
                    }
                    if y.is_multiple_of(POLL_ROWS) {
                        self.poll.go_on()?;
                    }
                    match &self.picture.ycbcr {
                        Some(ycbcr) => self.paint_blocks(part, places.clone(), y, ycbcr),
                        None => self.paint_row(part, places.clone(), y),
                    }
                }
            }
            part.finish_band();
        }
        (!self.poll.was_stopped()).then_some(())
    }

    fn open(&mut self, band: usize, column: usize, row: usize) -> Option<()> {
        let picture = self.picture;
        let (columns, bands) = (picture.columns(), picture.bands());
        let is_split = picture.is_planar && picture.ycbcr.is_some();
        self.blocks.has_bytes = false;
        for plane in 0..if is_split { 3 } else { picture.planes() } {
            self.poll.go_on()?;
            let (size, skipped) = match &picture.ycbcr {
                Some(ycbcr) => {
                    let rows = if picture.is_tiled {
                        picture.cell.height
                    } else {
                        picture.cell.height.min(picture.height - band * picture.cell.height)
                    };
                    let size = |rows| ycbcr.cell_bytes(picture.cell.width, rows, plane, picture.is_planar);
                    (size(rows), size(row))
                }
                None => (picture.row_bytes() * picture.cell.height, picture.row_bytes() * row),
            };
            let is_alpha = picture.has_alpha && plane == picture.model.channels();
            let source = if is_alpha { picture.alpha_channel } else { plane };
            let range = picture.packed((source * bands + band) * columns + column, size);
            if let Some(Cell::Lzw(reader)) = self.cells.get_mut(plane) {
                let bytes = &self.source[range];
                reader.open(bytes, codes(bytes));
                continue;
            }
            self.blocks.has_bytes |= picture.compression == Compression::None && !range.is_empty();
            self.cells.truncate(plane);
            let mut cell = self.cell(plane, range, size);
            cell.skip(skipped);
            self.cells.push(cell);
        }
        Some(())
    }

    fn cell(&self, plane: usize, range: Range<usize>, size: usize) -> Cell<'a> {
        debug_assert_eq!(self.cells.len(), plane, "the cells before are released first");
        let picture = self.picture;
        let bytes = &self.source[range];
        let fax = |scheme, alignment| {
            Cell::Fax(FaxReader::new(bytes, picture.cell.width, Layout { scheme, alignment }, self.stop))
        };
        match picture.compression {
            Compression::None if picture.is_reversed() => Cell::Reversed(bytes),
            Compression::None => Cell::Plain(bytes),
            Compression::Lzw => Cell::Lzw(LzwReader::new(bytes, codes(bytes), self.stop)),
            Compression::PackBits => Cell::PackBits(PackBitsReader::new(bytes, self.poll)),
            Compression::Rle => fax(Scheme::Plain, 8),
            Compression::RleWords => fax(Scheme::Plain, 16),
            Compression::Group4 => fax(Scheme::Compared, 1),
            Compression::Group3 => {
                let options = picture.directory.value(&picture.file, Tag::FaxOptions).unwrap_or(0);
                fax(Scheme::Lines { is_compared: options & 1 != 0 }, 1)
            }
            Compression::Deflate => {
                let bytes = if bytes.len() > 2 {
                    self.host.inflated_start(&bytes[2..], size + SPARE_BYTES)
                } else {
                    Vec::new()
                };
                Cell::Whole { bytes, place: 0 }
            }
            Compression::Jpeg => Cell::Whole { bytes: self.jpeg(bytes).unwrap_or_default(), place: 0 },
        }
    }

    fn jpeg(&self, strip: &[u8]) -> Option<Vec<u8>> {
        let picture = self.picture;
        let tables = picture.directory.bytes(&picture.file, Tag::JpegTables);
        let (jpeg, height) = joined(strip, tables, picture.model == Model::Ycc, picture.cell)?;
        self.host.decoded_jpeg(&jpeg, picture.cell.width, height)
    }

    fn paint_row(&mut self, part: &mut Part, places: Range<usize>, y: usize) {
        let picture = self.picture;
        let count = places.len();
        let is_direct = !picture.is_planar && (picture.bits == 8 || picture.bits < 8 && picture.samples == 1);
        let (painter, tones, lifted) = (self.painter, self.tones, &mut self.lifted);
        let mut paint = |row: &[u8], output: &mut [u8]| match tones {
            Some(tones) => tones.paint(row, output),
            None => painter.paint(row, lifted, output),
        };
        self.line.resize(picture.row_bytes(), 0);
        let preview = if !picture.is_planar && count == picture.width && picture.predictor == 1 {
            match (&painter.colors, picture.bits, picture.samples, picture.blend) {
                (Colors::Gray { .. }, 8, 1, _) | (Colors::Rgb, 8, 3, _) | (Colors::Rgb, 8, 4, Blend::Unassociated) => {
                    part.preview(y, picture.samples)
                }
                (Colors::Rgb, 16, 3, _) if matches!(picture.kind, Kind::Words { .. }) => part.preview(y, 3),
                _ => None,
            }
        } else {
            None
        };
        if (is_direct && picture.predictor == 1) || preview.is_some() {
            let row = self.cells[0].read(&mut self.line);
            let filled = row.len();
            if filled == 0 && preview.is_none() {
                return self.paint_blank(part, places, y);
            }
            if filled < picture.row_bytes() {
                self.scratch.clear();
                self.scratch.extend_from_slice(row);
                self.scratch.resize(picture.row_bytes(), 0);
            }
            let row = if filled < picture.row_bytes() { &self.scratch } else { row };
            if let Some(preview) = preview {
                return painter.preview(preview, row, picture.kind);
            }
            return part.paint(places, y, |output| paint(row, output));
        }
        let mut is_blank = true;
        let step = if picture.is_planar { 1 } else { picture.samples };
        for (plane, cell) in self.cells.iter_mut().enumerate() {
            let filled = cell.fill(&mut self.line);
            is_blank &= filled == 0;
            if !picture.is_planar && picture.blend != Blend::Opaque && all_zero(&self.line[..filled]) {
                return self.paint_blank(part, places, y);
            }
            self.line[filled..].fill(0);
            match picture.predictor {
                2 => undo_integers(&mut self.line, picture.bits, step, picture.file.is_little_endian),
                3 => {
                    undo_float(&mut self.line, &mut self.scratch, picture.bits / 8, step, picture.file.is_little_endian)
                }
                _ => {}
            }
            if is_direct && filled > 0 {
                let line = &self.line;
                return part.paint(places, y, |output| paint(line, output));
            }
            let count = picture.cell.width * step;
            if picture.bits <= 8 {
                unpack_bytes(&self.line, picture.bits, self.bytes.plane(plane, picture.planes(), count));
            } else {
                unpack_words(&self.line, picture.kind, self.words.plane(plane, picture.planes(), count));
            }
        }
        if is_blank {
            return self.paint_blank(part, places, y);
        }
        let size = count * painter.samples;
        part.paint(places, y, |output| {
            if picture.bits <= 8 {
                let (values, lifted) = self.bytes.pixels(picture.planes());
                painter.paint(&values[..size], lifted, output);
            } else {
                let (values, lifted) = self.words.pixels(picture.planes());
                painter.paint(&values[..size], lifted, output);
            }
        });
    }

    fn paint_blank(&mut self, part: &mut Part, places: Range<usize>, y: usize) {
        let count = places.len() * 4;
        if self.blank.is_empty() {
            let size = self.picture.cell.width * self.painter.samples;
            self.blank.resize(self.picture.cell.width * 4, 0);
            if self.picture.bits <= 8 {
                self.painter.paint(&vec![0u8; size], &mut Vec::new(), &mut self.blank);
            } else {
                self.painter.paint(&vec![0u16; size], &mut Vec::new(), &mut self.blank);
            }
        }
        if self.blank[..4] == [0; 4] && part.can_skip_clear_row(y) {
            return;
        }
        part.paint(places, y, |output| output.copy_from_slice(&self.blank[..count]));
    }

    fn paint_blocks(&mut self, part: &mut Part, places: Range<usize>, y: usize, ycbcr: &Ycbcr) {
        let picture = self.picture;
        let (count, width) = (places.len(), picture.cell.width);
        let row = y % picture.cell.height;
        let blocks = &mut self.blocks;
        let is_first = row.is_multiple_of(ycbcr.sub_y);
        let is_predicted = picture.predictor == 2;
        if picture.is_planar {
            let mut load = |plane: usize, line: &mut Vec<u8>, fill: u8| {
                line.resize(ycbcr.row_bytes(width, plane, true), 0);
                let filled = self.cells[plane].fill(line);
                if is_predicted {
                    undo_bytes(&mut line[..filled], 1);
                }
                line[filled..].fill(fill);
                blocks.has_bytes |= filled > 0;
            };
            load(0, &mut blocks.luma, 0);
            if is_first {
                load(1, &mut blocks.blues, 128);
                load(2, &mut blocks.reds, 128);
            }
        } else {
            let size = ycbcr.block_bytes();
            if is_first {
                blocks.bytes.resize(ycbcr.row_bytes(width, 0, false), 0);
                let filled = self.cells[0].fill(&mut blocks.bytes);
                if is_predicted {
                    undo_bytes(&mut blocks.bytes[..filled], 3);
                }
                for place in filled..blocks.bytes.len() {
                    blocks.bytes[place] = if place % size < size - 2 { 0 } else { 128 };
                }
                blocks.has_bytes = filled > 0;
            }
            let offset = row % ycbcr.sub_y * ycbcr.sub_x;
            match ycbcr.sub_x {
                1 => blocks.gather::<1>(size, offset),
                2 => blocks.gather::<2>(size, offset),
                _ => blocks.gather::<4>(size, offset),
            }
        }
        if !blocks.has_bytes {
            return self.paint_blank(part, places, y);
        }
        self.scratch.resize(width * 3, 0);
        let colors = &mut self.scratch[..count * 3];
        ycbcr.paint(&blocks.luma[..count], &blocks.blues, &blocks.reds, colors);
        let (painter, lifted) = (self.painter, &mut self.lifted);
        part.paint(places, y, |output| painter.paint(colors, lifted, output));
    }
}

impl Blocks {
    fn gather<const SUB_X: usize>(&mut self, size: usize, offset: usize) {
        let count = self.bytes.len() / size;
        self.luma.resize(count * SUB_X, 0);
        self.blues.resize(count, 0);
        self.reds.resize(count, 0);
        let colors = self.blues.iter_mut().zip(&mut self.reds);
        let output = self.luma.as_chunks_mut::<SUB_X>().0.iter_mut().zip(colors);
        for (block, (luma, (blue, red))) in self.bytes.chunks_exact(size).zip(output) {
            luma.copy_from_slice(&block[offset..offset + SUB_X]);
            (*blue, *red) = (block[size - 2], block[size - 1]);
        }
    }
}

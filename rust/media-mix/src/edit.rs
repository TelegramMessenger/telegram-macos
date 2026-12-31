use crate::{Color, Matrix, Order, Size, Transform, place};
use telegram_frame_pixels::{Color as SourceColor, Format, Frame};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Packing {
    Nv12,
    Nv12Alpha,
    P010,
}

pub struct DecodedFrame {
    pub size: Size,
    pub packing: Packing,
    pub luma_stride: usize,
    pub chroma_stride: usize,
    pub full_range: bool,
    pub matrix: i64,
    pub primaries: i64,
    pub transfer: i64,
}

struct Rows<'a> {
    bytes: &'a [u8],
    stride: usize,
    width: usize,
}

impl Rows<'_> {
    fn row(&self, index: usize) -> &[u8] {
        let start = index * self.stride;
        &self.bytes[start..start + self.width]
    }
}

fn eight_bits([lo, hi]: [u8; 2]) -> u8 {
    hi.saturating_add(lo >> 7)
}

impl DecodedFrame {
    pub fn edit(&self, source: &[u8], placement: Option<(Size, Transform)>, processors: usize) -> Option<Vec<u8>> {
        let count = self.size.bytes()?;
        if let Some((target, _)) = placement {
            target.bytes()?;
        }
        let Size { width, height } = self.size;
        let step = if self.packing == Packing::P010 { 2 } else { 1 };
        let y_width = width * step;
        let uv_width = width.next_multiple_of(2) * step;
        if self.luma_stride < y_width || self.chroma_stride < uv_width {
            return None;
        }
        let y_size = self.luma_stride.checked_mul(height)?;
        let uv_size = self.chroma_stride.checked_mul(height.div_ceil(2))?;
        let (y, rest) = source.split_at_checked(y_size)?;
        let (uv, tail) = rest.split_at_checked(uv_size)?;
        if self.packing == Packing::Nv12Alpha {
            if self.full_range || self.primaries == 3 || tail.len() != y_size {
                return None;
            }
        } else if !tail.is_empty() {
            return None;
        }
        let luma = Rows { bytes: y, stride: self.luma_stride, width: y_width };
        let chroma = Rows { bytes: uv, stride: self.chroma_stride, width: uv_width };
        let mut planes = vec![0; count];
        if self.primaries == 3 {
            self.wide(&luma, &chroma, processors, &mut planes);
        } else if step == 2 {
            self.size.standard(&luma, &chroma, &mut planes, eight_bits);
        } else {
            self.size.standard(&luma, &chroma, &mut planes, |[byte]| byte);
        }
        match placement {
            Some((target, transform)) => place(&planes, self.size, target, transform),
            None => Some(planes),
        }
    }
}

impl Size {
    pub fn unpack_nv12(self, source: &[u8], stride: Option<usize>, planes: &mut [u8]) -> Option<()> {
        if planes.len() != self.bytes()? {
            return None;
        }
        let uv_width = self.width.next_multiple_of(2);
        let y_stride = stride.unwrap_or(self.width);
        let uv_stride = stride.unwrap_or(uv_width);
        if y_stride < self.width || uv_stride < uv_width {
            return None;
        }
        let (y, uv) = source.split_at_checked(y_stride.checked_mul(self.height)?)?;
        let last = uv_stride.checked_mul((self.height - 1) / 2)?;
        uv.get(last..)?.get(..uv_width)?;
        let luma = Rows { bytes: y, stride: y_stride, width: self.width };
        let chroma = Rows { bytes: uv, stride: uv_stride, width: uv_width };
        self.standard(&luma, &chroma, planes, |[byte]| byte);
        Some(())
    }

    fn standard<const N: usize>(
        self,
        luma: &Rows,
        chroma: &Rows,
        planes: &mut [u8],
        sample: impl Fn([u8; N]) -> u8 + Copy,
    ) {
        let light = |row| luma.row(row).as_chunks::<N>().0;
        let pairs = |row| chroma.row(row).as_chunks::<N>().0.as_chunks::<2>().0;
        let Size { width, height } = self;
        let (y, uv) = planes.split_at_mut(width * height);
        for (row, dst) in y.chunks_mut(width).enumerate() {
            for (p, &value) in dst.iter_mut().zip(light(row)) {
                *p = sample(value);
            }
        }
        let (u, v) = uv.split_at_mut(uv.len() / 2);
        let half = width.div_ceil(2);
        for (row, (u, v)) in u.chunks_mut(half).zip(v.chunks_mut(half)).enumerate() {
            for ((u, v), &[a, b]) in u.iter_mut().zip(v).zip(pairs(row)) {
                *u = sample(a);
                *v = sample(b);
            }
        }
    }
}

impl DecodedFrame {
    fn wide(&self, luma: &Rows, chroma: &Rows, processors: usize, planes: &mut [u8]) {
        let format = if self.full_range { Format::FullRange } else { Format::VideoRange };
        let color = SourceColor { matrix: self.matrix, primaries: 3, transfer: self.transfer };
        let Size { width, height } = self.size;
        let area = width * height;
        let uv_width = width.div_ceil(2);
        let (y, uv) = planes.split_at_mut(area);
        let (u, v) = uv.split_at_mut(uv.len() / 2);
        let rows = crate::color::rows(self.size, processors);
        let parts =
            y.chunks_mut(rows * width).zip(u.chunks_mut(rows / 2 * uv_width)).zip(v.chunks_mut(rows / 2 * uv_width));
        crate::color::render(parts.enumerate(), |(part, ((y, u), v))| {
            let mut top = part * rows;
            let band = (1 << 16) / width * 2;
            let mut input = Vec::new();
            let mut out = Vec::new();
            let ys = y.chunks_mut(band * width);
            let cs = u.chunks_mut(band / 2 * uv_width).zip(v.chunks_mut(band / 2 * uv_width));
            for (y, (u, v)) in ys.zip(cs) {
                let size = Size { width, height: y.len() / width };
                let end = top + size.height;
                input.clear();
                for (src, rows) in [(luma, top..end), (chroma, top / 2..end.div_ceil(2))] {
                    for row in rows {
                        let bytes = src.row(row);
                        if self.packing == Packing::P010 {
                            input.extend(bytes.as_chunks::<2>().0.iter().copied().map(eight_bits));
                        } else {
                            input.extend_from_slice(bytes);
                        }
                    }
                }
                let frame = Frame::new(format, width, size.height, &input, color).expect("complete pairs of rows");
                out.resize(input.len(), 0);
                Color { matrix: Matrix::Bt709, full_range: false }
                    .planes(&frame.bgra(true, 1), size, Order::Bgra, 1, &mut out)
                    .expect("same size as the input planes");
                let (light, uv) = out.split_at(y.len());
                y.copy_from_slice(light);
                u.copy_from_slice(&uv[..u.len()]);
                v.copy_from_slice(&uv[u.len()..]);
                top = end;
            }
        });
    }
}

use crate::Size;
use std::sync::Mutex;
use std::thread;

#[derive(Clone, Copy)]
pub enum Matrix {
    Bt601,
    Bt709,
}

#[derive(Clone, Copy)]
pub enum Order {
    Rgba,
    Bgra,
}

#[derive(Clone, Copy)]
pub struct Color {
    pub matrix: Matrix,
    pub full_range: bool,
}

struct Weights {
    red: f64,
    green: f64,
    blue: f64,
    luma: f64,
    chroma: f64,
    base: i32,
}

fn fixed(value: f64) -> i32 {
    (value * 65536.0).round() as i32
}

pub(crate) fn rows(size: Size, processors: usize) -> usize {
    let count = (size.width * size.height / (1 << 18)).min(processors).clamp(1, 8);
    size.height.div_ceil(2).div_ceil(count) * 2
}

pub(crate) fn render<T: Send>(parts: impl ExactSizeIterator<Item = T> + Send, run: impl Fn(T) + Sync) {
    if parts.len() <= 1 {
        return parts.for_each(run);
    }
    let helpers = parts.len() - 1;
    let parts = Mutex::new(parts);
    let work = || {
        while let Some(part) = parts.lock().ok().and_then(|mut p| p.next()) {
            run(part);
        }
    };
    thread::scope(|scope| {
        for _ in 0..helpers {
            if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                break;
            }
        }
        work();
    });
}

impl Color {
    fn weights(self) -> Weights {
        let (red, blue) = match self.matrix {
            Matrix::Bt601 => (0.299, 0.114),
            Matrix::Bt709 => (0.2126, 0.0722),
        };
        let (luma, chroma, base) = if self.full_range { (1.0, 1.0, 0) } else { (219.0 / 255.0, 224.0 / 255.0, 16) };
        Weights { red, green: 1.0 - red - blue, blue, luma, chroma, base }
    }

    pub(crate) fn channel(self, index: usize) -> ([f64; 3], i32) {
        let w = self.weights();
        let [to_blue, to_red] = [w.blue, w.red].map(|own| w.chroma / (2.0 - 2.0 * own));
        match index {
            0 => ([w.red, w.green, w.blue].map(|share| share * w.luma), w.base),
            1 => ([-w.red * to_blue, -w.green * to_blue, (1.0 - w.blue) * to_blue], 128),
            _ => ([(1.0 - w.red) * to_red, -w.green * to_red, -w.blue * to_red], 128),
        }
    }

    pub fn planes(self, pixels: &[u8], size: Size, order: Order, processors: usize, output: &mut [u8]) -> Option<()> {
        let count = size.bytes()?;
        let width = size.width;
        let area = width * size.height;
        if output.len() != count || pixels.len() != area * 4 {
            return None;
        }
        let w = self.weights();
        let [r, g, b] = [w.red, w.green, w.blue].map(fixed);
        let [yr, yg, yb] = [w.red, w.green, w.blue].map(|c| fixed(c * w.luma));
        let lights = |weight: i32| -> [i32; 256] { std::array::from_fn(|value| value as i32 * weight) };
        let (red_light, green_light, blue_light) = (lights(yr), lights(yg), lights(yb));
        let scale_u = fixed(w.chroma / 2.0 / (1.0 - w.blue));
        let scale_v = fixed(w.chroma / 2.0 / (1.0 - w.red));

        let (y, uv) = output.split_at_mut(area);
        let (u, v) = uv.split_at_mut(uv.len() / 2);
        let line = width.div_ceil(2);
        let band = rows(size, processors);
        let chroma = band / 2 * line;
        let planes = y.chunks_mut(width * band).zip(u.chunks_mut(chroma)).zip(v.chunks_mut(chroma));
        let input = pixels.as_chunks::<4>().0.chunks(width * band);
        let convert = |red: usize, blue: usize| {
            render(planes.zip(input), |(((y, u), v), src)| {
                for (p, value) in src.iter().zip(y) {
                    let light = red_light[usize::from(p[red])]
                        + green_light[usize::from(p[1])]
                        + blue_light[usize::from(p[blue])];
                    *value = (((light + 32768) >> 16) + w.base).min(255) as u8;
                }
                for ((pair, us), vs) in src.chunks(2 * width).zip(u.chunks_mut(line)).zip(v.chunks_mut(line)) {
                    let top = &pair[..width];
                    let bottom = &pair[pair.len() - width..];
                    let ((top, top_tail), (bottom, bottom_tail)) = (top.as_chunks::<2>(), bottom.as_chunks::<2>());
                    let mut outputs = us.iter_mut().zip(vs.iter_mut());
                    for ((a, bottom), (u, v)) in top.iter().zip(bottom).zip(&mut outputs) {
                        let sum = |i: usize| {
                            i32::from(a[0][i]) + i32::from(a[1][i]) + i32::from(bottom[0][i]) + i32::from(bottom[1][i])
                        };
                        let (x, z) = (sum(red), sum(blue));
                        let gray = x * r + sum(1) * g + z * b;
                        *u = component(z, gray, scale_u);
                        *v = component(x, gray, scale_v);
                    }
                    if let ([a], [bottom], Some((u, v))) = (top_tail, bottom_tail, outputs.next()) {
                        let sum = |i: usize| 2 * (i32::from(a[i]) + i32::from(bottom[i]));
                        let (x, z) = (sum(red), sum(blue));
                        let gray = x * r + sum(1) * g + z * b;
                        *u = component(z, gray, scale_u);
                        *v = component(x, gray, scale_v);
                    }
                }
            });
        };
        match order {
            Order::Rgba => convert(0, 2),
            Order::Bgra => convert(2, 0),
        }
        Some(())
    }

    pub fn pixels(self, planes: &[u8], size: Size, order: Order, processors: usize, output: &mut [u8]) -> Option<()> {
        if planes.len() != size.bytes()? {
            return None;
        }
        let width = size.width;
        let area = width * size.height;
        let w = self.weights();
        let gain = fixed(1.0 / w.luma);
        let coeffs = YuvCoeffs {
            base: w.base,
            gain,
            bias: 32768 - w.base * gain,
            red: fixed(2.0 * (1.0 - w.red) / w.chroma),
            blue: fixed(2.0 * (1.0 - w.blue) / w.chroma),
            green_red: fixed(2.0 * (1.0 - w.red) * w.red / w.green / w.chroma),
            green_blue: fixed(2.0 * (1.0 - w.blue) * w.blue / w.green / w.chroma),
        };
        let (y, uv) = planes.split_at(area);
        let (u, v) = uv.split_at(uv.len() / 2);
        if output.len() != area * 4 {
            return None;
        }
        let line = width.div_ceil(2);
        let band = rows(size, processors);
        let full = self.full_range;
        let run = |paint_pair: fn(&mut [[u8; 4]], &mut [[u8; 4]], &[u8], &[u8], &[u8], &[u8], YuvCoeffs),
                   paint_one: fn(&mut [[u8; 4]], &[u8], &[u8], &[u8], YuvCoeffs),
                   output: &mut [u8]| {
            let parts = output.as_chunks_mut::<4>().0.chunks_mut(band * width).enumerate();
            render(parts, |(part, out)| {
                let mut gray_lut = None;
                let y_band = &y[part * band * width..][..out.len()];
                let uv_base = (part * band / 2) * line;
                for (pair_idx, (dst_pair, y_pair)) in
                    out.chunks_mut(2 * width).zip(y_band.chunks(2 * width)).enumerate()
                {
                    let start = uv_base + pair_idx * line;
                    let u_row = &u[start..start + line];
                    let v_row = &v[start..start + line];
                    if neutral(u_row) && neutral(v_row) {
                        for (dst, light) in dst_pair.chunks_mut(width).zip(y_pair.chunks(width)) {
                            if full {
                                grayscale_full(dst, light);
                            } else {
                                grayscale_lim(dst, light, coeffs.base, coeffs.gain, &mut gray_lut);
                            }
                        }
                        continue;
                    }
                    if dst_pair.len() == 2 * width {
                        let (dt, db) = dst_pair.split_at_mut(width);
                        let (yt, yb) = y_pair.split_at(width);
                        paint_pair(dt, db, yt, yb, u_row, v_row, coeffs);
                    } else {
                        paint_one(dst_pair, y_pair, u_row, v_row, coeffs);
                    }
                }
            });
        };
        match (full, order) {
            (true, Order::Rgba) => run(paint_pair_full::<false>, paint_one_full::<false>, output),
            (true, Order::Bgra) => run(paint_pair_full::<true>, paint_one_full::<true>, output),
            (false, Order::Rgba) => run(paint_pair_lim::<false>, paint_one_lim::<false>, output),
            (false, Order::Bgra) => run(paint_pair_lim::<true>, paint_one_lim::<true>, output),
        }
        Some(())
    }
}

#[derive(Clone, Copy)]
struct YuvCoeffs {
    base: i32,
    gain: i32,
    bias: i32,
    red: i32,
    blue: i32,
    green_red: i32,
    green_blue: i32,
}

#[inline(always)]
fn pack_full<const BGRA: bool>(y: u8, dr: i16, dg: i16, db: i16) -> [u8; 4] {
    let y = i16::from(y);
    let r = (y + dr).clamp(0, 255) as u8;
    let g = (y + dg).clamp(0, 255) as u8;
    let b = (y + db).clamp(0, 255) as u8;
    if BGRA { [b, g, r, 255] } else { [r, g, b, 255] }
}

#[inline(always)]
fn pack_lim<const BGRA: bool>(light: i32, rt: i32, gt: i32, bt: i32) -> [u8; 4] {
    let r = (((light + rt) >> 16) as i16).clamp(0, 255) as u8;
    let g = (((light + gt) >> 16) as i16).clamp(0, 255) as u8;
    let b = (((light + bt) >> 16) as i16).clamp(0, 255) as u8;
    if BGRA { [b, g, r, 255] } else { [r, g, b, 255] }
}

#[inline(always)]
fn full_offsets(cb: u8, cr: u8, c: YuvCoeffs) -> (i16, i16, i16) {
    let (cb, cr) = (i32::from(cb) - 128, i32::from(cr) - 128);
    (
        ((cr * c.red + 32768) >> 16) as i16,
        ((-cr * c.green_red - cb * c.green_blue + 32768) >> 16) as i16,
        ((cb * c.blue + 32768) >> 16) as i16,
    )
}

#[inline(always)]
fn lim_offsets(cb: u8, cr: u8, c: YuvCoeffs) -> (i32, i32, i32) {
    let (cb, cr) = (i32::from(cb) - 128, i32::from(cr) - 128);
    (cr * c.red + c.bias, -cr * c.green_red - cb * c.green_blue + c.bias, cb * c.blue + c.bias)
}

fn paint_pair_full<const BGRA: bool>(
    dt: &mut [[u8; 4]],
    db: &mut [[u8; 4]],
    yt: &[u8],
    yb: &[u8],
    u: &[u8],
    v: &[u8],
    c: YuvCoeffs,
) {
    #[cfg(test)]
    TINTS.set(TINTS.get() + dt.len() + db.len());
    let half = dt.len() / 2;
    let ((dtp, dtl), (dbp, dbl)) = (dt.as_chunks_mut::<2>(), db.as_chunks_mut::<2>());
    let ((ytp, ytl), (ybp, ybl)) = (yt.as_chunks::<2>(), yb.as_chunks::<2>());
    for ((((dt, db), yt), yb), (&cb, &cr)) in
        dtp.iter_mut().zip(dbp).zip(ytp).zip(ybp).zip(u[..half].iter().zip(&v[..half]))
    {
        let (dr, dg, db_off) = full_offsets(cb, cr, c);
        *dt = [pack_full::<BGRA>(yt[0], dr, dg, db_off), pack_full::<BGRA>(yt[1], dr, dg, db_off)];
        *db = [pack_full::<BGRA>(yb[0], dr, dg, db_off), pack_full::<BGRA>(yb[1], dr, dg, db_off)];
    }
    if let ([dt], [db], [yt], [yb]) = (dtl, dbl, ytl, ybl) {
        let (dr, dg, db_off) = full_offsets(u[half], v[half], c);
        *dt = pack_full::<BGRA>(*yt, dr, dg, db_off);
        *db = pack_full::<BGRA>(*yb, dr, dg, db_off);
    }
}

fn paint_one_full<const BGRA: bool>(dst: &mut [[u8; 4]], y_row: &[u8], u: &[u8], v: &[u8], c: YuvCoeffs) {
    #[cfg(test)]
    TINTS.set(TINTS.get() + dst.len());
    let half = dst.len() / 2;
    let (pairs, last) = dst.as_chunks_mut::<2>();
    let (ypairs, ylast) = y_row.as_chunks::<2>();
    for ((p, l), (&cb, &cr)) in pairs.iter_mut().zip(ypairs).zip(u[..half].iter().zip(&v[..half])) {
        let (dr, dg, db_off) = full_offsets(cb, cr, c);
        *p = [pack_full::<BGRA>(l[0], dr, dg, db_off), pack_full::<BGRA>(l[1], dr, dg, db_off)];
    }
    if let ([p], [l]) = (last, ylast) {
        let (dr, dg, db_off) = full_offsets(u[half], v[half], c);
        *p = pack_full::<BGRA>(*l, dr, dg, db_off);
    }
}

fn paint_pair_lim<const BGRA: bool>(
    dt: &mut [[u8; 4]],
    db: &mut [[u8; 4]],
    yt: &[u8],
    yb: &[u8],
    u: &[u8],
    v: &[u8],
    c: YuvCoeffs,
) {
    #[cfg(test)]
    TINTS.set(TINTS.get() + dt.len() + db.len());
    let half = dt.len() / 2;
    let ((dtp, dtl), (dbp, dbl)) = (dt.as_chunks_mut::<2>(), db.as_chunks_mut::<2>());
    let ((ytp, ytl), (ybp, ybl)) = (yt.as_chunks::<2>(), yb.as_chunks::<2>());
    for ((((dt, db), yt), yb), (&cb, &cr)) in
        dtp.iter_mut().zip(dbp).zip(ytp).zip(ybp).zip(u[..half].iter().zip(&v[..half]))
    {
        let (rt, gt, bt) = lim_offsets(cb, cr, c);
        *dt = [
            pack_lim::<BGRA>(i32::from(yt[0]) * c.gain, rt, gt, bt),
            pack_lim::<BGRA>(i32::from(yt[1]) * c.gain, rt, gt, bt),
        ];
        *db = [
            pack_lim::<BGRA>(i32::from(yb[0]) * c.gain, rt, gt, bt),
            pack_lim::<BGRA>(i32::from(yb[1]) * c.gain, rt, gt, bt),
        ];
    }
    if let ([dt], [db], [yt], [yb]) = (dtl, dbl, ytl, ybl) {
        let (rt, gt, bt) = lim_offsets(u[half], v[half], c);
        *dt = pack_lim::<BGRA>(i32::from(*yt) * c.gain, rt, gt, bt);
        *db = pack_lim::<BGRA>(i32::from(*yb) * c.gain, rt, gt, bt);
    }
}

fn paint_one_lim<const BGRA: bool>(dst: &mut [[u8; 4]], y_row: &[u8], u: &[u8], v: &[u8], c: YuvCoeffs) {
    #[cfg(test)]
    TINTS.set(TINTS.get() + dst.len());
    let half = dst.len() / 2;
    let (pairs, last) = dst.as_chunks_mut::<2>();
    let (ypairs, ylast) = y_row.as_chunks::<2>();
    for ((p, l), (&cb, &cr)) in pairs.iter_mut().zip(ypairs).zip(u[..half].iter().zip(&v[..half])) {
        let (rt, gt, bt) = lim_offsets(cb, cr, c);
        *p = [
            pack_lim::<BGRA>(i32::from(l[0]) * c.gain, rt, gt, bt),
            pack_lim::<BGRA>(i32::from(l[1]) * c.gain, rt, gt, bt),
        ];
    }
    if let ([p], [l]) = (last, ylast) {
        let (rt, gt, bt) = lim_offsets(u[half], v[half], c);
        *p = pack_lim::<BGRA>(i32::from(*l) * c.gain, rt, gt, bt);
    }
}

#[inline(never)]
fn grayscale_full(dst: &mut [[u8; 4]], light: &[u8]) {
    for (out, &gray) in dst.iter_mut().zip(light) {
        *out = (0xff00_0000 | u32::from(gray) * 0x0001_0101).to_le_bytes();
    }
}

#[inline(never)]
fn grayscale_lim(dst: &mut [[u8; 4]], light: &[u8], base: i32, gain: i32, lut: &mut Option<[u32; 256]>) {
    let table = lut.get_or_insert_with(|| {
        std::array::from_fn(|val| {
            let level = ((val as i32 - base) * gain + 32768) >> 16;
            0xff00_0000 | (level.clamp(0, 255) as u32) * 0x0001_0101
        })
    });
    for (out, &value) in dst.iter_mut().zip(light) {
        *out = table[usize::from(value)].to_le_bytes();
    }
}

fn neutral(row: &[u8]) -> bool {
    let (blocks, tail) = row.as_chunks::<16>();
    blocks.iter().all(|block| *block == [128; 16]) && tail.iter().all(|&value| value == 128)
}

#[cfg(test)]
thread_local! {
    static TINTS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[test]
fn neutral_rows_skip_tints_and_keep_the_last_chroma_sample() {
    let color = Color { matrix: Matrix::Bt709, full_range: true };
    let size = Size { width: 257, height: 3 };
    let mut planes = vec![128; size.bytes().unwrap()];
    let mut pixels = vec![0; 257 * 3 * 4];
    for (i, y) in planes[..257 * 3].iter_mut().enumerate() {
        *y = i as u8;
    }
    TINTS.set(0);
    color.pixels(&planes, size, Order::Bgra, 1, &mut pixels).unwrap();
    assert_eq!(TINTS.get(), 0);
    for (i, pixel) in pixels.chunks_exact(4).enumerate() {
        assert_eq!(pixel, [i as u8, i as u8, i as u8, 255]);
    }
    *planes.last_mut().unwrap() = 255;
    color.pixels(&planes, size, Order::Bgra, 1, &mut pixels).unwrap();
    assert_eq!(TINTS.get(), 257);
    assert!(pixels[pixels.len() - 2] > 2);
}

fn component(value: i32, gray: i32, scale: i32) -> u8 {
    let product = i64::from((value << 16) - gray) * i64::from(scale);
    (128 + ((product + (1 << 33) + (product >> 63)) >> 34)).clamp(0, 255) as u8
}

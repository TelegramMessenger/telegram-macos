#![forbid(unsafe_code)]
#[derive(Debug, PartialEq, Eq)]
pub enum Failure {
    Unsupported,
    Malformed,
    TooLarge,
    TooLong,
}
use Failure::*;
#[derive(Clone, Copy)]
struct Format {
    float: bool,
    channels: usize,
    rate: usize,
    n: usize,
}
fn u16(x: &[u8]) -> u16 {
    u16::from_le_bytes(x[..2].try_into().unwrap())
}
fn u32(x: &[u8]) -> u32 {
    u32::from_le_bytes(x[..4].try_into().unwrap())
}
fn format(x: &[u8]) -> Result<Format, Failure> {
    if x.len() < 16 {
        return Err(Malformed);
    }
    let mut tag = u16(x);
    let c = u16(&x[2..]) as usize;
    let r = u32(&x[4..]) as usize;
    let bits = u16(&x[14..]) as usize;
    if tag == 0xfffe {
        if x.len() < 40
            || u16(&x[16..]) < 22
            || !(1..=bits.max(1)).contains(&(u16(&x[18..]) as usize))
        {
            return Err(Malformed);
        }
        if x[26..40] != [0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71][..] {
            return Err(Unsupported);
        }
        tag = u16(&x[24..]);
    }
    if !matches!(tag, 1 | 3) {
        return Err(Unsupported);
    }
    if !(1..=8).contains(&c) || !(8000..=192000).contains(&r) {
        return Err(Malformed);
    }
    if !matches!(bits, 8 | 16 | 24 | 32 | 64) || if tag == 3 { bits < 32 } else { bits > 32 } {
        return Err(Unsupported);
    }
    let n = bits / 8;
    if u16(&x[12..]) as usize != c * n {
        return Err(Malformed);
    }
    Ok(Format {
        float: tag == 3,
        channels: c,
        rate: r,
        n,
    })
}
fn sox_data(x: &[u8], size: usize) -> Option<()> {
    let placeholder = 0x7fff_0000;
    let mut pos = 12usize;
    loop {
        let head = x.get(pos..)?.first_chunk::<8>()?;
        let count = u32(&head[4..]) as usize;
        if &head[..4] == b"data" {
            let promised = pos.checked_add(count)?.checked_add(count % 2)?;
            return (count >= placeholder && promised == size).then_some(());
        }
        pos = pos.checked_add(8)?.checked_add(count)?.checked_add(count % 2)?;
    }
}
fn chunks(x: &[u8]) -> Result<(Format, &[u8]), Failure> {
    let size = u32(&x[4..]) as usize;
    let lame_data = i32::MAX as usize;
    let lame = size == lame_data + 36
        && x[12..].starts_with(b"fmt \x10\0\0\0\x01\0")
        && x.get(34..40) == Some(b"\x10\0data");
    let sox = size > x.len().saturating_sub(8) && sox_data(x, size).is_some();
    let streamed = lame || sox || size == u32::MAX as usize;
    if size < 4 || (!streamed && size > x.len() - 8) {
        return Err(Malformed);
    }
    let end = if streamed { x.len() } else { 8 + size };
    let mut pos = 12;
    let mut fmt = None;
    let mut samples = None;
    while pos < end {
        if end - pos < 8 {
            return Err(Malformed);
        }
        let count = u32(&x[pos + 4..]) as usize;
        let start = pos + 8;
        let id = &x[pos..pos + 4];
        let count = if streamed && id == b"data" {
            let unknown = if lame { lame_data } else { u32::MAX as usize };
            if !sox && count != unknown {
                return Err(Malformed);
            }
            let left = end - start;
            let padded = sox
                && left % 2 == 0
                && x.ends_with(&[0])
                && fmt.is_some_and(|f: Format| (left - 1) % (f.channels * f.n) == 0);
            left - usize::from(padded)
        } else {
            count
        };
        if count > end - start {
            return Err(Malformed);
        }
        let body = &x[start..start + count];
        match id {
            b"fmt " => {
                if fmt.is_some() {
                    return Err(Malformed);
                }
                fmt = Some(format(body)?);
            }
            b"data" => {
                if fmt.is_none() || samples.is_some() {
                    return Err(Malformed);
                }
                samples = Some(body);
            }
            _ => {}
        }
        pos = (start + count).saturating_add(count % 2).min(end);
    }
    Ok((fmt.ok_or(Malformed)?, samples.ok_or(Malformed)?))
}
fn sanitize(s: f32) -> f32 {
    if s.is_finite() { s.clamp(-4., 4.) } else { 0. }
}

fn convert_planes<const N: usize>(
    pcm: &[u8],
    output: &mut [u8],
    channels: usize,
    frames: usize,
    convert: impl Fn([u8; N]) -> f32,
) {
    let samples = pcm.as_chunks::<N>().0;
    let values = output.as_chunks_mut::<4>().0;
    if channels == 1 {
        for (&sample, value) in samples.iter().zip(values) {
            *value = convert(sample).to_le_bytes();
        }
        return;
    }
    if channels == 2 {
        let (left, right) = values.split_at_mut(frames);
        for (&[a, b], (l, r)) in samples.as_chunks::<2>().0.iter().zip(left.iter_mut().zip(right)) {
            *l = convert(a).to_le_bytes();
            *r = convert(b).to_le_bytes();
        }
        return;
    }
    for (channel, plane) in output.chunks_exact_mut(frames * 4).enumerate() {
        let start = channel * N;
        for (frame, sample) in pcm
            .chunks_exact(channels * N)
            .zip(plane.chunks_exact_mut(4))
        {
            let value = convert(frame[start..start + N].try_into().unwrap());
            sample.copy_from_slice(&value.to_le_bytes());
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub max_file_bytes: i64,
    pub max_seconds: f64,
    pub max_payload_bytes: i64,
    pub min_sample_rate: i64,
    pub max_sample_rate: i64,
    pub max_channels: i64,
}
impl Limits {
    pub const PLUGIN: Self = Self {
        max_file_bytes: 2 << 20,
        max_seconds: 60.,
        max_payload_bytes: 24 << 20,
        min_sample_rate: 8000,
        max_sample_rate: 48000,
        max_channels: 2,
    };
    pub const STANDARD: Self = Self {
        max_file_bytes: 32 << 20,
        max_seconds: 600.,
        max_payload_bytes: 240 << 20,
        ..Self::PLUGIN
    };
    pub const UNTRUSTED: Self = Self {
        max_file_bytes: 512 << 10,
        max_seconds: 8.,
        max_payload_bytes: 4 << 20,
        ..Self::PLUGIN
    };
}

pub fn decode_wav(x: &[u8], extension: &str, limits: Limits) -> Result<Vec<u8>, Failure> {
    if extension.len() > 8 || !extension.eq_ignore_ascii_case("wav") {
        return Err(Unsupported);
    }
    if x.is_empty() || x.len() as i128 > limits.max_file_bytes as i128 {
        return Err(TooLarge);
    }
    if x.len() < 12 || &x[..4] != b"RIFF" || &x[8..12] != b"WAVE" {
        return Err(Unsupported);
    }
    let (f, pcm) = chunks(x)?;
    if f.rate as i64 > limits.max_sample_rate || f.channels as i64 > limits.max_channels {
        return Err(Unsupported);
    }
    let align = f.n * f.channels;
    if pcm.len() % align != 0 {
        return Err(Malformed);
    }
    let frames = pcm.len() / align;
    let duration = limits.max_seconds * f.rate as f64;
    let max_frames = if duration > 0. { duration as usize } else { 0 };
    if frames > max_frames
        || frames as i128 > (limits.max_payload_bytes as i128 - 16) / (4 * f.channels as i128)
    {
        return Err(TooLong);
    }
    if frames == 0 || (f.rate as i64) < limits.min_sample_rate {
        return Err(Malformed);
    }
    let mut v = Vec::new();
    let size = frames
        .checked_mul(4 * f.channels)
        .and_then(|n| n.checked_add(16))
        .ok_or(TooLong)?;
    v.try_reserve_exact(size).map_err(|_| TooLong)?;
    v.extend_from_slice(b"TGA1");
    v.extend_from_slice(&1u16.to_le_bytes());
    v.extend_from_slice(&[f.channels as u8, 0]);
    v.extend_from_slice(&(f.rate as u32).to_le_bytes());
    v.extend_from_slice(&(u32::try_from(frames).map_err(|_| TooLong)?).to_le_bytes());
    v.resize(size, 0);
    let output = &mut v[16..];
    match (f.float, f.n) {
        (false, 1) => convert_planes::<1>(pcm, output, f.channels, frames, |[x]| {
            (x as i32 - 128) as f32 / 128.
        }),
        (false, 2) => convert_planes::<2>(pcm, output, f.channels, frames, |x| {
            i16::from_le_bytes(x) as f32 / 32768.
        }),
        (false, 3) => convert_planes::<3>(pcm, output, f.channels, frames, |[a, b, c]| {
            i32::from_le_bytes([0, a, b, c]) as f32 / 2147483648.
        }),
        (false, 4) => convert_planes::<4>(pcm, output, f.channels, frames, |x| {
            i32::from_le_bytes(x) as f32 / 2147483648.
        }),
        (true, 4) => convert_planes::<4>(pcm, output, f.channels, frames, |x| {
            sanitize(f32::from_le_bytes(x))
        }),
        (true, 8) => convert_planes::<8>(pcm, output, f.channels, frames, |x| {
            sanitize(f64::from_le_bytes(x) as f32)
        }),
        _ => return Err(Unsupported),
    }
    Ok(v)
}

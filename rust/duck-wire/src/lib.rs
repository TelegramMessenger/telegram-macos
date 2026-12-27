#![forbid(unsafe_code)]

pub const MAX_PAYLOAD: usize = 80 * 1024;
pub const MAX_ADDS: usize = 32;
pub const MAX_NAME: usize = 64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorSpace {
    Srgb,
    DisplayP3,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WelcomeStatus {
    Ok,
    UnsupportedVersion,
    BadConfiguration,
    Unavailable,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RenderStatus {
    Ok,
    NoModel,
    UnknownPose,
    Failed,
    BadRequest,
}

#[derive(Debug, PartialEq)]
pub struct Add {
    pub name: String,
    pub value: f32,
}

#[derive(Debug, PartialEq)]
pub enum Message {
    Hello {
        version: u16,
        width: i64,
        height: i64,
        slots: i64,
        color_space: ColorSpace,
    },
    Welcome {
        version: u16,
        oldest: u16,
        status: WelcomeStatus,
        slots: i64,
        width: i64,
        height: i64,
        slot_bytes: i64,
        converts: bool,
    },
    Render {
        sequence: u32,
        slot: i64,
        width: i64,
        height: i64,
        style: u8,
        pose: String,
        sample: f64,
        dim: f32,
        look_x: f32,
        look_y: f32,
        adds: Vec<Add>,
    },
    Rendered {
        sequence: u32,
        slot: i64,
        status: RenderStatus,
        width: i64,
        height: i64,
        converted: bool,
        beak: Option<[f32; 2]>,
        micros: u32,
    },
}

fn write_name(out: &mut [u8], pos: &mut usize, value: &str) -> Option<()> {
    let mut end = value.len().min(MAX_NAME);
    while !value.is_char_boundary(end) {
        end -= 1;
    }
    let next = pos.checked_add(1 + end)?;
    if next > out.len() {
        return None;
    }
    out[*pos] = end as u8;
    out[*pos + 1..next].copy_from_slice(&value.as_bytes()[..end]);
    *pos = next;
    Some(())
}

fn put_bytes(out: &mut [u8], pos: &mut usize, bytes: &[u8]) -> Option<()> {
    let next = pos.checked_add(bytes.len())?;
    if next > out.len() {
        return None;
    }
    out[*pos..next].copy_from_slice(bytes);
    *pos = next;
    Some(())
}

fn put_size(out: &mut [u8], pos: &mut usize, width: i64, height: i64) -> Option<()> {
    put_bytes(out, pos, &(width.clamp(0, u16::MAX as i64) as u16).to_le_bytes())?;
    put_bytes(out, pos, &(height.clamp(0, u16::MAX as i64) as u16).to_le_bytes())
}

pub fn encode_hello(version: u16, width: i64, height: i64, slots: i64, color_space: ColorSpace, out: &mut [u8]) -> Option<usize> {
    let mut pos = 4;
    put_bytes(out, &mut pos, &[1])?;
    put_bytes(out, &mut pos, &version.to_le_bytes())?;
    put_size(out, &mut pos, width, height)?;
    put_bytes(out, &mut pos, &[slots.clamp(0, 255) as u8, color_space as u8])?;
    out[..4].copy_from_slice(&((pos - 4) as u32).to_le_bytes());
    Some(pos)
}

pub fn encode_welcome(
    version: u16,
    oldest: u16,
    status: WelcomeStatus,
    slots: i64,
    width: i64,
    height: i64,
    slot_bytes: i64,
    converts: bool,
    out: &mut [u8],
) -> Option<usize> {
    let mut pos = 4;
    put_bytes(out, &mut pos, &[2])?;
    put_bytes(out, &mut pos, &version.to_le_bytes())?;
    put_bytes(out, &mut pos, &oldest.to_le_bytes())?;
    put_bytes(out, &mut pos, &[status as u8, slots.clamp(0, 255) as u8])?;
    put_size(out, &mut pos, width, height)?;
    put_bytes(out, &mut pos, &(slot_bytes.clamp(0, u32::MAX as i64) as u32).to_le_bytes())?;
    put_bytes(out, &mut pos, &[converts as u8])?;
    out[..4].copy_from_slice(&((pos - 4) as u32).to_le_bytes());
    Some(pos)
}

pub fn encode_render(
    sequence: u32,
    slot: i64,
    width: i64,
    height: i64,
    style: u8,
    pose: &str,
    sample: f64,
    dim: f32,
    look_x: f32,
    look_y: f32,
    adds: &[(&str, f32)],
    out: &mut [u8],
) -> Option<usize> {
    let mut pos = 4;
    put_bytes(out, &mut pos, &[3])?;
    put_bytes(out, &mut pos, &sequence.to_le_bytes())?;
    put_bytes(out, &mut pos, &[slot.clamp(0, 255) as u8])?;
    put_size(out, &mut pos, width, height)?;
    put_bytes(out, &mut pos, &[style])?;
    put_bytes(out, &mut pos, &sample.to_le_bytes())?;
    put_bytes(out, &mut pos, &dim.to_le_bytes())?;
    put_bytes(out, &mut pos, &look_x.to_le_bytes())?;
    put_bytes(out, &mut pos, &look_y.to_le_bytes())?;
    write_name(out, &mut pos, pose)?;
    let count = adds.len().min(MAX_ADDS);
    put_bytes(out, &mut pos, &[count as u8])?;
    for &(add_name, value) in &adds[..count] {
        write_name(out, &mut pos, add_name)?;
        put_bytes(out, &mut pos, &value.to_le_bytes())?;
    }
    out[..4].copy_from_slice(&((pos - 4) as u32).to_le_bytes());
    Some(pos)
}

pub fn encode_rendered(
    sequence: u32,
    slot: i64,
    status: RenderStatus,
    width: i64,
    height: i64,
    converted: bool,
    beak: Option<[f32; 2]>,
    micros: u32,
    out: &mut [u8],
) -> Option<usize> {
    let mut pos = 4;
    put_bytes(out, &mut pos, &[4])?;
    put_bytes(out, &mut pos, &sequence.to_le_bytes())?;
    put_bytes(out, &mut pos, &[slot.clamp(0, 255) as u8, status as u8])?;
    put_size(out, &mut pos, width, height)?;
    put_bytes(out, &mut pos, &[converted as u8 | ((beak.is_some() as u8) << 1)])?;
    for value in beak.unwrap_or_default() {
        put_bytes(out, &mut pos, &value.to_le_bytes())?;
    }
    put_bytes(out, &mut pos, &micros.to_le_bytes())?;
    out[..4].copy_from_slice(&((pos - 4) as u32).to_le_bytes());
    Some(pos)
}

pub fn validate_frame(payload: &[u8], out: &mut [u8]) -> Option<usize> {
    let mut r = Reader(payload);
    let kind = r.byte()?;
    match kind {
        1 => {
            let version = r.u16()?;
            let width = i64::from(r.u16()?);
            let height = i64::from(r.u16()?);
            let slots = i64::from(r.byte()?);
            let color_space = *[ColorSpace::Srgb, ColorSpace::DisplayP3].get(r.byte()? as usize)?;
            r.0.is_empty().then(|| encode_hello(version, width, height, slots, color_space, out))?
        }
        2 => {
            use WelcomeStatus::*;
            let version = r.u16()?;
            let oldest = r.u16()?;
            let status = *[Ok, UnsupportedVersion, BadConfiguration, Unavailable].get(r.byte()? as usize)?;
            let slots = i64::from(r.byte()?);
            let width = i64::from(r.u16()?);
            let height = i64::from(r.u16()?);
            let slot_bytes = i64::from(r.u32()?);
            let converts = r.byte()? != 0;
            r.0.is_empty().then(|| encode_welcome(version, oldest, status, slots, width, height, slot_bytes, converts, out))?
        }
        3 => {
            let _ = r.u32()?;
            let _ = r.byte()?;
            let _ = r.u16()?;
            let _ = r.u16()?;
            let _ = r.byte()?;
            let _ = r.take::<8>()?;
            let _ = r.float()?;
            let _ = r.float()?;
            let _ = r.float()?;
            let _ = r.name_str()?;
            let count = r.byte()? as usize;
            if count > MAX_ADDS {
                return None;
            }
            for _ in 0..count {
                let _ = r.name_str()?;
                let _ = r.float()?;
            }
            if !r.0.is_empty() || payload.len() + 4 > out.len() {
                return None;
            }
            out[..4].copy_from_slice(&(payload.len() as u32).to_le_bytes());
            out[4..4 + payload.len()].copy_from_slice(payload);
            Some(4 + payload.len())
        }
        4 => {
            use RenderStatus::*;
            let sequence = r.u32()?;
            let slot = i64::from(r.byte()?);
            let status = *[Ok, NoModel, UnknownPose, Failed, BadRequest].get(r.byte()? as usize)?;
            let width = i64::from(r.u16()?);
            let height = i64::from(r.u16()?);
            let flags = r.byte()?;
            let bx = r.float()?;
            let by = r.float()?;
            let micros = r.u32()?;
            let beak = (flags & 2 != 0).then_some([bx, by]);
            r.0.is_empty().then(|| encode_rendered(sequence, slot, status, width, height, flags & 1 != 0, beak, micros, out))?
        }
        _ => None,
    }
}

fn name(out: &mut Vec<u8>, value: &str) {
    let mut end = value.len().min(MAX_NAME);
    while !value.is_char_boundary(end) {
        end -= 1;
    }
    out.push(end as u8);
    out.extend_from_slice(&value.as_bytes()[..end]);
}

fn size(out: &mut Vec<u8>, width: i64, height: i64) {
    for value in [width, height] {
        out.extend_from_slice(&(value.clamp(0, u16::MAX as i64) as u16).to_le_bytes());
    }
}

pub fn encode(message: &Message) -> Vec<u8> {
    let capacity = match message {
        Message::Hello { .. } => 13,
        Message::Welcome { .. } => 20,
        Message::Rendered { .. } => 28,
        Message::Render { pose, adds, .. } => {
            37 + pose.len().min(MAX_NAME)
                + adds
                    .iter()
                    .take(MAX_ADDS)
                    .map(|a| 5 + a.name.len().min(MAX_NAME))
                    .sum::<usize>()
        }
    };
    let mut out = Vec::with_capacity(capacity);
    out.extend_from_slice(&[0; 4]);
    let byte = |v: i64| v.clamp(0, 255) as u8;
    match *message {
        Message::Hello {
            version,
            width,
            height,
            slots,
            color_space,
        } => {
            out.push(1);
            out.extend_from_slice(&version.to_le_bytes());
            size(&mut out, width, height);
            out.extend_from_slice(&[byte(slots), color_space as u8]);
        }
        Message::Welcome {
            version,
            oldest,
            status,
            slots,
            width,
            height,
            slot_bytes,
            converts,
        } => {
            out.push(2);
            out.extend_from_slice(&version.to_le_bytes());
            out.extend_from_slice(&oldest.to_le_bytes());
            out.extend_from_slice(&[status as u8, byte(slots)]);
            size(&mut out, width, height);
            out.extend_from_slice(&(slot_bytes.clamp(0, u32::MAX as i64) as u32).to_le_bytes());
            out.push(converts as u8);
        }
        Message::Render {
            sequence,
            slot,
            width,
            height,
            style,
            ref pose,
            sample,
            dim,
            look_x,
            look_y,
            ref adds,
        } => {
            out.push(3);
            out.extend_from_slice(&sequence.to_le_bytes());
            out.push(byte(slot));
            size(&mut out, width, height);
            out.push(style);
            out.extend_from_slice(&sample.to_le_bytes());
            for value in [dim, look_x, look_y] {
                out.extend_from_slice(&value.to_le_bytes());
            }
            name(&mut out, pose);
            out.push(adds.len().min(MAX_ADDS) as u8);
            for add in adds.iter().take(MAX_ADDS) {
                name(&mut out, &add.name);
                out.extend_from_slice(&add.value.to_le_bytes());
            }
        }
        Message::Rendered {
            sequence,
            slot,
            status,
            width,
            height,
            converted,
            beak,
            micros,
        } => {
            out.push(4);
            out.extend_from_slice(&sequence.to_le_bytes());
            out.extend_from_slice(&[byte(slot), status as u8]);
            size(&mut out, width, height);
            out.push(converted as u8 | ((beak.is_some() as u8) << 1));
            for value in beak.unwrap_or_default() {
                out.extend_from_slice(&value.to_le_bytes());
            }
            out.extend_from_slice(&micros.to_le_bytes());
        }
    }
    let length = (out.len() - 4) as u32;
    out[..4].copy_from_slice(&length.to_le_bytes());
    out
}

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (word, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*word)
    }

    fn byte(&mut self) -> Option<u8> {
        Some(self.take::<1>()?[0])
    }
    fn u16(&mut self) -> Option<u16> {
        Some(u16::from_le_bytes(self.take()?))
    }
    fn u32(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take()?))
    }
    fn float(&mut self) -> Option<f32> {
        Some(f32::from_le_bytes(self.take()?))
    }

    fn name_str(&mut self) -> Option<&str> {
        let n = self.byte()? as usize;
        if n > MAX_NAME {
            return None;
        }
        let (name, rest) = self.0.split_at_checked(n)?;
        self.0 = rest;
        std::str::from_utf8(name).ok()
    }

    fn name(&mut self) -> Option<String> {
        Some(self.name_str()?.to_owned())
    }
}

pub fn decode(payload: &[u8]) -> Option<Message> {
    let mut r = Reader(payload);
    let message = match r.byte()? {
        1 => Message::Hello {
            version: r.u16()?,
            width: r.u16()?.into(),
            height: r.u16()?.into(),
            slots: r.byte()?.into(),
            color_space: *[ColorSpace::Srgb, ColorSpace::DisplayP3].get(r.byte()? as usize)?,
        },
        2 => {
            use WelcomeStatus::*;
            Message::Welcome {
                version: r.u16()?,
                oldest: r.u16()?,
                status: *[Ok, UnsupportedVersion, BadConfiguration, Unavailable]
                    .get(r.byte()? as usize)?,
                slots: r.byte()?.into(),
                width: r.u16()?.into(),
                height: r.u16()?.into(),
                slot_bytes: r.u32()?.into(),
                converts: r.byte()? != 0,
            }
        }
        3 => {
            let sequence = r.u32()?;
            let slot = r.byte()?.into();
            let width = r.u16()?.into();
            let height = r.u16()?.into();
            let style = r.byte()?;
            let sample = f64::from_le_bytes(r.take()?);
            let dim = r.float()?;
            let look_x = r.float()?;
            let look_y = r.float()?;
            let pose = r.name()?;
            let count = r.byte()? as usize;
            if count > MAX_ADDS {
                return None;
            }
            let mut adds = Vec::with_capacity(count);
            for _ in 0..count {
                adds.push(Add {
                    name: r.name()?,
                    value: r.float()?,
                });
            }
            Message::Render {
                sequence,
                slot,
                width,
                height,
                style,
                pose,
                sample,
                dim,
                look_x,
                look_y,
                adds,
            }
        }
        4 => {
            use RenderStatus::*;
            let sequence = r.u32()?;
            let slot = r.byte()?.into();
            let status = *[Ok, NoModel, UnknownPose, Failed, BadRequest].get(r.byte()? as usize)?;
            let width = r.u16()?.into();
            let height = r.u16()?.into();
            let flags = r.byte()?;
            let beak = (flags & 2 != 0).then_some([r.float()?, r.float()?]);
            Message::Rendered {
                sequence,
                slot,
                status,
                width,
                height,
                converted: flags & 1 != 0,
                beak,
                micros: r.u32()?,
            }
        }
        _ => return None,
    };
    r.0.is_empty().then_some(message)
}

#[derive(Default)]
pub struct Framer {
    buffer: Vec<u8>,
    broken: bool,
}

impl Framer {
    pub fn broken(&self) -> bool {
        self.broken
    }

    pub fn feed_validated(&mut self, mut input: &[u8], out: &mut Vec<u8>) {
        while !self.broken && !input.is_empty() {
            if self.buffer.len() < 4 {
                let n = input.len().min(4 - self.buffer.len());
                self.buffer.extend_from_slice(&input[..n]);
                input = &input[n..];
            }
            let Some(header) = self.buffer.first_chunk() else {
                return;
            };
            let len = u32::from_le_bytes(*header) as usize;
            if !(1..=MAX_PAYLOAD).contains(&len) {
                self.broken = true;
                return;
            }
            let n = input.len().min(4 + len - self.buffer.len());
            self.buffer.extend_from_slice(&input[..n]);
            input = &input[n..];
            if self.buffer.len() == 4 + len {
                let start = out.len();
                out.resize(start + 4 + len, 0);
                let Some(written) = validate_frame(&self.buffer[4..], &mut out[start..]) else {
                    out.truncate(start);
                    self.broken = true;
                    return;
                };
                out.truncate(start + written);
                self.buffer.clear();
            }
        }
    }

    pub fn feed(&mut self, mut input: &[u8], out: &mut Vec<Message>) {
        while !self.broken && !input.is_empty() {
            if self.buffer.len() < 4 {
                let n = input.len().min(4 - self.buffer.len());
                self.buffer.extend_from_slice(&input[..n]);
                input = &input[n..];
            }
            let Some(header) = self.buffer.first_chunk() else {
                return;
            };
            let len = u32::from_le_bytes(*header) as usize;
            if !(1..=MAX_PAYLOAD).contains(&len) {
                self.broken = true;
                return;
            }
            let n = input.len().min(4 + len - self.buffer.len());
            self.buffer.extend_from_slice(&input[..n]);
            input = &input[n..];
            if self.buffer.len() == 4 + len {
                let Some(message) = decode(&self.buffer[4..]) else {
                    self.broken = true;
                    return;
                };
                out.push(message);
                self.buffer.clear();
            }
        }
    }
}

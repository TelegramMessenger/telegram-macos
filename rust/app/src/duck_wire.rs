use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_duck_wire::{
    ColorSpace, Framer, MAX_ADDS, RenderStatus, WelcomeStatus, encode_hello, encode_render,
    encode_rendered, encode_welcome, validate_frame,
};

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (chunk, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*chunk)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take::<1>()?[0])
    }

    fn u16(&mut self) -> Option<u16> {
        Some(u16::from_le_bytes(self.take()?))
    }

    fn u32(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take()?))
    }

    fn i64(&mut self) -> Option<i64> {
        Some(i64::from_le_bytes(self.take()?))
    }

    fn f32(&mut self) -> Option<f32> {
        Some(f32::from_le_bytes(self.take()?))
    }

    fn f64(&mut self) -> Option<f64> {
        Some(f64::from_le_bytes(self.take()?))
    }

    fn str(&mut self) -> Option<&'a str> {
        let len = self.u32()? as usize;
        let (slice, rest) = self.0.split_at_checked(len)?;
        self.0 = rest;
        std::str::from_utf8(slice).ok()
    }
}

fn encode_border(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut r = Reader(input);
    let Some(kind) = r.u8() else {
        return false;
    };
    let written = match kind {
        1 => (|| {
            let version = r.u16()?;
            let width = r.i64()?;
            let height = r.i64()?;
            let slots = r.i64()?;
            let color_space = *[ColorSpace::Srgb, ColorSpace::DisplayP3].get(r.u8()? as usize)?;
            r.0.is_empty()
                .then(|| encode_hello(version, width, height, slots, color_space, output))?
        })(),
        2 => (|| {
            use WelcomeStatus::*;
            let version = r.u16()?;
            let oldest = r.u16()?;
            let status =
                *[Ok, UnsupportedVersion, BadConfiguration, Unavailable].get(r.u8()? as usize)?;
            let slots = r.i64()?;
            let width = r.i64()?;
            let height = r.i64()?;
            let slot_bytes = r.i64()?;
            let converts = r.u8()? != 0;
            r.0.is_empty().then(|| {
                encode_welcome(
                    version, oldest, status, slots, width, height, slot_bytes, converts, output,
                )
            })?
        })(),
        3 => (|| {
            let sequence = r.u32()?;
            let slot = r.i64()?;
            let width = r.i64()?;
            let height = r.i64()?;
            let style = r.u8()?;
            let sample = r.f64()?;
            let dim = r.f32()?;
            let look_x = r.f32()?;
            let look_y = r.f32()?;
            let pose = r.str()?;
            let count = r.u32()? as usize;
            let mut adds = [("", 0.0f32); MAX_ADDS];
            let mut kept = 0usize;
            for _ in 0..count {
                let name = r.str()?;
                let value = r.f32()?;
                if kept < MAX_ADDS {
                    adds[kept] = (name, value);
                    kept += 1;
                }
            }
            r.0.is_empty().then(|| {
                encode_render(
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
                    &adds[..kept],
                    output,
                )
            })?
        })(),
        4 => (|| {
            use RenderStatus::*;
            let sequence = r.u32()?;
            let slot = r.i64()?;
            let status = *[Ok, NoModel, UnknownPose, Failed, BadRequest].get(r.u8()? as usize)?;
            let width = r.i64()?;
            let height = r.i64()?;
            let flags = r.u8()?;
            let beak_x = r.f32()?;
            let beak_y = r.f32()?;
            let micros = r.u32()?;
            let beak = (flags & 2 != 0).then_some([beak_x, beak_y]);
            r.0.is_empty().then(|| {
                encode_rendered(
                    sequence,
                    slot,
                    status,
                    width,
                    height,
                    flags & 1 != 0,
                    beak,
                    micros,
                    output,
                )
            })?
        })(),
        _ => None,
    };
    written.is_some()
}

fn decode_border(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    validate_frame(input, output).is_some()
}

struct FramerState {
    framer: Framer,
    pending: Vec<u8>,
}

fn framer_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if !input.is_empty() {
                return None;
            }
            Some(Mutex::new(FramerState {
                framer: Framer::default(),
                pending: Vec::new(),
            }))
        },
    )
}

fn framer_feed(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() < 8 {
        return false;
    }
    let Some(cell) = find::<Mutex<FramerState>>(id) else {
        return false;
    };
    let Ok(mut state) = cell.lock() else {
        return false;
    };
    let FramerState { framer, pending } = &mut *state;
    framer.feed_validated(input, pending);
    let broken = u32::from(framer.broken());
    let total = pending.len();
    output[..4].copy_from_slice(&(total as u32).to_le_bytes());
    output[4..8].copy_from_slice(&broken.to_le_bytes());
    if 8 + total <= output.len() {
        output[8..8 + total].copy_from_slice(pending);
        pending.clear();
        return true;
    }
    false
}

fn framer_drain(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        let cell = find::<Mutex<FramerState>>(id)?;
        let mut state = cell.lock().ok()?;
        Some(std::mem::take(&mut state.pending))
    })
}

loom_bridge::border! {
    answer telegram_duck_wire_framer_open = framer_open;
    answer telegram_duck_wire_framer_drain = framer_drain;
}

loom_bridge::border! {
    fill telegram_duck_wire_encode = encode_border;
    fill telegram_duck_wire_decode = decode_border;
    fill telegram_duck_wire_framer_feed = framer_feed;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    #[test]
    fn roundtrips_encode_decode_and_framer() {
        let mut raw = vec![1u8];
        raw.extend_from_slice(&1u16.to_le_bytes());
        raw.extend_from_slice(&242i64.to_le_bytes());
        raw.extend_from_slice(&242i64.to_le_bytes());
        raw.extend_from_slice(&3i64.to_le_bytes());
        raw.push(1);
        let mut frame = [0u8; 32];
        assert!(encode_border(0, &raw, &mut frame));
        let len = u32::from_le_bytes(frame[..4].try_into().unwrap()) as usize;
        assert_eq!(len, 9);

        let mut decoded = [0u8; 32];
        assert!(decode_border(0, &frame[4..4 + len], &mut decoded));
        assert_eq!(&decoded[..4 + len], &frame[..4 + len]);

        let handle = id(framer_open(0, &[])).unwrap();
        let mut out = [0u8; 64];
        assert!(framer_feed(handle, &frame[..4 + len], &mut out));
        let written = u32::from_le_bytes(out[..4].try_into().unwrap()) as usize;
        let broken = u32::from_le_bytes(out[4..8].try_into().unwrap());
        assert_eq!(broken, 0);
        assert_eq!(written, 4 + len);
        assert_eq!(&out[8..8 + written], &frame[..4 + len]);

        assert!(framer_feed(handle, &[0, 0, 0, 0], &mut out));
        assert_eq!(u32::from_le_bytes(out[..4].try_into().unwrap()), 0);
        assert_eq!(u32::from_le_bytes(out[4..8].try_into().unwrap()), 1);
    }
}

use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use telegram_picture_compression::{
    Codes, FAX_MAXIMUM_OUTPUT, FaxReader, LZW_MAXIMUM_OUTPUT, Layout, LzwReader, Scheme,
};

const MAXIMUM_WIDTH: usize = 1 << 20;
const MAXIMUM_INPUT: usize = 256 << 20;
const MAXIMUM_ALIGNMENT: usize = 64;
const POLL_ROWS: usize = 64;

border! {
    answer telegram_lzw_expand = lzw_expand;
    answer telegram_lzw_open = lzw_open;
    answer telegram_lzw_take = lzw_take;
    answer telegram_fax_open = fax_open;
    answer telegram_fax_take = fax_take;
    answer telegram_fax_skip_end = fax_skip_end;
}

border! {
    fill telegram_lzw_step = lzw_step;
    fill telegram_fax_step = fax_step;
}

fn read_u64(rest: &mut &[u8]) -> Option<u64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(u64::from_le_bytes(*head))
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&byte, tail) = rest.split_first()?;
    *rest = tail;
    Some(byte)
}

fn lzw_codes(flags: u8) -> Option<Codes> {
    match flags {
        0 => Some(Codes::Late),
        1 => Some(Codes::Reversed),
        2 => Some(Codes::Early),
        3 => Some(Codes::Reversed),
        _ => None,
    }
}

fn fax_layout(scheme: u8, alignment: usize) -> Option<Layout> {
    if !alignment.is_power_of_two() || alignment > MAXIMUM_ALIGNMENT {
        return None;
    }
    let scheme = match scheme {
        0 => Scheme::Plain,
        1 => Scheme::Lines { is_compared: false },
        2 => Scheme::Lines { is_compared: true },
        3 => Scheme::Compared,
        _ => return None,
    };
    Some(Layout { scheme, alignment })
}

fn bounded_lzw_size(size: u64, input_len: usize) -> Option<usize> {
    let size = usize::try_from(size).ok()?;
    (size <= LZW_MAXIMUM_OUTPUT && input_len <= MAXIMUM_INPUT).then_some(size)
}

fn bounded_fax_output(
    width: u64,
    count: u64,
    input_len: usize,
) -> Option<(usize, usize, usize, usize)> {
    let width = usize::try_from(width).ok()?;
    let count = usize::try_from(count).ok()?;
    if width == 0 || width > MAXIMUM_WIDTH || input_len > MAXIMUM_INPUT {
        return None;
    }
    let row_bytes = width.div_ceil(8);
    let total = row_bytes.checked_mul(count)?;
    if total > FAX_MAXIMUM_OUTPUT {
        return None;
    }
    Some((width, count, row_bytes, total))
}

pub fn lzw_expand(flags: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let codes = lzw_codes(u8::try_from(flags).ok()?)?;
        let size = bounded_lzw_size(read_u64(&mut input)?, input.len())?;
        if size == 0 {
            return Some(vec![0]);
        }
        let paused = Arc::new(AtomicBool::new(false));
        let flag = paused.clone();
        let mut reader = LzwReader::new(input, codes, move || {
            flag.store(true, Ordering::Relaxed);
            true
        });
        let reached = reader.step_chunk(size);
        if !reached && paused.load(Ordering::Relaxed) {
            return Some(vec![1]);
        }
        let data = reader.take_output(size);
        let mut out = Vec::with_capacity(1 + data.len());
        out.push(0);
        out.extend_from_slice(&data);
        Some(out)
    })
}

struct LzwSession {
    reader: LzwReader<Vec<u8>, Box<dyn FnMut() -> bool + Send>>,
    paused: Arc<AtomicBool>,
    size: usize,
    done: bool,
}

pub fn lzw_open(flags: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let codes = lzw_codes(u8::try_from(flags).ok()?)?;
            let size = bounded_lzw_size(read_u64(&mut input)?, input.len())?;
            let paused = Arc::new(AtomicBool::new(false));
            let flag = paused.clone();
            let stop: Box<dyn FnMut() -> bool + Send> = Box::new(move || {
                flag.store(true, Ordering::Relaxed);
                true
            });
            let reader = LzwReader::new(input.to_vec(), codes, stop);
            Some(Mutex::new(LzwSession {
                reader,
                paused,
                size,
                done: size == 0,
            }))
        },
    )
}

pub fn lzw_step(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 1 {
        return false;
    }
    let Some(session) = find::<Mutex<LzwSession>>(id) else {
        return false;
    };
    let Ok(mut guard) = session.lock() else {
        return false;
    };
    if guard.done {
        output[0] = 0;
        return true;
    }
    guard.paused.store(false, Ordering::Relaxed);
    guard.reader.resume();
    let limit = guard.size;
    let reached = guard.reader.step_chunk(limit);
    if !reached && guard.paused.load(Ordering::Relaxed) {
        output[0] = 1;
    } else {
        guard.done = true;
        output[0] = 0;
    }
    true
}

pub fn lzw_take(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let session = find::<Mutex<LzwSession>>(id)?;
        let mut guard = session.lock().ok()?;
        guard.done = true;
        let limit = guard.size;
        Some(guard.reader.take_output(limit))
    })
}

struct FaxSession {
    reader: FaxReader<Vec<u8>, Box<dyn FnMut() -> bool + Send>>,
    paused_eol: Arc<AtomicBool>,
    row_bytes: usize,
    total_rows: usize,
    row_index: usize,
    output: Vec<u8>,
    filled: usize,
    done: bool,
}

pub fn fax_open(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let width = read_u64(&mut input)?;
            let count = read_u64(&mut input)?;
            let scheme = read_u8(&mut input)?;
            let alignment = usize::from(read_u8(&mut input)?);
            let layout = fax_layout(scheme, alignment)?;
            let (width, count, row_bytes, total) = bounded_fax_output(width, count, input.len())?;
            let paused_eol = Arc::new(AtomicBool::new(false));
            let flag = paused_eol.clone();
            let stop: Box<dyn FnMut() -> bool + Send> = Box::new(move || {
                flag.store(true, Ordering::Relaxed);
                true
            });
            let reader = FaxReader::new(input.to_vec(), width, layout, stop);
            let output = vec![0; total];
            Some(Mutex::new(FaxSession {
                reader,
                paused_eol,
                row_bytes,
                total_rows: count,
                row_index: 0,
                output,
                filled: 0,
                done: count == 0,
            }))
        },
    )
}

pub fn fax_step(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 1 {
        return false;
    }
    let Some(session) = find::<Mutex<FaxSession>>(id) else {
        return false;
    };
    let Ok(mut guard) = session.lock() else {
        return false;
    };
    if guard.done {
        output[0] = 0;
        return true;
    }
    let FaxSession {
        reader,
        paused_eol,
        row_bytes,
        total_rows,
        row_index,
        output: decoded,
        filled,
        done,
    } = &mut *guard;
    let batch_end = (*total_rows).min(row_index.saturating_add(POLL_ROWS));
    while *row_index < batch_end {
        paused_eol.store(false, Ordering::Relaxed);
        reader.resume();
        let start = *filled;
        let end = start + *row_bytes;
        let written = reader.read(&mut decoded[start..end]);
        if written == 0 && paused_eol.load(Ordering::Relaxed) {
            output[0] = 2;
            return true;
        }
        *filled += written;
        *row_index += 1;
        if reader.is_finished() {
            *done = true;
            output[0] = 0;
            return true;
        }
    }
    if *row_index >= *total_rows {
        *done = true;
        output[0] = 0;
    } else {
        output[0] = 1;
    }
    true
}

pub fn fax_take(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let session = find::<Mutex<FaxSession>>(id)?;
        let mut guard = session.lock().ok()?;
        guard.done = true;
        let filled = guard.filled;
        guard.output.truncate(filled);
        let position = guard.reader.bit_position() as u64;
        let data = std::mem::take(&mut guard.output);
        let mut out = Vec::with_capacity(8 + data.len());
        out.extend_from_slice(&position.to_le_bytes());
        out.extend_from_slice(&data);
        Some(out)
    })
}

pub fn fax_skip_end(position: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let pos = usize::try_from(position).ok()?;
        if input.len() > MAXIMUM_INPUT {
            return None;
        }
        let mut reader = FaxReader::new(
            input,
            8,
            Layout {
                scheme: Scheme::Plain,
                alignment: 1,
            },
            || false,
        );
        reader.set_bit_position(pos);
        reader.skip_end();
        let mut out = Vec::with_capacity(16);
        out.extend_from_slice(&(reader.bit_position() as u64).to_le_bytes());
        out.extend_from_slice(&(reader.used_bytes() as u64).to_le_bytes());
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        format!("{answer:?}").ends_with("state: 0 }")
    }

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    fn fax_header(width: u64, count: u64, scheme: u8, alignment: u8, data: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(18 + data.len());
        out.extend_from_slice(&width.to_le_bytes());
        out.extend_from_slice(&count.to_le_bytes());
        out.push(scheme);
        out.push(alignment);
        out.extend_from_slice(data);
        out
    }

    #[test]
    fn oversized_and_overflowing_outputs_are_refused_before_allocation() {
        for bad_size in [(LZW_MAXIMUM_OUTPUT as u64) + 1, 1 << 40, u64::MAX] {
            let input = bad_size.to_le_bytes();
            assert!(!is_done(lzw_expand(2, &input)));
            assert!(!is_done(lzw_open(2, &input)));
        }
        assert!(is_done(lzw_expand(2, &(512u64 << 20).to_le_bytes())));
        assert!(!is_done(lzw_expand(9, &100u64.to_le_bytes())));
        assert!(!is_done(lzw_expand(2, &[1, 2, 3])));

        for (w, h, scheme, align) in [
            (0, 10, 0, 1),
            ((MAXIMUM_WIDTH as u64) + 1, 1, 0, 1),
            (1 << 20, 1 << 20, 0, 1),
            (8, (FAX_MAXIMUM_OUTPUT as u64) + 1, 0, 1),
            (u64::MAX, u64::MAX, 0, 1),
            (8, 1, 0, 0),
            (8, 1, 0, 3),
            (8, 1, 4, 1),
        ] {
            assert!(!is_done(fax_open(0, &fax_header(w, h, scheme, align, &[]))));
        }
        assert!(!is_done(fax_open(0, &[0; 10])));
        assert!(!lzw_step(u64::MAX, &[], &mut [0]));
        assert!(!fax_step(u64::MAX, &[], &mut [0]));
        assert!(!lzw_step(0, &[], &mut []));
        assert!(!fax_step(0, &[], &mut []));
    }

    #[test]
    fn lzw_and_fax_round_trip() {
        let mut lzw_in = 100u64.to_le_bytes().to_vec();
        lzw_in.extend_from_slice(&[0x80, 0x0b, 0x60, 0x50, 0x22, 0x0c, 0x0c, 0x85, 0x01]);
        let lzw_out = bytes_of(lzw_expand(2, &lzw_in)).unwrap();
        assert_eq!(lzw_out, [0, 45, 45, 45, 45, 45, 65, 45, 45, 45, 66]);

        let opened = fax_open(0, &fax_header(8, 2, 0, 1, &[0x83, 0x83]));
        let text = format!("{opened:?}");
        let id: u64 = text
            .split(['{', ':', ','])
            .nth(2)
            .unwrap()
            .trim()
            .parse()
            .unwrap();
        let mut state = [9u8];
        assert!(fax_step(id, &[], &mut state));
        assert_eq!(state[0], 0);
        let taken = bytes_of(fax_take(id, &[])).unwrap();
        assert_eq!(&taken[8..], &[0x1f, 0x1f]);
    }
}

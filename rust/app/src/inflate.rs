use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_wire_bytes::{InflateBounds, InflateScratch, adler32, crc32};
use std::cell::RefCell;

const MAX_BLOCKS: usize = 65_536;

thread_local! {
    static SCRATCH: RefCell<InflateScratch> = RefCell::new(InflateScratch::default());
}

enum Format {
    Gzip,
    Zlib,
    Raw,
}

struct Prepared<'a> {
    format: Format,
    body: &'a [u8],
    window: usize,
    expected: usize,
}

fn prepare(
    input: &[u8],
    format_code: u64,
    limit: usize,
    allows_trailing: bool,
) -> Option<Prepared<'_>> {
    if input.is_empty() {
        return None;
    }
    let format = match format_code {
        0 => {
            if input.starts_with(&[0x1f, 0x8b]) {
                Format::Gzip
            } else {
                Format::Zlib
            }
        }
        1 => Format::Gzip,
        2 => Format::Zlib,
        3 => Format::Raw,
        _ => return None,
    };
    let mut expected = limit.min(input.len().saturating_mul(4));
    match format {
        Format::Gzip => {
            if input.len() < 10 || input[0] != 0x1f || input[1] != 0x8b || input[2] != 8 {
                return None;
            }
            let flags = input[3];
            if flags & 0xe0 != 0 {
                return None;
            }
            if !allows_trailing {
                let tail = &input[input.len() - 4..];
                let stated = u32::from_le_bytes([tail[0], tail[1], tail[2], tail[3]]) as usize;
                if stated > limit {
                    return None;
                }
                expected = stated.min(input.len().saturating_mul(8).max(4096));
            }
            let mut at = 10usize;
            if flags & 4 != 0 {
                let len_bytes = input.get(at..at + 2)?;
                let extra_len = usize::from(u16::from_le_bytes([len_bytes[0], len_bytes[1]]));
                at += 2;
                if extra_len > input.len() - at {
                    return None;
                }
                at += extra_len;
            }
            for mask in [8u8, 16u8] {
                if flags & mask != 0 {
                    let zero = input[at..].iter().position(|&b| b == 0)?;
                    at += zero + 1;
                }
            }
            if flags & 2 != 0 {
                let expected_crc = crc32(&input[..at]) as u16;
                let hcrc = input.get(at..at + 2)?;
                if u16::from_le_bytes([hcrc[0], hcrc[1]]) != expected_crc {
                    return None;
                }
                at += 2;
            }
            Some(Prepared {
                format,
                body: &input[at..],
                window: 32_768,
                expected,
            })
        }
        Format::Zlib => {
            let &[header, flags] = input.get(..2)? else {
                return None;
            };
            let cinfo = header >> 4;
            if header & 15 != 8
                || cinfo > 7
                || !(u16::from(header) * 256 + u16::from(flags)).is_multiple_of(31)
                || flags & 32 != 0
            {
                return None;
            }
            Some(Prepared {
                format,
                body: &input[2..],
                window: 1usize << (usize::from(cinfo) + 8),
                expected,
            })
        }
        Format::Raw => Some(Prepared {
            format,
            body: input,
            window: 32_768,
            expected,
        }),
    }
}

fn verify_trailer(format: Format, rest: &[u8], output: &[u8], allows_trailing: bool) -> bool {
    match format {
        Format::Gzip => {
            let Some(trailer) = rest.get(..8) else {
                return false;
            };
            let expected_crc = u32::from_le_bytes([trailer[0], trailer[1], trailer[2], trailer[3]]);
            let expected_size =
                u32::from_le_bytes([trailer[4], trailer[5], trailer[6], trailer[7]]);
            if crc32(output) != expected_crc
                || u32::try_from(output.len()).ok() != Some(expected_size)
            {
                return false;
            }
            allows_trailing || rest.len() == 8
        }
        Format::Zlib => {
            let Some(trailer) = rest.get(..4) else {
                return false;
            };
            let expected_adler =
                u32::from_be_bytes([trailer[0], trailer[1], trailer[2], trailer[3]]);
            if adler32(output) != expected_adler {
                return false;
            }
            allows_trailing || rest.len() == 4
        }
        Format::Raw => allows_trailing || rest.is_empty(),
    }
}

pub fn decompress_vec(options: u64, input: &[u8]) -> Option<Vec<u8>> {
    let format_code = options & 3;
    let allows_trailing = options & 4 != 0;
    let keeps_partial = options & 8 != 0;
    let limit = usize::try_from(options >> 4).unwrap_or(usize::MAX);
    let Some(prepared) = prepare(input, format_code, limit, allows_trailing) else {
        return keeps_partial.then(Vec::new);
    };
    let bounds = InflateBounds {
        limit,
        window: prepared.window,
        max_blocks: MAX_BLOCKS,
        keeps_partial,
    };
    let inflated = SCRATCH.with(|cell| {
        cell.borrow_mut()
            .raw_bounded(prepared.body, bounds, prepared.expected)
    });
    if keeps_partial {
        return Some(inflated.bytes);
    }
    if inflated.is_finished {
        let rest = &prepared.body[inflated.consumed..];
        if verify_trailer(prepared.format, rest, &inflated.bytes, allows_trailing) {
            return Some(inflated.bytes);
        }
    }
    None
}

pub fn gzip(input: &[u8], limit: usize) -> Option<Vec<u8>> {
    decompress_vec(1 | (limit as u64) << 4, input)
}

pub fn decompress(options: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| decompress_vec(options, input))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stored_raw(data: &[u8]) -> Vec<u8> {
        let len = data.len() as u16;
        let mut out = Vec::with_capacity(5 + data.len());
        out.push(1);
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&(!len).to_le_bytes());
        out.extend_from_slice(data);
        out
    }

    fn stored_zlib(data: &[u8]) -> Vec<u8> {
        let mut out = vec![0x78, 0x01];
        out.extend_from_slice(&stored_raw(data));
        out.extend_from_slice(&adler32(data).to_be_bytes());
        out
    }

    fn stored_gzip(data: &[u8]) -> Vec<u8> {
        let mut out = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3];
        out.extend_from_slice(&stored_raw(data));
        out.extend_from_slice(&crc32(data).to_le_bytes());
        out.extend_from_slice(&(data.len() as u32).to_le_bytes());
        out
    }

    fn pack_options(format: u64, trailing: bool, partial: bool, limit: usize) -> u64 {
        format | (u64::from(trailing) << 2) | (u64::from(partial) << 3) | ((limit as u64) << 4)
    }

    #[test]
    fn gzip_zlib_raw_trailing_and_limits() {
        let payload = b"Telegram bounded inflate test payload 2026!";
        let gz = stored_gzip(payload);
        let zl = stored_zlib(payload);
        let rw = stored_raw(payload);

        for (fmt, input) in [(0, &gz), (1, &gz), (0, &zl), (2, &zl), (3, &rw)] {
            assert_eq!(
                decompress_vec(pack_options(fmt, false, false, payload.len()), input).as_deref(),
                Some(payload.as_slice())
            );
            assert_eq!(
                decompress_vec(pack_options(fmt, false, false, payload.len() - 1), input),
                None
            );

            let mut with_tail = input.clone();
            with_tail.extend_from_slice(b"extra");
            assert_eq!(
                decompress_vec(pack_options(fmt, false, false, 1024), &with_tail),
                None
            );
            assert_eq!(
                decompress_vec(pack_options(fmt, true, false, 1024), &with_tail).as_deref(),
                Some(payload.as_slice())
            );
        }
        assert_eq!(
            decompress_vec(pack_options(3, false, false, 10), &[0x03, 0x00]).as_deref(),
            Some(&[][..])
        );
    }

    #[test]
    fn gzip_optional_header_fields_and_hcrc() {
        let payload = b"header test";
        let gz = stored_gzip(payload);
        let mut header = vec![0x1f, 0x8b, 8, 0x1e, 0, 0, 0, 0, 0, 3, 3, 0, 1, 2, 3];
        header.extend_from_slice(b"a.tgs\0desc\0");
        let hcrc = (crc32(&header) as u16).to_le_bytes();
        header.extend_from_slice(&hcrc);
        let mut full = header.clone();
        full.extend_from_slice(&gz[10..]);

        let opts = pack_options(0, false, false, 1024);
        assert_eq!(decompress_vec(opts, &full).as_deref(), Some(payload.as_slice()));

        full[header.len() - 1] ^= 1;
        assert_eq!(decompress_vec(opts, &full), None);
    }

    #[test]
    fn block_budget_of_65536_is_enforced() {
        let mut blocks = Vec::with_capacity(65_537 * 5);
        for _ in 0..65_535 {
            blocks.extend_from_slice(&[0, 0, 0, 255, 255]);
        }
        let mut ok_stream = blocks.clone();
        ok_stream.extend_from_slice(&[1, 0, 0, 255, 255]);
        assert_eq!(
            decompress_vec(pack_options(3, false, false, 0), &ok_stream).as_deref(),
            Some(&[][..])
        );

        blocks.extend_from_slice(&[0, 0, 0, 255, 255, 1, 0, 0, 255, 255]);
        assert_eq!(decompress_vec(pack_options(3, false, false, 0), &blocks), None);
    }

    #[test]
    fn partial_output_is_kept_only_when_requested() {
        let payload = b"partial prefix preserved";
        let mut raw = vec![0u8];
        let len = payload.len() as u16;
        raw.extend_from_slice(&len.to_le_bytes());
        raw.extend_from_slice(&(!len).to_le_bytes());
        raw.extend_from_slice(payload);
        raw.push(0x07);

        assert_eq!(decompress_vec(pack_options(3, false, false, 1024), &raw), None);
        assert_eq!(
            decompress_vec(pack_options(3, false, true, 1024), &raw).as_deref(),
            Some(payload.as_slice())
        );
        assert_eq!(
            decompress_vec(pack_options(3, false, true, 7), &raw).as_deref(),
            Some(&payload[..0])
        );

        let mut bad_crc = stored_gzip(payload);
        let last = bad_crc.len() - 5;
        bad_crc[last] ^= 1;
        assert_eq!(decompress_vec(pack_options(1, false, false, 1024), &bad_crc), None);
        assert_eq!(
            decompress_vec(pack_options(1, false, true, 1024), &bad_crc).as_deref(),
            Some(payload.as_slice())
        );
    }

    #[test]
    fn damaged_small_input_claiming_gigabyte_keeps_small_allocation() {
        let mut damaged_gz = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3];
        damaged_gz.extend_from_slice(&[0xFF; 4096]);
        damaged_gz.extend_from_slice(&(1u32 << 30).to_le_bytes());

        assert_eq!(
            decompress_vec(pack_options(1, false, false, 1 << 30), &damaged_gz),
            None
        );
        let partial = decompress_vec(pack_options(1, false, true, 1 << 30), &damaged_gz).unwrap();
        assert!(partial.capacity() <= 1 << 20, "capacity={}", partial.capacity());

        let mut invalid_method = damaged_gz;
        invalid_method[2] = 99;
        assert_eq!(
            decompress_vec(pack_options(1, false, false, 1 << 30), &invalid_method),
            None
        );
        let empty = decompress_vec(pack_options(1, false, true, 1 << 30), &invalid_method).unwrap();
        assert_eq!(empty.capacity(), 0);
    }
}

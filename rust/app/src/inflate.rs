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
        assert_eq!(
            decompress_vec(opts, &full).as_deref(),
            Some(payload.as_slice())
        );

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
        assert_eq!(
            decompress_vec(pack_options(3, false, false, 0), &blocks),
            None
        );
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

        assert_eq!(
            decompress_vec(pack_options(3, false, false, 1024), &raw),
            None
        );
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
        assert_eq!(
            decompress_vec(pack_options(1, false, false, 1024), &bad_crc),
            None
        );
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
        assert!(
            partial.capacity() <= 1 << 20,
            "capacity={}",
            partial.capacity()
        );

        let mut invalid_method = damaged_gz;
        invalid_method[2] = 99;
        assert_eq!(
            decompress_vec(pack_options(1, false, false, 1 << 30), &invalid_method),
            None
        );
        let empty = decompress_vec(pack_options(1, false, true, 1 << 30), &invalid_method).unwrap();
        assert_eq!(empty.capacity(), 0);
    }

    fn hex(value: &str) -> Vec<u8> {
        (0..value.len())
            .step_by(2)
            .map(|at| u8::from_str_radix(&value[at..at + 2], 16).unwrap())
            .collect()
    }

    fn raw(input: &[u8], limit: usize) -> Option<Vec<u8>> {
        decompress_vec(pack_options(3, false, false, limit), input)
    }

    fn stored_blocks(data: &[u8]) -> Vec<u8> {
        let count = data.len().div_ceil(65_535);
        let mut out = Vec::new();
        for (index, chunk) in data.chunks(65_535).enumerate() {
            let mut block = stored_raw(chunk);
            block[0] = u8::from(index + 1 == count);
            out.extend_from_slice(&block);
        }
        out
    }

    #[derive(Default)]
    struct Bits {
        bytes: Vec<u8>,
        count: usize,
    }

    impl Bits {
        fn put(&mut self, value: usize, width: usize) {
            for bit in 0..width {
                if self.count.is_multiple_of(8) {
                    self.bytes.push(0);
                }
                self.bytes[self.count / 8] |= (((value >> bit) & 1) as u8) << (self.count % 8);
                self.count += 1;
            }
        }

        fn code(&mut self, code: usize, width: usize) {
            for bit in (0..width).rev() {
                self.put(code >> bit, 1);
            }
        }

        fn align(&mut self) {
            self.count = self.bytes.len() * 8;
        }
    }

    fn canonical(lengths: &[usize]) -> Vec<usize> {
        let mut codes = vec![0; lengths.len()];
        let mut code = 0;
        for length in 1..=15 {
            for (symbol, _) in lengths.iter().enumerate().filter(|(_, l)| **l == length) {
                codes[symbol] = code;
                code += 1;
            }
            code <<= 1;
        }
        codes
    }

    fn dynamic(
        literals: &[usize],
        distances: &[usize],
        last: bool,
        body: impl FnOnce(&mut Bits, &[usize], &[usize]),
    ) -> Bits {
        let mut bits = Bits::default();
        bits.put(usize::from(last), 1);
        bits.put(2, 2);
        bits.put(literals.len() - 257, 5);
        bits.put(distances.len() - 1, 5);
        bits.put(15, 4);
        for symbol in [
            16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
        ] {
            bits.put(if symbol < 16 { 4 } else { 0 }, 3);
        }
        for &length in literals.iter().chain(distances) {
            bits.code(length, 4);
        }
        body(&mut bits, &canonical(literals), &canonical(distances));
        bits
    }

    fn sized(length: usize, entries: &[(usize, usize)]) -> Vec<usize> {
        let mut lengths = vec![0; length];
        for &(symbol, width) in entries {
            lengths[symbol] = width;
        }
        lengths
    }

    #[test]
    fn fixed_and_dynamic_huffman_vectors_across_formats() {
        let fixed = "Telegram bounded inflate fixed huffman payload! ".repeat(4);
        let dynamic = "The quick brown fox jumps over the lazy dog. ".repeat(5)
            + &"Telegram bounded inflate verifies dynamic Huffman trees, sliding window backreferences, and strict output limits across gzip, zlib, and raw streams. ".repeat(4);
        let vectors = [
            (
                3,
                &fixed,
                "0b49cd494d2f4acc5548ca2fcd4b494d51c8cc4bcb492c495548cbac00f2324ad3d27213f3140a122b73f2135314154206997a00",
            ),
            (
                2,
                &fixed,
                "78010b49cd494d2f4acc5548ca2fcd4b494d51c8cc4bcb492c495548cbac00f2324ad3d27213f3140a122b73f2135314154206997a00dcee46d5",
            ),
            (
                1,
                &fixed,
                "1f8b080000000000040a0b49cd494d2f4acc5548ca2fcd4b494d51c8cc4bcb492c495548cbac00f2324ad3d27213f3140a122b73f2135314154206997a00e5b5ba43c0000000",
            ),
            (
                3,
                &dynamic,
                "edcec111c2300c05d1567e010c7550000dc8b61c446c39483621a99e3054c10ce77d87bdde188f217146b0b62a727be13eeae2684f36f42317da37a4369d71fd45cc8527a38ad086264e10cd853ae3a092851d6953aa1271193957527463f613bc48129db08aa6b622509c8d331b6bfc64d204ef26b1a38dbe8c8e2255ba83a235774cbb2c27ec45c2d71aad1fcf54fd3ff5e3536f",
            ),
            (
                2,
                &dynamic,
                "789cedcec111c2300c05d1567e010c7550000dc8b61c446c39483621a99e3054c10ce77d87bdde188f217146b0b62a727be13eeae2684f36f42317da37a4369d71fd45cc8527a38ad086264e10cd853ae3a092851d6953aa1271193957527463f613bc48129db08aa6b622509c8d331b6bfc64d204ef26b1a38dbe8c8e2255ba83a235774cbb2c27ec45c2d71aad1fcf54fd3ff5e3536f48232d9f",
            ),
            (
                1,
                &dynamic,
                "1f8b080000000000000aedcec111c2300c05d1567e010c7550000dc8b61c446c39483621a99e3054c10ce77d87bdde188f217146b0b62a727be13eeae2684f36f42317da37a4369d71fd45cc8527a38ad086264e10cd853ae3a092851d6953aa1271193957527463f613bc48129db08aa6b622509c8d331b6bfc64d204ef26b1a38dbe8c8e2255ba83a235774cbb2c27ec45c2d71aad1fcf54fd3ff5e3536fe817d8f735030000",
            ),
        ];
        for (format, payload, encoded) in vectors {
            let encoded = hex(encoded);
            let exact = pack_options(format, false, false, payload.len());
            assert_eq!(
                decompress_vec(exact, &encoded).as_deref(),
                Some(payload.as_bytes())
            );
            let short = pack_options(format, false, false, payload.len() - 1);
            assert_eq!(decompress_vec(short, &encoded), None);
            if format != 3 {
                let automatic = pack_options(0, false, false, payload.len());
                assert_eq!(
                    decompress_vec(automatic, &encoded).as_deref(),
                    Some(payload.as_bytes())
                );
            }
        }
    }

    #[test]
    fn every_truncation_checksum_and_trailing_byte_of_stored_streams_is_rejected() {
        let options = pack_options(0, false, false, 4096);
        let payload = b"Telegram payload data";
        for encoded in [stored_gzip(payload), stored_zlib(payload)] {
            assert_eq!(
                decompress_vec(options, &encoded).as_deref(),
                Some(payload.as_slice())
            );
            for end in 0..encoded.len() {
                assert_eq!(decompress_vec(options, &encoded[..end]), None, "{end}");
            }
            let mut corrupt = encoded.clone();
            *corrupt.last_mut().unwrap() ^= 0x80;
            assert_eq!(decompress_vec(options, &corrupt), None);
            let trailing = [encoded.as_slice(), &[0]].concat();
            assert_eq!(decompress_vec(options, &trailing), None);
            assert_eq!(decompress_vec(options, &encoded.repeat(2)), None);
        }
    }

    #[test]
    fn several_stored_blocks_are_bounded_by_the_limit() {
        let payload: Vec<u8> = (0..140_000usize)
            .map(|i| ((i * 13) ^ (i / 51)) as u8)
            .collect();
        let blocks = stored_blocks(&payload);
        let mut gzip = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3];
        gzip.extend_from_slice(&blocks);
        gzip.extend_from_slice(&crc32(&payload).to_le_bytes());
        gzip.extend_from_slice(&(payload.len() as u32).to_le_bytes());
        let mut zlib = vec![0x78, 0x01];
        zlib.extend_from_slice(&blocks);
        zlib.extend_from_slice(&adler32(&payload).to_be_bytes());
        for (format, encoded) in [(1, gzip), (2, zlib), (3, blocks)] {
            let exact = pack_options(format, false, false, payload.len());
            assert_eq!(decompress_vec(exact, &encoded).as_ref(), Some(&payload));
            let short = pack_options(format, false, false, payload.len() - 1);
            assert_eq!(decompress_vec(short, &encoded), None);
        }
    }

    #[test]
    fn codes_of_every_length_and_every_truncation() {
        for longest in 2..=15usize {
            let mut literals = vec![0; 257];
            for index in 0..longest - 1 {
                literals[index * 7] = index + 1;
            }
            literals[255] = longest;
            literals[256] = longest;
            let used: Vec<usize> = (0..256).filter(|&s| literals[s] != 0).collect();
            let source: Vec<usize> = (0..300usize)
                .map(|i| used[(i * i + i / 7) % used.len()])
                .collect();
            let encoded = dynamic(&literals, &[0], true, |bits, codes, _| {
                for &symbol in &source {
                    bits.code(codes[symbol], literals[symbol]);
                }
                bits.code(codes[256], literals[256]);
            })
            .bytes;
            let expected: Vec<u8> = source.iter().map(|&s| s as u8).collect();
            assert_eq!(raw(&encoded, 300), Some(expected), "longest code {longest}");
            assert_eq!(raw(&encoded, 299), None);
            for end in 0..encoded.len() {
                assert_eq!(raw(&encoded[..end], 300), None, "{longest} {end}");
            }
        }
    }

    #[test]
    fn long_runs_of_letters_with_ten_bit_codes() {
        let mut literals = vec![10; 258];
        (literals[0], literals[1]) = (1, 2);
        let source: Vec<usize> = (0..2000usize)
            .map(|i| {
                if i % 97 == 0 {
                    i / 97 % 2
                } else {
                    2 + i * 7 % 254
                }
            })
            .collect();
        let encoded = dynamic(&literals, &[0], true, |bits, codes, _| {
            for &symbol in &source {
                bits.code(codes[symbol], literals[symbol]);
            }
            bits.code(codes[256], literals[256]);
        })
        .bytes;
        let expected: Vec<u8> = source.iter().map(|&s| s as u8).collect();
        assert_eq!(raw(&encoded, 2000), Some(expected));
    }

    #[test]
    fn the_last_bit_of_the_end_code_is_needed() {
        for longest in [2, 9, 10, 15] {
            let mut literals = vec![0; 258];
            for (index, width) in literals.iter_mut().take(longest - 1).enumerate() {
                *width = index + 1;
            }
            (literals[256], literals[257]) = (longest, longest);
            let mut cut = 0;
            for letters in 0..8 {
                let bits = dynamic(&literals, &[0], true, |bits, codes, _| {
                    for _ in 0..letters {
                        bits.code(codes[0], 1);
                    }
                    bits.code(codes[256], longest);
                });
                assert_eq!(raw(&bits.bytes, 8), Some(vec![0; letters]));
                assert_eq!(raw(&bits.bytes[..bits.bytes.len() - 1], 8), None);
                cut += usize::from(bits.count % 8 == 1);
            }
            assert_eq!(cut, 1);
        }
    }

    #[test]
    fn distances_stay_inside_the_window_of_the_header() {
        let part: Vec<u8> = (0..1000usize).map(|i| (i * 31 + i / 7) as u8).collect();
        for tail in [0, 40] {
            let mut bits = Bits::default();
            bits.put(0, 3);
            bits.align();
            for &byte in &stored_raw(&part)[1..] {
                bits.put(usize::from(byte), 8);
            }
            bits.put(1, 1);
            bits.put(1, 2);
            bits.code(0xc5, 8);
            bits.code(19, 5);
            bits.put(1000 - 769, 8);
            for _ in 0..tail {
                bits.code(0x30 + 66, 8);
            }
            bits.put(0, 7);
            let mut source = part.clone();
            source.extend_from_slice(&part[..258]);
            source.extend(std::iter::repeat_n(66, tail));
            let mut encoded = vec![0, 0];
            encoded.extend_from_slice(&bits.bytes);
            encoded.extend_from_slice(&adler32(&source).to_be_bytes());
            for (header, accepted) in [(0x78u16, true), (0x18, false), (0x28, true)] {
                encoded[0] = header as u8;
                encoded[1] = ((31 - header * 256 % 31) % 31) as u8;
                let decoded = decompress_vec(pack_options(2, false, false, 3000), &encoded);
                assert_eq!(
                    decoded,
                    accepted.then(|| source.clone()),
                    "{header:#x} {tail}"
                );
            }
        }
    }

    #[test]
    fn distance_codes_that_are_missing_or_alone() {
        let literals = sized(258, &[(65, 1), (256, 2), (257, 2)]);
        let cases: [(&[usize], usize, Option<&[u8]>); 5] = [
            (&[1], 0, Some(b"AAAA")),
            (&[1], 1, None),
            (&[0], 0, None),
            (&[0, 1], 0, None),
            (&[1, 1], 1, None),
        ];
        for (distances, code, expected) in cases {
            let encoded = dynamic(&literals, distances, true, |bits, codes, _| {
                bits.code(codes[65], 1);
                bits.code(codes[257], 2);
                bits.put(code, 1);
                bits.code(codes[256], 2);
            })
            .bytes;
            assert_eq!(
                raw(&encoded, 100).as_deref(),
                expected,
                "{distances:?} {code}"
            );
        }
    }

    #[test]
    fn reserved_codes_of_fixed_blocks_are_rejected() {
        for tail in [0, 40] {
            for (length, width, distance, accepted) in [
                (1, 7, 0, true),
                (1, 7, 30, false),
                (1, 7, 31, false),
                (0xc5, 8, 0, true),
                (0xc6, 8, 0, false),
                (0xc7, 8, 0, false),
            ] {
                let mut bits = Bits::default();
                bits.put(1, 1);
                bits.put(1, 2);
                bits.code(0x30 + 65, 8);
                bits.code(length, width);
                bits.code(distance, 5);
                for _ in 0..tail {
                    bits.code(0x30 + 66, 8);
                }
                bits.put(0, 7);
                let mut expected = vec![b'A'; if width == 7 { 4 } else { 259 }];
                expected.extend(std::iter::repeat_n(b'B', tail));
                let decoded = raw(&bits.bytes, 1000);
                assert_eq!(decoded, accepted.then_some(expected), "{length} {distance}");
            }
        }
    }

    #[test]
    fn stored_blocks_between_compressed_ones() {
        let literals = sized(257, &[(65, 1), (66, 2), (256, 2)]);
        for letters in 0..20 {
            let mut bits = dynamic(&literals, &[0], false, |bits, codes, _| {
                for _ in 0..letters {
                    bits.code(codes[65], 1);
                }
                bits.code(codes[256], 2);
            });
            bits.put(0, 3);
            bits.align();
            for byte in [3, 0, 252, 255, 1, 2, 3] {
                bits.put(byte, 8);
            }
            let mut encoded = bits.bytes;
            let last = dynamic(&literals, &[0], true, |bits, codes, _| {
                bits.code(codes[66], 2);
                bits.code(codes[256], 2);
            });
            encoded.extend_from_slice(&last.bytes);
            let mut expected = vec![b'A'; letters];
            expected.extend_from_slice(&[1, 2, 3, b'B']);
            assert_eq!(raw(&encoded, expected.len()).as_ref(), Some(&expected));
            encoded.push(0);
            assert_eq!(raw(&encoded, expected.len()), None);
        }
    }

    #[test]
    fn output_before_the_end_of_a_damaged_stream_is_kept_only_when_asked() {
        let partial = |input: &[u8], limit| {
            decompress_vec(pack_options(3, false, true, limit), input).unwrap()
        };
        let literals = sized(257, &[(65, 1), (66, 2), (256, 2)]);
        let mut whole = dynamic(&literals, &[0], false, |bits, codes, _| {
            for _ in 0..40 {
                bits.code(codes[65], 1);
            }
            bits.code(codes[256], 2);
        })
        .bytes;
        for (limit, count) in [(100, 40), (40, 40), (7, 7), (0, 0)] {
            assert_eq!(raw(&whole, limit), None);
            assert_eq!(partial(&whole, limit), vec![b'A'; count]);
        }
        whole.push(7);
        assert_eq!(partial(&whole, 100), vec![b'A'; 40]);
        assert_eq!(partial(&[7], 100), Vec::<u8>::new());

        let literals = sized(258, &[(65, 1), (256, 2), (257, 2)]);
        let mut ends = vec![(0, 0)];
        let long = dynamic(&literals, &[1], true, |bits, codes, distances| {
            let mut count = 0usize;
            for step in 0..400 {
                let is_copy = step % 3 == 2;
                let symbol = if is_copy { 257 } else { 65 };
                bits.code(codes[symbol], literals[symbol]);
                if is_copy {
                    bits.code(distances[0], 1);
                }
                count += if is_copy { 3 } else { 1 };
                ends.push((bits.count, count));
            }
            bits.code(codes[256], 2);
        })
        .bytes;
        for size in 1..long.len() {
            let count = ends
                .iter()
                .rev()
                .find(|(bit, _)| *bit <= size * 8)
                .map_or(0, |&(_, count)| count);
            for limit in [count / 2, count.saturating_sub(1), count, 2000] {
                let expected = vec![b'A'; count.min(limit)];
                assert_eq!(partial(&long[..size], limit), expected, "{size} {limit}");
            }
        }
    }
}

use std::collections::HashMap;

use telegram_png_writer::{compress, encode};

struct Seeded(u32);

impl Seeded {
    fn next(&mut self) -> u8 {
        self.0 = self.0.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (self.0 >> 24) as u8
    }
}

struct Inflate<'a> {
    bytes: &'a [u8],
    position: usize,
}

fn table(lengths: &[usize]) -> HashMap<usize, usize> {
    let (mut code, mut table) = (0, HashMap::new());
    for length in 1..=15 {
        code <<= 1;
        for (symbol, _) in lengths.iter().enumerate().filter(|(_, other)| **other == length) {
            table.insert(1 << length | code, symbol);
            code += 1;
        }
    }
    table
}

impl Inflate<'_> {
    fn bits(&mut self, count: usize) -> usize {
        let value = (self.position..self.position + count)
            .enumerate()
            .fold(0, |value, (at, bit)| value | usize::from(self.bytes[bit / 8] >> (bit % 8) & 1) << at);
        self.position += count;
        value
    }

    fn symbol(&mut self, table: &HashMap<usize, usize>) -> usize {
        let mut code = 1;
        loop {
            code = code << 1 | self.bits(1);
            assert!(code < 1 << 16);
            if let Some(symbol) = table.get(&code) {
                return *symbol;
            }
        }
    }

    fn tables(&mut self) -> [HashMap<usize, usize>; 2] {
        let (literals, distances, used) = (self.bits(5) + 257, self.bits(5) + 1, self.bits(4) + 4);
        let mut lengths = vec![0; 19];
        for index in [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15].into_iter().take(used) {
            lengths[index] = self.bits(3);
        }
        let codes = table(&lengths);
        lengths.clear();
        while lengths.len() < literals + distances {
            let (value, count) = match self.symbol(&codes) {
                16 => (*lengths.last().unwrap(), self.bits(2) + 3),
                17 => (0, self.bits(3) + 3),
                18 => (0, self.bits(7) + 11),
                length => (length, 1),
            };
            lengths.extend(vec![value; count]);
        }
        [table(&lengths[..literals]), table(&lengths[literals..])]
    }

    fn read(mut self) -> Vec<u8> {
        let (mut output, mut is_last) = (Vec::new(), false);
        while !is_last {
            is_last = self.bits(1) == 1;
            if self.bits(2) == 0 {
                self.position = self.position.next_multiple_of(8);
                let length = self.bits(16);
                assert_eq!(self.bits(16), length ^ 0xffff);
                let start = self.position / 8;
                output.extend_from_slice(&self.bytes[start..start + length]);
                self.position += length * 8;
                continue;
            }
            let [literals, distances] = self.tables();
            loop {
                let value = self.symbol(&literals);
                if value == 256 {
                    break;
                }
                if value < 256 {
                    output.push(value as u8);
                    continue;
                }
                let length = match value {
                    285 => 258,
                    257..265 => value - 254,
                    _ => {
                        let extra = (value - 261) / 4;
                        3 + ((4 + (value - 261) % 4) << extra) + self.bits(extra)
                    }
                };
                let slot = self.symbol(&distances);
                let distance = if slot < 4 {
                    slot + 1
                } else {
                    let more = slot / 2 - 1;
                    1 + ((2 + slot % 2) << more) + self.bits(more)
                };
                for _ in 0..length {
                    output.push(output[output.len() - distance]);
                }
            }
        }
        output
    }
}

fn number(file: &[u8], at: usize) -> usize {
    file[at..at + 4].iter().fold(0, |value, byte| value << 8 | usize::from(*byte))
}

fn rows(file: &[u8]) -> Vec<u8> {
    Inflate { bytes: &file[43..37 + number(file, 33)], position: 0 }.read()
}

fn filters(file: &[u8], width: usize) -> Vec<u8> {
    rows(file).chunks(width * 4 + 1).map(|row| row[0]).collect()
}

fn decoded(file: &[u8], width: usize, height: usize) -> Vec<u8> {
    let (end, stride) = (41 + number(file, 33), width * 4);
    assert_eq!((number(file, 16), number(file, 20), end + 16), (width, height, file.len()));
    let rows = rows(file);
    assert_eq!(rows.len(), height * (stride + 1));
    let (low, high) = rows.iter().fold((1, 0), |(low, high), byte| {
        let low = (low + usize::from(*byte)) % 65_521;
        (low, (high + low) % 65_521)
    });
    assert_eq!(number(file, end - 4), high << 16 | low);
    let mut pixels: Vec<u8> = Vec::with_capacity(height * stride);
    for (row, line) in rows.chunks(stride + 1).enumerate() {
        for (column, byte) in line[1..].iter().enumerate() {
            let at = pixels.len();
            let left = if column < 4 { 0 } else { i32::from(pixels[at - 4]) };
            let above = if row == 0 { 0 } else { i32::from(pixels[at - stride]) };
            let corner = if row == 0 || column < 4 { 0 } else { i32::from(pixels[at - stride - 4]) };
            let guess = left + above - corner;
            let nearest = [left, above, corner].into_iter().min_by_key(|value| (guess - value).abs()).unwrap();
            let base = [0, left, above, (left + above) / 2, nearest][usize::from(line[0])];
            pixels.push(byte.wrapping_add(base as u8));
        }
    }
    pixels
}

#[test]
fn pictures_keep_every_pixel() {
    let mut random = Seeded(1);
    for (width, height) in [(1, 1), (1, 70), (70, 1), (3, 5), (128, 128), (5461, 3), (16_384, 3), (257, 300)] {
        let count = width * height;
        let noise = (0..count * 4).map(|index| if index % 4 == 3 { 255 } else { random.next() }).collect();
        let ramp = (0..count).flat_map(|index| [(index % width) as u8, (index / width) as u8, 7, 255]).collect();
        for pixels in [noise, vec![255; count * 4], ramp] {
            let file = encode(width as i64, height as i64, &pixels, true).unwrap();
            assert!(decoded(&file, width, height) == pixels, "{width} x {height}");
        }
    }
}

#[test]
fn every_color_and_alpha_is_divided_and_rounded() {
    let (mut pixels, mut expected) = (Vec::new(), Vec::new());
    for color in 0..256_usize {
        for alpha in 0..256 {
            let divided = (color * 255 + alpha / 2).checked_div(alpha).unwrap_or(0).min(255) as u8;
            pixels.extend([color as u8, 0, color as u8, alpha as u8]);
            expected.extend([divided, 0, divided, alpha as u8]);
        }
    }
    assert!(decoded(&encode(256, 256, &pixels, true).unwrap(), 256, 256) == expected);
}

#[test]
fn an_uncompressed_picture_keeps_every_pixel_and_is_stored() {
    let ramp: Vec<u8> = (0..300 * 70).flat_map(|index| [(index % 300) as u8, (index / 300) as u8, 7, 255]).collect();
    let file = encode(300, 70, &ramp, false).unwrap();
    assert!(decoded(&file, 300, 70) == ramp && file.len() > ramp.len());
    assert_eq!(filters(&file, 300), [0; 70]);
}

#[test]
fn each_row_of_the_file_uses_the_filter_that_suits_it() {
    let mut random = Seeded(1);
    let starts: [usize; 768] = std::array::from_fn(|_| random.next().into());
    let steps: [usize; 768] = std::array::from_fn(|_| usize::from(random.next()) % 16);
    let line = |line: usize, channel: usize, at: usize| starts[line * 3 + channel] + steps[line * 3 + channel] * at;
    let down = |column: usize, row: usize, channel: usize| line(column, channel, row);
    let across = |column: usize, row: usize, channel: usize| line(row, channel, column);
    let both = |column: usize, row: usize, _: usize| column / 8 * 40 + row * 20;
    for (value, filter) in [(&down as &dyn Fn(usize, usize, usize) -> usize, 2), (&across, 1), (&both, 4)] {
        let pixels: Vec<u8> = (0..256 * 256 * 4)
            .map(|at| if at % 4 == 3 { 255 } else { value(at / 4 % 256, at / 1024, at % 4) as u8 })
            .collect();
        let file = encode(256, 256, &pixels, true).unwrap();
        assert!(decoded(&file, 256, 256) == pixels);
        assert!(filters(&file, 256)[1..].iter().filter(|&&used| used == filter).count() > 128, "filter {filter}");
    }
}

#[test]
fn transparent_pixels_are_written_with_straight_alpha() {
    let file = encode(3, 1, &[64, 32, 200, 128, 9, 9, 9, 0, 10, 20, 30, 255], true).unwrap();
    assert_eq!(decoded(&file, 3, 1), [128, 64, 255, 128, 0, 0, 0, 0, 10, 20, 30, 255]);
}

#[test]
fn rare_long_repeats_keep_their_bytes() {
    let mut random = Seeded(1);
    let (mut bytes, mut next_far) = (Vec::new(), 20_000);
    while bytes.len() < 300_000 {
        for _ in 0..6 {
            bytes.push(random.next() & 63);
        }
        if let Some(near) = (bytes.len() - 6).checked_sub(usize::from(random.next()) % 12) {
            bytes.extend_from_within(near..near + 5);
        }
        if bytes.len() > next_far {
            next_far += 2_000;
            let far = bytes.len() - 17_000 - usize::from(random.next()) * 8;
            bytes.extend_from_within(far..far + 140 + usize::from(random.next()) % 110);
        }
    }
    let packed = compress(&bytes, false, true).unwrap();
    assert!(packed.len() < bytes.len());
    assert!(Inflate { bytes: &packed, position: 0 }.read() == bytes);
}

#[test]
fn raw_output_is_the_same_without_the_header_and_the_checksum() {
    for bytes in [Vec::new(), vec![7], (0..200_000).map(|index| (index >> 9) as u8).collect()] {
        let packed = compress(&bytes, false, false).unwrap();
        assert_eq!(packed[..2], [0x78, 1]);
        assert_eq!(compress(&bytes, false, true).unwrap(), packed[2..packed.len() - 4]);
    }
}

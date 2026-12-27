pub enum Case {
    Read { bytes: Vec<u8>, maximum_pixels: usize },
    Write { width: usize, height: usize, pixels: Vec<u8> },
}

pub const RGB: [u32; 4] = [0xff_0000, 0xff00, 0xff, 0xff00_0000];
const MOST_BYTES: usize = 64 << 20;
const MOST_PIXELS: usize = 16 << 20;

struct Random(u64);

impl Random {
    fn next(&mut self) -> u32 {
        self.0 = self.0.wrapping_mul(0x5851_F42D_4C95_7F2D).wrapping_add(0x1405_7B7E_F767_814F);
        (self.0 >> 33) as u32
    }

    fn below(&mut self, count: usize) -> usize {
        self.next() as usize % count
    }

    fn pick<T: Copy>(&mut self, values: &[T]) -> T {
        values[self.below(values.len())]
    }

    fn noise(&mut self, count: usize) -> Vec<u8> {
        (0..count).map(|_| self.next() as u8).collect()
    }
}

#[derive(Clone)]
struct Bitmap {
    header: usize,
    width: i32,
    height: i32,
    bits: u32,
    compression: u32,
    masks: [u32; 4],
    palette: u32,
    seed: u64,
}

const PLAIN: Bitmap =
    Bitmap { header: 40, width: 5, height: 3, bits: 32, compression: 0, masks: [0; 4], palette: 0, seed: 1 };

impl Bitmap {
    fn pixel_bytes(&self) -> usize {
        (self.width as usize * self.bits as usize).div_ceil(32) * 4 * self.height.unsigned_abs() as usize
    }

    fn head(&self) -> Vec<u8> {
        let mut bytes = vec![0; self.header.max(36)];
        let fields = [self.header as u32, self.width as u32, self.height as u32, self.bits << 16 | 1, self.compression];
        for (index, value) in fields.into_iter().enumerate() {
            put(&mut bytes, index * 4, value);
        }
        put(&mut bytes, 32, self.palette);
        bytes.truncate(self.header.max(4));
        let count = if self.header > 40 || self.compression == 6 { 4 } else { 3 };
        for (index, mask) in self.masks.into_iter().enumerate().take(count) {
            if self.header == 40 && self.compression != 0 {
                bytes.extend_from_slice(&mask.to_le_bytes());
            } else {
                put(&mut bytes, 40 + index * 4, mask);
            }
        }
        bytes.resize(bytes.len() + self.palette.min(300) as usize * 4, 7);
        bytes
    }

    fn with(&self, pixels: &[u8]) -> Vec<u8> {
        [&self.head(), pixels].concat()
    }

    fn bytes(&self) -> Vec<u8> {
        self.with(&Random(self.seed).noise(self.pixel_bytes()))
    }
}

fn put(bytes: &mut [u8], place: usize, value: u32) {
    if let Some(field) = bytes.get_mut(place..place + 4) {
        field.copy_from_slice(&value.to_le_bytes());
    }
}

fn read(bytes: Vec<u8>) -> Case {
    Case::Read { bytes, maximum_pixels: MOST_PIXELS }
}

fn masked(header: usize, compression: u32, masks: [u32; 4]) -> Bitmap {
    Bitmap { header, compression, masks, ..PLAIN }
}

fn every_value_and_alpha() -> Vec<u8> {
    (0..=255).flat_map(|alpha| (0..=255u8).flat_map(move |value| [value, !value, value ^ 85, alpha])).collect()
}

fn small_bitmaps() -> [Bitmap; 5] {
    [
        Bitmap { bits: 24, ..PLAIN },
        Bitmap { height: -3, palette: 2, ..PLAIN },
        masked(40, 6, RGB),
        masked(124, 3, [0x3ff, 0xffc00, 0x3ff0_0000, 0xc000_0000]),
        masked(56, 0, RGB),
    ]
}

fn random_mask(random: &mut Random) -> u32 {
    let bits = 1 + random.below(12) as u32;
    (u32::MAX >> (32 - bits)) << random.below(33 - bits as usize)
}

fn random_bitmap(random: &mut Random) -> Case {
    let masks = [0; 4].map(|_| random_mask(random));
    let bitmap = Bitmap {
        header: random.pick(&[40, 40, 52, 56, 108, 124]),
        width: 1 + random.below(40) as i32,
        height: (1 + random.below(20) as i32) * random.pick(&[1, -1]),
        bits: random.pick(&[24, 32, 32, 32]),
        compression: random.pick(&[0, 0, 3, 6]),
        masks: random.pick(&[RGB, [255, 0xff00, 0xff_0000, 0], masks]),
        palette: random.pick(&[0, 0, 0, 1, 256]),
        seed: random.next().into(),
    };
    let mut bytes = bitmap.bytes();
    for _ in 0..random.below(3) {
        let place = random.below(bytes.len().min(130));
        bytes[place] = random.pick(&[0, 1, 127, 128, 255, bytes[place] ^ 1, bytes[place] ^ 128]);
    }
    if random.below(4) == 0 {
        bytes.truncate(bytes.len() - random.below(bytes.len().min(9)));
    }
    Case::Read { bytes, maximum_pixels: random.pick(&[0, 1, 9, 50, 200, MOST_PIXELS]) }
}

pub fn visit(mut found: impl FnMut(&str, Case)) {
    for header in 0..=130 {
        for (bits, compression) in [(24, 0), (32, 0), (32, 3), (32, 6)] {
            found("header", read(Bitmap { header, bits, compression, masks: RGB, ..PLAIN }.bytes()));
        }
    }
    for bits in [0, 1, 4, 8, 16, 24, 32, 48, 64] {
        for compression in 0..8 {
            for header in [40, 124] {
                found("depth", read(Bitmap { header, bits, compression, masks: RGB, ..PLAIN }.bytes()));
            }
        }
    }
    for planes in [0, 2, 256, 257] {
        for bits in [24, 32] {
            let mut bytes = PLAIN.bytes();
            put(&mut bytes, 12, bits << 16 | planes);
            found("planes", read(bytes));
        }
    }
    for (width, height) in [(0, 1), (1, 0), (-1, 1), (1, i32::MIN), (i32::MAX, 1), (1, i32::MAX), (1, -i32::MAX)] {
        found("sides", read(Bitmap { width, height, ..PLAIN }.with(&[1; 400])));
    }
    for width in 1..=9 {
        for height in [-3, -1, 1, 4] {
            for bits in [24, 32] {
                found("sides", read(Bitmap { width, height, bits, ..PLAIN }.bytes()));
            }
        }
    }
    for (width, height) in [(32768, 1), (1, 32768), (1, -32768), (32769, 1), (1, 32769), (1, -32769)] {
        for bits in [24, 32] {
            found("limits", read(Bitmap { width, height, bits, ..PLAIN }.bytes()));
        }
    }
    for (width, height, bits) in [
        (4096, 4096, 24),
        (4096, -4097, 24),
        (673, 24929, 24),
        (585, 28679, 24),
        (622, -26973, 32),
        (674, 24892, 32),
        (11520, 2160, 32),
    ] {
        found("limits", read(Bitmap { width, height, bits, ..PLAIN }.bytes()));
    }
    for size in [MOST_BYTES, MOST_BYTES + 1, 128 << 20, (128 << 20) + 1] {
        let mut bytes = PLAIN.bytes();
        bytes.resize(size, 0);
        found("limits", read(bytes));
    }
    for (kind, bitmap) in small_bitmaps().iter().enumerate() {
        let bytes = bitmap.bytes();
        for size in 0..=bytes.len() {
            found(&format!("cut-{kind}"), read(bytes[..size].to_vec()));
        }
        for place in 0..bytes.len().min(160) {
            for change in [|_| 0, |_| 255, |byte| byte ^ 1, |byte| byte ^ 128, |byte: u8| byte.wrapping_add(8)] {
                let mut bytes = bytes.clone();
                bytes[place] = change(bytes[place]);
                found(&format!("change-{kind}"), read(bytes));
            }
        }
    }
    for palette in [0, 1, 255, 256, 257, u32::MAX] {
        for (bits, compression) in [(24, 0), (32, 0), (32, 3)] {
            found("palette", read(Bitmap { palette, bits, compression, masks: RGB, ..PLAIN }.bytes()));
        }
    }
    let masks = [0, 1, 5, 0xff, 0x7f80, 0xff00, 0xff_0000, 0x100_0000, 0x8000_0000, 0xfd00_0000, 0xff00_0000, u32::MAX];
    for (header, compression) in [(40, 3), (40, 6), (52, 3), (56, 3), (108, 3), (124, 6)] {
        for place in 0..4 {
            for mask in masks {
                let mut masks = RGB;
                masks[place] = mask;
                found("masks", read(masked(header, compression, masks).bytes()));
            }
        }
    }
    for alpha in (0..=255).flat_map(|byte| [byte << 24, byte << 24 | 1, byte << 24 | 0x80_0000]) {
        found("alpha", read(masked(124, 0, [0, 0, 0, alpha]).bytes()));
    }
    for bits in 1..=30 {
        let most = (1u64 << bits) - 1;
        let borders = (0..256).flat_map(|level| [0, 1].map(|more| (level * 2 + 1) * most / 510 + more));
        let pixels: Vec<u8> = borders.flat_map(|value| (value.min(most) as u32).to_le_bytes()).collect();
        let bitmap = Bitmap { width: 32, height: 16, ..masked(124, 3, [most as u32, 1 << bits, 2 << bits, 0]) };
        found("widths", read(bitmap.with(&pixels)));
        for place in 0..4 {
            let mut masks = [(1 << bits) - 1, 1 << bits, 2 << bits, (4u64 << bits) as u32];
            masks.rotate_right(place);
            found("widths", read(masked(124, 3, masks).bytes()));
            found("widths", read(masked(124, 3, masks.map(|mask| mask.rotate_right(bits + 3))).bytes()));
        }
    }
    let square = Bitmap { width: 256, height: 256, ..PLAIN };
    let ramp = every_value_and_alpha();
    found("values", read(square.with(&ramp)));
    found("values", read(Bitmap { bits: 24, ..square.clone() }.with(&ramp)));
    for masks in [RGB, [0x1f, 0x7e0, 0xf800, 0x3f_0000], [0x3ff0_0000, 0xf_fc00, 0x3ff, 0xc000_0000]] {
        let bitmap = Bitmap { header: 124, compression: 3, masks, ..square.clone() };
        found("values", read(bitmap.with(&ramp)));
        found("values", read(bitmap.bytes()));
    }
    for (width, height) in [(1, 1), (2, 2), (3, 2), (7, 9), (64, 33), (1, 50), (2, 50), (50, 3), (300, 300)] {
        for divisor in [1, 2, 3, 4, 5, 16, 17, 100, usize::MAX] {
            for (bits, height) in [(24, height), (32, -height)] {
                let bytes = Bitmap { width, height, bits, ..PLAIN }.bytes();
                let pixels = width as usize * height.unsigned_abs() as usize;
                for maximum_pixels in [pixels / divisor, (pixels / divisor).saturating_sub(1)] {
                    found("halved", Case::Read { bytes: bytes.clone(), maximum_pixels });
                }
            }
        }
    }
    let photo = Bitmap { width: 1601, height: 1203, ..PLAIN };
    for maximum_pixels in [MOST_PIXELS, 1 << 20, 0] {
        found("large", Case::Read { bytes: photo.bytes(), maximum_pixels });
        found("large", Case::Read { bytes: Bitmap { bits: 24, ..photo.clone() }.bytes(), maximum_pixels });
    }
    let mut pixels = vec![0; photo.pixel_bytes()];
    found("rare-alpha", read(photo.with(&pixels)));
    for place in [3, photo.pixel_bytes() / 2 + 5, photo.pixel_bytes() - 1] {
        pixels[place] = 1;
        found("rare-alpha", read(photo.with(&pixels)));
        pixels[place] = 0;
    }
    let mut random = Random(3);
    for _ in 0..4000 {
        found("random", random_bitmap(&mut random));
    }
    found("write", Case::Write { width: 256, height: 256, pixels: ramp.clone() });
    found("write", Case::Write { width: 128, height: 512, pixels: ramp });
    for (width, height) in
        [(0, 1), (1, 0), (1, 1), (7, 5), (16384, 2), (16385, 2), (32768, 1), (1, 32768), (1601, 1203)]
    {
        for change in [0, 1, -1, 4, -4] {
            let size = usize::saturating_add_signed(width * height * 4, change);
            let mut pixels = random.noise(size);
            found("write", Case::Write { width, height, pixels: pixels.clone() });
            pixels.iter_mut().skip(3).step_by(4).for_each(|alpha| *alpha = 255);
            found("write", Case::Write { width, height, pixels });
        }
    }
    for (width, height) in [(32769, 1), (1, 32769), (622, 26973), (674, 24892), (4096, 4096)] {
        found("write-limits", Case::Write { width, height, pixels: vec![200; width * height * 4] });
    }
}

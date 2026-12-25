struct Bits {
    data: Vec<u8>,
    at: usize,
}

impl Bits {
    fn new(unit: &[u8]) -> Self {
        let mut data = Vec::with_capacity(unit.len());
        let mut zeros = 0;
        for &byte in unit {
            if zeros >= 2 && byte == 3 {
                zeros = 0;
                continue;
            }
            zeros = if byte == 0 { zeros + 1 } else { 0 };
            data.push(byte);
        }
        Self { data, at: 0 }
    }

    fn bit(&mut self) -> Option<bool> {
        let byte = self.data.get(self.at / 8)?;
        let bit = byte >> (7 - self.at % 8) & 1 == 1;
        self.at += 1;
        Some(bit)
    }

    fn bits(&mut self, count: u32) -> Option<u32> {
        (0..count).try_fold(0, |value, _| Some(value << 1 | u32::from(self.bit()?)))
    }

    fn number(&mut self) -> Option<u32> {
        let mut zeros = 0;
        while !self.bit()? {
            zeros += 1;
        }
        if zeros > 31 {
            return None;
        }
        Some((1 << zeros) - 1 + self.bits(zeros)?)
    }

    fn skip_numbers(&mut self, count: u32) -> Option<()> {
        (0..count).try_for_each(|_| self.number().map(drop))
    }

    fn skip_scaling(&mut self, size: u32) -> Option<()> {
        let mut last = 8;
        for _ in 0..size {
            let code = i64::from(self.number()?);
            let change = if code % 2 == 1 { code / 2 + 1 } else { -(code / 2) };
            last = (last + change).rem_euclid(256);
            if last == 0 {
                break;
            }
        }
        Some(())
    }
}

const ASPECTS: [(u16, u16); 16] = [
    (1, 1), (12, 11), (10, 11), (16, 11), (40, 33), (24, 11), (20, 11), (32, 11), (80, 33), (18, 11), (15, 11), (64, 33), (160, 99), (4, 3), (3, 2), (2, 1),
];

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Colour {
    pub primaries: u8,
    pub transfer: u8,
    pub matrix: u8,
    pub is_full_range: bool,
    pub aspect: Option<(u16, u16)>,
}

impl Default for Colour {
    fn default() -> Self {
        Self { primaries: 2, transfer: 2, matrix: 2, is_full_range: false, aspect: None }
    }
}

impl Colour {
    pub fn shared<'a>(units: impl IntoIterator<Item = &'a [u8]>) -> Option<Self> {
        let mut colours = units.into_iter().map(Self::read);
        let first = colours.next()??;
        colours.all(|colour| colour == Some(first)).then_some(first)
    }

    pub fn is_bt709(&self) -> Option<bool> {
        match self.matrix {
            1 => Some(true),
            4..=6 => Some(false),
            _ => None,
        }
    }

    pub fn is_decodable(unit: &[u8]) -> bool {
        Self::pass_format(&mut Bits::new(unit)).unwrap_or(true)
    }

    fn pass_format(bits: &mut Bits) -> Option<bool> {
        let (mut chroma, mut depths) = (1, [0; 2]);
        if bits.bits(8)? & 31 != 7 {
            return None;
        }
        let profile = bits.bits(8)?;
        bits.bits(16)?;
        bits.number()?;
        if matches!(profile, 44 | 83 | 86 | 100 | 110 | 118 | 122 | 128 | 134 | 135 | 138 | 139 | 244) {
            chroma = bits.number()?;
            if chroma == 3 {
                bits.bit()?;
            }
            depths = [bits.number()?, bits.number()?];
            bits.bit()?;
            if bits.bit()? {
                for list in 0..if chroma == 3 { 12 } else { 8 } {
                    if bits.bit()? {
                        bits.skip_scaling(if list < 6 { 16 } else { 64 })?;
                    }
                }
            }
        }
        bits.number()?;
        match bits.number()? {
            0 => bits.skip_numbers(1)?,
            1 => {
                bits.bit()?;
                bits.skip_numbers(2)?;
                let count = bits.number()?;
                bits.skip_numbers(count)?;
            }
            _ => {}
        }
        bits.number()?;
        bits.bit()?;
        bits.skip_numbers(2)?;
        let has_whole_frames = bits.bit()?;
        if !has_whole_frames {
            bits.bit()?;
        }
        Some(has_whole_frames && chroma < 2 && depths == [0; 2])
    }

    pub fn read(unit: &[u8]) -> Option<Self> {
        let mut bits = Bits::new(unit);
        Self::pass_format(&mut bits)?;
        bits.bit()?;
        if bits.bit()? {
            bits.skip_numbers(4)?;
        }
        if !bits.bit()? {
            return Some(Self::default());
        }
        let mut colour = Self::default();
        if bits.bit()? {
            let sides = match bits.bits(8)? {
                255 => (bits.bits(16)? as u16, bits.bits(16)? as u16),
                kind => ASPECTS.get((kind as usize).wrapping_sub(1)).copied().unwrap_or_default(),
            };
            colour.aspect = (sides.0 > 0 && sides.1 > 0).then_some(sides);
        }
        if bits.bit()? {
            bits.bit()?;
        }
        if bits.bit()? {
            bits.bits(3)?;
            colour.is_full_range = bits.bit()?;
            if bits.bit()? {
                [colour.primaries, colour.transfer, colour.matrix] = [bits.bits(8)? as u8, bits.bits(8)? as u8, bits.bits(8)? as u8];
            }
        }
        Some(colour)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Default)]
    struct Unit(Vec<bool>);

    impl Unit {
        fn bits(mut self, count: u32, value: u32) -> Self {
            self.0.extend((0..count).rev().map(|at| value >> at & 1 == 1));
            self
        }

        fn number(self, value: u32) -> Self {
            let width = (value + 1).ilog2();
            self.bits(width, 0).bits(width + 1, value + 1)
        }

        fn numbers(self, values: &[u32]) -> Self {
            values.iter().fold(self, |unit, value| unit.number(*value))
        }

        fn bytes(&self) -> Vec<u8> {
            let mut out = Vec::new();
            for part in self.0.chunks(8) {
                let byte = part.iter().enumerate().fold(0, |byte, (at, bit)| byte | u8::from(*bit) << (7 - at));
                if byte <= 3 && out.ends_with(&[0, 0]) {
                    out.push(3);
                }
                out.push(byte);
            }
            out
        }
    }

    fn start(profile: u32) -> Unit {
        Unit::default().bits(8, 0x67).bits(8, profile).bits(16, 30).number(0)
    }

    fn size(unit: Unit) -> Unit {
        unit.number(1).bits(1, 0).numbers(&[19, 14]).bits(1, 1).bits(1, 1).bits(1, 0)
    }

    fn signal(unit: Unit, is_full: u32, matrix: u32) -> Unit {
        unit.bits(1, 1).bits(1, 0).bits(1, 0).bits(1, 1).bits(3, 5).bits(1, is_full).bits(1, 1).bits(16, 0x0202).bits(8, matrix).bits(9, 1)
    }

    #[test]
    fn reads_the_colours_behind_every_optional_part_of_a_header() {
        let high = |profile| start(profile).numbers(&[1, 0, 0]).bits(1, 0);
        let flat = (0..8).fold(high(100).bits(1, 1), |unit, list| match list % 3 {
            0 => unit.bits(1, 0),
            1 => unit.bits(1, 1).number(16),
            _ => (0..if list < 6 { 16 } else { 64 }).fold(unit.bits(1, 1), |unit, at| unit.number(at % 4 + 1)),
        });
        let wide = (0..12).fold(start(244).number(3).bits(1, 0).numbers(&[0, 0]).bits(1, 0).bits(1, 1), |unit, _| unit.bits(1, 0));
        let headers = [
            size(start(66).numbers(&[0, 2])),
            size(start(77).numbers(&[4, 0, 6])),
            size(start(77).numbers(&[4, 1]).bits(1, 0).numbers(&[3, 4, 3, 100_000, 7, 1])),
            size(high(100).bits(1, 0).numbers(&[0, 2])),
            size(flat.numbers(&[0, 2])),
            size(wide.numbers(&[0, 2])),
            start(77).numbers(&[0, 2, 1]).bits(1, 0).numbers(&[19, 14]).bits(1, 0).bits(1, 1).bits(1, 1).bits(1, 1).numbers(&[0, 3, 0, 5]),
        ];
        for (at, header) in headers.iter().enumerate() {
            for (matrix, is_bt709) in [(0, None), (1, Some(true)), (2, None), (4, Some(false)), (5, Some(false)), (6, Some(false)), (7, None), (9, None), (255, None)] {
                for is_full in [0, 1] {
                    let unit = signal(Unit(header.0.clone()), is_full, matrix).bytes();
                    let colour = Colour::read(&unit).unwrap();
                    assert_eq!(colour, Colour { matrix: matrix as u8, is_full_range: is_full == 1, ..Colour::default() }, "{at} {matrix}");
                    assert_eq!(colour.is_bt709(), is_bt709, "{at} {matrix}");
                }
            }
            let bare = Unit(header.0.clone()).bits(9, 1);
            assert_eq!(Colour::read(&bare.bytes()), Some(Colour::default()), "{at}");
        }
        let plain = || size(start(66).numbers(&[0, 2])).bits(1, 1);
        let screen = plain().bits(1, 1).bits(8, 255).bits(32, 0x0004_0003).bits(2, 3).bits(1, 1).bits(3, 5).bits(1, 1).bits(1, 0).bits(9, 1);
        assert_eq!(Colour::read(&screen.bytes()), Some(Colour { is_full_range: true, aspect: Some((4, 3)), ..Colour::default() }));
        for (kind, aspect) in [(0, None), (1, Some((1, 1))), (2, Some((12, 11))), (16, Some((2, 1))), (17, None)] {
            let unit = plain().bits(1, 1).bits(8, kind).bits(1, 0).bits(1, 1).bits(3, 5).bits(1, 0).bits(1, 1).bits(24, 0x0910_09).bits(9, 1).bytes();
            assert_eq!(Colour::read(&unit), Some(Colour { primaries: 9, transfer: 16, matrix: 9, is_full_range: false, aspect }), "{kind}");
        }
        assert_eq!(Colour::read(&plain().bits(1, 1).bits(8, 0).bits(2, 0).bits(9, 1).bytes()), Some(Colour::default()));
    }

    #[test]
    fn knows_which_pictures_the_decoder_can_read() {
        for (profile, format, is_decodable) in [(100, [1, 0, 0], true), (100, [0, 0, 0], true), (110, [1, 2, 0], false), (110, [1, 0, 2], false), (122, [2, 0, 0], false)] {
            let unit = size(start(profile).numbers(&format).bits(2, 0).numbers(&[0, 2])).bits(9, 1).bytes();
            assert_eq!((Colour::is_decodable(&unit), Colour::read(&unit)), (is_decodable, Some(Colour::default())), "{profile} {format:?}");
        }
        for (is_whole, tail) in [(1, 0), (0, 1)] {
            let unit = start(77).numbers(&[0, 2, 1]).bits(1, 0).numbers(&[19, 14]).bits(1, is_whole).bits(tail, 1).bits(3, 0).bits(9, 1).bytes();
            assert_eq!((Colour::is_decodable(&unit), Colour::read(&unit)), (is_whole == 1, Some(Colour::default())));
        }
        assert!(Colour::is_decodable(&[]) && Colour::is_decodable(&[0x67, 100]));
    }

    #[test]
    fn a_damaged_header_says_nothing() {
        let unit = signal(size(start(77).numbers(&[4, 1]).bits(1, 0).numbers(&[3, 4, 2, 7, 1])), 1, 1).bytes();
        assert!(Colour::read(&unit).is_some());
        assert_eq!(Colour::shared([&unit[..], &unit]), Colour::read(&unit));
        assert_eq!(Colour::shared([]), None);
        for length in 0..unit.len() - 2 {
            assert_eq!(Colour::read(&unit[..length]), None, "{length}");
            assert_eq!(Colour::shared([&unit[..], &unit[..length]]), None, "{length}");
        }
        assert_eq!(Colour::read(&[&[0x68], &unit[1..]].concat()), None);
        let endless = start(77).numbers(&[4, 1]).bits(1, 0).numbers(&[3, 4, u32::MAX - 1]).bytes();
        assert_eq!(Colour::read(&endless), None);
        assert_eq!(Colour::read(&[&unit[..4], &[0; 65_000]].concat()), None);
        let mut seed = 1u64;
        for _ in 0..200_000 {
            let mut broken = unit.clone();
            for _ in 0..3 {
                seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
                let at = (seed >> 33) as usize % broken.len();
                broken[at] = (seed >> 56) as u8;
            }
            Colour::read(&broken);
        }
    }
}

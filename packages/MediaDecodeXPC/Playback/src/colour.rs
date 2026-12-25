struct Bits<'a> {
    data: &'a [u8],
    index: usize,
    zeros: u8,
    current: u8,
    left: u8,
}

impl<'a> Bits<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self { data, index: 0, zeros: 0, current: 0, left: 0 }
    }

    fn next_byte(&mut self) -> Option<u8> {
        while let Some(&byte) = self.data.get(self.index) {
            self.index += 1;
            if self.zeros >= 2 && byte == 3 {
                self.zeros = 0;
                continue;
            }
            self.zeros = if byte == 0 { (self.zeros + 1).min(2) } else { 0 };
            return Some(byte);
        }
        None
    }

    fn bit(&mut self) -> Option<bool> {
        if self.left == 0 {
            self.current = self.next_byte()?;
            self.left = 8;
        }
        self.left -= 1;
        Some(self.current >> self.left & 1 == 1)
    }

    fn bits(&mut self, mut count: u32) -> Option<u32> {
        let mut value = 0u32;
        while count > 0 {
            if self.left == 0 {
                self.current = self.next_byte()?;
                self.left = 8;
            }
            let take = count.min(u32::from(self.left));
            self.left -= take as u8;
            let mask = (1u32 << take) - 1;
            value = value << take | (u32::from(self.current) >> self.left) & mask;
            count -= take;
        }
        Some(value)
    }

    fn number(&mut self) -> Option<u32> {
        let mut zeros = 0;
        while !self.bit()? {
            zeros += 1;
            if zeros > 31 {
                return None;
            }
        }
        Some((1u32 << zeros) - 1 + self.bits(zeros)?)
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

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Colour {
    pub is_bt709: Option<bool>,
    pub is_full_range: bool,
}

impl Colour {
    pub fn shared<'a>(units: impl IntoIterator<Item = &'a [u8]>) -> Option<Self> {
        let mut colours = units.into_iter().map(Self::read);
        let first = colours.next()??;
        colours.all(|colour| colour == Some(first)).then_some(first)
    }

    pub fn read(unit: &[u8]) -> Option<Self> {
        let mut bits = Bits::new(unit);
        if bits.bits(8)? & 31 != 7 {
            return None;
        }
        let profile = bits.bits(8)?;
        bits.bits(16)?;
        bits.number()?;
        if matches!(profile, 44 | 83 | 86 | 100 | 110 | 118 | 122 | 128 | 134 | 135 | 138 | 139 | 244) {
            let chroma = bits.number()?;
            if chroma == 3 {
                bits.bit()?;
            }
            bits.skip_numbers(2)?;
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
        if !bits.bit()? {
            bits.bit()?;
        }
        bits.bit()?;
        if bits.bit()? {
            bits.skip_numbers(4)?;
        }
        if !bits.bit()? {
            return Some(Self::default());
        }
        if bits.bit()? && bits.bits(8)? == 255 {
            bits.bits(32)?;
        }
        if bits.bit()? {
            bits.bit()?;
        }
        if !bits.bit()? {
            return Some(Self::default());
        }
        bits.bits(3)?;
        let is_full_range = bits.bit()?;
        let matrix = if bits.bit()? { bits.bits(24)? & 255 } else { 2 };
        let is_bt709 = match matrix {
            1 => Some(true),
            4..=6 => Some(false),
            _ => None,
        };
        Some(Self { is_bt709, is_full_range })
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
                    assert_eq!(Colour::read(&unit), Some(Colour { is_bt709, is_full_range: is_full == 1 }), "{at} {matrix}");
                }
            }
            let bare = Unit(header.0.clone()).bits(9, 1);
            assert_eq!(Colour::read(&bare.bytes()), Some(Colour::default()), "{at}");
        }
        let plain = || size(start(66).numbers(&[0, 2])).bits(1, 1);
        let screen = plain().bits(1, 1).bits(8, 255).bits(32, 0x0004_0003).bits(2, 3).bits(1, 1).bits(3, 5).bits(1, 1).bits(1, 0).bits(9, 1);
        assert_eq!(Colour::read(&screen.bytes()), Some(Colour { is_bt709: None, is_full_range: true }));
        assert_eq!(Colour::read(&plain().bits(1, 1).bits(8, 1).bits(2, 0).bits(9, 1).bytes()), Some(Colour::default()));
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

    #[test]
    fn streaming_bits_matches_reference_rbsp_stripper() {
        struct RefBits {
            data: Vec<u8>,
            at: usize,
        }

        impl RefBits {
            fn new(unit: &[u8]) -> Self {
                let mut data = Vec::with_capacity(unit.len());
                let mut zeros = 0usize;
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
                Some((1u32 << zeros) - 1 + self.bits(zeros)?)
            }
        }

        let cases: &[&[u8]] = &[
            &[],
            &[0],
            &[0, 0],
            &[0, 0, 3],
            &[0, 0, 0, 3],
            &[0, 0, 3, 0, 0, 3],
            &[0, 0, 3, 3],
            &[0, 0, 0, 3, 0, 3],
            &[0, 0, 3, 1, 2, 0, 0, 3, 0, 0, 3, 2, 0, 0, 3],
            &[0xff, 0x00, 0x00, 0x03, 0x01, 0x00, 0x00, 0x03, 0x02, 0x00, 0x00, 0x03, 0x03],
            &[0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0x80],
        ];
        for &case in cases {
            let mut got = Bits::new(case);
            let mut want = RefBits::new(case);
            loop {
                let a = got.bit();
                let b = want.bit();
                assert_eq!(a, b);
                if a.is_none() {
                    break;
                }
            }
            for width in [0, 1, 2, 3, 5, 7, 8, 9, 15, 16, 24, 31, 32] {
                let mut got = Bits::new(case);
                let mut want = RefBits::new(case);
                loop {
                    let a = got.bits(width);
                    let b = want.bits(width);
                    assert_eq!(a, b);
                    if a.is_none() || width == 0 {
                        break;
                    }
                }
            }
            let mut got = Bits::new(case);
            let mut want = RefBits::new(case);
            loop {
                let a = got.number();
                let b = want.number();
                assert_eq!(a, b);
                if a.is_none() {
                    break;
                }
            }
        }
        let mut seed = 0x1234_5678_9abc_def0u64;
        let mut buf = vec![0u8; 512];
        for byte in &mut buf {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            *byte = match (seed >> 56) % 4 {
                0 | 1 => 0,
                2 => 3,
                _ => (seed >> 48) as u8,
            };
        }
        let mut got = Bits::new(&buf);
        let mut want = RefBits::new(&buf);
        for step in 0..2000 {
            let width = ((step * 7) % 33) as u32;
            let a = got.bits(width);
            let b = want.bits(width);
            assert_eq!(a, b, "step {step} width {width}");
            if a.is_none() {
                break;
            }
        }
    }
}

#[derive(Clone, Copy, Default, PartialEq, Eq, Hash)]
pub(crate) struct ByteSet(pub(crate) [u64; 4]);

const LOWER: u64 = 0x07ff_fffe;

impl ByteSet {
    pub(crate) const EMPTY: Self = Self([0; 4]);
    pub(crate) const ALL: Self = Self([u64::MAX; 4]);
    pub(crate) const SPACES: Self = Self([0x1_0000_3e00, 0, 0, 0]);
    pub(crate) const DIGITS: Self = Self([0x03ff_0000_0000_0000, 0, 0, 0]);
    pub(crate) const WORDS: Self = Self([0x03ff_0000_0000_0000, 0x07ff_fffe_87ff_fffe, 0, 0]);
    pub(crate) const SEPARATORS: Self = Self([0x3400, 0, 0, 0]);

    pub(crate) fn of(bytes: &[u8]) -> Self {
        if bytes.len() < 256 {
            let mut set = Self::EMPTY;
            bytes.iter().for_each(|&byte| set.insert(byte));
            return set;
        }
        let mut seen = [0; 256];
        for &byte in bytes {
            seen[usize::from(byte)] = 1;
        }
        Self(std::array::from_fn(|word| seen[word * 64..][..64].iter().rev().fold(0, |set, bit| set << 1 | bit)))
    }

    pub(crate) fn literal(byte: u8, ignores_case: bool) -> Self {
        let mut set = Self::of(&[byte]);
        if ignores_case && byte.is_ascii_alphabetic() {
            set.insert(byte ^ 32);
        }
        set
    }

    pub(crate) fn range(first: u8, last: u8) -> Self {
        let mut set = Self::EMPTY;
        for byte in first..=last {
            set.insert(byte);
        }
        set
    }

    pub(crate) fn insert(&mut self, byte: u8) {
        self.0[usize::from(byte >> 6)] |= 1 << (byte & 63);
    }

    pub(crate) fn holds(&self, bytes: &[u8]) -> bool {
        bytes.iter().fold(1, |all, &byte| all & self.0[usize::from(byte >> 6)] >> (byte & 63)) & 1 == 1
    }

    pub(crate) fn contains(&self, byte: u8) -> bool {
        self.0[usize::from(byte >> 6)] >> (byte & 63) & 1 == 1
    }

    pub(crate) fn count(&self) -> u32 {
        self.0.iter().map(|word| word.count_ones()).sum()
    }

    pub(crate) fn only(&self) -> Option<u8> {
        (self.count() == 1).then(|| self.members().next().unwrap_or(0))
    }

    pub(crate) fn members(self) -> impl Iterator<Item = u8> {
        [0, 64, 128, 192].into_iter().zip(self.0).flat_map(|(first, mut word)| {
            std::iter::from_fn(move || {
                let bit = word.trailing_zeros() as u8;
                (word != 0).then(|| {
                    word &= word - 1;
                    first + bit
                })
            })
        })
    }

    pub(crate) fn inverted(self) -> Self {
        Self(self.0.map(|word| !word))
    }

    pub(crate) fn union(self, other: Self) -> Self {
        Self(std::array::from_fn(|place| self.0[place] | other.0[place]))
    }

    pub(crate) fn common(self, other: Self) -> Self {
        Self(std::array::from_fn(|place| self.0[place] & other.0[place]))
    }

    pub(crate) fn meets(self, other: Self) -> bool {
        self.common(other) != Self::EMPTY
    }

    pub(crate) fn ignoring_case(mut self) -> Self {
        let both = (self.0[1] & LOWER) | ((self.0[1] >> 32) & LOWER);
        self.0[1] |= both | (both << 32);
        self
    }
}

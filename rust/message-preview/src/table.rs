use crate::letters::{KINDS, RUNS};

pub(crate) const MARK: u16 = 1;
pub(crate) const LETTER: u16 = 1 << 1;
pub(crate) const BINDER: u16 = 1 << 2;
pub(crate) const PICTURE: u16 = 1 << 3;
pub(crate) const SIGN: u16 = 1 << 4;
pub(crate) const PASSES: u16 = 1 << 5;
pub(crate) const TRAILS: u16 = 1 << 6;
pub(crate) const KOREAN: u16 = 1 << 7;
pub(crate) const FLAG: u16 = 1 << 8;
pub(crate) const JOINER: u16 = 1 << 9;
pub(crate) const HOLDER: u16 = 1 << 10;
pub(crate) const HIDDEN: u16 = 1 << 11;
pub(crate) const COMBINING: u16 = 1 << 12;
pub(crate) const ORDERED: u16 = 1 << 13;

const PAGE: usize = 128;

struct Table<const N: usize> {
    index: [u16; 0x110000 / PAGE],
    pages: [[u16; PAGE]; N],
    used: usize,
}

impl<const N: usize> Table<N> {
    const fn build() -> Self {
        let mut table = Self { index: [0; 0x110000 / PAGE], pages: [[0; PAGE]; N], used: 0 };
        let mut even = [usize::MAX; KINDS.len()];
        let (mut run, mut left) = (0, RUNS[0] as usize / 64);
        let mut page = 0;
        while page < table.index.len() {
            if left == 0 {
                run += 1;
                left = RUNS[run] as usize / 64;
            }
            let kind = RUNS[run] as usize % 64;
            if left >= PAGE && even[kind] != usize::MAX {
                table.index[page] = even[kind] as u16;
                left -= PAGE;
            } else {
                if left >= PAGE {
                    even[kind] = table.used;
                }
                let mut place = 0;
                while place < PAGE {
                    if left == 0 {
                        run += 1;
                        left = RUNS[run] as usize / 64;
                    }
                    table.pages[table.used][place] = KINDS[RUNS[run] as usize % 64];
                    left -= 1;
                    place += 1;
                }
                table.index[page] = table.used as u16;
                table.used += 1;
            }
            page += 1;
        }
        table
    }
}

static TABLE: Table<{ Table::<512>::build().used }> = Table::build();

#[inline]
pub(crate) fn bits(letter: char) -> u16 {
    let value = letter as usize;
    TABLE.pages[usize::from(TABLE.index[value / PAGE])][value % PAGE]
}

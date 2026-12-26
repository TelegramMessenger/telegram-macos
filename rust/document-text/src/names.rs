pub(crate) const LONGEST: usize = 8;

static NAMES: [(u64, u32); 259] = names(include_bytes!("tables/names.txt"));

const fn names<const N: usize>(text: &[u8]) -> [(u64, u32); N] {
    let mut names = [(0, 0); N];
    let mut filled = 0;
    let mut index = 0;
    while index < text.len() {
        let mut name = (0, 0);
        while text[index] != b':' {
            name.0 = name.0 << 8 | text[index] as u64;
            index += 1;
        }
        index += 1;
        while text[index] > b' ' {
            name.1 = name.1 << 4 | (text[index] as char).to_digit(16).unwrap();
            index += 1;
        }
        index += 1;
        let mut place = filled;
        while place > 0 && names[place - 1].0 > name.0 {
            names[place] = names[place - 1];
            place -= 1;
        }
        names[place] = name;
        filled += 1;
    }
    assert!(filled == N);
    names
}

pub(crate) fn letter(name: &[u8]) -> Option<char> {
    if name.len() > LONGEST {
        return None;
    }
    let key = name.iter().fold(0, |key, &byte| key << 8 | u64::from(byte));
    let place = NAMES.binary_search_by_key(&key, |name| name.0).ok()?;
    char::from_u32(NAMES[place].1)
}

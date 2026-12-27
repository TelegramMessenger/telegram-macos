const MOST_PLACES: usize = 1 << 11;
const BYTES_PER_PLACE: usize = 64;
const SPREAD: u64 = 0x9e37_79b9_7f4a_7c15;

pub struct Known<'a> {
    names: Vec<(&'a str, Option<u32>)>,
}

impl<'a> Known<'a> {
    pub fn new(bytes: usize) -> Self {
        let places = (bytes / BYTES_PER_PLACE + 1)
            .min(MOST_PLACES)
            .next_power_of_two();
        Self {
            names: vec![("", None); places],
        }
    }

    pub fn get(&self, name: &str) -> Option<Option<u32>> {
        let (known, id) = self.names[self.place(name)];
        (known == name).then_some(id)
    }

    pub fn set(&mut self, name: &'a str, id: Option<u32>) {
        let place = self.place(name);
        self.names[place] = (name, id);
    }

    fn place(&self, name: &str) -> usize {
        mixed(name) as usize & (self.names.len() - 1)
    }
}

fn mixed(name: &str) -> u64 {
    let bytes = name.as_bytes();
    let (first, last) = match (bytes.first_chunk(), bytes.last_chunk()) {
        (Some(first), Some(last)) => (u64::from_le_bytes(*first), u64::from_le_bytes(*last)),
        _ => match (bytes.first_chunk(), bytes.last_chunk()) {
            (Some(first), Some(last)) => (
                u32::from_le_bytes(*first).into(),
                u32::from_le_bytes(*last).into(),
            ),
            _ => (
                bytes
                    .iter()
                    .fold(0, |all, byte| all << 8 | u64::from(*byte)),
                0,
            ),
        },
    };
    (first ^ last.rotate_left(23) ^ bytes.len() as u64).wrapping_mul(SPREAD) >> 32
}

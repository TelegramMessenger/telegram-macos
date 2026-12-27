pub type Name = [u8; 4];

pub fn u32_at(bytes: &[u8], offset: usize) -> Option<u32> {
    bytes.get(offset..)?.first_chunk().map(|bytes| u32::from_be_bytes(*bytes))
}

pub fn i64_at(bytes: &[u8], offset: usize) -> Option<i64> {
    bytes.get(offset..)?.first_chunk().map(|bytes| i64::from_be_bytes(*bytes))
}

pub fn box_header(header: &[u8], left: u64) -> Option<(Name, u64, u64)> {
    let name = u32_at(header, 4)?.to_be_bytes();
    let (start, size) = match u32_at(header, 0)? {
        0 => (8, left),
        1 => (16, i64_at(header, 8)?.try_into().ok()?),
        size => (8, u64::from(size)),
    };
    (start..=left).contains(&size).then_some((name, start, size))
}

#[derive(Clone)]
pub struct Boxes<'a> {
    rest: &'a [u8],
}

impl<'a> Boxes<'a> {
    pub fn all(bytes: &'a [u8]) -> Option<Self> {
        let mut rest = bytes;
        while rest.len() >= 8 {
            rest = split(rest)?.2;
        }
        Some(Self { rest: bytes })
    }

    pub fn first<const COUNT: usize>(self, names: [&Name; COUNT]) -> [Option<&'a [u8]>; COUNT] {
        let mut found = [None; COUNT];
        for (name, body) in self {
            if let Some(index) = names.iter().position(|wanted| **wanted == name) {
                found[index] = found[index].or(Some(body));
            }
        }
        found
    }
}

impl<'a> Iterator for Boxes<'a> {
    type Item = (Name, &'a [u8]);

    fn next(&mut self) -> Option<Self::Item> {
        let (name, body, rest) = split(self.rest)?;
        self.rest = rest;
        Some((name, body))
    }
}

fn split(bytes: &[u8]) -> Option<(Name, &[u8], &[u8])> {
    let (name, start, size) = box_header(bytes, bytes.len() as u64)?;
    let (whole, rest) = bytes.split_at_checked(usize::try_from(size).ok()?)?;
    Some((name, whole.get(usize::try_from(start).ok()?..)?, rest))
}

pub fn child<'a>(bytes: &'a [u8], name: &Name) -> Option<&'a [u8]> {
    let [found] = Boxes::all(bytes)?.first([name]);
    found
}

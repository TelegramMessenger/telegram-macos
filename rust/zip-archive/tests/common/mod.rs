#![allow(dead_code)]

pub struct Random(u64);

impl Random {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 16
    }

    fn below(&mut self, count: usize) -> usize {
        (self.next() % count as u64) as usize
    }

    fn noise(&mut self, count: usize) -> Vec<u8> {
        (0..count).map(|_| self.next() as u8).collect()
    }

    fn mixed(&mut self, count: usize) -> Vec<u8> {
        const DISTANCES: [usize; 9] = [1, 2, 3, 4096, 4097, 32505, 32506, 32507, 32768];
        const LENGTHS: [usize; 9] = [3, 4, 5, 6, 10, 33, 258, 259, 600];
        let mut bytes = Vec::with_capacity(count + 1000);
        let letters = 1 + self.below(256);
        while bytes.len() < count {
            match self.below(10) {
                3..8 if !bytes.is_empty() => {
                    let distance = match self.below(4) {
                        0 => DISTANCES[self.below(9)],
                        _ => 1 + self.below(33000),
                    };
                    let start = bytes.len().saturating_sub(distance);
                    for index in 0..LENGTHS[self.below(9)] {
                        bytes.push(bytes[start + index]);
                    }
                }
                8 => bytes.resize(bytes.len() + self.below(900), letters as u8),
                9 => {
                    for _ in 0..self.below(200) {
                        bytes.push(b"etaoin shrdlu"[self.below(13) * self.below(13) / 13]);
                    }
                }
                _ => {
                    for _ in 0..1 + self.below(60) {
                        bytes.push(self.below(letters) as u8);
                    }
                }
            }
        }
        bytes.truncate(count);
        bytes
    }
}

fn repeated_at_the_edge(seed: u64, tail: usize, cycles: usize) -> Vec<u8> {
    let place = 65274 + cycles * 32768;
    let mut bytes = Random::new(seed).noise(place + tail);
    let length = tail.min(40);
    bytes.copy_within(place - 32506..place - 32506 + length, place);
    bytes
}

fn uneven_letters() -> Vec<u8> {
    let mut bytes = Vec::new();
    let (mut count, mut next) = (1, 1);
    for letter in 0..20u8 {
        bytes.resize(bytes.len() + count, letter * 7);
        (count, next) = (next, count + next);
    }
    let mut random = Random::new(8);
    for index in (1..bytes.len()).rev() {
        bytes.swap(index, random.below(index + 1));
    }
    bytes
}

fn long_chains(letters: usize, count: usize) -> Vec<u8> {
    let mut random = Random::new(letters as u64);
    let mut bytes = Vec::new();
    while bytes.len() < count {
        bytes.extend_from_slice(b"abc");
        bytes.push(random.below(letters) as u8);
    }
    bytes
}

fn last_try(before: usize, between: usize) -> Vec<u8> {
    let mut random = Random::new(12);
    let end = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    let mut bytes = [b"-abc", &end[..]].concat();
    for _ in 0..between {
        bytes.extend_from_slice(b"abc");
        bytes.push(b'e' + random.below(20) as u8);
    }
    for part in [b"+abc", &end[..before - 4], b"*+abc", end] {
        bytes.extend_from_slice(part);
    }
    bytes
}

fn three_bytes(distance: usize) -> Vec<u8> {
    let mut bytes = Random::new(13).noise(distance + 20);
    for byte in &mut bytes {
        *byte |= 0xc0;
    }
    for place in [0, distance] {
        bytes[place + 1..place + 4].copy_from_slice(b"abc");
    }
    bytes
}

fn full_block() -> Vec<u8> {
    let mut bytes = Random::new(4).noise(16382);
    bytes.extend_from_within(1000..1015);
    bytes
}

fn two_letters(count: usize) -> Vec<u8> {
    let mut random = Random::new(10);
    let mut bytes = Vec::new();
    while bytes.len() < count {
        if bytes.len() > 100 && random.below(3) == 0 {
            let start = bytes.len() - 1 - random.below(bytes.len().min(32000) - 1);
            for index in 0..28 + random.below(12) {
                bytes.push(bytes[start + index]);
            }
        }
        for _ in 0..1 + random.below(300) {
            bytes.push(b'a' + random.below(2) as u8);
        }
    }
    bytes
}

fn runs(count: usize) -> Vec<u8> {
    let mut random = Random::new(11);
    let mut bytes = Vec::new();
    while bytes.len() < count {
        bytes.extend_from_slice(b"aaaaaaa");
        bytes.push(random.next() as u8);
    }
    bytes
}

pub fn files() -> Vec<(String, Vec<u8>)> {
    let mut files: Vec<(String, Vec<u8>)> = vec![
        ("empty".into(), Vec::new()),
        ("one".into(), vec![7]),
        ("tolerated".into(), vec![8, 7, 27, 12]),
        ("text".into(), b"\tone, two\r\n".to_vec()),
        ("binary".into(), b"one, two\x06".to_vec()),
        ("tab".into(), vec![9]),
        ("feed".into(), vec![10]),
        ("return".into(), vec![13]),
        ("uneven".into(), uneven_letters()),
        ("chains".into(), long_chains(256, 40000)),
        ("few-chains".into(), long_chains(16, 30000)),
        ("two-letters".into(), two_letters(40000)),
        ("runs".into(), runs(40000)),
        ("zeros".into(), vec![0; 600_000]),
        ("period".into(), b"0123456789".repeat(50_000)),
    ];
    for count in [16382, 16383, 16384, 32766, 32767] {
        files.push((format!("noise-{count}"), Random::new(5).noise(count)));
    }
    for (seed, tail, cycles) in [
        (17, 40, 0),
        (17, 261, 0),
        (17, 262, 0),
        (17, 263, 0),
        (10, 261, 1),
        (10, 262, 1),
        (3, 300, 2),
    ] {
        files.push((
            format!("edge-{tail}-{cycles}"),
            repeated_at_the_edge(seed, tail, cycles),
        ));
    }
    for (before, between) in [(31, 4094), (31, 4095), (31, 1023), (32, 1022), (32, 1023)] {
        files.push((
            format!("tries-{before}-{between}"),
            last_try(before, between),
        ));
    }
    for distance in [4096, 4097] {
        files.push((format!("three-{distance}"), three_bytes(distance)));
    }
    files.push(("full-block".into(), full_block()));
    for (seed, count) in [
        (1, 300),
        (2, 5000),
        (3, 32506),
        (4, 65536),
        (5, 98042),
        (6, 300_000),
        (7, 900_000),
    ] {
        files.push((format!("mixed-{count}"), Random::new(seed).mixed(count)));
    }
    files
}

#[derive(Clone)]
struct Member {
    name: Vec<u8>,
    payload: Vec<u8>,
    size: u32,
    method: u16,
    flags: u16,
    extra: (u16, u16),
    comment: u16,
    disk: u16,
    offset: Option<u32>,
}

impl Member {
    fn stored(name: &[u8], payload: &[u8]) -> Self {
        Self {
            name: name.to_vec(),
            payload: payload.to_vec(),
            size: payload.len() as u32,
            method: 0,
            flags: 0,
            extra: (0, 0),
            comment: 0,
            disk: 0,
            offset: None,
        }
    }
}

fn archive(members: &[Member], comment: &[u8]) -> Vec<u8> {
    let mut archive = Vec::new();
    let mut directory = Vec::new();
    for member in members {
        let offset = member.offset.unwrap_or(archive.len() as u32);
        let mut fields = Vec::new();
        for value in [20, member.flags, member.method, 0, 33] {
            fields.extend_from_slice(&value.to_le_bytes());
        }
        for value in [0x1234_5678, member.payload.len() as u32, member.size] {
            fields.extend_from_slice(&value.to_le_bytes());
        }
        fields.extend_from_slice(&(member.name.len() as u16).to_le_bytes());
        archive.extend_from_slice(b"PK\x03\x04");
        archive.extend_from_slice(&fields);
        archive.extend_from_slice(&member.extra.0.to_le_bytes());
        archive.extend_from_slice(&member.name);
        archive.resize(archive.len() + usize::from(member.extra.0), 1);
        archive.extend_from_slice(&member.payload);
        directory.extend_from_slice(b"PK\x01\x02\x14\x03");
        directory.extend_from_slice(&fields);
        for value in [member.extra.1, member.comment, member.disk, 0, 0, 0] {
            directory.extend_from_slice(&value.to_le_bytes());
        }
        directory.extend_from_slice(&offset.to_le_bytes());
        directory.extend_from_slice(&member.name);
        let rest = usize::from(member.extra.1) + usize::from(member.comment);
        directory.resize(directory.len() + rest, 2);
    }
    let offset = archive.len() as u32;
    archive.extend_from_slice(&directory);
    archive.extend_from_slice(b"PK\x05\x06\0\0\0\0");
    for _ in 0..2 {
        archive.extend_from_slice(&(members.len() as u16).to_le_bytes());
    }
    archive.extend_from_slice(&(directory.len() as u32).to_le_bytes());
    archive.extend_from_slice(&offset.to_le_bytes());
    archive.extend_from_slice(&(comment.len() as u16).to_le_bytes());
    archive.extend_from_slice(comment);
    archive
}

pub fn archives() -> Vec<(String, Vec<Vec<u8>>)> {
    let first = Member {
        extra: (3, 5),
        comment: 2,
        ..Member::stored("dir/ä".as_bytes(), b"hello")
    };
    let second = Member {
        method: 8,
        size: 6,
        ..Member::stored(b"b", &[0x4b, 0x84, 0x01, 0x00])
    };
    let ordinary = archive(&[first.clone(), second.clone()], b"note");
    let small = archive(&[Member::stored(b"a", b"x")], b"");
    let mut groups = vec![
        (
            "ordinary".to_owned(),
            vec![ordinary.clone(), small.clone(), archive(&[], b"")],
        ),
        (
            "start-cut".to_owned(),
            (1..=ordinary.len())
                .map(|count| ordinary[count..].to_vec())
                .collect(),
        ),
        (
            "end-cut".to_owned(),
            (0..ordinary.len())
                .map(|count| ordinary[..count].to_vec())
                .collect(),
        ),
        (
            "small-cut".to_owned(),
            (0..small.len())
                .map(|count| small[..count].to_vec())
                .collect(),
        ),
        (
            "one-byte-out".to_owned(),
            (0..ordinary.len())
                .map(|place| {
                    let mut bytes = ordinary.clone();
                    bytes.remove(place);
                    bytes
                })
                .collect(),
        ),
    ];
    for (name, change) in [
        ("lowest-bit", (|byte| byte ^ 1) as fn(u8) -> u8),
        ("highest-bit", |byte| byte ^ 0x80),
        ("third-bit", |byte| byte ^ 8),
        ("zero", |_| 0),
        ("full", |_| 0xff),
    ] {
        let changed = |place: usize| {
            let mut bytes = ordinary.clone();
            bytes[place] = change(bytes[place]);
            bytes
        };
        groups.push((name.to_owned(), (0..ordinary.len()).map(changed).collect()));
    }
    let named = |names: &[&[u8]]| {
        let members: Vec<_> = names
            .iter()
            .map(|name| Member::stored(name, b"x"))
            .collect();
        archive(&members, b"")
    };
    groups.push((
        "names".to_owned(),
        vec![
            named(&[b"a", b"a"]),
            named(&[b"a", b"A"]),
            named(&["\u{fb01}".as_bytes(), b"fi"]),
            named(&["\u{feff}a".as_bytes(), b"a"]),
            named(&[b"a\0", b"a"]),
            named(&[b"../a", b"/a", b"..\\a", b"C:\\a", b"a/../../b", b"."]),
            named(&[b""]),
            named(&[b"\xc0\x80"]),
            named(&[b"\xed\xa0\x80"]),
            named(&[b"\xf4\x90\x80\x80"]),
            named(&[b"a\xe2\x82"]),
            named(&["\u{10ffff}\u{ffff}".as_bytes()]),
            named(&[&[b'n'; 300]]),
        ],
    ));
    let inner = archive(&[Member::stored(b"inner", b"12345")], b"");
    let shared = |name: &[u8], offset| Member {
        offset: Some(offset),
        ..Member::stored(name, b"x")
    };
    let odd = |change: fn(&mut Member)| {
        let mut member = second.clone();
        change(&mut member);
        archive(&[first.clone(), member], b"")
    };
    groups.push((
        "places".to_owned(),
        vec![
            archive(&[Member::stored(b"a", b"x"), shared(b"a/", 0)], b""),
            archive(&[Member::stored(b"a", b"x"), shared(b"b", 0)], b""),
            archive(
                &[
                    Member::stored(b"outer", &inner),
                    Member {
                        offset: Some(35),
                        ..Member::stored(b"inner", b"12345")
                    },
                ],
                b"",
            ),
            archive(&[shared(b"a", 5)], b""),
            archive(&[shared(b"a", 0x7fff_ffff)], b""),
            archive(&[shared(b"a", 0xffff_fffe)], b""),
            archive(&[shared(b"a", 0xffff_ffff)], b""),
            [b"before".as_slice(), &small].concat(),
            [&small[..], b"after"].concat(),
        ],
    ));
    groups.push((
        "members".to_owned(),
        vec![
            odd(|member| member.size = 0),
            odd(|member| member.size = 4097),
            odd(|member| member.size = 0xffff_fffe),
            odd(|member| member.size = 0xffff_ffff),
            odd(|member| member.method = 0),
            odd(|member| member.method = 9),
            odd(|member| member.method = 12),
            odd(|member| member.flags = 1),
            odd(|member| member.flags = 8),
            odd(|member| member.flags = 0x800),
            odd(|member| member.disk = 1),
            odd(|member| member.payload.clear()),
            archive(&vec![Member::stored(b"a", b""); 9], b""),
            archive(
                &(0..9)
                    .map(|index| Member::stored(&[b'0' + index], b""))
                    .collect::<Vec<_>>(),
                b"",
            ),
        ],
    ));
    let ended = |comment: &[u8]| archive(&[Member::stored(b"a", b"x")], comment);
    let empty_end = archive(&[], b"");
    groups.push((
        "comments".to_owned(),
        vec![
            ended(&empty_end),
            ended(&archive(&[], b"12")),
            ended(&[&empty_end[..], b"PK"].concat()),
            ended(&[b'P'; 0xffff]),
            [&ended(&[b'P'; 0xffff])[..], b"P"].concat(),
            [
                &small[..small.len() - 22],
                b"gap",
                &small[small.len() - 22..],
            ]
            .concat(),
        ],
    ));
    groups
}

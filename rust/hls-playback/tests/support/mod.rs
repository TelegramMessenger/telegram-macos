#![allow(dead_code)]

use telegram_hls_playback::{Codec, PartTiming, PlaylistError, Span, part_timing, read_playlist};

pub struct Random(u64);

impl Random {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    pub fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 11
    }

    pub fn below(&mut self, count: usize) -> usize {
        (self.next() % count as u64) as usize
    }

    pub fn is_one_in(&mut self, count: usize) -> bool {
        self.below(count) == 0
    }

    pub fn of<T: Copy>(&mut self, all: &[T]) -> T {
        all[self.below(all.len())]
    }
}

const SPACES: [&str; 14] =
    ["", "", "", "", "", "", " ", "\t", "  ", "\u{a0}", "\u{2003}", "\u{3000}", "\u{200b}", "\u{180e}"];
const ENDS: [&str; 7] = ["\n", "\r\n", "\r\r\n", "\r\r\r\n", "\r", "\u{2028}", "\n\n"];
const NUMBERS: &str = "5|4.83333|0.333333|1.75|5.005|0|-0|+5|-1|5.|.5|.||1e3|1E-3|1e|1e+|1e400|1e-400|1e30|9223372036854775807|\
    9223372036854775808|inf|-inf|nan|infinity|0x10|0X1.8p3|0x|0x.8|0x1p|0x1p-1074|0x1p-1075|0x1.8p-1074|\
    0x1.fffffffffffff7p1023|0x1.fffffffffffff8p1023|0x1p1024|0x123456789abcdef01|0x1.00000000000008p0|\
    0x1.00000000000018p0|0x0p99999999999999999999|0x.0000000000000000000000000001p100|1_000|\u{665}|5\u{301}|\
    5\0|00005|1.7976931348623157e308|1.7976931348623159e308|4.9e-324|2.4e-324|0x1p9999999999999999999|٣.٥|５|\
    0.1000000000000000055511151231257827021181583404541015625|2.2250738585072011e-308";
const ODD: [&str; 26] = [
    "\u{301}",
    "\u{600}",
    "\u{200d}",
    "\u{fe0f}",
    "\u{20e3}",
    "\u{338}",
    "\u{1f600}",
    "\u{1f1f0}",
    "\u{e9}",
    "e\u{301}",
    "\u{2126}",
    "\u{3a9}",
    "\u{ac00}",
    "\u{1100}\u{1161}",
    "\u{a0}",
    "\u{85}",
    "\0",
    "\"",
    ",",
    "=",
    ":",
    "@",
    "#",
    "\t",
    " ",
    "\r",
];
const TAGS: [&str; 12] = [
    "#EXTINF",
    "#EXT-X-BYTERANGE",
    "#EXT-X-MAP",
    "#EXT-X-VERSION",
    "#EXT-X-TARGETDURATION",
    "#EXT-X-MEDIA-SEQUENCE",
    "#EXT-X-PLAYLIST-TYPE",
    "#EXT-X-ENDLIST",
    "#EXT-X-INDEPENDENT-SEGMENTS",
    "#EXTM3U",
    "# note",
    "#ext-x-version",
];
const RESOURCES: [&str; 6] = ["mtproto:1", "mtproto:2", "caf\u{e9}", "cafe\u{301}", "\u{2126}", "\u{3a9}"];

fn number(random: &mut Random) -> String {
    match random.below(8) {
        0 => random.of(&NUMBERS.split('|').collect::<Vec<_>>()).to_owned(),
        1 => format!("{}", f64::from_bits(random.next() << 11 | random.next() & 0x7ff)),
        2 => format!("{:e}", f64::from_bits(random.next() << 11 | random.next() & 0x7ff)),
        3 => {
            let (top, low, power) = (random.next(), random.next(), random.below(2400) as i64 - 1200);
            format!("0x{:x}.{:x}p{power}", top >> random.below(53), low >> random.below(53))
        }
        4 => format!("{}.{}", random.below(100), random.next()),
        _ => format!("{}", random.below(10_000)),
    }
}

fn byte_range(random: &mut Random) -> String {
    let length = if random.is_one_in(60) { number(random) } else { random.below(500_000).to_string() };
    match random.below(8) {
        0 => length,
        1 if random.is_one_in(8) => format!("{length}@{}", number(random)),
        _ => format!("{length}@{}", random.below(1 << 40)),
    }
}

fn spaced(random: &mut Random, text: &str) -> String {
    if !random.is_one_in(6) {
        return text.to_owned();
    }
    format!("{}{text}{}", random.of(&SPACES), random.of(&SPACES))
}

pub fn playlist(seed: u64) -> String {
    let mut random = Random::new(seed);
    let random = &mut random;
    let is_tidy = random.is_one_in(2);
    let resource = random.of(&RESOURCES);
    let mut lines = Vec::new();
    if random.is_one_in(20) {
        lines.push(random.of(&SPACES).to_owned());
        lines.push(random.of(&["", " \u{301}", "\u{2028}\u{200d}", "\u{200b}", "\u{85}\u{b}\r"]).to_owned());
    }
    lines.push(if random.is_one_in(40) { "#EXTM3U ".to_owned() } else { "#EXTM3U".to_owned() });
    for tag in ["#EXT-X-TARGETDURATION", "#EXT-X-VERSION", "#EXT-X-MEDIA-SEQUENCE"] {
        if !random.is_one_in(3) {
            let value = if is_tidy || !random.is_one_in(12) { random.below(20).to_string() } else { number(random) };
            lines.push(format!("{tag}:{}", spaced(random, &value)));
        }
    }
    if !random.is_one_in(4) {
        let range = byte_range(random);
        let (gap, uri) =
            (random.of(&["", "", " ", "\u{a0}"]), if random.is_one_in(9) { random.of(&["", "x"]) } else { resource });
        lines.push(match random.below(8) {
            0 => format!("#EXT-X-MAP:URI=\"{uri}\""),
            1 => format!("#EXT-X-MAP:BYTERANGE=\"{range}\",{gap}URI{gap}=\"{uri}\""),
            2 => format!("#EXT-X-MAP:URI={gap}{uri}{gap},BYTERANGE={range}"),
            3 => format!("#EXT-X-MAP:X=\"a,b=c\",URI=\"{uri}\"z,{gap}BYTERANGE=\"{range}\",URI=\"{uri}"),
            _ => format!("#EXT-X-MAP:URI=\"{uri}\",BYTERANGE=\"{range}\""),
        });
    }
    for _ in 0..random.of(&[0, 1, 1, 1, 2, 2, 3, 4, 6, 20]) {
        let uri = if random.is_one_in(40) { random.of(&RESOURCES) } else { resource };
        let duration = match random.below(4) {
            _ if is_tidy => "4.83333".to_owned(),
            0 if random.is_one_in(4) => number(random),
            1 => {
                let high = random.next() >> random.below(53);
                format!("0x{high:x}.{:x}p{}", random.next(), random.below(2200) as i64 - 1150)
            }
            2 => format!("{:e}", f64::from_bits((random.next() << 11 | random.next() & 0x7ff) >> 1)),
            _ => format!("{}.{}", random.below(100), random.next()),
        };
        let name = if random.is_one_in(40) { ",\u{301}" } else { random.of(&["", ",", ",name", ",\u{431}"]) };
        if !random.is_one_in(12) {
            lines.push(format!("#EXTINF:{}{name}", spaced(random, &duration)));
        }
        let range = byte_range(random);
        if !random.is_one_in(80) {
            lines.push(format!("#EXT-X-BYTERANGE:{}", spaced(random, &range)));
        }
        lines.push(spaced(random, uri));
        if random.is_one_in(40) {
            let value = number(random);
            lines.push(format!("{}{}{value}", random.of(&TAGS), random.of(&[":", ":", ""])));
        }
    }
    if random.is_one_in(2) {
        lines.push("#EXT-X-ENDLIST".to_owned());
    }
    let end = random.of(&["\n", "\n", "\n", "\r\n", "\r\r\n"]);
    let mut text = if random.is_one_in(20) { "\u{feff}".to_owned() } else { String::new() };
    for line in lines {
        text += &line;
        text += if is_tidy || !random.is_one_in(20) { end } else { random.of(&ENDS) };
    }
    for _ in 0..random.of(&[0, 0, 0, 0, 1, 1, 2, 5]) {
        let places: Vec<usize> = text.char_indices().map(|(place, _)| place).chain([text.len()]).collect();
        let (first, second) = (random.of(&places), random.of(&places));
        match random.below(6) {
            0 => text.truncate(first),
            1 if first < text.len() => {
                text.remove(first);
            }
            2 => {
                let copy: String = text[first..].chars().take(random.below(60)).collect();
                text.insert_str(second, &copy);
            }
            _ => text.insert_str(first, random.of(&ODD)),
        }
    }
    text
}

fn put(out: &mut Vec<u8>, value: u32) {
    out.extend(value.to_be_bytes());
}

fn words(all: &[u32]) -> Vec<u8> {
    all.iter().flat_map(|word| word.to_be_bytes()).collect()
}

struct Maker {
    random: Random,
    oddness: usize,
}

impl Maker {
    fn is_odd(&mut self) -> bool {
        self.oddness > 0 && self.random.is_one_in(self.oddness)
    }

    fn file_box(&mut self, name: &[u8; 4], body: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        let size = body.len() as u32 + 8;
        if self.is_odd() {
            match self.random.below(5) {
                0 => put(&mut out, 0),
                1 | 2 => {
                    put(&mut out, 1);
                    out.extend(name);
                    let size = u64::from(size) + 8;
                    let size =
                        if self.is_odd() { self.random.of(&[u64::MAX, 1 << 63, i64::MAX as u64, 15]) } else { size };
                    out.extend(size.to_be_bytes());
                    out.extend(body);
                    return out;
                }
                3 => put(&mut out, self.random.below(12) as u32),
                _ => put(&mut out, size.wrapping_add(self.random.below(9) as u32).wrapping_sub(4)),
            }
        } else {
            put(&mut out, size);
        }
        out.extend(name);
        out.extend(body);
        out
    }

    fn full(&mut self, name: &[u8; 4], version: u8, flags: u32, body: &[u8]) -> Vec<u8> {
        let mut whole = words(&[u32::from(version) << 24 | flags]);
        whole.extend(body);
        if self.is_odd() {
            whole.truncate(self.random.below(whole.len() + 1));
        }
        self.file_box(name, &whole)
    }

    fn descriptor(&mut self, tag: u8, body: &[u8]) -> Vec<u8> {
        let tag = if self.is_odd() { tag + 1 } else { tag };
        let size = if self.is_odd() { body.len() + 1 } else { body.len() };
        let mut out = vec![tag];
        out.extend(&[0x80; 3][..self.random.of(&[0, 0, 0, 1, 3, 3])]);
        if self.is_odd() {
            out.push(0x80);
        }
        out.push(size as u8 & 0x7f);
        out.extend(body);
        out
    }

    fn sound(&mut self) -> Vec<u8> {
        let is_plain = !self.random.is_one_in(4);
        let config: &[u8] = self.random.of(&[
            &[0x11, 0x90],
            &[0x11, 0x88, 0x56, 0xe5, 0x00],
            &[0x11, 0x88, 0x56, 0xe5, 0x00, 0x00],
            &[0x11, 0x88, 0x56, 0xe5, 0x00, 0x01],
            &[0x11, 0x88, 0x56, 0xe5],
            &[0x11, 0x88, 0x56, 0xe5, 0x80],
            &[0x12, 0x10],
            &[0x2b, 0x10, 0x88, 0x00],
            &[0x13, 0x10, 0x56, 0xe5, 0x98],
            &[0x11, 0x80],
            &[0x11, 0x94],
            &[0x29, 0x90],
            &[0x11, 0xc0],
            &[0x11, 0x92],
            &[0x11, 0x91],
            &[0x17, 0x90],
            &[0x11],
            &[],
        ]);
        let config = self.descriptor(5, if is_plain { &[0x11, 0x90] } else { config });
        let mut decoder = vec![if self.is_odd() { 0x6b } else { 0x40 }, 0x15, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0];
        decoder.extend(config);
        let decoder = self.descriptor(4, &decoder);
        let flags = self.random.of(&[0, 0, 0, 0, 0x20, 0x40, 0x80, 0xe0]);
        let mut stream = vec![0, 2, flags];
        if flags & 0x80 != 0 {
            stream.extend([1, 2]);
        }
        if flags & 0x40 != 0 {
            stream.extend([3, b'u', b'r', b'l']);
        }
        if flags & 0x20 != 0 {
            stream.extend([1, 2]);
        }
        stream.extend(decoder);
        stream.extend([6, 1, 2]);
        let stream = self.descriptor(3, &stream);
        let mut entry = vec![0; 28];
        entry[7] = 1;
        if self.is_odd() {
            entry[8 + self.random.below(2)] = 1;
        }
        entry.extend(self.full(b"esds", 0, 0, &stream));
        let name = self.random.of(&[b"mp4a", b"mp4a", b"mp4a", b"mp4a", b"ac-3"]);
        self.file_box(name, &entry)
    }

    fn track(&mut self, id: u32, handler: &[u8; 4], timescale: u32) -> Vec<u8> {
        let version = self.random.of(&[0, 0, 0, 1, 2]);
        let times = if version == 1 { 4 } else { 2 };
        let header = [words(&vec![7; times]), words(&[id, 0]), vec![0; 60]].concat();
        let mut parts = vec![self.full(b"tkhd", version, 3, &header)];
        let start = self.random.of(&[0, 1024, 2112, 90_000]);
        let edits = match self.random.below(10) {
            0..=2 => None,
            3 => Some(self.full(b"elst", 1, 0, &words(&[1, 0, 0, 0, start, 0x10000]))),
            4 if self.oddness > 0 => {
                let mut edit = [1, 0, start, 0x10000];
                let index = self.random.below(4);
                edit[index] = self.random.of(&[0, 1, 2, u32::MAX, 0x20000]);
                Some(self.full(b"elst", 0, 0, &words(&edit)))
            }
            5 if self.oddness > 0 => {
                let high = self.random.of(&[0x7fff_ffff, u32::MAX]);
                Some(self.full(b"elst", 1, 0, &words(&[1, 0, 0, high, start, 0x10000])))
            }
            _ => Some(self.full(b"elst", 0, 0, &words(&[1, 0, start, 0x10000]))),
        };
        if let Some(edits) = edits {
            parts.push(self.file_box(b"edts", &edits));
        }
        let version = self.random.of(&[0, 0, 0, 1]);
        let times = if version == 1 { 4 } else { 2 };
        let media = self.full(b"mdhd", version, 0, &words(&[&vec![0; times][..], &[timescale, 0, 0]].concat()));
        let kind = self.full(b"hdlr", 0, 0, &[&[0; 4], &handler[..], &[0; 13]].concat());
        let entry = if handler == b"soun" {
            self.sound()
        } else {
            let names = [
                b"avc1", b"avc3", b"hvc1", b"hev1", b"av01", b"vp09", b"vp08", b"avc1", b"avc1", b"avc1", b"avc1",
                b"avc1", b"mp4v",
            ];
            let name = self.random.of(&names);
            self.file_box(name, &[0; 78])
        };
        let count = if self.is_odd() { 0 } else { 1 };
        let samples = self.full(b"stsd", 0, 0, &[words(&[count]), entry].concat());
        let table = self.file_box(b"stbl", &samples);
        let information = self.file_box(b"minf", &table);
        let body = self.shuffled(vec![media, kind, information]);
        parts.push(self.file_box(b"mdia", &body));
        let body = self.shuffled(parts);
        self.file_box(b"trak", &body)
    }

    fn shuffled(&mut self, mut parts: Vec<Vec<u8>>) -> Vec<u8> {
        if self.is_odd() {
            let (first, second) = (self.random.below(parts.len()), self.random.below(parts.len()));
            parts.swap(first, second);
        }
        if self.is_odd() {
            let index = self.random.below(parts.len());
            if self.random.is_one_in(2) {
                parts.remove(index);
            } else {
                let mut copy = parts[index].clone();
                if copy.len() > 8 {
                    let place = 8 + self.random.below(copy.len() - 8);
                    copy[place] ^= self.random.of(&[0, 1, 0x80, 0xff]);
                }
                let place = self.random.below(parts.len() + 1);
                parts.insert(place, copy);
            }
        }
        if self.random.is_one_in(6) {
            let free = self.file_box(b"free", &[0; 5]);
            parts.push(free);
        }
        let mut body = parts.concat();
        if self.is_odd() {
            body.extend(&[0; 7][..self.random.below(8)]);
        }
        body
    }

    fn run(&mut self, duration: u32) -> Vec<u8> {
        let mut flags = self.random.of(&[0x1, 0x5, 0x0]) | (self.random.below(16) as u32) << 8;
        if self.is_odd() {
            flags |= 0x2;
        }
        let count = match self.random.below(30) {
            0 => 0,
            1 => 400,
            2 if self.oddness > 0 => 40_000,
            _ => self.random.below(12) as u32 + 1,
        };
        let is_long = count == 40_000 && flags & 0xf00 != 0;
        let written = if is_long { 3 } else { count };
        let declared = if self.is_odd() {
            self.random.of(&[0, count + 1, 65_536, 65_537, u32::MAX, 0x4000_0001])
        } else {
            written
        };
        let declared = if count == 40_000 && !is_long { count } else { declared };
        let mut body = words(&[declared]);
        if flags & 1 != 0 {
            put(&mut body, 8);
        }
        if flags & 4 != 0 {
            put(&mut body, 0);
        }
        let shift = self.random.below(4) as u32;
        for index in 0..if flags & 0xf00 == 0 { 0 } else { written } {
            if flags & 0x100 != 0 {
                put(&mut body, if self.is_odd() { u32::MAX - index } else { duration + index % 3 });
            }
            if flags & 0x200 != 0 {
                put(&mut body, 0xffff_ff00 | index);
            }
            if flags & 0x400 != 0 {
                put(&mut body, 0x8101_0000);
            }
            if flags & 0x800 != 0 {
                let is_negative = self.oddness > 0 && self.random.is_one_in(200);
                put(&mut body, if is_negative { 0x8000_0000 | index } else { duration * ((index + shift) % 4) });
            }
        }
        self.full(b"trun", 0, flags, &body)
    }

    fn track_fragment(&mut self, id: u32, duration: u32) -> Vec<u8> {
        let mut flags = self.random.of(&[0x20000, 0x20000, 0x20008, 0x2000b, 0x1, 0x2]);
        let mut body = words(&[id]);
        if flags & 1 != 0 {
            body.extend([0; 8]);
        }
        if flags & 2 != 0 {
            put(&mut body, 1);
        }
        if flags & 8 != 0 {
            put(&mut body, duration);
        }
        if self.is_odd() {
            flags |= 8;
        }
        let header = self.full(b"tfhd", 0, flags, &body);
        let start = match self.random.below(12) {
            0 => 0,
            1 if self.oddness > 0 => i64::MAX as u64 - self.random.below(9000) as u64,
            2 if self.oddness > 0 => u64::MAX - 3,
            _ => self.random.next() % (1 << 40),
        };
        let time = match self.random.below(3) {
            0 => self.full(b"tfdt", 0, 0, &words(&[start as u32])),
            _ => self.full(b"tfdt", 1, 0, &start.to_be_bytes()),
        };
        let mut parts = vec![header, time];
        for _ in 0..self.random.of(&[0, 1, 1, 1, 1, 1, 1, 2, 3]) {
            let run = self.run(duration);
            parts.push(run);
        }
        let body = self.shuffled(parts);
        self.file_box(b"traf", &body)
    }
}

pub fn part(seed: u64) -> Vec<u8> {
    let mut random = Random::new(seed);
    let oddness = random.of(&[0, 0, 0, 30, 60, 60, 150]);
    let mut maker = Maker { random, oddness };
    let sound = maker.random.of(&[48000, 48000, 48000, 48000, 48000, 48000, 48000, 44100]);
    let tracks: &[(u32, &[u8; 4], u32, u32)] = &[
        (1, b"vide", 15360, 512),
        (2, b"soun", sound, 1024),
        (3, b"subt", 1000, 500),
        (4, b"vide", 90000, 3000),
        (maker.random.of(&[5, 1, 0, u32::MAX]), b"soun", 48000, 960),
    ];
    let tracks = &tracks[maker.random.of(&[0, 0, 0, 0, 1])..][..maker.random.of(&[1, 2, 2, 2, 2, 3, 4])];
    let mut parts = Vec::new();
    let mut extends = Vec::new();
    for &(id, handler, timescale, duration) in tracks {
        let timescale = if maker.is_odd() { 0 } else { timescale };
        let track = maker.track(id, handler, timescale);
        parts.push(track);
        if !maker.random.is_one_in(10) {
            extends.extend(maker.full(b"trex", 0, 0, &words(&[id, 1, duration, 0, 0])));
        }
    }
    parts.push(maker.file_box(b"mvex", &extends));
    let movie = maker.shuffled(parts);
    let mut whole = if maker.random.is_one_in(3) { vec![] } else { maker.file_box(b"ftyp", b"iso6\0\0\0\0") };
    whole.extend(maker.file_box(b"moov", &movie));
    if maker.is_odd() {
        let track = maker.track(1, b"vide", 90000);
        whole.extend(maker.file_box(b"moov", &track));
    }
    let mut parts = vec![maker.full(b"mfhd", 0, 0, &words(&[1]))];
    for &(id, _, _, duration) in tracks {
        if !maker.random.is_one_in(12) {
            let fragment = maker.track_fragment(id, duration);
            parts.push(fragment);
        }
    }
    let fragment = maker.shuffled(parts);
    let fragment = maker.file_box(b"moof", &fragment);
    if maker.random.is_one_in(20) {
        whole.extend(maker.file_box(b"mdat", &[0; 100]));
    }
    whole.extend(&fragment);
    if maker.is_odd() {
        whole.extend(&fragment);
    }
    if !maker.random.is_one_in(10) {
        let count = maker.random.below(3000);
        whole.extend(maker.file_box(b"mdat", &vec![0x55; count]));
    }
    if oddness == 60 {
        for _ in 0..maker.random.below(4) {
            let index = maker.random.below(whole.len());
            whole[index] = match maker.random.below(4) {
                0 => 0,
                1 => 0xff,
                2 => whole[index] ^ 1 << maker.random.below(8),
                _ => maker.random.next() as u8,
            };
        }
    }
    if maker.is_odd() {
        whole.truncate(maker.random.below(whole.len() + 1));
    }
    whole
}

pub fn part_answer(part: &[u8]) -> String {
    let span = |span: Option<Span>| match span {
        Some(Span { start, duration }) => format!("{:x},{:x}", start.to_bits(), duration.to_bits()),
        None => "-".to_owned(),
    };
    match part_timing(part, part.len() as u64) {
        PartTiming::Known(timing) => {
            let codec = match timing.codec {
                Some(Codec::H264) => "h264",
                Some(Codec::Hevc) => "hevc",
                Some(Codec::Av1) => "av1",
                Some(Codec::Vp9) => "vp9",
                Some(Codec::Vp8) => "vp8",
                None => "-",
            };
            format!("{} {} {codec}", span(timing.audio), span(timing.video))
        }
        PartTiming::Unknown => "nil".to_owned(),
        PartTiming::NeedsBytes(count) => format!("needs {count}"),
    }
}

pub fn playlist_answer(text: &str) -> String {
    let mut segments = String::new();
    let answer = read_playlist(text, |segment| {
        segments += &format!(
            " {:x},{:x},{},{}",
            segment.start.to_bits(),
            segment.duration.to_bits(),
            segment.bytes.start,
            segment.bytes.end
        );
    });
    match answer {
        Ok(playlist) => format!(
            "{} {} {} {} {:x} {}{segments}",
            playlist.target_duration,
            playlist.media_sequence,
            playlist.init.start,
            playlist.init.end,
            playlist.total_duration.to_bits(),
            playlist.resource.bytes().map(|byte| format!("{byte:02x}")).collect::<String>(),
        ),
        Err(error) => match error {
            PlaylistError::NotM3u8 => "notM3U8".to_owned(),
            PlaylistError::MissingInitSegment => "missingInitSegment".to_owned(),
            PlaylistError::DuplicateTag(tag) => format!("duplicateTag {}", tag.name()),
            PlaylistError::MediaSequenceAfterSegment => "mediaSequenceAfterSegment".to_owned(),
            PlaylistError::MalformedTag(tag) => format!("malformedTag {}", tag.name()),
            PlaylistError::NoSegments => "noSegments".to_owned(),
            PlaylistError::MultipleResources => "multipleResources".to_owned(),
        },
    }
}

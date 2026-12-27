use open_type::{Face, Font, FormulaFont, FormulaOutlineElement, Outlines};
use path_raster::Contours;
use std::fmt::Write as _;
use std::io::{self, Write};

pub const SHAPE_PROBES: [&str; 17] = [
    "a",
    "x",
    " ",
    "\u{200D}",
    "\u{FE0F}",
    "a\u{301}",
    "a\u{FE0F}",
    "a\u{301}\u{302}\u{303}\u{304}",
    "a\u{FE0F}\u{301}\u{FE0F}\u{302}\u{FE0F}\u{303}\u{FE0F}\u{304}",
    "😀",
    "👩‍❤️‍👨",
    "👨‍❤‍👩",
    "👩‍❤️",
    "👩‍👨",
    "👍🏽",
    "🇦🇺",
    "🇺🇳",
];

pub const FORMULA_TEXT_PROBES: [&str; 6] = ["", " ", "((", " 1( ", "x+1 \u{6F22}", "\u{2211}\u{1D465}"];
pub const FORMULA_CHAR_PROBES: [&str; 6] = ["A", "(", "x\u{301}", "x\u{20E3}", "\u{2211}", "\u{6F22}"];

#[derive(Clone)]
pub struct Rng(pub u64);

impl Rng {
    pub fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    pub fn below(&mut self, bound: u64) -> u64 {
        self.next() % bound
    }

    pub fn byte(&mut self) -> u8 {
        self.next() as u8
    }
}

pub struct Digest {
    a: u64,
    b: u64,
}

impl Digest {
    pub fn new() -> Self {
        Self { a: 0xcbf2_9ce4_8422_2325, b: 0x8422_2325_cbf2_9ce4 }
    }

    pub fn add_u64(&mut self, value: u64) {
        self.a = (self.a ^ value).wrapping_mul(0x0000_0100_0000_01b3);
        self.b = self.b.rotate_left(13) ^ value.wrapping_mul(0x9e37_79b9_7f4a_7c15);
    }

    pub fn add_f32(&mut self, value: f32) {
        self.add_u64(u64::from(value.to_bits()));
    }

    pub fn add_f64(&mut self, value: f64) {
        self.add_u64(value.to_bits());
    }

    pub fn add_str(&mut self, text: &str) {
        self.add_bytes(text.as_bytes());
    }

    pub fn add_bytes(&mut self, bytes: &[u8]) {
        self.add_u64(bytes.len() as u64);
        let (chunks, rem) = bytes.as_chunks::<8>();
        for chunk in chunks {
            self.add_u64(u64::from_le_bytes(*chunk));
        }
        for &byte in rem {
            self.a = (self.a ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3);
            self.b = self.b.rotate_left(7) ^ u64::from(byte);
        }
    }

    pub fn hex(&self) -> String {
        format!("{:016x}{:016x}", self.a, self.b)
    }
}

fn escape(text: &str) -> String {
    let mut out = String::new();
    for &b in text.as_bytes() {
        if (0x21..0x7f).contains(&b) && b != b'\\' && b != b'"' {
            out.push(b as char);
        } else {
            let _ = write!(out, "\\x{b:02x}");
        }
    }
    out
}

fn push_u16(out: &mut Vec<u8>, v: u16) {
    out.extend_from_slice(&v.to_be_bytes());
}

fn push_u32(out: &mut Vec<u8>, v: u32) {
    out.extend_from_slice(&v.to_be_bytes());
}

fn words(vals: &[i32]) -> Vec<u8> {
    let mut out = Vec::with_capacity(vals.len() * 2);
    for &v in vals {
        push_u16(&mut out, v as u16);
    }
    out
}

fn longs(vals: &[u32]) -> Vec<u8> {
    let mut out = Vec::with_capacity(vals.len() * 4);
    for &v in vals {
        push_u32(&mut out, v);
    }
    out
}

fn sfnt(magic: u32, tables: &[(&[u8; 4], Vec<u8>)]) -> Vec<u8> {
    let mut out = Vec::new();
    push_u32(&mut out, magic);
    push_u16(&mut out, tables.len() as u16);
    push_u16(&mut out, 0);
    push_u16(&mut out, 0);
    push_u16(&mut out, 0);
    let mut offset = 12 + tables.len() * 16;
    for (tag, data) in tables {
        out.extend_from_slice(*tag);
        push_u32(&mut out, 0);
        push_u32(&mut out, offset as u32);
        push_u32(&mut out, data.len() as u32);
        offset += data.len();
    }
    for (_, data) in tables {
        out.extend_from_slice(data);
    }
    out
}

fn damage(rng: &mut Rng, bytes: &mut Vec<u8>) {
    if bytes.is_empty() {
        return;
    }
    match rng.below(5) {
        0 => {}
        1 => {
            let cut = rng.below(bytes.len() as u64) as usize;
            bytes.truncate(cut);
        }
        2 => {
            let flips = 1 + rng.below(6) as usize;
            for _ in 0..flips {
                let at = rng.below(bytes.len() as u64) as usize;
                bytes[at] = match rng.below(4) {
                    0 => 0,
                    1 => 0xff,
                    2 => bytes[at] ^ (1 << rng.below(8)),
                    _ => rng.byte(),
                };
            }
        }
        3 => {
            let head = bytes.len().min(256);
            let flips = 1 + rng.below(4) as usize;
            for _ in 0..flips {
                let at = rng.below(head as u64) as usize;
                bytes[at] = rng.byte();
            }
        }
        _ => {
            let flips = 1 + rng.below(3) as usize;
            for _ in 0..flips {
                let at = rng.below(bytes.len() as u64) as usize;
                bytes[at] = rng.byte();
            }
            let cut = rng.below(bytes.len() as u64) as usize;
            bytes.truncate(cut);
        }
    }
}

fn gen_face_names(rng: &mut Rng) -> Vec<u8> {
    let record_count = rng.below(10) as usize;
    let mut records = Vec::new();
    let mut storage = Vec::new();
    let encodings: [(u16, u16); 10] = [(0, 0), (0, 3), (0, 4), (1, 0), (1, 1), (2, 0), (3, 0), (3, 1), (3, 2), (3, 10)];
    for _ in 0..record_count {
        let (plat, enc) = encodings[rng.below(encodings.len() as u64) as usize];
        let id = [0u16, 1, 2, 4, 6, 7][rng.below(6) as usize];
        let start = storage.len();
        let len = match rng.below(6) {
            0 => 0,
            1 => 1,
            2 => 3,
            3 => 2 + rng.below(12) as usize,
            4 => 1000,
            _ => 4 + rng.below(16) as usize,
        };
        if len == 1000 {
            storage.extend(std::iter::repeat_n(0x61u8, 1000));
        } else {
            for _ in 0..len {
                let b = match rng.below(5) {
                    0 => 0,
                    1 => 0xd8 + rng.below(8) as u8,
                    2 => 0x41 + rng.below(26) as u8,
                    3 => 0xc0 + rng.below(64) as u8,
                    _ => rng.byte(),
                };
                storage.push(b);
            }
        }
        push_u16(&mut records, plat);
        push_u16(&mut records, enc);
        push_u16(&mut records, 0x409);
        push_u16(&mut records, id);
        push_u16(&mut records, len as u16);
        push_u16(&mut records, start as u16);
    }
    let mut name_table = words(&[0, record_count as i32, (6 + records.len()) as i32]);
    name_table.extend_from_slice(&records);
    name_table.extend_from_slice(&storage);
    let mut tables = vec![(b"name", name_table)];
    if rng.below(4) == 0 {
        let dup = words(&[0, 1, 18, 1, 0, 0, 1, 2, 0, 0x4f, 0x4b]);
        tables.push((b"name", dup));
    }
    let font = sfnt(0x0001_0000, &tables);
    let mut out = if rng.below(3) == 0 {
        let faces = match rng.below(5) {
            0 => 0usize,
            1 => 1,
            2 => 2,
            3 => 3,
            _ => 65,
        };
        let mut ttc = b"ttcf".to_vec();
        push_u32(&mut ttc, 0x0001_0000);
        push_u32(&mut ttc, faces as u32);
        let kept = faces.min(3);
        let header_end = 12 + faces.min(70) * 4;
        for i in 0..faces.min(70) {
            let mut off = header_end + (i % kept.max(1)) * font.len();
            if rng.below(8) == 0 {
                off = off.saturating_add(9999);
            }
            push_u32(&mut ttc, off as u32);
        }
        for i in 0..kept {
            let shift = (header_end + i * font.len()) as u32;
            let mut moved = font.clone();
            let count = u16::from_be_bytes([moved[4], moved[5]]) as usize;
            for r in 0..count {
                let at = 12 + r * 16 + 8;
                let cur = u32::from_be_bytes([moved[at], moved[at + 1], moved[at + 2], moved[at + 3]]);
                moved[at..at + 4].copy_from_slice(&cur.wrapping_add(shift).to_be_bytes());
            }
            ttc.extend_from_slice(&moved);
        }
        ttc
    } else {
        font
    };
    damage(rng, &mut out);
    out
}

fn make_layout(feature: &[u8; 4], used: &[i32], lookups: &[Vec<i32>]) -> Vec<u8> {
    let mut offsets = Vec::with_capacity(lookups.len());
    let mut body = Vec::new();
    for lookup in lookups {
        offsets.push((2 + lookups.len() * 2 + body.len() * 2) as i32);
        body.extend_from_slice(lookup);
    }
    let mut out = words(&[1, 0, 0, 10, (22 + used.len() * 2) as i32, 1]);
    out.extend_from_slice(feature);
    let mut tail = vec![8, 0, used.len() as i32];
    tail.extend_from_slice(used);
    tail.push(lookups.len() as i32);
    tail.extend_from_slice(&offsets);
    tail.extend_from_slice(&body);
    out.extend_from_slice(&words(&tail));
    out
}

fn gen_otfont(rng: &mut Rng) -> Vec<u8> {
    let glyphs = 8 + rng.below(12) as usize;
    let units = [0, 1, 256, 1000, 2048][rng.below(5) as usize];
    let metrics = [0, 1, 2, glyphs][rng.below(4) as usize];
    let mut head = vec![0u8; 54];
    head[18..20].copy_from_slice(&(units as u16).to_be_bytes());
    let mut hhea = vec![0u8; 36];
    hhea[34..36].copy_from_slice(&(metrics as u16).to_be_bytes());
    let maxp = words(&[0, 0x5000, glyphs as i32]);
    let mut hmtx = Vec::with_capacity(glyphs * 4);
    for _ in 0..glyphs {
        push_u16(&mut hmtx, (100 + rng.below(1200)) as u16);
        push_u16(&mut hmtx, 0);
    }
    let cmap = if rng.below(2) == 0 {
        let scalars: [u32; 16] = [
            0x0020, 0x0061, 0x0078, 0x0301, 0x0302, 0x0303, 0x0304, 0x200D, 0x2620, 0x2764, 0xFE0F, 0x1F1E6, 0x1F1FA,
            0x1F3FB, 0x1F468, 0x1F469,
        ];
        let mut groups = Vec::new();
        let take = (glyphs - 1).min(scalars.len());
        for (i, &sc) in scalars.iter().take(take).enumerate() {
            let g = if i == 0 && rng.below(5) == 0 { 0 } else { (i + 1) as u32 };
            groups.extend_from_slice(&longs(&[sc, sc, g]));
        }
        let mut t = words(&[0, 1, 3, 10]);
        t.extend_from_slice(&longs(&[12]));
        t.extend_from_slice(&words(&[12, 0]));
        t.extend_from_slice(&longs(&[(16 + groups.len()) as u32, 0, take as u32]));
        t.extend_from_slice(&groups);
        t
    } else {
        let mut ends = vec![0x0020i32, 0x0061, 0x0078, 0x0304, 0x200D, 0x2764, 0xFFFF];
        let mut starts = vec![0x0020i32, 0x0061, 0x0078, 0x0301, 0x200D, 0x2764, 0xFFFF];
        let deltas = vec![1 - 0x20, 2 - 0x61, 3 - 0x78, 4 - 0x301, 8 - 0x200D, 9 - 0x2764, 1];
        let offsets = vec![0i32; ends.len()];
        if rng.below(6) == 0 {
            starts[0] = 0;
            ends[0] = 0x20;
        }
        let seg_x2 = (ends.len() * 2) as i32 + if rng.below(10) == 0 { 1 } else { 0 };
        let mut body = Vec::new();
        body.extend_from_slice(&ends);
        body.push(0);
        body.extend_from_slice(&starts);
        body.extend_from_slice(&deltas);
        body.extend_from_slice(&offsets);
        let mut t = words(&[0, 1, 3, if rng.below(10) == 0 { 0 } else { 1 }]);
        t.extend_from_slice(&longs(&[12]));
        t.extend_from_slice(&words(&[4, (14 + body.len() * 2) as i32, 0, seg_x2, 0, 0, 0]));
        t.extend_from_slice(&words(&body));
        t
    };
    let mut gsub_lookups: Vec<Vec<i32>> = Vec::new();
    let mut used_sub: Vec<i32> = Vec::new();
    let sub_kind = rng.below(5);
    match sub_kind {
        0 => {
            gsub_lookups.push(vec![1, 0, 1, 8, 1, 6, 2, 1, 2, 2, 3]);
            used_sub.push(0);
        }
        1 => {
            gsub_lookups.push(vec![1, 0, 1, 8, 2, 8, 2, 5, 6, 1, 2, 2, 3]);
            used_sub.push(0);
        }
        2 => {
            let lig = vec![1, 8, 1, 12, 1, 2, 4, 1, 1, 4, 7, 2, 4];
            if rng.below(2) == 0 {
                let mut ext = vec![7, 0, 1, 8, 1, 4, 0, 8];
                ext.extend_from_slice(&lig);
                gsub_lookups.push(ext);
            } else {
                let mut l = vec![4, 0, 1, 8];
                l.extend_from_slice(&lig);
                gsub_lookups.push(l);
            }
            used_sub.push(0);
        }
        3 => {
            gsub_lookups.push(vec![1, 0, 1, 8, 2, 6, 1, 7, 1, 1, 5]);
            gsub_lookups.push(vec![6, 0, 1, 8, 3, 1, 18, 1, 24, 1, 30, 1, 0, 0, 1, 1, 4, 1, 1, 5, 1, 1, 6]);
            used_sub.push(1);
        }
        _ => {
            gsub_lookups.push(vec![4, 0, 1, 8, 1, 10, 1, 16, 2, 1, 14, 15, 0, 1, 2, 4, 7, 2, 15, 6, 2, 8, 14]);
            used_sub.push(0);
        }
    }
    let gsub = make_layout(b"ccmp", &used_sub, &gsub_lookups);
    let mut gpos_lookups: Vec<Vec<i32>> = Vec::new();
    let mut used_pos: Vec<i32> = Vec::new();
    let fields = [0, 4, 5, 7, 0x104][rng.below(5) as usize];
    if rng.below(2) == 0 {
        gpos_lookups.push(vec![1, 0, 1, 8, 1, 10, fields, 10, -200, 1, 2, 2, 3]);
        used_pos.push(0);
    } else {
        gpos_lookups.push(vec![1, 0, 1, 8, 2, 12, fields, 2, -150, 80, 1, 2, 2, 3]);
        used_pos.push(0);
    }
    let gpos = make_layout(b"dist", &used_pos, &gpos_lookups);
    let mut out = sfnt(
        0x0001_0000,
        &[
            (b"GPOS", gpos),
            (b"GSUB", gsub),
            (b"cmap", cmap),
            (b"head", head),
            (b"hhea", hhea),
            (b"hmtx", hmtx),
            (b"maxp", maxp),
        ],
    );
    damage(rng, &mut out);
    out
}

fn gen_simple_glyph(rng: &mut Rng) -> Vec<u8> {
    let contours = 1 + rng.below(3) as usize;
    let mut ends = Vec::with_capacity(contours);
    let mut total = 0usize;
    for _ in 0..contours {
        total += 2 + rng.below(5) as usize;
        ends.push((total - 1) as i32);
    }
    let mut out = words(&[contours as i32, 0, 0, 0, 0]);
    out.extend_from_slice(&words(&ends));
    out.extend_from_slice(&words(&[0]));
    let mut flags = Vec::with_capacity(total);
    for _ in 0..total {
        let f = (rng.below(64) as u8) & !8;
        flags.push(f);
        out.push(f);
    }
    for axis in 0..2 {
        for &f in &flags {
            if f & (2 << axis) != 0 {
                out.push(rng.byte());
            } else if f & (16 << axis) == 0 {
                push_u16(&mut out, (rng.below(1000) as i32 - 500) as u16);
            }
        }
    }
    out
}

fn gen_composite_glyph(rng: &mut Rng, glyph_count: usize) -> Vec<u8> {
    let parts = 1 + rng.below(3) as usize;
    let mut out = words(&[-1, 0, 0, 0, 0]);
    for p in 0..parts {
        let scale_flag = [0, 8, 0x40, 0x80][rng.below(4) as usize];
        let flags = scale_flag | (if rng.below(2) == 0 { 3 } else { 2 }) | (if p + 1 < parts { 0x20 } else { 0 });
        let g = rng.below((glyph_count + 2) as u64) as i32;
        out.extend_from_slice(&words(&[flags, g]));
        if flags & 1 != 0 {
            out.extend_from_slice(&words(&[rng.below(200) as i32 - 100, rng.below(200) as i32 - 100]));
        } else {
            out.push(rng.byte());
            out.push(rng.byte());
        }
        let n = match scale_flag {
            8 => 1,
            0x40 => 2,
            0x80 => 4,
            _ => 0,
        };
        for _ in 0..n {
            out.extend_from_slice(&words(&[rng.below(0x8000) as i32 - 0x4000]));
        }
    }
    out
}

fn gen_outlines(rng: &mut Rng) -> Vec<u8> {
    let is_long = rng.below(2) == 0;
    let glyph_count = 4 + rng.below(5) as usize;
    let mut glyf = Vec::new();
    let mut places = vec![0u32];
    for i in 0..glyph_count {
        let g = match i {
            0 => Vec::new(),
            _ if rng.below(3) == 0 => gen_composite_glyph(rng, glyph_count),
            _ => gen_simple_glyph(rng),
        };
        glyf.extend_from_slice(&g);
        if glyf.len() % 2 != 0 {
            glyf.push(0);
        }
        places.push(glyf.len() as u32);
    }
    let loca =
        if is_long { longs(&places) } else { words(&places.iter().map(|&p| (p / 2) as i32).collect::<Vec<_>>()) };
    let os2_ver = rng.below(4) as i32;
    let xh = [0, 500, -100, 700][rng.below(4) as usize];
    let mut os2 = vec![os2_ver];
    os2.extend(std::iter::repeat_n(0, 42));
    os2.push(xh);
    os2.push(700);
    let cmap = if is_long {
        let mut t = words(&[0, 1, 3, 10]);
        t.extend_from_slice(&longs(&[12]));
        t.extend_from_slice(&words(&[12, 0]));
        t.extend_from_slice(&longs(&[28, 0, 2, 0x61, 0x62, 1, 0x78, 0x78, 3]));
        t
    } else {
        let mut t = words(&[0, 1, 3, 1]);
        t.extend_from_slice(&longs(&[12]));
        t.extend_from_slice(&words(&[
            4,
            38,
            0,
            6,
            0,
            0,
            0,
            0x63,
            0x78,
            0xFFFF,
            0,
            0x61,
            0x78,
            0xFFFF,
            1 - 0x61,
            3 - 0x78,
            1,
            0,
            0,
            0,
        ]));
        t
    };
    let head = {
        let mut v = vec![0i32; 9];
        v.push(1000);
        v.extend(std::iter::repeat_n(0, 15));
        v.push(i32::from(is_long));
        v.push(0);
        words(&v)
    };
    let hhea = {
        let mut v = vec![1, 0, 800, -200];
        v.extend(std::iter::repeat_n(0, 13));
        v.push(2);
        words(&v)
    };
    let hmtx = words(&[600, 0, 250, 0, 0, 0]);
    let kern = words(&[0, 1, 0, 26, 1, 2, 0, 0, 0, 1, 2, -80, 1, 3, 40]);
    let maxp = words(&[1, 0, glyph_count as i32]);
    let mut out = sfnt(
        0x0001_0000,
        &[
            (b"OS/2", words(&os2)),
            (b"cmap", cmap),
            (b"glyf", glyf),
            (b"head", head),
            (b"hhea", hhea),
            (b"hmtx", hmtx),
            (b"kern", kern),
            (b"loca", loca),
            (b"maxp", maxp),
        ],
    );
    damage(rng, &mut out);
    out
}

fn cff_index_bytes(items: &[Vec<u8>]) -> Vec<u8> {
    if items.is_empty() {
        return vec![0, 0];
    }
    let mut out = words(&[items.len() as i32]);
    out.push(2);
    let mut end = 1usize;
    push_u16(&mut out, end as u16);
    for item in items {
        end += item.len();
        push_u16(&mut out, end as u16);
    }
    for item in items {
        out.extend_from_slice(item);
    }
    out
}

fn cff_off(v: i32) -> Vec<u8> {
    let mut out = vec![29];
    out.extend_from_slice(&v.to_be_bytes());
    out
}

fn gen_charstring(rng: &mut Rng, sub_count: usize) -> Vec<u8> {
    let mut out = Vec::new();
    let ops = 1 + rng.below(5) as usize;
    for _ in 0..ops {
        let kind = rng.below(10);
        match kind {
            0 => {
                out.push((139 + rng.below(40) as i32 - 20) as u8);
                out.push((139 + rng.below(40) as i32 - 20) as u8);
                out.push(21);
            }
            1 => {
                out.push((139 + rng.below(40) as i32 - 20) as u8);
                out.push(if rng.below(2) == 0 { 4 } else { 22 });
            }
            2 => {
                let n = 2 * (1 + rng.below(3) as usize);
                for _ in 0..n {
                    out.push((32 + rng.below(215)) as u8);
                }
                out.push(5);
            }
            3 => {
                let n = 1 + rng.below(4) as usize;
                for _ in 0..n {
                    out.push((32 + rng.below(215)) as u8);
                }
                out.push(if rng.below(2) == 0 { 6 } else { 7 });
            }
            4 => {
                for _ in 0..6 {
                    out.push((32 + rng.below(215)) as u8);
                }
                out.push(8);
            }
            5 => {
                let n = 4 + if rng.below(2) == 0 { 0 } else { 1 };
                for _ in 0..n {
                    out.push((32 + rng.below(215)) as u8);
                }
                out.push(if rng.below(2) == 0 { 30 } else { 31 });
            }
            6 => {
                out.push(28);
                push_u16(&mut out, (rng.below(2000) as i32 - 1000) as u16);
                out.push(247 + rng.below(8) as u8);
                out.push(rng.byte());
                out.push(5);
            }
            7 if sub_count > 0 => {
                let sub = rng.below(sub_count as u64) as i32;
                out.push((32 + sub) as u8);
                out.push(10);
            }
            8 => {
                out.push(139);
                out.push(139);
                out.push(8);
            }
            _ => {
                out.push(139);
                out.push(139);
                out.push(21);
            }
        }
    }
    out.push(if rng.below(10) == 0 { 11 } else { 14 });
    out
}

fn gen_formula(rng: &mut Rng) -> Vec<u8> {
    let glyphs = 1 + rng.below(4) as usize;
    let sub_count = rng.below(3) as usize;
    let subs: Vec<Vec<u8>> = (0..sub_count)
        .map(|_| {
            let mut s = gen_charstring(rng, 0);
            if let Some(last) = s.last_mut() {
                *last = 11;
            }
            s
        })
        .collect();
    let programs: Vec<Vec<u8>> = (0..glyphs).map(|_| gen_charstring(rng, sub_count)).collect();
    let programs_idx = cff_index_bytes(&programs);
    let body = 38usize;
    let mut charset = vec![2u8];
    if glyphs > 1 {
        let first_sid = if rng.below(4) == 0 { 391u16 } else { (1 + rng.below(380)) as u16 };
        push_u16(&mut charset, first_sid);
        push_u16(&mut charset, (glyphs - 2) as u16);
    }
    let area = [2i32, (body + charset.len() + programs_idx.len()) as i32];
    let mut top = Vec::new();
    top.extend_from_slice(&cff_off(body as i32));
    top.push(15);
    top.extend_from_slice(&cff_off((body + charset.len()) as i32));
    top.push(17);
    top.extend_from_slice(&cff_off(area[0]));
    top.extend_from_slice(&cff_off(area[1]));
    top.push(18);
    let strings = vec![b"custom0".to_vec(), b"custom1".to_vec(), b"custom2".to_vec()];
    let mut cff = vec![1, 0, 4, 4];
    cff.extend_from_slice(&cff_index_bytes(&[]));
    cff.extend_from_slice(&cff_index_bytes(&[top]));
    let s_idx = cff_index_bytes(&strings);
    let extra = s_idx.len() - 2;
    let real_body = body + extra;
    let mut top2 = Vec::new();
    top2.extend_from_slice(&cff_off(real_body as i32));
    top2.push(15);
    top2.extend_from_slice(&cff_off((real_body + charset.len()) as i32));
    top2.push(17);
    top2.extend_from_slice(&cff_off(2));
    top2.extend_from_slice(&cff_off((real_body + charset.len() + programs_idx.len()) as i32));
    top2.push(18);
    cff = vec![1, 0, 4, 4];
    cff.extend_from_slice(&cff_index_bytes(&[]));
    cff.extend_from_slice(&cff_index_bytes(&[top2]));
    cff.extend_from_slice(&s_idx);
    cff.extend_from_slice(&charset);
    cff.extend_from_slice(&programs_idx);
    cff.extend_from_slice(&[141, 19]);
    cff.extend_from_slice(&cff_index_bytes(&subs));
    let mut head = vec![0u8; 20];
    head[18..20].copy_from_slice(&1000u16.to_be_bytes());
    let mut hhea = vec![0u8; 36];
    hhea[34..36].copy_from_slice(&1u16.to_be_bytes());
    let hmtx = words(&[500, 0]);
    let maxp = words(&[0, 0, glyphs as i32]);
    let mut groups = Vec::new();
    groups.extend_from_slice(&longs(&[0x41, 0x41, 0]));
    if glyphs > 1 {
        groups.extend_from_slice(&longs(&[0x78, 0x78, 1]));
    }
    let group_count = groups.len() / 12;
    let mut cmap = words(&[0, 1, 3, 10]);
    cmap.extend_from_slice(&longs(&[12]));
    cmap.extend_from_slice(&words(&[12, 0]));
    cmap.extend_from_slice(&longs(&[(16 + groups.len()) as u32, 0, group_count as u32]));
    cmap.extend_from_slice(&groups);
    let mut out = sfnt(
        0x4f54_544f,
        &[(b"head", head), (b"hhea", hhea), (b"hmtx", hmtx), (b"maxp", maxp), (b"cmap", cmap), (b"CFF ", cff)],
    );
    damage(rng, &mut out);
    out
}

pub fn generate_crafted(seed: u64, repo_fonts: &[Vec<u8>]) -> Vec<u8> {
    let mut rng = Rng(seed.wrapping_add(0x9000));
    if seed < 2_000 {
        let mut bytes = repo_fonts[(seed as usize) % repo_fonts.len()].clone();
        damage(&mut rng, &mut bytes);
        bytes
    } else if seed < 52_000 {
        gen_face_names(&mut rng)
    } else if seed < 102_000 {
        gen_otfont(&mut rng)
    } else if seed < 152_000 {
        gen_outlines(&mut rng)
    } else {
        gen_formula(&mut rng)
    }
}

pub fn check_font(label: &str, bytes: &[u8], exhaustive: bool, detail: bool, out: &mut impl Write) -> io::Result<()> {
    let faces = Face::faces(bytes);
    let mut digest = Digest::new();
    digest.add_u64(faces.len() as u64);
    if detail {
        writeln!(out, "faces {}", faces.len())?;
    }
    let mut scratch = Contours::new();
    let mut glyph_out = open_type::GlyphOutline::new();
    for (fi, face) in faces.iter().enumerate() {
        let names = face.names();
        digest.add_u64(names.family.len() as u64);
        for s in &names.family {
            digest.add_str(s);
        }
        digest.add_u64(names.style.len() as u64);
        for s in &names.style {
            digest.add_str(s);
        }
        digest.add_u64(names.post_script.len() as u64);
        for s in &names.post_script {
            digest.add_str(s);
        }
        if detail {
            writeln!(
                out,
                "face[{fi}].names fam=[{}] sty=[{}] ps=[{}]",
                names.family.iter().map(|s| escape(s)).collect::<Vec<_>>().join(","),
                names.style.iter().map(|s| escape(s)).collect::<Vec<_>>().join(","),
                names.post_script.iter().map(|s| escape(s)).collect::<Vec<_>>().join(",")
            )?;
        }
        let cov = Font::coverage(face);
        digest.add_u64(cov.len() as u64);
        for (sc, g) in cov.iter() {
            digest.add_u64((u64::from(sc) << 16) | u64::from(g));
        }
        if detail {
            writeln!(out, "face[{fi}].cov_len {}", cov.len())?;
            for (sc, g) in cov.iter() {
                writeln!(out, "face[{fi}].cov[{sc:x}] {g}")?;
            }
        }
        if let Some(font) = Font::new(face) {
            digest.add_u64(1);
            let gnames = font.glyph_names();
            digest.add_u64(gnames.len() as u64);
            for (idx, name) in gnames.non_empty() {
                digest.add_u64(idx as u64);
                digest.add_str(name);
            }
            if detail {
                writeln!(out, "face[{fi}].otfont.names_len {}", gnames.len())?;
                for (idx, name) in gnames.non_empty() {
                    writeln!(out, "face[{fi}].otfont.name[{idx}] {}", escape(name))?;
                }
            }
            let adv_limit = if exhaustive { gnames.len().min(65536) } else { gnames.len().min(64) };
            for g in 0..adv_limit {
                let adv = font.advance(g as u16);
                digest.add_f64(adv);
                if detail {
                    writeln!(out, "face[{fi}].otfont.adv[{g}] {:016x}", adv.to_bits())?;
                }
            }
            let mut single_buf = [0u8; 4];
            let shape_limit = if exhaustive { usize::MAX } else { 64 };
            for (sc, _) in cov.iter().take(shape_limit) {
                if let Some(ch) = char::from_u32(sc) {
                    let s = ch.encode_utf8(&mut single_buf);
                    if let Some(sh) = font.shape(s) {
                        digest.add_u64(1);
                        digest.add_u64(sh.glyphs.len() as u64);
                        for &g in &sh.glyphs {
                            digest.add_u64(u64::from(g));
                        }
                        digest.add_f64(sh.width);
                        if detail {
                            writeln!(
                                out,
                                "face[{fi}].otfont.shape_sc[{sc:x}] {:?} {:016x}",
                                sh.glyphs,
                                sh.width.to_bits()
                            )?;
                        }
                    } else {
                        digest.add_u64(0);
                        if detail {
                            writeln!(out, "face[{fi}].otfont.shape_sc[{sc:x}] nil")?;
                        }
                    }
                }
            }
            for (pi, probe) in SHAPE_PROBES.iter().enumerate() {
                if let Some(sh) = font.shape(probe) {
                    digest.add_u64(1);
                    digest.add_u64(sh.glyphs.len() as u64);
                    for &g in &sh.glyphs {
                        digest.add_u64(u64::from(g));
                    }
                    digest.add_f64(sh.width);
                    if detail {
                        writeln!(
                            out,
                            "face[{fi}].otfont.shape_probe[{pi}] {:?} {:016x}",
                            sh.glyphs,
                            sh.width.to_bits()
                        )?;
                    }
                } else {
                    digest.add_u64(0);
                    if detail {
                        writeln!(out, "face[{fi}].otfont.shape_probe[{pi}] nil")?;
                    }
                }
            }
        } else {
            digest.add_u64(0);
            if detail {
                writeln!(out, "face[{fi}].otfont nil")?;
            }
        }
        if let Some(outlines) = Outlines::new(face) {
            digest.add_u64(1);
            digest.add_f32(outlines.ascent());
            digest.add_f32(outlines.descent());
            digest.add_f32(outlines.x_height());
            if detail {
                writeln!(
                    out,
                    "face[{fi}].outlines asc={:08x} desc={:08x} xh={:08x}",
                    outlines.ascent().to_bits(),
                    outlines.descent().to_bits(),
                    outlines.x_height().to_bits()
                )?;
            }
            if exhaustive {
                for code in 0..=0x10_FFFFu32 {
                    if let Some(ch) = char::from_u32(code) {
                        let g = outlines.glyph(ch).map_or(u64::MAX, |v| v as u64);
                        digest.add_u64(g);
                        if detail && g != u64::MAX {
                            writeln!(out, "face[{fi}].outlines.char[{code:x}] {g}")?;
                        }
                    }
                }
            } else {
                for code in (0u32..128).chain(0x301..0x305).chain([0xFFFF, 0x1F600, 0x1F601, 0x1F602]) {
                    if let Some(ch) = char::from_u32(code) {
                        let g = outlines.glyph(ch).map_or(u64::MAX, |v| v as u64);
                        digest.add_u64(g);
                        if detail && g != u64::MAX {
                            writeln!(out, "face[{fi}].outlines.char[{code:x}] {g}")?;
                        }
                    }
                }
            }
            let glyph_total = outlines.glyph_count();
            let g_limit = if exhaustive { glyph_total } else { glyph_total.min(32) };
            for g in 0..g_limit {
                let adv = outlines.advance(g);
                digest.add_f32(adv);
                outlines.outline_into(g, &mut scratch, &mut glyph_out);
                digest.add_u64(glyph_out.len() as u64);
                for contour in glyph_out.iter() {
                    digest.add_u64(contour.len() as u64);
                    for p in contour {
                        digest.add_f32(p[0]);
                        digest.add_f32(p[1]);
                    }
                }
                if detail {
                    writeln!(
                        out,
                        "face[{fi}].outlines.glyph[{g}] adv={:08x} contours={}",
                        adv.to_bits(),
                        glyph_out.len()
                    )?;
                    for (ci, contour) in glyph_out.iter().enumerate() {
                        for (pi, p) in contour.iter().enumerate() {
                            writeln!(
                                out,
                                "face[{fi}].outlines.glyph[{g}].c[{ci}].p[{pi}] {:08x} {:08x}",
                                p[0].to_bits(),
                                p[1].to_bits()
                            )?;
                        }
                    }
                }
            }
            let k_limit = if exhaustive { glyph_total.min(128) } else { glyph_total.min(8) };
            for a in 0..k_limit {
                for b in 0..k_limit {
                    let k = outlines.kerning(a, b);
                    digest.add_f32(k);
                    if detail && k != 0.0 {
                        writeln!(out, "face[{fi}].outlines.kern[{a},{b}] {:08x}", k.to_bits())?;
                    }
                }
            }
        } else {
            digest.add_u64(0);
            if detail {
                writeln!(out, "face[{fi}].outlines nil")?;
            }
        }
    }
    if let Some(ff) = FormulaFont::new(bytes) {
        digest.add_u64(1);
        digest.add_u64(ff.units_per_em() as u64);
        digest.add_u64(ff.glyph_count() as u64);
        if detail {
            writeln!(out, "formula units={} glyphs={}", ff.units_per_em(), ff.glyph_count())?;
        }
        let g_limit = if exhaustive { ff.glyph_count() } else { ff.glyph_count().min(64) };
        for g in 0..g_limit {
            let gid = g as u16;
            let name = ff.name(gid);
            let rev = ff.glyph_named(name);
            let adv = ff.advance(gid).map_or(u64::MAX, |v| v as u64);
            let m10 = ff.metrics_of_glyph(gid, 10.0);
            let m1000 = ff.metrics_of_glyph(gid, 1000.0);
            let mut steps = 0usize;
            let outline = ff.outline(gid, &mut steps);
            digest.add_str(name);
            digest.add_u64(u64::from(rev));
            digest.add_u64(adv);
            for m in [m10, m1000] {
                digest.add_f64(m.advance);
                digest.add_f64(m.bounds.x);
                digest.add_f64(m.bounds.y);
                digest.add_f64(m.bounds.width);
                digest.add_f64(m.bounds.height);
            }
            if let Some(elems) = &outline {
                digest.add_u64(1);
                digest.add_u64(steps as u64);
                digest.add_u64(elems.len() as u64);
                for &e in elems {
                    match e {
                        FormulaOutlineElement::Move(p) => {
                            digest.add_u64(1);
                            digest.add_f64(p[0]);
                            digest.add_f64(p[1]);
                        }
                        FormulaOutlineElement::Line(p) => {
                            digest.add_u64(2);
                            digest.add_f64(p[0]);
                            digest.add_f64(p[1]);
                        }
                        FormulaOutlineElement::Curve(a, b, c) => {
                            digest.add_u64(3);
                            digest.add_f64(a[0]);
                            digest.add_f64(a[1]);
                            digest.add_f64(b[0]);
                            digest.add_f64(b[1]);
                            digest.add_f64(c[0]);
                            digest.add_f64(c[1]);
                        }
                    }
                }
            } else {
                digest.add_u64(0);
            }
            if detail {
                writeln!(
                    out,
                    "formula.g[{g}] name={} rev={rev} adv={adv} m10={:016x},{:016x},{:016x},{:016x},{:016x} m1000={:016x},{:016x},{:016x},{:016x},{:016x} steps={steps} elems={}",
                    escape(name),
                    m10.advance.to_bits(),
                    m10.bounds.x.to_bits(),
                    m10.bounds.y.to_bits(),
                    m10.bounds.width.to_bits(),
                    m10.bounds.height.to_bits(),
                    m1000.advance.to_bits(),
                    m1000.bounds.x.to_bits(),
                    m1000.bounds.y.to_bits(),
                    m1000.bounds.width.to_bits(),
                    m1000.bounds.height.to_bits(),
                    outline.as_ref().map_or(-1isize, |v| v.len() as isize)
                )?;
                if let Some(elems) = &outline {
                    for (ei, &e) in elems.iter().enumerate() {
                        match e {
                            FormulaOutlineElement::Move(p) => {
                                writeln!(
                                    out,
                                    "formula.g[{g}].e[{ei}] M {:016x} {:016x}",
                                    p[0].to_bits(),
                                    p[1].to_bits()
                                )?;
                            }
                            FormulaOutlineElement::Line(p) => {
                                writeln!(
                                    out,
                                    "formula.g[{g}].e[{ei}] L {:016x} {:016x}",
                                    p[0].to_bits(),
                                    p[1].to_bits()
                                )?;
                            }
                            FormulaOutlineElement::Curve(a, b, c) => {
                                writeln!(
                                    out,
                                    "formula.g[{g}].e[{ei}] C {:016x} {:016x} {:016x} {:016x} {:016x} {:016x}",
                                    a[0].to_bits(),
                                    a[1].to_bits(),
                                    b[0].to_bits(),
                                    b[1].to_bits(),
                                    c[0].to_bits(),
                                    c[1].to_bits()
                                )?;
                            }
                        }
                    }
                }
            }
        }
        if exhaustive {
            for code in 0..=0x10_FFFFu32 {
                if let Some(ch) = char::from_u32(code) {
                    let gi = ff.glyph_index(ch);
                    digest.add_u64(u64::from(gi));
                    if detail && gi != 0 {
                        writeln!(out, "formula.char[{code:x}] {gi}")?;
                    }
                }
            }
        } else {
            for code in (0u32..128).chain([0x2211, 0x6F22, 0x1D465, 0x1F600]) {
                if let Some(ch) = char::from_u32(code) {
                    let gi = ff.glyph_index(ch);
                    digest.add_u64(u64::from(gi));
                    if detail && gi != 0 {
                        writeln!(out, "formula.char[{code:x}] {gi}")?;
                    }
                }
            }
        }
        for (ci, probe) in FORMULA_CHAR_PROBES.iter().enumerate() {
            let g = ff.glyph(probe);
            digest.add_u64(u64::from(g));
            if detail {
                writeln!(out, "formula.cprobe[{ci}] {g}")?;
            }
        }
        for (ti, text) in FORMULA_TEXT_PROBES.iter().enumerate() {
            let m = ff.metrics_of_text(text, 20.0);
            digest.add_f64(m.advance);
            digest.add_f64(m.bounds.x);
            digest.add_f64(m.bounds.y);
            digest.add_f64(m.bounds.width);
            digest.add_f64(m.bounds.height);
            if detail {
                writeln!(
                    out,
                    "formula.tprobe[{ti}] {:016x},{:016x},{:016x},{:016x},{:016x}",
                    m.advance.to_bits(),
                    m.bounds.x.to_bits(),
                    m.bounds.y.to_bits(),
                    m.bounds.width.to_bits(),
                    m.bounds.height.to_bits()
                )?;
            }
        }
    } else {
        digest.add_u64(0);
        if detail {
            writeln!(out, "formula nil")?;
        }
    }
    if !detail {
        writeln!(out, "{label} {}", digest.hex())?;
    }
    Ok(())
}

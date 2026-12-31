#[derive(Clone)]
pub struct TestFont {
    pub characters: String,
    pub name: &'static str,
    pub style: &'static str,
    pub advance: u16,
    pub descent: i16,
    pub embedding: u16,
    pub angle: i32,
    pub is_composite: bool,
}

fn words(values: &[usize]) -> Vec<u8> {
    values.iter().flat_map(|&value| (value as u16).to_be_bytes()).collect()
}

fn long(value: usize) -> [u8; 4] {
    (value as u32).to_be_bytes()
}

impl TestFont {
    pub fn new(characters: &str) -> Self {
        Self {
            characters: characters.to_owned(),
            name: "Test",
            style: "",
            advance: 500,
            descent: -200,
            embedding: 0,
            angle: 0,
            is_composite: false,
        }
    }

    pub fn bytes(&self) -> Vec<u8> {
        let count = self.characters.chars().count() + 1;
        let minus = |value: usize| 0x1_0000 - value;
        let square =
            [words(&[1, 0, 0, 400, 700, 3, 0]), vec![1; 4], words(&[0, 400, 0, minus(400), 0, 0, 700, 0])].concat();
        let (mut glyphs, mut places) = (Vec::new(), vec![0]);
        for glyph in 0..count {
            if glyph == count - 1 && self.is_composite {
                glyphs.extend(words(&[minus(1), 0, 0, 400, 700, 0x23, 1, 0, 0, 0x3, 2, 0, 0]));
            } else {
                glyphs.extend_from_slice(&square);
            }
            places.push(glyphs.len() / 2);
        }
        let mut head = vec![0; 54];
        head[18..20].copy_from_slice(&words(&[1000]));
        head[36..44].copy_from_slice(&words(&[0, minus(200), 500, 800]));
        let hhea = [&long(0x1_0000)[..], &words(&[800, self.descent as usize, 0]), &[0; 24], &words(&[count])].concat();
        let mut metrics = vec![0; 96];
        metrics[..2].copy_from_slice(&words(&[4]));
        metrics[8..10].copy_from_slice(&self.embedding.to_be_bytes());
        let mut sorted: Vec<(usize, usize)> =
            self.characters.chars().enumerate().map(|(index, scalar)| (scalar as usize, index + 1)).collect();
        sorted.sort_unstable();
        let groups: Vec<u8> =
            sorted.iter().flat_map(|&(scalar, glyph)| [scalar, scalar, glyph].map(long)).flatten().collect();
        let map = [
            &words(&[0, 1, 3, 10])[..],
            &long(12),
            &words(&[12, 0]),
            &long(16 + groups.len()),
            &long(0),
            &long(sorted.len()),
            &groups,
        ]
        .concat();
        let [family, style] =
            [self.name, self.style].map(|name| name.encode_utf16().flat_map(u16::to_be_bytes).collect::<Vec<u8>>());
        let mut records = vec![[3, 1, 0x409, 1, family.len(), 0], [3, 1, 0x409, 6, family.len(), 0]];
        if !style.is_empty() {
            records.push([3, 1, 0x409, 2, style.len(), family.len()]);
        }
        let start = words(&[0, records.len(), 6 + records.len() * 12]);
        let names = [start, words(records.as_flattened()), family, style].concat();
        let widths = (0..count).flat_map(|glyph| words(&[usize::from(self.advance) + glyph % 5 * 37, 0])).collect();
        let mut tables = vec![
            (b"OS/2", metrics),
            (b"cmap", map),
            (b"glyf", glyphs),
            (b"head", head),
            (b"hhea", hhea),
            (b"hmtx", widths),
            (b"loca", words(&places)),
            (b"maxp", [&long(0x5000)[..], &words(&[count])].concat()),
            (b"name", names),
        ];
        if self.angle != 0 {
            let lines = words(&[minus(75), 50]);
            tables.push((b"post", [&long(0x3_0000)[..], &self.angle.to_be_bytes(), &lines, &[0; 20]].concat()));
        }
        let (mut header, mut body) = ([&long(0x1_0000)[..], &words(&[tables.len(), 0, 0, 0])].concat(), Vec::new());
        for (tag, table) in &tables {
            header.extend_from_slice(*tag);
            header.extend([0, 12 + tables.len() * 16 + body.len(), table.len()].into_iter().flat_map(long));
            body.extend_from_slice(table);
        }
        [header, body].concat()
    }
}

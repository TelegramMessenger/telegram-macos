pub type Table<'a> = &'a dyn Fn(&[i64]) -> [i64; 3];

pub fn number(value: i64, size: usize) -> Vec<u8> {
    value.to_be_bytes()[8 - size..].to_vec()
}

pub fn fixed(value: f64) -> Vec<u8> {
    number((value * 65536.0).round() as i64, 4)
}

pub fn identity_curve() -> Vec<u8> {
    b"curv\0\0\0\0\0\0\0\0".to_vec()
}

pub fn identity_curves(count: usize) -> Vec<Vec<u8>> {
    vec![identity_curve(); count]
}

pub fn gamma_curve(gamma: f64) -> Vec<u8> {
    [&b"curv\0\0\0\0\0\0\0\x01"[..], &number((gamma * 256.0).round() as i64, 2), &[0, 0]].concat()
}

pub fn table_curve(points: &[i64]) -> Vec<u8> {
    let mut data = [b"curv\0\0\0\0".to_vec(), number(points.len() as i64, 4)].concat();
    data.extend(points.iter().flat_map(|point| number(*point, 2)));
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

pub fn parametric_curve(form: i64, parameters: &[f64]) -> Vec<u8> {
    let mut data = [b"para\0\0\0\0".to_vec(), number(form, 2), vec![0, 0]].concat();
    data.extend(parameters.iter().flat_map(|value| fixed(*value)));
    data
}

pub fn profile(version: u8, space: &str, connection: &str, intent: u8, tags: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let start = 132 + tags.len() * 12;
    let mut body = Vec::new();
    let mut directory = number(tags.len() as i64, 4);
    for (name, content) in tags {
        directory.extend(name.bytes());
        directory.extend(number((start + body.len()) as i64, 4));
        directory.extend(number(content.len() as i64, 4));
        body.extend(content);
        body.resize(body.len().next_multiple_of(4), 0);
    }
    let mut file = vec![0; 128];
    file[..4].copy_from_slice(&number((start + body.len()) as i64, 4));
    file[8] = version;
    file[12..24].copy_from_slice(["mntr", space, connection].concat().as_bytes());
    file[36..40].copy_from_slice(b"acsp");
    file[67] = intent;
    file[68..80].copy_from_slice(&[0, 0, 0xf6, 0xd6, 0, 1, 0, 0, 0, 0, 0xd3, 0x2d]);
    file.extend(directory);
    file.extend(body);
    file
}

pub struct Mab<'a> {
    pub channels: u8,
    pub precision: u8,
    pub sides: &'a [u8],
    pub a_curves: Vec<Vec<u8>>,
    pub table: Option<Table<'a>>,
    pub m_curves: Vec<Vec<u8>>,
    pub matrix: Option<[f64; 12]>,
    pub b_curves: Vec<Vec<u8>>,
}

impl Mab<'_> {
    pub fn of_curves(channels: u8, b_curves: Vec<Vec<u8>>) -> Self {
        Self {
            channels,
            precision: 2,
            sides: &[],
            a_curves: Vec::new(),
            table: None,
            m_curves: Vec::new(),
            matrix: None,
            b_curves,
        }
    }

    pub fn bytes(&self) -> Vec<u8> {
        let mut body = self.b_curves.concat();
        let mut offsets = [32, 0, 0, 0, 0];
        if let Some(matrix) = self.matrix {
            offsets[1] = 32 + body.len();
            body.extend(matrix.into_iter().flat_map(fixed));
            offsets[2] = 32 + body.len();
            body.extend(self.m_curves.concat());
        }
        if let Some(table) = self.table {
            offsets[3] = 32 + body.len();
            let mut sides = self.sides.to_vec();
            sides.resize(16, 0);
            body.extend(sides);
            body.extend([self.precision, 0, 0, 0]);
            for value in grid(self.sides).iter().flat_map(|place| table(place)) {
                let value = if self.precision == 1 { (value + 128) / 257 } else { value };
                body.extend(number(value, self.precision.into()));
            }
            body.resize(body.len().next_multiple_of(4), 0);
            offsets[4] = 32 + body.len();
            body.extend(self.a_curves.concat());
        }
        let mut tag = b"mAB \0\0\0\0".to_vec();
        tag.extend([self.channels, 3, 0, 0]);
        tag.extend(offsets.into_iter().flat_map(|offset| number(offset as i64, 4)));
        tag.extend(body);
        tag
    }
}

pub fn grid(sides: &[u8]) -> Vec<Vec<i64>> {
    sides.iter().fold(vec![Vec::new()], |places, side| {
        places.iter().flat_map(|place| (0..i64::from(*side)).map(|index| [&place[..], &[index]].concat())).collect()
    })
}

pub fn table_header(bytes: usize, channels: u8, side: u8) -> Vec<u8> {
    let mut table = [if bytes == 1 { &b"mft1"[..] } else { b"mft2" }, &[0, 0, 0, 0, channels, 3, side, 0]].concat();
    table.extend((0..9).flat_map(|index| number(if index % 4 == 0 { 65536 } else { 0 }, 4)));
    if bytes == 2 {
        table.extend([1, 0, 1, 0]);
    }
    table
}

pub fn tiff(
    width: usize,
    bits: u32,
    samples: usize,
    photometric: u32,
    alpha: u32,
    profile: &[u8],
    strip: &[u8],
) -> Vec<u8> {
    let mut file = b"II\x2a\0\0\0\0\0".to_vec();
    let strip_start = file.len() as u32;
    file.extend(strip);
    let mut entries: Vec<(u16, Vec<u32>)> = vec![
        (256, vec![width as u32]),
        (257, vec![1]),
        (258, vec![bits; samples]),
        (259, vec![1]),
        (262, vec![photometric]),
        (273, vec![strip_start]),
        (277, vec![samples as u32]),
        (278, vec![1]),
        (279, vec![strip.len() as u32]),
    ];
    if alpha > 0 {
        entries.push((338, vec![alpha]));
    }
    let count = entries.len() + usize::from(!profile.is_empty());
    let mut directory = (count as u16).to_le_bytes().to_vec();
    let mut add = |tag: u16, kind: u16, count: usize, bytes: &[u8]| {
        directory.extend([tag, kind].into_iter().flat_map(u16::to_le_bytes));
        directory.extend((count as u32).to_le_bytes());
        if bytes.len() > 4 {
            directory.extend((file.len() as u32).to_le_bytes());
            file.extend(bytes);
        } else {
            directory.extend(bytes);
        }
    };
    for (tag, values) in entries {
        add(tag, 4, values.len(), &values.iter().flat_map(|value| value.to_le_bytes()).collect::<Vec<_>>());
    }
    if !profile.is_empty() {
        add(34675, 7, profile.len(), profile);
    }
    let start = (file.len() as u32).to_le_bytes();
    file[4..8].copy_from_slice(&start);
    file.extend(directory);
    file.extend([0; 4]);
    file
}

pub fn photoshop(width: usize, mode: i64, depth: i64, planes: &[Vec<u8>], resources: &[(i64, &[u8])]) -> Vec<u8> {
    let mut blocks = Vec::new();
    for (name, content) in resources {
        blocks
            .extend([&b"8BIM"[..], &number(*name, 2), b"\x02ab\0", &number(content.len() as i64, 4), content].concat());
        blocks.resize(blocks.len() + content.len() % 2, 0);
    }
    let mut file = b"8BPS\0\x01\0\0\0\0\0\0".to_vec();
    for (value, size) in [(planes.len() as i64, 2), (1, 4), (width as i64, 4), (depth, 2), (mode, 2), (0, 4)] {
        file.extend(number(value, size));
    }
    file.extend(number(blocks.len() as i64, 4));
    file.extend(blocks);
    file.extend([0; 6]);
    file.extend(planes.concat());
    file
}

pub fn srgb_from_d50([x, y, z]: [f64; 3]) -> [u8; 3] {
    let linear = [
        3.1338561 * x - 1.6168667 * y - 0.4906146 * z,
        -0.9787684 * x + 1.9161415 * y + 0.0334540 * z,
        0.0719453 * x - 0.2289914 * y + 1.4052427 * z,
    ];
    linear.map(|channel| {
        let value = channel.clamp(0.0, 1.0);
        let shown = if value <= 0.0031308 { value * 12.92 } else { 1.055 * value.powf(1.0 / 2.4) - 0.055 };
        (shown * 255.0).round() as u8
    })
}

pub fn bgra_from_d50(color: [f64; 3]) -> [u8; 4] {
    let [red, green, blue] = srgb_from_d50(color);
    [blue, green, red, 255]
}

pub fn bgra_from_lab([lightness, a, b]: [f64; 3]) -> [u8; 4] {
    let y = (lightness * 100.0 / 65535.0 + 16.0) / 116.0;
    let x = y + (a / 257.0 - 128.0) / 500.0;
    let z = y - (b / 257.0 - 128.0) / 200.0;
    let inverse = |v: f64| if v > 6.0 / 29.0 { v * v * v } else { (v - 4.0 / 29.0) * 108.0 / 841.0 };
    bgra_from_d50([0.9642 * inverse(x), inverse(y), 0.8249 * inverse(z)])
}

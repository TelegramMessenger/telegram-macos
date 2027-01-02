use telegram_images::heif::{Picture, Refusal};
use telegram_images::limits::{MAXIMUM_PROPERTY_NODES, valid_source};
use telegram_images::pdf_image::PdfImageHeader;
use telegram_images::picture_header::FileHeader;

fn atom(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    let mut out = u32::try_from(body.len() + 8).unwrap().to_be_bytes().to_vec();
    out.extend_from_slice(kind);
    out.extend_from_slice(body);
    out
}

fn file(children: usize) -> Vec<u8> {
    let mut out = atom(b"ftyp", b"heic\0\0\0\0");
    let mut meta = vec![0; 4];
    for _ in 0..children {
        meta.extend(atom(b"free", b""));
    }
    out.extend(atom(b"meta", &meta));
    out
}

#[test]
fn boxes_of_meta_are_counted() {
    assert_eq!(Picture::parse(&file(MAXIMUM_PROPERTY_NODES)).unwrap_err(), Refusal::Codec);
    assert_eq!(Picture::parse(&file(MAXIMUM_PROPERTY_NODES + 1)).unwrap_err(), Refusal::Container);
}

#[test]
fn pictures_over_the_source_limit_are_refused() {
    assert!(valid_source(10_000, 10_000));
    assert!(!valid_source(10_000, 10_001));
    assert!(!valid_source(65_537, 1));
}

#[test]
fn every_cut_of_a_container_is_refused_on_a_small_stack() {
    std::thread::Builder::new()
        .stack_size(512 * 1024)
        .spawn(|| {
            let whole = file(64);
            for end in 0..=whole.len() {
                assert!(Picture::parse(&whole[..end]).is_err());
                assert!(FileHeader::parse(&whole[..end]).is_none());
                assert!(PdfImageHeader::parse(&whole[..end]).is_none());
            }
        })
        .unwrap()
        .join()
        .unwrap();
}

fn full(kind: &[u8; 4], version: u8, flags: u8, body: &[u8]) -> Vec<u8> {
    atom(kind, &[&[version, 0, 0, flags][..], body].concat())
}

fn size(width: u32, height: u32) -> Vec<u8> {
    full(b"ispe", 0, 0, &[width.to_be_bytes(), height.to_be_bytes()].concat())
}

fn aperture(width: i32, height: i32, x: i32, y: i32) -> Vec<u8> {
    let fields = [width, 1, height, 1, x, 1, y, 1];
    atom(b"clap", &fields.map(i32::to_be_bytes).concat())
}

#[derive(Clone)]
struct Item {
    kind: &'static [u8; 4],
    data: Vec<u8>,
    properties: Vec<u8>,
    hidden: bool,
    protection: u16,
    external: u16,
    method: u16,
    offset: Option<u32>,
}

impl Item {
    fn photo() -> Self {
        Self {
            kind: b"hvc1",
            data: vec![0, 0, 0, 2, 0x26, 1],
            properties: vec![1, 2],
            hidden: false,
            protection: 0,
            external: 0,
            method: 0,
            offset: None,
        }
    }
}

#[derive(Clone)]
struct Container {
    major: &'static [u8; 4],
    compatible: &'static [u8],
    primary: u16,
    items: Vec<Item>,
    properties: Vec<Vec<u8>>,
    reference: Option<(&'static [u8; 4], u16, Vec<u16>)>,
    associations: Vec<u8>,
    extra: Vec<u8>,
}

impl Container {
    fn single() -> Self {
        Self {
            major: b"heic",
            compatible: b"mif1heic",
            primary: 1,
            items: vec![Item::photo()],
            properties: vec![size(96, 64), atom(b"hvcC", &[1; 23])],
            reference: None,
            associations: vec![],
            extra: vec![],
        }
    }

    fn grid(columns: u8, rows: u8, width: u16, height: u16, side: u32) -> Self {
        let count = u16::from(columns) * u16::from(rows);
        let mut data = vec![0, 0, rows - 1, columns - 1];
        data.extend(width.to_be_bytes());
        data.extend(height.to_be_bytes());
        let mut items = vec![Item { hidden: true, ..Item::photo() }; usize::from(count)];
        items.push(Item { kind: b"grid", data, properties: vec![3], method: 1, ..Item::photo() });
        Self {
            primary: count + 1,
            items,
            properties: vec![size(side, side), atom(b"hvcC", &[1; 23]), size(width.into(), height.into())],
            reference: Some((b"dimg", count + 1, (1..=count).collect())),
            ..Self::single()
        }
    }

    fn bytes(&self) -> Vec<u8> {
        let mut file = atom(b"ftyp", &[self.major.as_slice(), &[0; 4], self.compatible].concat());
        let mut body = full(b"hdlr", 0, 0, &[&[0; 4][..], b"pict", &[0; 13]].concat());
        body.extend(full(b"pitm", 0, 0, &self.primary.to_be_bytes()));
        let count = self.items.len() as u16;
        let mut entries = count.to_be_bytes().to_vec();
        let mut links = u32::from(count).to_be_bytes().to_vec();
        let mut inside = vec![];
        let mut media = vec![];
        for (index, item) in self.items.iter().enumerate() {
            let id = (index as u16 + 1).to_be_bytes();
            let entry = [&id[..], &item.protection.to_be_bytes(), item.kind, &[0]].concat();
            entries.extend(full(b"infe", 2, item.hidden.into(), &entry));
            links.extend(id);
            links.push(item.properties.len() as u8);
            links.extend(&item.properties);
            if item.method == 1 {
                inside.extend(&item.data);
            } else {
                media.extend(&item.data);
            }
        }
        body.extend(full(b"iinf", 0, 0, &entries));
        let mut references = vec![];
        if let Some((kind, from, to)) = &self.reference {
            let mut targets = from.to_be_bytes().to_vec();
            targets.extend((to.len() as u16).to_be_bytes());
            targets.extend(to.iter().flat_map(|id| id.to_be_bytes()));
            references.extend(atom(kind, &targets));
        }
        body.extend(full(b"iref", 0, 0, &references));
        let mut properties = atom(b"ipco", &self.properties.concat());
        properties.extend(full(b"ipma", 0, 0, &links));
        properties.extend(&self.associations);
        body.extend(atom(b"iprp", &properties));
        body.extend(atom(b"idat", &inside));
        let mut places = vec![0x44, 0];
        places.extend(count.to_be_bytes());
        let meta_len = 12 + body.len() + 16 + self.items.len() * 16 + self.extra.len();
        let mut offset = (file.len() + meta_len + 8) as u32;
        for (index, item) in self.items.iter().enumerate() {
            let length = item.data.len() as u32;
            let at = item.offset.unwrap_or(if item.method == 1 { 0 } else { offset });
            places.extend([index as u16 + 1, item.method, item.external, 1].map(u16::to_be_bytes).concat());
            places.extend(at.to_be_bytes());
            places.extend(length.to_be_bytes());
            if item.method != 1 {
                offset += length;
            }
        }
        body.extend(full(b"iloc", 1, 0, &places));
        body.extend(&self.extra);
        file.extend(full(b"meta", 0, 0, &body));
        file.extend(atom(b"mdat", &media));
        file
    }

    fn shown(&self) -> Option<Shown> {
        shown(&self.bytes())
    }
}

type Shown = (&'static str, i64, i64, usize, bool);

fn shown(bytes: &[u8]) -> Option<Shown> {
    let p = Picture::parse(bytes).ok()?;
    Some((p.kind, p.width, p.height, p.orientation, p.alpha.is_some()))
}

fn sample(name: &str) -> Vec<u8> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    std::fs::read(root.join("../../packages/ImageDecodeXPC/Tests/ImageDecodeHEIFTests/Samples").join(name)).unwrap()
}

#[test]
fn heif_image_io_photos() {
    for (file, kind, width, height, orientation, alpha) in [
        ("odd.heic", "public.heic", 101, 67, 1, false),
        ("p3-turned.heic", "public.heic", 96, 64, 6, false),
        ("alpha.heic", "public.heic", 96, 64, 1, true),
        ("alpha-large.heic", "public.heic", 1200, 900, 1, true),
        ("mp12.heic", "public.heic", 4032, 3024, 6, false),
        ("mp48.heic", "public.heic", 8064, 6048, 1, false),
        ("plain.avif", "public.avif", 96, 64, 1, false),
        ("alpha.avif", "public.avif", 96, 64, 1, true),
    ] {
        assert_eq!(shown(&sample(file)), Some((kind, width, height, orientation, alpha)), "{file}");
    }
}

fn transformed(properties: Vec<Vec<u8>>) -> Option<Shown> {
    let mut file = Container::single();
    file.properties.extend(properties);
    file.items[0].properties = (1..=file.properties.len() as u8).collect();
    file.shown()
}

#[test]
fn heif_transform_order() {
    let turn = |q| atom(b"irot", &[q]);
    let mirror = |axis| atom(b"imir", &[axis]);
    let original = |orientation| Some(("public.heic", 96, 64, orientation, false));
    assert_eq!(transformed(vec![]), original(1));
    for (q, alone, vertical, horizontal) in [(0, 1, 4, 2), (1, 8, 5, 7), (2, 3, 2, 4), (3, 6, 7, 5)] {
        assert_eq!(transformed(vec![turn(q)]), original(alone));
        assert_eq!(transformed(vec![turn(q), mirror(0)]), original(vertical));
        assert_eq!(transformed(vec![turn(q), mirror(1)]), original(horizontal));
    }
    for (axis, alone, left, right) in [(0, 4, 7, 5), (1, 2, 5, 7)] {
        assert_eq!(transformed(vec![mirror(axis)]), original(alone));
        assert_eq!(transformed(vec![mirror(axis), turn(1)]), original(left));
        assert_eq!(transformed(vec![mirror(axis), turn(3)]), original(right));
    }
    let cut = |orientation| Some(("public.heic", 80, 60, orientation, false));
    assert_eq!(transformed(vec![aperture(80, 60, 0, 0)]), cut(1));
    assert_eq!(transformed(vec![aperture(80, 60, -8, -2)]), cut(1));
    assert_eq!(transformed(vec![aperture(80, 60, 0, 0), turn(1), mirror(0)]), cut(5));
    assert_eq!(transformed(vec![turn(1), aperture(60, 80, 0, 0)]), cut(8));
    assert_eq!(transformed(vec![turn(1), aperture(80, 60, 0, 0)]), None);
    for (width, x) in [(200, 0), (80, 9), (80, -9)] {
        assert_eq!(transformed(vec![aperture(width, 60, x, 0)]), None);
    }
}

#[test]
fn heif_brand_precedence() {
    let heic = Some("public.heic");
    let heif = Some("public.heif");
    for (major, compatible, expected) in [
        (b"heic", &b"mif1heic"[..], heic),
        (b"heix", b"mif1", heic),
        (b"mif1", b"mif1heic", heic),
        (b"mif1", b"mif1miaf", heif),
        (b"mif1", b"mif1avif", heif),
        (b"mif1", b"hevc", heif),
        (b"heim", b"mif1", heif),
        (b"heis", b"mif1", heif),
        (b"miaf", b"mif1heic", heic),
        (b"avif", b"mif1miaf", Some("public.avif")),
        (b"avif", b"mif1heic", heic),
        (b"heic", b"mif1avif", heic),
        (b"isom", b"isomiso2", None),
        (b"msf1", b"mif1heic", None),
        (b"avis", b"mif1avif", None),
    ] {
        let file = Container { major, compatible, ..Container::single() };
        assert_eq!(file.shown().map(|p| p.0), expected, "{major:?} {compatible:?}");
    }
}

#[test]
fn heif_grid_coverage_and_limits() {
    let photo = Container::grid(8, 6, 4032, 3024, 512);
    assert_eq!(photo.shown(), Some(("public.heic", 4032, 3024, 1, false)));
    for (columns, rows) in [(7, 6), (9, 6), (8, 5)] {
        assert_eq!(Container::grid(columns, rows, 4032, 3024, 512).shown(), None);
    }
    let mut fewer = photo.clone();
    fewer.reference.as_mut().unwrap().2.pop();
    assert_eq!(fewer.shown(), None);
    let mut other = photo.clone();
    other.properties.push(atom(b"av1C", &[0x81, 0, 0x0c, 0]));
    other.items[3] = Item { kind: b"av01", properties: vec![1, 4], ..Item::photo() };
    assert_eq!(other.shown(), None);
    let mut uneven = photo;
    uneven.properties.push(size(256, 512));
    uneven.items[3].properties = vec![4, 2];
    assert_eq!(uneven.shown(), None);
    assert_eq!(Container::grid(32, 33, 1024, 1056, 32).shown(), None);
    for (count, dimension, side) in [(32, 1024, 32), (20, 10000, 500)] {
        let grid = Container::grid(count, count, dimension, dimension, side);
        assert_eq!(grid.shown(), Some(("public.heic", dimension.into(), dimension.into(), 1, false)));
    }
    assert_eq!(Container::grid(20, 20, 10001, 10000, 512).shown(), None);
    assert_eq!(Container::grid(2, 2, 8001, 8001, 8000).shown(), None);
    for (width, height) in [(65537, 1), (10001, 10000), (0, 64), (65536, 65536)] {
        let mut file = Container::single();
        file.properties[0] = size(width, height);
        assert_eq!(file.shown(), None);
    }
}

#[test]
fn heif_alpha_size_and_type() {
    let mut file = Container::single();
    file.properties.push(full(b"auxC", 0, 0, b"urn:mpeg:hevc:2015:auxid:1\0"));
    file.items.push(Item { properties: vec![1, 2, 3], ..Item::photo() });
    file.reference = Some((b"auxl", 2, vec![1]));
    assert_eq!(file.shown(), Some(("public.heic", 96, 64, 1, true)));
    let mut depth = file.clone();
    depth.properties[2] = full(b"auxC", 0, 0, b"urn:mpeg:hevc:2015:auxid:2\0");
    assert_eq!(depth.shown(), Some(("public.heic", 96, 64, 1, false)));
    file.properties.push(size(48, 32));
    file.items[1].properties = vec![4, 2, 3];
    assert_eq!(file.shown(), None);
}

#[test]
fn heif_unsupported_items_and_properties() {
    let expected = Some(("public.heic", 96, 64, 1, false));
    assert_eq!(Container::single().shown(), expected);
    assert_eq!(transformed(vec![atom(b"zzzz", &[0, 0])]), expected);
    let mut essential = Container::single();
    essential.properties.push(atom(b"lsel", &[0, 0]));
    essential.items[0].properties.push(0x83);
    assert_eq!(essential.shown(), None);
    assert_eq!(Container { primary: 2, ..Container::single() }.shown(), None);
    for item in [
        Item { properties: vec![1, 2, 9], ..Item::photo() },
        Item { kind: b"jpeg", ..Item::photo() },
        Item { protection: 1, ..Item::photo() },
        Item { external: 1, ..Item::photo() },
        Item { method: 2, ..Item::photo() },
        Item { offset: Some(1 << 30), ..Item::photo() },
        Item { data: vec![], ..Item::photo() },
        Item { properties: vec![1], ..Item::photo() },
        Item { properties: vec![2], ..Item::photo() },
    ] {
        assert_eq!(Container { items: vec![item], ..Container::single() }.shown(), None);
    }
}

#[test]
fn heif_shared_tile_bytes() {
    let mut grid = Container::grid(8, 6, 4032, 3024, 512);
    grid.items[0].data = vec![7; 4096];
    let whole = grid.bytes();
    assert!(shown(&whole).is_some());
    let start = whole.len() - 4096 - 47 * 6;
    for item in &mut grid.items[1..48] {
        item.offset = Some(start as u32);
        item.data = vec![7; 4096];
    }
    assert_eq!(shown(&grid.bytes()[..whole.len()]), None);
}

#[test]
fn heif_repeated_boxes_and_associations() {
    for extra in [
        full(b"pitm", 0, 0, &[0, 1]),
        full(b"iinf", 0, 0, &[0, 0]),
        full(b"iloc", 1, 0, &[0x44, 0, 0, 0]),
        atom(b"iprp", &[]),
        full(b"iref", 0, 0, &[]),
    ] {
        assert_eq!(Container { extra, ..Container::single() }.shown(), None);
    }
    for count in [4095_u32, 4096] {
        let mut body = count.to_be_bytes().to_vec();
        for id in 100..100 + count {
            body.extend(id.to_be_bytes());
            body.push(0);
        }
        let file = Container { associations: full(b"ipma", 1, 0, &body), ..Container::single() };
        assert_eq!(file.shown().is_some(), count == 4095);
    }
}

#[test]
fn heif_every_cut_and_twenty_thousand_damaged_files() {
    let mut grid = Container::grid(4, 3, 2000, 1500, 512);
    grid.properties.extend([atom(b"irot", &[1]), aperture(1400, 1900, 0, 0)]);
    grid.items[12].properties.extend([4, 5]);
    let seeds = [
        sample("alpha-large.heic"),
        sample("alpha.heic"),
        sample("p3-turned.heic"),
        sample("alpha.avif"),
        grid.bytes(),
    ];
    for seed in &seeds {
        assert!(shown(seed).is_some());
        for end in 0..seed.len() {
            let _ = shown(&seed[..end]);
        }
    }
    let mut state = 0x9e37_79b9_7f4a_7c15_u64;
    let mut random = |below: usize| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state % below as u64) as usize
    };
    let started = std::time::Instant::now();
    let mut read = 0;
    for round in 0..20_000 {
        let mut bytes = seeds[round % seeds.len()].clone();
        for _ in 0..=random(8) {
            let at = random(bytes.len() - 4);
            match random(3) {
                0 => bytes[at] = random(256) as u8,
                1 => bytes[at..at + 4].fill(0xff),
                _ => bytes[at..at + 4].copy_from_slice(&[0, 0, 0, random(12) as u8]),
            }
        }
        if let Some((_, width, height, orientation, _)) = shown(&bytes) {
            read += 1;
            assert!(width > 0 && height > 0 && width * height <= 100_000_000);
            assert!((1..=8).contains(&orientation));
        }
    }
    assert!(read > 0);
    assert!(started.elapsed().as_secs_f64() < 60.0);
}

use telegram_images::canvas::{Area, Canvas, Grid, Layout, Planes, Space};

fn numbered(columns: u8, rows: u8) -> Container {
    let mut grid = Container::grid(columns, rows, u16::from(columns) * 4, u16::from(rows) * 4, 4);
    for (index, item) in grid.items.iter_mut().take(usize::from(columns * rows)).enumerate() {
        item.data = vec![10 * (index as u8 + 1)];
    }
    grid
}

fn canvas(file: &Container, width: usize, height: usize, turned: bool) -> Option<Canvas> {
    let picture = Picture::parse(&file.bytes()).unwrap();
    let area = picture.area;
    let area =
        Area { x: area.x as usize, y: area.y as usize, width: area.width as usize, height: area.height as usize };
    let grid = |layer: &telegram_images::heif::Layer| Grid {
        cell_width: layer.cell.0,
        cell_height: layer.cell.1,
        columns: layer.columns,
        matrix: layer.color.matrix.map(|value| value as usize),
        is_full_range: layer.color.is_full_range,
    };
    let layout = Layout {
        area,
        colour: grid(&picture.colour),
        alpha: picture.alpha.as_ref().map(grid),
        orientation: picture.orientation,
    };
    Canvas::new(layout, width, height, turned, Space::Srgb)
}

fn neutral(luma: &[u8], width: usize, height: usize) -> Planes<'_> {
    let chroma_width = width.div_ceil(2);
    let chroma_height = height.div_ceil(2);
    let chroma = &[128; 9][..chroma_width * chroma_height];
    Planes {
        width,
        height,
        chroma_width,
        chroma_height,
        luma,
        blue: chroma,
        red: chroma,
        matrix: 6,
        is_full_range: true,
    }
}

#[test]
fn canvas_planes_must_fit_the_cell() {
    let grid = numbered(2, 1);
    for (width, height) in [(4, 4), (6, 6), (4, 6)] {
        let mut target = canvas(&grid, 8, 4, false).unwrap();
        let (left, right) = if width == height { (10, 20) } else { (1, 1) };
        let a = vec![left; width * height];
        let b = vec![right; width * height];
        let tiles = [neutral(&a, width, height), neutral(&b, width, height)];
        assert_eq!(target.draw(&tiles, &[], &mut || false), height == 4);
        assert_eq!(target.finish().is_some(), height == 4);
    }
    let mut target = canvas(&numbered(2, 2), 8, 8, false).unwrap();
    assert!(!target.draw(&[neutral(&[10; 4], 2, 2), neutral(&[20; 4], 2, 2)], &[], &mut || false));
    assert!(target.finish().is_none());
}

fn levels(mut canvas: Canvas) -> Vec<u8> {
    let luma = [[10; 16], [20; 16], [30; 16], [40; 16]];
    while let Some((row, _)) = canvas.next() {
        let tiles = [0, 1].map(|column| neutral(&luma[row * 2 + column], 4, 4));
        assert!(canvas.draw(&tiles, &[], &mut || false));
    }
    canvas.finish().unwrap().into_iter().step_by(4).collect()
}

#[test]
fn canvas_crops_before_optional_turn() {
    let mut file = numbered(2, 1);
    file.properties.extend([aperture(4, 2, 0, 0), atom(b"irot", &[3])]);
    file.items[2].properties.extend([4, 5]);
    assert_eq!(file.shown(), Some(("public.heic", 4, 2, 6, false)));
    assert_eq!(levels(canvas(&file, 4, 2, false).unwrap()), [10, 10, 20, 20, 10, 10, 20, 20]);
    assert_eq!(levels(canvas(&file, 4, 2, true).unwrap()), [10, 10, 10, 10, 20, 20, 20, 20]);
}

#[test]
fn canvas_reduction_averages_covered_pixels() {
    let grid = numbered(2, 2);
    assert_eq!(levels(canvas(&grid, 2, 2, false).unwrap()), [10, 20, 30, 40]);
    assert_eq!(levels(canvas(&grid, 1, 1, false).unwrap()), [25]);
    assert!(canvas(&grid, 9, 8, false).is_none());
    assert!(canvas(&grid, 0, 1, false).is_none());
}

#[test]
fn canvas_matrix_and_range() {
    let mut file = Container::single();
    file.properties[0] = size(2, 2);
    for (level, cb, cr, matrix, is_full_range, expected) in [
        (76, 85, 255, 6, true, [254, 0, 0, 255]),
        (81, 90, 240, 6, false, [254, 0, 0, 255]),
        (63, 102, 240, 1, false, [255, 1, 0, 255]),
        (235, 128, 128, 1, false, [255; 4]),
        (16, 128, 128, 1, false, [0, 0, 0, 255]),
        (20, 30, 40, 0, true, [40, 20, 30, 255]),
    ] {
        let mut target = canvas(&file, 1, 1, false).unwrap();
        let luma = [level; 4];
        let tile = Planes { blue: &[cb], red: &[cr], matrix, is_full_range, ..neutral(&luma, 2, 2) };
        assert!(target.draw(&[tile], &[], &mut || false));
        let pixel = target.finish().unwrap();
        assert_eq!([pixel[2], pixel[1], pixel[0], pixel[3]], expected);
    }
}

#[test]
fn canvas_chroma_is_centered_on_even_positions() {
    let mut file = Container::single();
    file.properties[0] = size(4, 4);
    let mut target = canvas(&file, 4, 4, false).unwrap();
    let tile = Planes { blue: &[0, 100, 200, 60], red: &[0; 4], matrix: 0, ..neutral(&[0; 16], 4, 4) };
    assert!(target.draw(&[tile], &[], &mut || false));
    let pixels = target.finish().unwrap();
    let blue: Vec<_> = (0..64).step_by(4).map(|offset| pixels[offset]).collect();
    assert_eq!(blue, [0, 50, 100, 100, 100, 90, 80, 80, 200, 130, 60, 60, 200, 130, 60, 60]);
}

#[test]
fn canvas_premultiplies_alpha() {
    let mut file = Container::single();
    file.properties[0] = size(2, 2);
    file.properties.push(full(b"auxC", 0, 0, b"urn:mpeg:hevc:2015:auxid:1\0"));
    file.items[0].data = vec![200];
    file.items.push(Item { data: vec![51], properties: vec![1, 2, 3], ..Item::photo() });
    file.reference = Some((b"auxl", 2, vec![1]));
    let mut target = canvas(&file, 2, 2, false).unwrap();
    assert!(target.draw(&[neutral(&[200; 4], 2, 2)], &[neutral(&[51; 4], 2, 2)], &mut || false));
    assert_eq!(&target.finish().unwrap()[..4], [40, 40, 40, 51]);
}

#[test]
fn reservation_covers_a_row_of_cells_and_one_aligned_frame() {
    let brands = atom(b"ftyp", b"heic\0\0\0\0mif1heic");
    let mut entries = vec![0, 0, 0, 0, 4, 1];
    let mut links = vec![0, 0, 0, 0, 0, 0, 4, 1];
    let mut targets = vec![4, 1, 4, 0];
    for id in 1..=1024_u16 {
        let id = id.to_be_bytes();
        entries.extend(atom(b"infe", &[&[2, 0, 0, 1][..], &id, b"\0\0hvc1\0"].concat()));
        links.extend(id);
        links.extend([2, 1, 2]);
        targets.extend(id);
    }
    entries.extend(atom(b"infe", b"\x02\0\0\0\x04\x01\0\0grid\0"));
    links.extend([4, 1, 1, 3]);
    let mut properties = atom(b"ispe", &[0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0, 1]);
    properties.extend(atom(b"hvcC", &[1; 23]));
    properties.extend(atom(b"ispe", &[0, 0, 0, 0, 0, 0, 16, 0, 0, 0, 1, 0]));
    let mut meta = vec![0; 4];
    meta.extend(atom(b"hdlr", &[&[0; 8][..], b"pict", &[0; 13]].concat()));
    meta.extend(atom(b"pitm", &[0, 0, 0, 0, 4, 1]));
    meta.extend(atom(b"iinf", &entries));
    meta.extend(atom(b"iref", &[vec![0; 4], atom(b"dimg", &targets)].concat()));
    meta.extend(atom(b"iprp", &[atom(b"ipco", &properties), atom(b"ipma", &links)].concat()));
    meta.extend(atom(b"idat", &[0, 0, 255, 3, 16, 0, 1, 0]));
    let mut locations = vec![1, 0, 0, 0, 0x44, 0, 4, 1];
    let start = brands.len() + 8 + meta.len() + 8 + locations.len() + 1025 * 16 + 8;
    for id in 1..=1024_u16 {
        locations.extend(id.to_be_bytes());
        locations.extend([0, 0, 0, 0, 0, 1]);
        locations.extend((start as u32 + 6 * u32::from(id - 1)).to_be_bytes());
        locations.extend(6_u32.to_be_bytes());
    }
    locations.extend([4, 1, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 8]);
    meta.extend(atom(b"iloc", &locations));
    let file = [brands, atom(b"meta", &meta), atom(b"mdat", &[0, 0, 0, 2, 0x26, 1].repeat(1024))].concat();
    let picture = Picture::parse(&file).unwrap();
    assert!(picture.decoding_bytes() >= 4 * 1024 * 3 + 1024 * 64 * 12);
    assert_eq!(picture.decoding_bytes(), 4096 * 4 + 4 * 1024 * 3 + 1024 * 192 * 12 + 6 * 2 + 8 * 1024 * 1024);
}

fn find_bytes(haystack: &[u8], needle: &[u8]) -> usize {
    haystack.windows(needle.len()).position(|window| window == needle).unwrap() + needle.len()
}

fn patched_sample(name: &str, changes: &[(&[u8], &[u8])]) -> Vec<u8> {
    let mut bytes = sample(name);
    for (kind, body) in changes {
        let start = find_bytes(&bytes, kind);
        bytes[start..start + body.len()].copy_from_slice(body);
    }
    bytes
}

fn sample_canvas(bytes: &[u8], picture: &Picture, width: usize, height: usize, turned: bool) -> Option<Canvas> {
    let area = picture.area;
    let area =
        Area { x: area.x as usize, y: area.y as usize, width: area.width as usize, height: area.height as usize };
    let grid = |layer: &telegram_images::heif::Layer| Grid {
        cell_width: layer.cell.0,
        cell_height: layer.cell.1,
        columns: layer.columns,
        matrix: layer.color.matrix.map(|value| value as usize),
        is_full_range: layer.color.is_full_range,
    };
    let space = if let Some(range) = picture.colour.color.profile.clone() {
        Space::Profile(&bytes[range])
    } else if picture.colour.color.primaries == Some(12) {
        Space::DisplayP3
    } else {
        Space::Srgb
    };
    let layout = Layout {
        area,
        colour: grid(&picture.colour),
        alpha: picture.alpha.as_ref().map(grid),
        orientation: picture.orientation,
    };
    Canvas::new(layout, width, height, turned, space)
}

fn draw_sample(
    bytes: &[u8],
    picture: &Picture,
    width: usize,
    height: usize,
    turned: bool,
    mut make: impl FnMut(
        &telegram_images::heif::Layer,
        &telegram_images::heif::Coded,
    ) -> Option<(usize, usize, Vec<u8>, Vec<u8>, Vec<u8>, usize, bool)>,
    cancel: &mut dyn FnMut() -> bool,
) -> Option<Vec<u8>> {
    let mut target = sample_canvas(bytes, picture, width, height, turned)?;
    while let Some((colour_row, alpha_row)) = target.next() {
        let mut load = |layer: &telegram_images::heif::Layer,
                        row: usize|
         -> Option<Vec<(usize, usize, Vec<u8>, Vec<u8>, Vec<u8>, usize, bool)>> {
            let mut out = Vec::with_capacity(layer.columns);
            for col in 0..layer.columns {
                if cancel() {
                    return None;
                }
                out.push(make(layer, &layer.pictures[row * layer.columns + col])?);
            }
            Some(out)
        };
        let colour_tiles = load(&picture.colour, colour_row)?;
        let alpha_tiles = if let Some(alpha) = &picture.alpha { load(alpha, alpha_row)? } else { Vec::new() };
        let colour_planes: Vec<Planes<'_>> = colour_tiles
            .iter()
            .map(|(w, h, y, u, v, m, f)| Planes {
                width: *w,
                height: *h,
                chroma_width: if u.is_empty() { 0 } else { w.div_ceil(2) },
                chroma_height: if u.is_empty() { 0 } else { h.div_ceil(2) },
                luma: y,
                blue: u,
                red: v,
                matrix: *m,
                is_full_range: *f,
            })
            .collect();
        let alpha_planes: Vec<Planes<'_>> = alpha_tiles
            .iter()
            .map(|(w, h, y, u, v, m, f)| Planes {
                width: *w,
                height: *h,
                chroma_width: if u.is_empty() { 0 } else { w.div_ceil(2) },
                chroma_height: if u.is_empty() { 0 } else { h.div_ceil(2) },
                luma: y,
                blue: u,
                red: v,
                matrix: *m,
                is_full_range: *f,
            })
            .collect();
        if !target.draw(&colour_planes, &alpha_planes, cancel) {
            return None;
        }
    }
    target.finish()
}

fn solid_tile(
    width: usize,
    height: usize,
    level: u8,
    blue: u8,
    red: u8,
    matrix: usize,
    is_full_range: bool,
) -> (usize, usize, Vec<u8>, Vec<u8>, Vec<u8>, usize, bool) {
    let half = width.div_ceil(2);
    let lines = height.div_ceil(2);
    (
        width,
        height,
        vec![level; width * height],
        vec![blue; half * lines],
        vec![red; half * lines],
        matrix,
        is_full_range,
    )
}

#[test]
fn sample_tiles_arrive_in_order_with_settings_and_data() {
    for (name, settings, count) in
        [("plain.avif", b"av1C", 1_usize), ("p3-turned.heic", b"hvcC", 1), ("mp12.heic", b"hvcC", 48)]
    {
        let bytes = sample(name);
        let picture = Picture::parse(&bytes).unwrap();
        let mut seen = Vec::new();
        let drawn = draw_sample(
            &bytes,
            &picture,
            picture.width as usize / 8,
            picture.height as usize / 8,
            false,
            |layer, coded| {
                seen.push((layer.codec, layer.cell, coded.configuration.clone(), picture.extents(coded)));
                Some(solid_tile(layer.cell.0, layer.cell.1, seen.len() as u8, 128, 128, 6, true))
            },
            &mut || false,
        )
        .unwrap();
        assert_eq!(seen.len(), count, "{name}");
        let tile_data: Vec<u8> = seen
            .iter()
            .flat_map(|(_, _, _, extents)| extents.iter().flat_map(|r| bytes[r.clone()].iter().copied()))
            .collect();
        assert_eq!(tile_data, bytes[bytes.len() - tile_data.len()..], "{name}");
        let start = find_bytes(&bytes, settings);
        let expected_config = &bytes[start..start + usize::from(bytes[start - 5]) - 8];
        for (codec, cell, config, _) in &seen {
            let expected_cell = if count == 1 { (96, 64) } else { (512, 512) };
            assert_eq!(*cell, expected_cell, "{name}");
            assert_eq!(*codec == telegram_images::heif::Codec::Av1, settings == b"av1C", "{name}");
            assert_eq!(&bytes[config.clone()], expected_config, "{name}");
        }
        if count == 48 {
            let levels: Vec<usize> =
                (0..48).map(|i| usize::from(drawn[((i / 8) * 64 * 504 + (i % 8) * 64) * 4])).collect();
            assert_eq!(levels, (1..=48).collect::<Vec<_>>());
        }
    }
}

#[test]
fn sample_cut_turn_and_size_reach_the_canvas() {
    let cut: Vec<u8> = [90_i32, 1, 60, 1, 2, 1, -1, 1].into_iter().flat_map(i32::to_be_bytes).collect();
    let bytes = patched_sample("odd.heic", &[(b"clap", &cut), (b"irot", &[3])]);
    let picture = Picture::parse(&bytes).unwrap();
    assert_eq!((picture.width, picture.height, picture.orientation), (90, 60, 6));
    let rotated = patched_sample("odd.heic", &[(b"irot", &[1])]);
    assert_eq!(Picture::parse(&rotated).unwrap().orientation, 8);
    let draw = |width, height, turned| {
        draw_sample(
            &bytes,
            &picture,
            width,
            height,
            turned,
            |layer, _| {
                let (w, h) = layer.cell;
                let luma = (0..w * h).map(|i| ((i % w + 2 * (i / w)) % 256) as u8).collect();
                Some((w, h, luma, Vec::new(), Vec::new(), 6, true))
            },
            &mut || false,
        )
    };
    let plain = draw(90, 60, false).unwrap();
    let turned = draw(90, 60, true).unwrap();
    assert_eq!((plain.len(), turned.len()), (90 * 60 * 4, 90 * 60 * 4));
    assert_eq!([0, 89, 59 * 90].map(|i| plain[i * 4]), [14, 103, 132]);
    assert_eq!([0, 59, 89 * 60].map(|i| turned[i * 4]), [132, 14, 221]);
    assert_eq!(draw(45, 20, false).unwrap().len(), 45 * 20 * 4);
    assert!(draw(91, 60, false).is_none());
    assert!(draw(0, 1, false).is_none());
}

#[test]
fn sample_color_of_file_or_stream_reaches_the_canvas() {
    let pixel = |bytes: &[u8], blue: u8, red: u8, level: u8, matrix: usize, is_full_range: bool| {
        let picture = Picture::parse(bytes).unwrap();
        let bgra = draw_sample(
            bytes,
            &picture,
            1,
            1,
            false,
            |layer, _| Some(solid_tile(layer.cell.0, layer.cell.1, level, blue, red, matrix, is_full_range)),
            &mut || false,
        )
        .unwrap();
        [bgra[2], bgra[1], bgra[0], bgra[3]]
    };
    let wide = patched_sample("odd.heic", &[(b"colr", &[b"nclx".as_slice(), &[0, 12, 0, 13, 0, 1, 0]].concat())]);
    let standard = patched_sample("odd.heic", &[(b"colr", &[b"nclx".as_slice(), &[0, 1, 0, 13, 0, 6, 0x80]].concat())]);
    assert_eq!(Picture::parse(&wide).unwrap().colour.color.primaries, Some(12));
    assert_eq!(Picture::parse(&standard).unwrap().colour.color.primaries, Some(1));
    assert_eq!(pixel(&wide, 102, 240, 63, 6, true), [255, 0, 0, 255]);
    assert_eq!(pixel(&standard, 100, 170, 180, 1, false), [239, 160, 130, 255]);
    let unnamed = patched_sample("odd.heic", &[(b"colr", b"free")]);
    assert_eq!(pixel(&unnamed, 30, 40, 20, 0, true), [40, 20, 30, 255]);
    assert_eq!(pixel(&unnamed, 90, 240, 81, 6, false), [254, 0, 0, 255]);
    let profile_bytes = sample("p3-turned.heic");
    let start = find_bytes(&profile_bytes, b"prof");
    let profile_picture = Picture::parse(&profile_bytes).unwrap();
    assert_eq!(profile_picture.colour.color.profile, Some(start..start + 536));
    assert_ne!(pixel(&profile_bytes, 100, 170, 180, 6, true), [239, 160, 130, 255]);
}

#[test]
fn sample_alpha_picture_reaches_the_canvas() {
    let bytes = sample("alpha.heic");
    let picture = Picture::parse(&bytes).unwrap();
    let mut levels = [200_u8, 51].into_iter();
    let bgra = draw_sample(
        &bytes,
        &picture,
        1,
        1,
        false,
        |layer, _| Some(solid_tile(layer.cell.0, layer.cell.1, levels.next().unwrap(), 128, 128, 6, true)),
        &mut || false,
    )
    .unwrap();
    assert_eq!([bgra[2], bgra[1], bgra[0], bgra[3]], [40, 40, 40, 51]);
}

#[test]
fn sample_reservation_covers_row_and_aligned_frame() {
    for (name, expected) in [
        ("odd.heic", 8_879_782),
        ("plain.avif", 8_874_136),
        ("alpha-large.heic", 21_586_620),
        ("mp12.heic", 19_890_666),
    ] {
        assert_eq!(Picture::parse(&sample(name)).unwrap().decoding_bytes(), expected, "{name}");
    }
}

#[test]
fn sample_failed_tile_wrong_size_and_cancel_give_nothing() {
    let bytes = sample("alpha-large.heic");
    let picture = Picture::parse(&bytes).unwrap();
    let run = |fail_at: Option<usize>, wrong_size: bool, cancel_after: Option<usize>| {
        let calls = std::cell::Cell::new(0);
        let drawn = draw_sample(
            &bytes,
            &picture,
            8,
            8,
            false,
            |layer, _| {
                let next = calls.get() + 1;
                calls.set(next);
                if fail_at == Some(next) {
                    return None;
                }
                if wrong_size {
                    return Some(solid_tile(2, 2, 1, 128, 128, 6, true));
                }
                Some(solid_tile(layer.cell.0, layer.cell.1, 1, 128, 128, 6, true))
            },
            &mut || cancel_after.is_some_and(|limit| calls.get() > limit),
        );
        (drawn.is_some(), calls.get())
    };
    assert_eq!(run(None, false, None), (true, 12));
    assert_eq!(run(Some(3), false, None), (false, 3));
    assert!(!run(None, true, None).0);
    assert_eq!(run(None, false, Some(0)), (false, 1));
}

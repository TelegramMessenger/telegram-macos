use std::collections::BTreeSet;

pub type Property = ([u8; 4], Vec<u8>);

#[derive(Clone)]
pub struct Item {
    pub kind: [u8; 4],
    pub data: Vec<u8>,
    pub properties: Vec<u8>,
    pub essential: BTreeSet<u8>,
    pub is_in_data: bool,
    pub is_hidden: bool,
    pub protection: usize,
    pub external: usize,
    pub method: Option<usize>,
    pub offset: Option<usize>,
}

impl Default for Item {
    fn default() -> Self {
        Self {
            kind: *b"hvc1",
            data: vec![0, 0, 0, 2, 0x26, 0x01],
            properties: Vec::new(),
            essential: BTreeSet::new(),
            is_in_data: false,
            is_hidden: false,
            protection: 0,
            external: 0,
            method: None,
            offset: None,
        }
    }
}

#[derive(Clone)]
pub struct Writer {
    pub major: [u8; 4],
    pub compatible: Vec<[u8; 4]>,
    pub primary: usize,
    pub items: Vec<Item>,
    pub properties: Vec<Property>,
    pub references: Vec<([u8; 4], usize, Vec<usize>)>,
    pub more_associations: Vec<u8>,
    pub more_boxes: Vec<u8>,
}

pub fn number(value: usize, width: usize) -> Vec<u8> {
    value.to_be_bytes()[8 - width..].to_vec()
}

pub fn atom(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&number(body.len() + 8, 4), &kind[..], body].concat()
}

pub fn full(kind: &[u8; 4], version: u8, flags: usize, body: &[u8]) -> Vec<u8> {
    atom(kind, &[&[version], &number(flags, 3)[..], body].concat())
}

pub fn size(width: usize, height: usize) -> Property {
    (*b"ispe", [0, width, height].map(|value| number(value, 4)).concat())
}

pub fn aperture(width: i32, height: i32, x: i32, y: i32) -> Property {
    (*b"clap", [width, 1, height, 1, x, 1, y, 1].map(i32::to_be_bytes).concat())
}

pub fn auxiliary(name: &str) -> Property {
    (*b"auxC", [&[0; 4], name.as_bytes(), &[0]].concat())
}

fn grid(columns: usize, rows: usize, width: usize, height: usize) -> Vec<u8> {
    [vec![0, 0, (rows - 1) as u8, (columns - 1) as u8], number(width, 2), number(height, 2)].concat()
}

pub fn single(width: usize, height: usize, transforms: &[Property]) -> Writer {
    let configuration = (*b"hvcC", vec![1; 23]);
    let properties = [&[size(width, height), configuration], transforms].concat();
    let item = Item { properties: (1..=properties.len() as u8).collect(), ..Item::default() };
    Writer {
        major: *b"heic",
        compatible: vec![*b"mif1", *b"heic"],
        primary: 1,
        items: vec![item],
        properties,
        references: Vec::new(),
        more_associations: Vec::new(),
        more_boxes: Vec::new(),
    }
}

pub fn photo(transforms: &[Property]) -> Writer {
    single(96, 64, transforms)
}

pub fn tiles(columns: usize, rows: usize, width: usize, height: usize, side: usize) -> Writer {
    let mut writer = single(side, side, &[size(width, height)]);
    let count = columns * rows;
    writer.items = vec![Item { properties: vec![1, 2], is_hidden: true, ..Item::default() }; count];
    let data = grid(columns, rows, width, height);
    writer.items.push(Item { kind: *b"grid", data, properties: vec![3], is_in_data: true, ..Item::default() });
    writer.primary = count + 1;
    writer.references = vec![(*b"dimg", count + 1, (1..=count).collect())];
    writer
}

impl Writer {
    pub fn written(&self) -> Vec<u8> {
        let brands = atom(b"ftyp", &[&self.major, &[0; 4], self.compatible.as_flattened()].concat());
        let data = |is_inside: bool| -> Vec<u8> {
            self.items.iter().filter(|item| item.is_in_data == is_inside).flat_map(|item| item.data.clone()).collect()
        };
        let start = brands.len() + self.meta(0, &data(true)).len() + 8;
        [brands, self.meta(start, &data(true)), atom(b"mdat", &data(false))].concat()
    }

    fn meta(&self, start: usize, inside: &[u8]) -> Vec<u8> {
        let (mut file, mut data) = (start, 0);
        let (mut places, mut entries, mut links) = (Vec::new(), Vec::new(), Vec::new());
        for (id, item) in (1..).zip(&self.items) {
            let next = if item.is_in_data { &mut data } else { &mut file };
            let method = item.method.unwrap_or(usize::from(item.is_in_data));
            for value in [id, method, item.external, 1] {
                places.extend(number(value, 2));
            }
            places.extend(number(item.offset.unwrap_or(*next), 4));
            places.extend(number(item.data.len(), 4));
            *next += item.data.len();
            let entry = [&number(id, 2), &number(item.protection, 2), &item.kind[..], &[0]].concat();
            entries.extend(full(b"infe", 2, usize::from(item.is_hidden), &entry));
            links.extend(number(id, 2));
            links.push(item.properties.len() as u8);
            links.extend(item.properties.iter().map(|at| at | u8::from(item.essential.contains(at)) << 7));
        }
        let references = self.references.iter().flat_map(|(kind, from, to)| {
            let targets = to.iter().flat_map(|&id| number(id, 2)).collect();
            atom(kind, &[number(*from, 2), number(to.len(), 2), targets].concat())
        });
        let properties: Vec<u8> = self.properties.iter().flat_map(|(kind, body)| atom(kind, body)).collect();
        let count = self.items.len();
        let associations = full(b"ipma", 0, 0, &[number(count, 4), links].concat());
        let body = [
            full(b"hdlr", 0, 0, &[&[0; 4][..], b"pict", &[0; 13]].concat()),
            full(b"pitm", 0, 0, &number(self.primary, 2)),
            full(b"iinf", 0, 0, &[number(count, 2), entries].concat()),
            full(b"iref", 0, 0, &references.collect::<Vec<u8>>()),
            atom(b"iprp", &[&atom(b"ipco", &properties), &associations, &self.more_associations[..]].concat()),
            atom(b"idat", inside),
            full(b"iloc", 1, 0, &[vec![0x44, 0], number(count, 2), places].concat()),
            self.more_boxes.clone(),
        ];
        full(b"meta", 0, 0, &body.concat())
    }
}

use crate::cases::Case;
use telegram_export_text::{
    Account, ChatEntry, Colors, ExportName, IndexPage, InfoRow, JsonText, LengthUnit, ListEntry, Marks, MenuItem, Node,
    Profile, Story, Template, chats_page, escape, index_page, list_page, profile_page, script, stories_page, style,
    userpic,
};

const UNITS: [LengthUnit; 3] = [LengthUnit::Bytes, LengthUnit::DecomposedUtf16, LengthUnit::Windows];
const SUFFIXES: [&str; 5] = ["", "_2", "_10", "_999", "é\u{301}."];

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn number(&mut self) -> i64 {
        let (number, rest) = self.0.split_first_chunk().unwrap();
        self.0 = rest;
        i64::from_le_bytes(*number)
    }

    fn maybe(&mut self) -> Option<&'a str> {
        let length = usize::try_from(self.number()).ok()?;
        let (text, rest) = self.0.split_at(length);
        self.0 = rest;
        Some(std::str::from_utf8(text).unwrap())
    }

    fn text(&mut self) -> &'a str {
        self.maybe().unwrap()
    }

    fn many<T>(&mut self, mut read: impl FnMut(&mut Self) -> T) -> Vec<T> {
        (0..self.number()).map(|_| read(self)).collect()
    }

    fn nodes(&mut self) -> Vec<Node<'a>> {
        self.many(|reader| match reader.number() {
            0 => Node::Null,
            1 => Node::Bool(reader.number() != 0),
            2 => Node::Integer(reader.number()),
            3 => Node::Number(f64::from_bits(reader.number() as u64)),
            4 => Node::Text(reader.text()),
            5 => Node::List(reader.number() as usize),
            _ => Node::Object(reader.number() as usize),
        })
    }
}

fn list(entries: &[(ListEntry<'_>, Vec<&str>)], write: impl FnOnce(&[ListEntry]) -> Vec<u8>) -> Vec<u8> {
    write(&entries.iter().map(|(entry, info)| ListEntry { info, ..*entry }).collect::<Vec<_>>())
}

fn entries<'a>(reader: &mut Reader<'a>) -> Vec<(ListEntry<'a>, Vec<&'a str>)> {
    reader.many(|reader| {
        let entry = ListEntry {
            color_index: reader.number(),
            initials: reader.text(),
            title: reader.text(),
            subtitle: reader.maybe(),
            info: &[],
            href: reader.maybe(),
            photo: reader.maybe(),
        };
        (entry, reader.many(Reader::text))
    })
}

fn json(reader: &mut Reader) -> Vec<u8> {
    let mut json = JsonText::new(reader.text());
    let mut out = Vec::new();
    for _ in 0..reader.number() {
        match reader.number() {
            0 => json.section(reader.text(), &reader.nodes()),
            1 => json.begin_chats(reader.text()),
            2 => json.begin_chat(reader.text(), reader.text(), reader.number()),
            3 => json.message(&reader.nodes()),
            4 => json.end_chat(),
            _ => json.end_chats(),
        }
        out.extend_from_slice(json.bytes());
        json.clear();
    }
    json.finish();
    out.extend_from_slice(json.bytes());
    out
}

fn names(name: &ExportName, out: &mut Vec<u8>) {
    let mut add = |name: String| {
        out.extend_from_slice(name.as_bytes());
        out.push(0);
    };
    for unit in UNITS {
        SUFFIXES.iter().for_each(|suffix| add(name.component(unit, suffix)));
        name.names(unit).take(11).for_each(&mut add);
        add(name.neutral().component(unit, ""));
    }
    add(name.fits_everywhere().to_string());
}

fn letters(start: u32, end: u32) -> Vec<u8> {
    let mut out = Vec::new();
    for letters in (start..end).filter_map(char::from_u32).collect::<Vec<_>>().chunks(16) {
        for letter in letters {
            for name in [format!("{letter}ON"), format!("COM{letter}.{letter}"), format!("a.{letter}b{letter}.")] {
                out.extend(ExportName::file(&name, "", "").component(LengthUnit::Windows, "").bytes());
            }
        }
        let stem: String = letters.iter().flat_map(|&letter| ['x', letter]).collect();
        let name = ExportName::file(&(stem.repeat(9) + ".pdf"), "1_", "");
        UNITS.iter().for_each(|&unit| out.extend(name.component(unit, "").bytes()));
    }
    out
}

pub fn answer(case: &Case) -> Vec<u8> {
    let reader = &mut Reader(&case.0);
    match reader.number() {
        0 => {
            let text = reader.text();
            let all = [Marks::Page, Marks::Lines, Marks::Rich, Marks::Attribute, Marks::Path, Marks::Script];
            all.map(|marks| escape(text, marks)).concat()
        }
        1 => userpic(reader.number(), reader.text(), reader.maybe(), reader.number() as u32),
        2 if reader.number() == 0 => [&style(None), script().as_bytes()].concat(),
        2 => style(Some(&Colors {
            background: reader.text(),
            text: reader.text(),
            secondary_text: reader.text(),
            accent: reader.text(),
            link: reader.text(),
            surface: reader.text(),
            border: reader.text(),
        })),
        3 => {
            let template = Template::ALL[reader.number() as usize];
            let fields = reader.many(|reader| (reader.text(), reader.text().as_bytes()));
            template.render(&fields).unwrap_or_else(|| b"no field".into())
        }
        4 => {
            let title = reader.text();
            let account = reader.maybe().map(|name| Account {
                name,
                photo: reader.maybe(),
                color_index: reader.number(),
                initials: reader.text(),
            });
            let menu =
                reader.many(|reader| MenuItem { title: reader.text(), counter: reader.maybe(), href: reader.text() });
            let chats_header = reader.maybe();
            let menu = &menu;
            list(&entries(reader), |chats| index_page(&IndexPage { title, account, menu, chats_header, chats }))
        }
        5 => profile_page(&Profile {
            title: reader.text(),
            color_index: reader.number(),
            initials: reader.text(),
            photos: &reader.many(Reader::text),
            rows: &reader.many(|reader| InfoRow { label: reader.text(), value: reader.text() }),
        }),
        6 => {
            let (title, about) = (reader.text(), reader.maybe());
            list(&entries(reader), |entries| list_page(title, about, entries))
        }
        7 => {
            let (title, about) = (reader.text(), reader.maybe());
            let stories = reader.many(|reader| Story {
                media: reader.maybe(),
                thumbnail: reader.maybe(),
                is_video: reader.number() != 0,
                caption: reader.text(),
                date: reader.text(),
                color_index: reader.number(),
            });
            stories_page(title, about, &stories)
        }
        8 => {
            let title = reader.text();
            let chats = reader.many(|reader| ChatEntry {
                color_index: reader.number(),
                initials: reader.text(),
                title: reader.text(),
                subtitle: reader.maybe(),
                href: reader.text(),
                photo: reader.maybe(),
            });
            chats_page(title, &chats)
        }
        9 => json(reader),
        10 => {
            let mut out = Vec::new();
            let (name, prefix, extension) = (reader.text(), reader.text(), reader.text());
            names(&ExportName::file(name, prefix, extension), &mut out);
            names(&ExportName::folder(name, prefix), &mut out);
            out
        }
        _ => letters(reader.number() as u32, reader.number() as u32),
    }
}

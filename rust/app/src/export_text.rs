use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_export_text::{
    Account, ChatEntry, Colors, ExportName, IndexPage, InfoRow, JsonText, LengthUnit, ListEntry,
    MenuItem, Node, Profile, Story, chats_page, index_page, list_page, profile_page,
    script as page_script, stories_page, style as page_style,
};

loom_bridge::border! {
    answer telegram_export_name = name;
    answer telegram_export_style = style;
    answer telegram_export_script = script;
    answer telegram_export_overview = overview;
    answer telegram_export_json_open = json_open;
    answer telegram_export_json_write = json_write;
}

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (bytes, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*bytes)
    }

    fn flag(&mut self) -> Option<bool> {
        match self.take()? {
            [0] => Some(false),
            [1] => Some(true),
            _ => None,
        }
    }

    fn count(&mut self) -> Option<usize> {
        usize::try_from(u32::from_le_bytes(self.take()?)).ok()
    }

    fn long(&mut self) -> Option<i64> {
        Some(i64::from_le_bytes(self.take()?))
    }

    fn text(&mut self) -> Option<&'a str> {
        let count = self.count()?;
        let (text, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        std::str::from_utf8(text).ok()
    }

    fn maybe(&mut self) -> Option<Option<&'a str>> {
        Some(if self.flag()? {
            Some(self.text()?)
        } else {
            None
        })
    }

    fn list<T>(&mut self, mut read: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let count = self.count()?;
        let mut list = Vec::new();
        for _ in 0..count {
            list.push(read(self)?);
        }
        Some(list)
    }

    fn end<T>(&self, value: T) -> Option<T> {
        self.0.is_empty().then_some(value)
    }
}

fn read<'a, T>(input: &'a [u8], read: impl FnOnce(&mut Input<'a>) -> Option<T>) -> Option<T> {
    let mut input = Input(input);
    let value = read(&mut input)?;
    input.end(value)
}

fn name(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        read(input, |input| {
            let [unit, is_folder, is_neutral] = input.take()?;
            let (name, prefix, extension) = (input.text()?, input.text()?, input.text()?);
            let mut name = match is_folder {
                0 => ExportName::file(name, prefix, extension),
                _ => ExportName::folder(name, prefix),
            };
            if is_neutral != 0 {
                name = name.neutral();
            }
            let unit = match unit {
                0 => LengthUnit::Bytes,
                1 => LengthUnit::DecomposedUtf16,
                2 => LengthUnit::Windows,
                3 if name.fits_everywhere() => LengthUnit::Bytes,
                _ => return None,
            };
            Some(name.component(unit, input.text()?).into_bytes())
        })
    })
}

fn style(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.is_empty() {
            return Some(page_style(None));
        }
        let colors = read(input, |input| {
            Some(Colors {
                background: input.text()?,
                text: input.text()?,
                secondary_text: input.text()?,
                accent: input.text()?,
                link: input.text()?,
                surface: input.text()?,
                border: input.text()?,
            })
        })?;
        Some(page_style(Some(&colors)))
    })
}

fn script(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(page_script().into()))
}

struct Entry<'a> {
    entry: ListEntry<'a>,
    info: Vec<&'a str>,
}

fn entry<'a>(input: &mut Input<'a>) -> Option<Entry<'a>> {
    let entry = ListEntry {
        color_index: input.long()?,
        initials: input.text()?,
        title: input.text()?,
        subtitle: input.maybe()?,
        info: &[],
        href: input.maybe()?,
        photo: input.maybe()?,
    };
    Some(Entry {
        entry,
        info: input.list(Input::text)?,
    })
}

fn entries<'a>(read: &'a [Entry]) -> Vec<ListEntry<'a>> {
    read.iter()
        .map(|read| ListEntry {
            info: &read.info,
            ..read.entry
        })
        .collect()
}

fn overview(kind: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        read(input, |input| {
            let title = input.text()?;
            Some(match kind {
                0 => {
                    let account = Account {
                        name: input.text()?,
                        photo: input.maybe()?,
                        color_index: input.long()?,
                        initials: input.text()?,
                    };
                    let menu = input.list(|input| {
                        Some(MenuItem {
                            title: input.text()?,
                            counter: input.maybe()?,
                            href: input.text()?,
                        })
                    })?;
                    let chats_header = input.maybe()?;
                    let chats = input.list(entry)?;
                    let chats = entries(&chats);
                    index_page(&IndexPage {
                        title,
                        account: Some(account),
                        menu: &menu,
                        chats_header,
                        chats: &chats,
                    })
                }
                1 => {
                    let (color_index, initials) = (input.long()?, input.text()?);
                    let photos = input.list(Input::text)?;
                    let rows = input.list(|input| {
                        Some(InfoRow {
                            label: input.text()?,
                            value: input.text()?,
                        })
                    })?;
                    profile_page(&Profile {
                        title,
                        color_index,
                        initials,
                        photos: &photos,
                        rows: &rows,
                    })
                }
                2 => {
                    let about = input.maybe()?;
                    list_page(title, about, &entries(&input.list(entry)?))
                }
                3 => {
                    let about = input.maybe()?;
                    let stories = input.list(|input| {
                        Some(Story {
                            media: input.maybe()?,
                            thumbnail: input.maybe()?,
                            is_video: input.flag()?,
                            caption: input.text()?,
                            date: input.text()?,
                            color_index: input.long()?,
                        })
                    })?;
                    stories_page(title, about, &stories)
                }
                4 => {
                    let chats = input.list(|input| {
                        Some(ChatEntry {
                            color_index: input.long()?,
                            initials: input.text()?,
                            title: input.text()?,
                            subtitle: input.maybe()?,
                            href: input.text()?,
                            photo: input.maybe()?,
                        })
                    })?;
                    chats_page(title, &chats)
                }
                _ => return None,
            })
        })
    })
}

fn json_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &Mutex<JsonText>| 0,
        || Some(JsonText::new(std::str::from_utf8(input).ok()?).into()),
    )
}

fn value<'a>(input: &mut Input<'a>, nodes: &mut Vec<Node<'a>>) -> Option<()> {
    nodes.clear();
    let mut missing = 1usize;
    while missing > 0 {
        let node = match input.take()? {
            [0] => Node::Null,
            [1] => Node::Bool(false),
            [2] => Node::Bool(true),
            [3] => Node::Integer(input.long()?),
            [4] => Node::Number(f64::from_le_bytes(input.take()?)),
            [5] => Node::Text(input.text()?),
            [6] => Node::List(input.count()?),
            [7] => Node::Object(input.count()?),
            _ => return None,
        };
        let inside = match node {
            Node::List(count) => count,
            Node::Object(count) => count.checked_mul(2)?,
            _ => 0,
        };
        missing = (missing - 1).checked_add(inside)?;
        nodes.push(node);
    }
    Some(())
}

fn json_write(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = find::<Mutex<JsonText>>(id)?;
        let mut text = text.lock().unwrap_or_else(PoisonError::into_inner);
        let mut input = Input(input);
        let mut nodes = Vec::new();
        while !input.0.is_empty() {
            match input.take()? {
                [0] => {
                    let name = input.text()?;
                    value(&mut input, &mut nodes)?;
                    text.section(name, &nodes);
                }
                [1] => text.begin_chats(input.text()?),
                [2] => text.begin_chat(input.text()?, input.text()?, input.long()?),
                [3] => {
                    value(&mut input, &mut nodes)?;
                    text.message(&nodes);
                }
                [4] => text.end_chat(),
                [5] => text.end_chats(),
                [6] => text.finish(),
                _ => return None,
            }
        }
        let out = text.bytes().to_vec();
        text.clear();
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answered(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    fn text(answer: LoomBridgeAnswer) -> Option<String> {
        let kept = find::<Vec<u8>>(answered(answer)?)?;
        String::from_utf8(kept.to_vec()).ok()
    }

    fn texts(start: &[u8], texts: &[&str]) -> Vec<u8> {
        let mut out = start.to_vec();
        for text in texts {
            out.extend_from_slice(&(text.len() as u32).to_le_bytes());
            out.extend_from_slice(text.as_bytes());
        }
        out
    }

    #[test]
    fn a_name_asks_for_the_volume_only_when_it_is_long() {
        let long = "ж".repeat(200);
        let ask = |unit, name: &str, suffix| text(name_of(unit, name, suffix));
        assert_eq!(ask(3, "a/b", "_2").as_deref(), Some("7_a_b_2.pdf"));
        assert_eq!(ask(3, &long, ""), None);
        assert_eq!(ask(0, &long, "_2").map(|name| name.len()), Some(254));
        assert_eq!(ask(4, "a", ""), None);
    }

    fn name_of(unit: u8, given: &str, suffix: &str) -> LoomBridgeAnswer {
        name(0, &texts(&[unit, 0, 0], &[given, "7_", "pdf", suffix]))
    }

    #[test]
    fn json_goes_on_where_the_last_piece_ended() {
        let id = answered(json_open(0, b"a")).unwrap();
        assert_eq!(text(json_write(id, &[])).unwrap(), "{\n\"about\": \"a\"");
        let mut piece = texts(&[1], &["b"]);
        piece.extend(texts(&[2], &["c", "d"]));
        piece.extend_from_slice(&5i64.to_le_bytes());
        piece.extend_from_slice(&[3, 7, 1, 0, 0, 0]);
        piece.extend(texts(&[5], &["id"]));
        piece.push(2);
        assert!(
            text(json_write(id, &piece))
                .unwrap()
                .ends_with("{\n  \"id\" : true\n}")
        );
        assert_eq!(text(json_write(id, &[4, 6])).unwrap(), "]\n}\n]\n}\n}\n");
        for broken in [
            &[7][..],
            &[3],
            &[3, 8],
            &[3, 7, 255, 255, 255, 255],
            &[0, 9, 0, 0, 0],
        ] {
            assert_eq!(text(json_write(id, broken)), None);
        }
        assert_eq!(text(json_write(u64::MAX, &[4])), None);
    }

    #[test]
    fn pages_and_styles_refuse_a_broken_packet() {
        let list = [&texts(&[], &["A <"])[..], &[0, 0, 0, 0, 0]].concat();
        assert!(
            text(overview(2, &list))
                .unwrap()
                .contains("<title>A &lt;</title>")
        );
        for end in 0..list.len() {
            assert_eq!(text(overview(2, &list[..end])), None);
        }
        assert_eq!(text(overview(5, &list)), None);
        assert_eq!(text(overview(2, &[&list[..], &[0]].concat())), None);
        assert_eq!(text(style(0, &[1])), None);
        let colors = texts(&[], &["#1", "#2", "#3", "#4", "#5", "#6", "#7"]);
        assert!(
            text(style(0, &colors))
                .unwrap()
                .contains("background-color: #1")
        );
        assert!(!text(script(0, &[])).unwrap().is_empty());
    }
}

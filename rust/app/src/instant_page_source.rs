use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::fmt::Write;
use telegram_instant_page_source::*;

border! {
    answer telegram_instant_page_source = source;
}

const STYLES: [Style; 10] = [
    Style::Card,
    Style::Bold,
    Style::Italic,
    Style::Underline,
    Style::Strike,
    Style::Fixed,
    Style::Marked,
    Style::Subscript,
    Style::Superscript,
    Style::Spoiler,
];

struct Reader<'a> {
    rest: &'a [u8],
    depth: usize,
}

impl<'a> Reader<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, tail) = self.rest.split_first_chunk()?;
        self.rest = tail;
        Some(*head)
    }

    fn u8(&mut self) -> Option<u8> {
        self.take().map(u8::from_le_bytes)
    }

    fn bool(&mut self) -> Option<bool> {
        match self.u8()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn i32(&mut self) -> Option<i32> {
        self.take().map(i32::from_le_bytes)
    }

    fn u32(&mut self) -> Option<u32> {
        self.take().map(u32::from_le_bytes)
    }

    fn i64(&mut self) -> Option<i64> {
        self.take().map(i64::from_le_bytes)
    }

    fn f64(&mut self) -> Option<f64> {
        self.take().map(f64::from_le_bytes)
    }

    fn str(&mut self) -> Option<&'a str> {
        let count = self.u32()?.try_into().ok()?;
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        str::from_utf8(head).ok()
    }

    fn optional<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.bool()? { read(self).map(Some) } else { Some(None) }
    }

    fn list<T>(&mut self, mut read: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let count = self.u32()?.try_into().ok()?;
        if count > self.rest.len() {
            return None;
        }
        let mut items = Vec::with_capacity(count);
        for _ in 0..count {
            items.push(read(self)?);
        }
        Some(items)
    }

    fn deeper<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        if self.depth > MAXIMUM_DEPTH {
            return None;
        }
        self.depth += 1;
        let value = read(self);
        self.depth -= 1;
        value
    }

    fn size(&mut self) -> Option<Size> {
        Some((self.i32()?, self.i32()?))
    }

    fn inner(&mut self) -> Option<Box<Text<'a>>> {
        self.deeper(Self::text).map(Box::new)
    }

    fn text(&mut self) -> Option<Text<'a>> {
        Some(match self.u8()? {
            0 => Text::Empty,
            1 => Text::Plain(self.str()?),
            2 => Text::Parts(self.deeper(|reader| reader.list(Self::text))?),
            3 => {
                let link = Link {
                    misnamed: self.bool()?,
                    contact: self.bool()?,
                    partial: self.bool()?,
                    target: self.str()?,
                    webpage_id: self.str()?,
                };
                Text::Link(link, self.inner()?)
            }
            4 => Text::Anchor(self.str()?, self.inner()?),
            5 => Text::Button(self.inner()?),
            6 => Text::Emoji(self.i64()?, self.str()?),
            7 => Text::Formula(self.str()?),
            8 => Text::Image(self.str()?),
            kind => Text::Styled(*STYLES.get(usize::from(kind).checked_sub(10)?)?, self.inner()?),
        })
    }

    fn caption(&mut self) -> Option<Caption<'a>> {
        Some(Caption { text: self.text()?, credit: self.text()? })
    }

    fn token(&mut self) -> Option<Token<'a>> {
        Some(Token { offset: self.u32()?, length: self.u32()?, kind: self.str()? })
    }

    fn item(&mut self) -> Option<Item<'a>> {
        let kind = self.u8()?;
        if kind == 0 {
            return Some(Item { number: "", checked: None, body: ItemBody::Unknown });
        }
        Some(Item {
            number: self.str()?,
            checked: self.optional(Self::bool)?,
            body: match kind {
                1 => ItemBody::Text(self.text()?),
                2 => ItemBody::Blocks(self.blocks()?),
                _ => return None,
            },
        })
    }

    fn article(&mut self) -> Option<Article<'a>> {
        Some(Article {
            photo: self.optional(Self::u32)?,
            title: self.str()?,
            description: self.str()?,
            author: self.optional(Self::str)?,
            date: self.optional(Self::i32)?,
            url: self.str()?,
            webpage_id: self.str()?,
        })
    }

    fn blocks(&mut self) -> Option<Vec<Block<'a>>> {
        self.deeper(|reader| reader.list(Self::block))
    }

    fn block(&mut self) -> Option<Block<'a>> {
        Some(match self.u8()? {
            0 => Block::Unsupported,
            1 => Block::Cover(Box::new(self.deeper(Self::block)?)),
            2 => Block::Text(Paragraph::Title, self.text()?),
            3 => Block::Text(Paragraph::Subtitle, self.text()?),
            4 => Block::Text(Paragraph::Kicker, self.text()?),
            5 => Block::Text(Paragraph::Header, self.text()?),
            6 => Block::Text(Paragraph::Subheader, self.text()?),
            7 => Block::Text(Paragraph::Body, self.text()?),
            8 => Block::Text(Paragraph::Footer, self.text()?),
            9 => Block::Text(Paragraph::Heading(self.i32()?), self.text()?),
            10 => Block::Author(self.text()?, self.i32()?),
            11 => Block::Code {
                text: self.text()?,
                language: self.str()?,
                tokens: self.optional(|reader| reader.list(Self::token))?,
            },
            12 => Block::Divider,
            13 => Block::Anchor(self.str()?),
            14 => Block::List { ordered: self.bool()?, items: self.list(Self::item)? },
            15 => Block::Quote { children: self.blocks()?, caption: self.text()?, collapsed: self.bool()? },
            16 => Block::PullQuote(self.text()?, self.text()?),
            17 => Block::Details { title: self.text()?, children: self.blocks()?, expanded: self.bool()? },
            18 => Block::Related(self.text()?, self.list(Self::article)?),
            19 => Block::Post {
                avatar: self.optional(Self::u32)?,
                author: self.str()?,
                date: self.i32()?,
                children: self.blocks()?,
                caption: self.caption()?,
            },
            20 => Block::Image {
                drawing: self.optional(Self::u32)??,
                picture: self.u32()?,
                size: self.size()?,
                url: self.optional(Self::str)?,
                webpage_id: self.str()?,
                caption: self.caption()?,
            },
            21 => Block::Video {
                drawing: self.u32()?,
                picture: self.u32()?,
                size: self.optional(Self::size)?,
                file: self.i64()?,
                autoplay: self.bool()?,
                caption: self.caption()?,
            },
            22 => Block::Collage(self.blocks()?, self.caption()?),
            23 => Block::Slideshow(self.blocks()?, self.caption()?),
            24 => Block::Audio {
                picture: self.u32()?,
                file: self.str()?,
                music: self.bool()?,
                title: self.str()?,
                performer: self.str()?,
                caption: self.caption()?,
            },
            25 => Block::Map {
                drawing: self.u32()?,
                latitude: self.f64()?,
                longitude: self.f64()?,
                size: self.size()?,
                caption: self.caption()?,
            },
            26 => Block::Embed {
                embed: self.u32()?,
                cover: self.optional(Self::u32)?,
                url: self.optional(Self::str)?,
                size: self.optional(Self::size)?,
                stretch: self.bool()?,
                blocked: self.bool()?,
                caption: self.caption()?,
            },
            27 => Block::Table { table: self.u32()?, title: self.text()?, cells: self.list(Self::text)? },
            _ => return None,
        })
    }
}

fn write_text(text: &str, out: &mut String) {
    let is_plain = |byte: u8| (byte >= b' ') & (byte != b'"') & (byte != b'\\');
    out.push('"');
    if text.bytes().fold(true, |plain, byte| plain & is_plain(byte)) {
        out.push_str(text);
    } else {
        for letter in text.chars() {
            if letter.is_ascii() && !is_plain(letter as u8) {
                let _ = write!(out, "\\u{:04x}", letter as u32);
            } else {
                out.push(letter);
            }
        }
    }
    out.push('"');
}

fn write_all<T>(items: impl IntoIterator<Item = T>, out: &mut String, mut write: impl FnMut(T, &mut String)) {
    for (index, item) in items.into_iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        write(item, out);
    }
}

fn write_value(value: &mut Value, out: &mut String) {
    if out.len() > MAXIMUM_BYTES {
        return;
    }
    let _ = match value {
        Value::Bool(value) => out.write_str(if *value { "true" } else { "false" }),
        Value::Int(value) => write!(out, "{value}"),
        Value::Double(value) if value.is_finite() => write!(out, "{value:?}"),
        Value::Null | Value::Double(_) => out.write_str("null"),
        Value::String(text) => {
            write_text(text, out);
            Ok(())
        }
        Value::List(items) => {
            out.push('[');
            write_all(items, out, write_value);
            out.write_char(']')
        }
        Value::Record(fields) => {
            fields.0.sort_unstable_by_key(|(key, _)| *key);
            out.push('{');
            write_all(&mut fields.0, out, |(key, value), out| {
                write_text(key, out);
                out.push(':');
                write_value(value, out);
            });
            out.write_char('}')
        }
    };
}

fn source(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut reader = Reader { rest: input, depth: 0 };
        let blocks = reader.blocks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        let Value::Record(page) = document(&blocks).ok()? else {
            return None;
        };
        let parts = page.0.into_iter().map(|(_, part)| part).collect();
        let mut out = String::new();
        write_value(&mut Value::List(parts), &mut out);
        (out.len() <= MAXIMUM_BYTES).then(|| out.into_bytes())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn given(input: &[u8]) -> Option<String> {
        let text = format!("{:?}", source(0, input));
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        find::<Vec<u8>>(id).map(|bytes| String::from_utf8(bytes.to_vec()).unwrap())
    }

    fn n(number: i32) -> Vec<u8> {
        number.to_le_bytes().into()
    }

    fn s(text: &str) -> Vec<u8> {
        [n(text.len() as i32), text.into()].concat()
    }

    fn t(text: &str) -> Vec<u8> {
        [vec![1], s(text)].concat()
    }

    fn kind(kind: u8, parts: &[Vec<u8>]) -> Vec<u8> {
        [vec![kind], parts.concat()].concat()
    }

    fn some(value: Vec<u8>) -> Vec<u8> {
        [vec![1], value].concat()
    }

    fn texts() -> Vec<(Vec<u8>, Text<'static>)> {
        let link = |misnamed, contact, partial| {
            let link = Link { target: "to", webpage_id: "1:2", misnamed, contact, partial };
            (
                kind(3, &[vec![misnamed.into(), contact.into(), partial.into()], s("to"), s("1:2"), t("a")]),
                Text::Link(link, Box::new(Text::Plain("a"))),
            )
        };
        let mut texts = vec![
            (vec![0], Text::Empty),
            (t("é\"\n"), Text::Plain("é\"\n")),
            (kind(2, &[n(2), t("a"), t("b")]), Text::Parts(vec![Text::Plain("a"), Text::Plain("b")])),
            link(true, false, false),
            link(false, true, false),
            link(false, false, true),
            (kind(4, &[s("mark"), t("a")]), Text::Anchor("mark", Box::new(Text::Plain("a")))),
            (kind(5, &[t("a")]), Text::Button(Box::new(Text::Plain("a")))),
            (kind(6, &[(-7i64).to_le_bytes().into(), s("alt")]), Text::Emoji(-7, "alt")),
            (kind(7, &[s("x^2")]), Text::Formula("x^2")),
            (kind(8, &[s("y^2")]), Text::Image("y^2")),
        ];
        use Style::*;
        let styles = [Card, Bold, Italic, Underline, Strike, Fixed, Marked, Subscript, Superscript, Spoiler];
        texts.extend(
            (10..)
                .zip(styles)
                .map(|(code, style)| (kind(code, &[t("a")]), Text::Styled(style, Box::new(Text::Plain("a"))))),
        );
        texts
    }

    fn blocks() -> Vec<(Vec<u8>, Block<'static>)> {
        use Paragraph::*;
        let caption = || [t("text"), t("credit")].concat();
        let read = || Caption { text: Text::Plain("text"), credit: Text::Plain("credit") };
        let inner = || [n(1), vec![12]].concat();
        let item = |checked, body| Item { number: "3", checked, body };
        let article = |filled: bool| Article {
            photo: filled.then_some(5),
            title: "a",
            description: "b",
            author: filled.then_some("c"),
            date: filled.then_some(-6),
            url: "d",
            webpage_id: "1:2",
        };
        let video = |size, autoplay| Block::Video { drawing: 1, picture: 2, size, file: -7, autoplay, caption: read() };
        let audio =
            |music| Block::Audio { picture: 2, file: "1:7", music, title: "a", performer: "b", caption: read() };
        let embed = |cover, url, size, stretch| Block::Embed {
            embed: 1,
            cover,
            url,
            size,
            stretch,
            blocked: !stretch,
            caption: read(),
        };
        let image =
            |url| Block::Image { drawing: 1, picture: 2, size: (3, -4), url, webpage_id: "1:2", caption: read() };
        let code = |tokens| Block::Code { text: Text::Plain("a"), language: "swift", tokens };
        let post =
            |avatar| Block::Post { avatar, author: "a", date: -5, children: vec![Block::Divider], caption: read() };
        let mut blocks = vec![
            (vec![0], Block::Unsupported),
            (vec![1, 12], Block::Cover(Box::new(Block::Divider))),
            (kind(9, &[n(-2), t("a")]), Block::Text(Heading(-2), Text::Plain("a"))),
            (kind(10, &[t("a"), n(-5)]), Block::Author(Text::Plain("a"), -5)),
            (kind(11, &[t("a"), s("swift"), vec![0]]), code(None)),
            (
                kind(11, &[t("a"), s("swift"), some(n(1)), n(2), n(3), s("key")]),
                code(Some(vec![Token { offset: 2, length: 3, kind: "key" }])),
            ),
            (vec![12], Block::Divider),
            (kind(13, &[s("mark")]), Block::Anchor("mark")),
            (
                kind(14, &[vec![1], n(3), vec![0, 1], s("3"), vec![1, 0], t("a"), vec![2], s("3"), vec![0], inner()]),
                Block::List {
                    ordered: true,
                    items: vec![
                        Item { number: "", checked: None, body: ItemBody::Unknown },
                        item(Some(false), ItemBody::Text(Text::Plain("a"))),
                        item(None, ItemBody::Blocks(vec![Block::Divider])),
                    ],
                },
            ),
            (
                kind(14, &[vec![0], n(1), vec![1], s("3"), vec![1, 1], t("a")]),
                Block::List { ordered: false, items: vec![item(Some(true), ItemBody::Text(Text::Plain("a")))] },
            ),
            (kind(16, &[t("a"), t("b")]), Block::PullQuote(Text::Plain("a"), Text::Plain("b"))),
            (
                kind(
                    18,
                    &[
                        t("a"),
                        n(2),
                        some(n(5)),
                        s("a"),
                        s("b"),
                        some(s("c")),
                        some(n(-6)),
                        s("d"),
                        s("1:2"),
                        vec![0],
                        s("a"),
                        s("b"),
                        vec![0, 0],
                        s("d"),
                        s("1:2"),
                    ],
                ),
                Block::Related(Text::Plain("a"), vec![article(true), article(false)]),
            ),
            (kind(19, &[some(n(4)), s("a"), n(-5), inner(), caption()]), post(Some(4))),
            (kind(19, &[vec![0], s("a"), n(-5), inner(), caption()]), post(None)),
            (kind(20, &[some(n(1)), n(2), n(3), n(-4), some(s("to")), s("1:2"), caption()]), image(Some("to"))),
            (kind(20, &[some(n(1)), n(2), n(3), n(-4), vec![0], s("1:2"), caption()]), image(None)),
            (
                kind(21, &[n(1), n(2), some(n(3)), n(-4), (-7i64).to_le_bytes().into(), vec![1], caption()]),
                video(Some((3, -4)), true),
            ),
            (kind(21, &[n(1), n(2), vec![0], (-7i64).to_le_bytes().into(), vec![0], caption()]), video(None, false)),
            (kind(22, &[inner(), caption()]), Block::Collage(vec![Block::Divider], read())),
            (kind(23, &[inner(), caption()]), Block::Slideshow(vec![Block::Divider], read())),
            (kind(24, &[n(2), s("1:7"), vec![1], s("a"), s("b"), caption()]), audio(true)),
            (kind(24, &[n(2), s("1:7"), vec![0], s("a"), s("b"), caption()]), audio(false)),
            (
                kind(
                    25,
                    &[n(1), 25.25f64.to_le_bytes().into(), (-0.1f64).to_le_bytes().into(), n(3), n(-4), caption()],
                ),
                Block::Map { drawing: 1, latitude: 25.25, longitude: -0.1, size: (3, -4), caption: read() },
            ),
            (
                kind(26, &[n(1), some(n(2)), some(s("to")), some(n(3)), n(-4), vec![1, 0], caption()]),
                embed(Some(2), Some("to"), Some((3, -4)), true),
            ),
            (kind(26, &[n(1), vec![0, 0, 0, 0, 1], caption()]), embed(None, None, None, false)),
            (
                kind(27, &[n(1), t("a"), n(2), vec![0], t("b")]),
                Block::Table { table: 1, title: Text::Plain("a"), cells: vec![Text::Empty, Text::Plain("b")] },
            ),
        ];
        let paragraphs = [Title, Subtitle, Kicker, Header, Subheader, Body, Footer];
        blocks.extend(
            (2..)
                .zip(paragraphs)
                .map(|(code, paragraph)| (kind(code, &[t("a")]), Block::Text(paragraph, Text::Plain("a")))),
        );
        for open in [false, true] {
            blocks.push((
                kind(15, &[inner(), t("a"), vec![open.into()]]),
                Block::Quote { children: vec![Block::Divider], caption: Text::Plain("a"), collapsed: open },
            ));
            blocks.push((
                kind(17, &[t("a"), inner(), vec![open.into()]]),
                Block::Details { title: Text::Plain("a"), children: vec![Block::Divider], expanded: open },
            ));
        }
        blocks.extend(texts().into_iter().map(|(bytes, text)| (kind(7, &[bytes]), Block::Text(Body, text))));
        blocks
    }

    #[test]
    fn every_field_of_every_kind_is_read_in_its_place() {
        for (bytes, block) in blocks() {
            let mut reader = Reader { rest: &bytes, depth: 0 };
            assert_eq!(reader.block().as_ref(), Some(&block), "{bytes:?}");
            assert!(reader.rest.is_empty(), "{bytes:?}");
        }
    }

    #[test]
    fn a_page_is_answered_whole_or_refused() {
        let blocks = blocks();
        let page = [n(blocks.len() as i32), blocks.iter().flat_map(|(bytes, _)| bytes.clone()).collect()].concat();
        assert!(given(&page).is_some());
        for end in 0..page.len() {
            assert_eq!(given(&page[..end]), None, "{end}");
        }
        assert_eq!(given(&[&page[..], &[0]].concat()), None);
        for bad in [
            vec![28],
            vec![7, 9],
            vec![7, 20],
            vec![7, 255],
            vec![7, 1, 1, 0, 0, 0, 255],
            vec![14, 2, 0, 0, 0, 0],
            vec![14, 0, 1, 0, 0, 0, 3, 0, 0, 0, 0, 0],
        ] {
            assert_eq!(given(&[n(1), bad.clone()].concat()), None, "{bad:?}");
        }
        assert_eq!(given(&n(-1)), None);
        for (depth, answered) in [(128, true), (129, false), (100_000, false)] {
            assert_eq!(given(&[n(1), vec![1; depth], vec![12]].concat()).is_some(), answered, "{depth}");
            assert_eq!(given(&[n(1), vec![7], vec![11; depth], vec![0]].concat()).is_some(), answered, "{depth}");
        }
    }

    #[test]
    fn an_answer_ends_at_its_limit() {
        let page = |bytes| [n(1), vec![7], t(&"a".repeat(bytes))].concat();
        let most = MAXIMUM_BYTES + 1 - given(&page(1)).unwrap().len();
        assert_eq!(given(&page(most)).unwrap().len(), MAXIMUM_BYTES);
        assert_eq!(given(&page(most + 1)), None);
        let mut out = "a".repeat(MAXIMUM_BYTES + 1);
        write_value(&mut Value::Int(1), &mut out);
        assert_eq!(out.len(), MAXIMUM_BYTES + 1);
    }

    #[test]
    fn answers_are_json() {
        let empty = "[{},[],[],[],[],[],[],{},[],[],false,[]]";
        assert_eq!(given(&n(0)).unwrap(), empty);
        let fields = Fields::from([("b", Value::Double(2.0)), ("c", Value::Double(1e-7)), ("a\"", Value::Int(-5))]);
        let text = Value::String("\u{0}\u{1f}\\é\u{7f}👩".into());
        let list = vec![
            Value::Null,
            Value::Bool(true),
            Value::Double(f64::NAN),
            text,
            Value::Record(fields),
            Value::List(vec![]),
        ];
        let mut out = String::new();
        write_value(&mut Value::List(list), &mut out);
        assert_eq!(
            out,
            "[null,true,null,\"\\u0000\\u001f\\u005cé\u{7f}👩\",{\"a\\u0022\":-5,\"b\":2.0,\"c\":1e-7},[]]"
        );
    }

    #[test]
    fn swift_codes_keep_lowered_and_raised_digits_apart() {
        let shown = |code: u8| {
            let text = kind(2, &[n(2), t("10"), kind(code, &[t("6")])]);
            given(&[n(1), kind(9, &[n(0), text])].concat()).unwrap()
        };
        assert!(shown(17).contains("10₆"));
        assert!(shown(18).contains("10⁶"));
    }
}

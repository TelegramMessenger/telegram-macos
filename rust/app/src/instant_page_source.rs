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
    remaining: usize,
    inline: bool,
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
        self.remaining = self.remaining.checked_sub(count)?;
        let mut items = Vec::with_capacity(count.min(1024));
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
            9 if self.inline => Text::Indexed(self.u32()?, self.inner()?),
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

    fn buttons(&mut self, source: Option<u32>) -> Option<Block<'a>> {
        use telegram_rich_rows::{Alignment, hugging_buttons, justified_buttons};
        use Value::{Bool, Double, String as Name};
        let alignment = match self.i32()? {
            0 => Alignment::Justify,
            1 => Alignment::Left,
            2 => Alignment::Center,
            3 => Alignment::Right,
            _ => return None,
        };
        let width = self.f64()?;
        let rtl = self.bool()?;
        let count = self.u32()? as usize;
        if !(1..=256).contains(&count) || !(1.0..=65536.0).contains(&width) {
            return None;
        }
        self.remaining = self.remaining.checked_sub(count)?;
        let mut buttons = Vec::with_capacity(count);
        let mut widths = Vec::with_capacity(count);
        for _ in 0..count {
            let text = self.text()?;
            let style = match self.i32()? {
                -1 => "default",
                0 => "primary",
                1 => "danger",
                2 => "success",
                _ => return None,
            };
            let link = self.bool()?;
            let enabled = self.bool()?;
            let icon = self.str()?;
            if !matches!(icon, "" | "url" | "share" | "profile" | "web" | "copy" | "payment") {
                return None;
            }
            let label = self.f64()?;
            let icon_width = self.f64()?;
            let icon_height = self.f64()?;
            if !(0.0..=16777216.0).contains(&label) || !(0.0..=256.0).contains(&icon_width)
                || !(0.0..=256.0).contains(&icon_height) {
                return None;
            }
            let allowance = if icon_width > 0.0 { icon_width + 20.0 } else { 0.0 };
            let pad = allowance.max(if link { 0.0 } else { 7.0 });
            widths.push(label + 2.0 * pad);
            let mut fields = Fields::from([
                ("style", Name(style.into())), ("link", Bool(link)), ("enabled", Bool(enabled)),
                ("icon", Name(icon.into())), ("iconWidth", Double(icon_width)), ("iconHeight", Double(icon_height)),
                ("pad", Double(pad)),
            ]);
            if let Some(index) = source {
                fields.0.push(("source", Value::Int(i64::from(index))));
            }
            buttons.push(Button { text, fields });
        }
        let row = match alignment {
            Alignment::Justify => justified_buttons(count, width, 0.0, rtl),
            _ => hugging_buttons(&widths, alignment, width, 0.0, rtl),
        };
        for (button, frame) in buttons.iter_mut().zip(row.frames) {
            button.fields.0.extend([("x", Double(frame.x)), ("y", Double(frame.y)),
                ("w", Double(frame.width)), ("h", Double(frame.height))]);
        }
        Some(Block::ButtonRow(buttons, row.height))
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
                spoiler: self.bool()?,
            },
            21 => Block::Video {
                drawing: self.u32()?,
                picture: self.u32()?,
                size: self.optional(Self::size)?,
                file: self.i64()?,
                autoplay: self.bool()?,
                caption: self.caption()?,
                spoiler: self.bool()?,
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
                document: self.bool()?,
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
            28 => Block::Text(Paragraph::Thinking, self.text()?),
            29 => Block::Formula(self.u32()?, self.str()?),
            30 => self.buttons(None)?,
            33 if self.inline => {
                let index = self.u32()?;
                self.buttons(Some(index))?
            }
            31 => Block::UnsupportedBand,
            32 => Block::Banner(self.bool()?),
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

fn inline_gaps(items: &mut [Value<'_>]) {
    use telegram_rich_rows::{Block as Gap, item_spacing, spacing};
    let mut above = None;
    let mut item_above = None;
    for item in items {
        let Value::Record(fields) = item else { continue };
        let mut block = Gap::Other;
        let mut hidden = false;
        let (mut kind, mut credit, mut map, mut embed, mut item) = (String::new(), false, false, false, 0);
        for (key, value) in &mut fields.0 {
            match (*key, value) {
                ("children", Value::List(children)) => inline_gaps(children),
                ("block", Value::String(name)) => {
                    block = match name.as_ref() {
                        "heading" => Gap::Heading,
                        "paragraph" => Gap::Paragraph,
                        "thinking" => Gap::Thinking,
                        "details" => Gap::Details,
                        "list" => Gap::List,
                        "buttonRow" => Gap::ButtonRow,
                        "anchor" => Gap::Anchor,
                        "unsupported" => Gap::Unsupported,
                        "cover" => Gap::Cover,
                        _ => Gap::Other,
                    };
                }
                ("kind", Value::String(name)) => kind = name.to_string(),
                ("credit", Value::List(runs)) => credit = !runs.is_empty(),
                ("tile", Value::Record(tile)) => {
                    map = tile.0.iter().any(|(k, v)| *k == "kind" && matches!(v, Value::String(name) if name == "map"));
                }
                ("embed", _) => embed = true,
                ("item", Value::Int(index)) => item = *index,
                ("path", Value::List(path)) => {
                    hidden |= path.iter().any(|place| {
                        matches!(place, Value::Record(place) if place.0.iter().any(|(k, v)| {
                            *k == "kind" && matches!(v, Value::String(name) if name == "post")
                        }))
                    });
                }
                _ => {}
            }
        }
        block = match kind.as_str() {
            "audio" => Gap::File { credit },
            "banner" => Gap::ChannelBanner,
            _ if block == Gap::Cover => block,
            "collage" | "slideshow" => Gap::Media { credit },
            "media" if map => Gap::Map { credit },
            "media" if !embed => Gap::Media { credit },
            "relatedHeader" | "relatedArticle" => Gap::RelatedArticles,
            _ => block,
        };
        hidden |= matches!(kind.as_str(), "unsupported" | "relatedHeader") || kind == "relatedArticle" && item != 0;
        fields.0.push(("gap", Value::Double(spacing(above, Some(block)))));
        fields.0.push(("itemGap", Value::Double(item_spacing(item_above, Some(block)))));
        if !hidden || block == Gap::Unsupported {
            item_above = Some(block);
        }
        if !hidden && (block != Gap::Anchor || above.is_some()) {
            above = Some(block);
        }
        fields.0.push(("trailing", Value::Double(spacing(above, None))));
    }
}

pub(super) fn measurement(input: &[u8]) -> Option<Vec<f64>> {
    let mut reader = Reader { rest: input, depth: 0, inline: false, remaining: input.len() };
    let column = measure::Column {
        width: reader.f64()?,
        inset: reader.f64()?,
        scale: reader.f64()?,
        pixel: reader.f64()?,
        rtl: reader.bool()?,
        compact: reader.bool()?,
        expanded: reader.bool()?,
    };
    let block = reader.block()?;
    if !reader.rest.is_empty() {
        return None;
    }
    column.request(&block)
}

fn source(mode: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > MAXIMUM_BYTES {
            return None;
        }
        let mut reader = Reader { rest: input, depth: 0, inline: mode == 1, remaining: if mode == 1 { 65_536 } else { input.len() } };
        let blocks = reader.blocks()?;
        if !reader.rest.is_empty() {
            return None;
        }
        let result = match mode {
            0 => document(&blocks),
            1 => inline_document(&blocks),
            _ => return None,
        };
        let Value::Record(mut page) = result.ok()? else {
            return None;
        };
        if mode == 1 {
            let (_, Value::List(items)) = page.0.iter_mut().find(|(key, _)| *key == "blocks")? else { return None };
            inline_gaps(items);
        }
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
        answer(0, input)
    }

    fn answer(mode: u64, input: &[u8]) -> Option<String> {
        let text = format!("{:?}", source(mode, input));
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
        let video = |size, autoplay| Block::Video { drawing: 1, picture: 2, size, file: -7, autoplay, caption: read(), spoiler: autoplay };
        let audio =
            |music| Block::Audio { picture: 2, file: "1:7", music, title: "a", performer: "b", caption: read(), document: false };
        let embed = |cover, url, size, stretch| Block::Embed {
            embed: 1,
            cover,
            url,
            size,
            stretch,
            blocked: !stretch,
            caption: read(),
        };
        let image = |url: Option<&'static str>| {
            let spoiler = url.is_some();
            Block::Image { drawing: 1, picture: 2, size: (3, -4), url, webpage_id: "1:2", caption: read(), spoiler }
        };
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
            (kind(20, &[some(n(1)), n(2), n(3), n(-4), some(s("to")), s("1:2"), caption(), vec![1]]), image(Some("to"))),
            (kind(20, &[some(n(1)), n(2), n(3), n(-4), vec![0], s("1:2"), caption(), vec![0]]), image(None)),
            (
                kind(21, &[n(1), n(2), some(n(3)), n(-4), (-7i64).to_le_bytes().into(), vec![1], caption(), vec![1]]),
                video(Some((3, -4)), true),
            ),
            (kind(21, &[n(1), n(2), vec![0], (-7i64).to_le_bytes().into(), vec![0], caption(), vec![0]]), video(None, false)),
            (kind(22, &[inner(), caption()]), Block::Collage(vec![Block::Divider], read())),
            (kind(23, &[inner(), caption()]), Block::Slideshow(vec![Block::Divider], read())),
            (kind(24, &[n(2), s("1:7"), vec![1], s("a"), s("b"), caption(), vec![0]]), audio(true)),
            (kind(24, &[n(2), s("1:7"), vec![0], s("a"), s("b"), caption(), vec![0]]), audio(false)),
            (kind(32, &[vec![1]]), Block::Banner(true)),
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
        blocks.push((kind(28, &[t("hm")]), Block::Text(Thinking, Text::Plain("hm"))));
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
    fn nested_runs_share_one_preview_budget() {
        let body = kind(2, &[n(32768), vec![0; 32768]]);
        let input = [n(2), kind(7, std::slice::from_ref(&body)), kind(7, &[body])].concat();
        assert!(answer(1, &input).is_none());
        assert!(given(&input).is_some());
    }

    #[test]
    fn indexed_inline_text_preserves_the_original_shape_key_and_is_not_a_reader_tag() {
        let input = [n(1), kind(7, &[kind(9, &[n(17), kind(5, &[t("button")])])])].concat();
        let result = answer(1, &input).unwrap();
        assert!(result.contains(r#""source":17"#));
        assert!(result.contains(r#""needsShape":true"#));
        assert!(answer(0, &input).is_none());
        assert!(answer(1, &input[..input.len() - 1]).is_none());
    }

    #[test]
    fn preview_gaps_keep_the_bottom_separate_from_the_last_visible_item() {
        let input = [n(3), kind(7, &[t("a")]), kind(28, &[t("b")]), vec![31]].concat();
        let result = answer(1, &input).unwrap();
        assert_eq!(result.matches(r#""trailing":6.0"#).count(), 3);
        let only = answer(1, &[n(1), kind(13, &[s("only")])].concat()).unwrap();
        assert!(only.contains(r#""gap":0.0"#));
        assert!(only.contains(r#""trailing":0.0"#));
        let first = answer(1, &[n(2), kind(13, &[s("first")]), kind(7, &[t("a")])].concat()).unwrap();
        assert!(first.contains(r#""gap":6.0"#));
        assert!(result.contains(r#""gap":16.0"#));
        assert!(result.contains(r#""itemGap":8.0"#));
        assert!(!given(&[n(1), kind(7, &[t("a")])].concat()).unwrap().contains("trailing"));
    }

    #[test]
    fn preview_gaps_classify_a_picture_with_and_without_a_credit() {
        let photo = |credit: Vec<u8>| {
            let parts = [some(n(1)), n(2), n(3), n(4), vec![0], s("1:2"), vec![0], credit, vec![0]];
            kind(20, &parts)
        };
        let gaps = |credit: Vec<u8>| {
            let input = [n(3), kind(7, &[t("a")]), photo(credit), kind(7, &[t("b")])].concat();
            answer(1, &input).unwrap()
        };
        let bare = gaps(vec![0]);
        assert_eq!(bare.matches(r#""gap":9.0"#).count(), 2);
        let credited = gaps(t("c"));
        assert!(credited.contains(r#""gap":16.0"#));
        assert!(credited.contains(r#""gap":18.0"#));
        let cover = answer(1, &[n(1), vec![1], photo(vec![0])].concat()).unwrap();
        assert!(cover.contains(r#""trailing":4.0"#));
    }

    #[test]
    fn button_frames_mirror_in_source_order_and_invalid_rows_refuse_the_document() {
        let mut input = [n(2), vec![31, 30], n(0), 200f64.to_le_bytes().to_vec(), vec![1], n(2)].concat();
        for label in ["Open", "Next"] {
            input.extend([t(label), n(0), vec![0, 1], s("url")].concat());
            for size in [32f64, 10., 10.] {
                input.extend(size.to_le_bytes());
            }
        }
        let result = answer(1, &input).unwrap();
        assert!(result.contains(r#""kind":"unsupported""#));
        assert!(result.contains(r#""kind":"buttonRow""#));
        assert!(result.find("Open").unwrap() < result.find("Next").unwrap());
        assert!(result.find(r#""x":103.0"#).unwrap() < result.find(r#""x":0.0"#).unwrap());
        assert!(given(&input).is_none());
        for end in 0..input.len() {
            assert!(answer(1, &input[..end]).is_none());
        }
        let nested = [n(1), vec![17], t("Actions"), n(1), vec![33], n(17), input[6..].to_vec(), vec![1]].concat();
        let result = answer(1, &nested).unwrap();
        assert_eq!(result.matches(r#""source":17"#).count(), 2);
        assert!(given(&nested).is_none());
        input[10..18].copy_from_slice(&f64::NAN.to_le_bytes());
        assert!(answer(1, &input).is_none());
    }

    #[test]
    fn block_formula_carries_the_image_index_and_fallback_only_in_the_preview() {
        let input = [n(1), kind(29, &[n(0), s("x^2")])].concat();
        let result = answer(1, &input).unwrap();
        assert!(result.contains(r#""formula":0"#));
        assert!(result.contains(r#""latex":"x^2""#));
        assert!(given(&input).is_none());
        assert!(answer(2, &input).is_none());
        assert!(answer(1, &[n(1), kind(29, &[n(1), s("x")])].concat()).is_none());
        for end in 0..input.len() {
            assert!(answer(1, &input[..end]).is_none());
        }
    }

    #[test]
    fn every_field_of_every_kind_is_read_in_its_place() {
        for (bytes, block) in blocks() {
            let mut reader = Reader { rest: &bytes, depth: 0, inline: false, remaining: bytes.len() };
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
            vec![33],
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

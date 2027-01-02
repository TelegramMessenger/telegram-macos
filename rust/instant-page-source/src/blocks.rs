use super::*;
use telegram_characters::canonical;

const LEAST_PLACE_BYTES: usize = 64;

pub(super) fn legacy_task(number: &str) -> Option<bool> {
    match number {
        "\u{1f}tg-md-task:checked" => Some(true),
        "\u{1f}tg-md-task:unchecked" => Some(false),
        _ => None,
    }
}

pub(super) fn rtl(c: char) -> bool {
    matches!(c as u32, 0x590..=0x8ff | 0xfb1d..=0xfdff | 0xfe70..=0xfeff | 0x10800..=0x10fff | 0x1e800..=0x1efff)
}

fn first_letter(text: &Text<'_>, depth: usize) -> Option<bool> {
    check_depth(depth).ok()?;
    match text {
        Text::Plain(s) | Text::Emoji(_, s) | Text::Formula(s) => s.chars().find(|c| c.is_alphabetic()).map(rtl),
        Text::Parts(parts) => parts.iter().find_map(|part| first_letter(part, depth + 1)),
        Text::Indexed(_, inner) | Text::Styled(_, inner) | Text::Anchor(_, inner) | Text::Link(_, inner) | Text::Button(inner) => {
            first_letter(inner, depth + 1)
        }
        Text::Empty | Text::Image(_) => None,
    }
}

pub(super) fn list_direction(items: &[Item<'_>], depth: usize) -> Option<bool> {
    items.iter().find_map(|item| match &item.body {
        ItemBody::Text(text) => first_letter(text, 0),
        ItemBody::Blocks(children) => children.iter().find_map(|b| b.direction(depth + 1)),
        ItemBody::Unknown => None,
    })
}

impl<'a> Block<'a> {
    pub(super) fn direction(&self, depth: usize) -> Option<bool> {
        check_depth(depth).ok()?;
        let text = |t: &Text<'_>| first_letter(t, 0);
        let blocks = |children: &[Block<'_>]| children.iter().find_map(|b| b.direction(depth + 1));
        let credit = |c: &Caption<'_>| text(&c.text).or_else(|| text(&c.credit));
        match self {
            Self::Text(_, t) | Self::Author(t, _) | Self::Code { text: t, .. } | Self::Related(t, _) => text(t),
            Self::List { items, .. } => list_direction(items, depth),
            Self::Cover(child) => child.direction(depth + 1),
            Self::Details { title, children, .. } => text(title).or_else(|| blocks(children)),
            Self::Quote { children, caption, .. } => blocks(children).or_else(|| text(caption)),
            Self::PullQuote(t, caption) => text(t).or_else(|| text(caption)),
            Self::Table { title, cells, .. } => text(title).or_else(|| cells.iter().find_map(text)),
            Self::Post { children, caption, .. } | Self::Collage(children, caption) | Self::Slideshow(children, caption) => {
                blocks(children).or_else(|| credit(caption))
            }
            Self::Image { caption, .. } | Self::Video { caption, .. } | Self::Audio { caption, .. }
            | Self::Map { caption, .. } | Self::Embed { caption, .. } => credit(caption),
            Self::Anchor(_) | Self::Divider | Self::Unsupported | Self::Formula(..) | Self::ButtonRow(..) | Self::UnsupportedBand | Self::Banner(_) => None,
        }
    }

    fn kind(&self) -> &'static str {
        match self {
            Self::Cover(_) => "cover",
            Self::Banner(_) => "banner",
            Self::Text(kind, _) => kind.name(),
            Self::Author(..) => "authorDate",
            Self::Formula(..) => "formula",
            Self::ButtonRow(..) => "buttonRow",
            Self::UnsupportedBand => "unsupported",
            Self::Code { .. } => "preformatted",
            Self::Divider => "divider",
            Self::Anchor(_) => "anchor",
            Self::List { .. } => "list",
            Self::Quote { .. } => "blockQuote",
            Self::PullQuote(..) => "pullQuote",
            Self::Details { .. } => "details",
            Self::Related(..) => "relatedArticles",
            Self::Table { .. } => "table",
            Self::Post { .. } => "postEmbed",
            _ => "media",
        }
    }

    fn quote_text(&self) -> Option<&Text<'a>> {
        match self {
            Self::Text(_, text) | Self::Code { text, .. } if !matches!(text, Text::Empty) => Some(text),
            _ => None,
        }
    }
}

#[derive(Clone, Copy)]
pub(super) struct Place {
    block: &'static str,
    upper: &'static str,
    after: &'static str,
    index: usize,
    count: usize,
    cover: bool,
}

impl Place {
    fn fields<'a>(self, kind: &'static str, fields: Fields<'a>) -> Fields<'a> {
        let mut all = Vec::with_capacity(fields.0.len() + 9);
        all.extend([
            ("after", string(self.after)),
            ("block", string(self.block)),
            ("count", Int(self.count as i64)),
            ("index", Int(self.index as i64)),
            ("kind", string(kind)),
            ("upper", string(self.upper)),
        ]);
        all.extend(fields.0);
        Fields(all)
    }
}

impl<'a> Builder<'a> {
    fn register(&mut self, name: &'a str, id: usize, empty: bool) {
        if !name.is_empty() && self.anchor_keys.insert(canonical(name)) {
            let block = string(format!("block_{id}"));
            self.anchors.insert(name, Record(Fields::from([("block", block), ("empty", Bool(empty))])));
        }
    }

    fn runs(&mut self, text: &Text<'a>, id: usize) -> Result<Value<'a>, TooDeep> {
        self.prepared_runs(text, id, false)
    }

    fn hosted_runs(&mut self, text: &Text<'a>, id: usize) -> Result<Value<'a>, TooDeep> {
        self.prepared_runs(text, id, matches!(text, Text::Indexed(..)))
    }

    fn prepared_runs(&mut self, text: &Text<'a>, id: usize, shape: bool) -> Result<Value<'a>, TooDeep> {
        let r = runs(text)?;
        let hosted = self.inline && shape && !r.unsupported_link && (r.partial || !r.values.is_empty());
        self.partial |= r.partial && !hosted;
        for (key, (name, page)) in r.links {
            if self.link_keys.insert(key) {
                self.links.insert(name, string(page));
            }
        }
        for (key, name) in r.misnamed {
            if self.misnamed_keys.insert(key) {
                self.misnamed.insert(name);
            }
        }
        for (name, empty) in r.anchors {
            self.register(name, id, empty);
        }
        if hosted {
            let mut fields = Fields::from([("needsShape", Bool(true))]);
            if let Text::Indexed(index, _) = text {
                fields.insert("source", Int(i64::from(*index)));
            }
            return Ok(List(vec![Record(fields)]));
        }
        Ok(List(r.values))
    }

    fn disclosure(&mut self) -> Value<'a> {
        let index = self.disclosure;
        self.disclosure += 1;
        Int(index as i64)
    }

    fn id(&mut self) -> usize {
        let id = self.block;
        self.block += 1;
        id
    }

    fn row(&mut self, kind: &'static str, id: usize, place: Place, fields: Fields<'a>) {
        self.path_bytes += self.path.len() * LEAST_PLACE_BYTES;
        let mut path = if self.path_bytes > MAXIMUM_BYTES { vec![] } else { self.path.clone() };
        if self.inline {
            path.retain(|p| !matches!(p, Record(fields) if fields.0.iter().any(|(key, _)| *key == "list")));
        }
        let mut row = place.fields(kind, fields);
        row.insert("cover", Bool(place.cover));
        row.insert("id", string(format!("block_{id}")));
        row.insert("path", List(path));
        self.blocks.push(Record(row));
    }

    fn text(
        &mut self,
        text: &'a Text<'a>,
        style: &'static str,
        place: Place,
        mut fields: Fields<'a>,
    ) -> Result<bool, TooDeep> {
        let id = self.id();
        let value = self.hosted_runs(text, id)?;
        let visible = !matches!(&value, List(v) if v.is_empty());
        fields.insert("style", string(style));
        fields.insert("runs", value);
        self.row("text", id, place, fields);
        if visible {
            self.previous = Some(text);
        }
        Ok(visible)
    }

    pub(super) fn captioned(
        &mut self,
        kind: &'static str,
        caption: &Caption<'a>,
        place: Place,
        mut fields: Fields<'a>,
    ) -> Result<bool, TooDeep> {
        let id = self.id();
        fields.insert("caption", self.hosted_runs(&caption.text, id)?);
        fields.insert("credit", self.hosted_runs(&caption.credit, id)?);
        self.row(kind, id, place, fields);
        Ok(true)
    }

    pub(super) fn children(
        &mut self,
        blocks: &'a [Block<'a>],
        start: usize,
        footer: Option<&'a Text<'a>>,
        depth: usize,
    ) -> Result<(), TooDeep> {
        check_depth(depth)?;
        if self.inline && depth > 16 {
            return Err(TooDeep);
        }
        let count = blocks.len() + start + usize::from(footer.is_some());
        let mut upper = if start == 0 { "" } else { "paragraph" };
        let mut after = upper;
        for (i, block) in blocks.iter().enumerate() {
            let kind = block.kind();
            let place = Place { block: kind, upper, after, index: i + start, count, cover: false };
            if self.append(block, place, depth)? {
                upper = kind;
            } else if matches!(kind, "media" | "table") {
                self.partial = true;
            }
            if !self.inline || !matches!(block, Block::UnsupportedBand) {
                after = kind;
            }
        }
        if let Some(text) = footer {
            let place = Place { block: "footer", upper, after, index: count - 1, count, cover: false };
            self.text(text, "footer", place, Fields::default())?;
        }
        Ok(())
    }

    fn inline_children(&mut self, children: &'a [Block<'a>], depth: usize) -> Result<Value<'a>, TooDeep> {
        let start = self.blocks.len();
        let previous = self.previous.take();
        self.children(children, 0, None, depth + 1)?;
        self.previous = previous;
        Ok(List(self.blocks.split_off(start)))
    }

    fn append(&mut self, block: &'a Block<'a>, place: Place, depth: usize) -> Result<bool, TooDeep> {
        if self.inline && depth > 16 {
            return Err(TooDeep);
        }
        match block {
            Block::Cover(inner) => {
                check_depth(depth + 1)?;
                return self.append(inner, Place { cover: true, ..place }, depth + 1);
            }
            Block::Text(kind, text) => {
                let mut fields = Fields::default();
                if let Paragraph::Heading(level) = kind {
                    fields.insert("level", Int(i64::from(*level)));
                }
                return self.text(text, kind.name(), place, fields);
            }
            Block::UnsupportedBand => {
                if !self.inline {
                    return Err(TooDeep);
                }
                let id = self.id();
                self.row("unsupported", id, place, Fields::from([("known", Bool(true))]));
                return Ok(false);
            }
            Block::ButtonRow(buttons, height) => {
                if !self.inline || buttons.is_empty() || buttons.len() > 256 {
                    return Err(TooDeep);
                }
                let id = self.id();
                let mut entries = Vec::with_capacity(buttons.len());
                for button in buttons {
                    let mut fields = button.fields.clone();
                    fields.insert("runs", self.runs(&button.text, id)?);
                    entries.push(Record(fields));
                }
                let fields = Fields::from([("buttons", List(entries)), ("height", Double(*height))]);
                self.row("buttonRow", id, place, fields);
            }
            Block::Formula(index, latex) => {
                if !self.inline || *index != self.formulas || *index >= 128 || latex.len() > 65536 {
                    return Err(TooDeep);
                }
                self.formulas += 1;
                let id = self.id();
                let fields = Fields::from([("formula", Int(i64::from(*index))), ("latex", string(*latex))]);
                self.row("formula", id, place, fields);
            }
            Block::Author(text, date) => {
                if matches!(text, Text::Empty) && *date == 0 {
                    return Ok(false);
                }
                let id = self.id();
                let value = self.hosted_runs(text, id)?;
                if *date == 0 && matches!(&value, List(v) if v.is_empty()) {
                    return Ok(false);
                }
                self.row(
                    "authorDate",
                    id,
                    place,
                    Fields::from([
                        ("runs", value),
                        ("date", Int(i64::from(*date))),
                        ("previous", string(self.previous.map(Text::plain).unwrap_or_default())),
                    ]),
                );
                self.previous = Some(text);
            }
            Block::Code { text, language, tokens } => {
                let id = self.id();
                let mut fields = Fields::from([("language", string(*language)), ("runs", self.runs(text, id)?)]);
                let code = if language.is_empty() { String::new() } else { text.plain() };
                if !code.is_empty() {
                    if tokens.is_none() {
                        self.highlights.push(List(vec![string(code.clone()), string(*language)]));
                    }
                    fields.insert("code", string(code));
                    let syntax = tokens.iter().flatten().map(|token| {
                        Record(Fields::from([
                            ("offset", Int(token.offset.into())),
                            ("length", Int(token.length.into())),
                            ("kind", string(token.kind)),
                        ]))
                    });
                    fields.insert("syntax", List(syntax.collect()));
                }
                self.row("code", id, place, fields);
            }
            Block::Divider | Block::Banner(true) => {
                let id = self.id();
                self.row(block.kind(), id, place, Fields::default());
            }
            Block::Anchor(name) => {
                let id = self.id();
                self.register(name, id, true);
                self.row("anchor", id, place, Fields::default());
                return Ok(false);
            }
            Block::List { items, ordered } => return self.list(items, *ordered, place, depth),
            Block::Quote { children, caption, collapsed } => {
                return self.quote(children, caption, *collapsed, place, depth);
            }
            Block::PullQuote(text, caption) => {
                let id = self.id();
                let fields = Fields::from([
                    ("runs", self.hosted_runs(text, id)?),
                    ("caption", self.hosted_runs(caption, id)?),
                ]);
                self.row("pullQuote", id, place, fields);
            }
            Block::Details { title, children, expanded } => return self.disclose(title, children, *expanded, place, depth),
            Block::Related(title, articles) => {
                let id = self.id();
                let runs = self.runs(title, id)?;
                self.row("relatedHeader", id, place, Fields::from([("runs", runs)]));
                for (i, article) in articles.iter().enumerate() {
                    let tile = self.thumbnail(article.photo, "cover");
                    let fields = Fields::from([
                        ("article", Int(self.article as i64)),
                        ("item", Int(i as i64)),
                        ("items", Int(articles.len() as i64)),
                        ("tile", tile),
                        ("title", string(article.title)),
                        ("description", string(article.description)),
                        ("author", article.author.map_or(Null, string)),
                        ("date", article.date.map_or(Null, |v| Int(i64::from(v)))),
                        ("url", string(article.url)),
                        ("webpageId", string(article.webpage_id)),
                    ]);
                    let id = self.id();
                    self.row("relatedArticle", id, place, fields);
                    self.article += 1;
                }
            }
            Block::Post { avatar, author, date, children, caption } => {
                if self.inline {
                    self.captioned("post", caption, place, Fields::default())?;
                    self.path.push(Record(place.fields("post", Fields::default())));
                    self.children(children, 0, None, depth + 1)?;
                    self.path.pop();
                    return Ok(true);
                }
                let id = self.id();
                let avatar = if author.is_empty() { Null } else { self.thumbnail(*avatar, "avatar") };
                self.row(
                    "post",
                    id,
                    place,
                    Fields::from([("author", string(*author)), ("date", Int(i64::from(*date))), ("avatar", avatar)]),
                );
                self.path.push(Record(place.fields("post", Fields::default())));
                self.children(children, 0, None, depth + 1)?;
                self.path.pop();
                let has_caption = !matches!(caption.text, Text::Empty);
                let has_credit = !matches!(caption.credit, Text::Empty);
                if has_caption {
                    self.text(&caption.text, "caption", place, Fields::from([("credited", Bool(has_credit))]))?;
                }
                if has_credit {
                    self.text(&caption.credit, "credit", place, Fields::from([("captioned", Bool(has_caption))]))?;
                }
            }
            Block::Table { table, title, cells } => {
                let id = self.id();
                let cells = cells.iter().map(|text| self.prepared_runs(text, id, true)).collect::<Result<_, _>>()?;
                self.tables.push(List(vec![string(format!("block_{id}")), Int((*table).into()), List(cells)]));
                let runs = self.hosted_runs(title, id)?;
                self.row("table", id, place, Fields::from([("runs", runs)]));
            }
            Block::Banner(false) => {
                if self.inline && matches!(self.path.last(), Some(Record(fields)) if fields.0.iter().any(|(key, value)| {
                    *key == "kind" && matches!(value, Value::String(name) if name == "item")
                })) {
                    let id = self.id();
                    self.row("anchor", id, place, Fields::default());
                }
                return Ok(false);
            }
            _ => return self.media_block(block, place),
        }
        Ok(true)
    }

    fn quote(&mut self, children: &'a [Block<'a>], caption: &'a Text<'a>, collapsed: bool, place: Place, depth: usize) -> Result<bool, TooDeep> {
        let mut fields = Fields::default();
        if collapsed {
            fields.insert("disclosure", self.disclosure());
        }
        if self.inline && (matches!(caption, Text::Indexed(..)) || children.iter().any(|b| !matches!(b, Block::Text(Paragraph::Body, t) if !matches!(t, Text::Indexed(..))))) {
            let id = self.id();
            let body = self.inline_children(children, depth)?;
            let summary = children.iter().filter_map(|b| match b {
                Block::Text(Paragraph::Thinking, _) => None,
                _ => b.quote_text().map(Text::plain),
            }).collect::<Vec<_>>().join("\n");
            fields.insert("summary", string(if summary.is_empty() { "…".to_owned() } else { summary }));
            fields.insert("children", body);
            fields.insert("collapsed", Bool(collapsed));
            if let Text::Indexed(index, _) = caption {
                fields.insert("quoteSource", Int(i64::from(*index)));
            }
            fields.insert("caption", self.hosted_runs(caption, id)?);
            self.row("quote", id, place, fields);
            return Ok(true);
        }
        if children.iter().any(|child| child.quote_text().is_none()) {
            let nested = collapsed && matches!(caption, Text::Empty) && matches!(children,
                [Block::Quote { children: inner, collapsed: true, .. }]
                    if !inner.is_empty() && inner.iter().all(|b| matches!(b, Block::Text(Paragraph::Body, _)))
            );
            self.partial |= !nested;
            let count = self.blocks.len();
            self.path.push(Record(place.fields("quote", fields)));
            let footer = (!matches!(caption, Text::Empty)).then_some(caption);
            self.children(children, 0, footer, depth + 1)?;
            self.path.pop();
            return Ok(self.blocks.len() > count);
        }
        let id = self.id();
        let mut parts = Vec::with_capacity(children.len());
        if children.iter().any(|b| !matches!(b, Block::Text(Paragraph::Body, _))) {
            let styles = children.iter().map(|b| match b {
                Block::Text(Paragraph::Heading(level), _) => Record(Fields::from([
                    ("style", string("heading")), ("level", Int(i64::from(*level))),
                ])),
                Block::Text(kind, _) => Record(Fields::from([("style", string(kind.name()))])),
                _ => Null,
            }).collect::<Vec<_>>();
            if styles.contains(&Null) {
                self.partial = true;
            } else {
                self.styled_quote = true;
                fields.insert("partStyles", List(styles));
            }
        }
        for child in children {
            if let Some(text) = child.quote_text() {
                parts.push(self.runs(text, id)?);
            }
        }
        let caption = self.runs(caption, id)?;
        fields.insert("parts", List(parts));
        fields.insert("caption", caption);
        fields.insert("collapsed", Bool(collapsed));
        self.row("quote", id, place, fields);
        Ok(true)
    }

    fn disclose(&mut self, title: &'a Text<'a>, children: &'a [Block<'a>], expanded: bool, place: Place, depth: usize) -> Result<bool, TooDeep> {
        let id = self.id();
        let mut state = Fields::from([("details", Int(self.details as i64)), ("expanded", Bool(expanded))]);
        self.details += 1;
        state.insert("disclosure", self.disclosure());
        if self.inline {
            state.insert("runs", self.hosted_runs(title, id)?);
            state.insert("children", self.inline_children(children, depth)?);
            self.row("details", id, place, state);
            return Ok(true);
        }
        let path = Record(place.fields("details", state.clone()));
        state.insert("runs", self.runs(title, id)?);
        self.row("details", id, place, state);
        self.path.push(path);
        self.children(children, 0, None, depth + 1)?;
        self.path.pop();
        Ok(true)
    }

    fn list(&mut self, items: &'a [Item<'a>], ordered: bool, place: Place, depth: usize) -> Result<bool, TooDeep> {
        if items.is_empty() {
            return Ok(false);
        }
        let list = self.lists.len();
        let rtl = self.path.iter().any(|p| {
            matches!(p, Record(fields) if fields.0.contains(&("listRTL", Bool(true))))
        }) || list_direction(items, depth).unwrap_or(false);
        let numbers = if ordered {
            items.iter().map(|item| {
                if item.number.is_empty() || legacy_task(item.number).is_some() { Null } else { string(item.number) }
            }).collect()
        } else {
            vec![]
        };
        self.lists.push(List(numbers));
        let start = self.blocks.len();
        for (i, item) in items.iter().enumerate() {
            let mut fields = Fields::from([
                ("ordered", Bool(ordered)),
                ("listRTL", Bool(rtl)),
                ("list", Int(list as i64)),
                ("item", Int(i as i64)),
                ("items", Int(items.len() as i64)),
            ]);
            let (lead, rest) = match &item.body {
                ItemBody::Text(text) => (text, None),
                ItemBody::Blocks(children) if self.inline => {
                    self.path.push(Record(place.fields("item", fields.clone())));
                    let body = self.inline_children(children, depth)?;
                    self.path.pop();
                    fields.insert("children", body);
                    (&Text::Empty, None)
                }
                ItemBody::Blocks(children) => match children.as_slice() {
                    [Block::Text(Paragraph::Body, text), tail @ ..] => (text, Some(tail)),
                    _ => (&Text::Plain(" "), Some(children.as_slice())),
                },
                ItemBody::Unknown => {
                    self.partial = true;
                    continue;
                }
            };
            let nested = rest.map(|_| Record(place.fields("item", fields.clone())));
            if let Some(rest) = rest {
                fields.insert("continued", Bool(!rest.is_empty()));
            }
            let id = self.id();
            fields.insert("runs", self.hosted_runs(lead, id)?);
            fields.insert("checked", item.checked.or_else(|| legacy_task(item.number)).map_or(Null, Bool));
            self.row("item", id, place, fields);
            if let (Some(path), Some(rest)) = (nested, rest) {
                self.path.push(path);
                self.children(rest, 1, None, depth + 1)?;
                self.path.pop();
            }
        }
        if self.inline {
            let id = self.id();
            let items = List(self.blocks.split_off(start));
            self.row("list", id, place, Fields::from([("children", items), ("list", Int(list as i64)), ("ordered", Bool(ordered))]));
        }
        Ok(true)
    }
}

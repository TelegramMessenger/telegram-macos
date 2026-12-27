use super::*;
use telegram_characters::canonical;

impl<'a> Block<'a> {
    fn kind(&self) -> &'static str {
        match self {
            Self::Cover(_) => "cover",
            Self::Text(kind, _) => kind.name(),
            Self::Author(..) => "authorDate",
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
    fn fields(self, kind: &str, mut fields: Fields) -> Fields {
        fields.insert("kind", string(kind));
        fields.insert("block", string(self.block));
        fields.insert("upper", string(self.upper));
        fields.insert("after", string(self.after));
        fields.insert("index", Int(self.index as i64));
        fields.insert("count", Int(self.count as i64));
        fields
    }
}

impl<'a> Builder<'a> {
    fn register(&mut self, name: &'a str, id: usize, empty: bool) {
        if !name.is_empty() && self.anchor_keys.insert(canonical(name)) {
            self.source.anchors.insert(name.to_owned(), (id, empty));
        }
    }

    fn runs(&mut self, text: &Text<'a>, id: usize) -> Result<Value, Refusal> {
        let r = runs(text)?;
        self.source.partial |= r.partial;
        for (key, (name, page)) in r.links {
            if self.link_keys.insert(key) {
                self.source.links.insert(name.to_owned(), page.to_owned());
            }
        }
        for (key, name) in r.misnamed {
            if self.misnamed_keys.insert(key) {
                self.source.misnamed_links.insert(name.to_owned());
            }
        }
        for (name, empty) in r.anchors {
            self.register(name, id, empty);
        }
        Ok(List(r.values))
    }

    fn id(&mut self) -> usize {
        let id = self.block;
        self.block += 1;
        id
    }

    fn row(&mut self, kind: &str, id: usize, place: Place, fields: Fields) {
        let mut row = place.fields(kind, fields);
        row.insert("id", string(format!("block_{id}")));
        row.insert("path", List(self.path.clone()));
        row.insert("cover", Bool(place.cover));
        self.source.blocks.push(Record(row));
    }

    fn text(&mut self, text: &Text<'a>, style: &str, place: Place, mut fields: Fields) -> Result<bool, Refusal> {
        let id = self.id();
        let value = self.runs(text, id)?;
        let visible = !matches!(&value, List(v) if v.is_empty());
        fields.insert("style", string(style));
        fields.insert("runs", value);
        self.row("text", id, place, fields);
        if visible {
            self.previous = text.plain();
        }
        Ok(visible)
    }

    pub(super) fn captioned(
        &mut self,
        kind: &str,
        caption: &Caption<'a>,
        place: Place,
        mut fields: Fields,
    ) -> Result<bool, Refusal> {
        let id = self.id();
        fields.insert("caption", self.runs(&caption.text, id)?);
        fields.insert("credit", self.runs(&caption.credit, id)?);
        self.row(kind, id, place, fields);
        Ok(true)
    }

    pub(super) fn children(
        &mut self,
        blocks: &'a [Block<'a>],
        start: usize,
        footer: Option<&Text<'a>>,
        depth: usize,
    ) -> Result<(), Refusal> {
        check_depth(depth)?;
        let count = blocks.len() + start + usize::from(footer.is_some());
        let mut upper = if start == 0 { "" } else { "paragraph" };
        let mut after = upper;
        for (i, block) in blocks.iter().enumerate() {
            let kind = block.kind();
            let place = Place { block: kind, upper, after, index: i + start, count, cover: false };
            if self.append(block, place, depth)? {
                upper = kind;
            } else if matches!(kind, "media" | "table") {
                self.source.partial = true;
            }
            after = kind;
        }
        if let Some(text) = footer {
            let place = Place { block: "footer", upper, after, index: count - 1, count, cover: false };
            self.text(text, "footer", place, Fields::new())?;
        }
        Ok(())
    }

    fn append(&mut self, block: &'a Block<'a>, place: Place, depth: usize) -> Result<bool, Refusal> {
        match block {
            Block::Cover(inner) => {
                check_depth(depth + 1)?;
                return self.append(inner, Place { cover: true, ..place }, depth + 1);
            }
            Block::Text(kind, text) => {
                let mut fields = Fields::new();
                if let Paragraph::Heading(level) = kind {
                    fields.insert("level", Int(i64::from(*level)));
                }
                return self.text(text, kind.name(), place, fields);
            }
            Block::Author(text, date) => {
                if matches!(text, Text::Empty) && *date == 0 {
                    return Ok(false);
                }
                let id = self.id();
                let value = self.runs(text, id)?;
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
                        ("previous", string(self.previous)),
                    ]),
                );
                self.previous = text.plain();
            }
            Block::Code { text, language, tokens } => {
                let id = self.id();
                let mut fields = Fields::from([("language", string(language)), ("runs", self.runs(text, id)?)]);
                if !language.is_empty() && !text.plain().is_empty() {
                    fields.insert("code", string(text.plain()));
                    if tokens.is_none() {
                        self.source.highlights.push((text.plain(), language));
                    }
                    let syntax = tokens
                        .unwrap_or_default()
                        .iter()
                        .map(|t| {
                            Record(Fields::from([
                                ("offset", Int(t.offset)),
                                ("length", Int(t.length)),
                                ("kind", string(t.kind)),
                            ]))
                        })
                        .collect();
                    fields.insert("syntax", List(syntax));
                }
                self.row("code", id, place, fields);
            }
            Block::Divider => {
                let id = self.id();
                self.row("divider", id, place, Fields::new());
            }
            Block::Anchor(name) => {
                let id = self.id();
                self.register(name, id, true);
                self.row("anchor", id, place, Fields::new());
                return Ok(false);
            }
            Block::List { items, ordered } => return self.list(items, *ordered, place, depth),
            Block::Quote { children, caption, collapsed } => {
                if children.iter().any(|child| child.quote_text().is_none()) {
                    self.source.partial = true;
                    let count = self.source.blocks.len();
                    self.path.push(Record(place.fields("quote", Fields::new())));
                    let footer = (!matches!(caption, Text::Empty)).then_some(caption);
                    self.children(children, 0, footer, depth + 1)?;
                    self.path.pop();
                    return Ok(self.source.blocks.len() > count);
                }
                let id = self.id();
                let mut parts = Vec::with_capacity(children.len());
                for child in children {
                    self.source.partial |= !matches!(child, Block::Text(Paragraph::Body, _));
                    if let Some(text) = child.quote_text() {
                        parts.push(self.runs(text, id)?);
                    }
                }
                let caption = self.runs(caption, id)?;
                self.row(
                    "quote",
                    id,
                    place,
                    Fields::from([("parts", List(parts)), ("caption", caption), ("collapsed", Bool(*collapsed))]),
                );
            }
            Block::PullQuote(text, caption) => {
                let id = self.id();
                let fields = Fields::from([("runs", self.runs(text, id)?), ("caption", self.runs(caption, id)?)]);
                self.row("pullQuote", id, place, fields);
            }
            Block::Details { title, children, expanded } => {
                let id = self.id();
                let mut state = Fields::from([("details", Int(self.details as i64)), ("expanded", Bool(*expanded))]);
                self.details += 1;
                let path = Record(place.fields("details", state.clone()));
                state.insert("runs", self.runs(title, id)?);
                self.row("details", id, place, state);
                self.path.push(path);
                self.children(children, 0, None, depth + 1)?;
                self.path.pop();
            }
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
                        ("title", string(article.title.unwrap_or_default())),
                        ("description", string(article.description.unwrap_or_default())),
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
                let id = self.id();
                let avatar = if author.is_empty() { Null } else { self.thumbnail(*avatar, "avatar") };
                self.row(
                    "post",
                    id,
                    place,
                    Fields::from([("author", string(author)), ("date", Int(i64::from(*date))), ("avatar", avatar)]),
                );
                self.path.push(Record(place.fields("post", Fields::new())));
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
            Block::Table { title, cells, .. } => {
                let id = self.id();
                for text in cells.iter().flatten().flatten() {
                    self.runs(text, id)?;
                }
                self.source.tables.insert(id, block);
                let runs = self.runs(title, id)?;
                self.row("table", id, place, Fields::from([("runs", runs)]));
            }
            _ => return self.media_block(block, place),
        }
        Ok(true)
    }

    fn list(&mut self, items: &'a [Item<'a>], ordered: bool, place: Place, depth: usize) -> Result<bool, Refusal> {
        if items.is_empty() {
            return Ok(false);
        }
        let list = self.source.lists.len();
        let numbers = if ordered {
            items.iter().map(|item| item.number.filter(|s| !s.is_empty()).map_or(Null, string)).collect()
        } else {
            vec![]
        };
        self.source.lists.push(List(numbers));
        for (i, item) in items.iter().enumerate() {
            let mut fields = Fields::from([
                ("ordered", Bool(ordered)),
                ("list", Int(list as i64)),
                ("item", Int(i as i64)),
                ("items", Int(items.len() as i64)),
            ]);
            let (lead, rest) = match &item.body {
                ItemBody::Text(text) => (text, None),
                ItemBody::Blocks(children) => match children.as_slice() {
                    [Block::Text(Paragraph::Body, text), tail @ ..] => (text, Some(tail)),
                    _ => (&Text::Plain(" "), Some(children.as_slice())),
                },
                ItemBody::Unknown => {
                    self.source.partial = true;
                    continue;
                }
            };
            let nested = rest.map(|_| Record(place.fields("item", fields.clone())));
            if let Some(rest) = rest {
                fields.insert("continued", Bool(!rest.is_empty()));
            }
            let id = self.id();
            fields.insert("runs", self.runs(lead, id)?);
            fields.insert("checked", item.checked.map_or(Null, Bool));
            self.row("item", id, place, fields);
            if let (Some(path), Some(rest)) = (nested, rest) {
                self.path.push(path);
                self.children(rest, 1, None, depth + 1)?;
                self.path.pop();
            }
        }
        Ok(true)
    }
}

use std::borrow::Cow;

use telegram_markdown_article::*;

pub fn filtered(link: &str) -> Option<Cow<'_, str>> {
    match link {
        link if link.contains("blocked") => None,
        link if link.contains("shown") => Some("shown".into()),
        link => Some(link.into()),
    }
}

struct Dump<'a> {
    bytes: Vec<u8>,
    links: &'a [Cow<'a, str>],
    pictures: Vec<Picture<'a>>,
}

impl Dump<'_> {
    fn number(&mut self, number: usize) {
        self.bytes.extend((number as u32).to_le_bytes());
    }

    fn string(&mut self, string: &str) {
        self.number(string.len());
        self.bytes.extend(string.as_bytes());
    }

    fn optional(&mut self, string: Option<&str>) {
        self.bytes.push(string.is_some().into());
        string.into_iter().for_each(|string| self.string(string));
    }

    fn blocks(&mut self, blocks: &[Block]) {
        self.number(blocks.len());
        blocks.iter().for_each(|block| self.block(block));
    }

    fn block(&mut self, block: &Block) {
        match block {
            Block::Heading { level: level @ (1 | 2), text } => {
                self.bytes.push(level - 1);
                self.text(text);
            }
            Block::Heading { level, text } => {
                self.bytes.extend([2, *level]);
                self.text(text);
            }
            Block::Paragraph(text) => {
                self.bytes.push(3);
                self.text(text);
            }
            Block::Code { language, text } => {
                self.bytes.push(4);
                self.optional(language.as_deref());
                self.text(text);
            }
            Block::Divider => self.bytes.push(5),
            Block::Anchor(name) => {
                self.bytes.push(6);
                self.string(name);
            }
            Block::Quote(blocks) => {
                self.bytes.push(7);
                self.blocks(blocks);
            }
            Block::List { is_ordered, items } => {
                self.bytes.extend([8, u8::from(*is_ordered)]);
                self.number(items.len());
                items.iter().for_each(|item| self.item(item));
            }
            Block::Table(rows) => {
                self.bytes.push(9);
                self.number(rows.len());
                for row in rows {
                    self.number(row.cells.len());
                    for cell in &row.cells {
                        self.bytes.push(u8::from(row.is_header) << 2 | cell.side as u8);
                        self.text(&cell.text);
                    }
                }
            }
            Block::Formula(picture) => {
                self.bytes.push(10);
                self.number(*picture as usize + 1);
            }
        }
    }

    fn item(&mut self, item: &Item) {
        self.bytes.push(matches!(item.entry, Entry::Blocks(_)).into());
        let (label, state) = match item.label {
            Label::None => (None, 0),
            Label::Number(number) => (Some(number.to_string()), 0),
            Label::Task { is_done: false } => (Some("\u{1F}tg-md-task:unchecked".to_owned()), 1),
            Label::Task { is_done: true } => (Some("\u{1F}tg-md-task:checked".to_owned()), 2),
        };
        self.optional(label.as_deref());
        self.bytes.push(state);
        match &item.entry {
            Entry::Text(text) => self.text(text),
            Entry::Blocks(blocks) => self.blocks(blocks),
        }
    }

    fn text(&mut self, text: &Text) {
        match text.pieces.len() {
            0 => self.bytes.push(0),
            1 => {}
            count => {
                self.bytes.push(11);
                self.number(count);
            }
        }
        text.pieces.iter().for_each(|piece| self.piece(piece));
    }

    fn piece(&mut self, piece: &Piece) {
        for tag in piece.tags.iter().rev() {
            self.bytes.push(match tag {
                Tag::Underline => 4,
                Tag::Subscript => 7,
                Tag::Superscript => 8,
                Tag::Marked => 9,
            });
        }
        if let Some(link) = piece.link {
            self.bytes.push(10);
            self.string(&self.links[link as usize]);
        }
        let styles = [(style::FIXED, 6), (style::STRIKETHROUGH, 5), (style::ITALIC, 3), (style::BOLD, 2)];
        self.bytes.extend(styles.iter().filter(|(style, _)| piece.style & style != 0).map(|(_, tag)| tag));
        match &piece.content {
            Content::Words(words) => {
                self.bytes.push(1);
                self.string(words);
            }
            Content::Formula(picture) => {
                let size = self.pictures[*picture as usize].image.size;
                self.bytes.push(12);
                self.number(*picture as usize + 1);
                size.iter().for_each(|side| self.number(side.ceil() as usize));
            }
        }
    }
}

pub fn answer(message: &[u8], has_filter: bool) -> Vec<u8> {
    let Some(message) = Message::read(message) else { return b"!".to_vec() };
    let filter = |link| if has_filter { filtered(link) } else { Some(Cow::Borrowed(link)) };
    let Some(article) = article(&message, filter) else { return b"?".to_vec() };
    let formulas: Vec<_> = article.formulas.iter().map(|&index| &message.formulas()[index as usize]).collect();
    let pictures = formulas.iter().filter_map(|formula| formula.picture).collect();
    let mut dump = Dump { bytes: Vec::new(), links: &article.links, pictures };
    dump.string(article.title().as_deref().unwrap_or("guide"));
    dump.optional(article.first_words().as_deref());
    dump.number(formulas.len());
    formulas.iter().for_each(|formula| dump.string(formula.latex));
    dump.blocks(&article.blocks);
    dump.bytes
}

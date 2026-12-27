use crate::article::{Article, Block, Content, Entry, Label, Row, Tag, Text};
use crate::message::Message;

const HAS_LINK: u8 = 16;
const IS_FORMULA: u8 = 32;

impl Article<'_> {
    pub fn write(&self, message: &Message) -> Vec<u8> {
        let mut writer = Writer { bytes: Vec::with_capacity(message.text.len() * 5 / 4 + 256) };
        writer.optional_string(self.title().as_deref());
        writer.optional_string(self.first_words().as_deref());
        writer.integer(self.links.len());
        self.links.iter().for_each(|link| writer.string(link));
        writer.integer(self.formulas.len());
        for &index in &self.formulas {
            let formula = &message.formulas()[index as usize];
            writer.string(formula.latex);
            if let Some(picture) = &formula.picture {
                let image = &picture.image;
                writer.integer(picture.place);
                writer.integer(image.pixels.len());
                writer.integer(image.width as usize);
                writer.integer(image.height as usize);
                let [width, height] = image.size;
                for number in [width, height, picture.font_size, picture.ascent, picture.descent] {
                    writer.bytes.extend_from_slice(&number.to_le_bytes());
                }
            }
        }
        writer.blocks(&self.blocks);
        writer.bytes
    }
}

struct Writer {
    bytes: Vec<u8>,
}

impl Writer {
    fn byte(&mut self, byte: u8) {
        self.bytes.push(byte);
    }

    fn integer(&mut self, value: usize) {
        self.bytes.extend_from_slice(&(value as u32).to_le_bytes());
    }

    fn string(&mut self, string: &str) {
        self.integer(string.len());
        self.bytes.extend_from_slice(string.as_bytes());
    }

    fn optional_string(&mut self, string: Option<&str>) {
        self.byte(string.is_some().into());
        if let Some(string) = string {
            self.string(string);
        }
    }

    fn blocks(&mut self, blocks: &[Block]) {
        self.integer(blocks.len());
        for block in blocks {
            self.block(block);
        }
    }

    fn block(&mut self, block: &Block) {
        match block {
            Block::Anchor(name) => {
                self.byte(0);
                self.string(name);
            }
            Block::Heading { level, text } => {
                self.byte(*level);
                self.text(text);
            }
            Block::Paragraph(text) => {
                self.byte(7);
                self.text(text);
            }
            Block::Code { language, text } => {
                self.byte(8);
                self.optional_string(language.as_deref());
                self.text(text);
            }
            Block::Divider => self.byte(9),
            Block::Quote(blocks) => {
                self.byte(10);
                self.blocks(blocks);
            }
            Block::List { is_ordered, items } => {
                self.byte(if *is_ordered { 12 } else { 11 });
                self.integer(items.len());
                for item in items {
                    match item.label {
                        Label::None => self.byte(0),
                        Label::Number(_) => self.byte(1),
                        Label::Task { is_done } => self.byte(if is_done { 3 } else { 2 }),
                    }
                    if let Label::Number(number) = item.label {
                        self.integer(number as usize);
                    }
                    self.byte(matches!(item.entry, Entry::Blocks(_)).into());
                    match &item.entry {
                        Entry::Text(text) => self.text(text),
                        Entry::Blocks(blocks) => self.blocks(blocks),
                    }
                }
            }
            Block::Table(rows) => {
                self.byte(13);
                self.integer(rows.len());
                rows.iter().for_each(|row| self.row(row));
            }
            Block::Formula(picture) => {
                self.byte(14);
                self.integer(*picture as usize);
            }
        }
    }

    fn row(&mut self, row: &Row) {
        self.byte(row.is_header.into());
        self.integer(row.cells.len());
        for cell in &row.cells {
            self.byte(cell.side as u8);
            self.text(&cell.text);
        }
    }

    fn text(&mut self, text: &Text) {
        self.integer(text.pieces.len());
        for piece in &text.pieces {
            let has_link = if piece.link.is_some() { HAS_LINK } else { 0 };
            let is_formula = if matches!(piece.content, Content::Formula(_)) { IS_FORMULA } else { 0 };
            self.byte(piece.style | has_link | is_formula);
            self.byte(piece.tags.len() as u8);
            self.bytes.extend(piece.tags.iter().map(|tag: &Tag| *tag as u8));
            if let Some(link) = piece.link {
                self.integer(link as usize);
            }
            match &piece.content {
                Content::Words(words) => self.string(words),
                Content::Formula(picture) => self.integer(*picture as usize),
            }
        }
    }
}

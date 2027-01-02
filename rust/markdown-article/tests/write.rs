#[allow(dead_code)]
mod corpus;

use telegram_markdown_article::*;

struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn bytes(&mut self, count: usize) -> &'a [u8] {
        let (bytes, rest) = self.rest.split_at(count);
        self.rest = rest;
        bytes
    }

    fn byte(&mut self) -> u8 {
        self.bytes(1)[0]
    }

    fn integer(&mut self) -> u32 {
        u32::from_le_bytes(self.bytes(4).try_into().unwrap())
    }

    fn number(&mut self) -> f64 {
        f64::from_le_bytes(self.bytes(8).try_into().unwrap())
    }

    fn string(&mut self) -> &'a str {
        let count = self.integer() as usize;
        str::from_utf8(self.bytes(count)).unwrap()
    }

    fn optional_string(&mut self) -> Option<&'a str> {
        (self.byte() == 1).then(|| self.string())
    }

    fn many<T>(&mut self, read: fn(&mut Self) -> T) -> Vec<T> {
        (0..self.integer()).map(|_| read(self)).collect()
    }

    fn piece(&mut self) -> Piece<'a> {
        let (flags, count) = (self.byte(), self.byte() as usize);
        let tag = |tag: &u8| [Tag::Underline, Tag::Subscript, Tag::Superscript, Tag::Marked][*tag as usize];
        let tags = self.bytes(count).iter().map(tag).collect();
        let link = (flags & 16 != 0).then(|| self.integer());
        let is_formula = flags & 32 != 0;
        let content = if is_formula { Content::Formula(self.integer()) } else { Content::Words(self.string().into()) };
        Piece { content, style: flags & 15, link, tags }
    }

    fn text(&mut self) -> Text<'a> {
        Text { pieces: self.many(Self::piece) }
    }

    fn item(&mut self) -> Item<'a> {
        let label = match self.byte() {
            0 => Label::None,
            1 => Label::Number(self.integer()),
            state => Label::Task { is_done: state == 3 },
        };
        let has_blocks = self.byte() == 1;
        let entry = if has_blocks { Entry::Blocks(self.many(Self::block)) } else { Entry::Text(self.text()) };
        Item { label, entry }
    }

    fn cell(&mut self) -> Cell<'a> {
        let side = [Side::Left, Side::Center, Side::Right][self.byte() as usize];
        Cell { side, text: self.text() }
    }

    fn block(&mut self) -> Block<'a> {
        match self.byte() {
            0 => Block::Anchor(self.string().to_owned()),
            level @ 1..=6 => Block::Heading { level, text: self.text() },
            7 => Block::Paragraph(self.text()),
            8 => Block::Code { language: self.optional_string().map(str::to_owned), text: self.text() },
            9 => Block::Divider,
            10 => Block::Quote(self.many(Self::block)),
            kind @ (11 | 12) => Block::List { is_ordered: kind == 12, items: self.many(Self::item) },
            13 => {
                Block::Table(self.many(|reader| Row { is_header: reader.byte() == 1, cells: reader.many(Self::cell) }))
            }
            _ => Block::Formula(self.integer()),
        }
    }
}

#[test]
fn inline_code_at_the_start_of_a_list_item_stays_literal() {
    use corpus::message::*;

    let parts = [part(3, PARAGRAPH), Part { value: 1, ..part(2, ITEM) }, part(1, BULLETS)];
    let mut draft = Draft::default();
    draft.run("[x]", Look { style: INLINE_CODE, ..Look::default() }, &parts);
    draft.run(" makes a list", Look::default(), &parts);
    let bytes = draft.message();
    let message = Message::read(&bytes).unwrap();
    let bytes = article(&message, |_| None).unwrap().write(&message);
    let mut reader = Reader { rest: &bytes };
    assert_eq!(reader.optional_string(), None);
    assert_eq!(reader.optional_string(), Some("[x] makes a list"));
    assert_eq!(reader.integer(), 0);
    assert_eq!(reader.integer(), 0);
    let blocks = reader.many(Reader::block);
    let [Block::List { items, .. }] = &blocks[..] else { panic!() };
    assert_eq!(items[0].label, Label::None);
    let Entry::Text(text) = &items[0].entry else { panic!() };
    assert_eq!(text.pieces[0].style, style::FIXED);
    assert_eq!(text.plain(), "[x] makes a list");
}

#[test]
fn a_task_mark_alone_in_backticks_or_before_more_code_stays_code() {
    use corpus::message::*;

    let parts = [part(3, PARAGRAPH), Part { value: 1, ..part(2, ITEM) }, part(1, BULLETS)];
    let code = Look { style: INLINE_CODE, ..Look::default() };
    for runs in [&["[x]"][..], &["[ ]"], &["[x]", " ", "done"], &["[x] foo", " bar"]] {
        let mut draft = Draft::default();
        for (index, run) in runs.iter().enumerate() {
            draft.run(run, if index == 1 { Look::default() } else { code }, &parts);
        }
        let bytes = draft.message();
        let message = Message::read(&bytes).unwrap();
        let bytes = article(&message, |_| None).unwrap().write(&message);
        let mut reader = Reader { rest: &bytes };
        reader.optional_string();
        reader.optional_string();
        assert_eq!(reader.integer(), 0);
        assert_eq!(reader.integer(), 0);
        let blocks = reader.many(Reader::block);
        let [Block::List { items, .. }] = &blocks[..] else { panic!() };
        assert_eq!(items[0].label, Label::None, "{runs:?}");
        let Entry::Text(text) = &items[0].entry else { panic!() };
        assert_eq!(text.plain(), runs.concat());
    }
}

#[test]
fn a_whole_task_example_in_backticks_stays_code() {
    use corpus::message::*;

    let parts = [part(3, PARAGRAPH), Part { value: 1, ..part(2, ITEM) }, part(1, BULLETS)];
    for (sample, done) in [("[x] done", true), ("[ ] open", false), ("[X]\tsent", true)] {
        for literal in [true, false] {
            let mut draft = Draft::default();
            let style = if literal { INLINE_CODE } else { 0 };
            draft.run(sample, Look { style, ..Look::default() }, &parts);
            let bytes = draft.message();
            let message = Message::read(&bytes).unwrap();
            let bytes = article(&message, |_| None).unwrap().write(&message);
            let mut reader = Reader { rest: &bytes };
            reader.optional_string();
            reader.optional_string();
            assert_eq!(reader.integer(), 0);
            assert_eq!(reader.integer(), 0);
            let blocks = reader.many(Reader::block);
            let [Block::List { items, .. }] = &blocks[..] else { panic!() };
            let Entry::Text(text) = &items[0].entry else { panic!() };
            assert_eq!(items[0].label, if literal { Label::None } else { Label::Task { is_done: done } });
            assert_eq!(text.plain(), if literal { sample } else { &sample[4..] });
            assert_eq!(text.pieces[0].style, if literal { style::FIXED } else { 0 });
        }
    }
}

#[test]
fn the_written_article_reads_back() {
    let mut count = 0;
    for case in corpus::cases(2, 1) {
        let Some(message) = Message::read(&case.message) else { continue };
        let Some(article) = article(&message, |link| Some(link.into())) else { continue };
        let bytes = article.write(&message);
        let mut reader = Reader { rest: &bytes };
        assert_eq!(reader.optional_string(), article.title().as_deref());
        assert_eq!(reader.optional_string(), article.first_words().as_deref());
        assert_eq!(reader.many(Reader::string), article.links);
        assert_eq!(reader.integer() as usize, article.formulas.len());
        for &index in &article.formulas {
            let formula = &message.formulas()[index as usize];
            let picture = formula.picture.unwrap();
            assert_eq!(reader.string(), formula.latex);
            let (place, length) = (reader.integer() as usize, reader.integer() as usize);
            assert_eq!(&case.message[place..place + length], picture.image.pixels);
            assert_eq!([reader.integer(), reader.integer()], [picture.image.width, picture.image.height]);
            assert_eq!([reader.number(), reader.number()], picture.image.size);
            let numbers = [reader.number(), reader.number(), reader.number()];
            assert_eq!(numbers, [picture.font_size, picture.ascent, picture.descent]);
        }
        assert_eq!(reader.many(Reader::block), article.blocks);
        assert!(reader.rest.is_empty());
        count += 1;
    }
    assert!(count > 7_000, "{count}");
}

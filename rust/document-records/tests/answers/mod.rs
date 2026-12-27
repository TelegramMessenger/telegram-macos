use std::borrow::Cow;
use telegram_document_records::*;

#[derive(Default)]
struct Dump {
    bytes: Vec<u8>,
}

impl Dump {
    fn put(&mut self, text: &str) {
        self.bytes.extend_from_slice(text.as_bytes());
    }

    fn number(&mut self, value: impl std::fmt::Display) {
        self.put(&format!("{value} "));
    }

    fn numbers(&mut self, values: &[f64]) {
        for value in values {
            let bits = if value.is_nan() { 0x7FF8_0000_0000_0000 } else { value.to_bits() };
            self.put(&format!("{bits:x} "));
        }
    }

    fn flag(&mut self, value: bool) {
        self.put(if value { "+" } else { "-" });
    }

    fn data(&mut self, value: &[u8]) {
        self.number(value.len());
        self.bytes.extend_from_slice(value);
        self.put(";");
    }

    fn quoted(&mut self, value: &str) {
        self.data(value.as_bytes());
    }

    fn maybe<T>(&mut self, value: Option<T>, dump: impl FnOnce(&mut Self, T)) {
        match value {
            Some(value) => dump(self, value),
            None => self.put("!"),
        }
    }

    fn written(&mut self, bytes: Option<Vec<u8>>) {
        self.maybe(bytes, |dump, bytes| dump.data(&bytes));
    }

    fn contact(&mut self, contact: &Contact) {
        let names = [
            &contact.given_name,
            &contact.family_name,
            &contact.middle_name,
            &contact.name_prefix,
            &contact.name_suffix,
            &contact.organization,
            &contact.job_title,
        ];
        names.into_iter().for_each(|name| self.quoted(name));
        self.maybe(contact.birthday, |dump, birthday| {
            for part in [birthday.era, birthday.year, birthday.month, birthday.day] {
                match part {
                    Some(part) => dump.number(part),
                    None => dump.put("! "),
                }
            }
        });
        for kind in FieldKind::ALL {
            self.number(contact.of_kind(kind).count());
            for field in contact.of_kind(kind) {
                self.maybe(field.label.as_deref(), Self::quoted);
                self.quoted(&field.value);
                self.quoted(&field.identifier);
            }
        }
    }

    fn preview(&mut self, preview: Option<Preview>) {
        self.maybe(preview, |dump, preview| {
            dump.number(preview.width);
            dump.number(preview.height);
            dump.numbers(&preview.size);
            dump.data(preview.pixels);
        });
    }

    fn page(&mut self, page: &Page) {
        self.number(page.count);
        [page.size, page.rendered_size, page.image_size].iter().for_each(|size| self.numbers(size));
        self.quoted(page.text);
    }

    fn metadata(&mut self, metadata: &Metadata) {
        let Metadata { image_size, scale, offset, slots, neat_spot } = metadata;
        self.numbers(&[image_size[0], image_size[1], *scale, offset[0], offset[1]]);
        self.number(neat_spot);
        slots.iter().for_each(|slot| self.numbers(slot));
        self.written(metadata.write());
    }
}

fn cards_and_contact(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let cards = cards(input)?;
    dump.number(cards.len());
    cards.iter().for_each(|card| dump.contact(card));
    let format_phone = |phone: &str| (!phone.starts_with('0')).then(|| format!("+{phone}"));
    dump.written(contact(input, format_phone).and_then(|contact| contact.write()));
    Some(())
}

fn raster(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let frame = RasterFrame::read_header(input, 7)?;
    let ([width, height], row) = (frame.size()?, frame.row_bytes()?);
    [width, height, row, row * height, input.len()].iter().for_each(|value| dump.number(value));
    [frame.bits, frame.pixel_bits, frame.info, frame.color].iter().for_each(|value| dump.number(value));
    dump.page(&frame.page);
    dump.written(frame.write_header());
    Some(())
}

fn wallpaper(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let wallpaper = Wallpaper::read(input)?;
    dump.numbers(&wallpaper.size);
    dump.numbers(&[wallpaper.scale]);
    dump.flag(wallpaper.render);
    dump.data(wallpaper.data);
    dump.preview(wallpaper.pattern);
    dump.written(wallpaper.write());
    Some(())
}

fn marks(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let marks = read_marks(input)?;
    for mark in &marks {
        dump.quoted(match mark.kind {
            MarkKind::Text => "text",
            MarkKind::Code => "qr",
        });
        dump.quoted(&mark.text);
        [mark.top_left, mark.top_right, mark.bottom_left, mark.bottom_right]
            .iter()
            .for_each(|point| dump.numbers(point));
        dump.numbers(&mark.bounds);
    }
    dump.written(write_marks(&marks));
    Some(())
}

fn request(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let request = Request::read(input)?;
    match request {
        Request::Text { data, format, labels } => {
            dump.number(format as u32);
            dump.maybe(labels.map(|labels| labels.image_with_text), Dump::quoted);
            dump.maybe(labels.map(|labels| labels.image), Dump::quoted);
            dump.data(data);
        }
        Request::Contact(data) => dump.data(data),
    }
    dump.written(request.write());
    Some(())
}

fn replies(dump: &mut Dump, input: &[u8]) {
    let locked = Labels { image_with_text: "{alt}", image: "image" };
    let text = |format, labels| Request::Text { data: &[1], format, labels };
    for request in [
        text(Format::Html, None),
        text(Format::SanitizedHtml, None),
        text(Format::InlineMarkdown, None),
        text(Format::InlineMarkdown, Some(locked)),
        Request::Contact(&[1]),
    ] {
        dump.put(match Reply::read(input, &request) {
            Some(Reply::Text(_)) => "t",
            Some(Reply::Inline(_)) => "i",
            Some(Reply::Contact(_)) => "c",
            Some(Reply::Rejected) => "r",
            None => "!",
        });
    }
}

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn word(&mut self) -> Option<u32> {
        let (word, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(u32::from_le_bytes(*word))
    }

    fn content(&mut self) -> Option<&'a [u8]> {
        let count = self.word()? as usize;
        let (content, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(content)
    }

    fn string(&mut self) -> Option<&'a str> {
        str::from_utf8(self.content()?).ok()
    }

    fn optional(&mut self) -> Option<Option<&'a str>> {
        if self.word()? == 0 { Some(None) } else { self.string().map(Some) }
    }

    fn component(&mut self) -> Option<Component<'a>> {
        let (identity, kind, value) = (self.word()?, self.word()?, self.word()?);
        Some(Component { identity, kind, value, hint: self.optional()?, columns: self.content()? })
    }

    fn run(&mut self) -> Option<(MarkdownRun<'a>, Vec<Component<'a>>)> {
        let (location, length, inline) = (self.word()?, self.word()?, self.word()?);
        let components = (0..self.word()?).map(|_| self.component()).collect::<Option<_>>()?;
        let (link, image, alternate) = (self.optional()?, self.optional()?, self.optional()?);
        Some((MarkdownRun { location, length, inline, components: &[], link, image, alternate }, components))
    }
}

fn markdown(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let mut input = Input(input);
    let text = input.string()?;
    let parts = (0..input.word()?).map(|_| input.run()).collect::<Option<Vec<_>>>()?;
    let runs: Vec<_> = parts.iter().map(|(run, components)| MarkdownRun { components, ..*run }).collect();
    dump.maybe(Markdown::new(text, &runs), |dump, markdown| {
        dump.put("+");
        dump.flag(markdown.is_sanitized());
    });
    Some(())
}

fn cropped(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let mut input = Input(input);
    let (width, height, row) = (input.word()?, input.word()?, input.word()?);
    let crop = crop(input.0, width, height, row as usize)?;
    dump.number(crop.subject.width);
    dump.number(crop.subject.height);
    dump.numbers(&crop.subject.rect);
    dump.data(&crop.rgba);
    Some(())
}

fn layout(dump: &mut Dump, input: &[u8]) -> Option<()> {
    let mut input = Input(input);
    let mut value = || input.word().map(|value| value as usize);
    let layout = SurfaceLayout {
        width: value()?,
        height: value()?,
        pixel_bytes: value()?,
        bytes_per_row: value()?,
        allocation: value()?,
        planes: value()?,
        format: value()? as u32,
    };
    dump.flag(layout.is_bitmap());
    dump.flag(layout.is_valid(value()?, value()?, value()?, value()? as u32));
    Some(())
}

fn fill(dump: &mut Dump, kind: u8, input: &[u8]) -> Option<()> {
    match kind {
        b'v' => cards_and_contact(dump, input)?,
        b'c' => dump.written(Contact::read(input).and_then(|contact| contact.write())),
        b't' => {
            let text = Text::read(input)?;
            dump.written(text.write());
            dump.flag(text.is_sanitized());
            for span in text.spans() {
                dump.quoted(span.text);
                match span.run {
                    Some(run) => dump.number(run.location),
                    None => dump.put("! "),
                }
            }
        }
        b'i' => dump.written(Inline::read(input)?.write()),
        b'p' => {
            let page = Page::read(input)?;
            dump.page(&page);
            dump.written(page.write());
        }
        b'r' => raster(dump, input)?,
        b'n' => {
            let frame = NaturalFrame::read(input)?;
            let [width, height] = frame.size;
            [width, height, input.len() - frame.pixels.len()].iter().for_each(|value| dump.number(value));
            dump.written(NaturalFrame::write_header(&frame.page));
        }
        b'f' => {
            let favicon = Favicon::read(input)?;
            dump.numbers(&favicon.size);
            dump.numbers(&[favicon.scale]);
            dump.flag(favicon.allows_svg);
            dump.written(favicon.write());
        }
        b'g' => {
            let preview = Preview::read(input)?;
            dump.preview(Some(preview));
            dump.written(preview.write());
        }
        b'w' => wallpaper(dump, input)?,
        b'x' => {
            let result = WallpaperResult::read(input)?;
            dump.preview(result.image);
            dump.maybe(result.metadata.as_ref(), Dump::metadata);
        }
        b'j' => marks(dump, input)?,
        b's' => {
            let subject = Subject::read(input)?;
            dump.number(subject.width);
            dump.number(subject.height);
            dump.numbers(&subject.rect);
            dump.written(subject.write());
        }
        b'q' => request(dump, input)?,
        b'a' => replies(dump, input),
        b'm' => markdown(dump, input)?,
        b'l' => {
            let link: Cow<str> = String::from_utf8_lossy(input);
            dump.flag(is_safe_link(&link));
            dump.flag(is_plain_link(link.as_bytes()));
            dump.maybe(host(&link).as_deref(), Dump::quoted);
        }
        b'd' => cropped(dump, input)?,
        b'y' => dump.flag(needs_pdf_service(input, false)),
        b'k' => layout(dump, input)?,
        _ => panic!("unknown kind {kind}"),
    }
    Some(())
}

pub fn answer(kind: u8, input: &[u8]) -> Vec<u8> {
    let mut dump = Dump::default();
    if fill(&mut dump, kind, input).is_none() {
        dump.put("!");
    }
    dump.bytes
}

use super::{Input, MAX_MESSAGE, MAX_PAGE};
use crate::{
    Node,
    bodies::{BodyFormat, message_runs, segments},
    json::Writer,
};
use Node::{Bool, Integer, List, Number, Object, Text};

pub fn chat_json(data: &[u8]) -> Option<Vec<u8>> {
    if data.len() > MAX_PAGE {
        return None;
    }
    let mut input = Input(data);
    let mut previous = input.bit()?;
    let mut writer = Writer::default();
    let mut out = Vec::new();
    let mut count = 0;
    while !input.0.is_empty() {
        let row = input.record()?;
        count += 1;
        if count > 5000 || row.len() > MAX_MESSAGE {
            return None;
        }
        let mut record = Record { input: Input(row), live: false };
        message(&mut record, &mut writer, &mut out, previous)?;
        if !record.input.0.is_empty() || out.len() > MAX_PAGE {
            return None;
        }
        previous = true;
    }
    Some(out)
}

pub(crate) fn write_packed_message(data: &[u8], writer: &mut Writer, out: &mut Vec<u8>, previous: bool) -> Option<()> {
    let mut record = Record { input: Input(data), live: true };
    let start = out.len();
    if message(&mut record, writer, out, previous).is_none() || !record.input.0.is_empty() {
        out.truncate(start);
        return None;
    }
    Some(())
}

struct Record<'a> {
    input: Input<'a>,
    live: bool,
}

impl<'a> std::ops::Deref for Record<'a> {
    type Target = Input<'a>;

    fn deref(&self) -> &Self::Target { &self.input }
}

impl std::ops::DerefMut for Record<'_> {
    fn deref_mut(&mut self) -> &mut Self::Target { &mut self.input }
}

impl<'a> Record<'a> {
    fn field(&mut self) -> Option<&'a str> {
        if self.live { self.input.text() } else { self.input.field() }
    }

    fn optional(&mut self) -> Option<Option<&'a str>> {
        Some(if self.bit()? { Some(self.field()?) } else { None })
    }

    fn length(&mut self) -> Option<u32> {
        if !self.live { return self.input.length(); }
        let count = u32::from_le_bytes(self.take()?);
        (count as usize <= self.input.0.len()).then_some(count)
    }
}

#[derive(Default)]
struct Fields<'a>(Vec<(&'static str, Vec<Node<'a>>)>);

impl<'a> Fields<'a> {
    fn put(&mut self, key: &'static str, value: Node<'a>) {
        self.set(key, vec![value]);
    }

    fn set(&mut self, key: &'static str, value: Vec<Node<'a>>) {
        if let Some((_, old)) = self.0.iter_mut().find(|(k, _)| *k == key) {
            *old = value;
        } else {
            self.0.push((key, value));
        }
    }

    fn optional(&mut self, key: &'static str, value: Option<&'a str>) {
        if let Some(s) = value {
            self.put(key, Text(s));
        }
    }

    fn finish(self) -> Vec<Node<'a>> {
        let mut nodes = Vec::with_capacity(1 + 2 * self.0.len());
        nodes.push(Object(self.0.len()));
        for (k, v) in self.0 {
            nodes.push(Text(k));
            nodes.extend(v);
        }
        nodes
    }

    fn size(&mut self, input: &mut Record<'_>) -> Option<()> {
        for key in ["width", "height"] {
            if let Some(n) = input.optional_long()? {
                self.put(key, Integer(n));
            }
        }
        Some(())
    }

    fn media<'i: 'a>(&mut self, input: &mut Record<'i>) -> Option<()> {
        let missing = if input.bit()? {
            "(File unavailable, please try again later)"
        } else {
            "(File not included. Change data exporting settings to download.)"
        };
        let kind = input.tag()?;
        match kind {
            0 => {
                self.put("photo", Text(input.optional()?.unwrap_or(missing)));
                self.size(input)?;
            }
            1..=3 => {
                let thumb = input.optional()?;
                self.put("file", Text(input.optional()?.unwrap_or(missing)));
                self.put(
                    "media_type",
                    Text(match kind {
                        1 => "video_file",
                        2 => "animation",
                        _ => "video_message",
                    }),
                );
                self.optional("thumbnail", thumb);
                if kind != 2 {
                    self.optional("duration", input.optional()?);
                }
                if kind == 1 {
                    self.size(input)?;
                }
            }
            4 => {
                let src = input.optional()?;
                let thumb = input.optional()?;
                self.put("file", Text(src.unwrap_or(missing)));
                self.put("media_type", Text("sticker"));
                if src.is_none() {
                    self.optional("thumbnail", thumb);
                }
                self.size(input)?;
                self.optional("sticker_emoji", input.optional()?);
            }
            5..=7 => {
                self.put("file", Text(input.optional()?.unwrap_or(missing)));
                if kind == 7 {
                    self.optional("thumbnail", input.optional()?);
                    self.put("file_name", Text(input.field()?));
                } else if kind == 6 {
                    self.put("media_type", Text("audio_file"));
                    self.put("title", Text(input.field()?));
                } else {
                    self.put("media_type", Text("voice_message"));
                }
                self.put("status", Text(input.field()?));
            }
            8 => self.set(
                "contact_information",
                vec![
                    Object(3),
                    Text("first_name"),
                    Text(input.field()?),
                    Text("last_name"),
                    Text(input.field()?),
                    Text("phone_number"),
                    Text(input.field()?),
                ],
            ),
            9 => {
                let mut loc = Fields::default();
                for key in ["latitude", "longitude"] {
                    let n = f64::from_le_bytes(input.take()?);
                    if n.is_finite() {
                        loc.put(key, Number(n));
                    }
                }
                let title = input.field()?;
                if !title.is_empty() {
                    loc.put("title", Text(title));
                }
                loc.optional("address", input.optional()?);
                self.set("location_information", loc.finish());
            }
            10 | 11 => {
                let todo = kind == 11;
                let mut poll = Fields::default();
                poll.put(if todo { "title" } else { "question" }, Text(input.field()?));
                if !todo {
                    poll.put("closed", Bool(input.bit()?));
                    if input.bit()? {
                        poll.put("total_voters", Integer(input.int()?.into()));
                    }
                }
                let count = input.length()?;
                let mut answers = vec![List(count as usize)];
                for _ in 0..count {
                    let text = Text(input.field()?);
                    if todo {
                        answers.extend([Object(2), Text("text"), text, Text("completed"), Bool(input.bit()?)]);
                    } else if input.bit()? {
                        answers.extend([
                            Object(3),
                            Text("text"),
                            text,
                            Text("voters"),
                            Integer(input.int()?.into()),
                            Text("chosen"),
                            Bool(input.bit()?),
                        ]);
                    } else {
                        answers.extend([Object(1), Text("text"), text]);
                    }
                }
                poll.set("answers", answers);
                self.set(if todo { "todo_list" } else { "poll" }, poll.finish());
            }
            12 => {
                let mut web = Fields::default();
                for key in ["site_name", "title", "description", "url", "photo"] {
                    web.optional(key, input.optional()?);
                }
                if !web.0.is_empty() {
                    self.set("webpage", web.finish());
                }
            }
            13 => {
                self.put("media_type", Text("unsupported"));
                self.put("title", Text(input.field()?));
                self.optional("status", input.optional()?);
            }
            _ => return None,
        }
        Some(())
    }
}

fn message(input: &mut Record<'_>, writer: &mut Writer, out: &mut Vec<u8>, previous: bool) -> Option<()> {
    let id = input.int()?;
    let time = input.int()?.to_string();
    let mut fields = Fields::default();
    fields.put("id", Integer(id.into()));
    fields.put("date", Text(input.field()?));
    fields.put("date_unixtime", Text(&time));
    if let Some(action) = input.optional()? {
        fields.put("type", Text("service"));
        fields.put("action", Text(action));
        writer.message(&fields.finish(), out, previous);
        return Some(());
    }
    fields.put("type", Text("message"));
    fields.put("from", Text(input.field()?));
    if let Some(id) = input.optional_long()? {
        fields.put("from_id", Integer(id));
    }
    for key in ["forwarded_from", "via_bot", "signature"] {
        fields.optional(key, input.optional()?);
    }
    if input.bit()? {
        fields.put("reply_to_message_id", Integer(input.int()?.into()));
    }
    if let Some(id) = input.optional_long()? {
        fields.put("reply_to_peer_id", Integer(id));
    }
    if input.bit()? {
        fields.put("edited", Bool(true));
    }
    let data = input.record()?;
    let (text, runs) = if input.live {
        let mut body = Input(data);
        let text = body.text()?;
        let runs = (!body.0.is_empty()).then(|| message_runs(data).unwrap_or_default());
        (text, runs)
    } else {
        let body = segments(data, BodyFormat::Json, out)?;
        (body.text, body.runs)
    };
    fields.put("text", Text(text));
    if let Some(runs) = &runs {
        let mut nodes = vec![List(runs.len())];
        for run in runs {
            run.nodes(&mut nodes);
        }
        fields.set("text_entities", nodes);
    }
    let reactions = input.length()?;
    if reactions > 0 {
        let mut values = vec![List(reactions as usize)];
        for _ in 0..reactions {
            let count = Integer(input.int()?.into());
            match input.tag()? {
                0 => values.extend([
                    Object(3),
                    Text("type"),
                    Text("emoji"),
                    Text("emoji"),
                    Text(input.field()?),
                    Text("count"),
                    count,
                ]),
                1 => values.extend([
                    Object(3),
                    Text("type"),
                    Text("custom_emoji"),
                    Text("document_id"),
                    Integer(input.long()?),
                    Text("count"),
                    count,
                ]),
                2 => values.extend([Object(2), Text("type"), Text("paid"), Text("count"), count]),
                _ => return None,
            }
        }
        fields.set("reactions", values);
    }
    for _ in 0..input.length()? {
        fields.media(input)?;
    }
    if input.bit()? {
        let complete = input.bit()?;
        let count = input.length()?;
        if !complete || count > 0 {
            let mut blocks = vec![Object(2), Text("part"), Bool(!complete), Text("blocks"), List(count as usize)];
            for _ in 0..count {
                let mut block = Fields::default();
                block.put("type", Text(input.field()?));
                let text = input.field()?;
                let credit = input.field()?;
                if !text.is_empty() || !credit.is_empty() {
                    block.set("caption", vec![Object(2), Text("text"), Text(text), Text("credit"), Text(credit)]);
                }
                block.media(input)?;
                blocks.extend(block.finish());
            }
            fields.set("rich_message", blocks);
        }
    }
    writer.message(&fields.finish(), out, previous);
    Some(())
}

use crate::{Configuration, Event, Input, Parameters, Reply, ReplyKind, Viewport};
use telegram_isolated_payload::Row;

fn viewport(row: &mut Row<'_>, value: Viewport) {
    row.double(value.width);
    row.double(value.height);
    row.double(value.scale);
}

fn parameters(row: &mut Row<'_>, entries: &Parameters<'_>) {
    row.list(entries, |row, &(key, value)| {
        row.text(key);
        row.text(value);
    });
}

fn configuration(row: &mut Row<'_>, c: &Configuration<'_>) {
    viewport(row, c.viewport);
    row.text(c.theme);
    row.text(c.locale);
    row.list(&c.features, |row, feature| row.text(feature));
    row.integer(c.memory_limit);
    row.integer(c.maximum_timers);
    for value in [c.cpu_limit, c.cpu_quota, c.cpu_quota_window, c.cpu_kill_after, c.main_thread_quota] {
        row.double(value);
    }
    for flag in
        [c.visible, c.strict, c.profile, c.copy, c.preview, c.can_query, c.background_query, c.wallet, c.viewer_premium]
    {
        row.flag(flag);
    }
    for value in c.safe_area {
        row.double(value);
    }
    parameters(row, &c.theme_parameters);
    parameters(row, &c.local_storage);
    parameters(row, &c.session_storage);
    for text in [c.chat_data, c.public_data, c.chat_type, c.viewer_first_name, c.viewer_last_name, c.viewer_username] {
        row.optional(text, Row::text);
    }
    row.optional(c.viewer_id, Row::integer);
}

pub fn input(body: &[u8]) -> Option<Vec<u8>> {
    let message = Input::decode(body)?;
    let mut row = Row::new(body);
    row.word(u32::from(body[0]));
    match &message {
        Input::Prewarm | Input::CollectGarbage => {}
        Input::Open { features, backend } => {
            row.text(features);
            row.text(backend);
        }
        Input::Start { html, config } => {
            row.text(html);
            configuration(&mut row, config);
        }
        Input::Event(text) | Input::Resize(text) | Input::Stop(text) | Input::Morph(text) | Input::Evaluate(text) => {
            row.text(text);
        }
        Input::ActivationEvent { json, gesture } => {
            row.text(json);
            row.integer(*gesture);
        }
        Input::Frame(time) => row.double(*time),
        Input::Viewport(value) => viewport(&mut row, *value),
        Input::Theme(name, params) => {
            row.text(name);
            parameters(&mut row, params);
        }
        Input::ContentSafeArea(area) => area.iter().for_each(|&value| row.double(value)),
        Input::Data { chat, public } => {
            row.optional(*chat, Row::text);
            row.optional(*public, Row::text);
        }
        Input::Visible(on) | Input::Press(on) => row.flag(*on),
        Input::Answer { request, answered, result, failure } => {
            row.integer(*request);
            row.flag(*answered);
            row.optional(*result, Row::text);
            row.optional(*failure, Row::text);
        }
    }
    Some(row.words)
}

pub fn event(message: &[u8]) -> Option<Vec<u8>> {
    let (kind, body) = message.split_first_chunk::<2>()?;
    let kind = u16::from_be_bytes(*kind);
    let event = Event::decode(kind, body)?;
    let mut row = Row::new(body);
    row.word(u32::from(kind));
    match event {
        Event::TaskStarted | Event::TaskCompleted | Event::RequestsFrame | Event::Loaded => {}
        Event::Ops(json, canvas) => {
            row.text(json);
            row.optional(canvas, Row::bytes);
        }
        Event::BinaryOps(words, strings, canvas) => {
            row.bytes(words);
            row.bytes(strings);
            row.optional(canvas, Row::bytes);
        }
        Event::Listen(text)
        | Event::PreventDefault(text)
        | Event::Anim(text)
        | Event::CopyText(text)
        | Event::ResizeAnchor(text)
        | Event::Died(text) => row.text(text),
        Event::Log(first, second) | Event::Diag(first, second) => {
            row.text(first);
            row.text(second);
        }
        Event::Bridge(method, args) => {
            row.text(method);
            row.bytes(args);
        }
        Event::Request(id, data, wallet) => {
            row.integer(id);
            row.text(data);
            row.flag(wallet);
        }
        Event::Wallet(id, payload) => {
            row.integer(id);
            row.bytes(payload);
        }
        Event::Storage(data) | Event::Stats(data) => row.bytes(data),
        Event::WatchesPublicData(on) => row.flag(on),
    }
    Some(row.words)
}

pub fn reply(message: &[u8]) -> Option<Vec<u8>> {
    let (&kind, body) = message.split_first()?;
    let kind = match kind {
        0 => ReplyKind::Flag,
        1 => ReplyKind::Text,
        2 => ReplyKind::Answer,
        _ => return None,
    };
    let reply = Reply::decode(kind, body)?;
    let mut row = Row::new(body);
    match reply {
        Reply::Flag(on) => row.flag(on),
        Reply::Text(text) => row.optional(text, Row::text),
        Reply::Answer(json, binary) => {
            row.text(json);
            row.optional(binary, Row::bytes);
        }
    }
    Some(row.words)
}

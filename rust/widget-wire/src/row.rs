use crate::reply;
use crate::request::Request;
use telegram_isolated_payload::{Reader, Row};

const MAX_THEME_BYTES: usize = 4096;

pub fn request(body: &[u8]) -> Option<Vec<u8>> {
    let request = Request::decode(body, crate::request::MAX_REQUEST_BYTES)?;
    let mut row = Row::new(body);
    let mut name = Reader(body);
    row.bytes(name.bytes(body.len())?);
    row.optional(request.text, Row::text);
    row.optional(request.texts, |row, texts| row.list(&texts, |row, text| row.text(text)));
    row.optional(request.flag, Row::flag);
    for data in [request.words, request.strings, request.canvas] {
        row.optional(data, Row::bytes);
    }
    row.finish()
}

pub fn reply(body: &[u8]) -> Option<Vec<u8>> {
    let reply = reply::decode(body, reply::MAX_REPLY_BYTES)?;
    let mut row = Row::new(body);
    row.integer(reply.nodes);
    row.double(reply.cpu_ms);
    row.optional(reply.text, Row::text);
    row.optional(reply.stopped, Row::text);
    for numbers in [reply.canvas_ids, reply.canvas_keys] {
        row.optional(numbers, |row, numbers| row.list(&numbers, |row, &number| row.integer(number)));
    }
    row.list(&reply.diagnostics, |row, fields| row.list(fields, |row, field| row.text(field)));
    row.finish()
}

pub fn open_options(body: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader(body);
    let theme = reader.text(MAX_THEME_BYTES)?;
    let shared = reader.flag()?;
    let icons = reader.flag()?;
    let mut row = Row::new(body);
    row.text(theme);
    row.flag(shared);
    row.flag(icons);
    reader.end(())?;
    row.finish()
}

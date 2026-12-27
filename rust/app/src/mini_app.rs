use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use loom_mini_app_rules::json::{self, Json};
use loom_mini_app_rules::{media, reply, rules, security, text};
use std::str;

const DEPTH_LIMIT: usize = 512;

struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        Some(head)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    fn bool(&mut self) -> Option<bool> {
        match self.u8()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn i32(&mut self) -> Option<i32> {
        let b: [u8; 4] = self.take(4)?.try_into().ok()?;
        Some(i32::from_le_bytes(b))
    }

    fn i64(&mut self) -> Option<i64> {
        let b: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(i64::from_le_bytes(b))
    }

    fn u64(&mut self) -> Option<u64> {
        let b: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(u64::from_le_bytes(b))
    }

    fn f64(&mut self) -> Option<f64> {
        Some(f64::from_bits(self.u64()?))
    }

    fn len(&mut self) -> Option<usize> {
        self.u64()?.try_into().ok()
    }

    fn str(&mut self) -> Option<&'a str> {
        let n = self.len()?;
        str::from_utf8(self.take(n)?).ok()
    }

    fn opt_str(&mut self) -> Option<Option<&'a str>> {
        if self.bool()? {
            Some(Some(self.str()?))
        } else {
            Some(None)
        }
    }

    fn opt_i64(&mut self) -> Option<Option<i64>> {
        if self.bool()? {
            Some(Some(self.i64()?))
        } else {
            Some(None)
        }
    }

    fn site(&mut self) -> Option<security::Site<'a>> {
        Some(security::Site {
            scheme: self.opt_str()?,
            host: self.opt_str()?,
            port: self.opt_i64()?,
        })
    }

    fn str_list(&mut self) -> Option<Vec<&'a str>> {
        let n = self.len()?;
        if n > self.rest.len() / 8 {
            return None;
        }
        let mut out = Vec::with_capacity(n);
        for _ in 0..n {
            out.push(self.str()?);
        }
        Some(out)
    }

    fn json(&mut self, depth: usize) -> Option<Json> {
        if depth > DEPTH_LIMIT {
            return None;
        }
        match self.u8()? {
            0 => Some(Json::Null),
            1 => Some(Json::Bool(self.bool()?)),
            2 => Some(Json::from_i64(self.i64()?)),
            3 => Some(Json::from_f64(self.f64()?)),
            4 => Some(Json::String(self.str()?.to_owned())),
            5 => {
                let n = self.len()?;
                if n > self.rest.len() {
                    return None;
                }
                let mut items = Vec::with_capacity(n);
                for _ in 0..n {
                    items.push(self.json(depth + 1)?);
                }
                Some(Json::Array(items))
            }
            6 => {
                let n = self.len()?;
                if n > self.rest.len() / 9 {
                    return None;
                }
                let mut pairs = Vec::with_capacity(n);
                for _ in 0..n {
                    let k = self.str()?.to_owned();
                    let v = self.json(depth + 1)?;
                    pairs.push((k, v));
                }
                Some(Json::Object(pairs))
            }
            _ => None,
        }
    }
}

fn push_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_i32(out: &mut Vec<u8>, value: i32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, s: &str) {
    push_u64(out, s.len() as u64);
    out.extend_from_slice(s.as_bytes());
}

fn push_opt_str(out: &mut Vec<u8>, s: Option<&str>) {
    match s {
        Some(v) => {
            out.push(1);
            push_str(out, v);
        }
        None => out.push(0),
    }
}

fn push_event(out: &mut Vec<u8>, event: reply::Event) {
    push_str(out, &event.name);
    push_str(out, &event.data);
}

fn storage_kind(code: u8) -> Option<reply::StorageKind> {
    match code {
        0 => Some(reply::StorageKind::Device),
        1 => Some(reply::StorageKind::Secure),
        _ => None,
    }
}

fn storage_op(code: u8) -> Option<rules::StorageOperation> {
    match code {
        0 => Some(rules::StorageOperation::Save),
        1 => Some(rules::StorageOperation::Get),
        2 => Some(rules::StorageOperation::Clear),
        3 => Some(rules::StorageOperation::Restore),
        _ => None,
    }
}

fn storage_failure_code(f: reply::StorageFailure) -> u8 {
    match f {
        reply::StorageFailure::Unknown => 0,
        reply::StorageFailure::Quota => 1,
        reply::StorageFailure::Key => 2,
        reply::StorageFailure::Value => 3,
        reply::StorageFailure::StorageNotEmpty => 4,
        reply::StorageFailure::RestoreUnavailable => 5,
        reply::StorageFailure::RestoreCancelled => 6,
    }
}

fn storage_failure(code: u8) -> Option<reply::StorageFailure> {
    match code {
        0 => Some(reply::StorageFailure::Unknown),
        1 => Some(reply::StorageFailure::Quota),
        2 => Some(reply::StorageFailure::Key),
        3 => Some(reply::StorageFailure::Value),
        4 => Some(reply::StorageFailure::StorageNotEmpty),
        5 => Some(reply::StorageFailure::RestoreUnavailable),
        6 => Some(reply::StorageFailure::RestoreCancelled),
        _ => None,
    }
}

fn download_kind_code(k: rules::DownloadKind) -> u8 {
    match k {
        rules::DownloadKind::Photo => 0,
        rules::DownloadKind::Video => 1,
        rules::DownloadKind::File => 2,
    }
}

fn button_kind_code(k: rules::ButtonKind) -> u8 {
    match k {
        rules::ButtonKind::Default => 0,
        rules::ButtonKind::Destructive => 1,
        rules::ButtonKind::Ok => 2,
        rules::ButtonKind::Close => 3,
        rules::ButtonKind::Cancel => 4,
    }
}

pub fn parse(mode: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || match mode {
            0 => json::object(input),
            1 => {
                let mut r = Reader { rest: input };
                let value = r.json(0)?;
                (r.rest.is_empty() && matches!(value, Json::Object(_))).then_some(value)
            }
            _ => None,
        },
    )
}

pub fn call(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let holder = if id == 0 {
            None
        } else {
            Some(find::<Json>(id)?)
        };
        let payload = holder.as_deref();
        let mut r = Reader { rest: input };
        let op = r.u8()?;
        let mut out = Vec::new();
        match op {
            0 => {
                let key = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(
                    &mut out,
                    payload.and_then(|p| p.get(key)).and_then(Json::string),
                );
            }
            1 => {
                let key = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match payload.and_then(|p| p.get(key)).and_then(Json::boolean) {
                    Some(v) => {
                        out.push(1);
                        out.push(u8::from(v));
                    }
                    None => out.push(0),
                }
            }
            2 => {
                let bot = r.opt_str()?;
                let cfg = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(rules::is_verify_age_bot(bot, cfg)));
            }
            3 => {
                let min_age = r.i32()?;
                let is_bot = r.bool()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::verify_age(payload, min_age, is_bot) {
                    Some(v) => {
                        out.push(1);
                        out.push(u8::from(v));
                    }
                    None => out.push(0),
                }
            }
            4 => {
                let path = r.str()?;
                let prefix = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(&mut out, rules::telegram_link(path, prefix).as_deref());
            }
            5 => {
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::open_link(payload) {
                    Some(link) => {
                        out.push(1);
                        push_str(&mut out, link.url);
                        push_str(&mut out, &link.scheme);
                        out.push(u8::from(link.try_instant_view));
                    }
                    None => out.push(0),
                }
            }
            6 => {
                let raw = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(&mut out, rules::sanitize_download_file_name(raw).as_deref());
            }
            7 => {
                let name = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(download_kind_code(rules::download_kind(name)));
            }
            8 => {
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::download_request(payload) {
                    None => out.push(0),
                    Some(rules::Download::Reject) => out.push(1),
                    Some(rules::Download::File {
                        url,
                        file_name,
                        kind,
                    }) => {
                        out.push(2);
                        push_str(&mut out, url);
                        push_str(&mut out, &file_name);
                        out.push(download_kind_code(kind));
                    }
                }
            }
            9 => {
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::share_to_story(payload) {
                    Some(s) => {
                        out.push(1);
                        push_str(&mut out, s.media_url);
                        push_opt_str(&mut out, s.text);
                    }
                    None => out.push(0),
                }
            }
            10 => {
                let bot = r.opt_str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::switch_inline_query(payload, bot) {
                    Some(s) => {
                        out.push(1);
                        push_str(&mut out, &s.input_text);
                        push_u64(&mut out, s.chat_types.len() as u64);
                        for t in &s.chat_types {
                            push_str(&mut out, t);
                        }
                    }
                    None => out.push(0),
                }
            }
            11 => {
                let raw = r.opt_str()?;
                let is_simple = r.bool()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(&mut out, rules::send_data(raw, is_simple).as_deref());
            }
            12 => {
                let is_simple = r.bool()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(
                    &mut out,
                    rules::send_data_payload(payload, is_simple).as_deref(),
                );
            }
            13 => {
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::custom_method(payload) {
                    Some(m) => {
                        out.push(1);
                        push_str(&mut out, &m.request_id);
                        push_str(&mut out, &m.method);
                        push_str(&mut out, &m.params);
                    }
                    None => out.push(0),
                }
            }
            14 => {
                let bot_id = r.i64()?;
                let values = r.json(0)?;
                if !r.rest.is_empty() {
                    return None;
                }
                let Json::Array(items) = values else {
                    return None;
                };
                out.push(u8::from(rules::is_whitelisted_bot(
                    Some(bot_id),
                    Some(&items),
                )));
            }
            15 => {
                let default_title = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::popup(payload, default_title) {
                    Some(p) => {
                        out.push(1);
                        push_str(&mut out, &p.title);
                        push_str(&mut out, &p.message);
                        push_u64(&mut out, p.buttons.len() as u64);
                        for b in &p.buttons {
                            push_str(&mut out, &b.id);
                            out.push(button_kind_code(b.kind));
                            push_opt_str(&mut out, b.title.as_deref());
                        }
                    }
                    None => out.push(0),
                }
            }
            16 => {
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::biometry_token_update(payload) {
                    None => out.push(0),
                    Some(rules::BiometryToken::Invalid) => out.push(1),
                    Some(rules::BiometryToken::Update(token)) => {
                        out.push(2);
                        push_str(&mut out, token);
                    }
                }
            }
            17 => {
                let op_code = storage_op(r.u8()?)?;
                let has_bot = r.bool()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::storage_request(op_code, payload, has_bot) {
                    None => out.push(0),
                    Some(rules::StorageDecision::Fail { request_id, error }) => {
                        out.push(1);
                        push_str(&mut out, request_id);
                        out.push(storage_failure_code(error));
                    }
                    Some(rules::StorageDecision::Save {
                        request_id,
                        key,
                        value,
                    }) => {
                        out.push(2);
                        push_str(&mut out, request_id);
                        push_str(&mut out, key);
                        push_opt_str(&mut out, value);
                    }
                    Some(rules::StorageDecision::Get { request_id, key }) => {
                        out.push(3);
                        push_str(&mut out, request_id);
                        push_str(&mut out, key);
                    }
                    Some(rules::StorageDecision::Clear { request_id }) => {
                        out.push(4);
                        push_str(&mut out, request_id);
                    }
                    Some(rules::StorageDecision::Restore { request_id, key }) => {
                        out.push(5);
                        push_str(&mut out, request_id);
                        push_str(&mut out, key);
                    }
                }
            }
            18 => {
                let ts = r.i32()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match rules::parse_emoji_status(payload, ts) {
                    Ok(s) => {
                        out.push(1);
                        push_i64(&mut out, s.file_id);
                        match s.duration {
                            Some(d) => {
                                out.push(1);
                                push_i32(&mut out, d);
                            }
                            None => out.push(0),
                        }
                    }
                    Err(e) => {
                        out.push(0);
                        out.push(match e {
                            rules::EmojiFailure::InvalidEmoji => 0,
                            rules::EmojiFailure::InvalidDuration => 1,
                        });
                    }
                }
            }
            19 => {
                let url = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(media::is_allowed(url)));
            }
            20 => {
                let host = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match media::parse_canonical_ipv4(host) {
                    Some(b) => {
                        out.push(1);
                        out.extend_from_slice(&b);
                    }
                    None => out.push(0),
                }
            }
            21 => {
                let host = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match media::parse_ipv6(host) {
                    Some(b) => {
                        out.push(1);
                        out.extend_from_slice(&b);
                    }
                    None => out.push(0),
                }
            }
            22 => {
                let b: [u8; 4] = r.take(4)?.try_into().ok()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(media::is_public_ipv4(b)));
            }
            23 => {
                let b: [u8; 16] = r.take(16)?.try_into().ok()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(media::is_public_ipv6(b)));
            }
            24 => {
                let event = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(security::is_sensitive(event)));
            }
            25 => {
                let scheme = r.opt_str()?;
                let host = r.opt_str()?;
                let port = r.opt_i64()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(&mut out, security::origin(scheme, host, port).as_deref());
            }
            26 => {
                let launch = r.site()?;
                let target = r.site()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(security::is_www_counterpart(launch, target)));
            }
            27 => {
                let value = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_str(&mut out, &text::script_string(value));
            }
            28 => {
                let event = r.str()?;
                let data = r.opt_str()?;
                let same_origin = r.bool()?;
                let origin = r.opt_str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(
                    &mut out,
                    security::response_script(event, data, same_origin, origin).as_deref(),
                );
            }
            29 => {
                let event = r.str()?;
                let same_origin = r.bool()?;
                let main_frame = r.bool()?;
                let trusted = r.str_list()?;
                let msg = r.opt_str()?;
                let cur = r.opt_str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(security::accepts(
                    event,
                    same_origin,
                    main_frame,
                    &trusted,
                    msg,
                    cur,
                )));
            }
            30 => {
                let event = r.str()?;
                let same_origin = r.bool()?;
                let trusted = r.str_list()?;
                let cur = r.opt_str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                out.push(u8::from(security::permits_response(
                    event,
                    same_origin,
                    &trusted,
                    cur,
                )));
            }
            31 => {
                let event = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                match security::rejection(event, payload) {
                    Some(ev) => {
                        out.push(1);
                        push_event(&mut out, ev);
                    }
                    None => out.push(0),
                }
            }
            32 => {
                let event = r.str()?;
                let same_origin = r.bool()?;
                let main_frame = r.bool()?;
                let sender = r.opt_str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_opt_str(
                    &mut out,
                    security::rejection_script(event, payload, same_origin, main_frame, sender)
                        .as_deref(),
                );
            }
            33 => {
                let value = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_str(&mut out, &text::json_string(value));
            }
            34 => {
                let value = r.json(0)?;
                if !r.rest.is_empty() {
                    return None;
                }
                let encoded = if value.is_finite() {
                    reply::encode_object(&value)
                } else {
                    "{}".to_owned()
                };
                push_str(&mut out, &encoded);
            }
            35 => {
                let n = r.len()?;
                if n > r.rest.len() / 16 {
                    return None;
                }
                let mut pairs = Vec::with_capacity(n);
                for _ in 0..n {
                    pairs.push((r.str()?, r.str()?));
                }
                if !r.rest.is_empty() {
                    return None;
                }
                push_event(&mut out, reply::theme_changed(&pairs));
            }
            36 => {
                let content = r.bool()?;
                let top = r.f64()?;
                let bottom = r.f64()?;
                let left = r.f64()?;
                let right = r.f64()?;
                if !r.rest.is_empty() {
                    return None;
                }
                let ev = if content {
                    reply::content_safe_area_changed(top, bottom, left, right)
                } else {
                    reply::safe_area_changed(top, bottom, left, right)
                };
                push_event(&mut out, ev);
            }
            37 => {
                let available = r.bool()?;
                let kind = r.str()?;
                let req = r.bool()?;
                let grant = r.bool()?;
                let saved = r.bool()?;
                let dev = r.opt_str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_event(
                    &mut out,
                    reply::biometry_info(available, kind, req, grant, saved, dev),
                );
            }
            38 => {
                let req_id = r.str()?;
                let result_json = r.str()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_event(&mut out, reply::custom_method_invoked(req_id, result_json));
            }
            39 => {
                let kind = storage_kind(r.u8()?)?;
                let req_id = r.str()?;
                let val = r.opt_str()?;
                let can_restore = r.bool()?;
                if !r.rest.is_empty() {
                    return None;
                }
                push_event(
                    &mut out,
                    reply::storage_key_received(kind, req_id, val, can_restore),
                );
            }
            40 => {
                let sub = r.u8()?;
                let ev = match sub {
                    0 => {
                        let v = r.bool()?;
                        reply::fullscreen_changed(v)
                    }
                    1 => {
                        let v = r.opt_str()?;
                        reply::popup_closed(v)
                    }
                    2 => {
                        let s = r.str()?;
                        reply::biometry_token_updated(s)
                    }
                    3 => {
                        let s = r.str()?;
                        let t = r.opt_str()?;
                        reply::biometry_auth_requested(s, t)
                    }
                    4 => {
                        let s = r.str()?;
                        reply::file_download_requested(s)
                    }
                    5 => {
                        let a = r.bool()?;
                        reply::write_access_requested(a)
                    }
                    6 => {
                        let s = r.bool()?;
                        reply::phone_requested(s)
                    }
                    7 => {
                        let id = r.str()?;
                        let t = r.opt_str()?;
                        reply::clipboard_text_received(id, t)
                    }
                    8 => {
                        let k = storage_kind(r.u8()?)?;
                        let id = r.str()?;
                        reply::storage_key_saved(k, id)
                    }
                    9 => {
                        let id = r.str()?;
                        let v = r.opt_str()?;
                        reply::storage_key_restored(id, v)
                    }
                    10 => {
                        let k = storage_kind(r.u8()?)?;
                        let id = r.str()?;
                        reply::storage_cleared(k, id)
                    }
                    11 => {
                        let k = storage_kind(r.u8()?)?;
                        let id = r.str()?;
                        let e = storage_failure(r.u8()?)?;
                        reply::storage_failed(k, id, e)
                    }
                    12 => {
                        let id = r.str()?;
                        let e = r.str()?;
                        reply::custom_method_failed(id, e)
                    }
                    13 => {
                        let s = r.str()?;
                        let st = r.str()?;
                        reply::invoice_closed(s, st)
                    }
                    14 => {
                        let id = r.str()?;
                        let s = r.bool()?;
                        reply::requested_chat(id, s)
                    }
                    15 => {
                        let e = r.str()?;
                        reply::prepared_message_failed(e)
                    }
                    16 => {
                        let e = r.str()?;
                        reply::emoji_status_failed(e)
                    }
                    17 => {
                        let s = r.str()?;
                        reply::emoji_status_access_requested(s)
                    }
                    _ => return None,
                };
                if !r.rest.is_empty() {
                    return None;
                }
                push_event(&mut out, ev);
            }
            41 => {
                let event = r.str()?;
                if !r.rest.is_empty() { return None; }
                out.push(u8::from(security::works_while_hidden(event)));
            }
            _ => return None,
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn duplicate_keys_are_parsed_once_and_malformed_inputs_refused() {
        let h = answer_id(parse(0, br#"{"passed":false,"passed":true,"age":21}"#)).unwrap();
        let mut req = vec![3];
        push_i32(&mut req, 18);
        req.push(1);
        let out = find::<Vec<u8>>(answer_id(call(h, &req)).unwrap()).unwrap();
        assert_eq!(out.as_slice(), &[1, 1]);

        assert!(answer_id(parse(0, b"[]")).is_none());
        assert!(answer_id(parse(0, b"{")).is_none());
        assert!(answer_id(call(u64::MAX, &req)).is_none());
        assert!(answer_id(call(0, &[255])).is_none());

        let mut url_ok = vec![19];
        push_str(&mut url_ok, "https://cdn.example.com/a.png");
        assert_eq!(
            find::<Vec<u8>>(answer_id(call(0, &url_ok)).unwrap())
                .unwrap()
                .as_slice(),
            &[1]
        );
        let mut url_bad = vec![19];
        push_str(&mut url_bad, "https://127.0.0.1/a.png");
        assert_eq!(
            find::<Vec<u8>>(answer_id(call(0, &url_bad)).unwrap())
                .unwrap()
                .as_slice(),
            &[0]
        );
    }
}

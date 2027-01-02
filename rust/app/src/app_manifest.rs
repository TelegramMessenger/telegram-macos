use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_app_manifest::{
    CallTarget, Catalog, Channel, ChannelEnd, ChannelFinish, CompileFailure, Decision, DenyReason,
    Failure, Frame, Manifest, Message, Policy, ReadTarget, Reader, ReceiveAction, RequestKind,
    SendAction, Session, SessionEffect, SessionPhase, TargetLookup, WireError, encode_fields,
    filter_grants, icon_size, valid_id, valid_source, valid_title,
};
use telegram_script_arguments::{Kind, Parameter};

loom_bridge::border! {
    answer telegram_loom_app_manifest = manifest;
}

loom_bridge::border! {
    fill telegram_loom_app_id = app_op;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&head, tail) = rest.split_first()?;
    *rest = tail;
    Some(head)
}

fn read_u32(rest: &mut &[u8]) -> Option<u32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(u32::from_le_bytes(*head))
}

fn read_u64(rest: &mut &[u8]) -> Option<u64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(u64::from_le_bytes(*head))
}

fn read_i64(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(i64::from_le_bytes(*head))
}

fn read_bytes<'a>(rest: &mut &'a [u8]) -> Option<&'a [u8]> {
    let len = usize::try_from(read_u32(rest)?).ok()?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    Some(head)
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    std::str::from_utf8(read_bytes(rest)?).ok()
}

fn read_strings<'a>(rest: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = usize::try_from(read_u32(rest)?).ok()?;
    if count > rest.len() / 4 {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(read_str(rest)?);
    }
    Some(out)
}

fn read_tail_params(rest: &[u8]) -> Option<Vec<Parameter>> {
    if !rest.len().is_multiple_of(2) {
        return None;
    }
    let mut out = Vec::with_capacity(rest.len() / 2);
    for pair in rest.chunks_exact(2) {
        let &kind = Kind::ALL.get(usize::from(pair[0]))?;
        out.push(Parameter {
            kind,
            omittable: (pair[1] & 1) != 0,
            nullable: (pair[1] & 2) != 0,
        });
    }
    Some(out)
}

enum SingleTarget<'a> {
    None,
    Read { permission: &'a str, parameters: Vec<Parameter> },
    Write(Vec<&'a str>),
    ReadCall,
}

impl TargetLookup for SingleTarget<'_> {
    fn read_target(&self, _name: &str) -> Option<ReadTarget<'_>> {
        match self {
            Self::Read { permission, parameters } => Some(ReadTarget { permission, parameters }),
            _ => None,
        }
    }

    fn write_permissions(&self, _name: &str) -> Option<Vec<&str>> {
        match self {
            Self::Write(accepted) => Some(accepted.clone()),
            _ => None,
        }
    }

    fn has_read(&self, _name: &str) -> bool {
        matches!(self, Self::ReadCall)
    }
}

fn read_frame_target<'a>(message: Message, mut input: &'a [u8]) -> Option<SingleTarget<'a>> {
    if input.is_empty() {
        return Some(SingleTarget::None);
    }
    match message.name() {
        "subscribe" => {
            let permission = read_strings(&mut input)?;
            let parameters = read_tail_params(input)?;
            match permission.as_slice() {
                [] if parameters.is_empty() => Some(SingleTarget::None),
                [perm] => Some(SingleTarget::Read { permission: perm, parameters }),
                _ => None,
            }
        }
        "call" => {
            let accepted = read_strings(&mut input)?;
            let kind = read_u8(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            match kind {
                0 if accepted.is_empty() => Some(SingleTarget::None),
                1 => Some(SingleTarget::Write(accepted)),
                2 if accepted.is_empty() => Some(SingleTarget::ReadCall),
                _ => None,
            }
        }
        _ => None,
    }
}

fn read_allowed(rest: &[u8]) -> Option<Vec<&str>> {
    Some(std::str::from_utf8(rest).ok()?.split_terminator('\0').collect())
}

fn app_op(op: u64, input: &[u8], out: &mut [u8]) -> bool {
    if op & 7 == 6 && op != 6 {
        return out.is_empty() && channel_control(op >> 3, input).unwrap_or(false);
    }
    if op & 7 == 7 && op != 7 {
        return out.is_empty() && session_control(op >> 3, input).unwrap_or(false);
    }
    match op {
        0 => out.is_empty() && std::str::from_utf8(input).is_ok_and(valid_id),
        1 => out.is_empty() && std::str::from_utf8(input).is_ok_and(valid_title),
        2 => out.is_empty() && std::str::from_utf8(input).is_ok_and(valid_source),
        3 => {
            if out.len() != 8 {
                return false;
            }
            let Some((width, height)) = icon_size(input) else {
                return false;
            };
            out[0..4].copy_from_slice(&width.to_le_bytes());
            out[4..8].copy_from_slice(&height.to_le_bytes());
            true
        }
        4 => policy_subscribe(input, out).is_some(),
        5 => policy_call(input, out).is_some(),
        _ => false,
    }
}

fn channel_control(handle: u64, mut input: &[u8]) -> Option<bool> {
    let kept = find::<Mutex<Channel>>(handle)?;
    let mut channel = kept.lock().unwrap_or_else(PoisonError::into_inner);
    match read_u8(&mut input)? {
        0 if input.is_empty() => Some(channel.start()),
        1 if input.is_empty() => Some(channel.is_open()),
        2 => {
            let count = usize::try_from(read_u64(&mut input)?).ok()?;
            if !input.is_empty() {
                return None;
            }
            channel.flushed(count);
            Some(true)
        }
        _ => None,
    }
}

fn policy_subscribe(mut input: &[u8], out: &mut [u8]) -> Option<()> {
    if out.len() != 1 {
        return None;
    }
    let grants = read_strings(&mut input)?;
    let arg_count = usize::try_from(read_u32(&mut input)?).ok()?;
    let encoded_args = read_bytes(&mut input)?;
    let permission = read_strings(&mut input)?;
    let params = read_tail_params(input)?;
    let target = match permission.as_slice() {
        [] if params.is_empty() => None,
        [perm] => Some(ReadTarget { permission: perm, parameters: &params }),
        _ => return None,
    };
    let decision = Policy::from_grants(&grants).subscribe_store(target, arg_count, encoded_args);
    out[0] = match decision {
        Decision::Allow(RequestKind::Read) => 0,
        Decision::Deny(reason) => reason.code(),
        _ => DenyReason::InvalidArguments.code(),
    };
    Some(())
}

fn policy_call(mut input: &[u8], out: &mut [u8]) -> Option<()> {
    if out.len() != 1 {
        return None;
    }
    let grants = read_strings(&mut input)?;
    let arg_count = usize::try_from(read_u32(&mut input)?).ok()?;
    let encoded_args = read_bytes(&mut input)?;
    let names = read_strings(&mut input)?;
    let target_kind = read_u8(&mut input)?;
    if !input.is_empty() {
        return None;
    }
    let (&name, accepted) = names.split_first()?;
    let target = match target_kind {
        0 if accepted.is_empty() => CallTarget::Unknown,
        1 => CallTarget::Write { accepted_permissions: accepted },
        2 if accepted.is_empty() => CallTarget::Read,
        _ => return None,
    };
    let decision = Policy::from_grants(&grants).call_store(name, target, arg_count, encoded_args);
    out[0] = match decision {
        Decision::Allow(RequestKind::OpenChat) => 0,
        Decision::Allow(RequestKind::Write) => 1,
        Decision::Deny(reason) => reason.code(),
        _ => DenyReason::InvalidArguments.code(),
    };
    Some(())
}

fn manifest(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    if id == 4 && input == [2] {
        return keep(|_: &Mutex<Reader>| 0, || Some(Mutex::new(Reader::default())));
    }
    if id == 5 && input == [0] {
        return keep(|_: &Mutex<Channel>| 0, || Some(Mutex::new(Channel::new())));
    }
    if id == 6 {
        return keep(|_: &Mutex<Session>| 0, || open_session(input));
    }
    bytes(|| match id & 7 {
        0 => {
            let length = usize::try_from(id >> 3).ok()?;
            let (json, names) = input.split_at_checked(length)?;
            let allowed = read_allowed(names)?;
            Some(encode_manifest(Manifest::parse(json, &allowed)))
        }
        1 => {
            let width = read_i64(&mut input)?;
            let height = read_i64(&mut input)?;
            let strings = read_strings(&mut input)?;
            let (app_id, rest) = strings.split_first()?;
            let (title, permissions) = rest.split_first()?;
            let allowed = read_allowed(input)?;
            Some(encode_manifest(Manifest::new(app_id, title, permissions, width, height, &allowed)))
        }
        2 => {
            let width = read_i64(&mut input)?;
            let height = read_i64(&mut input)?;
            let strings = read_strings(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let (&app_id, rest) = strings.split_first()?;
            let (&title, permissions) = rest.split_first()?;
            let app = Manifest {
                id: app_id.to_owned(),
                title: title.to_owned(),
                permissions: permissions.iter().map(|&p| p.to_owned()).collect(),
                width,
                height,
            };
            Some(app.json().into_bytes())
        }
        3 => {
            let list_count = usize::from(read_u8(&mut input)?);
            let mut lists = Vec::with_capacity(list_count);
            for _ in 0..list_count {
                lists.push(read_strings(&mut input)?);
            }
            let allowed = read_allowed(input)?;
            let refs: Vec<&[&str]> = lists.iter().map(Vec::as_slice).collect();
            Some(filter_grants(&refs, &allowed).join("\0").into_bytes())
        }
        4 => wire_op(id >> 3, input),
        5 => channel_op(id >> 3, input),
        6 => session_op(id >> 3, input),
        _ => None,
    })
}

fn wire_op(handle: u64, mut input: &[u8]) -> Option<Vec<u8>> {
    if handle != 0 {
        let kept = find::<Mutex<Reader>>(handle)?;
        let mut reader = kept.lock().unwrap_or_else(PoisonError::into_inner);
        return match reader.append(input) {
            Ok(frames) => encode_frames(&frames),
            Err(error) => Some(vec![wire_error_tag(error)]),
        };
    }
    match read_u8(&mut input)? {
        0 => {
            let message = Message::from_index(read_u8(&mut input)?)?;
            let fields = read_bytes(&mut input)?;
            encode_fields(message, fields, input).ok()
        }
        1 => {
            let header = read_bytes(&mut input)?;
            match Frame::decode(header, input) {
                Ok(frame) => encode_frames(&[frame]),
                Err(error) => Some(vec![wire_error_tag(error)]),
            }
        }
        _ => None,
    }
}

fn channel_op(handle: u64, mut input: &[u8]) -> Option<Vec<u8>> {
    if handle == 0 {
        return None;
    }
    let kept = find::<Mutex<Channel>>(handle)?;
    let mut channel = kept.lock().unwrap_or_else(PoisonError::into_inner);
    match read_u8(&mut input)? {
        1 => {
            let message = Message::from_index(read_u8(&mut input)?)?;
            let fields = read_bytes(&mut input)?;
            match channel.send(message, fields, input) {
                SendAction::Send(encoded) => {
                    let mut out = Vec::with_capacity(1 + encoded.len());
                    out.push(0);
                    out.extend_from_slice(&encoded);
                    Some(out)
                }
                SendAction::Overloaded(done) => Some(encode_finish(done)),
                SendAction::InvalidFrame | SendAction::Closed => Some(vec![2]),
            }
        }
        2 => match channel.receive(input) {
            ReceiveAction::Frames(frames) => encode_frames(&frames),
            ReceiveAction::End(done) => Some(encode_finish(done)),
            ReceiveAction::Ignore => Some(vec![2]),
        },
        3 => {
            let reason = ChannelEnd::from_code(read_u8(&mut input)?)?;
            if !input.is_empty() {
                return None;
            }
            Some(match channel.finish(reason) {
                Some(done) => encode_finish(done),
                None => vec![2],
            })
        }
        _ => None,
    }
}

fn open_session(mut input: &[u8]) -> Option<Mutex<Session>> {
    let width = read_i64(&mut input)?;
    let height = read_i64(&mut input)?;
    let strings = read_strings(&mut input)?;
    let (&app_id, rest) = strings.split_first()?;
    let (&title, permissions) = rest.split_first()?;
    let approved = read_strings(&mut input)?;
    let allowed_bytes = read_bytes(&mut input)?;
    let allowed = read_allowed(allowed_bytes)?;
    if !input.is_empty() {
        return None;
    }
    let app = Manifest {
        id: app_id.to_owned(),
        title: title.to_owned(),
        permissions: permissions.iter().map(|&p| p.to_owned()).collect(),
        width,
        height,
    };
    Some(Mutex::new(Session::new(&app, &approved, &allowed, Catalog::default())))
}

fn session_control(handle: u64, mut input: &[u8]) -> Option<bool> {
    let kept = find::<Mutex<Session>>(handle)?;
    let mut session = kept.lock().unwrap_or_else(PoisonError::into_inner);
    match read_u8(&mut input)? {
        0 if input.is_empty() => Some(session.is_running()),
        1 if input.is_empty() => Some(session.request_probe()),
        2 => {
            let sub = read_i64(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            Some(session.has_subscription(sub))
        }
        3 => {
            let call_id = read_i64(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            Some(session.finish_call(call_id))
        }
        4 => {
            let stamp = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            Some(session.stamp_changed((!stamp.is_empty()).then_some(stamp)))
        }
        5 if input.is_empty() => Some(!session.stop().is_empty()),
        _ => None,
    }
}

fn session_op(handle: u64, mut input: &[u8]) -> Option<Vec<u8>> {
    if handle == 0 {
        return None;
    }
    let kept = find::<Mutex<Session>>(handle)?;
    let mut session = kept.lock().unwrap_or_else(PoisonError::into_inner);
    let effects = match read_u8(&mut input)? {
        0 => {
            let pid = i32::try_from(read_i64(&mut input)?).ok()?;
            if !input.is_empty() {
                return None;
            }
            session.started(pid)
        }
        1 => {
            let reason = ChannelEnd::from_code(read_u8(&mut input)?)?;
            if !input.is_empty() {
                return None;
            }
            session.channel_ended(reason)
        }
        2 if input.is_empty() => session.stop(),
        3 => {
            let parts = read_strings(&mut input)?;
            if !input.is_empty() || parts.is_empty() || parts.len() > 2 {
                return None;
            }
            let stamp = (!parts[0].is_empty()).then(|| parts[0].to_owned());
            let error = parts.get(1).map(|&text| text.to_owned());
            session.begin_reload(stamp, error)
        }
        4 => {
            let generation = read_u64(&mut input)?;
            let outcome = if input.is_empty() {
                Ok(())
            } else {
                let message = read_str(&mut input)?.to_owned();
                let line = read_i64(&mut input)?;
                let column = read_i64(&mut input)?;
                if !input.is_empty() {
                    return None;
                }
                Err(CompileFailure { message, line, column })
            };
            session.finish_compile(generation, outcome)
        }
        5 => {
            let dark = read_u8(&mut input)? != 0;
            if !input.is_empty() {
                return None;
            }
            session.set_dark(dark)
        }
        6 => {
            let element = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            session.tap(element)
        }
        op @ 12..=15 => {
            let message = Message::from_index(read_u8(&mut input)?)?;
            let fields = read_bytes(&mut input)?;
            let target = read_frame_target(message, input)?;
            session.handle_frame_bytes_with(message, fields, (op & 2) != 0, (op & 1) != 0, &target)
        }
        8 => {
            let sub = read_i64(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            session.emit_failed(sub)
        }
        9 => {
            let sub = read_i64(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            session.complete_subscription(sub)
        }
        10 => {
            let reason = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            session.end(reason)
        }
        11 if input.is_empty() => return encode_snapshot(&session),
        _ => return None,
    };
    encode_effects(&effects)
}

fn write_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    out.extend_from_slice(&u32::try_from(text.len()).ok()?.to_le_bytes());
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn write_strings<'a>(out: &mut Vec<u8>, items: impl ExactSizeIterator<Item = &'a str>) -> Option<()> {
    out.extend_from_slice(&u32::try_from(items.len()).ok()?.to_le_bytes());
    for item in items {
        write_str(out, item)?;
    }
    Some(())
}

fn encode_effects(effects: &[SessionEffect]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut count = 0usize;
    for effect in effects {
        match effect {
            SessionEffect::StartWatching => {}
            SessionEffect::Ended { cancel_reads, cancel_calls, .. } => {
                count += cancel_reads.len() + cancel_calls.len() + 1;
            }
            _ => count += 1,
        }
    }
    out.extend_from_slice(&u32::try_from(count).ok()?.to_le_bytes());
    for effect in effects {
        if let Some((code, fields)) = effect.encode_outbound_frame() {
            out.push(3);
            out.extend_from_slice(&u32::try_from(6 + fields.len()).ok()?.to_le_bytes());
            out.push(1);
            out.push(code);
            out.extend_from_slice(&u32::try_from(fields.len()).ok()?.to_le_bytes());
            out.extend_from_slice(&fields);
            continue;
        }
        match effect {
            SessionEffect::Log(text) => {
                out.push(0);
                write_str(&mut out, text)?;
            }
            SessionEffect::Terminate => out.push(1),
            SessionEffect::Stop => out.push(2),
            SessionEffect::Reload => out.push(4),
            SessionEffect::StartWatching => {}
            SessionEffect::Compile { generation, source_id } => {
                out.push(5);
                out.extend_from_slice(&generation.to_le_bytes());
                write_str(&mut out, source_id)?;
            }
            SessionEffect::StartRead { sub, name } => {
                out.push(6);
                out.extend_from_slice(&sub.to_le_bytes());
                write_str(&mut out, name)?;
            }
            SessionEffect::CancelRead(sub) => {
                out.push(7);
                out.extend_from_slice(&sub.to_le_bytes());
            }
            SessionEffect::OpenChat { call_id, peer, message } => {
                out.push(8);
                out.extend_from_slice(&call_id.to_le_bytes());
                match message {
                    Some(text) => write_strings(&mut out, [peer.as_str(), text.as_str()].into_iter())?,
                    None => write_strings(&mut out, [peer.as_str()].into_iter())?,
                }
            }
            SessionEffect::StartWrite { call_id, name } => {
                out.push(9);
                out.extend_from_slice(&call_id.to_le_bytes());
                write_str(&mut out, name)?;
            }
            SessionEffect::CancelCall(call_id) => {
                out.push(10);
                out.extend_from_slice(&call_id.to_le_bytes());
            }
            SessionEffect::DeliverProbe => out.push(11),
            SessionEffect::Ended { cancel_reads, cancel_calls, .. } => {
                for sub in cancel_reads {
                    out.push(7);
                    out.extend_from_slice(&sub.to_le_bytes());
                }
                for call_id in cancel_calls {
                    out.push(10);
                    out.extend_from_slice(&call_id.to_le_bytes());
                }
                out.push(12);
            }
            SessionEffect::SendHello { .. }
            | SessionEffect::SendDocument { .. }
            | SessionEffect::SendDiagnostic(_)
            | SessionEffect::SendComplete(_)
            | SessionEffect::SendTheme(_)
            | SessionEffect::SendTap(_)
            | SessionEffect::ReplyError { .. } => unreachable!(),
        }
    }
    Some(out)
}

fn encode_snapshot(session: &Session) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    match session.phase() {
        SessionPhase::Starting => out.push(0),
        SessionPhase::Running => out.push(1),
        SessionPhase::Ended(reason) => {
            out.push(2);
            write_str(&mut out, reason)?;
        }
    }
    out.extend_from_slice(&session.documents_sent().to_le_bytes());
    match session.last_diagnostic() {
        Some(failure) => {
            out.push(1);
            write_str(&mut out, &failure.message)?;
            out.extend_from_slice(&failure.line.to_le_bytes());
            out.extend_from_slice(&failure.column.to_le_bytes());
        }
        None => out.push(0),
    }
    write_strings(&mut out, session.grants().iter().map(String::as_str))?;
    write_strings(&mut out, session.log().iter().map(String::as_str))?;
    Some(out)
}

fn wire_error_tag(error: WireError) -> u8 {
    match error {
        WireError::TooLarge => 1,
        WireError::Malformed => 2,
    }
}

fn encode_finish(done: ChannelFinish) -> Vec<u8> {
    vec![1, done.reason.code(), u8::from(done.close_read_descriptor)]
}

fn encode_frames(frames: &[Frame]) -> Option<Vec<u8>> {
    let mut out = vec![0];
    out.extend_from_slice(&u32::try_from(frames.len()).ok()?.to_le_bytes());
    for frame in frames {
        let fields = frame.fields_bytes()?;
        out.push(frame.message.index()?);
        out.extend_from_slice(&u32::try_from(fields.len()).ok()?.to_le_bytes());
        out.extend_from_slice(&fields);
        out.extend_from_slice(&u32::try_from(frame.blob.len()).ok()?.to_le_bytes());
        out.extend_from_slice(&frame.blob);
    }
    Some(out)
}

fn encode_manifest(result: Result<Manifest, Failure>) -> Vec<u8> {
    let app = match result {
        Ok(app) => app,
        Err(Failure::InvalidId) => return vec![1],
        Err(Failure::InvalidTitle) => return vec![2],
        Err(Failure::TooManyPermissions) => return vec![3],
        Err(Failure::InvalidSize) => return vec![4],
        Err(Failure::UnknownPermission(name)) => {
            let mut out = vec![5];
            out.extend_from_slice(name.as_bytes());
            return out;
        }
        Err(Failure::InvalidManifest) => return Vec::new(),
    };
    let mut out = vec![0];
    out.extend_from_slice(&(app.width as u16).to_le_bytes());
    out.extend_from_slice(&(app.height as u16).to_le_bytes());
    out.extend_from_slice(app.id.as_bytes());
    for name in std::iter::once(app.title).chain(app.permissions) {
        out.push(0);
        out.extend_from_slice(name.as_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn manifest_fields_and_failures() {
        let json = br#"{"id":"abc","title":"A","permissions":["r","r"]}"#;
        assert_eq!(encode_manifest(Manifest::parse(json, &["r"])), b"\0h\x01\x08\x02abc\0A\0r");
        assert_eq!(encode_manifest(Manifest::parse(json, &[])), b"\x05r");
        assert_eq!(
            encode_manifest(Manifest::parse(
                br#"{"id":"abc","title":"A","permissions":["a\u0000b"]}"#,
                &[]
            )),
            b"\x05a\0b"
        );
        assert_eq!(encode_manifest(Manifest::parse(br#"{"id":"A","title":"A"}"#, &[])), [1]);
        assert_eq!(encode_manifest(Manifest::parse(br#"{"id":"abc","title":""}"#, &[])), [2]);
        assert_eq!(encode_manifest(Manifest::parse(br#"{"id":"abc","title":"A","height":2}"#, &[])), [4]);
        assert!(encode_manifest(Manifest::parse(b"{", &[])).is_empty());
    }

    #[test]
    fn app_ops_check_title_source_and_icon() {
        assert!(app_op(0, b"chats-glance", &mut []));
        assert!(!app_op(0, b"Chats", &mut []));
        assert!(app_op(1, b"Chats Glance", &mut []));
        assert!(!app_op(1, b" padded", &mut []));
        assert!(app_op(2, b"Text(\"hi\")", &mut []));
        assert!(!app_op(2, b"a\0b", &mut []));
        let mut out = [0u8; 8];
        let png = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\x01\0\0\0\x01\0";
        assert!(app_op(3, png, &mut out));
        assert_eq!(u32::from_le_bytes(out[0..4].try_into().unwrap()), 256);
        assert_eq!(u32::from_le_bytes(out[4..8].try_into().unwrap()), 256);
        assert!(!app_op(3, b"GIF89a", &mut out));
    }

    #[test]
    fn wire_ops_encode_decode_and_reader_roundtrip() {
        let mut encode_in = vec![0, 0];
        encode_in.extend_from_slice(&2u32.to_le_bytes());
        encode_in.extend_from_slice(&[7, 0]);
        encode_in.extend_from_slice(&[1, 2, 3]);
        let encoded = wire_op(0, &encode_in).unwrap();

        let header_len = u32::from_le_bytes(encoded[0..4].try_into().unwrap()) as usize;
        let mut decode_in = vec![1];
        decode_in.extend_from_slice(&(header_len as u32).to_le_bytes());
        decode_in.extend_from_slice(&encoded[8..8 + header_len]);
        decode_in.extend_from_slice(&encoded[8 + header_len..]);
        let decoded = wire_op(0, &decode_in).unwrap();
        assert_eq!(decoded[0], 0);
        assert_eq!(u32::from_le_bytes(decoded[1..5].try_into().unwrap()), 1);
        assert_eq!(decoded[5], 0);

        let reader = manifest(4, &[2]);
        assert_eq!(reader.state, 0);
        let part1 = wire_op(reader.id, &encoded[..4]).unwrap();
        assert_eq!(part1, [0, 0, 0, 0, 0]);
        let part2 = wire_op(reader.id, &encoded[4..]).unwrap();
        assert_eq!(part2, decoded);
        assert_eq!(wire_op(reader.id, &[0; 8]).unwrap(), [1]);
        assert_eq!(wire_op(reader.id, &[4, 0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9]).unwrap(), [2]);
        assert!(loom_bridge::loom_bridge_free(reader.id));
    }

    #[test]
    fn channel_ops_lifecycle_backpressure_and_errors() {
        let opened = manifest(5, &[0]);
        assert_eq!(opened.state, 0);
        let id = opened.id;
        assert!(app_op((id << 3) | 6, &[1], &mut []));
        assert!(app_op((id << 3) | 6, &[0], &mut []));
        assert!(!app_op((id << 3) | 6, &[0], &mut []));

        let mut send_in = vec![1, 9];
        send_in.extend_from_slice(&2u32.to_le_bytes());
        send_in.extend_from_slice(&[7, 0]);
        let sent = channel_op(id, &send_in).unwrap();
        assert_eq!(sent[0], 0);

        let mut flushed_in = vec![2];
        flushed_in.extend_from_slice(&((sent.len() - 1) as u64).to_le_bytes());
        assert!(app_op((id << 3) | 6, &flushed_in, &mut []));

        let mut recv_in = vec![2];
        recv_in.extend_from_slice(&sent[1..]);
        let received = channel_op(id, &recv_in).unwrap();
        assert_eq!(received[0], 0);
        assert_eq!(u32::from_le_bytes(received[1..5].try_into().unwrap()), 1);
        assert_eq!(received[5], 9);

        let ended = channel_op(id, &[3, 0]).unwrap();
        assert_eq!(ended, [1, 0, 0]);
        assert!(!app_op((id << 3) | 6, &[1], &mut []));
        assert_eq!(channel_op(id, &[3, 0]).unwrap(), [2]);
        assert_eq!(channel_op(id, &send_in).unwrap(), [2]);
        assert!(loom_bridge::loom_bridge_free(id));
    }

    #[test]
    fn session_ops_lifecycle_and_controls() {
        let mut open_in = Vec::new();
        open_in.extend_from_slice(&360i64.to_le_bytes());
        open_in.extend_from_slice(&520i64.to_le_bytes());
        write_strings(&mut open_in, ["glance", "Glance", "chats.read"].into_iter()).unwrap();
        write_strings(&mut open_in, ["chats.read"].into_iter()).unwrap();
        let allowed = b"chats.read\0messages.write\0";
        open_in.extend_from_slice(&(allowed.len() as u32).to_le_bytes());
        open_in.extend_from_slice(allowed);

        let opened = manifest(6, &open_in);
        assert_eq!(opened.state, 0);
        let id = opened.id;

        assert!(!app_op((id << 3) | 7, &[0], &mut []));
        assert!(!app_op((id << 3) | 7, &[1], &mut []));
        assert!(app_op((id << 3) | 7, &[5], &mut []));

        let ready_in = [15, 10, 2, 0, 0, 0, 7, 0];
        let ready_effects = session_op(id, &ready_in).unwrap();
        assert_eq!(u32::from_le_bytes(ready_effects[0..4].try_into().unwrap()), 2);
        assert_eq!(ready_effects[4], 3);
        assert_eq!(ready_effects[9], 1);
        assert_eq!(ready_effects[10], 0);
        assert!(app_op((id << 3) | 7, &[0], &mut []));
        assert!(app_op((id << 3) | 7, &[1], &mut []));

        let mut reload_in = vec![3];
        write_strings(&mut reload_in, ["1:10"].into_iter()).unwrap();
        let reload_effects = session_op(id, &reload_in).unwrap();
        assert_eq!(u32::from_le_bytes(reload_effects[0..4].try_into().unwrap()), 1);
        assert_eq!(reload_effects[4], 5);

        let mut same_stamp = vec![4];
        write_str(&mut same_stamp, "1:10").unwrap();
        assert!(!app_op((id << 3) | 7, &same_stamp, &mut []));
        let mut new_stamp = vec![4];
        write_str(&mut new_stamp, "2:12").unwrap();
        assert!(app_op((id << 3) | 7, &new_stamp, &mut []));

        let mut compile_ok = vec![4];
        compile_ok.extend_from_slice(&1u64.to_le_bytes());
        let compiled = session_op(id, &compile_ok).unwrap();
        assert_eq!(u32::from_le_bytes(compiled[0..4].try_into().unwrap()), 1);
        assert_eq!(compiled[4], 3);
        assert_eq!(compiled[9], 1);
        assert_eq!(compiled[10], 1);

        let snap = session_op(id, &[11]).unwrap();
        assert_eq!(snap[0], 1);
        assert_eq!(i64::from_le_bytes(snap[1..9].try_into().unwrap()), 1);

        let mut end_in = vec![10];
        write_str(&mut end_in, "exited (0)").unwrap();
        let ended = session_op(id, &end_in).unwrap();
        assert_eq!(u32::from_le_bytes(ended[0..4].try_into().unwrap()), 2);
        assert_eq!(ended[4], 0);
        assert_eq!(*ended.last().unwrap(), 12);
        assert!(!app_op((id << 3) | 7, &[0], &mut []));
        assert!(!app_op((id << 3) | 7, &[5], &mut []));
        assert!(loom_bridge::loom_bridge_free(id));
    }
}

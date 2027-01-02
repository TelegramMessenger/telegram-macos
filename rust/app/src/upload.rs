use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::{ops::Range, sync::Mutex};
use telegram_animation_upload::{Document, Effect, Machine, OwnedFile, Reply, SendResult, Timing, Window};

struct Reader<'a> {
    bytes: &'a [u8],
    offset: usize,
}

impl<'a> Reader<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, offset: 0 }
    }
    fn left(&self) -> &'a [u8] {
        &self.bytes[self.offset..]
    }
    fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        let end = self.offset.checked_add(length)?;
        let bytes = self.bytes.get(self.offset..end)?;
        self.offset = end;
        Some(bytes)
    }
    fn word<const N: usize>(&mut self) -> Option<[u8; N]> {
        self.take(N)?.try_into().ok()
    }
    fn byte(&mut self) -> Option<u8> {
        Some(self.word::<1>()?[0])
    }
    fn flag(&mut self) -> Option<bool> {
        match self.byte()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }
    fn usize(&mut self) -> Option<usize> {
        usize::try_from(u64::from_le_bytes(self.word()?)).ok()
    }
    fn count(&mut self, minimum: usize) -> Option<usize> {
        let count = self.usize()?;
        (count <= self.left().len() / minimum).then_some(count)
    }
    fn range(&mut self) -> Option<Range<usize>> {
        let length = self.usize()?;
        let start = self.offset;
        self.take(length)?;
        Some(start..self.offset)
    }
    fn string(&mut self) -> Option<String> {
        let range = self.range()?;
        Some(str::from_utf8(self.bytes.get(range)?).ok()?.to_owned())
    }
}

// One retained packet owns the verified local bytes. A repeated alias may
// refer to an earlier file's byte span; no copy of that span is retained.
pub(super) fn open(input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let mut reader = Reader::new(input);
            let timing = Timing {
                attempts: i64::from_le_bytes(reader.word()?),
                interval: f64::from_le_bytes(reader.word()?),
                post_delay: f64::from_le_bytes(reader.word()?),
            };
            let count = reader.count(17)?;
            let mut ranges: Vec<OwnedFile> = Vec::with_capacity(count);
            for _ in 0..count {
                let name = reader.range()?;
                let data = if reader.flag()? {
                    let earlier = reader.usize()?;
                    ranges.get(earlier)?.bytes.clone()
                } else {
                    reader.range()?
                };
                ranges.push(OwnedFile { name, bytes: data });
            }
            if !reader.left().is_empty() {
                return None;
            }
            Some(Mutex::new(Machine::owned(input.to_vec(), ranges, timing).ok()?))
        },
    )
}

fn reply(input: &[u8]) -> Option<Reply<'_>> {
    let mut reader = Reader::new(input);
    let response = match reader.byte()? {
        0 => Reply::Begin,
        1 => {
            if !reader.flag()? {
                Reply::Scanned(None)
            } else {
                let ids = reader.count(4)?;
                let mut message_ids = Vec::with_capacity(ids);
                for _ in 0..ids {
                    message_ids.push(i32::from_le_bytes(reader.word()?));
                }
                let count = reader.count(21)?;
                let mut documents = Vec::with_capacity(count);
                for source in 0..count {
                    let message_id = i32::from_le_bytes(reader.word()?);
                    let file_name = if reader.flag()? { Some(reader.string()?) } else { None };
                    let caption = reader.string()?;
                    let size = i64::from_le_bytes(reader.word()?);
                    documents.push(Document {
                        source,
                        message_id,
                        file_name,
                        caption,
                        size,
                    });
                }
                Reply::Scanned(Some(Window { message_ids, documents }))
            }
        }
        2 => {
            if reader.flag()? {
                return Some(Reply::Downloaded(Some(reader.left())));
            }
            Reply::Downloaded(None)
        }
        3 => Reply::Sent(match reader.byte()? {
            0 => SendResult::Left,
            1 => SendResult::Failed,
            2 => SendResult::TimedOut,
            _ => return None,
        }),
        4 => Reply::Slept,
        _ => return None,
    };
    reader.left().is_empty().then_some(response)
}

fn put_count(out: &mut Vec<u8>, count: usize) {
    out.extend_from_slice(&(count as u64).to_le_bytes());
}
fn put_str(out: &mut Vec<u8>, text: &str) {
    put_count(out, text.len());
    out.extend_from_slice(text.as_bytes());
}

fn answer(machine: &Machine<'_>, effect: Effect) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(32);
    put_count(&mut out, machine.notices().len());
    for &notice in machine.notices() {
        put_str(&mut out, &machine.event(notice)?.line());
    }
    match effect {
        Effect::Scan(from) => {
            // The host constructs from+1...from+100, so refuse overflow before calling it.
            from.checked_add(100)?;
            out.push(0);
            out.extend_from_slice(&from.to_le_bytes());
        }
        Effect::Download { source, message_id } => {
            out.push(1);
            put_count(&mut out, source);
            out.extend_from_slice(&message_id.to_le_bytes());
        }
        Effect::Send(index) => {
            let file = machine.file(index)?;
            out.push(2);
            put_str(&mut out, file.name);
            out.extend_from_slice(file.bytes);
        }
        Effect::Sleep(seconds) => {
            out.push(3);
            out.extend_from_slice(&seconds.to_le_bytes());
        }
        Effect::Done => {
            let outcome = machine.outcome()?;
            out.push(4);
            put_count(&mut out, outcome.posted.len());
            for (name, id) in outcome.posted {
                put_str(&mut out, name);
                out.extend_from_slice(&id.to_le_bytes());
            }
            for names in [outcome.unconfirmed, outcome.mismatched] {
                put_count(&mut out, names.len());
                for name in names {
                    put_str(&mut out, name);
                }
            }
            put_count(&mut out, outcome.posts_made);
            out.push(u8::from(outcome.stopped_early));
            out.push(u8::from(outcome.history_readable));
        }
    }
    Some(out)
}

pub(super) fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let response = reply(input)?;
        let held = find::<Mutex<Machine<'static>>>(id)?;
        let mut machine = held.lock().ok()?;
        let effect = machine.advance(response).ok()?;
        let result = answer(&machine, effect);
        if result.is_none() {
            drop(machine);
            let _ = loom_bridge::loom_bridge_free(id);
        }
        result
    })
}

#[cfg(test)]
mod tests {
    use super::super::telegram_remote_animation;
    use super::*;
    use loom_bridge::loom_bridge_free;

    fn call(id: u64, input: &[u8]) -> LoomBridgeAnswer {
        telegram_remote_animation(id, input.as_ptr(), input.len())
    }
    fn bytes(id: u64, input: &[u8]) -> Vec<u8> {
        let reply = call(id, input);
        assert_eq!(reply.state, 0);
        let data = find::<Vec<u8>>(reply.id).unwrap().to_vec();
        assert!(loom_bridge_free(reply.id));
        data
    }
    fn input() -> Vec<u8> {
        let mut input = vec![9];
        input.extend_from_slice(&2i64.to_le_bytes());
        input.extend_from_slice(&10f64.to_le_bytes());
        input.extend_from_slice(&2f64.to_le_bytes());
        put_count(&mut input, 2);
        put_str(&mut input, "a");
        input.push(0);
        put_str(&mut input, "x");
        put_str(&mut input, "b");
        input.push(1);
        put_count(&mut input, 0);
        input
    }
    fn decode(raw: &[u8]) -> (Vec<String>, Reader<'_>) {
        let mut reader = Reader::new(raw);
        let count = reader.count(8).unwrap();
        let logs = (0..count).map(|_| reader.string().unwrap()).collect();
        (logs, reader)
    }
    fn empty_window() -> Vec<u8> {
        vec![10, 1, 1].into_iter().chain([0; 16]).collect()
    }
    fn scan(id: u64, reply: &[u8], from: i32) -> Vec<String> {
        let raw = bytes(id, reply);
        let (logs, mut reader) = decode(&raw);
        assert_eq!(reader.byte(), Some(0));
        assert_eq!(reader.word::<4>(), Some(from.to_le_bytes()));
        assert!(reader.left().is_empty());
        logs
    }

    #[test]
    fn upload_commands_share_bytes_and_confirm_aliases_without_second_send() {
        let opened = call(0, &input());
        assert_eq!(opened.state, 0);
        let id = opened.id;
        assert!(scan(id, &[10, 0], 0).is_empty());
        for from in [100, 200] {
            assert!(scan(id, &empty_window(), from).is_empty());
        }
        assert_eq!(
            scan(id, &empty_window(), 0),
            ["0 already posted, 2 to post, newest message 0"]
        );
        let send = bytes(id, &empty_window());
        let (_, mut reader) = decode(&send);
        assert_eq!(reader.byte(), Some(2));
        assert_eq!(reader.string().as_deref(), Some("a"));
        assert_eq!(reader.left(), b"x");
        assert_eq!(
            scan(id, &[10, 3, 2], 0),
            ["a: still in the outgoing queue, checking the channel"]
        );
        let mut window = vec![10, 1, 1];
        put_count(&mut window, 1);
        window.extend_from_slice(&1i32.to_le_bytes());
        put_count(&mut window, 1);
        window.extend_from_slice(&1i32.to_le_bytes());
        window.push(0);
        put_str(&mut window, "");
        window.extend_from_slice(&1i64.to_le_bytes());
        let raw = bytes(id, &window);
        let (_, mut reader) = decode(&raw);
        assert_eq!(reader.byte(), Some(1));
        assert_eq!(reader.usize(), Some(0));
        assert_eq!(reader.word::<4>(), Some(1i32.to_le_bytes()));
        let raw = bytes(id, &[10, 2, 1, b'x']);
        let (logs, mut reader) = decode(&raw);
        assert_eq!(logs, ["a: found as 1", "b: found as 1"]);
        assert_eq!(reader.byte(), Some(3));
        assert_eq!(reader.word::<8>(), Some(2f64.to_le_bytes()));
        let raw = bytes(id, &[10, 4]);
        let (_, mut reader) = decode(&raw);
        assert_eq!(reader.byte(), Some(4));
        assert_eq!(reader.usize(), Some(2));
        for name in ["a", "b"] {
            assert_eq!(reader.string().as_deref(), Some(name));
            assert_eq!(reader.word::<4>(), Some(1i32.to_le_bytes()));
        }
        assert_eq!(reader.usize(), Some(0));
        assert_eq!(reader.usize(), Some(0));
        assert_eq!(reader.usize(), Some(1));
        assert_eq!(reader.flag(), Some(false));
        assert_eq!(reader.flag(), Some(true));
        assert!(reader.left().is_empty());
        assert!(loom_bridge_free(id));
        assert_ne!(call(id, &[10, 0]).state, 0);
    }

    #[test]
    fn malformed_upload_packets_and_wrong_phase_refuse_without_progress() {
        let good = input();
        for end in 1..good.len() {
            assert_ne!(call(0, &good[..end]).state, 0);
        }
        let mut bad = good.clone();
        *bad.last_mut().unwrap() = 255;
        assert_ne!(call(0, &bad).state, 0);
        let mut bad = good.clone();
        bad.push(0);
        assert_ne!(call(0, &bad).state, 0);
        let id = call(0, &good).id;
        assert_ne!(call(id, &[10, 3, 0]).state, 0);
        assert_ne!(call(id, &[10, 0, 0]).state, 0);
        assert!(scan(id, &[10, 0], 0).is_empty());
        assert_ne!(call(id, &[10, 1, 1, 255, 255, 255, 255, 255, 255, 255, 255]).state, 0);
        assert_ne!(call(id, &[10, 2, 1]).state, 0);
        assert!(scan(id, &empty_window(), 100).is_empty());
        assert!(loom_bridge_free(id));
        assert_ne!(call(id, &[10, 0]).state, 0);
        let queue = call(0, &[1]).id;
        assert_ne!(call(queue, &[10, 0]).state, 0);
        assert!(loom_bridge_free(queue));
    }

    #[test]
    fn history_range_overflow_refuses_before_host_scan_and_closes_plan() {
        let id = call(0, &input()).id;
        assert!(scan(id, &[10, 0], 0).is_empty());
        let mut window = vec![10, 1, 1];
        put_count(&mut window, 1);
        window.extend_from_slice(&i32::MAX.to_le_bytes());
        put_count(&mut window, 0);
        assert!(scan(id, &window, 100).is_empty());
        assert!(scan(id, &empty_window(), 200).is_empty());
        assert!(scan(id, &empty_window(), 300).is_empty());
        // The next recent range would make Swift's from+100 overflow. The
        // response must refuse before returning any real channel operation.
        assert_ne!(call(id, &empty_window()).state, 0);
        assert_ne!(call(id, &[10, 0]).state, 0);
        assert!(!loom_bridge_free(id));
    }
}

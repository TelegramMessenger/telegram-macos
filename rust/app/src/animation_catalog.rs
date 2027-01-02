use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_animation_catalog::{DownloadQueue, Next, read};

mod upload;

fn put_u32(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn put_str(out: &mut Vec<u8>, text: &str) {
    put_u32(out, text.len());
    out.extend_from_slice(text.as_bytes());
}

fn catalog_read(input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let catalog = read(input)?;
        let mut out = Vec::with_capacity(32 + catalog.downloads.len() * 112);
        match catalog.channel_id {
            Some(id) => {
                out.push(1);
                out.extend_from_slice(&id.to_le_bytes());
            }
            None => {
                out.push(0);
                out.extend_from_slice(&0i64.to_le_bytes());
            }
        }
        put_str(&mut out, &catalog.username);
        put_u32(&mut out, catalog.downloads.len());
        for (key, download) in &catalog.downloads {
            put_str(&mut out, key);
            put_str(&mut out, &download.name);
            put_str(&mut out, &download.ext);
            put_str(&mut out, &download.sha256);
            out.extend_from_slice(&download.size.to_le_bytes());
            out.extend_from_slice(&download.message_id.to_le_bytes());
        }
        Some(out)
    })
}

// One boundary: 0 reads the catalog, 1 opens a queue, 2 requests names,
// 3 snapshots ordered pending names for host cache checks, 4 removes the ready names,
// 5 decides/starts the next download, 6 fails pending names, 7 completes a download,
// 8 forgets failures, 9 opens an upload plan, 10 advances that plan.
// Only the host owns account, file and callback state.
fn remote_animation(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    if let Some((&0, json)) = input.split_first() {
        if id == 0 {
            return catalog_read(json);
        }
    }
    if id == 0 && input == [1] {
        return keep(|_| 0, || Some(Mutex::new(DownloadQueue::default())));
    }
    if let Some((&op, rest)) = input.split_first() {
        match (id, op) {
            (0, 9) => return upload::open(rest),
            (_, 10) if id != 0 => return upload::step(id, rest),
            _ => (),
        }
    }
    bytes(|| {
        let state = find::<Mutex<DownloadQueue>>(id)?;
        let mut queue = state.lock().ok()?;
        let (&op, mut rest) = input.split_first()?;
        let mut out = vec![0];
        match op {
            2 => {
                let urgent = flag(&mut rest)?;
                let names = names(&mut rest)?;
                queue.request(names, urgent);
            }
            3 if rest.is_empty() => {
                out.clear();
                put_u32(&mut out, queue.pending().len());
                for name in queue.pending() {
                    put_str(&mut out, name);
                }
            }
            4 => queue.remove_ready(&names(&mut rest)?),
            5 => {
                let start = flag(&mut rest)?;
                let now = time(&mut rest)?;
                let retry_now = time(&mut rest)?;
                if !rest.is_empty() {
                    return None;
                }
                match queue.next(now, retry_now, start) {
                    Next::Idle => (),
                    Next::Retry(delay) => {
                        out[0] = 1;
                        out.extend_from_slice(&delay.to_le_bytes());
                    }
                    Next::Ready => out[0] = 2,
                    Next::Start(name) => {
                        out[0] = 3;
                        put_str(&mut out, &name);
                    }
                }
            }
            6 => {
                let now = time(&mut rest)?;
                if !rest.is_empty() {
                    return None;
                }
                queue.fail_pending(now);
            }
            7 => {
                let succeeded = flag(&mut rest)?;
                let now = time(&mut rest)?;
                let keys = names(&mut rest)?;
                if keys.len() != 1 {
                    return None;
                }
                if succeeded {
                    queue.succeed(&keys[0]);
                } else {
                    queue.fail(keys, now);
                }
            }
            8 if rest.is_empty() => queue.forget_failures(),
            _ => return None,
        }
        Some(out)
    })
}

fn flag(rest: &mut &[u8]) -> Option<bool> {
    match rest.split_off_first()? {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    }
}

fn time(rest: &mut &[u8]) -> Option<f64> {
    let value = f64::from_le_bytes(rest.split_off(..8)?.try_into().ok()?);
    value.is_finite().then_some(value)
}

fn count(rest: &mut &[u8]) -> Option<usize> {
    Some(u32::from_le_bytes(rest.split_off(..4)?.try_into().ok()?) as usize)
}

fn names(rest: &mut &[u8]) -> Option<Vec<String>> {
    let len = count(rest)?;
    if len > rest.len() / 4 {
        return None;
    }
    let mut names = Vec::with_capacity(len);
    for _ in 0..len {
        let size = count(rest)?;
        names.push(str::from_utf8(rest.split_off(..size)?).ok()?.to_owned());
    }
    rest.is_empty().then_some(names)
}

loom_bridge::border! {
    answer telegram_remote_animation = remote_animation;
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::loom_bridge_free;

    fn call(id: u64, input: &[u8]) -> LoomBridgeAnswer {
        telegram_remote_animation(id, input.as_ptr(), input.len())
    }

    fn reply(id: u64, input: &[u8]) -> Vec<u8> {
        let answer = call(id, input);
        assert_eq!(answer.state, 0);
        let result = find::<Vec<u8>>(answer.id).unwrap().to_vec();
        assert!(loom_bridge_free(answer.id));
        result
    }

    fn list(prefix: &[u8], keys: &[&str]) -> Vec<u8> {
        let mut out = prefix.to_vec();
        put_u32(&mut out, keys.len());
        for name in keys {
            put_str(&mut out, name);
        }
        out
    }

    fn timed(prefix: &[u8], times: &[f64]) -> Vec<u8> {
        let mut out = prefix.to_vec();
        for time in times {
            out.extend_from_slice(&time.to_le_bytes());
        }
        out
    }

    #[test]
    fn reads_animation_catalog_through_border() {
        let json = br#"{"version":1,"channelId":7,"username":"test","entries":[{"name":"Duck","remote":true,"messageId":3,"size":5,"sha256":"2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"}]}"#;
        let mut input = vec![0];
        input.extend_from_slice(json);
        let raw = reply(0, &input);
        assert_eq!(raw[0], 1);
        assert_eq!(i64::from_le_bytes(raw[1..9].try_into().unwrap()), 7);
        assert_ne!(call(0, b"\0bad").state, 0);
    }

    #[test]
    fn queue_commands_use_one_retained_state_with_ordered_cache_checks_and_retry() {
        let opened = call(0, &[1]);
        assert_eq!(opened.state, 0);
        let id = opened.id;
        assert_eq!(reply(id, &list(&[2, 0], &["a", "b", "c"])), [0]);
        assert_eq!(reply(id, &list(&[2, 1], &["c", "a", "c"])), [0]);
        assert_eq!(reply(id, &[3]), list(&[], &["c", "a", "b"]));
        assert_eq!(reply(id, &list(&[4], &["c"])), [0]);
        assert_eq!(reply(id, &timed(&[5, 0], &[0.0, 0.0])), [2]);
        assert_eq!(reply(id, &[3]), list(&[], &["a", "b"]));
        assert_eq!(reply(id, &timed(&[6], &[10.0])), [0]);
        assert_eq!(reply(id, &timed(&[5, 1], &[20.0, 24.5])), timed(&[1], &[1.0]));
        let mut started = vec![3];
        put_str(&mut started, "a");
        assert_eq!(reply(id, &timed(&[5, 1], &[25.0, 25.0])), started);
        assert_eq!(reply(id, &list(&timed(&[7, 0], &[25.0]), &["a"])), [0]);
        assert_eq!(reply(id, &[3]), list(&[], &["b", "a"]));
        assert_eq!(reply(id, &[8]), [0]);
        assert_eq!(reply(id, &list(&timed(&[7, 1], &[25.0]), &["a"])), [0]);
        assert!(loom_bridge_free(id));
        assert_ne!(call(id, &[3]).state, 0);
    }

    #[test]
    fn malformed_commands_refuse_without_mutating_queue() {
        let id = call(0, &[1]).id;
        assert_eq!(reply(id, &list(&[2, 0], &["é"])), [0]);
        for input in [
            vec![],
            vec![2, 2],
            vec![2, 1, 255, 255, 255, 255],
            vec![2, 1, 1, 0, 0, 0, 1, 0, 0, 0, 255],
            vec![3, 0],
            vec![4, 0, 0, 0, 0, 1],
            timed(&[5, 1], &[f64::NAN, 1.0]),
            timed(&[6], &[f64::INFINITY]),
            list(&timed(&[7, 1], &[1.0]), &["a", "b"]),
            vec![8, 0],
            vec![9],
            vec![1],
            vec![0],
        ] {
            assert_ne!(call(id, &input).state, 0, "{input:?}");
            assert_eq!(reply(id, &[3]), list(&[], &["é"]));
        }
        assert_ne!(call(0, &[3]).state, 0);
        let other = bytes(|| Some(vec![1]));
        assert_ne!(call(other.id, &[3]).state, 0);
        assert!(loom_bridge_free(other.id));
        assert!(loom_bridge_free(id));
        assert_ne!(call(id, &[8]).state, 0);
    }
}

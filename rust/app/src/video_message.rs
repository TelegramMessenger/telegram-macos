use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::Mutex;
use telegram_video_message::{Effect, Event, Machine, Phase, Take};

type KeptMachine = Mutex<Machine>;

border! {
    answer telegram_video_message = run;
}

fn phase_byte(phase: Phase) -> u8 {
    match phase {
        Phase::Idle => 0,
        Phase::Starting => 1,
        Phase::Recording => 2,
        Phase::Pausing => 3,
        Phase::Paused => 4,
        Phase::Stopping => 5,
        Phase::Finished => 6,
        Phase::Stopped => 7,
        Phase::Failed => 8,
    }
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

fn read_i64(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(i64::from_le_bytes(*head))
}

fn read_f64(rest: &mut &[u8]) -> Option<f64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(f64::from_le_bytes(*head))
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let size = usize::try_from(read_u32(rest)?).ok()?;
    let (bytes, tail) = rest.split_at_checked(size)?;
    *rest = tail;
    std::str::from_utf8(bytes).ok()
}

fn read_take(rest: &mut &[u8]) -> Option<Take> {
    let path = read_str(rest)?.to_owned();
    let seconds = read_f64(rest)?;
    Some(Take { path, seconds })
}

fn write_str(out: &mut Vec<u8>, text: &str) {
    out.extend_from_slice(&(text.len() as u32).to_le_bytes());
    out.extend_from_slice(text.as_bytes());
}

fn write_strings(out: &mut Vec<u8>, items: &[String]) {
    out.extend_from_slice(&(items.len() as u32).to_le_bytes());
    for item in items {
        write_str(out, item);
    }
}

fn write_take(out: &mut Vec<u8>, take: &Take) {
    write_str(out, &take.path);
    out.extend_from_slice(&take.seconds.to_le_bytes());
}

fn write_effects(out: &mut Vec<u8>, machine: &Machine, effects: &[Effect]) {
    out.push(phase_byte(machine.phase()));
    let flags = u8::from(machine.original_take())
        | (u8::from(machine.is_ending()) << 1)
        | (u8::from(machine.trimming()) << 2);
    out.push(flags);
    out.extend_from_slice(&machine.completed().to_le_bytes());
    if let Some(result) = machine.result() {
        out.push(1);
        write_take(out, result);
    } else {
        out.push(0);
    }
    out.extend_from_slice(&(effects.len() as u32).to_le_bytes());
    for effect in effects {
        match effect {
            Effect::OpenCapture => out.push(0),
            Effect::CloseCapture => out.push(1),
            Effect::Begin(path) => {
                out.push(2);
                write_str(out, path);
            }
            Effect::End => out.push(3),
            Effect::Join { id, paths, range, path } => {
                out.push(4);
                out.extend_from_slice(&id.to_le_bytes());
                write_strings(out, paths);
                if let Some(range) = range {
                    out.push(1);
                    out.extend_from_slice(&range.start.to_le_bytes());
                    out.extend_from_slice(&range.end.to_le_bytes());
                } else {
                    out.push(0);
                }
                write_str(out, path);
            }
            Effect::AbandonJoin => out.push(5),
            Effect::Publish(phase) => {
                out.push(6);
                out.push(phase_byte(*phase));
            }
            Effect::NotStored { seconds, sent } => {
                out.push(7);
                if let Some(seconds) = seconds {
                    out.push(1);
                    out.extend_from_slice(&seconds.to_le_bytes());
                } else {
                    out.push(0);
                }
                out.push(u8::from(*sent));
            }
            Effect::Remove(paths) => {
                out.push(8);
                write_strings(out, paths);
            }
        }
    }
}

fn run(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    if id == 0 {
        return keep(
            |_| 0,
            || std::str::from_utf8(input).ok().map(|path| Mutex::new(Machine::new(path))),
        );
    }
    bytes(|| {
        let kept = find::<KeptMachine>(id)?;
        let mut machine = kept.lock().ok()?;
        let mut rest = input;
        let op = read_u8(&mut rest)?;
        match op {
            14 => {
                if !rest.is_empty() {
                    return None;
                }
                let mut out = Vec::new();
                write_strings(&mut out, machine.files());
                Some(out)
            }
            15 => {
                if !rest.is_empty() {
                    return None;
                }
                let mut out = Vec::new();
                write_strings(&mut out, &machine.unsent_files());
                Some(out)
            }
            16 => {
                if !rest.is_empty() {
                    return None;
                }
                let takes = machine.ready_takes();
                let mut out = Vec::new();
                out.extend_from_slice(&(takes.len() as u32).to_le_bytes());
                for take in &takes {
                    write_take(&mut out, take);
                }
                Some(out)
            }
            _ => {
                let event = match op {
                    0 => Event::Start,
                    1 => {
                        let count = usize::try_from(read_u32(&mut rest)?).ok()?;
                        if count > rest.len() / 12 {
                            return None;
                        }
                        let mut takes = Vec::with_capacity(count);
                        for _ in 0..count {
                            takes.push(read_take(&mut rest)?);
                        }
                        Event::Restore(takes)
                    }
                    2 => Event::Ready,
                    3 => Event::Prepared,
                    4 => Event::Elapsed(read_f64(&mut rest)?),
                    5 => Event::Ended(read_f64(&mut rest)?),
                    6 => {
                        let join_id = read_i64(&mut rest)?;
                        let has_take = read_u8(&mut rest)?;
                        let take = match has_take {
                            0 => None,
                            1 => Some(read_take(&mut rest)?),
                            _ => return None,
                        };
                        Event::Joined(join_id, take)
                    }
                    7 => Event::Pause,
                    8 => Event::Resume(read_str(&mut rest)?),
                    9 => {
                        let lower = read_f64(&mut rest)?;
                        let upper = read_f64(&mut rest)?;
                        let path = read_str(&mut rest)?;
                        Event::Trim(lower..upper, path)
                    }
                    10 => Event::Stop,
                    11 => Event::Cancel,
                    12 => Event::DeviceLost,
                    13 => Event::Failure,
                    _ => return None,
                };
                if !rest.is_empty() {
                    return None;
                }
                let effects = machine.handle(event);
                let mut out = Vec::new();
                write_effects(&mut out, &machine, &effects);
                Some(out)
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_bytes(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        if answer.state != 0 {
            return None;
        }
        let bytes = find::<Vec<u8>>(answer.id)?.to_vec();
        assert!(loom_bridge::loom_bridge_free(answer.id));
        Some(bytes)
    }

    fn read_strings(mut rest: &[u8]) -> Vec<String> {
        let count = read_u32(&mut rest).unwrap() as usize;
        let out = (0..count).map(|_| read_str(&mut rest).unwrap().to_owned()).collect();
        assert!(rest.is_empty());
        out
    }

    #[test]
    fn machine_border_steps_restores_trims_and_lists_files() {
        let opened = run(0, b"original.mp4");
        assert_eq!(opened.state, 0);
        let id = opened.id;

        let initial_files = read_strings(&answer_bytes(run(id, &[14])).unwrap());
        assert_eq!(initial_files, vec!["original.mp4"]);

        for op in [0u8, 2, 3] {
            assert!(answer_bytes(run(id, &[op])).is_some());
        }
        let mut elapsed = vec![4];
        elapsed.extend_from_slice(&2.0f64.to_le_bytes());
        assert!(answer_bytes(run(id, &elapsed)).is_some());
        assert!(answer_bytes(run(id, &[7])).is_some());
        let mut ended = vec![5];
        ended.extend_from_slice(&2.0f64.to_le_bytes());
        let paused = answer_bytes(run(id, &ended)).unwrap();
        assert_eq!(paused[0], 4);
        assert_eq!(paused[1], 1);

        let mut trim = vec![9];
        trim.extend_from_slice(&0.5f64.to_le_bytes());
        trim.extend_from_slice(&1.5f64.to_le_bytes());
        write_str(&mut trim, "trimmed.mp4");
        let trimming = answer_bytes(run(id, &trim)).unwrap();
        assert_eq!(trimming[1] & 4, 4);

        let mut joined = vec![6];
        joined.extend_from_slice(&1i64.to_le_bytes());
        joined.push(1);
        write_take(&mut joined, &Take { path: "trimmed.mp4".into(), seconds: 1.0 });
        let after_trim = answer_bytes(run(id, &joined)).unwrap();
        assert_eq!(after_trim[0], 4);
        assert_eq!(after_trim[1], 0);

        let takes_bytes = answer_bytes(run(id, &[16])).unwrap();
        let mut slice = takes_bytes.as_slice();
        assert_eq!(read_u32(&mut slice), Some(1));
        assert_eq!(read_take(&mut slice), Some(Take { path: "trimmed.mp4".into(), seconds: 1.0 }));
        assert!(slice.is_empty());

        let finished = answer_bytes(run(id, &[10])).unwrap();
        assert_eq!(finished[0], 6);
        assert_eq!(read_strings(&answer_bytes(run(id, &[15])).unwrap()), vec!["original.mp4"]);

        let bad_utf8 = run(0, &[0xff]);
        assert_ne!(bad_utf8.state, 0);
        assert!(answer_bytes(run(id, &[])).is_none());
        assert!(answer_bytes(run(id, &[99])).is_none());
        assert!(answer_bytes(run(id, &[0, 0])).is_none());
        assert!(answer_bytes(run(id, &[14, 0])).is_none());
        assert!(answer_bytes(run(id, &[6, 0, 0, 0, 0, 0, 0, 0, 0, 2])).is_none());

        let mut restore = vec![1];
        restore.extend_from_slice(&1u32.to_le_bytes());
        write_take(&mut restore, &Take { path: "restored.mp4".into(), seconds: 3.0 });
        let r_id = run(0, b"restored.mp4").id;
        let restored = answer_bytes(run(r_id, &restore)).unwrap();
        assert_eq!(restored[0], 4);

        assert!(loom_bridge::loom_bridge_free(id));
        assert!(loom_bridge::loom_bridge_free(r_id));
    }
}

use crate::call_rules::flag;
use telegram_call_state::Engine;
use telegram_call_state::group::*;

fn phase(code: u8) -> Option<Phase> {
    use Phase::*;
    [Requesting, Active { scheduled: false }, Active { scheduled: true }, Established].get(usize::from(code)).copied()
}

fn optional_flag(byte: u8) -> Option<Option<bool>> {
    [None, Some(false), Some(true)].get(usize::from(byte)).copied()
}

fn bit(byte: u8, index: u8) -> bool {
    byte >> index & 1 == 1
}

fn gate(held: u8, event: u8, asked: u8) -> Option<[u8; 2]> {
    if held > 15 || asked > 63 {
        return None;
    }
    let mut gate =
        Gate { holding: bit(held, 0), settling: bit(held, 1), settled: bit(held, 2), cancelled: bit(held, 3) };
    let decision = match event {
        0 => match gate.decide(Request {
            wants_join: bit(asked, 0),
            has_stream_player: bit(asked, 1),
            is_stream: bit(asked, 2),
            is_conference: bit(asked, 3),
            has_engine: bit(asked, 4),
            waits_for_weights: bit(asked, 5),
        }) {
            Decision::Nothing => 0,
            Decision::Join => 1,
            Decision::Hold { start_settling } => 2 + u8::from(start_settling),
        },
        1 => u8::from(gate.settle()),
        2 => {
            gate.cancel();
            0
        }
        _ => return None,
    };
    let held = u8::from(gate.holding)
        | u8::from(gate.settling) << 1
        | u8::from(gate.settled) << 2
        | u8::from(gate.cancelled) << 3;
    Some([held, decision])
}

fn setting([tag, bits @ ..]: [u8; 9]) -> Option<Setting> {
    Some(match tag {
        0 => Setting::Other,
        1 | 2 => Setting::Flag(tag == 2),
        3 => Setting::Number(f64::from_le_bytes(bits)),
        _ => return None,
    })
}

fn settings(input: &[u8]) -> Option<Vec<u8>> {
    let (&stream, rest) = input.split_first()?;
    let (values, []) = rest.as_chunks::<9>() else {
        return None;
    };
    let &[custom, loss, killswitch] = values else {
        return None;
    };
    let media = media(flag(stream)?, setting(custom)?, setting(loss)?, setting(killswitch)?);
    Some(vec![
        u8::from(media.uses_reference_engine),
        media.dred_loss_percent,
        u8::from(media.receives_dred),
        u8::from(media.needs_weights()),
    ])
}

fn levels(input: &[u8]) -> Option<Vec<u8>> {
    let (now, rest) = input.split_first_chunk::<4>()?;
    let (count, rest) = rest.split_first_chunk::<4>()?;
    let length = usize::try_from(u32::from_le_bytes(*count)).ok()?.checked_mul(17)?;
    let (heard, previous) = rest.split_at_checked(length)?;
    let mut levels = Vec::with_capacity(heard.len() / 17);
    for record in heard.as_chunks::<17>().0 {
        let (peer, record) = record.split_first_chunk::<8>()?;
        let (source, record) = record.split_first_chunk::<4>()?;
        let (level, record) = record.split_first_chunk::<4>()?;
        let &[voice] = record else {
            return None;
        };
        levels.push(Level {
            peer: i64::from_le_bytes(*peer),
            source: u32::from_le_bytes(*source),
            level: f32::from_le_bytes(*level),
            has_voice: flag(voice)?,
        });
    }
    let (records, []) = previous.as_chunks::<16>() else {
        return None;
    };
    let mut table = Vec::with_capacity(records.len());
    for record in records {
        let (peer, record) = record.split_first_chunk::<8>()?;
        let (source, heard_at) = record.split_first_chunk::<4>()?;
        table.push(Speaker {
            peer: i64::from_le_bytes(*peer),
            source: u32::from_le_bytes(*source),
            heard_at: i32::from_le_bytes(heard_at.try_into().ok()?),
        });
    }
    let mut answer = Vec::new();
    for speaker in speakers(&table, &levels, i32::from_le_bytes(*now)) {
        answer.extend_from_slice(&speaker.peer.to_le_bytes());
        answer.extend_from_slice(&speaker.source.to_le_bytes());
        answer.extend_from_slice(&speaker.heard_at.to_le_bytes());
    }
    Some(answer)
}

fn chord(records: &[[u8; 17]]) -> Option<Chord> {
    let mut chord = Chord::default();
    for record in records {
        let (&tag, record) = record.split_first()?;
        let (first, second) = record.split_first_chunk::<8>()?;
        let first = u64::from_le_bytes(*first);
        let second = u64::from_le_bytes(second.try_into().ok()?);
        match tag {
            1 => chord.keys.push(u16::try_from(first).ok()?),
            2 => chord.buttons.push(first.cast_signed()),
            3 => chord.modifiers.push((u16::try_from(first).ok()?, second)),
            _ => return None,
        }
    }
    Some(chord)
}

fn records(chord: &Chord, answer: &mut Vec<u8>) {
    let keys = chord.keys.iter().map(|&key| (1, u64::from(key), 0));
    let buttons = chord.buttons.iter().map(|&button| (2, button.cast_unsigned(), 0));
    let modifiers = chord.modifiers.iter().map(|&(code, flags)| (3, u64::from(code), flags));
    for (tag, first, second) in keys.chain(buttons).chain(modifiers) {
        answer.push(tag);
        answer.extend_from_slice(&first.to_le_bytes());
        answer.extend_from_slice(&second.to_le_bytes());
    }
}

fn hold(input: &[u8]) -> Option<Vec<u8>> {
    let (&[kind, accepts, active, bound], rest) = input.split_first_chunk::<4>()?;
    let (code, rest) = rest.split_first_chunk::<8>()?;
    let (flags, rest) = rest.split_first_chunk::<8>()?;
    let (count, rest) = rest.split_first_chunk::<2>()?;
    let (chords, []) = rest.as_chunks::<17>() else {
        return None;
    };
    let (held, binding) = chords.split_at_checked(usize::from(u16::from_le_bytes(*count)))?;
    let code = u64::from_le_bytes(*code);
    let key = || u16::try_from(code).ok();
    let input = match kind {
        0 => Input::Other,
        1 => Input::KeyDown(key()?),
        2 => Input::KeyUp(key()?),
        3 => Input::ButtonDown(code.cast_signed()),
        4 => Input::ButtonUp(code.cast_signed()),
        5 => Input::ModifierDown { code: key()?, flags: u64::from_le_bytes(*flags) },
        6 => Input::ModifierUp { code: key()? },
        7 => Input::Interrupted,
        _ => return None,
    };
    let binding = if flag(bound)? { Some(chord(binding)?) } else { None };
    let mut hold = Hold { held: chord(held)?, active: flag(active)? };
    let change = hold.apply(input, binding.as_ref(), flag(accepts)?);
    let mut answer = vec![
        match change {
            Change::Nothing => 0,
            Change::Began => 1,
            Change::Ended => 2,
            Change::Cancelled => 3,
        },
        u8::from(hold.active),
    ];
    records(&hold.held, &mut answer);
    Some(answer)
}

pub fn answer(operation: u8, input: &[u8]) -> Option<Vec<u8>> {
    match (operation, input) {
        (79, &[previous, next]) => {
            let step = transition(phase(previous)?, phase(next)?);
            let post = match step.post {
                Post::Nothing => 0,
                Post::Established => 1,
                Post::ScheduledActive => 2,
            };
            Some(vec![u8::from(step.wants_join), u8::from(step.resets_connecting), post])
        }
        (80, &[mode, player]) => {
            let mode = match mode {
                0 => Mode::Rtc,
                1 | 2 => Mode::Broadcast { external: mode == 1 },
                _ => return None,
            };
            Some(vec![match join(mode, flag(player)?) {
                Join::Rtc => 0,
                Join::StreamPlayer => 1,
                Join::CallContext => 2,
                Join::Remove => 3,
            }])
        }
        (81, &[connected, connecting]) => Some(vec![match check_call(flag(connected)?, optional_flag(connecting)?) {
            Engine::Keep => 0,
            Engine::Start => 1,
            Engine::Stop => 2,
        }]),
        (82, &[held, event, asked]) => gate(held, event, asked).map(Vec::from),
        (83, _) => settings(input),
        (84, &[timestamp, started]) => Some(vec![match scheduled_update(flag(timestamp)?, flag(started)?) {
            Scheduled::Join => 0,
            Scheduled::UpdateSummary => 1,
            Scheduled::Nothing => 2,
        }]),
        (85, &[press, connected, muted, can_unmute, active]) => {
            let press = [Press::Speaking, Press::Waiting, Press::Toggle].get(usize::from(press)).copied()?;
            let (action, active) =
                push_to_talk(press, flag(connected)?, flag(muted)?, optional_flag(can_unmute)?, flag(active)?);
            let action = match action {
                None => 0,
                Some(Mute::Held) => 1,
                Some(Mute::Muted) => 2,
                Some(Mute::Unmuted) => 3,
            };
            Some(vec![action, u8::from(active)])
        }
        (86, _) => levels(input),
        (87, _) => hold(input),
        (88, &[active, shares, change, source, toggles]) => {
            if source > 7 {
                return None;
            }
            let change = [Change::Began, Change::Ended, Change::Cancelled].get(usize::from(change)).copied()?;
            let mut sources = Sources { active, shares_space: flag(shares)? };
            let forward =
                if flag(toggles)? { sources.toggle(change, source) } else { sources.hold(change, source) };
            Some(vec![sources.active, shares, u8::from(forward)])
        }
        (89, &[mute, local, manages, self_admin, peer_admin]) => {
            let (muted, volume) = mute_participant(
                flag(mute)?,
                flag(local)?,
                flag(manages)?,
                flag(self_admin)?,
                flag(peer_admin)?,
            );
            let muted = muted.map_or(0, |muted| 1 | u8::from(muted.can_unmute) << 1 | u8::from(muted.by_you) << 2);
            let volume = match volume {
                Volume::Keep => 0,
                Volume::Silence => 1,
                Volume::Full => 2,
            };
            Some(vec![muted, volume])
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(text: &str) -> Vec<u8> {
        (0..text.len()).step_by(2).map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap()).collect()
    }

    #[test]
    fn swift_answers() {
        let mut count = 0;
        for line in include_str!("group_call_swift.txt").lines() {
            let mut fields = line.split(' ');
            let operation = fields.next().unwrap().parse().unwrap();
            let input = bytes(fields.next().unwrap());
            assert_eq!(answer(operation, &input), Some(bytes(fields.next().unwrap())), "{line}");
            count += 1;
        }
        assert_eq!(count, 2_280);
    }
}

use loom_bridge::border;
use telegram_poll_rules::{Poll, Rules, Vote, Voter, nice_percent_i64};

border! {
    fill telegram_poll_rules_nice_percent = compute_nice_percent;
    fill telegram_poll_rules_plan = compute_plan;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&head, tail) = rest.split_first()?;
    *rest = tail;
    Some(head)
}

fn read_u32(rest: &mut &[u8]) -> Option<usize> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn read_i32(rest: &mut &[u8]) -> Option<i32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(i32::from_le_bytes(*head))
}

fn read_i64(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(i64::from_le_bytes(*head))
}

fn read_bytes<'a>(rest: &mut &'a [u8]) -> Option<&'a [u8]> {
    let len = read_u32(rest)?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    Some(head)
}

pub fn compute_nice_percent(total_bits: u64, input: &[u8], out: &mut [u8]) -> bool {
    if input.len() % 8 != 0 || out.len() < input.len() {
        return false;
    }
    let count = input.len() / 8;
    let mut votes = Vec::with_capacity(count);
    for chunk in input.chunks_exact(8) {
        let Ok(arr) = <[u8; 8]>::try_from(chunk) else { return false };
        votes.push(i64::from_le_bytes(arr));
    }
    let result = nice_percent_i64(&votes, total_bits as i64);
    for (i, value) in result.into_iter().enumerate() {
        out[i * 8..i * 8 + 8].copy_from_slice(&value.to_le_bytes());
    }
    true
}

pub fn compute_plan(state: u64, mut input: &[u8], out: &mut [u8]) -> bool {
    let Some(id) = read_i64(&mut input) else { return false };
    let Some(flags) = read_u8(&mut input) else { return false };
    let Some(has_total) = read_u8(&mut input) else { return false };
    let Some(total_voters) = read_i32(&mut input) else { return false };
    let Some(option_count) = read_u32(&mut input) else { return false };
    if option_count > input.len() / 4 {
        return false;
    }
    let mut options = Vec::with_capacity(option_count);
    for _ in 0..option_count {
        let Some(bytes) = read_bytes(&mut input) else { return false };
        options.push(bytes);
    }
    let Some(voter_count) = read_u32(&mut input) else { return false };
    if voter_count > input.len() / 9 {
        return false;
    }
    let mut voters = Vec::with_capacity(voter_count);
    for _ in 0..voter_count {
        let Some(vid) = read_bytes(&mut input) else { return false };
        let Some(vflags) = read_u8(&mut input) else { return false };
        let Some(count) = read_i32(&mut input) else { return false };
        voters.push(Voter {
            id: vid,
            selected: (vflags & 1) != 0,
            count: ((vflags & 2) != 0).then_some(count),
            correct: (vflags & 4) != 0,
        });
    }
    let Some(picked_count) = read_u32(&mut input) else { return false };
    if picked_count > input.len() / 4 {
        return false;
    }
    let mut picked = Vec::with_capacity(picked_count);
    for _ in 0..picked_count {
        let Some(pid) = read_bytes(&mut input) else { return false };
        picked.push(pid);
    }
    if !input.is_empty() {
        return false;
    }
    let poll = Poll {
        id,
        options: &options,
        voters: &voters,
        total_voters: (has_total != 0).then_some(total_voters),
        deadline_timeout: None,
        is_quiz: (flags & 1) != 0,
        is_multiple: (flags & 2) != 0,
        is_closed: (flags & 4) != 0,
        is_public: (flags & 8) != 0,
        hides_results_until_close: (flags & 16) != 0,
        shuffles_answers: (flags & 32) != 0,
        takes_open_answers: (flags & 64) != 0,
        is_from_the_cloud: (flags & 128) != 0,
    };
    let vote = Vote { picked: &picked, is_sending: state & 1 != 0, is_pending: state & 2 != 0, is_bot_quiz: state & 4 != 0 };
    let rules = Rules::new(&poll, &vote);
    let needed = 5 + rules.answers.len() * 25;
    if out.len() < needed {
        return false;
    }
    out[0] = rules.interaction_flags();
    out[1..5].copy_from_slice(&(rules.answers.len() as u32).to_le_bytes());
    for (i, a) in rules.answers.iter().enumerate() {
        let at = 5 + i * 25;
        out[at..at + 4].copy_from_slice(&(a.option as u32).to_le_bytes());
        out[at + 4..at + 8].copy_from_slice(&(a.voter.map_or(0, |v| (v + 1) as u32)).to_le_bytes());
        let aflags = u8::from(a.percent.is_some())
            | (u8::from(a.share.is_some()) << 1)
            | (u8::from(a.is_selected) << 2)
            | (u8::from(a.is_correct.is_some()) << 3)
            | (u8::from(a.is_correct == Some(true)) << 4)
            | (u8::from(a.is_picked) << 5);
        out[at + 8] = aflags;
        out[at + 9..at + 17].copy_from_slice(&a.percent.unwrap_or(0).to_le_bytes());
        out[at + 17..at + 21].copy_from_slice(&a.share.unwrap_or(0.0).to_le_bytes());
        out[at + 21..at + 25].copy_from_slice(&a.vote_count.to_le_bytes());
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn computes_nice_percent_for_extreme_values() {
        let mut inp = Vec::new();
        for v in [i64::MAX / 2, i64::MAX - i64::MAX / 2] {
            inp.extend_from_slice(&v.to_le_bytes());
        }
        let mut out = [0u8; 16];
        assert!(compute_nice_percent(i64::MAX as u64, &inp, &mut out));
        assert_eq!(i64::from_le_bytes(out[0..8].try_into().unwrap()), 50);
        assert_eq!(i64::from_le_bytes(out[8..16].try_into().unwrap()), 50);
    }
}

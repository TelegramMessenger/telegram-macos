use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_models::preview::{self, Admission, Failure, HEADER_BYTES};

fn number(input: &mut &[u8]) -> Option<u64> {
    let (head, rest) = input.split_first_chunk::<8>()?;
    *input = rest;
    Some(u64::from_le_bytes(*head))
}

fn optional_total(input: &[u8]) -> Option<Option<u64>> {
    match input {
        [] => Some(None),
        _ => Some(Some(u64::from_le_bytes(input.try_into().ok()?))),
    }
}

fn admission<T>(id: u64, work: impl FnOnce(&mut Admission) -> T) -> Option<T> {
    let held = find::<Mutex<Admission>>(id)?;
    let mut admission = held.lock().unwrap_or_else(PoisonError::into_inner);
    Some(work(&mut admission))
}

pub fn request(message: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(preview::check_request(message)?.to_le_bytes().to_vec()))
}

pub fn page(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let ticket = number(&mut input)?;
        let received = number(&mut input)?;
        let maximum = number(&mut input)?;
        let total = Some(number(&mut input)?).filter(|total| *total != u64::MAX);
        let size = number(&mut input)?;
        if input.len() > HEADER_BYTES {
            return None;
        }
        let Some(count) = preview::check_page(input, size, received, total, maximum) else {
            return Some(vec![0]);
        };
        let fits = total.is_some()
            || admission(id, |admission| admission.reserve(ticket, count)).unwrap_or(false);
        Some([&[if fits { 1 } else { 2 }][..], &count.to_le_bytes()].concat())
    })
}

pub fn next(mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let offset = number(&mut input)?;
        let done = number(&mut input)?;
        let (length, may_go) = preview::next_page(offset, done, optional_total(input)?)?;
        Some([&length.to_le_bytes()[..], &[u8::from(may_go)]].concat())
    })
}

pub fn open(mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let requests = number(&mut input)?;
            let budget = number(&mut input)?;
            input
                .is_empty()
                .then(|| Mutex::new(Admission::new(requests, budget)))
        },
    )
}

pub fn take(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        Some(admission(id, Admission::take)??.to_le_bytes().to_vec())
    })
}

pub fn reserve(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let ticket = number(&mut input)?;
        let count = number(&mut input)?;
        if !input.is_empty() {
            return None;
        }
        Some(vec![u8::from(admission(id, |admission| {
            admission.reserve(ticket, count)
        })?)])
    })
}

pub fn finish(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let ticket = number(&mut input)?;
        if !input.is_empty() {
            return None;
        }
        admission(id, |admission| admission.finish(ticket))?;
        Some(Vec::new())
    })
}

pub fn failures(mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (&record, rest) = input.split_first()?;
        input = rest;
        let now = f64::from_bits(number(&mut input)?);
        let (times, rest) = input.as_chunks::<8>();
        if !rest.is_empty() || times.len() > 8 {
            return None;
        }
        let times: Vec<f64> = times.iter().map(|time| f64::from_le_bytes(*time)).collect();
        match record {
            0 => Some(vec![u8::from(preview::allows_connection(&times, now))]),
            1 => Some(
                preview::record_failure(&times, now)
                    .into_iter()
                    .flat_map(f64::to_le_bytes)
                    .collect(),
            ),
            _ => None,
        }
    })
}

pub fn blames(input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let &[failure, has_whole_file @ (0 | 1)] = input else {
            return None;
        };
        let failure = match failure {
            0 => Failure::HostileReply,
            1 => Failure::Timeout,
            2 => Failure::Crash,
            3 => Failure::Other,
            _ => return None,
        };
        Some(vec![u8::from(preview::blames_file(
            failure,
            has_whole_file == 1,
        ))])
    })
}

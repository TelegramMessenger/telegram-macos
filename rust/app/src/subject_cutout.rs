use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use telegram_subject_cutout::{Photo, Refusal, Subjects};

struct Session {
    pixels: Vec<u8>,
    width: usize,
    height: usize,
    row_bytes: usize,
    is_bgra: bool,
    point: Option<(f64, f64)>,
    cancelled: AtomicBool,
    subjects: Mutex<Option<Arc<Subjects>>>,
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if input.len() < 48 {
                return None;
            }
            let width = usize::try_from(u64::from_le_bytes(input[0..8].try_into().ok()?)).ok()?;
            let height = usize::try_from(u64::from_le_bytes(input[8..16].try_into().ok()?)).ok()?;
            let row_bytes =
                usize::try_from(u64::from_le_bytes(input[16..24].try_into().ok()?)).ok()?;
            let flags = u64::from_le_bytes(input[24..32].try_into().ok()?);
            if flags & !3 != 0 {
                return None;
            }
            let is_bgra = flags & 1 != 0;
            let point = if flags & 2 != 0 {
                let x = f64::from_le_bytes(input[32..40].try_into().ok()?);
                let y = f64::from_le_bytes(input[40..48].try_into().ok()?);
                Some((x, y))
            } else {
                None
            };
            let pixels = input[48..].to_vec();
            let _ = Photo::new(&pixels, width, height, row_bytes, is_bgra).ok()?;
            Some(Session {
                pixels,
                width,
                height,
                row_bytes,
                is_bgra,
                point,
                cancelled: AtomicBool::new(false),
                subjects: Mutex::new(None),
            })
        },
    )
}

fn cancel(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || !output.is_empty() {
        return false;
    }
    let Some(session) = find::<Session>(id) else {
        return false;
    };
    session.cancelled.store(true, Ordering::Release);
    true
}

fn read(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if !input.is_empty() {
            return None;
        }
        let session = find::<Session>(id)?;
        if session.cancelled.load(Ordering::Acquire) {
            return Some(vec![2]);
        }
        let photo = Photo::new(
            &session.pixels,
            session.width,
            session.height,
            session.row_bytes,
            session.is_bgra,
        )
        .ok()?;
        match photo.subjects(session.point, || session.cancelled.load(Ordering::Acquire)) {
            Err(Refusal::Cancelled) => Some(vec![2]),
            Err(Refusal::Layout) => None,
            Ok(None) => Some(vec![0]),
            Ok(Some(subjects)) => {
                let width = u32::try_from(subjects.width()).ok()?;
                let height = u32::try_from(subjects.height()).ok()?;
                let labels = subjects.labels();
                let mut out = Vec::with_capacity(9 + labels.len() * 4);
                out.push(1);
                out.extend_from_slice(&width.to_le_bytes());
                out.extend_from_slice(&height.to_le_bytes());
                for &label in labels {
                    out.extend_from_slice(&label.to_le_bytes());
                }
                let mut slot = session.subjects.lock().ok()?;
                *slot = Some(Arc::new(subjects));
                Some(out)
            }
        }
    })
}

fn cut(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (chunks, []) = input.as_chunks::<4>() else {
            return None;
        };
        let session = find::<Session>(id)?;
        if session.cancelled.load(Ordering::Acquire) {
            return None;
        }
        let subjects = {
            let slot = session.subjects.lock().ok()?;
            Arc::clone(slot.as_ref()?)
        };
        let wanted: Vec<u32> = chunks.iter().map(|&c| u32::from_le_bytes(c)).collect();
        let photo = Photo::new(
            &session.pixels,
            session.width,
            session.height,
            session.row_bytes,
            session.is_bgra,
        )
        .ok()?;
        subjects
            .cut(
                &photo,
                |label| wanted.contains(&label),
                || session.cancelled.load(Ordering::Acquire),
            )
            .ok()
    })
}

loom_bridge::border! {
    answer telegram_subject_cutout_open = open;
    answer telegram_subject_cutout_read = read;
    answer telegram_subject_cutout_cut = cut;
}

loom_bridge::border! {
    fill telegram_subject_cutout_cancel = cancel;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    #[test]
    fn rejects_invalid_layout_and_honors_cancel() {
        assert!(id(open(0, &[0u8; 16])).is_none());
        let mut input = Vec::with_capacity(48 + 4 * 4 * 4);
        for word in [4u64, 4, 16, 0, 0, 0] {
            input.extend_from_slice(&word.to_le_bytes());
        }
        input.extend_from_slice(&[255u8; 64]);
        let session = id(open(0, &input)).unwrap();
        assert!(cancel(session, &[], &mut []));
        assert!(format!("{:?}", read(session, &[])).ends_with("state: 0 }"));
        assert!(!format!("{:?}", cut(session, &[])).ends_with("state: 0 }"));
    }
}

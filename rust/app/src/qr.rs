use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_qr_reader::{QrCode, QrPixels, QrPoint};

fn size(value: u64) -> Option<usize> {
    value.try_into().ok()
}

pub fn open(sides: u64, _: &[u8]) -> LoomBridgeAnswer {
    let picture = || QrPixels::new(size(sides & 0xFFFF_FFFF)?, size(sides >> 32)?);
    keep(|_| 0, || picture().map(|picture| Mutex::new(Some(picture))))
}

pub fn add(id: u64, pixels: &[u8], _: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<Option<QrPixels>>>(id) else {
        return false;
    };
    let Ok(mut picture) = kept.lock() else {
        return false;
    };
    let is_added = picture.as_mut().is_some_and(|picture| picture.add(pixels));
    if !is_added {
        *picture = None;
    }
    is_added
}

fn take(id: u64) -> Option<QrPixels> {
    find::<Mutex<Option<QrPixels>>>(id)?.lock().ok()?.take()
}

fn append(answer: &mut Vec<u8>, code: &QrCode) {
    let corners = [
        code.top_left,
        code.top_right,
        code.bottom_left,
        code.bottom_right,
    ];
    for QrPoint { x, y } in corners {
        answer.extend(x.to_le_bytes());
        answer.extend(y.to_le_bytes());
    }
    for part in [code.text.as_bytes(), &code.bytes] {
        answer.extend((part.len() as u64).to_le_bytes());
        answer.extend(part);
    }
}

pub fn codes(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut answer = Vec::new();
        let codes = take(id)?.codes()?;
        codes.iter().for_each(|code| append(&mut answer, code));
        Some(answer)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::LoomBridgeAnswer;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    fn opened(width: u64, height: u64) -> u64 {
        let text = format!("{:?}", open(height << 32 | width, &[]));
        let id = text.split(['{', ':', ',']).nth(2).unwrap();
        id.trim().parse().unwrap()
    }

    #[test]
    fn a_picture_that_was_refused_once_stays_refused() {
        let picture = opened(30, 40);
        assert!(add(picture, &[9; 4000], &mut []));
        assert!(!add(picture, &[9; 801], &mut []));
        assert!(!add(picture, &[9; 800], &mut []));
        assert!(!is_done(codes(picture, &[])));
    }

    #[test]
    fn a_picture_is_read_once_and_only_when_it_is_whole() {
        let (whole, short) = (opened(30, 40), opened(30, 40));
        assert!(add(whole, &[9; 4800], &mut []));
        assert!(add(short, &[9; 4799], &mut []));
        assert!(is_done(codes(whole, &[])));
        assert!(!is_done(codes(whole, &[])));
        assert!(!is_done(codes(short, &[])));
        assert!(!is_done(codes(u64::MAX, &[])));
        assert!(!add(u64::MAX, &[], &mut []));
    }

    #[test]
    fn sides_outside_their_range_are_refused() {
        for sides in [0, u64::MAX, 20 | 400 << 32, 0xFFFF_FFFF | 21 << 32] {
            assert!(!is_done(open(sides, &[])));
        }
    }
}

use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::{iter::once, sync::Mutex};
use telegram_qr_reader::{Correction, QrCode, QrMessage, QrPicture, QrPixels, QrPoint, QrVersion};

const MASKS: usize = 8;
const MASK_PERIOD: usize = 12;

fn size(value: u64) -> Option<usize> {
    value.try_into().ok()
}

fn version(number: u64) -> Option<QrVersion> {
    QrVersion::new(size(number)?)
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

fn message(message: Option<QrMessage>) -> LoomBridgeAnswer {
    let origin = QrPoint::ZERO;
    let code = |QrMessage { text, bytes }| QrCode {
        text,
        bytes,
        top_left: origin,
        top_right: origin,
        bottom_left: origin,
        bottom_right: origin,
    };
    bytes(|| {
        let mut answer = Vec::new();
        append(&mut answer, &code(message?));
        Some(answer)
    })
}

pub fn content(number: u64, codewords: &[u8]) -> LoomBridgeAnswer {
    message(size(number).and_then(|number| QrMessage::decode(codewords, number)))
}

pub fn modules(number: u64, modules: &[u8]) -> LoomBridgeAnswer {
    let modules = modules
        .iter()
        .map(|&module| module != 0)
        .collect::<Vec<_>>();
    message(version(number).and_then(|version| version.message(&modules)))
}

pub fn corrected(limits: u64, block: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Correction::corrected(block, size(limits & 0xFF)?, size(limits >> 8)?))
}

pub fn levels(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    let sizes = |levels: Vec<QrPicture>| {
        levels
            .iter()
            .flat_map(|level| (level.gray().len() as u64).to_le_bytes())
            .collect()
    };
    bytes(|| take(id)?.levels().map(sizes))
}

pub fn versions(number: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let version = version(number)?;
        let blocks = (0..4).filter_map(|level| version.blocks(level));
        let blocks = blocks.flat_map(|(count, check_length)| [count, check_length]);
        let numbers = once(version.size())
            .chain(blocks)
            .chain(version.centers().iter().copied());
        numbers.map(|number| u8::try_from(number).ok()).collect()
    })
}

pub fn tables(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    let places = || (0..MASK_PERIOD).flat_map(|y| (0..MASK_PERIOD).map(move |x| (x, y)));
    let masks =
        (0..MASKS).flat_map(|mask| places().map(move |(x, y)| QrVersion::is_masked(x, y, mask)));
    let formats = QrVersion::FORMATS
        .iter()
        .flat_map(|format| [*format as u8, (format >> 8) as u8]);
    bytes(|| Some(formats.chain(masks.map(u8::from)).collect()))
}

pub fn divisor(degree: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Correction::divisor(size(degree)?))
}

pub fn remainder(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((divisor, data)) = input.split_at_checked(output.len()) else {
        return false;
    };
    output.copy_from_slice(&Correction::remainder(data, divisor));
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::LoomBridgeAnswer;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        format!("{answer:?}").ends_with("state: 0 }")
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
    fn numbers_outside_their_range_are_refused() {
        for sides in [0, u64::MAX, 20 | 400 << 32, 0xFFFF_FFFF | 21 << 32] {
            assert!(!is_done(open(sides, &[])));
        }
        for number in [0, 41, u64::MAX] {
            assert!(!is_done(versions(number, &[])));
            assert!(!is_done(modules(number, &[1; 500])));
        }
        assert!(!is_done(modules(1, &[1; 440])));
        assert!(!is_done(divisor(0, &[])));
        assert!(!is_done(divisor(256, &[])));
        assert!(!remainder(0, &[1, 2], &mut [0; 3]));
    }
}

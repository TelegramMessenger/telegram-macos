use crate::reader::Bytes;

const HEADER: i64 = 0x6a70_3268;
const IMAGE_HEADER: i64 = 0x6968_6472;
const CODESTREAM: i64 = 0x6a70_3263;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PdfImageHeader {
    pub width: i64,
    pub height: i64,
    pub bits_per_component: i64,
}

impl PdfImageHeader {
    pub fn parse(data: &[u8]) -> Option<Self> {
        let bytes = Bytes::new(data);
        jpeg(bytes).or_else(|| codestream(bytes)).or_else(|| container(bytes))
    }

    fn new(width: i64, height: i64, bits_per_component: i64) -> Option<Self> {
        ((1..=65536).contains(&width) && (1..=65536).contains(&height) && (1..=32).contains(&bits_per_component))
            .then_some(Self { width, height, bits_per_component })
    }
}

fn jpeg(mut bytes: Bytes) -> Option<PdfImageHeader> {
    let mut frame = None;
    if bytes.integer(2) != Some(0xffd8) {
        return None;
    }
    while let Some(marker) = bytes.marker() {
        match marker {
            0x01 | 0xd0..=0xd7 => {}
            0xc0..=0xc3 | 0xc9..=0xcb => {
                if frame.is_some() {
                    return None;
                }
                let length = bytes.integer(2)?;
                let depth = bytes.integer(1)?;
                let height = bytes.integer(2)?;
                let width = bytes.integer(2)?;
                let components = bytes.integer(1)?;
                if components == 0 || length != 8 + components * 3 || !bytes.skip(components as usize * 3) {
                    return None;
                }
                frame = Some(PdfImageHeader::new(width, height, depth)?);
            }
            0xc4 | 0xcc | 0xdb..=0xdd | 0xe0..=0xef | 0xfe => {
                let length = bytes.integer(2)?;
                if !bytes.skip((length - 2).max(0) as usize) {
                    return None;
                }
            }
            0xda => return frame,
            _ => return None,
        }
    }
    None
}

fn container(mut boxes: Bytes) -> Option<PdfImageHeader> {
    let mut declared: Option<PdfImageHeader> = None;
    if boxes.integer(4) != Some(12) || boxes.integer(4) != Some(0x6a50_2020) || boxes.integer(4) != Some(0x0d0a_870a) {
        return None;
    }
    while let Some((kind, content)) = boxes.jpeg2000_box() {
        match kind {
            HEADER => {
                if declared.is_some() {
                    return None;
                }
                declared = Some(image_header(content)?);
            }
            CODESTREAM => {
                let declared = declared?;
                let decoded = codestream(content)?;
                return PdfImageHeader::new(
                    declared.width.max(decoded.width),
                    declared.height.max(decoded.height),
                    declared.bits_per_component.max(decoded.bits_per_component),
                );
            }
            _ => {}
        }
    }
    None
}

fn image_header(mut boxes: Bytes) -> Option<PdfImageHeader> {
    let (kind, mut bytes) = boxes.jpeg2000_box()?;
    if kind != IMAGE_HEADER {
        return None;
    }
    let height = bytes.integer(4)?;
    let width = bytes.integer(4)?;
    if !bytes.skip(2) {
        return None;
    }
    let depth = bytes.integer(1)?;
    PdfImageHeader::new(width, height, if depth == 255 { 1 } else { (depth & 127) + 1 })
}

fn codestream(mut bytes: Bytes) -> Option<PdfImageHeader> {
    if bytes.integer(4) != Some(0xff4f_ff51) {
        return None;
    }
    let length = bytes.integer(2)?;
    if !bytes.skip(2) {
        return None;
    }
    let right = bytes.integer(4)?;
    let bottom = bytes.integer(4)?;
    let left = bytes.integer(4)?;
    let top = bytes.integer(4)?;
    if !bytes.skip(16) {
        return None;
    }
    let components = bytes.integer(2)?;
    if length != 38 + components * 3 {
        return None;
    }
    let mut depth = 0;
    for _ in 0..components {
        let precision = bytes.integer(1)?;
        if !bytes.skip(2) {
            return None;
        }
        depth = depth.max((precision & 127) + 1);
    }
    PdfImageHeader::new(right - left, bottom - top, depth)
}

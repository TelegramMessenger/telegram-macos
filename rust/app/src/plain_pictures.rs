use telegram_images::heif;
use telegram_tiff_pictures::{PhotoshopPicture, TiffPicture, WindowsBitmap};
use telegram_plain_pictures::{NetpbmPicture, Plan, RadiancePicture, Size};

const MOST_OUTPUT_SIDE: usize = 8192;
const MOST_INPUT_BYTES: usize = 1 << 30;
const KIND_NETPBM: u8 = 1;
const KIND_RADIANCE: u8 = 2;
const KIND_ICNS: u8 = 3;
const KIND_ICO: u8 = 4;
const KIND_BITMAP: u8 = 5;
const KIND_PHOTOSHOP: u8 = 6;
const KIND_PDF: u8 = 7;
const KIND_TIFF: u8 = 8;
const KIND_HEIF: u8 = 9;

enum Picture<'a> {
    Netpbm(NetpbmPicture<'a>),
    Radiance(RadiancePicture<'a>),
}

impl<'a> Picture<'a> {
    fn kind(bytes: &[u8]) -> Option<u8> {
        if NetpbmPicture::matches(bytes) {
            Some(KIND_NETPBM)
        } else if RadiancePicture::matches(bytes) {
            Some(KIND_RADIANCE)
        } else {
            None
        }
    }

    fn new(bytes: &'a [u8]) -> Option<(u8, Self)> {
        if NetpbmPicture::matches(bytes) {
            NetpbmPicture::new(bytes).map(|picture| (KIND_NETPBM, Self::Netpbm(picture)))
        } else if RadiancePicture::matches(bytes) {
            RadiancePicture::new(bytes).map(|picture| (KIND_RADIANCE, Self::Radiance(picture)))
        } else {
            None
        }
    }

    fn size(&self) -> Size {
        match self {
            Self::Netpbm(picture) => Size {
                width: picture.width,
                height: picture.height,
            },
            Self::Radiance(picture) => Size {
                width: picture.width,
                height: picture.height,
            },
        }
    }

    fn needed_bytes(&self, target: Size) -> usize {
        match self {
            Self::Netpbm(picture) => picture.needed_bytes(target),
            Self::Radiance(picture) => picture.needed_bytes(target),
        }
    }

    fn premultiplied_bgra(&self, target: Size) -> Option<Vec<u8>> {
        match self {
            Self::Netpbm(picture) => picture.premultiplied_bgra(target, &|| false, &shrink),
            Self::Radiance(picture) => picture.premultiplied_bgra(target, &|| false, &shrink),
        }
    }
}

fn target_size(sides: u64) -> Option<Size> {
    let width = usize::try_from(sides & 0xFFFF_FFFF).ok()?;
    let height = usize::try_from(sides >> 32).ok()?;
    ((1..=MOST_OUTPUT_SIDE).contains(&width) && (1..=MOST_OUTPUT_SIDE).contains(&height))
        .then_some(Size { width, height })
}

fn shrink(input: &[u8], from: Size, output: &mut [u8], to: Size) -> bool {
    let Some(pixels) = Plan::rows(from, to).render(
        || (),
        |_, part| {
            part.start_band(part.rows());
            for y in part.rows() {
                let at = y * from.width * 4;
                part.paint(0..from.width, y, |row| {
                    row.copy_from_slice(&input[at..at + row.len()])
                });
            }
            part.finish_band();
            Some(())
        },
    ) else {
        return false;
    };
    if pixels.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&pixels);
    true
}

pub fn header(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id == 1 {
        let [slot] = output else { return false };
        *slot = if input.starts_with(b"icns") {
            KIND_ICNS
        } else if input.starts_with(b"\0\0\x01\0") {
            KIND_ICO
        } else if WindowsBitmap::matches(input) {
            KIND_BITMAP
        } else if PhotoshopPicture::matches(input) {
            KIND_PHOTOSHOP
        } else if input.starts_with(b"%PDF-") {
            KIND_PDF
        } else if let Some(kind) = Picture::kind(input) {
            kind
        } else if TiffPicture::matches(input) {
            KIND_TIFF
        } else if heif::has_header(input) {
            KIND_HEIF
        } else {
            0
        };
        return true;
    }
    let ([slot], Some(kind)) = (output, Picture::kind(input)) else {
        return false;
    };
    *slot = kind;
    true
}

pub fn probe(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 24 || input.len() > MOST_INPUT_BYTES {
        return false;
    }
    let Some((kind, picture)) = Picture::new(input) else {
        return false;
    };
    let Size { width, height } = picture.size();
    output[..8].copy_from_slice(&u64::from(kind).to_le_bytes());
    output[8..16].copy_from_slice(&(width as u64).to_le_bytes());
    output[16..24].copy_from_slice(&(height as u64).to_le_bytes());
    true
}

pub fn needed(sides: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 || input.len() > MOST_INPUT_BYTES {
        return false;
    }
    let Some((target, (_, picture))) = target_size(sides).zip(Picture::new(input)) else {
        return false;
    };
    let source = picture.size();
    if target.width > source.width || target.height > source.height {
        return false;
    }
    let needed = picture.needed_bytes(target);
    output.copy_from_slice(&(needed as u64).to_le_bytes());
    true
}

pub fn decode(sides: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() > MOST_INPUT_BYTES {
        return false;
    }
    let Some(target) = target_size(sides) else {
        return false;
    };
    let Some(expected) = target
        .width
        .checked_mul(target.height)
        .and_then(|count| count.checked_mul(4))
    else {
        return false;
    };
    if output.len() != expected {
        return false;
    }
    let Some((_, picture)) = Picture::new(input) else {
        return false;
    };
    let Some(pixels) = picture.premultiplied_bgra(target) else {
        return false;
    };
    if pixels.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&pixels);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packed(width: u64, height: u64) -> u64 {
        height << 32 | width
    }

    fn number(bytes: &[u8]) -> u64 {
        u64::from_le_bytes(bytes.try_into().unwrap())
    }

    #[test]
    fn portable_picture_prefixes() {
        let bitmap = [
            0x42, 0x4d, 34, 0, 0, 0, 0, 0, 0, 0, 26, 0, 0, 0, 12, 0, 0, 0,
            2, 0, 1, 0, 1, 0, 24, 0, 10, 20, 30, 40, 50, 60, 0, 0,
        ];
        for (prefix, kind) in [
            (&bitmap[..], KIND_BITMAP),
            (b"BN", 0),
            (b"icnsftyp1234", KIND_ICNS),
            (b"\0\0\x01\0", KIND_ICO),
            (b"8BPS\0\x01", KIND_PHOTOSHOP),
            (b"8BPS\0\x02", KIND_PHOTOSHOP),
            (b"8BPS\0\x03", 0),
            (b"%PDF-", KIND_PDF),
            (b"P6 2 1 255\n", KIND_NETPBM),
            (b"#?RADIANCE\n", KIND_RADIANCE),
            (b"II*\0ftyp1234", KIND_TIFF),
            (b"MM\0*", KIND_TIFF),
            (b"II+\0\x08\0\0\0", KIND_TIFF),
            (b"MM\0+\0\x08\0\0", KIND_TIFF),
            (b"MM\0+\0\x08\0", 0),
            (b"1234ftypavif", KIND_HEIF),
            (b"1234ftypavi", 0),
            (b"", 0),
        ] {
            let mut out = [255];
            assert!(header(1, prefix, &mut out));
            assert_eq!(out, [kind], "{prefix:?}");
            assert!(header(1, &prefix[..prefix.len().min(12)], &mut out));
            assert_eq!(out, [kind]);
        }
        assert!(!header(1, b"BM", &mut []));
    }

    #[test]
    fn headers_probes_and_needed_bytes_check_lengths_and_bounds() {
        let p6 = b"P6 2 1 255\n\xff\0\0\0\xff\0";
        let hdr = b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 1 +X 2\n\xff\0\0\x80\0\xff\0\x80";
        let mut kind = [0; 1];
        assert!(header(0, p6, &mut kind) && kind == [KIND_NETPBM]);
        assert!(header(0, hdr, &mut kind) && kind == [KIND_RADIANCE]);
        assert!(!header(0, b"nope", &mut kind));
        assert!(!header(0, p6, &mut []));
        assert!(!header(0, p6, &mut [0; 2]));

        let mut info = [0; 24];
        assert!(probe(0, p6, &mut info));
        assert_eq!(
            (
                number(&info[..8]),
                number(&info[8..16]),
                number(&info[16..24])
            ),
            (1, 2, 1)
        );
        assert!(probe(0, hdr, &mut info));
        assert_eq!(
            (
                number(&info[..8]),
                number(&info[8..16]),
                number(&info[16..24])
            ),
            (2, 2, 1)
        );
        assert!(!probe(0, p6, &mut [0; 23]));
        assert!(!probe(0, b"P6 0 1 255\n", &mut info));

        let mut bytes = [0; 8];
        assert!(needed(packed(2, 1), p6, &mut bytes));
        assert_eq!(number(&bytes) as usize, p6.len() + 2 * 20 + 2 * 4);
        assert!(needed(packed(2, 1), hdr, &mut bytes));
        assert_eq!(number(&bytes) as usize, hdr.len() + 2 * 4 + 2 * 20 + 2 * 4);
        assert!(!needed(packed(3, 1), p6, &mut bytes));
        assert!(!needed(packed(0, 1), p6, &mut bytes));
        assert!(!needed(packed(8193, 1), p6, &mut bytes));
        assert!(!needed(packed(2, 1), p6, &mut [0; 7]));
    }

    #[test]
    fn decode_writes_bgra_and_refuses_wrong_buffers() {
        let p6 = b"P6 2 1 255\n\xff\0\0\0\xff\0";
        let mut pixels = [0; 8];
        assert!(decode(packed(2, 1), p6, &mut pixels));
        assert_eq!(pixels, [0, 0, 255, 255, 0, 255, 0, 255]);
        assert!(!decode(packed(2, 1), p6, &mut [0; 7]));
        assert!(!decode(packed(2, 1), p6, &mut [0; 9]));
        assert!(!decode(packed(3, 1), p6, &mut [0; 12]));
        assert!(!decode(0, p6, &mut []));

        let wide = [b"P4 65536 1\n".as_slice(), &vec![0; 8192]].concat();
        let mut thumb = [0; 8];
        assert!(decode(packed(2, 1), &wide, &mut thumb));
        assert_eq!(thumb, [255; 8]);
    }
}

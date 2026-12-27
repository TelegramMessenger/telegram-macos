#![forbid(unsafe_code)]

use std::{cell::Cell, io::Write};
use telegram_pdf::{
    Document, File,
    budget::{Budget, MOST_HELD, PAGE_WORK},
};

fn stream(fields: &str, content: &[u8]) -> Vec<u8> {
    let mut bytes = format!("<< {fields} /Length {} >>\nstream\n", content.len()).into_bytes();
    bytes.extend_from_slice(content);
    bytes.extend_from_slice(b"\nendstream");
    bytes
}

fn calendar() -> Vec<u8> {
    let mut colors = Vec::new();
    let mut alpha = Vec::new();
    for y in 0..64i32 {
        for x in 0..64i32 {
            colors.extend([255, 64 + y as u8 * 2, x as u8]);
            let radius = (2 * x - 63).pow(2) + (2 * y - 63).pow(2);
            alpha.push((3200 - radius).clamp(0, 255) as u8);
        }
    }
    let card = |label: &str, sky: &str, icon: &str| {
        let ops = format!(
            "{sky} rg 0 0 128 64 re f 1 1 1 rg 12 14 40 2 re f \
            BT /Title 30 Tf 14 24 Td ({label}) Tj ET \
            q 48 0 0 48 68 8 cm /{icon} Do Q q 8 0 0 8 52 48 cm /{icon} Do Q"
        );
        stream("", ops.as_bytes())
    };
    let objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>".to_vec(),
        b"<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] /MediaBox [0 0 128 64] \
            /Resources << /Font << /Title 7 0 R >> /XObject << /Sun 11 0 R /Moon 13 0 R >> >> >>"
            .to_vec(),
        b"<< /Type /Page /Parent 2 0 R /Contents 5 0 R >>".to_vec(),
        b"<< /Type /Page /Parent 2 0 R /Contents 6 0 R >>".to_vec(),
        card("AM", "0 0.5 1", "Sun"),
        card("PM", "0 0 0.25", "Moon"),
        b"<< /Type /Font /Subtype /Type3 /FontBBox [0 0 .5 .7] /FontMatrix [1 0 0 1 0 0] \
            /CharProcs << /A 8 0 R /M 9 0 R /P 10 0 R >> /Resources << >> \
            /Encoding << /Type /Encoding /Differences [65 /A 77 /M 80 /P] >> \
            /FirstChar 65 /LastChar 80 /Widths [.6 0 0 0 0 0 0 0 0 0 0 0 .6 0 0 .6] >>"
            .to_vec(),
        stream("", b".6 0 0 0 .5 .7 d1 .1 0 0 .1 0 0 cm 0 0 1 7 re 4 0 1 7 re 1 6 3 1 re 1 3 3 1 re f"),
        stream("", b".6 0 0 0 .5 .7 d1 .1 0 0 .1 0 0 cm 0 0 1 7 re 4 0 1 7 re 1 5 1 1 re 2 4 1 1 re 3 5 1 1 re f"),
        stream("", b".6 0 0 0 .5 .7 d1 .1 0 0 .1 0 0 cm 0 0 1 7 re 1 6 4 1 re 4 4 1 2 re 1 3 4 1 re f"),
        stream(
            "/Type /XObject /Subtype /Image /Width 64 /Height 64 /ColorSpace /DeviceRGB /BitsPerComponent 8 /SMask 12 0 R",
            &colors,
        ),
        stream(
            "/Type /XObject /Subtype /Image /Width 64 /Height 64 /ColorSpace /DeviceGray /BitsPerComponent 8",
            &alpha,
        ),
        stream(
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ColorSpace /DeviceGray /BitsPerComponent 8 /Mask 14 0 R",
            &[255; 64],
        ),
        stream(
            "/Type /XObject /Subtype /Image /Width 8 /Height 8 /ImageMask true /BitsPerComponent 1",
            &[0xcf, 0x9f, 0x3f, 0x3f, 0x3f, 0x1e, 0x81, 0xc3],
        ),
    ];
    let mut pdf = b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n".to_vec();
    let count = objects.len() + 1;
    let mut xref = format!("xref\n0 {count}\n0000000000 65535 f \n").into_bytes();
    for (i, object) in objects.iter().enumerate() {
        writeln!(xref, "{:010} 00000 n ", pdf.len()).unwrap();
        writeln!(pdf, "{} 0 obj", i + 1).unwrap();
        pdf.extend_from_slice(object);
        pdf.extend_from_slice(b"\nendobj\n");
    }
    let offset = pdf.len();
    pdf.extend(xref);
    writeln!(pdf, "trailer\n<< /Size {count} /Root 1 0 R >>\nstartxref\n{offset}\n%%EOF").unwrap();
    pdf
}

fn fnv1a(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf29ce484222325, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100000001b3))
}

#[test]
fn day_and_night_keep_their_text_and_masked_images_at_each_scale() {
    let swift = [
        [0xbde30ec8557e0a37, 0xb086b163d26c1cc9, 0x2f842f2b56520885],
        [0x9915869ccf54b605, 0x504bd76671ba94c5, 0x1eb9466e5bad33a5],
    ];
    let pdf = calendar();
    let polled = Cell::new(false);
    let cancel = || {
        polled.set(true);
        false
    };
    let mut doc = Document::with_options(&pdf, &cancel, &(), &()).unwrap();
    assert_eq!(doc.page_count(), 2);
    for page in [0, 1, 0] {
        assert_eq!(doc.size(page), Some((128., 64.)));
        polled.set(false);
        assert_eq!(doc.text(page).unwrap(), ["AM", "PM"][page]);
        assert!(polled.get());
        for (scale, expected) in [1, 2, 4].into_iter().zip(swift[page]) {
            polled.set(false);
            let pixels = doc.pixels(page, 128 * scale, 64 * scale).unwrap();
            assert!(polled.get());
            assert_eq!(pixels.len(), 128 * 64 * scale * scale * 4);
            assert_eq!(fnv1a(&pixels), expected, "page {page}, scale {scale}");
        }
    }
}

#[test]
fn painting_releases_picture_and_mask_storage_after_each_page() {
    let pdf = calendar();
    let mut file = File::open(&pdf).unwrap();
    for page in 0..2 {
        file.budget = Budget::new(PAGE_WORK, &|| false);
        let pixels = file.paint(page, 128, 64, &()).unwrap();
        let pixel = |x: usize, y: usize| &pixels[4 * (y * 128 + x)..][..4];
        assert_eq!(pixel(15, 30), [255; 4]);
        assert_eq!(pixel(15, 49), [255; 4]);
        if page == 0 {
            assert_eq!(pixel(53, 12), [255, 135, 12, 255]);
            assert_eq!(pixel(92, 32), [255, 128, 32, 255]);
            assert_eq!(pixel(112, 32), [186, 128, 112, 255]);
        } else {
            assert_eq!(pixel(53, 12), [255; 4]);
            assert_eq!(pixel(77, 32), [255; 4]);
            assert_eq!(pixel(92, 32), [0, 0, 64, 255]);
        }
        assert!(file.budget.hold(MOST_HELD).is_some());
    }
}

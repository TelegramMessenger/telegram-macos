#![forbid(unsafe_code)]

use telegram_pdf::{
    File,
    budget::{Budget, MOST_HELD, PAGE_WORK},
};

const FOUR: [u8; 142] = *b"\xffO\xffQ\x002\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\x04\x07\x01\x01\x07\x01\x01\x07\x01\x01\x07\x01\x01\xffR\0\x0c\0\0\0\x01\0\0\x04\x04\0\x01\xff\x5c\0\x04@@\xff\x90\0\x0a\0\0\0\0\0B\0\x01\xff\x93\xdf\x80X\x16\xf9\x96m\xd0\xc4\xc4\xa3*D\x7f\xdf\x80H\x07\x9f\xef\xc6\x9f\x10bp\x87\xdf\x80P\x0c8\x81\xdf\xd4\x07\x22\x0b\xfe\x16\xdf\x80P\x16\xb1[\x851\x11\xc1\x8d\x94\x12\xff\xd9";
const COLORS: [[u8; 3]; 8] = [
    [255, 0, 7],
    [200, 50, 77],
    [100, 100, 177],
    [0, 150, 255],
    [10, 200, 0],
    [20, 250, 90],
    [30, 60, 80],
    [40, 70, 70],
];
const OPACITY: [u8; 8] = [255, 128, 64, 0, 32, 200, 100, 255];
const GRAY: [u8; 121] = *b"\xffO\xffQ\0)\0\0\0\0\0\x08\0\0\0\x08\0\0\0\0\0\0\0\0\0\0\0\x08\0\0\0\x08\0\0\0\0\0\0\0\0\0\x01\x07\x01\x01\xffR\0\x0c\0\0\0\x01\0\x02\x04\x04\0\x01\xff\x5c\0\x0a@@HHPHHP\xff\x90\0\x0a\0\0\0\0\x000\0\x01\xff\x93\xdf\x80(\x07\x8a\xf7\xd6\xbf\xc3\xea\x03\x83\xe7\x04\x0d\0S\x0b<\xc1\xf3\x84\x81\xf2\x04\0\x22\x19\xcah\x03\x7f\xb4/\xff\xd9";

fn with_opacity(kind: u8) -> Vec<u8> {
    let mut file = b"\0\0\0\x3djp2h\0\0\0\x0fcolr\x01\0\0\0\0\0\x10\0\0\0\x22cdef\0\x04".to_vec();
    for (channel, kind, color) in [(0, 0, 1), (1, 0, 2), (2, 0, 3), (3, kind, 0)] {
        file.extend([0, channel, 0, kind, 0, color]);
    }
    file.extend(b"\0\0\0\0jp2c");
    file.extend(FOUR);
    file
}

fn paint(size: (usize, usize), pixels: (usize, usize), images: &[(&str, &[u8])], work: usize) -> Option<Vec<u8>> {
    limited(size, pixels, images, work, MOST_HELD)
}

fn limited(
    size: (usize, usize),
    pixels: (usize, usize),
    images: &[(&str, &[u8])],
    work: usize,
    memory: usize,
) -> Option<Vec<u8>> {
    let (width, height) = size;
    let content = format!("0 0 1 rg 0 0 {width} {height} re f {width} 0 0 {height} 0 0 cm /I Do");
    let mut pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n\
        3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 {width} {height}]/Contents 4 0 R\
        /Resources<</XObject<</I 5 0 R>>>>>>endobj\n4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n",
        content.len()
    )
    .into_bytes();
    for (number, (fields, data)) in (5..).zip(images) {
        let head =
            format!("{number} 0 obj<</Subtype/Image/Width {width}/Height {height}{fields}/Length {}>>", data.len());
        pdf.extend([head.as_bytes(), b"stream\n", data, b"\nendstream endobj\n"].concat());
    }
    pdf.extend(b"trailer<</Root 1 0 R>>\n%%EOF");
    let mut file = File::open(&pdf).unwrap();
    file.budget = Budget::new(work, &|| false);
    let _held = file.budget.hold(MOST_HELD - memory);
    file.paint(0, pixels.0, pixels.1, &())
}

const SCAN: &str = "/Filter/JPXDecode";
const RGB: &str = "/BitsPerComponent 8/ColorSpace/DeviceRGB/SMask 6 0 R";
const SHARES: &str = "/BitsPerComponent 8/ColorSpace/DeviceGray";

#[test]
fn a_scan_has_the_pixels_of_a_plain_picture() {
    let plain: Vec<_> = (0..64u8).map(|i| i % 8 * 20 + i / 8 * 10).collect();
    let draw = |fields: &str, data: &[u8], pixels| paint((8, 8), pixels, &[(fields, data)], PAGE_WORK).unwrap();
    for space in ["", "/ColorSpace/DeviceGray", "/ColorSpace/DeviceGray/Decode[1 0]", "/Mask[50 90]"] {
        let known =
            format!("/BitsPerComponent 8/ColorSpace/DeviceGray{}", space.trim_start_matches("/ColorSpace/DeviceGray"));
        for size in [(8, 8), (16, 24), (11, 5)] {
            let scan = draw(&format!("{SCAN}{space}"), &GRAY, size);
            assert_eq!(scan, draw(&known, &plain, size), "{space} {size:?}");
        }
    }
    let small = draw(SCAN, &GRAY, (4, 4));
    let half = draw(SHARES, &plain, (4, 4));
    assert!(small.iter().zip(&half).all(|(a, b)| a.abs_diff(*b) <= 20));
}

#[test]
fn opacity_inside_the_data_is_used_when_the_page_asks_for_it() {
    let draw = |images: &[(&str, &[u8])]| paint((4, 2), (4, 2), images, PAGE_WORK).unwrap();
    let colors = COLORS.as_flattened();
    let opaque = draw(&[("/BitsPerComponent 8/ColorSpace/DeviceRGB", colors)]);
    for (kind, asked, matte) in [(1, 1, ""), (2, 2, "/Matte[0 0 0]"), (2, 2, "/Matte[0 1 0]")] {
        let scan = with_opacity(kind);
        assert_eq!(draw(&[(SCAN, &scan)]), opaque);
        let masked = draw(&[(RGB, colors), (&format!("{SHARES}{matte}"), &OPACITY)]);
        assert_ne!(masked, opaque);
        assert_eq!(draw(&[(&format!("{SCAN}/SMaskInData {asked}{matte}"), &scan)]), masked);
    }
    let black = draw(&[(RGB, colors), (&format!("{SHARES}/Matte[0 0 0]"), &OPACITY)]);
    assert_eq!(draw(&[(&format!("{SCAN}/SMaskInData 2"), &with_opacity(2))]), black);
}

#[test]
fn damaged_scans_and_small_budgets_leave_the_page_whole() {
    let empty = paint((8, 8), (8, 8), &[(SCAN, &[])], PAGE_WORK).unwrap();
    assert_eq!(empty[..4], [0, 0, 255, 255]);
    for end in 0..GRAY.len() {
        assert_eq!(paint((8, 8), (8, 8), &[(SCAN, &GRAY[..end])], PAGE_WORK).unwrap().len(), 256);
    }
    assert_ne!(paint((8, 8), (8, 8), &[(SCAN, &GRAY)], PAGE_WORK).unwrap(), empty);
    for work in 1..2_000 {
        let _ = paint((8, 8), (8, 8), &[(SCAN, &GRAY)], work);
    }
}

#[test]
fn a_scan_that_is_too_large_for_the_memory_is_drawn_smaller() {
    let draw = |fields, memory| limited((8, 8), (8, 8), &[(fields, &GRAY)], PAGE_WORK, memory);
    let empty = paint((8, 8), (8, 8), &[(SCAN, &[])], PAGE_WORK).unwrap();
    let whole = draw(SCAN, MOST_HELD).unwrap();
    let mut kinds: Vec<_> = (0..20_000).step_by(20).filter_map(|memory| draw(SCAN, memory)).collect();
    kinds.dedup();
    assert_eq!((kinds.len(), &kinds[0], &kinds[3]), (4, &empty, &whole));
    assert!(kinds[2].iter().zip(&whole).all(|(a, b)| a.abs_diff(*b) <= 40));
}

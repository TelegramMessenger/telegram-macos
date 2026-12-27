use std::cell::Cell;
use telegram_pdf::{
    budget::{Budget, MOST_HELD, PAGE_WORK},
    jbig2,
};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).expect("hex fixture")).collect()
}

fn scan(data: &[u8], shared: &[u8], width: usize, height: usize) -> Option<Vec<u8>> {
    jbig2::decode(data, shared, width, height, &mut Budget::new(PAGE_WORK, &|| false))
}

#[test]
fn generic_and_text_regions_match_the_document_samples() {
    let arithmetic = bytes(concat!(
        "00000000300001000000130000000800000008000000000000000000000000000001260001000000",
        "2400000008000000080000000000000000000003fffdff02fefefefec7f7a752fcc993ffac"
    ));
    let words = bytes(concat!(
        "00000000300001000000130000000800000008000000000000000000000000000001000001000000",
        "1800010000000200000002e9c5f800f88888e88888888f008000000002062001010000002e000000",
        "08000000080000000000000000000011000000000002010000000000000000000000000000000000",
        "000340"
    ));
    assert_eq!(scan(&arithmetic, &[], 8, 8), Some(bytes("003f3f033f3f3fff")));
    assert_eq!(scan(&words, &[], 8, 8), Some(bytes("0777771777777770")));
    assert_eq!(scan(&words[65..], &words[..65], 8, 8), Some(bytes("0777771777777770")));
    for data in [&arithmetic, &words] {
        for cut in 0..data.len() {
            if let Some(image) = scan(&data[..cut], &[], 8, 8) {
                assert_eq!(image.len(), 8);
            }
        }
    }
}

fn segment(number: u32, kind: u8, body: &[u8]) -> Vec<u8> {
    let mut bytes = number.to_be_bytes().to_vec();
    bytes.extend([kind, 0, 1]);
    bytes.extend((body.len() as u32).to_be_bytes());
    bytes.extend(body);
    bytes
}

#[test]
fn broken_region_after_ink_preserves_the_cropped_page_and_its_padding() {
    let mut sheet = bytes("00000009000000020000000000000000040000");
    let broken = segment(1, 38, &[1]);
    assert_eq!(scan(&broken, &segment(0, 48, &sheet), 10, 3), Some(vec![0, 127, 0, 127, 255, 255]));
    assert_eq!(scan(&broken, &segment(0, 48, &sheet), 3, 1), Some(vec![31]));
    sheet[16] = 0;
    assert_eq!(scan(&broken, &segment(0, 48, &sheet), 10, 3), None);
}

#[test]
fn bitmaps_charge_the_full_unpacked_size_and_release_it() {
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let hold = budget.hold(MOST_HELD - (8 * 8 + 127)).expect("reserve");
    assert!(jbig2::decode(&[], &[], 8, 8, &mut budget).is_none());
    drop(hold);
    assert!(jbig2::decode(&[], &[], 8, 8, &mut budget).is_some());
    assert!(budget.hold(MOST_HELD).is_some());
    assert_eq!(budget.data(), MOST_HELD - 8);
    for (w, h) in [(65537, 1), (1, 65537), (65536, 2049), (usize::MAX, 2), (1, usize::MAX)] {
        assert!(scan(&[], &[], w, h).is_none());
    }
}

#[test]
fn work_exhaustion_and_cancelled_page_replacements_fail_cleanly() {
    let sheet = bytes("00001f4000001f400000000000000000000000");
    let data: Vec<_> = (0..2000).flat_map(|i| segment(i, 48, &sheet)).collect();
    let polls = Cell::new(0);
    let cancelled = || {
        polls.set(polls.get() + 1);
        polls.get() == 3
    };
    let mut budget = Budget::new(PAGE_WORK, &cancelled);
    assert!(jbig2::decode(&data, &[], 64, 64, &mut budget).is_none());
    assert!(budget.stopped());
    assert_eq!(polls.get(), 3);
    assert!(budget.hold(MOST_HELD).is_some());
    let mut small = Budget::new(208, &|| false);
    assert!(jbig2::decode(&[], &[], 8, 8, &mut small).is_none());
    assert_eq!(small.left(), 0);
    assert!(!small.stopped());
}

#[test]
fn a_fax_region_draws_its_rows_and_stops_at_its_end() {
    let region = |data: &[u8]| {
        let mut body = bytes("0000001000000004000000000000000000");
        body.push(1);
        body.extend(data);
        segment(1, 38, &body)
    };
    let rows = bytes("ff00ff00ff00ff00");
    assert_eq!(scan(&region(&bytes("26a2ffe0020020")), &[], 16, 4), Some(rows.iter().map(|byte| !byte).collect()));
    assert_eq!(scan(&region(&[]), &[], 16, 4), Some(vec![255; 8]));
}

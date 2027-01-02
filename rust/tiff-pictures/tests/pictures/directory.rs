use crate::writer::{Writer, file};
use crate::{opens, page_reds, reds};
use telegram_tiff_pictures::TiffPicture;

fn opens_page(file: &[u8], page: usize) -> bool {
    TiffPicture::new(file, page).is_some()
}

fn page_count(file: &[u8], page: usize) -> usize {
    TiffPicture::new(file, page).expect("a page").page_count
}

#[test]
fn pages_are_counted_as_on_the_mac() {
    let gray = |value| Writer::gray(1, &[value]);
    let pages = [gray(10), gray(20), gray(30).with(254, &[1])];
    let all = file(&pages, 0, false);
    let found: Vec<_> = (0..4).map(|page| page_reds(&all, page)).collect();
    assert_eq!(found, [Some(vec![10]), Some(vec![20]), None, None]);
    assert_eq!(page_count(&all, 1), 2);
    assert_eq!(page_count(&gray(10).with(254, &[1]).file(), 0), 1);
    for next in [1, all.len() as i64 - 6, all.len() as i64, 1 << 31] {
        assert!(!opens(&file(&pages, next, false)), "{next}");
    }
    let start = pages[0].file().len() as i64 - 6 - 12 * 9;
    assert!(!opens(&file(&pages[..1], start, false)));
    assert!(opens_page(&file(&vec![gray(10); 4096], 0, false), 4095));
    assert!(!opens(&file(&vec![gray(10); 4097], 0, false)));
}

#[test]
fn big_tiff_strips_and_tiles_in_both_byte_orders() {
    for is_little in [true, false] {
        let strips = Writer::new(2, 3, vec![vec![1, 2], vec![3, 4], vec![5, 6]]).order(is_little);
        let strips = strips.with_all(&[(278, &[1]), (282, &[100, 1]), (283, &[200, 1])]);
        let tiles = Writer::new(17, 1, vec![vec![37; 256], vec![92; 256]]).with(322, &[16]).with(323, &[16]);
        let big = file(&[strips, tiles], 0, true);
        let first = TiffPicture::new(&big, 0).unwrap();
        assert_eq!(first.page_count, 2);
        assert_eq!(first.corrected_size().unwrap().1, 2.25);
        assert_eq!(reds(&big).unwrap(), [1, 2, 3, 4, 5, 6]);
        assert_eq!(page_reds(&big, 1).unwrap(), [&[37; 16][..], &[92]].concat());
        assert!(!opens_page(&big, 2));
    }
}

#[test]
fn pages_skip_previews_and_masks_between_them() {
    let page = |value, kind: i64| Writer::gray(1, &[value]).with(254, &[kind]);
    let pages = [Writer::gray(1, &[10]), page(20, 1), page(30, 4), page(40, 2)];
    for is_big in [false, true] {
        let all = file(&pages, 0, is_big);
        assert_eq!(page_count(&all, 0), 2);
        let found: Vec<_> = (0..3).map(|page| page_reds(&all, page)).collect();
        assert_eq!(found, [Some(vec![10]), Some(vec![40]), None]);
        assert_eq!(reds(&file(&pages[1..2], 0, is_big)).unwrap(), [20]);
    }
}

#[test]
fn big_tiff_rejects_invalid_sizes_links_and_addresses() {
    let page = Writer::gray(2, &[1, 2]);
    let write = |page: &Writer, next| file(std::slice::from_ref(page), next, true);
    let whole = write(&page, 0);
    assert_eq!(reds(&whole).unwrap(), [1, 2]);
    for end in 0..whole.len() {
        assert!(!opens(&whole[..end]), "{end} bytes");
    }
    let directory = usize::from(whole[8]);
    for index in [4, 6, 12, directory + 4, directory + 7, directory + 12, whole.len() - 1] {
        let mut bad = whole.clone();
        bad[index] = 255;
        assert!(!opens(&bad), "byte {index}");
    }
    for value in [directory as i64, 1 << 32, i64::MAX, -1] {
        assert!(!opens(&write(&page, value)), "{value}");
        for tag in [273, 279] {
            assert!(!opens(&write(&page.clone().with(tag, &[value]), 0)), "{tag} {value}");
        }
    }
}

#[test]
fn every_fact_of_a_multipage_tiff_is_reported() {
    let turned = Writer::new(3, 2, vec![vec![1, 2, 3, 4, 5, 6]]).with_all(&[
        (266, &[2]),
        (274, &[6]),
        (282, &[200, 1]),
        (283, &[100, 1]),
    ]);
    let clear = Writer::new(1, 1, vec![vec![200, 100, 50, 128]]).samples(8, 4, 2).with(338, &[2]);
    let all = file(&[turned, clear], 0, false);
    let first = TiffPicture::new(&all, 0).unwrap();
    let second = TiffPicture::new(&all, 1).unwrap();
    assert_eq!(
        [first.width, first.height, first.orientation, first.page_count, first.buffer_bytes()],
        [3, 2, 6, 2, 390]
    );
    assert_eq!(
        [second.width, second.height, second.orientation, second.page_count, second.buffer_bytes()],
        [1, 1, 1, 2, 128]
    );
    assert_eq!([first.has_alpha, second.has_alpha], [false, true]);
    assert_eq!(first.corrected_size(), Some((2.25, 3.0)));
    assert_eq!(second.corrected_size(), None);
    let bgra = second.premultiplied_bgra(
        telegram_tiff_pictures::Size { width: 1, height: 1 },
        false,
        &crate::Codecs::stopping_at(usize::MAX),
    );
    assert_eq!(bgra.as_deref(), Some(&[25, 50, 100, 128][..]));
    for page in [2, 4096] {
        assert!(!opens_page(&all, page), "{page}");
    }
    assert!(!opens(&all[..100]));
}

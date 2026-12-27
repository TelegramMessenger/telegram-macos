use telegram_images::heif::{Picture, Refusal};
use telegram_images::limits::{MAXIMUM_PROPERTY_NODES, valid_source};
use telegram_images::pdf_image::PdfImageHeader;
use telegram_images::picture_header::FileHeader;

fn atom(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    let mut out = u32::try_from(body.len() + 8).unwrap().to_be_bytes().to_vec();
    out.extend_from_slice(kind);
    out.extend_from_slice(body);
    out
}

fn file(children: usize) -> Vec<u8> {
    let mut out = atom(b"ftyp", b"heic\0\0\0\0");
    let mut meta = vec![0; 4];
    for _ in 0..children {
        meta.extend(atom(b"free", b""));
    }
    out.extend(atom(b"meta", &meta));
    out
}

#[test]
fn boxes_of_meta_are_counted() {
    assert_eq!(Picture::parse(&file(MAXIMUM_PROPERTY_NODES)).unwrap_err(), Refusal::Codec);
    assert_eq!(Picture::parse(&file(MAXIMUM_PROPERTY_NODES + 1)).unwrap_err(), Refusal::Container);
}

#[test]
fn pictures_over_the_source_limit_are_refused() {
    assert!(valid_source(10_000, 10_000));
    assert!(!valid_source(10_000, 10_001));
    assert!(!valid_source(65_537, 1));
}

#[test]
fn every_cut_of_a_container_is_refused_on_a_small_stack() {
    std::thread::Builder::new()
        .stack_size(512 * 1024)
        .spawn(|| {
            let whole = file(64);
            for end in 0..=whole.len() {
                assert!(Picture::parse(&whole[..end]).is_err());
                assert!(FileHeader::parse(&whole[..end]).is_none());
                assert!(PdfImageHeader::parse(&whole[..end]).is_none());
            }
        })
        .unwrap()
        .join()
        .unwrap();
}

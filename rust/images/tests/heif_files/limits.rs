use crate::writer::{Item, atom, full, number, photo, single, size, tiles};
use crate::{PHOTO, Shown, shown};

#[test]
fn the_tiles_of_a_grid_must_cover_its_picture() {
    let photo = tiles(8, 6, 4032, 3024, 512);
    assert_eq!(shown(&photo.written()), Some(Shown { width: 4032, height: 3024, ..PHOTO }));
    assert_eq!(shown(&tiles(7, 6, 4032, 3024, 512).written()), None);
    assert_eq!(shown(&tiles(9, 6, 4032, 3024, 512).written()), None);
    assert_eq!(shown(&tiles(8, 5, 4032, 3024, 512).written()), None);
    let mut fewer = photo.clone();
    fewer.references[0].2.pop();
    assert_eq!(shown(&fewer.written()), None);
    let mut other = photo.clone();
    other.properties.push((*b"av1C", vec![0x81, 0, 0x0c, 0]));
    other.items[3] = Item { kind: *b"av01", properties: vec![1, 4], ..Item::default() };
    assert_eq!(shown(&other.written()), None);
    let mut uneven = photo;
    uneven.properties.push(size(256, 512));
    uneven.items[3].properties = vec![4, 2];
    assert_eq!(shown(&uneven.written()), None);
    assert_eq!(shown(&tiles(32, 33, 1024, 1056, 32).written()), None);
}

#[test]
fn the_picture_and_its_tiles_stay_under_the_limits() {
    let square = |side| Some(Shown { width: side, height: side, ..PHOTO });
    assert_eq!(shown(&tiles(32, 32, 1024, 1024, 32).written()), square(1024));
    assert_eq!(shown(&tiles(20, 20, 10000, 10000, 500).written()), square(10000));
    assert_eq!(shown(&tiles(20, 20, 10001, 10000, 512).written()), None);
    assert_eq!(shown(&tiles(2, 2, 8001, 8001, 8000).written()), None);
    assert_eq!(shown(&single(65537, 1, &[]).written()), None);
    assert_eq!(shown(&single(10001, 10000, &[]).written()), None);
}

#[test]
fn tiles_may_not_share_more_bytes_than_the_file_has() {
    let mut writer = tiles(8, 6, 4032, 3024, 512);
    writer.items[0].data = vec![7; 4096];
    let whole = writer.written();
    assert!(shown(&whole).is_some());
    let start = whole.len() - 4096 - 47 * 6;
    for item in &mut writer.items[1..48] {
        item.offset = Some(start);
        item.data = vec![7; 4096];
    }
    assert_eq!(shown(&writer.written()[..whole.len()]), None);
}

#[test]
fn the_lists_of_the_container_do_not_grow_with_repeated_boxes() {
    let repeats = [
        full(b"pitm", 0, 0, &number(1, 2)),
        full(b"iinf", 0, 0, &[0, 0]),
        full(b"iloc", 1, 0, &[0x44, 0, 0, 0]),
        atom(b"iprp", &[]),
        full(b"iref", 0, 0, &[]),
    ];
    for repeated in repeats {
        let mut writer = photo(&[]);
        writer.more_boxes = repeated;
        assert_eq!(shown(&writer.written()), None);
    }
    let associations = |count: usize| {
        let mut body = number(count, 4);
        for id in 100..100 + count {
            body.extend(number(id, 4));
            body.push(0);
        }
        let mut writer = photo(&[]);
        writer.more_associations = full(b"ipma", 1, 0, &body);
        shown(&writer.written())
    };
    assert!(associations(4095).is_some());
    assert_eq!(associations(4096), None);
}

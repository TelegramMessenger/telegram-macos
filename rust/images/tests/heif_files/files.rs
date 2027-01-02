use crate::writer::{Item, Property, Writer, aperture, auxiliary, photo, size};
use crate::{PHOTO, Shown, mirror, shown, turn};

type Brands<'a> = (&'a [u8; 4], &'a [[u8; 4]], Option<&'a str>);

#[test]
fn rotation_and_mirroring_give_the_orientation_that_image_io_gives() {
    let cases: [(&[Property], usize); 19] = [
        (&[], 1),
        (&[turn(0)], 1),
        (&[turn(1)], 8),
        (&[turn(2)], 3),
        (&[turn(3)], 6),
        (&[mirror(0)], 4),
        (&[mirror(1)], 2),
        (&[turn(0), mirror(0)], 4),
        (&[turn(1), mirror(0)], 5),
        (&[turn(2), mirror(0)], 2),
        (&[turn(3), mirror(0)], 7),
        (&[turn(0), mirror(1)], 2),
        (&[turn(1), mirror(1)], 7),
        (&[turn(2), mirror(1)], 4),
        (&[turn(3), mirror(1)], 5),
        (&[mirror(0), turn(1)], 7),
        (&[mirror(1), turn(1)], 5),
        (&[mirror(0), turn(3)], 5),
        (&[mirror(1), turn(3)], 7),
    ];
    for (transforms, orientation) in cases {
        assert_eq!(shown(&photo(transforms).written()), Some(Shown { orientation, ..PHOTO }), "{transforms:?}");
    }
}

#[test]
fn a_clean_aperture_cuts_the_size_in_the_order_of_the_file() {
    let read = |transforms: &[Property]| shown(&photo(transforms).written());
    let cut = Shown { width: 80, height: 60, ..PHOTO };
    assert_eq!(read(&[aperture(80, 60, 0, 0)]), Some(cut));
    assert_eq!(read(&[aperture(80, 60, -8, -2)]), Some(cut));
    assert_eq!(read(&[aperture(80, 60, 0, 0), turn(1), mirror(0)]), Some(Shown { orientation: 5, ..cut }));
    assert_eq!(read(&[turn(1), aperture(60, 80, 0, 0)]), Some(Shown { orientation: 8, ..cut }));
    assert_eq!(read(&[turn(1), aperture(80, 60, 0, 0)]), None);
    assert_eq!(read(&[aperture(200, 60, 0, 0)]), None);
    assert_eq!(read(&[aperture(80, 60, 9, 0)]), None);
    assert_eq!(read(&[aperture(80, 60, -9, 0)]), None);
}

#[test]
fn the_brands_name_the_type_as_image_io_does() {
    let (heic, heif, avif) = (Some("public.heic"), Some("public.heif"), Some("public.avif"));
    let cases: [Brands; 15] = [
        (b"heic", &[*b"mif1", *b"heic"], heic),
        (b"heix", &[*b"mif1"], heic),
        (b"mif1", &[*b"mif1", *b"heic"], heic),
        (b"mif1", &[*b"mif1", *b"miaf"], heif),
        (b"mif1", &[*b"mif1", *b"avif"], heif),
        (b"mif1", &[*b"hevc"], heif),
        (b"heim", &[*b"mif1"], heif),
        (b"heis", &[*b"mif1"], heif),
        (b"miaf", &[*b"mif1", *b"heic"], heic),
        (b"avif", &[*b"mif1", *b"miaf"], avif),
        (b"avif", &[*b"mif1", *b"heic"], heic),
        (b"heic", &[*b"mif1", *b"avif"], heic),
        (b"isom", &[*b"isom", *b"iso2"], None),
        (b"msf1", &[*b"mif1", *b"heic"], None),
        (b"avis", &[*b"mif1", *b"avif"], None),
    ];
    for (major, compatible, kind) in cases {
        let writer = Writer { major: *major, compatible: compatible.to_vec(), ..photo(&[]) };
        assert_eq!(shown(&writer.written()).map(|shown| shown.kind), kind, "{major:?} {compatible:?}");
    }
}

#[test]
fn only_an_alpha_picture_of_the_same_size_counts_as_alpha() {
    let mut writer = photo(&[]);
    writer.properties.push(auxiliary("urn:mpeg:hevc:2015:auxid:1"));
    writer.items.push(Item { properties: vec![1, 2, 3], ..Item::default() });
    writer.references = vec![(*b"auxl", 2, vec![1])];
    assert_eq!(shown(&writer.written()), Some(Shown { has_alpha: true, ..PHOTO }));
    let mut depth = writer.clone();
    depth.properties[2] = auxiliary("urn:mpeg:hevc:2015:auxid:2");
    assert_eq!(shown(&depth.written()), Some(PHOTO));
    let mut smaller = writer;
    smaller.properties.push(size(48, 32));
    smaller.items[1].properties = vec![4, 2, 3];
    assert_eq!(shown(&smaller.written()), None);
}

#[test]
fn what_cannot_be_shown_as_it_is_is_refused() {
    fn with(change: impl Fn(&mut Writer)) -> Option<Shown> {
        let mut writer = photo(&[]);
        change(&mut writer);
        shown(&writer.written())
    }
    fn with_item(change: impl Fn(&mut Item)) -> Option<Shown> {
        with(|writer| change(&mut writer.items[0]))
    }
    assert_eq!(with(|_| {}), Some(PHOTO));
    let essential = with(|writer| {
        writer.properties.push((*b"lsel", vec![0, 0]));
        writer.items[0].properties.push(3);
        writer.items[0].essential = [3].into();
    });
    assert_eq!(essential, None);
    let unknown = with(|writer| {
        writer.properties.push((*b"zzzz", vec![0, 0]));
        writer.items[0].properties.push(3);
    });
    assert_eq!(unknown, Some(PHOTO));
    assert_eq!(with_item(|item| item.properties.push(9)), None);
    assert_eq!(with_item(|item| item.kind = *b"jpeg"), None);
    assert_eq!(with_item(|item| item.protection = 1), None);
    assert_eq!(with_item(|item| item.external = 1), None);
    assert_eq!(with_item(|item| item.method = Some(2)), None);
    assert_eq!(with_item(|item| item.offset = Some(1 << 30)), None);
    assert_eq!(with_item(|item| item.data.clear()), None);
    assert_eq!(with(|writer| writer.primary = 2), None);
    assert_eq!(with(|writer| writer.properties[0] = size(0, 64)), None);
    assert_eq!(with(|writer| writer.properties[0] = size(65536, 65536)), None);
    assert_eq!(with_item(|item| item.properties = vec![1]), None);
    assert_eq!(with_item(|item| item.properties = vec![2]), None);
}

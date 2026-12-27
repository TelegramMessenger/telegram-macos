use telegram_pdf::{
    File, Object,
    budget::{Budget, MOST_HELD},
    color::ColorSpace,
    function::{Function, bits},
};

fn document(extra: &str) -> Vec<u8> {
    format!("%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Page/Resources<<{extra}>>>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF").into_bytes()
}

#[test]
fn truncated_fields_keep_their_high_bits() {
    let data = [0x12, 0x34, 0x56, 0x78, 0x9a];
    assert_eq!(bits(&data, 4, 32), 0x23456789);
    assert_eq!(bits(&data, 28, 16), 0x89a0);
    assert_eq!(bits(&data, 39, 32), 0);
    assert_eq!(bits(&data, usize::MAX, 32), 0);
    for start in 0..48 {
        for count in 1..=32 {
            let expected = (start..start + count).fold(0u32, |n, pos| {
                (n << 1) | ((u32::from(data.get(pos / 8).copied().unwrap_or(0)) >> (7 - pos % 8)) & 1)
            });
            assert_eq!(bits(&data, start, count), expected);
        }
    }
}

#[test]
fn identity_keeps_all_components_until_work_is_exhausted() {
    let data = document("/F/Identity");
    let mut file = File::open(&data).expect("document");
    let resources = file.pages[0].resources.clone();
    let function = Function::read(resources.get("F"), &mut file).expect("identity");
    let mut out = [0.; 32];
    let mut budget = Budget::new(48, &|| false);
    assert_eq!(function.evaluate(&[0.5, 1.5], &mut out, &mut budget), [0.5, 1.5]);
    assert_eq!(function.evaluate(&[0.5, 1.5], &mut out, &mut budget), [0.0]);
}

#[test]
fn function_memory_is_released_on_drop_and_on_refusal() {
    let data = document("/F/Identity/Invalid[/Identity null]");
    let mut file = File::open(&data).expect("document");
    let resources = file.pages[0].resources.clone();
    let reservation = file.budget.hold(MOST_HELD - 512).expect("reserve memory");
    assert!(Function::read(resources.get("Invalid"), &mut file).is_none());
    let function = Function::read(resources.get("F"), &mut file).expect("identity");
    assert!(Function::read(resources.get("F"), &mut file).is_none());
    drop(function);
    drop(reservation);
    assert!(file.budget.hold(MOST_HELD).is_some());
}

#[test]
fn indexed_storage_is_bounded_and_short_palettes_return_black() {
    let data = document("/CS[/Indexed/DeviceRGB 1<FF0000>]");
    let mut file = File::open(&data).expect("document");
    let resources = file.pages[0].resources.clone();
    let color = ColorSpace::read(resources.get("CS"), &resources, &mut file).expect("palette");
    assert_eq!(color.ranges(4), [0.0, 15.0]);
    assert_eq!(color.color(&[f64::NAN], &mut file.budget), [1., 0., 0., 1.]);
    assert_eq!(color.color(&[f64::INFINITY], &mut file.budget), [0., 0., 0., 1.]);
}

#[test]
fn a_none_plate_is_transparent_and_does_not_run_its_function() {
    let data = document("/CS[/Separation/None/DeviceGray/Identity]");
    let mut file = File::open(&data).expect("document");
    let resources = file.pages[0].resources.clone();
    let color = ColorSpace::read(resources.get("CS"), &resources, &mut file).expect("separation");
    let left = file.budget.left();
    assert_eq!(color.color(&[0.25], &mut file.budget), [0.0; 4]);
    assert_eq!(file.budget.left(), left);
    assert!(Function::read(Some(&Object::Null), &mut file).is_none());
}

#[test]
fn limits_apply_to_direct_resources_and_function_arrays() {
    let many = "/Identity ".repeat(33);
    let inks = "/C ".repeat(33);
    let declaration = format!(
        "/List[{many}]/CS[/DeviceN[{inks}]/G/Identity]/F<</FunctionType 2/Domain[0 1]/C0[{}]/C1[{}]>>",
        "0 ".repeat(33),
        "1 ".repeat(33)
    );
    let data = document(&declaration);
    let mut file = File::open(&data).expect("document");
    let resources = file.pages[0].resources.clone();
    assert!(Function::read(resources.get("F"), &mut file).is_none());
    assert!(Function::read(resources.get("List"), &mut file).is_none());
    assert!(ColorSpace::read(resources.get("CS"), &resources, &mut file).is_none());
}

#[test]
fn stitching_selects_the_right_segment_at_a_bound() {
    let data =
        document("/F<</FunctionType 3/Domain[0 1]/Functions[/Identity/Identity]/Bounds[.5]/Encode[0 1 .25 .5]>>");
    let mut file = File::open(&data).expect("document");
    let resources = file.pages[0].resources.clone();
    let function = Function::read(resources.get("F"), &mut file).expect("stitching");
    let mut output = [0.0; 32];
    assert_eq!(function.evaluate(&[0.25], &mut output, &mut file.budget), [0.5]);
    assert_eq!(function.evaluate(&[0.5], &mut output, &mut file.budget), [0.25]);
    assert_eq!(function.evaluate(&[2.0], &mut output, &mut file.budget), [0.5]);
}

#[test]
fn mixed_inks_keep_every_bit() {
    let mut digest = 0xcbf2_9ce4_8422_2325_u64;
    let mut add = |inks: [u8; 4]| {
        for level in ColorSpace::mixed(inks.map(|ink| f64::from(ink) / 255.)) {
            digest = (digest ^ u64::from(level.to_bits())).wrapping_mul(0x100_0000_01b3)
        }
    };
    for ink in 0..4 {
        for others in 0..16 {
            for level in 0..=255 {
                add(std::array::from_fn(|i| if i == ink { level } else { (others >> i & 1) * 255 }))
            }
        }
    }
    for i in 0..100_000_u32 {
        add(i.wrapping_mul(0x9e37_79b1).to_le_bytes())
    }
    assert_eq!(digest, 0x83b1_a22d_e49a_522e);
}

use path_raster::{
    Blend, Cap, CharacterMap, Contours, Coverage, Ink, Join, Lines, Outlines, Part, Point, Rule, STANDARD_NAMES,
    Stroke, area, cff, uint,
};

fn polygon(points: &[Point]) -> Contours {
    let mut contours = Contours::new();
    contours.push(points.iter().copied());
    contours
}

fn covers(contours: &Contours, width: usize, height: usize, rule: Rule) -> Vec<f32> {
    let mut covers = vec![0.0; width * height];
    let mut coverage = Coverage::<16>::new(width, height);
    coverage.take(contours, rule);
    let mut rows = coverage.rows();
    while let Some(row) = rows.next_row() {
        let line = &mut covers[row.row * width..][..width];
        for part in row.parts() {
            match part {
                Part::Even { start, end, cover } => line[start..end].fill(cover),
                Part::Cells { start, covers } => line[start..start + covers.len()].copy_from_slice(covers),
            }
        }
    }
    covers
}

fn words(values: &[i32]) -> Vec<u8> {
    values.iter().flat_map(|value| (*value as u16).to_be_bytes()).collect()
}

fn square() -> Vec<u8> {
    let mut file = words(&[1, 0, 0, 0, 0, 3, 0]);
    file.extend([1; 4]);
    file.extend(words(&[0, 0, 900, 0, 0, 900, 0, -900]));
    file
}

fn composite(parts: &[i32]) -> Vec<u8> {
    let mut file = words(&[-1, 0, 0, 0, 0]);
    for (index, part) in parts.iter().enumerate() {
        file.extend(words(&[if index + 1 < parts.len() { 0x23 } else { 3 }, *part, 0, 0]));
    }
    file
}

fn outline(glyphs: &[Vec<u8>], glyph: usize) -> (bool, Contours, i64) {
    let (file, mut locations, mut contours) = (glyphs.concat(), vec![0; 4], Contours::new());
    let mut end = 0;
    for glyph in glyphs {
        end += glyph.len() as u32;
        locations.extend(end.to_be_bytes());
    }
    let outlines = Outlines {
        locations: &locations,
        has_long_locations: true,
        glyphs: glyphs.len(),
        units_per_em: 1000.0,
        size: Some(file.len()),
    };
    let mut room = Outlines::MOST_STEPS;
    let is_whole = outlines.outline(glyph, &mut room, &mut contours, |start, size| file.get(start..start + size));
    (is_whole, contours, room)
}

#[test]
fn a_rectangle_covers_its_part_of_every_pixel() {
    let contours = polygon(&[[1.0, 1.0], [3.5, 1.0], [3.5, 2.5], [1.0, 2.5]]);
    let expected = [[0.0; 5], [0.0, 1.0, 1.0, 0.5, 0.0], [0.0, 0.5, 0.5, 0.25, 0.0], [0.0; 5]];
    assert_eq!(covers(&contours, 5, 4, Rule::NonZero), expected.as_flattened());
}

#[test]
fn the_rule_decides_about_a_shape_inside_a_shape() {
    let mut contours = polygon(&[[0.0, 0.0], [3.0, 0.0], [3.0, 1.0], [0.0, 1.0]]);
    contours.push([[1.0, 0.0], [2.0, 0.0], [2.0, 1.0], [1.0, 1.0]]);
    assert_eq!(covers(&contours, 3, 1, Rule::NonZero), [1.0, 1.0, 1.0]);
    assert_eq!(covers(&contours, 3, 1, Rule::EvenOdd), [1.0, 0.0, 1.0]);
}

#[test]
fn a_long_run_is_one_part() {
    let mut coverage = Coverage::<16>::new(100, 1);
    coverage.take(&polygon(&[[0.5, 0.0], [99.5, 0.0], [99.5, 1.0], [0.5, 1.0]]), Rule::NonZero);
    let mut rows = coverage.rows();
    let row = rows.next_row().expect("one row");
    let parts: Vec<Part> = row.parts().collect();
    let half = Part::Cells { start: 0, covers: &[0.5] };
    assert_eq!(parts, [half, Part::Even { start: 1, end: 99, cover: 1.0 }, Part::Cells { start: 99, covers: &[0.5] }]);
    assert!(rows.next_row().is_none());
}

#[test]
fn shapes_outside_empty_pictures_and_strange_numbers_are_no_trouble() {
    let far = [[-1e300, -1e300], [1e300, -1e300], [1e300, 1e300], [-1e300, 1e300]];
    assert_eq!(covers(&polygon(&far), 3, 2, Rule::NonZero), [1.0; 6]);
    for (width, height) in [(0, 0), (0, 4), (4, 0)] {
        assert!(covers(&polygon(&far), width, height, Rule::NonZero).is_empty());
    }
    for strange in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        let mut contours = polygon(&[[0.0, 0.0], [strange, 0.0], [2.0, 2.0]]);
        assert_eq!(covers(&contours, 2, 1, Rule::NonZero), [0.0; 2]);
        contours.push([[0.0, 0.0], [2.0, 0.0], [2.0, 1.0], [0.0, 1.0]]);
        contours.push([]);
        assert_eq!(covers(&contours, 2, 1, Rule::NonZero), [1.0; 2]);
    }
}

#[test]
fn contours_are_built_only_from_ordered_parts() {
    let points = vec![[0.0; 2]; 4];
    assert!(Contours::from_parts(points.clone(), vec![0, 2, 2, 4]).is_some());
    for starts in [vec![], vec![1], vec![0, 3, 2], vec![0, 5]] {
        assert!(Contours::from_parts(points.clone(), starts).is_none());
    }
}

#[test]
fn a_stroke_stops_when_its_room_is_used() {
    let mut lines = Lines::new();
    lines.start([0.0, 0.0]);
    for step in 1..1000 {
        lines.line([f64::from(step), f64::from(step % 2)], false);
    }
    let stroke = Stroke::new(1.0, 10.0, Cap::Butt, Join::Bevel, 0.1);
    let used = |room: usize| {
        let mut pieces = Contours::new();
        let used = lines.iter().map(|line| stroke.outline(line, room, &mut pieces)).sum::<usize>();
        assert_eq!(used, pieces.points().len());
        assert!(pieces.iter().all(|piece| area(piece) >= 0.0));
        used
    };
    assert_eq!([used(0), used(70), used(1 << 20)], [4, 74, 999 * 4 + 998 * 3]);
}

#[test]
fn parts_that_never_end_have_no_outline() {
    let endless = |start: i32| (0..5).map(move |index| composite(&[index + start; 200]));
    let mut glyphs = vec![Vec::new(), square(), composite(&[2])];
    glyphs.extend(endless(4));
    glyphs.extend([square(), composite(&[99])]);
    for glyph in [2, 3, 4, 9, usize::MAX] {
        assert!(!outline(&glyphs, glyph).0);
    }
    assert_eq!([7, 8].map(|glyph| outline(&glyphs, glyph).1.len()), [200, 1]);
    assert!(outline(&glyphs, 3).2 <= 0);
}

#[test]
fn a_missing_part_is_reported_and_the_others_are_drawn() {
    let glyphs = [square(), composite(&[9, 0])];
    let (whole, damaged) = (outline(&glyphs, 0), outline(&glyphs, 1));
    assert_eq!((whole.0, damaged.0), (true, false));
    assert_eq!(whole.1, damaged.1);
    assert_eq!(whole.1.points()[3], [0.0, 0.9]);
}

#[test]
fn numbers_from_strangers_never_lead_outside_the_file() {
    for at in [0, 3, 4, usize::MAX - 1] {
        assert_eq!(uint(&[1, 2, 3], at, 4), None);
        assert_eq!(cff::charset(&[0; 3], at, 0), [0]);
        assert!(cff::index(&[0, 1], at, |_| true, Some).is_none());
        let mut place = at;
        assert_eq!(cff::integer(&[1, 2, 3], 29, &mut place, None), None);
        assert_eq!(cff::dictionary(&[30; 3], at..usize::MAX, false, 8, |_, _| None::<i32>), None);
    }
    let outlines =
        Outlines { locations: &[], has_long_locations: true, glyphs: usize::MAX, units_per_em: 0.0, size: None };
    let read = |_: usize, _: usize| None::<Vec<u8>>;
    assert!(!outlines.outline(usize::MAX - 1, &mut 1, &mut Contours::new(), read));
    assert_eq!(CharacterMap::new(&[]).glyph(usize::MAX), None);
}

#[test]
fn an_index_is_read_only_when_its_count_is_allowed() {
    let file = [0, 2, 1, 1, 2, 4, 7, 8, 9];
    let read = |most: usize| cff::index(&file, 0, |count| count <= most, |item| file.get(item).map(<[u8]>::to_vec));
    assert_eq!(read(2), Some((vec![vec![7], vec![8, 9]], 9)));
    assert_eq!(read(1), None);
}

#[test]
fn names_have_their_places() {
    assert_eq!(STANDARD_NAMES.len(), 391);
    assert_eq!([0, 1, 34, 228, 390].map(|id| STANDARD_NAMES[id]), [".notdef", "space", "A", "zcaron", "Semibold"]);
    assert!(Blend::ALL.into_iter().all(|blend| Blend::named(blend.name()) == Some(blend)));
    assert_eq!(Blend::named("Compatible"), None);
}

#[test]
fn ink_leaves_the_rest_of_the_row_alone() {
    let mut coverage = Coverage::<16>::new(12, 1);
    coverage.take(&polygon(&[[1.0, 0.0], [11.5, 0.0], [11.5, 1.0], [1.0, 1.0]]), Rule::NonZero);
    let mut pixels = [100; 48];
    let mut rows = coverage.rows();
    while let Some(row) = rows.next_row() {
        Ink::new([0.0, 0.5, 1.0, 1.0]).paint(&row, &mut pixels);
    }
    assert_eq!(pixels[..4], [100; 4]);
    assert!(pixels[4..44].as_chunks().0.iter().all(|pixel| *pixel == [0, 128, 255, 255]));
    assert_eq!(pixels[44..], [50, 114, 178, 178]);
}

#[test]
fn a_short_pixel_buffer_is_left_untouched() {
    let mut coverage = Coverage::<16>::new(3, 1);
    coverage.take(&polygon(&[[0., 0.], [3., 0.], [3., 1.], [0., 1.]]), Rule::NonZero);
    let mut rows = coverage.rows();
    let row = rows.next_row().expect("covered row");
    let red = Ink::new([1., 0., 0., 1.]);
    let mut pixels = [1; 12];
    red.paint(&row, &mut pixels[..11]);
    assert_eq!(pixels, [1; 12]);
    red.paint(&row, &mut pixels);
    assert_eq!(pixels, [255, 0, 0, 255].repeat(3).as_slice());
}

#[test]
fn an_exhausted_budget_cannot_wrap_while_reading_an_outline() {
    let outlines =
        Outlines { locations: &[0, 0, 0, 1], has_long_locations: false, glyphs: 1, units_per_em: 1000.0, size: None };
    for header in [[0, 1], [255, 255]] {
        let mut room = i64::MIN;
        let mut out = Contours::new();
        assert!(!outlines.outline(0, &mut room, &mut out, |_, _| Some(header)));
        assert!(out.is_empty());
        assert_eq!(room, i64::MIN);
    }
}

#[test]
fn missing_cff_bytes_must_give_a_representable_integer() {
    for (first, fallback, result) in [
        (247, i32::MAX, None),
        (251, i32::MAX, None),
        (251, i32::MIN, Some(2147483540)),
        (250, i32::MAX - 876, Some(i32::MAX)),
        (254, i32::MAX - 875, Some(i32::MIN)),
    ] {
        let mut at = 0;
        assert_eq!(cff::integer(&[], first, &mut at, Some(fallback)), result);
        assert_eq!(at, 1);
    }
}

#[test]
fn an_oversized_width_does_not_allocate_columns() {
    let rect = polygon(&[[0., 0.], [3., 0.], [3., 1.], [0., 1.]]);
    for width in [(1 << 25) + 1, usize::MAX] {
        let mut coverage = Coverage::<16>::new(width, 1);
        assert_eq!(coverage.take(&rect, Rule::NonZero), 0);
        assert!(coverage.rows().next_row().is_none());
    }
}

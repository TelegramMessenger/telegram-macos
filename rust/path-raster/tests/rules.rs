use path_raster::{
    Blend, Cap, CharacterMap, Contours, Coverage, Ink, Join, Line, Lines, Outlines, Part, Point, Rule, STANDARD_NAMES,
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

#[test]
fn repeated_rows_stop_at_turns_and_partial_edges() {
    let mut shape = polygon(&[[0.0, 0.5], [2.0, 0.5], [2.0, 3.0], [1.0, 3.0], [1.0, 7.5], [0.0, 7.5]]);
    shape.push([[0.0, 4.5], [1.0, 4.5], [1.0, 6.0], [0.0, 6.0]]);
    let rows = [[0.5, 0.5], [1.0, 1.0], [1.0, 1.0], [1.0, 0.0], [0.5, 0.0], [0.0, 0.0], [1.0, 0.0], [0.5, 0.0]];
    assert_eq!(covers(&shape, 2, 8, Rule::EvenOdd), rows.as_flattened());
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
fn a_tall_shape_is_read_without_a_list_of_all_its_lines() {
    let height = 1usize << 25;
    let mut coverage = Coverage::<64>::new(2, usize::MAX);
    let bottom = height as f64;
    let shape = polygon(&[[0.0, 0.0], [1.0, 0.0], [1.0, bottom], [0.0, bottom]]);
    assert_eq!(coverage.take(&shape, Rule::NonZero), 2 * (height + 1));
    let mut rows = coverage.rows();
    for index in 0..5000 {
        let row = rows.next_row().expect("a row");
        assert_eq!((row.row, row.columns()), (index, 0..2));
    }
}

#[test]
fn a_shape_has_the_same_covers_everywhere_in_a_tall_picture() {
    let (width, height, size) = (12, 20_000, 40);
    let shape = |top: f64| {
        let corner = |index: u32| [f64::from(index * 7 % 23) * 0.5, top + f64::from(index * 5 % 39) + 0.25];
        (0..30).map(corner).collect::<Vec<_>>()
    };
    let covers = |tops: &[usize]| {
        let mut contours = Contours::new();
        tops.iter().for_each(|top| contours.push(shape(*top as f64)));
        covers(&contours, width, height, Rule::EvenOdd)
    };
    let expected = &covers(&[0])[..size * width];
    let tops = [3, 4076, 8000, 8190, 19_960];
    let all = covers(&tops);
    for top in tops {
        assert!(all[top * width..][..size * width] == *expected, "{top}");
    }
}

#[test]
fn a_line_with_too_few_marks_has_corners() {
    let points = [[0.0, 0.0], [10.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]];
    let outline = |points: &[Point], marks: &[bool]| {
        let mut pieces = Contours::new();
        let line = Line { points, inside_curve: marks, is_closed: true };
        Stroke::new(1.0, 10.0, Cap::Butt, Join::Miter, 0.1).outline(line, 1 << 20, &mut pieces);
        pieces
    };
    for points in [&points[..], &points[2..]] {
        for marks in 0..points.len() {
            assert_eq!(outline(points, &[false; 5][..marks]), outline(points, &[false; 5][..points.len()]));
        }
    }
}

#[test]
fn a_charset_has_no_more_letters_than_a_font() {
    let file = [&[2][..], &[0, 1, 255, 254].repeat(100)].concat();
    assert_eq!(cff::charset(&file, 0, 70_000).len(), 1 << 16);
    assert_eq!(cff::charset(&file, 0, usize::MAX).len(), 1 << 16);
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

#[test]
fn a_missing_part_with_short_locations_and_offset_is_reported() {
    let sq = square();
    let mut parts = words(&[-1, 0, 0, 0, 0]);
    parts.extend(words(&[0x23, 9, 0, 0]));
    parts.extend(words(&[3, 0, 100, 0]));
    let file = [sq.as_slice(), parts.as_slice()].concat();
    for places in [vec![0u32, sq.len() as u32, file.len() as u32], vec![0u32, sq.len() as u32]] {
        let locations: Vec<u8> = places.into_iter().flat_map(u32::to_be_bytes).collect();
        let outlines = Outlines {
            locations: &locations,
            has_long_locations: true,
            glyphs: 2,
            units_per_em: 1000.0,
            size: Some(file.len()),
        };
        let mut room = Outlines::MOST_STEPS;
        let (mut whole, mut damaged) = (Contours::new(), Contours::new());
        let whole_ok = outlines.outline(0, &mut room, &mut whole, |start, size| file.get(start..start + size));
        let damaged_ok = outlines.outline(1, &mut room, &mut damaged, |start, size| file.get(start..start + size));
        assert_eq!((whole_ok, damaged_ok), (true, false));
        let shifted: Vec<Point> = whole.points().iter().map(|&[x, y]| [x + 0.1, y]).collect();
        assert_eq!(damaged.points(), shifted.as_slice());
    }
}

#[test]
fn a_charset_range_that_is_too_long_shows_one_glyph_too_many() {
    assert_eq!(cff::charset(&[1, 0, 10, 2], 0, 3), vec![0, 10, 11, 12]);
    assert_eq!(cff::charset(&[1, 0, 10, 2], 0, 4), vec![0, 10, 11, 12]);
    assert_eq!(cff::charset(&[2, 0, 10, 0, 2], 0, 3), vec![0, 10, 11, 12]);
    assert_eq!(cff::charset(&[2, 0, 10, 0, 2], 0, 5), vec![0, 10, 11, 12]);
    assert_eq!(cff::charset(&[0, 0, 10, 0, 11], 0, 3), vec![0, 10, 11]);
}

#[test]
fn color_dodge_clamps_negative_base_regardless_of_order() {
    for bgr in [false, true] {
        assert_eq!(Blend::Dodge.mix([-0.5, 0.0, 0.25, 1.0], [1.0, 0.5, 0.5, 1.0], bgr), [0.0, 0.0, 0.5, 1.0]);
        assert_eq!(Blend::Dodge.mix([-0.5, 0.0, 0.25, 1.0], [0.5, 1.0, 0.5, 1.0], bgr), [0.0, 0.0, 0.5, 1.0]);
    }
}

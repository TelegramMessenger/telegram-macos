use open_type::{Face, Outlines};
use path_raster::{Contours, Outlines as RasterOutlines};

fn words(values: &[i32]) -> Vec<u8> {
    values.iter().flat_map(|&v| (v as u16).to_be_bytes()).collect()
}

fn longs(values: &[i32]) -> Vec<u8> {
    values.iter().flat_map(|&v| (v as u32).to_be_bytes()).collect()
}

fn simple(contours: &[&[(i32, i32, bool)]]) -> Vec<u8> {
    let mut ends = Vec::with_capacity(contours.len());
    let mut total = 0i32;
    for contour in contours {
        total += contour.len() as i32;
        ends.push(total - 1);
    }
    let points: Vec<(i32, i32, bool)> = contours.iter().flat_map(|c| c.iter().copied()).collect();
    let steps = |vals: Vec<i32>| -> Vec<i32> {
        let mut prev = 0;
        vals.into_iter()
            .map(|v| {
                let d = v - prev;
                prev = v;
                d
            })
            .collect()
    };
    let mut head = vec![contours.len() as i32, 0, 0, 0, 0];
    head.extend_from_slice(&ends);
    head.push(0);
    let mut out = words(&head);
    out.extend(points.iter().map(|p| u8::from(p.2)));
    let mut coords = steps(points.iter().map(|p| p.0).collect());
    coords.extend(steps(points.iter().map(|p| p.1).collect()));
    out.extend_from_slice(&words(&coords));
    out
}

fn composite(parts: &[(i32, i32, Vec<i32>)]) -> Vec<u8> {
    let mut out = words(&[-1, 0, 0, 0, 0]);
    for (index, (glyph, flags, values)) in parts.iter().enumerate() {
        let mut v = vec![flags | 3 | if index + 1 < parts.len() { 0x20 } else { 0 }, *glyph];
        v.extend_from_slice(values);
        out.extend_from_slice(&words(&v));
    }
    out
}

fn make_font(glyphs: &[Vec<u8>], is_long: bool) -> Vec<u8> {
    let padded: Vec<Vec<u8>> = glyphs
        .iter()
        .map(|g| {
            let mut copy = g.clone();
            if copy.len() % 2 != 0 {
                copy.push(0);
            }
            copy
        })
        .collect();
    let mut places = vec![0i32];
    for g in &padded {
        places.push(*places.last().unwrap() + g.len() as i32);
    }
    let short_cmap = words(&[4, 32, 0, 4, 0, 0, 0, 0x63, 0xFFFF, 0, 0x61, 0xFFFF, 1 - 0x61, 1, 0, 0]);
    let mut long_cmap = words(&[12, 0]);
    long_cmap.extend_from_slice(&longs(&[28, 0, 1, 0x1F600, 0x1F601, 2]));
    let mut os2 = vec![2i32];
    os2.extend(std::iter::repeat_n(0, 42));
    os2.extend_from_slice(&[500, 700]);
    let mut cmap = words(&[0, 1, 3, if is_long { 10 } else { 1 }]);
    cmap.extend_from_slice(&longs(&[12]));
    cmap.extend_from_slice(if is_long { &long_cmap } else { &short_cmap });
    let mut head = vec![0i32; 9];
    head.push(1000);
    head.extend(std::iter::repeat_n(0, 15));
    head.extend_from_slice(&[i32::from(is_long), 0]);
    let mut hhea = vec![1, 0, 800, -200];
    hhea.extend(std::iter::repeat_n(0, 13));
    hhea.push(2);
    let loca = if is_long { longs(&places) } else { words(&places.iter().map(|&p| p / 2).collect::<Vec<_>>()) };
    let tables: [(&[u8; 4], Vec<u8>); 9] = [
        (b"OS/2", words(&os2)),
        (b"cmap", cmap),
        (b"glyf", padded.concat()),
        (b"head", words(&head)),
        (b"hhea", words(&hhea)),
        (b"hmtx", words(&[600, 0, 250, 0, 0, 0])),
        (b"kern", words(&[0, 1, 0, 26, 1, 2, 0, 0, 0, 1, 2, -80, 1, 3, 40])),
        (b"loca", loca),
        (b"maxp", words(&[1, 0, padded.len() as i32])),
    ];
    let mut start = (12 + tables.len() * 16) as i32;
    let mut records = Vec::new();
    for (tag, bytes) in &tables {
        records.extend_from_slice(*tag);
        records.extend_from_slice(&longs(&[0, start, bytes.len() as i32]));
        start += bytes.len() as i32;
    }
    let mut out = words(&[1, 0, tables.len() as i32, 0, 0, 0]);
    out.extend_from_slice(&records);
    for (_, bytes) in tables {
        out.extend_from_slice(&bytes);
    }
    out
}

fn open_outlines(bytes: &[u8]) -> Option<Outlines<'_>> {
    Face::faces(bytes).first().and_then(Outlines::new)
}

fn square() -> Vec<u8> {
    simple(&[&[(0, 0, true), (0, 900, true), (900, 900, true), (900, 0, true)]])
}

#[test]
fn test_metrics_characters_and_kerning() {
    for is_long in [true, false] {
        let bytes = make_font(&[vec![], square(), square(), square()], is_long);
        let font = open_outlines(&bytes).unwrap();
        assert_eq!([font.ascent(), font.descent(), font.x_height()], [0.8, 0.2, 0.5]);
        let mapped: Vec<Option<usize>> =
            "`abcd\u{1F5FF}\u{1F600}\u{1F601}\u{1F602}\u{FFFF}".chars().map(|sc| font.glyph(sc)).collect();
        let expected = if is_long {
            vec![None, None, None, None, None, None, Some(2), Some(3), None, None]
        } else {
            vec![None, Some(1), Some(2), Some(3), None, None, None, None, None, None]
        };
        assert_eq!(mapped, expected);
        assert_eq!([0, 1, 2, 3].map(|g| font.advance(g)), [0.6, 0.25, 0.25, 0.25]);
        assert_eq!(
            [font.kerning(1, 2), font.kerning(1, 3), font.kerning(2, 1), font.kerning(3, 3)],
            [-0.08, 0.04, 0.0, 0.0]
        );
    }
}

#[test]
fn test_outlines_have_exact_points() {
    let bend = simple(&[
        &[(0, 0, true), (300, 600, false), (600, 0, true)],
        &[(0, 0, false), (0, 600, false), (600, 600, false), (600, 0, false)],
    ]);
    let parts = composite(&[
        (1, 0, vec![100, -200]),
        (1, 8, vec![0, 0, 0x2000]),
        (1, 0x40, vec![0, 0, 0x4000, -0x4000]),
        (1, 0x80, vec![900, 0, 0, 0x4000, -0x4000, 0]),
    ]);
    for is_long in [true, false] {
        let bytes = make_font(&[vec![], square(), bend.clone(), parts.clone()], is_long);
        let font = open_outlines(&bytes).unwrap();
        let rounded = |p: [f32; 2]| [(p[0] * 1000.0).round() as i32, (p[1] * 1000.0).round() as i32];
        let corners = |glyph: usize| -> Vec<Vec<[i32; 2]>> {
            font.outline(glyph).into_iter().map(|c| (0..c.len()).step_by(3).map(|i| rounded(c[i])).collect()).collect()
        };
        assert_eq!(corners(0), Vec::<Vec<[i32; 2]>>::new());
        assert_eq!(corners(1), vec![vec![[0, 0], [0, 900], [900, 900], [900, 0], [0, 0]]]);
        assert_eq!(
            corners(2),
            vec![vec![[0, 0], [600, 0], [0, 0]], vec![[300, 0], [0, 300], [300, 600], [600, 300], [300, 0]],]
        );
        assert_eq!(
            font.outline(2)[0][1..=2].iter().copied().map(rounded).collect::<Vec<_>>(),
            vec![[200, 400], [400, 400]]
        );
        assert_eq!(
            corners(3),
            vec![
                vec![[100, -200], [100, 700], [1000, 700], [1000, -200], [100, -200]],
                vec![[0, 0], [0, 450], [450, 450], [450, 0], [0, 0]],
                vec![[0, 0], [0, -900], [900, -900], [900, 0], [0, 0]],
                vec![[900, 0], [0, 0], [0, 900], [900, 900], [900, 0]],
            ]
        );
        assert_eq!(corners(4), Vec::<Vec<[i32; 2]>>::new());
    }
}

#[test]
fn test_parts_that_never_end_have_no_outline() {
    let mut glyphs = vec![vec![], square(), composite(&[(2, 0, vec![0, 0])])];
    for index in 0..5 {
        glyphs.push(composite(&vec![(index + 4, 0, vec![0, 0]); 200]));
    }
    glyphs.push(square());
    glyphs.push(composite(&[(99, 0, vec![0, 0])]));
    let bytes = make_font(&glyphs, true);
    let font = open_outlines(&bytes).unwrap();
    assert_eq!([2, 3, 4, 9, usize::MAX].map(|g| font.outline(g).len()), [0, 0, 0, 0, 0]);
    assert_eq!([7, 8].map(|g| font.outline(g).len()), [200, 1]);
}

#[test]
fn test_a_missing_part_is_reported_and_the_others_are_drawn() {
    let parts = composite(&[(9, 0, vec![0, 0]), (0, 0, vec![100, 0])]);
    let sq = square();
    let mut file = sq.clone();
    file.extend_from_slice(&parts);
    for places in [vec![0, sq.len() as i32, file.len() as i32], vec![0, sq.len() as i32]] {
        let loca = longs(&places);
        let outlines = RasterOutlines {
            locations: &loca,
            has_long_locations: true,
            glyphs: 2,
            units_per_em: 1000.0,
            size: Some(file.len()),
        };
        let mut room = RasterOutlines::MOST_STEPS;
        let mut whole_c = Contours::new();
        let mut damaged_c = Contours::new();
        let whole_ok = outlines.outline(0, &mut room, &mut whole_c, |s, n| file.get(s..s + n));
        let damaged_ok = outlines.outline(1, &mut room, &mut damaged_c, |s, n| file.get(s..s + n));
        assert_eq!([whole_ok, damaged_ok], [true, false]);
        let shifted: Vec<Vec<[f64; 2]>> =
            whole_c.iter().map(|c| c.iter().map(|p| [p[0] + 0.1, p[1]]).collect()).collect();
        let got: Vec<Vec<[f64; 2]>> = damaged_c.iter().map(|c| c.to_vec()).collect();
        assert_eq!(got, shifted);
    }
}

#[test]
fn test_damaged_fonts_are_read_within_their_bytes() {
    for is_long in [true, false] {
        let file = make_font(
            &[vec![], square(), composite(&[(1, 8, vec![0, 0, 0x2000]), (1, 0, vec![1, 1])]), square()],
            is_long,
        );
        for index in 0..file.len() {
            for value in [None, Some(0u8), Some(0x7F), Some(0xFF)] {
                let mut bytes = file[..index].to_vec();
                if let Some(v) = value {
                    bytes.push(v);
                    bytes.extend_from_slice(&file[index + 1..]);
                }
                let Some(font) = open_outlines(&bytes) else { continue };
                let mut point_count = 0usize;
                for g in 0..=3 {
                    for contour in font.outline(g) {
                        for p in contour {
                            assert!(p[0].is_finite() && p[1].is_finite());
                            point_count += 1;
                        }
                    }
                    assert!(font.advance(g).is_finite());
                    assert!(font.kerning(1, g).is_finite());
                }
                assert!(point_count < (1 << 18));
                assert!(font.glyph('a').unwrap_or(0) < (1 << 16));
            }
        }
    }
}

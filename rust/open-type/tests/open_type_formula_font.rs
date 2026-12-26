use open_type::{FormulaFont, GlyphMetrics, MAXIMUM_FORMULA_FONT_BYTES, MAXIMUM_FORMULA_STEPS, Rect};
use std::fs;
use std::path::PathBuf;
use std::time::{Duration, Instant};

fn latin_modern_bytes() -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .join("packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf");
    fs::read(path).expect("latinmodern-math.otf")
}

fn check(metrics: GlyphMetrics, advance: f64, expected_box: [f64; 4], scale: f64, name: &str) {
    assert!((metrics.advance - advance * scale).abs() <= 0.001, "{name}: adv {}", metrics.advance);
    let b = metrics.bounds;
    let edges = [b.x, b.y, b.x + b.width, b.y + b.height];
    for (edge, wanted) in edges.into_iter().zip(expected_box) {
        assert!((edge - wanted * scale).abs() <= 0.001, "{name}: {b:?}");
    }
}

fn number(value: i64, size: usize) -> Vec<u8> {
    (0..size)
        .rev()
        .map(|shift| {
            let bits = shift * 8;
            if bits >= 64 { if value < 0 { 0xff } else { 0 } } else { ((value >> bits) & 0xff) as u8 }
        })
        .collect()
}

fn cff_index(items: &[Vec<u8>]) -> Vec<u8> {
    if items.is_empty() {
        return vec![0, 0];
    }
    let mut out = number(items.len() as i64, 2);
    out.push(2);
    let mut end = 1i64;
    out.extend_from_slice(&number(end, 2));
    for item in items {
        end += item.len() as i64;
        out.extend_from_slice(&number(end, 2));
    }
    for item in items {
        out.extend_from_slice(item);
    }
    out
}

fn cff_offset(value: i64) -> Vec<u8> {
    let mut out = vec![29];
    out.extend_from_slice(&number(value, 4));
    out
}

fn formula_file(
    charstring: &[u8],
    subroutines: &[Vec<u8>],
    characters: &[(i64, i64, i64)],
    glyphs: usize,
    area: Option<[i64; 2]>,
    custom_charset: Option<&[u8]>,
) -> Vec<u8> {
    formula_file_with_strings(charstring, subroutines, characters, glyphs, area, custom_charset, &cff_index(&[]))
}

fn formula_file_with_strings(
    charstring: &[u8],
    subroutines: &[Vec<u8>],
    characters: &[(i64, i64, i64)],
    glyphs: usize,
    area: Option<[i64; 2]>,
    custom_charset: Option<&[u8]>,
    strings: &[u8],
) -> Vec<u8> {
    let programs = cff_index(&vec![charstring.to_vec(); glyphs]);
    let body = 36 + strings.len() as i64;
    let charset: Vec<u8> = match custom_charset {
        Some(c) => c.to_vec(),
        None => {
            let mut c = vec![2u8];
            if glyphs > 1 {
                c.extend_from_slice(&number(1, 2));
                c.extend_from_slice(&number((glyphs - 2) as i64, 2));
            }
            c
        }
    };
    let area = area.unwrap_or([2, body + charset.len() as i64 + programs.len() as i64]);
    let mut top = cff_offset(body);
    top.push(15);
    top.extend_from_slice(&cff_offset(body + charset.len() as i64));
    top.push(17);
    top.extend_from_slice(&cff_offset(area[0]));
    top.extend_from_slice(&cff_offset(area[1]));
    top.push(18);
    let mut outlines = vec![1, 0, 4, 4];
    outlines.extend_from_slice(&cff_index(&[]));
    outlines.extend_from_slice(&cff_index(&[top]));
    outlines.extend_from_slice(strings);
    outlines.extend_from_slice(&charset);
    outlines.extend_from_slice(&programs);
    outlines.extend_from_slice(&[141, 19]);
    outlines.extend_from_slice(&cff_index(subroutines));
    let groups: Vec<u8> =
        characters.iter().flat_map(|&(a, b, c)| [number(a, 4), number(b, 4), number(c, 4)].concat()).collect();
    let mut hmtx = number(500, 2);
    hmtx.extend_from_slice(&number(0, 2));
    let mut cmap = number(1, 4);
    cmap.extend_from_slice(&number(12, 8));
    cmap.extend_from_slice(&number(12, 2));
    cmap.extend_from_slice(&number(16 + groups.len() as i64, 10));
    cmap.extend_from_slice(&number(characters.len() as i64, 4));
    cmap.extend_from_slice(&groups);
    let tables: [(&[u8; 4], Vec<u8>); 6] = [
        (b"head", number(1000, 20)),
        (b"hhea", number(1, 36)),
        (b"hmtx", hmtx),
        (b"maxp", number(glyphs as i64, 6)),
        (b"cmap", cmap),
        (b"CFF ", outlines),
    ];
    let mut records = Vec::new();
    let mut contents = Vec::new();
    for (tag, table) in &tables {
        records.extend_from_slice(*tag);
        records.extend_from_slice(&number((12 + tables.len() * 16 + contents.len()) as i64, 8));
        records.extend_from_slice(&number(table.len() as i64, 4));
        contents.extend_from_slice(table);
    }
    let mut out = b"OTTO".to_vec();
    out.extend_from_slice(&number(tables.len() as i64, 2));
    out.extend_from_slice(&number(0, 6));
    out.extend_from_slice(&records);
    out.extend_from_slice(&contents);
    out
}

#[test]
fn test_a_file_over_the_size_limit_is_not_loaded() {
    let raw = latin_modern_bytes();
    for (size, loads) in [(MAXIMUM_FORMULA_FONT_BYTES, true), (MAXIMUM_FORMULA_FONT_BYTES + 1, false)] {
        let mut padded = raw.clone();
        padded.resize(size, 0);
        assert_eq!(FormulaFont::from_limited_bytes(&padded).is_some(), loads, "{size}");
    }
}

#[test]
fn test_a_glyph_is_found_by_its_name_and_its_character() {
    let bytes = latin_modern_bytes();
    let font = FormulaFont::new(&bytes).unwrap();
    assert_eq!(font.units_per_em(), 1000);
    let glyph = font.glyph_named("summation");
    assert_eq!(glyph, 2294);
    assert_eq!(font.name(glyph), "summation");
    assert_eq!(font.glyph("\u{2211}"), glyph);
    assert_eq!(font.glyph("("), font.glyph_named("parenleft"));
    assert_eq!(font.name(font.glyph("\u{1D465}")), "u1D465");
    let mut mapped_count = 0usize;
    let mut mapped_sum = 0usize;
    let mut buf = [0u8; 4];
    for code in 0..=0x1FFFFu32 {
        let Some(ch) = char::from_u32(code) else { continue };
        let g = usize::from(font.glyph(ch.encode_utf8(&mut buf)));
        if g > 0 {
            mapped_count += 1;
            mapped_sum += g;
        }
    }
    assert_eq!(mapped_count, 1441);
    assert_eq!(mapped_sum, 2_643_115);
    assert_eq!((0..3515u16).filter(|&g| font.glyph_named(font.name(g)) == g).count(), 3515);
}

#[test]
fn test_a_missing_glyph_is_zero() {
    let bytes = latin_modern_bytes();
    let font = FormulaFont::new(&bytes).unwrap();
    assert_eq!(font.glyph_named("no such glyph"), 0);
    assert_eq!(font.glyph("\u{6F22}"), 0);
    assert_eq!(font.glyph("\u{1F600}"), 0);
    assert_eq!(font.glyph("x\u{301}"), font.glyph_named("x"));
    assert_eq!(font.glyph("x\u{20E3}"), 0);
    assert_eq!(font.name(u16::MAX), "");
    check(font.metrics_of_glyph(u16::MAX, 10.0), 0.0, [0.0, 0.0, 0.0, 0.0], 1.0, "no glyph");
    check(font.metrics_of_text("\u{6F22}", 1000.0), 280.0, [0.0, 0.0, 0.0, 0.0], 1.0, "missing character");
}

#[test]
fn test_metrics_are_the_font_values_at_the_size() {
    let bytes = latin_modern_bytes();
    let font = FormulaFont::new(&bytes).unwrap();
    let expected: [(&str, f64, [f64; 4]); 9] = [
        ("space", 332.0, [0.0, 0.0, 0.0, 0.0]),
        ("parenleft", 389.0, [101.0, -248.0, 332.0, 748.0]),
        ("one", 500.0, [89.0, 0.0, 419.0, 666.0]),
        ("u1D465", 572.0, [29.0, -11.0, 527.0, 442.0]),
        ("integral.v1", 999.0, [56.0, -861.0, 943.0, 1361.0]),
        ("summation.v1", 1444.0, [56.0, -450.0, 1387.0, 950.0]),
        ("radical.v1", 1000.0, [110.0, -350.0, 1020.0, 850.0]),
        ("less", 778.0, [77.25, -47.065284, 700.558339, 547.065284]),
        ("zeta", 530.0, [70.499359, -205.0, 487.321374, 697.0]),
    ];
    for (name, advance, expected_box) in expected {
        for size in [10.0, 1000.0] {
            check(font.metrics_of_glyph(font.glyph_named(name), size), advance, expected_box, size / 1000.0, name);
        }
    }
    let every: Vec<GlyphMetrics> = (0..3515u16).map(|g| font.metrics_of_glyph(g, 1000.0)).collect();
    assert_eq!(every.iter().map(|m| m.advance).sum::<f64>(), 2_639_662.0);
    let min_x: f64 = every.iter().map(|m| m.bounds.x).sum();
    let min_y: f64 = every.iter().map(|m| m.bounds.y).sum();
    let max_x: f64 = every.iter().map(|m| m.bounds.x + m.bounds.width).sum();
    let max_y: f64 = every.iter().map(|m| m.bounds.y + m.bounds.height).sum();
    assert!((min_x - 186_703.023366).abs() <= 0.001);
    assert!((min_y - -224_143.077048).abs() <= 0.001);
    assert!((max_x - 2_454_561.004155).abs() <= 0.001);
    assert!((max_y - 2_206_970.176060).abs() <= 0.001);
}

#[test]
fn test_text_is_measured_across_its_glyphs() {
    let bytes = latin_modern_bytes();
    let font = FormulaFont::new(&bytes).unwrap();
    check(font.metrics_of_text("", 1000.0), 0.0, [0.0, 0.0, 0.0, 0.0], 1.0, "empty");
    check(font.metrics_of_text(" ", 1000.0), 332.0, [0.0, 0.0, 0.0, 0.0], 1.0, "space");
    check(font.metrics_of_text("((", 1000.0), 778.0, [101.0, -248.0, 721.0, 748.0], 1.0, "((");
    check(font.metrics_of_text(" 1( ", 20.0), 1553.0, [421.0, -248.0, 1164.0, 748.0], 0.02, " 1( ");
}

#[test]
fn test_a_damaged_font_is_rejected() {
    let small = formula_file(&[32, 10, 14], &[vec![11]], &[(0x41, 0x41, 0)], 1, None, None);
    assert!(FormulaFont::new(&small).is_some());
    for length in 0..small.len() {
        assert!(FormulaFont::new(&small[..length]).is_none(), "{length} bytes");
    }
    let good = latin_modern_bytes();
    for length in [12, 300, 200_000, 427_110, 442_200] {
        assert!(FormulaFont::new(&good[..length]).is_none(), "{length} bytes");
    }
    for (table, offset) in [(b"head", 18usize), (b"hhea", 34), (b"maxp", 4), (b"cmap", 2), (b"CFF ", 1_000)] {
        let mut damaged = good.clone();
        let start = (0..good.len() - 4).find(|&i| &good[i..i + 4] == table).unwrap() + 8;
        let at = u32::from_be_bytes([good[start], good[start + 1], good[start + 2], good[start + 3]]) as usize + offset;
        damaged[at] = 0;
        damaged[at + 1] = 0;
        assert!(FormulaFont::new(&damaged).is_none());
    }
}

#[test]
fn test_random_damage_never_stops_the_process() {
    let good = latin_modern_bytes();
    let mut state = 7u64;
    let mut next = || {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        state ^ (state >> 32)
    };
    let mut rejected = 0usize;
    for round in 0..30 {
        let mut damaged = good.clone();
        let limit = if round % 2 == 0 { good.len() } else { 1_000 };
        for _ in 0..3 {
            let at = (next() as usize) % limit;
            damaged[at] = (next() & 0xff) as u8;
        }
        let Some(font) = FormulaFont::new(&damaged) else {
            rejected += 1;
            continue;
        };
        for glyph in 0..4_000u16 {
            let _ = font.metrics_of_glyph(glyph, 10.0);
        }
        let _ = font.metrics_of_text("x+1 \u{6F22}", 10.0);
    }
    assert!((1..30).contains(&rejected), "{rejected}");
}

#[test]
fn test_a_private_area_before_the_font_is_rejected() {
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[], 1, Some([-1, 10]), None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[], 1, Some([2, -1000]), None)).is_none());
}

#[test]
fn test_the_last_advance_serves_the_glyphs_after_it() {
    let bytes = formula_file(&[14], &[], &[], 2, None, None);
    let font = FormulaFont::new(&bytes).unwrap();
    assert_eq!([0, 1, 2].map(|g| font.metrics_of_glyph(g, 1000.0).advance), [500.0, 500.0, 0.0]);
}

#[test]
fn test_charset_ranges_must_fill_exactly_the_remaining_glyphs() {
    let bytes = formula_file(&[14], &[], &[], 3, None, Some(&[2, 0, 228, 0, 1]));
    let font = FormulaFont::new(&bytes).unwrap();
    assert_eq!([0, 1, 2].map(|g| font.name(g)), [".notdef", "zcaron", "exclamsmall"]);
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[], 3, None, Some(&[2, 0, 228, 0, 2]))).is_none());
    let dup = formula_file(&[14], &[], &[], 3, None, Some(&[2, 0, 1, 0, 0, 0, 1, 0, 0]));
    assert_eq!(FormulaFont::new(&dup).unwrap().glyph_named("space"), 1);
}

#[test]
fn test_a_character_outside_the_glyphs_is_rejected() {
    let ok = formula_file(&[14], &[], &[(0x41, 0x41, 0)], 1, None, None);
    assert_eq!(FormulaFont::new(&ok).unwrap().glyph("A"), 0);
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[(0x41, 0x41, 1)], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[(0x41, 0x42, 0)], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[(0x41, 0x41, 0), (0x41, 0x41, 0)], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[14], &[], &[(0x42, 0x41, 0)], 1, None, None)).is_none());
}

#[test]
fn test_an_outline_runs_only_known_complete_commands() {
    let square = [149u8, 149, 21, 239, 239, 39, 6];
    let mut complete = square.to_vec();
    complete.push(14);
    let sq_bytes = formula_file(&complete, &[], &[], 1, None, None);
    assert_eq!(
        FormulaFont::new(&sq_bytes).unwrap().metrics_of_glyph(0, 1000.0).bounds,
        Rect { x: 10.0, y: 10.0, width: 100.0, height: 100.0 }
    );
    let signed_bytes = formula_file(&[28, 255, 254, 247, 0, 251, 0, 140, 5, 14], &[], &[], 1, None, None);
    assert_eq!(
        FormulaFont::new(&signed_bytes).unwrap().metrics_of_glyph(0, 1000.0).bounds,
        Rect { x: -110.0, y: 0.0, width: 110.0, height: 109.0 }
    );
    assert!(FormulaFont::new(&formula_file(&[29, 0, 0, 0, 1, 6, 14], &[], &[], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[139, 139, 139, 30, 14], &[], &[], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&square, &[], &[], 1, None, None)).is_none());
    let mut with28 = square.to_vec();
    with28.push(28);
    assert!(FormulaFont::new(&formula_file(&with28, &[], &[], 1, None, None)).is_none());
    let mut with13 = square.to_vec();
    with13.extend_from_slice(&[139, 13, 14]);
    assert!(FormulaFont::new(&formula_file(&with13, &[], &[], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[21, 14], &[], &[], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[139, 5, 14], &[], &[], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[10, 14], &[], &[], 1, None, None)).is_none());
    assert!(FormulaFont::new(&formula_file(&[139, 10, 14], &[], &[], 1, None, None)).is_none());
}

#[test]
fn test_a_box_reaches_the_turns_of_a_curve_and_lines_in_every_direction() {
    let bounds = |numbers: &[i32], command: u8| -> Rect {
        let mut cs = vec![139u8, 139, 21];
        cs.extend(numbers.iter().map(|&n| (139 + n) as u8));
        cs.push(command);
        cs.push(14);
        let bytes = formula_file(&cs, &[], &[], 1, None, None);
        FormulaFont::new(&bytes).unwrap().metrics_of_glyph(0, 1000.0).bounds
    };
    assert_eq!(bounds(&[0, 100, 100, 0, 0, -100], 8), Rect { x: 0.0, y: 0.0, width: 100.0, height: 75.0 });
    assert_eq!(bounds(&[0, -100, 100, 0, 0, 100], 8), Rect { x: 0.0, y: -75.0, width: 100.0, height: 75.0 });
    assert_eq!(bounds(&[10, 20, 30, 40, 50, 60], 8), Rect { x: 0.0, y: 0.0, width: 90.0, height: 120.0 });
    assert_eq!(bounds(&[1, 2, 3, 4, 5, 6, 7, 8, 9], 30), Rect { x: 0.0, y: 0.0, width: 26.0, height: 19.0 });
    assert_eq!(bounds(&[1, 2, 3, 4, 5, 6, 7, 8, 9], 31), Rect { x: 0.0, y: 0.0, width: 17.0, height: 28.0 });
    assert_eq!(bounds(&[-10, 20, 30, -40], 5), Rect { x: -10.0, y: -20.0, width: 30.0, height: 40.0 });
    assert_eq!(bounds(&[-10, 20, 30, -40], 6), Rect { x: -10.0, y: -20.0, width: 30.0, height: 40.0 });
    assert_eq!(bounds(&[-10, 20, 30, -40], 7), Rect { x: -20.0, y: -10.0, width: 40.0, height: 30.0 });
}

#[test]
fn test_operands_are_limited() {
    let mut ok = vec![139u8; 48];
    ok.extend_from_slice(&[5, 14]);
    assert!(FormulaFont::new(&formula_file(&ok, &[], &[], 1, None, None)).is_some());
    let mut too_many = vec![139u8; 49];
    too_many.extend_from_slice(&[6, 14]);
    assert!(FormulaFont::new(&formula_file(&too_many, &[], &[], 1, None, None)).is_none());
}

#[test]
fn test_subroutine_calls_are_limited() {
    let call = |number: u8| vec![32 + number, 10];
    let chain = |depth: u8| -> Vec<Vec<u8>> {
        (1..=depth)
            .map(|i| {
                let mut s = if i < depth { call(i) } else { vec![189, 6] };
                s.push(11);
                s
            })
            .collect()
    };
    let mut start = call(0);
    start.push(14);
    let ok = formula_file(&start, &chain(10), &[], 1, None, None);
    assert_eq!(FormulaFont::new(&ok).unwrap().metrics_of_glyph(0, 1000.0).bounds.width, 50.0);
    assert!(FormulaFont::new(&formula_file(&start, &chain(11), &[], 1, None, None)).is_none());
    let mut self_loop = call(0);
    self_loop.push(11);
    assert!(FormulaFont::new(&formula_file(&start, &[self_loop], &[], 1, None, None)).is_none());
    let mut bad = call(1);
    bad.push(14);
    assert!(FormulaFont::new(&formula_file(&bad, &chain(1), &[], 1, None, None)).is_none());
    let calls = |number: u8| -> Vec<u8> {
        let mut s = Vec::with_capacity(201);
        for _ in 0..100 {
            s.extend_from_slice(&call(number));
        }
        s.push(11);
        s
    };
    assert!(
        FormulaFont::new(&formula_file(&start, &[calls(1), calls(2), calls(3), vec![11]], &[], 1, None, None))
            .is_none()
    );
}

#[test]
fn outline_step_budget_is_enforced() {
    let bytes = latin_modern_bytes();
    let font = FormulaFont::new(&bytes).unwrap();
    let gid = font.glyph_named("summation");
    let mut steps = 0usize;
    let first = font.outline(gid, &mut steps).unwrap();
    assert!(!first.is_empty());
    assert!(steps > 0);
    let mut near = MAXIMUM_FORMULA_STEPS - steps;
    assert!(font.outline(gid, &mut near).is_some());
    assert_eq!(near, MAXIMUM_FORMULA_STEPS);
    let mut over = MAXIMUM_FORMULA_STEPS - steps + 1;
    assert!(font.outline(gid, &mut over).is_none());
    assert_eq!(over, MAXIMUM_FORMULA_STEPS - steps + 1);
}

fn string_index(items: &[Vec<u8>]) -> Vec<u8> {
    let mut out = number(items.len() as i64, 2);
    out.push(4);
    let mut end = 1i64;
    out.extend_from_slice(&number(end, 4));
    for item in items {
        end += item.len() as i64;
        out.extend_from_slice(&number(end, 4));
    }
    out.extend(items.iter().flatten());
    out
}

fn names_that_share_a_slot(count: usize) -> Vec<Vec<u8>> {
    let step = |state: usize, byte: u8| ((state ^ usize::from(byte)) * 0x1b3) & 0x1ffff;
    let mut state = 0x2325;
    let mut names = vec![Vec::new()];
    for _ in 0..4 {
        let mut ends: Vec<Vec<[u8; 3]>> = vec![Vec::new(); 0x20000];
        let mut place = 0;
        'search: for a in 1..128u8 {
            for b in 1..128u8 {
                for c in 1..128u8 {
                    place = step(step(step(state, a), b), c);
                    ends[place].push([a, b, c]);
                    if ends[place].len() == 16 {
                        break 'search;
                    }
                }
            }
        }
        assert_eq!(ends[place].len(), 16);
        state = place;
        names = names.iter().flat_map(|name| ends[place].iter().map(|end| [name, &end[..]].concat())).collect();
    }
    names.truncate(count);
    names
}

#[test]
fn test_names_chosen_to_share_a_slot_open_quickly() {
    let glyphs = 60_000;
    let names = names_that_share_a_slot(glyphs - 1);
    let charset = [vec![2], number(391, 2), number(glyphs as i64 - 2, 2)].concat();
    let bytes = formula_file_with_strings(&[14], &[], &[], glyphs, None, Some(&charset), &string_index(&names));
    let start = Instant::now();
    let font = FormulaFont::new(&bytes).unwrap();
    assert!(start.elapsed() < Duration::from_secs(3), "{:?}", start.elapsed());
    for glyph in [1usize, 2, 30_000, 59_999] {
        assert_eq!(font.glyph_named(std::str::from_utf8(&names[glyph - 1]).unwrap()), glyph as u16);
    }
}

#[test]
fn test_a_long_name_of_many_glyphs_is_read_once() {
    let glyphs = 60_000;
    let name = "n".repeat(400_000);
    let mut charset = vec![2];
    for _ in 1..glyphs {
        charset.extend_from_slice(&[1, 135, 0, 0]);
    }
    let strings = string_index(&[name.clone().into_bytes()]);
    let bytes = formula_file_with_strings(&[14], &[], &[], glyphs, None, Some(&charset), &strings);
    let start = Instant::now();
    let font = FormulaFont::from_limited_bytes(&bytes).unwrap();
    assert!(start.elapsed() < Duration::from_secs(3), "{:?}", start.elapsed());
    assert_eq!(font.glyph_named(&name), 1);
    assert_eq!(font.name(59_999), name);
}

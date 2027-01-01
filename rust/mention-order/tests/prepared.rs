use telegram_mention_order::map_prepared;

fn sample() -> Vec<u8> {
    let mut input = Vec::new();
    for v in [4i64, 2, 1, 4, 3, 3] { input.extend(v.to_le_bytes()); }
    for (id, name) in [(1i64, "Z"), (2, "A"), (3, ""), (4, "A")] {
        input.extend(id.to_le_bytes());
        input.extend((name.len() as i64).to_le_bytes());
        input.extend(name.as_bytes());
    }
    input
}
#[test]
fn exact_and_bounded() {
    let input = sample(); let mut output = [0; 32];
    assert!(map_prepared(&input, &mut output));
    let indices = output.as_chunks::<8>().0.iter().map(|x| i64::from_le_bytes(*x)).collect::<Vec<_>>();
    assert_eq!(indices, [3, 2, 1, 0]);
    for i in 0..input.len() { assert!(!map_prepared(&input[..i], &mut output)); }
    assert!(!map_prepared(&input, &mut output[..31]));
    let mut excess = input.clone(); excess.push(0); assert!(!map_prepared(&excess, &mut output));
    let mut non_ascii = sample(); *non_ascii.last_mut().unwrap() = 0xff; assert!(!map_prepared(&non_ascii, &mut output));
}

fn pair(first: &str, second: &str) -> Vec<u8> {
    let mut input: Vec<_> = [2_i64, 0, 0, 0].into_iter().flat_map(i64::to_le_bytes).collect();
    for (id, name) in [(1_i64, first), (2, second)] {
        input.extend(id.to_le_bytes());
        input.extend((name.len() as i64).to_le_bytes());
        input.extend(name.as_bytes());
    }
    input
}

#[test]
fn ordinary_full_names_stay_in_rust() {
    let mut output = [u8::MAX; 16];
    assert!(map_prepared(&pair("team beta", "team alpha"), &mut output));
    assert_eq!(output, [1_i64.to_le_bytes(), 0_i64.to_le_bytes()].concat().as_slice());
}

fn uses_localized_sorting(first: &str, second: &str) {
    let mut output = [u8::MAX; 16];
    let mapped = map_prepared(&pair(first, second), &mut output);
    let indices: Vec<_> = output.as_chunks::<8>().0.iter().copied().map(i64::from_le_bytes).collect();
    assert!(!mapped, "Rust supplied indices instead of using localized sorting: {indices:?}");
    assert_eq!(output, [u8::MAX; 16]);
}

#[test]
fn names_that_differ_only_in_case_need_the_original_titles() {
    uses_localized_sorting(&"Alice".to_lowercase(), "alice");
    uses_localized_sorting("alice smith", &"Alice Smith".to_lowercase());
}

#[test]
fn recent_authors_with_empty_titles_stay_in_rust() {
    let input: Vec<_> = [2_i64, 2, 0, 0, 2, 1, 1, 0, 2, 0].into_iter().flat_map(i64::to_le_bytes).collect();
    let mut output = [u8::MAX; 16];
    assert!(map_prepared(&input, &mut output));
    assert_eq!(output, [1_i64.to_le_bytes(), 0_i64.to_le_bytes()].concat().as_slice());
}

#[test]
fn numbered_names_use_localized_sorting() {
    uses_localized_sorting("support 10", "support 2");
}

#[test]
fn punctuation_in_names_uses_localized_sorting() {
    uses_localized_sorting("team-a", "team_a");
    uses_localized_sorting("dev+ops", "dev.ops");
}

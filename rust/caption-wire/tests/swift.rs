#[path = "../examples/compare.rs"]
mod compare;

#[test]
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        assert_eq!(compare::answer(case), expected, "{case}");
        count += 1;
    }
    assert_eq!(count, 300);
}

#[test]
fn sample_packets_keep_every_bit_in_little_endian_order() {
    use telegram_caption_wire::encode_samples;

    let samples = [-0.0, 0.125, -1.0, f32::INFINITY, f32::from_bits(0x7fc00003)];
    for n in 0..=samples.len() {
        let bytes: Vec<_> = samples[..n].iter().flat_map(|x| x.to_bits().to_le_bytes()).collect();
        assert_eq!(encode_samples(&samples[..n]), bytes);
    }
}

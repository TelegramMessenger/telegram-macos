use telegram_lottie_chroma::{byte_table, wide_runs, wide_table};

#[test]
fn original_tables_and_padding_rounding() {
    assert_eq!(byte_table(0.0), vec![128; 256]);
    assert_eq!(byte_table(1.0), (0..=u8::MAX).collect::<Vec<_>>());
    let byte = byte_table(0.5);
    assert_eq!([byte[0], byte[1], byte[127], byte[128], byte[129], byte[255]], [64, 65, 128, 128, 129, 192]);
    let wide = wide_table(0.5);
    assert_eq!(wide[0x8040], 0x8000);
    assert_eq!(wide[0x807f], 0x8040);
    assert_eq!(wide[0x8000], 0x8000);
}

#[test]
fn every_storage_value_matches_scalar_reference() {
    let values = [0.0, -0.0, 0.125, 0.3, 0.5, 0.99, 1.0, 1.2, 2.0, -0.5, -12.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX, f64::MIN_POSITIVE, f64::from_bits(1)];
    for scale in values {
        compare(scale);
    }
    let mut bits = 4493u64;
    for _ in 0..250 {
        bits ^= bits << 13;
        bits ^= bits >> 7;
        bits ^= bits << 17;
        compare(f64::from_bits(bits));
        compare((bits as f64 / u64::MAX as f64) * 4.0 - 1.0);
    }
}

#[test]
fn exact_rounding_breakpoints() {
    for sample in [0, 1, 63, 64, 127, 32767, 32769, 65534, 65535] {
        for bucket in [1, 17, 256, 511, 512, 513, 768, 1023] {
            let scale = (f64::from(bucket * 64) - 0.5 - 32768.0) / (f64::from(sample) - 32768.0);
            if scale > 0.0 {
                for bits in [scale.to_bits() - 1, scale.to_bits(), scale.to_bits() + 1] {
                    compare(f64::from_bits(bits));
                }
            }
        }
    }
}

fn compare(saturation: f64) {
    let counts = wide_runs(saturation);
    assert_eq!(counts.iter().sum::<u32>(), 65536);
    let restored: Vec<_> = counts.into_iter().enumerate()
        .flat_map(|(i, count)| std::iter::repeat_n((i * 64) as u16, count as usize))
        .collect();
    assert_eq!(restored, wide_table(saturation));
    for (sample, value) in byte_table(saturation).into_iter().enumerate() {
        let expected = (128.0 + (sample as f64 - 128.0) * saturation).round().min(255.0).max(0.0) as u8;
        assert_eq!(value, expected, "scale {saturation:?}, byte {sample}");
    }
    let scale = 0.0_f64.max(saturation);
    for (sample, value) in wide_table(saturation).into_iter().enumerate() {
        let expected = (32768.0 + (sample as f64 - 32768.0) * scale).round().min(65535.0).max(0.0) as u16 & 0xffc0;
        assert_eq!(value, expected, "scale {saturation:?}, wide {sample}");
    }
}

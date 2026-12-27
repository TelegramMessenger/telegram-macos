mod support;
use telegram_h264_units::{decoder_configuration, sample};
fn field<'a>(gold: &'a [u8], at: &mut usize) -> &'a [u8] {
    let len = u32::from_le_bytes(gold[*at..*at + 4].try_into().unwrap()) as usize;
    *at += 4;
    let b = &gold[*at..*at + len];
    *at += len;
    b
}
fn compare(cases: Vec<Vec<u8>>, gold: &[u8]) -> (usize, usize) {
    let mut at = 0;
    let mut count = 0;
    let mut accepted = 0;
    for v in cases {
        let expected = match gold[at] {
            0 => {
                at += 1;
                None
            }
            1 => {
                at += 1;
                accepted += 1;
                Some(field(gold, &mut at))
            }
            _ => panic!("invalid fixture"),
        };
        assert_eq!(
            decoder_configuration(&v).as_deref(),
            expected,
            "config {count}"
        );
        assert_eq!(sample(&v), field(gold, &mut at), "sample {count}");
        count += 1;
    }
    assert_eq!(at, gold.len());
    (count, accepted)
}
#[test]
fn unchanged_swift_configuration_and_packet_oracle() {
    assert_eq!(
        compare(support::cases(), include_bytes!("swift-golden.bin")),
        (12786, 1079)
    );
}
#[test]
fn start_codes_and_trailing_zeros_across_eight_byte_blocks() {
    assert_eq!(
        compare(
            support::block_edges(),
            include_bytes!("swift-block-edges.bin")
        ),
        (3240, 2880)
    );
}

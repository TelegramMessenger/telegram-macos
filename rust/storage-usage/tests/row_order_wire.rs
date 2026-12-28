#![forbid(unsafe_code)]
use telegram_storage_usage::{MessageId, row_order_wire};

fn packet(rows: &[(i64, MessageId)]) -> Vec<u8> {
    let mut result = Vec::new();
    for &(bytes, id) in rows {
        let msg = (u64::from(id.namespace as u32) << 32) | u64::from(id.id as u32);
        let peer = (id.peer_namespace as u64) << 57 | (id.peer_id + (1 << 55)) as u64;
        for value in [bytes as u64, msg, peer] {
            result.extend(value.to_le_bytes());
        }
    }
    result
}

#[test]
fn row_order_preserves_edges_and_equal_keys() {
    let mut rows = Vec::new();
    for i in 0..4017 {
        let k = i % 23;
        rows.push((
            [i64::MIN, i64::MAX, -1, 0, 1, 10, 1 << 40][i % 7],
            MessageId {
                namespace: (k % 5) as i32 - 2,
                id: (k % 3) as i32 - 1,
                peer_namespace: (k % 8) as i32,
                peer_id: [-((1 << 55) - 1), -5, 0, 1, (1 << 56) - 1][k % 5],
            },
        ));
    }
    let input = packet(&rows);
    let mut out = vec![0; rows.len() * 4];
    assert!(row_order_wire(&input, &mut out));
    let actual: Vec<_> = out
        .chunks_exact(4)
        .map(|p| u32::from_le_bytes(p.try_into().unwrap()) as usize)
        .collect();
    let mut expected: Vec<_> = (0..rows.len()).collect();
    expected.sort_by(|&a, &b| {
        rows[b]
            .0
            .cmp(&rows[a].0)
            .then_with(|| rows[b].1.cmp(&rows[a].1))
    });
    assert_eq!(actual, expected);
    assert!(!row_order_wire(&input[..input.len() - 1], &mut out));
    assert!(!row_order_wire(&input, &mut []));
    let mut invalid = input[..24].to_vec();
    invalid[16..24].copy_from_slice(&u64::MAX.to_le_bytes());
    assert!(!row_order_wire(&invalid, &mut [0; 4]));
    assert!(row_order_wire(&[], &mut []));
}

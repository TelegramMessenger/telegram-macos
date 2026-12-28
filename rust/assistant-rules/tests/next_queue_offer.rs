#![forbid(unsafe_code)]

use telegram_assistant_rules::{Delivery, Native, Record, next_native_offer, queued};

#[test]
fn the_previous_turn_follows_stable_delivery_order() {
    for seed in 0..128 {
        let records: Vec<_> = (0..32)
            .map(|i| {
                let native = ((i + seed) % 4 != 0).then_some(Native {
                    after: 67,
                    turn: Some(i as u64),
                    change: None,
                });
                Record {
                    id: i % 3,
                    text: "hello",
                    delivery: (i % 7 != 0).then_some(Delivery {
                        token: i as u64,
                        order: (seed * i) % 5,
                        plan: false,
                        file: false,
                        attempted: false,
                        native,
                    }),
                }
            })
            .collect();
        let mut after = 44;
        let mut expected = None;
        for (record, delivery) in queued(&records) {
            if let Some(turn) = delivery.native.and_then(|n| n.turn) {
                after = turn;
            } else {
                expected = Some((record.id, after));
                break;
            }
        }
        assert_eq!(next_native_offer(&records, 44), expected);
    }
}

use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_particles::gift_pattern::{
    Frame, Moment, Motion, PAST, Placement, StillPlacement, place, still,
};

const NUMBERS: usize = 11 + 4 * (1 + 2 * PAST);
const SYMBOL: f64 = 0.0;
const MODEL: f64 = 1.0;

fn frame(numbers: &[f64; NUMBERS]) -> Frame {
    let n = numbers;
    let moments = n[11..].as_chunks::<4>().0;
    let moment = |index: usize| {
        let [x, y, right, down] = moments[index];
        Moment {
            path: [x, y],
            flow: [right, down],
        }
    };
    let motion = |start: usize| Motion {
        now: moment(0),
        past: std::array::from_fn(|index| moment(1 + start + index)),
    };
    Frame {
        size: [n[0], n[1]],
        reveal_center: [n[2], n[3]],
        time: n[4],
        born_at: n[5],
        shown_at: (!n[6].is_nan()).then_some(n[6]),
        offset: [n[7], n[8]],
        tilt: [n[9], n[10]],
        symbols: motion(0),
        models: motion(PAST),
    }
}

fn written(records: impl Iterator<Item = [f64; 8]>, count: usize) -> Vec<u8> {
    let mut written = Vec::with_capacity(count * 64);
    for number in records.flatten() {
        written.extend_from_slice(&number.to_le_bytes());
    }
    written
}

fn placed(Placement { symbols, models }: &Placement) -> Vec<u8> {
    let key = |key: i64| f64::from_bits(key as u64);
    let of_symbols = symbols.iter().map(|s| {
        let shine = s.shine.map_or(0.0, f64::from);
        [
            SYMBOL,
            key(s.key),
            s.point[0],
            s.point[1],
            s.scale,
            s.degrees,
            f64::from(s.opacity),
            shine,
        ]
    });
    let of_models = models.iter().map(|m| {
        let (opacity, group) = (f64::from(m.opacity), f64::from(m.group));
        [
            MODEL,
            key(m.key),
            m.point[0],
            m.point[1],
            m.scale,
            m.degrees,
            opacity,
            group,
        ]
    });
    written(of_symbols.chain(of_models), symbols.len() + models.len())
}

fn stood(StillPlacement { models, symbols }: &StillPlacement) -> Vec<u8> {
    let kinds = models
        .iter()
        .map(|item| (MODEL, item))
        .chain(symbols.iter().map(|item| (SYMBOL, item)));
    let records = kinds.map(|(kind, item)| {
        [
            kind,
            0.0,
            item.point[0],
            item.point[1],
            item.side,
            item.degrees,
            item.opacity,
            item.hash,
        ]
    });
    written(records, models.len() + symbols.len())
}

fn gifts(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (words, []) = input.as_chunks::<8>() else {
            return None;
        };
        let number = |index: usize| f64::from_le_bytes(words[index]);
        match words.len() {
            2 => still([number(0), number(1)]).map(|items| stood(&items)),
            NUMBERS => place(&frame(&std::array::from_fn(number))).map(|places| placed(&places)),
            _ => None,
        }
    })
}

loom_bridge::border! {
    answer telegram_particles_gifts = gifts;
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answered(numbers: &[f64]) -> Option<Vec<[f64; 8]>> {
        let input: Vec<u8> = numbers
            .iter()
            .flat_map(|number| number.to_le_bytes())
            .collect();
        let text = format!("{:?}", gifts(0, &input));
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let bytes = find::<Vec<u8>>(id)?;
        let (numbers, []) = bytes.as_chunks::<8>() else {
            panic!("a number is cut");
        };
        let numbers: Vec<f64> = numbers
            .iter()
            .map(|number| f64::from_le_bytes(*number))
            .collect();
        let (records, []) = numbers.as_chunks::<8>() else {
            panic!("a record is cut");
        };
        Some(records.to_vec())
    }

    fn numbers(shown_at: f64) -> [f64; NUMBERS] {
        let mut numbers = std::array::from_fn(|index| (index as f64 * 1.7).sin() * 9.0);
        numbers[..11].copy_from_slice(&[
            400.0, 740.0, 190.0, 330.0, 101.5, 99.75, shown_at, 13.0, -21.0, 0.1, 0.05,
        ]);
        numbers
    }

    fn known(numbers: &[f64; NUMBERS]) -> Placement {
        let mut moments = numbers[11..].chunks(4).map(|m| Moment {
            path: [m[0], m[1]],
            flow: [m[2], m[3]],
        });
        let now = moments.next().unwrap();
        let mut past = || std::array::from_fn(|_| moments.next().unwrap());
        let (symbols, models) = (Motion { now, past: past() }, Motion { now, past: past() });
        let shown_at = Some(numbers[6]).filter(|time| !time.is_nan());
        let (size, reveal_center) = ([400.0, 740.0], [190.0, 330.0]);
        let (time, born_at, offset, tilt) = (101.5, 99.75, [13.0, -21.0], [0.1, 0.05]);
        place(&Frame {
            size,
            reveal_center,
            time,
            born_at,
            shown_at,
            offset,
            tilt,
            symbols,
            models,
        })
        .unwrap()
    }

    #[test]
    fn a_frame_is_handed_over_whole() {
        let numbers = numbers(101.25);
        let (records, known) = (answered(&numbers).unwrap(), known(&numbers));
        let (symbols, models) = records.split_at(known.symbols.len());
        assert!(symbols.len() > 100 && models.len() > 5 && models.len() == known.models.len());
        for (record, symbol) in symbols.iter().zip(&known.symbols) {
            assert_eq!((record[0], record[1].to_bits() as i64), (0.0, symbol.key));
            assert_eq!(
                record[2..6],
                [
                    symbol.point[0],
                    symbol.point[1],
                    symbol.scale,
                    symbol.degrees
                ]
            );
            assert_eq!(
                record[6..],
                [symbol.opacity, symbol.shine.unwrap_or(0.0)].map(f64::from)
            );
        }
        for (record, model) in models.iter().zip(&known.models) {
            assert_eq!((record[0], record[1].to_bits() as i64), (1.0, model.key));
            assert_eq!(
                record[2..6],
                [model.point[0], model.point[1], model.scale, model.degrees]
            );
            assert_eq!(
                record[6..],
                [f64::from(model.opacity), f64::from(model.group)]
            );
        }
        assert!(symbols.iter().any(|record| record[7] > 0.0));
        assert!(symbols.iter().any(|record| record[7] == 0.0));
        assert!(models.iter().any(|record| record[7] > 0.0));
    }

    #[test]
    fn no_model_is_placed_before_the_first_picture() {
        let numbers = numbers(f64::NAN);
        let records = answered(&numbers).unwrap();
        assert_eq!(records.len(), known(&numbers).symbols.len());
        assert!(records.iter().all(|record| record[0] == SYMBOL));
    }

    #[test]
    fn a_still_picture_has_its_models_first() {
        let (records, known) = (
            answered(&[400.0, 740.0]).unwrap(),
            still([400.0, 740.0]).unwrap(),
        );
        let (models, symbols) = records.split_at(known.models.len());
        assert!(models.len() > 5 && symbols.len() > 100 && symbols.len() == known.symbols.len());
        for (kind, records, items) in [(1.0, models, &known.models), (0.0, symbols, &known.symbols)]
        {
            for (record, item) in records.iter().zip(items) {
                let [x, y] = item.point;
                assert_eq!(
                    *record,
                    [
                        kind,
                        0.0,
                        x,
                        y,
                        item.side,
                        item.degrees,
                        item.opacity,
                        item.hash
                    ]
                );
            }
        }
    }

    #[test]
    fn a_wrong_question_is_refused() {
        let mut frame = numbers(101.25).to_vec();
        assert!(answered(&frame[1..]).is_none());
        assert!(answered(&[]).is_none());
        assert!(answered(&[400.0, f64::NAN]).is_none());
        frame[4] = f64::INFINITY;
        assert!(answered(&frame).is_none());
        frame.push(0.0);
        assert!(answered(&frame).is_none());
        assert_eq!(gifts(0, &[0; 17]), gifts(0, &[]));
    }
}

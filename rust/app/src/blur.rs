use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_image_blur::Plan;

struct Job {
    plan: Plan,
    width: usize,
    height: usize,
    row_bytes: usize,
}

fn i64s(input: &[u8]) -> Option<Vec<i64>> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    Some(chunks.iter().map(|&c| i64::from_ne_bytes(c)).collect())
}

pub fn plan(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(v) = i64s(input) else {
        return false;
    };
    if v.len() != 2 || output.len() != 8 {
        return false;
    }
    let radius = f64::from_bits(v[0] as u64);
    let Some(built) = Plan::new(radius, v[1]) else {
        return false;
    };
    output.copy_from_slice(&(built.box_size() as u64).to_ne_bytes());
    true
}

pub fn open(exact_odd: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if exact_odd > 1 {
                return None;
            }
            let v = i64s(input)?;
            if v.len() != 5 {
                return None;
            }
            let width = usize::try_from(v[0]).ok()?;
            let height = usize::try_from(v[1]).ok()?;
            let row_bytes = usize::try_from(v[2]).ok()?;
            let built = if exact_odd != 0 {
                let box_size = u32::try_from(v[3]).ok()?;
                if box_size == 0 || box_size % 2 == 0 {
                    return None;
                }
                Plan::new(f64::from(box_size), v[4])?
            } else {
                Plan::new(f64::from_bits(v[3] as u64), v[4])?
            };
            Some(Job {
                plan: built,
                width,
                height,
                row_bytes,
            })
        },
    )
}

pub fn apply(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(job) = find::<Job>(id) else {
        return false;
    };
    if input.len() != output.len() {
        return false;
    }
    output.copy_from_slice(input);
    job.plan.apply(output, job.width, job.height, job.row_bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn i64_bytes(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    #[test]
    fn invalid_plans_and_buffers_are_refused() {
        let mut out = [0u8; 8];
        assert!(!plan(
            0,
            &i64_bytes(&[f64::NAN.to_bits() as i64, 1]),
            &mut out
        ));
        assert!(!plan(0, &i64_bytes(&[0, -1]), &mut out));
        assert!(!plan(
            0,
            &i64_bytes(&[15.0f64.to_bits() as i64, 1]),
            &mut [0; 7]
        ));
        assert!(plan(0, &i64_bytes(&[7.9f64.to_bits() as i64, 1]), &mut out));
        assert_eq!(u64::from_ne_bytes(out), 7);
        assert!(id(open(2, &i64_bytes(&[1, 1, 4, 3, 1]))).is_none());
        assert!(id(open(1, &i64_bytes(&[1, 1, 4, 2, 1]))).is_none());
        assert!(id(open(1, &i64_bytes(&[1, 1, 4, 0, 1]))).is_none());
        assert!(id(open(1, &i64_bytes(&[-1, 1, 4, 3, 1]))).is_none());
        let job = id(open(1, &i64_bytes(&[2, 1, 8, 3, 1]))).unwrap();
        assert!(!apply(job, &[0; 8], &mut [0; 7]));
        assert!(!apply(job, &[0; 4], &mut [0; 4]));
        assert!(!apply(u64::MAX, &[0; 8], &mut [0; 8]));
    }

    #[test]
    fn padding_and_trailing_bytes_stay_intact() {
        let job = id(open(
            0,
            &i64_bytes(&[2, 1, 10, 15.0f64.to_bits() as i64, 1]),
        ))
        .unwrap();
        let src = [0u8, 17, 120, 255, 255, 31, 43, 9, 213, 74];
        let mut out = [0u8; 10];
        assert!(apply(job, &src, &mut out));
        assert_eq!(out, [119, 24, 84, 140, 136, 24, 79, 124, 213, 74]);
    }
}

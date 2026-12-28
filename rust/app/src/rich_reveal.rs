use telegram_rich_reveal::{Observation, Stream, simulate};

fn read_u64(bytes: &[u8], at: usize) -> u64 {
    u64::from_ne_bytes(bytes[at..at + 8].try_into().unwrap())
}

fn write_u64(bytes: &mut [u8], at: usize, value: u64) {
    bytes[at..at + 8].copy_from_slice(&value.to_ne_bytes());
}

fn simulate_reveal(flags: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 64 || (input.len() - 64) % 16 != 0 || output.len() < 16 || (output.len() - 16) % 16 != 0 {
        return false;
    }
    let now = f64::from_bits(read_u64(input, 0));
    let start = f64::from_bits(read_u64(input, 8));
    let initial_count = read_u64(input, 16) as i64;
    let initial_length = read_u64(input, 24) as i64;
    let latest = read_u64(input, 32) as i64;
    let has_finalized = read_u64(input, 40) != 0;
    let finalized = has_finalized.then(|| Observation {
        time: f64::from_bits(read_u64(input, 48)),
        length: read_u64(input, 56) as i64,
    });
    let obs_count = (input.len() - 64) / 16;
    let mut stack = [Observation { time: 0.0, length: 0 }; 64];
    let mut heap = Vec::new();
    let observations: &mut [Observation] = if obs_count <= stack.len() {
        &mut stack[..obs_count]
    } else {
        heap.resize(obs_count, Observation { time: 0.0, length: 0 });
        &mut heap
    };
    for (index, slot) in observations.iter_mut().enumerate() {
        let at = 64 + index * 16;
        *slot = Observation { time: f64::from_bits(read_u64(input, at)), length: read_u64(input, at + 8) as i64 };
    }
    let stream = Stream {
        start,
        initial_count,
        initial_length,
        observations,
        finalized,
        latest,
        no_animate: flags != 0,
    };
    let Some((samples, complete)) = simulate(&stream, now) else {
        return false;
    };
    let capacity = (output.len() - 16) / 16;
    if samples.len() > capacity {
        return false;
    }
    write_u64(output, 0, u64::from(complete));
    write_u64(output, 8, samples.len() as u64);
    for (index, keyframe) in samples.iter().enumerate() {
        let at = 16 + index * 16;
        write_u64(output, at, keyframe.time.to_bits());
        write_u64(output, at + 8, keyframe.count as u64);
    }
    true
}

loom_bridge::border! {
    fill telegram_rich_reveal_simulate = simulate_reveal;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn simulates_reveal_through_border() {
        let words: [u64; 10] = [
            1.0f64.to_bits(),
            0.0f64.to_bits(),
            0,
            0,
            120,
            1,
            0.8f64.to_bits(),
            120,
            0.2f64.to_bits(),
            60,
        ];
        let mut input = Vec::with_capacity(words.len() * 8);
        for word in words {
            input.extend_from_slice(&word.to_ne_bytes());
        }
        let mut out = vec![0u8; 16 + 256 * 16];
        assert!(simulate_reveal(0, &input, &mut out));
        assert_eq!(read_u64(&out, 0), 1);
        assert!(read_u64(&out, 8) > 0);
    }
}

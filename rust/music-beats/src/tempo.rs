use std::array::from_fn;

const LANES: usize = 8;
const NEAR_WHOLE: f64 = 1e-6;

pub fn place(values: &[f32], share: usize) -> f32 {
    let index = values.len() * share / 100;
    *values.to_vec().select_nth_unstable_by(index, f32::total_cmp).1
}

pub fn onsets(flux: &[f32], rate: f64) -> Vec<f32> {
    let span = (rate * 0.5) as usize;
    let mut sums = vec![0.0; flux.len() + 1];
    for (index, value) in flux.iter().enumerate() {
        sums[index + 1] = sums[index] + f64::from(*value);
    }
    let rise = |(index, value): (usize, &f32)| {
        let (from, to) = (index.saturating_sub(span), flux.len().min(index + span + 1));
        (value - ((sums[to] - sums[from]) / (to - from) as f64) as f32).max(0.0)
    };
    let onsets: Vec<f32> = flux.iter().enumerate().map(rise).collect();
    let peak = place(&onsets, 99).max(1e-6);
    onsets.into_iter().map(|onset| (onset / peak).min(1.5)).collect()
}

pub fn lag(onsets: &[f32], rate: f64) -> Option<usize> {
    let lags = (60.0 * rate / 180.0) as usize..=(60.0 * rate / 70.0) as usize;
    let (mut best, mut found) = (0.0, None);
    for first in lags.clone().step_by(LANES) {
        let mut sums = [0.0; LANES];
        let shifted = onsets.get(first..).unwrap_or_default().windows(LANES);
        let shared = shifted.len();
        for (onset, later) in onsets.iter().zip(shifted) {
            for lane in 0..LANES {
                sums[lane] += f64::from(onset * later[lane]);
            }
        }
        for (lag, mut sum) in (first..).zip(sums).take_while(|(lag, _)| lags.contains(lag) && *lag < onsets.len()) {
            for index in shared..onsets.len() - lag {
                sum += f64::from(onsets[index] * onsets[index + lag]);
            }
            let octaves = (60.0 * rate / lag as f64 / 120.0).log2();
            let score = sum * (-0.5 * octaves.powf(2.0)).exp();
            if score > best {
                (best, found) = (score, Some(lag));
            }
        }
    }
    found
}

pub fn comb(onsets: &[f32], lag: usize) -> (f64, f64) {
    let middle = lag as f64;
    let (mut best, mut found) = (-1.0, (middle, 0.0));
    let mut sums = vec![[0.0; 2]; (lag + 2).next_multiple_of(LANES)];
    let mut period = middle - 1.0;
    while period <= middle + 1.0 {
        let phases = (period * 2.0).ceil() as usize;
        for (index, sums) in sums.chunks_exact_mut(LANES).enumerate().take(phases.div_ceil(LANES * 2)) {
            let first = (index * LANES) as f64;
            let (whole, half) = (teeth(onsets, first, period), teeth(onsets, first + 0.5, period));
            for lane in 0..LANES {
                sums[lane] = [whole[lane], half[lane]];
            }
        }
        for (phase, sum) in sums.as_flattened()[..phases].iter().enumerate() {
            if *sum > best {
                (best, found) = (*sum, (period, phase as f64 * 0.5));
            }
        }
        period += 0.01;
    }
    found
}

fn teeth(onsets: &[f32], first: f64, period: f64) -> [f64; LANES] {
    let end = (onsets.len() - 1) as f64;
    let mut places: [f64; LANES] = from_fn(|lane| first + lane as f64);
    let mut sums = [0.0; LANES];
    while places[LANES - 1] < end {
        let index = places[0] as i32;
        let share = places[0] - f64::from(index);
        let row = onsets.get(index as usize..).and_then(|onsets| onsets.first_chunk::<{ LANES + 1 }>());
        let Some(row) = row.filter(|_| share > NEAR_WHOLE && share < 1.0 - NEAR_WHOLE) else {
            for lane in 0..LANES {
                sums[lane] += f64::from(between(onsets, places[lane]));
                places[lane] += period;
            }
            continue;
        };
        for lane in 0..LANES {
            let share = (places[lane] - (f64::from(index) + lane as f64)) as f32;
            sums[lane] += f64::from(row[lane] * (1.0 - share) + row[lane + 1] * share);
            places[lane] += period;
        }
    }
    for lane in 0..LANES {
        while places[lane] < end {
            sums[lane] += f64::from(between(onsets, places[lane]));
            places[lane] += period;
        }
    }
    sums
}

pub fn between(onsets: &[f32], place: f64) -> f32 {
    let index = place.floor();
    let share = (place - index) as f32;
    match onsets.get(index as usize..).and_then(|onsets| onsets.first_chunk()) {
        Some([low, high]) if index >= 0.0 => low * (1.0 - share) + high * share,
        _ => 0.0,
    }
}

pub fn strength(onsets: &[f32], place: f64) -> f32 {
    [place, place - 1.0, place + 1.0].map(|place| between(onsets, place)).into_iter().fold(0.0, f32::max).min(1.0)
}

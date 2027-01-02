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
    let cap = (lag + 2).next_multiple_of(LANES);
    let mut whole_sums = vec![0.0; cap];
    let mut half_sums = vec![0.0; cap];
    let mut places = Vec::new();
    let mut period = middle - 1.0;
    while period <= middle + 1.0 {
        let phases = (period * 2.0).ceil() as usize;
        let whole_count = phases.div_ceil(2);
        let half_count = phases / 2;
        if period > 0.0 && onsets.len() >= 2 && onsets.len() - 1 <= i32::MAX as usize && whole_count > 0 {
            whole_sums[..whole_count].fill(0.0);
            eval_comb(onsets, 0.0, period, &mut whole_sums[..whole_count], &mut places);
            if half_count > 0 {
                half_sums[..half_count].fill(0.0);
                eval_comb(onsets, 0.5, period, &mut half_sums[..half_count], &mut places);
            }
            let mut phase = 0;
            for p in 0..half_count {
                let sum = whole_sums[p];
                if sum > best {
                    (best, found) = (sum, (period, phase as f64 * 0.5));
                }
                phase += 1;
                let sum = half_sums[p];
                if sum > best {
                    (best, found) = (sum, (period, phase as f64 * 0.5));
                }
                phase += 1;
            }
            if whole_count > half_count {
                let sum = whole_sums[half_count];
                if sum > best {
                    (best, found) = (sum, (period, phase as f64 * 0.5));
                }
            }
        } else {
            let mut sums = vec![[0.0; 2]; cap];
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
        }
        period += 0.01;
    }
    found
}

fn eval_comb(onsets: &[f32], offset: f64, period: f64, sums: &mut [f64], places: &mut Vec<f64>) {
    let len = onsets.len();
    let count = sums.len();
    let end = (len - 1) as f64;
    let exact_step = (period * 4.0).fract() == 0.0 && end + period + (count as f64) < (1u64 << 50) as f64;
    let step_err = if exact_step { 0.0 } else { f64::EPSILON * (end + period + (count as f64)) * 2.0 };
    if period <= step_err {
        for (p, sum) in sums.iter_mut().enumerate() {
            let mut place = offset + p as f64;
            while place < end {
                *sum += f64::from(between(onsets, place));
                place += period;
            }
        }
        return;
    }
    let mut base = offset;
    let mut err = 0.0;
    let mut step = 0usize;
    let mut place_step = 0usize;
    let mut places_ready = false;
    while base - err < end {
        let mut fast = None;
        if base >= err && base + err < end {
            let idx_f = base.floor();
            if (base - err).floor() == idx_f && (base + err).floor() == idx_f {
                let frac = base - idx_f;
                let share = frac as f32;
                if ((frac - err) as f32).to_bits() == share.to_bits()
                    && ((frac + err) as f32).to_bits() == share.to_bits()
                {
                    let idx = idx_f as usize;
                    let avail = (len - 1).saturating_sub(idx);
                    let n = count.min(avail);
                    let n_ok = n == 0 || base + (n - 1) as f64 + err < end;
                    let tail_ok = count <= avail || base + avail as f64 - err >= end;
                    if n_ok && tail_ok {
                        fast = Some((idx, 1.0 - share, share, n));
                    }
                }
            }
        }
        if let Some((idx, inv, share, n)) = fast {
            if n > 0 {
                let src = &onsets[idx..idx + n + 1];
                let (low, high) = (&src[..n], &src[1..]);
                for ((sum, &a), &b) in sums[..n].iter_mut().zip(low).zip(high) {
                    *sum += f64::from(a * inv + b * share);
                }
            }
        } else {
            if !places_ready {
                places.clear();
                places.extend((0..count).map(|p| offset + p as f64));
                places_ready = true;
            }
            while place_step < step {
                for place in places.iter_mut() {
                    *place += period;
                }
                place_step += 1;
            }
            for (sum, &place) in sums.iter_mut().zip(places.iter()) {
                if place < end {
                    *sum += f64::from(between(onsets, place));
                }
            }
        }
        base += period;
        err += step_err;
        step += 1;
    }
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

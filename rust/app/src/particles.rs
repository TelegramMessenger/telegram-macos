use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_particles::reaction::{self, Sample};
use telegram_particles::{Burst, Confirmation, Effect, Input, SPRITES, STATES};

type KeptBurst = Mutex<Burst>;
type KeptConfirmation = Mutex<Confirmation>;

fn u64s<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    if input.len() != N * 8 {
        return None;
    }
    let chunks = input.as_chunks::<8>().0;
    Some(std::array::from_fn(|i| u64::from_le_bytes(chunks[i])))
}

fn burst_meta(burst: &Burst) -> usize {
    let count = burst.pieces().sprite.len();
    let has_first = usize::from(burst.first_step().is_some());
    let hidden = usize::from(burst.is_hidden());
    (count << 2) | (has_first << 1) | hidden
}

fn burst_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |kept: &KeptBurst| kept.lock().map(|b| burst_meta(&b)).unwrap_or(0),
        || {
            if id != 0 {
                if !input.is_empty() {
                    return None;
                }
                let kept = find::<KeptBurst>(id)?;
                let guard = kept.lock().ok()?;
                return Some(Mutex::new(guard.clone()));
            }
            let [flags, width, height, seed] = u64s::<4>(input)?;
            let effect = if flags & 1 != 0 { Effect::Strike } else { Effect::Confetti };
            let stars = flags & 2 != 0;
            let reduce_motion = flags & 4 != 0;
            Some(Mutex::new(Burst::new(
                effect,
                [f64::from_bits(width), f64::from_bits(height)],
                stars,
                reduce_motion,
                seed,
            )))
        },
    )
}

fn burst_advance(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((place, rows)) = output.split_at_mut_checked(16) else {
        return false;
    };
    let (records, []) = rows.as_chunks_mut::<72>() else {
        return false;
    };
    let Some([duration, reduce]) = u64s::<2>(input) else {
        return false;
    };
    let Some(kept) = find::<KeptBurst>(id) else {
        return false;
    };
    let Ok(mut burst) = kept.lock() else {
        return false;
    };
    if records.len() != burst.pieces().sprite.len() {
        return false;
    }
    let done = burst.advance(f64::from_bits(duration), reduce != 0);
    let pieces = burst.pieces();
    let count = pieces.sprite.len() as u32;
    let Some(records) = records.get_mut(..count as usize) else {
        return false;
    };
    let hidden = u32::from(burst.is_hidden());
    let has_first = u32::from(burst.first_step().is_some());
    place[0..4].copy_from_slice(&u32::from(done).to_le_bytes());
    place[4..8].copy_from_slice(&hidden.to_le_bytes());
    place[8..12].copy_from_slice(&count.to_le_bytes());
    place[12..16].copy_from_slice(&has_first.to_le_bytes());
    for (i, slot) in records.iter_mut().enumerate() {
        slot[0..8].copy_from_slice(&pieces.width[i].to_le_bytes());
        slot[8..16].copy_from_slice(&pieces.height[i].to_le_bytes());
        slot[16..24].copy_from_slice(&pieces.x[i].to_le_bytes());
        slot[24..32].copy_from_slice(&pieces.y[i].to_le_bytes());
        slot[32..40].copy_from_slice(&pieces.scale[i].to_le_bytes());
        slot[40..44].copy_from_slice(&u32::from(pieces.sprite[i]).to_le_bytes());
        slot[44..48].copy_from_slice(&pieces.mass[i].to_le_bytes());
        slot[48..52].copy_from_slice(&pieces.spin[i].to_le_bytes());
        slot[52..56].copy_from_slice(&pieces.velocity_x[i].to_le_bytes());
        slot[56..60].copy_from_slice(&pieces.velocity_y[i].to_le_bytes());
        slot[60..64].copy_from_slice(&pieces.rotation[i].to_le_bytes());
        slot[64..68].copy_from_slice(&pieces.opacity[i].to_le_bytes());
        slot[68..72].copy_from_slice(&0u32.to_le_bytes());
    }
    true
}

fn confirm_open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || (id == 0 && input.is_empty()).then(|| Mutex::new(Confirmation::new())))
}

fn confirm_advance(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (slots, []) = output.as_chunks_mut::<16>() else {
        return false;
    };
    if slots.len() != STATES {
        return false;
    }
    let Some([width, height, progress, steps, delta, flags]) = u64s::<6>(input) else {
        return false;
    };
    let Some(kept) = find::<KeptConfirmation>(id) else {
        return false;
    };
    let Ok(mut confirm) = kept.lock() else {
        return false;
    };
    confirm.advance(&Input {
        size: [f64::from_bits(width), f64::from_bits(height)],
        progress: f64::from_bits(progress),
        steps: steps as i64,
        delta: f64::from_bits(delta),
        reduced_motion: flags & 1 != 0,
        emitting: flags & 2 != 0,
    });
    for (dst, &[x, y, z, w]) in slots.iter_mut().zip(confirm.states()) {
        dst[0..4].copy_from_slice(&x.to_le_bytes());
        dst[4..8].copy_from_slice(&y.to_le_bytes());
        dst[8..12].copy_from_slice(&z.to_le_bytes());
        dst[12..16].copy_from_slice(&w.to_le_bytes());
    }
    true
}

fn confirm_sprites(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let (slots, []) = output.as_chunks_mut::<32>() else {
        return false;
    };
    if slots.len() != SPRITES {
        return false;
    }
    let Some(kept) = find::<KeptConfirmation>(id) else {
        return false;
    };
    let Ok(confirm) = kept.lock() else {
        return false;
    };
    for (dst, sprite) in slots.iter_mut().zip(confirm.sprites()) {
        for (chunk, &value) in dst.as_chunks_mut::<4>().0.iter_mut().zip(sprite) {
            *chunk = value.to_le_bytes();
        }
    }
    true
}

fn put_sample(sample: &Sample, output: &mut [[u8; 8]; 5]) {
    let [x, y] = sample.position;
    let [width, height] = sample.scale;
    for (slot, value) in output.iter_mut().zip([x, y, width, height, sample.opacity]) {
        *slot = value.to_le_bytes();
    }
}

fn reaction_tracks(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    loom_bridge::bytes(|| {
        if id != 0 || !input.is_empty() {
            return None;
        }
        let samples: Vec<Sample> = reaction::tracks().concat();
        let mut output = vec![[[0; 8]; 5]; samples.len()];
        for (slot, sample) in output.iter_mut().zip(&samples) {
            put_sample(sample, slot);
        }
        Some(output.as_flattened().as_flattened().to_vec())
    })
}

fn reaction_sample(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([copy, frame]) = u64s::<2>(input) else {
        return false;
    };
    let (values, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    let Ok(values) = <&mut [[u8; 8]; 5]>::try_from(values) else {
        return false;
    };
    let copy = usize::try_from(copy).ok();
    let Some(sample) = copy.and_then(|copy| reaction::sample(copy, f64::from_bits(frame))) else {
        return false;
    };
    put_sample(&sample, values);
    id == 0
}

loom_bridge::border! {
    answer telegram_particles_reaction_tracks = reaction_tracks;
}

loom_bridge::border! {
    fill telegram_particles_reaction_sample = reaction_sample;
}

loom_bridge::border! {
    answer telegram_particles_burst_open = burst_open;
    answer telegram_particles_confirm_open = confirm_open;
}

loom_bridge::border! {
    fill telegram_particles_burst_advance = burst_advance;
    fill telegram_particles_confirm_advance = confirm_advance;
    fill telegram_particles_confirm_sprites = confirm_sprites;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| answer.state == 0)
    }

    #[test]
    fn particles_border_validates_inputs_and_advances() {
        assert!(id(burst_open(0, &[0u8; 8])).is_none());
        let args: Vec<u8> = [0u64, 800.0f64.to_bits(), 600.0f64.to_bits(), 42]
            .into_iter()
            .flat_map(u64::to_le_bytes)
            .collect();
        let burst = id(burst_open(0, &args)).unwrap();
        let clone = id(burst_open(burst, &[])).unwrap();
        assert_ne!(burst, clone);
        let step: Vec<u8> = [(1.0f64 / 60.0).to_bits(), 0].into_iter().flat_map(u64::to_le_bytes).collect();
        let mut answer = vec![0u8; 16 + 150 * 72];
        assert!(!burst_advance(burst, &step, &mut answer[..16]));
        assert!(!burst_advance(burst, &step, &mut answer[..16 + 72]));
        assert!(!burst_advance(burst, &step, &mut answer[..16 + 150 * 72 - 1]));
        assert!(burst_advance(burst, &step, &mut answer));
        let count = u32::from_le_bytes(answer[8..12].try_into().unwrap()) as usize;
        assert_eq!(count, 150);
        let mut copied = vec![0u8; answer.len()];
        assert!(burst_advance(clone, &step, &mut copied));
        assert_eq!(answer, copied);

        assert!(id(confirm_open(1, &[])).is_none());
        let confirm = id(confirm_open(0, &[])).unwrap();
        let cargs: Vec<u8> = [
            300.0f64.to_bits(),
            46.0f64.to_bits(),
            0.5f64.to_bits(),
            1,
            (1.0f64 / 60.0).to_bits(),
            2,
        ]
        .into_iter()
        .flat_map(u64::to_le_bytes)
        .collect();
        let mut states = vec![0u8; STATES * 16];
        assert!(confirm_advance(confirm, &cargs, &mut states));
        let mut sprites = vec![0u8; SPRITES * 32];
        assert!(confirm_sprites(confirm, &[], &mut sprites));
        assert!(!confirm_sprites(confirm, &[], &mut sprites[..32]));
    }

    #[test]
    fn burst_advance_returns_the_status_and_every_visible_field() {
        let sizes = [[720.0, 480.0], [1.0, 1.0], [65_536.0, 65_536.0], [65_537.0, 1.0], [0.0, 0.0], [f64::NAN, 1.0]];
        let steps = [(0.0, false), (-0.01, false), (1.0 / 120.0, false), (1.0 / 60.0, false), (0.25, false),
                     (f64::NAN, false), (f64::INFINITY, false), (0.1, true), (0.1, false), (0.0, false)];
        for flags in 0u64..8 {
            for size in sizes {
                for seed in [0, 42, u64::MAX] {
                    let input = [flags, size[0].to_bits(), size[1].to_bits(), seed].map(u64::to_le_bytes).concat();
                    let handle = id(burst_open(0, &input)).unwrap();
                    let effect = if flags & 1 == 0 { Effect::Confetti } else { Effect::Strike };
                    let mut reference = Burst::new(effect, size, flags & 2 != 0, flags & 4 != 0, seed);
                    for (dt, reduce) in steps {
                        let input = [dt.to_bits(), u64::from(reduce)].map(u64::to_le_bytes).concat();
                        let mut answer = vec![0xA5; 16 + reference.pieces().sprite.len() * 72];
                        let original = answer.clone();
                        assert!(!burst_advance(handle, &input[..8], &mut answer));
                        assert_eq!(answer, original);
                        let mut extra = vec![0xA5; answer.len() + 72];
                        assert!(!burst_advance(handle, &input, &mut extra));
                        assert!(extra.iter().all(|&b| b == 0xA5));
                        assert!(burst_advance(handle, &input, &mut answer));
                        let done = reference.advance(dt, reduce);
                        let pieces = reference.pieces();
                        let status = [u32::from(done), u32::from(reference.is_hidden()), pieces.sprite.len() as u32,
                                      u32::from(reference.first_step().is_some())].map(u32::to_le_bytes).concat();
                        assert_eq!(&answer[..16], status);
                        for n in 0..pieces.sprite.len() {
                            let geometry = [pieces.width[n], pieces.height[n], pieces.x[n], pieces.y[n], pieces.scale[n]]
                                .map(f64::to_le_bytes).concat();
                            let fields = [u32::from(pieces.sprite[n]), pieces.mass[n].to_bits(), pieces.spin[n].to_bits(),
                                          pieces.velocity_x[n].to_bits(), pieces.velocity_y[n].to_bits(), pieces.rotation[n].to_bits(),
                                          pieces.opacity[n].to_bits(), 0].map(u32::to_le_bytes).concat();
                            let row = &answer[16 + n * 72..16 + (n + 1) * 72];
                            assert_eq!(&row[..40], geometry);
                            assert_eq!(&row[40..], fields);
                        }
                    }
                    assert!(loom_bridge::loom_bridge_free(handle));
                }
            }
        }
    }

    #[test]
    fn reaction_border_validates_inputs() {
        let args = |copy: u64| [copy, 12.0f64.to_bits()].map(u64::to_le_bytes).concat();
        let mut output = [0u8; 40];
        assert!(reaction_sample(0, &args(6), &mut output));
        assert!(!reaction_sample(0, &args(7), &mut output));
        assert!(!reaction_sample(1, &args(0), &mut output));
        assert!(!reaction_sample(0, &args(0)[..8], &mut output));
        assert!(!reaction_sample(0, &args(0), &mut output[..32]));
        assert!(id(reaction_tracks(1, &[])).is_none());
        assert!(id(reaction_tracks(0, &[0])).is_none());
        assert!(id(reaction_tracks(0, &[])).is_some());
    }
}

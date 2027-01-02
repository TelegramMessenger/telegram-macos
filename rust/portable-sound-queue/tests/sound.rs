use portable_sound_queue::{Render, Sound};

fn render(sound: &mut Sound, length: usize, now: f64, played: f64) -> (Vec<u8>, usize) {
    let mut bytes = vec![0xff; length];
    match sound.render(&mut bytes, now, 1.0, played) {
        Render::Filled { frames, follow } => {
            sound.finish_follow(follow, played);
            (bytes, frames)
        }
        _ => (bytes, 0),
    }
}

#[test]
fn stored_sound_is_copied_across_chunks_with_silence_in_gaps_and_after_the_end() {
    let mut sound = Sound::new(1_000, 2).unwrap();
    sound.append(&[1, 2, 3, 4, 5, 6, 7, 8, 9], 0.0);
    sound.append(&[11, 12, 13, 14], 0.01);
    assert_eq!(render(&mut sound, 6, 0.0, 0.0), (vec![1, 2, 3, 4, 5, 6], 3));
    let mut expected = vec![7, 8];
    expected.extend([0; 12]);
    expected.extend([11, 12, 13, 14]);
    expected.extend([0; 7]);
    assert_eq!(render(&mut sound, 25, 0.003, 0.003), (expected, 9));
    assert_eq!(render(&mut sound, 5, 0.012, 0.012), (vec![0; 5], 0));
}

#[test]
fn flushed_late_and_closed_sound_is_never_heard() {
    let mut sound = Sound::new(1_000, 1).unwrap();
    sound.append(&[1; 4], 0.0);
    sound.append(&[2; 4], 0.004);
    assert_eq!(render(&mut sound, 2, 0.0, 0.006), (vec![2, 2], 2));
    sound.append(&[3; 4], 0.008);
    sound.flush(1.0, 0.0);
    sound.append(&[4; 4], 2.0);
    assert_eq!(render(&mut sound, 4, 0.0, 2.0), (vec![4; 4], 4));
    sound.append(&[5; 4], 2.004);
    sound.finish_tick(3.0);
    assert!(sound.queue().has_room() && sound.queue().chunk_count() == 0);
    sound.append(&[6; 4], 3.0);
    sound.close();
    sound.append(&[7; 4], 3.0);
    assert_eq!(render(&mut sound, 4, 0.0, 3.0), (vec![0; 4], 0));
}

#[test]
fn a_sound_needs_a_rate_and_a_whole_frame() {
    assert!(Sound::new(0, 2).is_none());
    assert!(Sound::new(1_000, 0).is_none());
    let mut sound = Sound::new(1_000, 4).unwrap();
    sound.append(&[9; 3], 0.0);
    assert_eq!(render(&mut sound, 8, 0.0, 0.0), (vec![0; 8], 0));
}

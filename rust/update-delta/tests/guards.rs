

use update_delta::{BinaryPatch, PatchError};

fn old() -> Vec<u8> {
    (0..200).flat_map(|byte| [byte; 4]).collect()
}

fn offset(value: i64) -> Vec<u8> {
    let mut data = value.unsigned_abs().to_le_bytes();
    if value < 0 {
        data[7] |= 0x80;
    }
    data.to_vec()
}

fn controls_block(controls: &[(i64, i64, i64)]) -> Vec<u8> {
    controls
        .iter()
        .flat_map(|(a, b, c)| offset(*a).into_iter().chain(offset(*b)).chain(offset(*c)))
        .collect()
}

fn raw_patch(new_size: i64, controls: &[(i64, i64, i64)], diff: &[u8], extra: &[u8]) -> Vec<u8> {
    let control = controls_block(controls);
    let mut patch = b"BSDIFN40".to_vec();
    patch.extend(offset(control.len() as i64));
    patch.extend(offset(diff.len() as i64));
    patch.extend(offset(new_size));
    patch.extend(control);
    patch.extend(diff);
    patch.extend(extra);
    patch
}

fn rejected(patch: &[u8], maximum: usize) -> bool {
    let patched = match BinaryPatch::new(patch, maximum) {
        Ok(patched) => patched,
        Err(_) => return true,
    };
    let mut output = Vec::new();
    matches!(patched.apply(&old(), &mut output), Err(PatchError::Damaged))
}

#[test]
fn valid_raw_patches_apply() {
    let old = old();
    let new: Vec<u8> = (0..1000).map(|value| (value as u8).wrapping_mul(7)).collect();
    let common = old.len().min(new.len());
    let diff: Vec<u8> = (0..common).map(|index| new[index].wrapping_sub(old[index])).collect();
    let patch = raw_patch(new.len() as i64, &[(common as i64, (new.len() - common) as i64, 0)], &diff, &new[common..]);
    let patch = BinaryPatch::new(&patch, 1 << 20).unwrap();
    let mut output = Vec::new();
    patch.apply(&old, &mut output).unwrap();
    assert_eq!(output, new);
}

#[test]
fn a_patch_with_a_negative_diff_length_is_rejected() {
    let patch = raw_patch(64, &[(-16, 0, 0)], &[0x41; 4096], &[]);
    assert!(rejected(&patch, 1 << 20));
}

#[test]
fn a_patch_with_a_negative_copy_length_is_rejected() {
    let patch = raw_patch(64, &[(8, -16, 0)], &[0; 8], &[0x42; 4096]);
    assert!(rejected(&patch, 1 << 20));
}

#[test]
fn lengths_past_the_new_file_are_rejected() {
    let patch = raw_patch(16, &[(17, 0, 0)], &[0; 4096], &[]);
    assert!(rejected(&patch, 1 << 20));
    let patch = raw_patch(16, &[(8, 9, 0)], &[0; 8], &[0; 4096]);
    assert!(rejected(&patch, 1 << 20));
}

#[test]
fn an_old_offset_that_overflows_is_rejected() {
    let largest = i64::MAX;
    let patch = raw_patch(3, &[(1, 0, largest), (1, 0, largest), (1, 0, 0)], &[0; 3], &[]);
    assert!(rejected(&patch, 1 << 20));
    let patch = raw_patch(3, &[(1, 0, -largest), (1, 0, -largest), (1, 0, 0)], &[0; 3], &[]);
    assert!(rejected(&patch, 1 << 20));
}

#[test]
fn header_lengths_that_overflow_are_rejected() {
    let largest = i64::MAX;
    let mut header = b"BSDIFN40".to_vec();
    header.extend(offset(largest));
    header.extend(offset(0));
    header.extend(offset(8));
    header.extend(controls_block(&[(8, 0, 0)]));
    header.extend([0; 8]);
    assert!(rejected(&header, 1 << 20));

    let mut header = b"BSDIFN40".to_vec();
    header.extend(offset(24));
    header.extend(offset(largest - 30));
    header.extend(offset(8));
    header.extend(controls_block(&[(8, 0, 0)]));
    header.extend([0; 8]);
    assert!(rejected(&header, 1 << 20));
}
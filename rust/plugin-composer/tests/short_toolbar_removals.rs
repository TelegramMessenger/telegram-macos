#![forbid(unsafe_code)]

use telegram_plugin_composer::*;

#[test]
fn moving_buttons_between_sides_keeps_the_original_removal_order() {
    let current = [9, 2, 7, 9, 3, 11, 8, 1];
    let choices = [2, 2, 1, 7, 3, 0, 4, 8, 6, 5, 11, 9];
    for n in 0..=choices.len() {
        let expected: Vec<_> = current.iter().copied().filter(|x| !choices[..n].contains(x)).collect();
        for split in 0..=n {
            assert_eq!(removed(&current, &choices[..split], &choices[split..n]), expected);
        }
    }
}

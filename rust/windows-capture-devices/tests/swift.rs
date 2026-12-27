#![forbid(unsafe_code)]
mod common;

#[test]
fn windows_registry_capture_source() {
    for line in include_str!("swift.txt").lines() {
        let (seed, expected) = line.split_once('|').unwrap();
        assert_eq!(common::answer(seed.parse().unwrap()), expected, "seed {seed}");
    }
}

use telegram_windows_capture_devices::{
    AudioDevice, AudioFlow, Device, DirectShow, PhysicalCamera, Reference, cameras, endpoints_for_calls, output_guid,
};

const A: &str = "{12345678-ABCD-4321-ACDE-1234567890AA}";
const B: &str = "{12345678-ABCD-4321-ACDE-1234567890BB}";

#[test]
fn missing_communications_device_and_unavailable_lookup_are_different() {
    let list = [
        AudioDevice { key: A, state: 1, friendly_name: Some("Alpha"), ..Default::default() },
        AudioDevice { key: B, state: 1, friendly_name: Some("Beta"), levels: [0, 0, 1], ..Default::default() },
        AudioDevice { key: B, state: 1, friendly_name: Some("Duplicate"), ..Default::default() },
    ];
    let read = |id| endpoints_for_calls(AudioFlow::Render, &list, id, None, str::cmp, common::contains);
    let output = read(None);
    assert_eq!(output.devices.len(), 2);
    assert_eq!(output.preferred, Some(1));
    assert_eq!(read(Some("gone")).preferred, Some(0));
    assert_eq!(output_guid(&output.devices[1].id), Some(B.to_lowercase()));
    assert_eq!(output_guid(&format!("{{0.0.1.00000000}}.{A}")), None);
    assert_eq!(output_guid("{0.0.0.00000000}.bad"), None);
    assert_eq!(
        endpoints_for_calls(AudioFlow::Capture, &[], Some("gone"), None, str::cmp, common::contains).preferred,
        None
    );
}

#[test]
fn a_wave_name_can_end_inside_a_surrogate_pair() {
    let prefix = "m".repeat(30);
    let longer = format!("{prefix}🎤 USB");
    let list = [
        AudioDevice { key: A, state: 1, friendly_name: Some("Alpha"), levels: [1, 0, 0], ..Default::default() },
        AudioDevice { key: B, state: 1, friendly_name: Some(&longer), ..Default::default() },
    ];
    let wave = format!("{prefix}\u{fffd}");
    let result = endpoints_for_calls(AudioFlow::Capture, &list, None, Some(&wave), str::cmp, common::contains);
    assert_eq!(result.preferred, Some(1));
}

#[test]
fn instance_fallback_and_invalid_direct_show_keys() {
    let references = [Reference { linked: true, ..Default::default() }];
    let physical = [PhysicalCamera {
        key: "Other",
        references: &references,
        instance: Some("Café"),
        instance_description: Some("@dll;Camera"),
        ..Default::default()
    }];
    let virtuals =
        ["", "a\0b", r"a\b", "V"].map(|key| DirectShow { key, friendly_name: Some("Name"), path: Some("Cafe\u{301}") });
    let result = cameras(&physical, &virtuals, |a, b| a.id.cmp(&b.id));
    assert_eq!(result, [Device { id: "Café".into(), name: "Camera".into() }]);
}

#[test]
fn no_preference_without_a_role_level_or_default() {
    let list = [AudioDevice { key: A, state: 1, ..Default::default() }];
    let result = endpoints_for_calls(AudioFlow::Render, &list, None, None, str::cmp, common::contains);
    assert_eq!(result.preferred, None);
    assert_eq!(result.devices[0].name, A.to_lowercase());
}

#[test]
fn direct_show_keys_deduplicate_with_per_scalar_lowercasing() {
    let virtuals = ["ΟΣ", "οσ"].map(|key| DirectShow { key, friendly_name: Some("Camera"), path: None });
    let result = cameras(&[], &virtuals, |a, b| a.id.cmp(&b.id));
    assert_eq!(result, [Device { id: "οσ".into(), name: "Camera".into() }]);
}

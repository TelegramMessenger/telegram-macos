use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_windows_capture_devices::{
    AudioDevice, AudioFlow, DirectShow, PhysicalCamera, Reference, cameras_split,
    endpoints_for_calls, sample_rate as parse_sample_rate,
};

const VERSION: u8 = 1;

fn read_u32(input: &[u8], at: &mut usize) -> Option<u32> {
    let bytes = input.get(*at..(*at).checked_add(4)?)?.try_into().ok()?;
    *at += 4;
    Some(u32::from_le_bytes(bytes))
}

fn read_text<'a>(input: &'a [u8], at: &mut usize) -> Option<&'a str> {
    let length = usize::try_from(read_u32(input, at)?).ok()?;
    let end = (*at).checked_add(length)?;
    let text = std::str::from_utf8(input.get(*at..end)?).ok()?;
    *at = end;
    Some(text)
}

fn read_optional_text<'a>(input: &'a [u8], at: &mut usize) -> Option<Option<&'a str>> {
    let present = *input.get(*at)?;
    *at += 1;
    match present {
        0 => Some(None),
        1 => read_text(input, at).map(Some),
        _ => None,
    }
}

fn read_blob<'a>(input: &'a [u8], at: &mut usize) -> Option<&'a [u8]> {
    let length = usize::try_from(read_u32(input, at)?).ok()?;
    let end = (*at).checked_add(length)?;
    let bytes = input.get(*at..end)?;
    *at = end;
    Some(bytes)
}

fn write_u32(output: &mut Vec<u8>, value: u32) {
    output.extend_from_slice(&value.to_le_bytes());
}

fn write_text(output: &mut Vec<u8>, text: &str) -> Option<()> {
    write_u32(output, u32::try_from(text.len()).ok()?);
    output.extend_from_slice(text.as_bytes());
    Some(())
}

fn write_optional_text(output: &mut Vec<u8>, text: Option<&str>) -> Option<()> {
    match text {
        None => output.push(0),
        Some(text) => {
            output.push(1);
            write_text(output, text)?;
        }
    }
    Some(())
}

fn write_device_list(
    output: &mut Vec<u8>,
    devices: impl IntoIterator<Item = (String, String)>,
) -> Option<()> {
    let devices: Vec<_> = devices.into_iter().collect();
    write_u32(output, u32::try_from(devices.len()).ok()?);
    for (id, name) in devices {
        write_text(output, &id)?;
        write_text(output, &name)?;
    }
    Some(())
}

fn write_devices(
    output: &mut Vec<u8>,
    devices: impl IntoIterator<Item = (String, String)>,
    preferred: Option<&str>,
) -> Option<()> {
    write_optional_text(output, preferred)?;
    write_device_list(output, devices)
}

fn fold_case(text: &str) -> String {
    let mut folded = String::new();
    for character in text.chars() {
        match character {
            'ß' | 'ẞ' => folded.push_str("ss"),
            _ => folded.extend(character.to_lowercase()),
        }
    }
    folded
}

fn contains_ignoring_case(text: &str, needle: &str) -> bool {
    let text = fold_case(text);
    let needle = fold_case(needle);
    text.contains(needle.as_str())
}

pub fn audio(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (&version, input) = input.split_first()?;
        if version != VERSION {
            return None;
        }
        let (&flow, input) = input.split_first()?;
        let flow = match flow {
            0 => AudioFlow::Render,
            1 => AudioFlow::Capture,
            _ => return None,
        };
        let mut at = 0;
        let communications = read_optional_text(input, &mut at)?;
        let wave = read_optional_text(input, &mut at)?;
        let count = usize::try_from(read_u32(input, &mut at)?).ok()?;
        let mut rows = Vec::with_capacity(count);
        for _ in 0..count {
            let key = read_text(input, &mut at)?;
            let state = read_u32(input, &mut at)?;
            let friendly_name = read_optional_text(input, &mut at)?;
            let description = read_optional_text(input, &mut at)?;
            let adapter = read_optional_text(input, &mut at)?;
            let roles = [
                read_blob(input, &mut at)?,
                read_blob(input, &mut at)?,
                read_blob(input, &mut at)?,
            ];
            let levels = [
                read_u32(input, &mut at)?,
                read_u32(input, &mut at)?,
                read_u32(input, &mut at)?,
            ];
            rows.push(AudioDevice {
                key,
                state,
                friendly_name,
                description,
                adapter,
                roles,
                levels,
            });
        }
        if at != input.len() {
            return None;
        }
        let result = endpoints_for_calls(
            flow,
            &rows,
            communications,
            wave,
            |left, right| {
                fold_case(left)
                    .cmp(&fold_case(right))
                    .then_with(|| left.cmp(right))
            },
            contains_ignoring_case,
        );
        let preferred = result
            .preferred
            .and_then(|i| result.devices.get(i))
            .map(|d| d.id.clone());
        let mut output = Vec::new();
        write_devices(
            &mut output,
            result.devices.into_iter().map(|d| (d.id, d.name)),
            preferred.as_deref(),
        )?;
        Some(output)
    })
}

pub fn cameras(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (&version, input) = input.split_first()?;
        if version != VERSION {
            return None;
        }
        let mut at = 0;
        let physical_count = usize::try_from(read_u32(input, &mut at)?).ok()?;
        let mut physical_storage = Vec::with_capacity(physical_count);
        for _ in 0..physical_count {
            let key = read_text(input, &mut at)?;
            let instance = read_optional_text(input, &mut at)?;
            let references_count = usize::try_from(read_u32(input, &mut at)?).ok()?;
            let mut references = Vec::with_capacity(references_count);
            for _ in 0..references_count {
                let linked = *input.get(at)? != 0;
                at += 1;
                let friendly_name = read_optional_text(input, &mut at)?;
                let parameter_name = read_optional_text(input, &mut at)?;
                references.push(Reference {
                    linked,
                    friendly_name,
                    parameter_name,
                });
            }
            let friendly_name = read_optional_text(input, &mut at)?;
            let instance_name = read_optional_text(input, &mut at)?;
            let instance_description = read_optional_text(input, &mut at)?;
            physical_storage.push((
                key,
                instance,
                references,
                friendly_name,
                instance_name,
                instance_description,
            ));
        }
        let virtual_count = usize::try_from(read_u32(input, &mut at)?).ok()?;
        let mut virtual_storage = Vec::with_capacity(virtual_count);
        for _ in 0..virtual_count {
            let key = read_text(input, &mut at)?;
            let friendly_name = read_optional_text(input, &mut at)?;
            let path = read_optional_text(input, &mut at)?;
            virtual_storage.push((key, friendly_name, path));
        }
        if at != input.len() {
            return None;
        }
        let physical: Vec<_> = physical_storage
            .iter()
            .map(
                |(
                    key,
                    instance,
                    references,
                    friendly_name,
                    instance_name,
                    instance_description,
                )| PhysicalCamera {
                    key,
                    instance: *instance,
                    references,
                    friendly_name: *friendly_name,
                    instance_name: *instance_name,
                    instance_description: *instance_description,
                },
            )
            .collect();
        let virtuals: Vec<_> = virtual_storage
            .iter()
            .map(|(key, friendly_name, path)| DirectShow {
                key,
                friendly_name: *friendly_name,
                path: *path,
            })
            .collect();
        let (physical, virtuals) = cameras_split(&physical, &virtuals, |a, b| {
            a.name.cmp(&b.name).then_with(|| a.id.cmp(&b.id))
        });
        let mut output = Vec::new();
        write_optional_text(&mut output, None)?;
        write_device_list(&mut output, physical.into_iter().map(|d| (d.id, d.name)))?;
        write_device_list(&mut output, virtuals.into_iter().map(|d| (d.id, d.name)))?;
        Some(output)
    })
}

pub fn sample_rate(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| parse_sample_rate(input).map(|rate| rate.to_le_bytes().to_vec()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn malformed_payloads_are_refused() {
        assert_ne!(audio(0, &[VERSION, 0]).state, 0);
        assert_ne!(cameras(0, &[VERSION, 0]).state, 0);
        assert_ne!(sample_rate(0, &[0; 15]).state, 0);
    }

    #[test]
    fn case_insensitive_device_name_matching_expands_sharp_s() {
        assert!(contains_ignoring_case("Straße", "STRASSE"));
        assert!(contains_ignoring_case("STRASSE", "Straße"));
    }
}

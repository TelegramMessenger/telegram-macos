#![forbid(unsafe_code)]

fn keys<'a>(input: &mut &'a [u8]) -> Option<&'a [[u8; 4]]> {
    let (count, data) = input.split_first_chunk::<4>()?;
    let length = (u32::from_le_bytes(*count) as usize).checked_mul(4)?;
    let (keys, rest) = data.split_at_checked(length)?;
    *input = rest;
    Some(keys.as_chunks().0)
}

const NO_ACTION: u8 = 0;
const EDITABLE: u8 = 2;
const DISABLE: u8 = 0;
const PARSED: u8 = 2;
const COMMAND: u8 = 3;

pub(crate) fn resolve(input: &[u8]) -> Option<Vec<u8>> {
    let (&loaded @ 0..=1, data) = input.split_first()? else {
        return None;
    };
    let (count, mut edits) = data.split_first_chunk::<4>()?;
    let overrides = u32::from_le_bytes(*count) as usize;
    let reserved = keys(&mut edits)?;
    let mut accepted = Vec::new();
    while !edits.is_empty() {
        let [named @ 0..=1, action @ 0..=2, kind @ 0..=3, rest @ ..] = edits else {
            return None;
        };
        let (key, rest) = rest.split_first_chunk::<4>()?;
        edits = rest;
        let defaults = keys(&mut edits)?;
        let custom = accepted.len() >= overrides;
        let allowed = *kind == COMMAND && !reserved.contains(key);
        let bind = if loaded == 0 {
            custom && *kind >= PARSED
        } else if custom {
            *named == 1 && *action == NO_ACTION && allowed
        } else if *kind == DISABLE {
            *action == EDITABLE && !defaults.is_empty()
        } else {
            *action == EDITABLE && allowed && defaults != [*key]
        };
        accepted.push(u8::from(bind));
    }
    (accepted.len() >= overrides).then_some(accepted)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn batch(loaded: u8, overrides: u32) -> Vec<u8> {
        let mut input = vec![loaded];
        input.extend(overrides.to_le_bytes());
        input.extend(1u32.to_le_bytes());
        input.extend(5u32.to_le_bytes());
        input
    }

    fn edit(input: &mut Vec<u8>, named: u8, action: u8, kind: u8, defaults: &[u32], key: u32) {
        input.extend([named, action, kind]);
        input.extend(key.to_le_bytes());
        input.extend((defaults.len() as u32).to_le_bytes());
        input.extend(defaults.iter().flat_map(|key| key.to_le_bytes()));
    }

    #[test]
    fn only_changes_to_editable_defaults_are_kept() {
        let mut input = batch(1, 9);
        edit(&mut input, 1, EDITABLE, COMMAND, &[1], 2);
        edit(&mut input, 1, EDITABLE, COMMAND, &[1], 1);
        edit(&mut input, 1, EDITABLE, COMMAND, &[1, 2], 1);
        edit(&mut input, 1, EDITABLE, DISABLE, &[1], 0);
        edit(&mut input, 1, EDITABLE, DISABLE, &[], 0);
        edit(&mut input, 1, EDITABLE, PARSED, &[1], 2);
        edit(&mut input, 1, EDITABLE, COMMAND, &[1], 5);
        edit(&mut input, 1, NO_ACTION, COMMAND, &[], 2);
        edit(&mut input, 1, 1, COMMAND, &[1], 2);
        assert_eq!(resolve(&input), Some(vec![1, 0, 1, 1, 0, 0, 0, 0, 0]));
        for end in 0..input.len() {
            assert_eq!(resolve(&input[..end]), None);
        }
        input.push(0);
        assert_eq!(resolve(&input), None);
    }

    #[test]
    fn custom_commands_do_not_shadow_actions_or_reserved_keys() {
        let mut input = batch(1, 1);
        edit(&mut input, 1, EDITABLE, COMMAND, &[1], 2);
        edit(&mut input, 1, EDITABLE, COMMAND, &[1], 2);
        edit(&mut input, 1, NO_ACTION, COMMAND, &[], 2);
        edit(&mut input, 0, NO_ACTION, COMMAND, &[], 2);
        edit(&mut input, 1, NO_ACTION, COMMAND, &[], 5);
        edit(&mut input, 1, NO_ACTION, PARSED, &[], 1);
        edit(&mut input, 1, NO_ACTION, DISABLE, &[], 0);
        edit(&mut input, 1, NO_ACTION, 1, &[], 0);
        assert_eq!(resolve(&input), Some(vec![1, 0, 1, 0, 0, 0, 0, 0]));
    }

    #[test]
    fn without_actions_only_parseable_custom_bindings_take_effect() {
        let mut input = batch(0, 1);
        edit(&mut input, 1, NO_ACTION, COMMAND, &[], 1);
        edit(&mut input, 0, NO_ACTION, PARSED, &[], 1);
        edit(&mut input, 1, NO_ACTION, COMMAND, &[], 5);
        edit(&mut input, 1, NO_ACTION, 1, &[], 0);
        assert_eq!(resolve(&input), Some(vec![0, 1, 1, 0]));
    }
}

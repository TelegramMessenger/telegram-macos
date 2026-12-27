#![forbid(unsafe_code)]

#[path = "../tests/common/mod.rs"]
mod common;

use telegram_widget_engine_messages::Input;

fn read<'a>(data: &mut &'a [u8]) -> Option<&'a [u8]> {
    let n = u32::from_le_bytes(data.split_off(..4).unwrap().try_into().unwrap());
    (n != u32::MAX).then(|| data.split_off(..n as usize).unwrap())
}

fn fields(bytes: &[u8]) -> Option<Vec<u8>> {
    let mut value = Input::decode(bytes)?;
    match &mut value {
        Input::Theme(_, map) => map.sort_unstable(),
        Input::Start { config, .. } => {
            config.features.sort_unstable();
            config.theme_parameters.sort_unstable();
            config.local_storage.sort_unstable();
            config.session_storage.sort_unstable();
        }
        _ => {}
    }
    value.encode()
}

fn main() {
    let bytes = std::fs::read(std::env::args_os().nth(1).unwrap()).unwrap();
    let mut data = &bytes[..];
    let (mut count, mut errors, mut accepted) = (0, 0, 0);
    while !data.is_empty() {
        let kind = u16::from(*data.split_off_first().unwrap());
        let body = read(&mut data).unwrap();
        let expected = read(&mut data);
        let actual = common::round_trip(kind, body);
        let same = match (expected, actual.as_deref()) {
            (Some(wire), Some(result)) => {
                accepted += 1;
                let values = result == wire || (kind == 0 && fields(result) == fields(wire));
                values && common::round_trip(kind, wire).as_deref() == Some(wire)
            }
            (None, None) => true,
            _ => false,
        };
        if !same {
            errors += 1;
            if errors <= 3 {
                eprintln!("case {count}, kind {kind}, {} bytes", body.len());
            }
        }
        count += 1;
    }
    println!("{count} cases, {accepted} accepted, {errors} differences");
    assert_eq!(count, 200000);
    assert_eq!(errors, 0);
}

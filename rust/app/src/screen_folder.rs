use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_compiler::command::driver::Profile;
use loom_runtime::{binary::DecodeProfile, document::decode};
use std::path::Path;

loom_bridge::border! {
    answer telegram_build_screens = build;
}

fn run(input: &str) -> Result<String, String> {
    let [source, output, cache, identity, modules, prelude, catalog] =
        input.splitn(7, '\0').collect::<Vec<_>>()[..]
    else {
        return Err("invalid screen build arguments".into());
    };
    let profile = Profile::for_folder(prelude, catalog.as_bytes(), Path::new(modules))
        .map_err(|e| e.to_string())?;
    let result = profile.build_folder(
        Path::new(source),
        Path::new(output),
        Path::new(cache),
        identity,
        |data| {
            decode(data, DecodeProfile::Bundled)
                .map(|_| ())
                .map_err(|e| format!("does not decode with the bundled limits (maxDepth 128): {e}"))
        },
    );
    if !result.errors.is_empty() {
        return Err(result.errors.join("\n"));
    }
    let files = if result.compiled.is_empty() {
        String::new()
    } else {
        format!(": {}", result.compiled.join(", "))
    };
    Ok(format!(
        "{source}: compiled {} of {} Loom sources{files}",
        result.compiled.len(),
        result.sources
    ))
}

pub fn build(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = std::str::from_utf8(input).ok()?;
        let result = std::thread::scope(|scope| {
            std::thread::Builder::new()
                .stack_size(16 << 20)
                .spawn_scoped(scope, || run(text))
                .ok()?
                .join()
                .ok()
        })?;
        let mut data = vec![u8::from(result.is_ok())];
        data.extend_from_slice(result.unwrap_or_else(|e| e).as_bytes());
        Some(data)
    })
}

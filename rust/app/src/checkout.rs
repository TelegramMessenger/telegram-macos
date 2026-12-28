use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_compiler::{
    ModuleSource, Options, Prelude, Trust, compile_with_source_map,
    libraries::{Libraries, Library},
};
use std::{cell::RefCell, collections::HashMap, str};

loom_bridge::border! {
    answer telegram_compile_checkout = checkout;
}

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn field(&mut self) -> Option<&'a [u8]> {
        let (size, rest) = self.0.split_first_chunk()?;
        let (value, rest) = rest.split_at_checked(u32::from_le_bytes(*size) as usize)?;
        self.0 = rest;
        Some(value)
    }

    fn text(&mut self) -> Option<&'a str> {
        str::from_utf8(self.field()?).ok()
    }
}

fn run(mut input: Input<'_>) -> Option<Vec<u8>> {
    let mut libraries = Libraries::standard();
    loop {
        let field = input.field()?;
        if field.is_empty() {
            break;
        }
        libraries.declare(Library::from_manifest(field).ok()?);
    }
    let source = input.text()?;
    let source_id = input.text()?;
    let prelude = match Prelude::parse(input.text()?) {
        Ok(p) => p,
        Err(e) => return Some(format!("\0{e}").into_bytes()),
    };
    let mut modules = HashMap::new();
    while !input.0.is_empty() {
        let key = (input.text()?, input.text()?);
        modules.insert(key, (input.text()?, input.text()?));
    }
    let missing = RefCell::new(None);
    let resolve = |path: &str, importer: Option<&str>| {
        let importer = importer.unwrap_or_default();
        if let Some(&(id, text)) = modules.get(&(path, importer)) {
            return Ok(ModuleSource { id: id.into(), text: text.into() });
        }
        missing.replace(Some(format!("\x02{path}\0{importer}").into_bytes()));
        Err("module not supplied".into())
    };
    let options = Options {
        trust: Trust::App,
        source_id: Some(source_id),
        prelude: Some(&prelude),
        libraries: &libraries,
        resolver: Some(&resolve),
        lints: false,
        pixels: false,
    };
    let result = compile_with_source_map(source, &options, None, false);
    if let Some(request) = missing.into_inner() {
        return Some(request);
    }
    match result {
        Ok((result, _)) => {
            let mut answer = vec![1];
            answer.extend(result.document.encoded().ok()?);
            Some(answer)
        }
        Err(e) => Some(format!("\0{}:{e}", e.file.as_deref().unwrap_or(source_id)).into_bytes()),
    }
}

pub fn checkout(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| run(Input(input)))
}

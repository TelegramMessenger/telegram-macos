use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use loom_compiler::command::driver::Profile;
use loom_runtime::{binary::DecodeProfile, document::decode};
use std::path::Path;
use std::sync::mpsc::{SyncSender, sync_channel};

const STACK_SIZE: usize = 16 << 20;

loom_bridge::border! {
    answer telegram_screen_compiler_open = open;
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
    folder(&profile, [source, output, cache], identity)
}

fn folder(
    profile: &Profile,
    [source, output, cache]: [&str; 3],
    identity: &str,
) -> Result<String, String> {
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

struct Request {
    paths: [String; 3],
    reply: SyncSender<Result<String, String>>,
}

struct Compiler {
    sender: Option<SyncSender<Request>>,
    worker: Option<std::thread::JoinHandle<()>>,
}

impl Drop for Compiler {
    fn drop(&mut self) {
        self.sender = None;
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

impl Compiler {
    fn start(settings: &str) -> Option<Self> {
        let [identity, modules, prelude, catalog]: [String; 4] = settings
            .splitn(4, '\0')
            .map(str::to_owned)
            .collect::<Vec<_>>()
            .try_into()
            .ok()?;
        let (send, requests) = sync_channel::<Request>(0);
        let worker = std::thread::Builder::new()
            .stack_size(STACK_SIZE)
            .spawn(move || {
                let profile =
                    Profile::for_folder(&prelude, catalog.as_bytes(), Path::new(&modules));
                drop((prelude, catalog));
                for request in requests {
                    let result = match &profile {
                        Ok(profile) => folder(
                            profile,
                            request.paths.each_ref().map(String::as_str),
                            &identity,
                        ),
                        Err(error) => Err(error.to_string()),
                    };
                    let _ = request.reply.send(result);
                }
            })
            .ok()?;
        Some(Self {
            sender: Some(send),
            worker: Some(worker),
        })
    }

    fn compile(&self, paths: &str) -> Option<Result<String, String>> {
        let mut fields = paths.split('\0');
        let paths = [fields.next()?, fields.next()?, fields.next()?];
        if fields.next().is_some() {
            return None;
        }
        let (reply, result) = sync_channel(0);
        self.sender
            .as_ref()?
            .send(Request {
                paths: paths.map(str::to_owned),
                reply,
            })
            .ok()?;
        result.recv().ok()
    }
}

pub fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || Compiler::start(std::str::from_utf8(input).ok()?))
}

pub fn build(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = std::str::from_utf8(input).ok()?;
        let result = if id == 0 {
            std::thread::scope(|scope| {
                std::thread::Builder::new()
                    .stack_size(STACK_SIZE)
                    .spawn_scoped(scope, || run(text))
                    .ok()?
                    .join()
                    .ok()
            })?
        } else {
            find::<Compiler>(id)?.compile(text)?
        };
        let mut data = vec![u8::from(result.is_ok())];
        data.extend_from_slice(result.unwrap_or_else(|e| e).as_bytes());
        Some(data)
    })
}

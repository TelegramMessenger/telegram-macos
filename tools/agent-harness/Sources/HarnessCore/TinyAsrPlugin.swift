import Foundation

extension HarnessPlugins {
    public static let tinyasrId = "tinyasr"
    public static let tinyasrPort: UInt32 = 8644
    public static let tinyasrCommit = "0720d4ab42eefc75db66b26bc829ef3e512c1739"
    public static let tinyasrModels = "en-ru-uk"
    public static let tinyasrRepository = "https://github.com/dkaraush/tinyasr.git"

    public static func tinyasr(latest: Bool = false) -> HarnessPlugin {
        let sources = "/opt/tinyasr/service-source"
        let settings = [
            "COMMIT=\(latest ? "latest" : tinyasrCommit)",
            "PINNED=\(latest ? 0 : 1)",
            "MODELS=\"\(tinyasrModels)\"",
            "PORT=\(tinyasrPort)",
            "SMOKE_PORT=\(tinyasrPort + 1)",
            "REPO=\(tinyasrRepository)",
            "SOURCES=\(sources)",
            "MEMORY_MAX=1200M",
            "SHA256S='\(tinyasrChecksums)'",
            "rm -rf \(sources)",
            "mkdir -p \(sources)/service/src || fail \"service folder\"",
            "cat > \(sources)/service/Cargo.toml <<'HARNESS_TINYASR_CARGO'",
            tinyasrManifest,
            "HARNESS_TINYASR_CARGO",
            "cat > \(sources)/service/src/main.rs <<'HARNESS_TINYASR_MAIN'",
            tinyasrService,
            "HARNESS_TINYASR_MAIN"
        ]
        return HarnessPlugin(
            id: tinyasrId,
            name: "tinyasr",
            summary: "Sharper dictation in Russian and Ukrainian.", //TODOLANG
            detail: "Builds the tinyasr speech recognizer from its source inside the VM. Dictation in Russian and Ukrainian then goes through it, live as you speak, while the agent is running, and falls back to this Mac's own recognizer when it can't answer. The project has no licence yet, so Dictator doesn't ship it: its code and models are fetched from GitHub onto this Mac when you install it.", //TODOLANG
            capability: "dictation",
            symbol: "waveform.badge.mic",
            downloadMB: 220,
            version: 1,
            minimumMemoryMB: 4096,
            installScript: settings.joined(separator: "\n") + "\n" + tinyasrInstall
        )
    }

    static let tinyasrChecksums = """
    817c269fca4289ccdd921b5b1178be289e695888cdb0107e65dab3099028f6a1  Cargo.toml
    e82fcc568cc44a6afea259f681dae5c0faa4562ea0f525a845a3778921ef5d19  src/compat.rs
    0806d36476193a13b528adaf0ca60de4d0172f5a3eb179885649b275586b19d7  src/fbank.rs
    182e7d8da1aadcb5c33d4d367e5ad0ad722dc05ce47466cea30f09fdabaaecf4  src/ffi.rs
    3f81255c327d6b3cf379ad07be4886dec73c12380f0afb27efc2b9e53b65096b  src/file.rs
    b2be467ed616b5c3b7eb60493a76cf858bc955418ddbb4bcabcd73c37dc5eee5  src/kernels.rs
    4053baed6b0544780c156f03e3f409623b3398f941583e7c13990173e78123c7  src/lib.rs
    daa05871adeecd7c2ea63c040033496991eaec418b5d68b78751512602d9d0aa  src/model.rs
    33009222938f7172063f71c39ee6827112b08f41ca6ffc5d94676c7a70f597e7  src/no_std_runtime.rs
    4f64fee32bdf940419dc63187997431488264db5eae32f241d20c757b6724dc1  src/onnx.rs
    dced4d7b2a9cbb0d38e95b8ae6863ba2e6315adaf4df1924855576e08010ddff  src/session.rs
    7e49f9181708a5d11ea0ed44cd72bad7faf4700ba38b3a197e675afae54530de  src/text.rs
    49eecbf6177da165cdc38eef0699b9afad5da723363875d8de06f73db0618247  src/vad.rs
    98d3abe71079ee4362ec616306937c6b06142e060aad32554ab7fa59a76d8e71  models/en-es-it-pt.tzf
    9611cbc97a151a205038d7dbb8062d1ad0c7844084706cd4eed804db2305422b  models/en-fa.tzf
    3316a3f320c1335b88b9e6707e954b1a3ec184cb8b24d55f14cbe6ab2dd467ed  models/en-ru-uk.tzf
    167e9a0e9ad389e6688bf7ac554d73c7e0c345c8df71b9c16fdf98d01748a563  models/en-ru-uz.tzf
    1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3  models/silero_vad.onnx
    """

    static let tinyasrManifest = #"""
    [package]
    name = "tinyasr-service"
    version = "0.1.0"
    edition = "2021"

    [[bin]]
    name = "tinyasr-service"
    path = "src/main.rs"

    [dependencies]
    tinyasr = { path = "../repo" }

    [profile.release]
    opt-level = 3
    lto = "thin"
    codegen-units = 1
    panic = "unwind"
    """#

    static let tinyasrInstall = #"""
    ROOT=/opt/tinyasr
    STAGE="$ROOT/stage"
    VAD=silero_vad.onnx

    for name in $MODELS; do case "$name" in *[!a-z-]*) fail "bad model name $name" ;; esac; done

    report "plugin tinyasr: installing the Rust toolchain"
    export DEBIAN_FRONTEND=noninteractive
    apt-get install -y --no-install-recommends cargo git ca-certificates socat >>"$LOG" 2>&1 || fail "apt packages"
    if [ "$COMMIT" = latest ]; then
      report "plugin tinyasr: looking for the latest version"
      COMMIT=$(git ls-remote "$REPO" HEAD 2>>"$LOG" | awk 'NR == 1 {print $1}')
      [ -n "$COMMIT" ] || fail "couldn't find the latest version"
    fi
    case "$COMMIT" in *[!0-9a-f]*|"") fail "the commit must be a full hash" ;; esac
    [ "${#COMMIT}" = 40 ] || fail "the commit must be a full hash"
    BUILD="$ROOT/builds/$COMMIT"
    rust=$(rustc --version 2>/dev/null | awk '{print $2}')
    major=${rust%%.*}; rest=${rust#*.}; minor=${rest%%.*}
    { [ "${major:-0}" -gt 1 ] || { [ "${major:-0}" = 1 ] && [ "${minor:-0}" -ge 85 ]; }; } || fail "rustc ${rust:-missing} is older than 1.85"
    command -v cc >/dev/null 2>&1 || fail "no linker"

    report "plugin tinyasr: fetching commit $COMMIT"
    rm -rf "$STAGE"
    mkdir -p "$STAGE/fetch" "$ROOT/builds" || fail "stage folder"
    patterns="/Cargo.toml /src/ /models/$VAD"
    for name in $MODELS; do patterns="$patterns /models/$name.tzf"; done
    (
      cd "$STAGE/fetch" || exit 1
      git init -q . || exit 1
      git remote add origin "$REPO" || exit 1
      git sparse-checkout set --no-cone $patterns || exit 1
      git -c protocol.version=2 fetch -q --depth 1 --filter=blob:none origin "$COMMIT" || exit 1
      git checkout -q --detach FETCH_HEAD || exit 1
      [ "$(git rev-parse HEAD)" = "$COMMIT" ] || exit 1
    ) >>"$LOG" 2>&1 || fail "fetch of $COMMIT"

    report "plugin tinyasr: checking the files"
    cd "$STAGE/fetch" || fail "stage folder"
    [ -z "$(find . -path ./.git -prune -o \( -type l -o -name build.rs -o -name .cargo -o -name Cargo.lock \) -print)" ] || fail "unexpected file in the source"
    [ -z "$(find src -type f ! -name '*.rs')" ] || fail "unexpected file in src"
    wanted="Cargo.toml $(find src -type f -name '*.rs' | sort) models/$VAD"
    for name in $MODELS; do wanted="$wanted models/$name.tzf"; done
    for path in $wanted; do
      [ -f "$path" ] || fail "missing $path"
      if [ "$PINNED" = 1 ]; then
        expected=$(printf '%s\n' "$SHA256S" | awk -v p="$path" '$2 == p {print $1}')
        [ -n "$expected" ] || fail "no checksum for $path"
        [ "$(sha256sum "$path" | awk '{print $1}')" = "$expected" ] || fail "checksum of $path"
      fi
    done
    if grep -Eq '^[[:space:]]*(build|links|proc-macro)[[:space:]]*=|^[[:space:]]*\[(build-dependencies|dev-dependencies|workspace|patch|replace|target|dependencies\.)|^[[:space:]]*dependencies\.' Cargo.toml; then fail "Cargo.toml has a build script or extra sections"; fi
    deps=$(awk '/^\[/{inside = ($0 ~ /^\[dependencies\]/)} inside && !/^\[/ && !/^[[:space:]]*(#|$)/' Cargo.toml)
    [ -z "$deps" ] || fail "tinyasr has dependencies now"

    report "plugin tinyasr: building"
    rm -rf "$STAGE/tree"
    mkdir -p "$STAGE/tree/tinyasr" "$STAGE/tree/models" "$STAGE/home" "$STAGE/target" || fail "build folder"
    cp Cargo.toml "$STAGE/tree/tinyasr/" && cp -R src "$STAGE/tree/tinyasr/" || fail "copy source"
    cp "models/$VAD" "$STAGE/tree/models/" || fail "copy models"
    for name in $MODELS; do cp "models/$name.tzf" "$STAGE/tree/models/" || fail "copy models"; done
    cp -R "$SOURCES/service" "$STAGE/tree/service" || fail "service source"
    sed -i 's#path = "../repo"#path = "../tinyasr"#' "$STAGE/tree/service/Cargo.toml"
    chown -R nobody:nogroup "$STAGE/tree" "$STAGE/home" "$STAGE/target" || fail "build folder owner"
    build() { runuser -u nobody -- env HOME="$STAGE/home" CARGO_HOME="$STAGE/home/cargo" CARGO_NET_OFFLINE=true cargo "$@" --manifest-path "$STAGE/tree/service/Cargo.toml"; }
    build generate-lockfile --offline >>"$LOG" 2>&1 || fail "lock file"
    lock="$STAGE/tree/service/Cargo.lock"
    [ "$(grep -c '^\[\[package\]\]' "$lock")" = 2 ] && ! grep -Eq '^(source|checksum) = ' "$lock" || fail "the build wants extra packages"
    build build --release --offline --locked --target-dir "$STAGE/target" >>"$LOG" 2>&1 || fail "this version didn't build"
    mkdir -p "$STAGE/tree/bin" && cp "$STAGE/target/release/tinyasr-service" "$STAGE/tree/bin/" || fail "binary"
    printf 'TINYASR_COMMIT=%s\n' "$COMMIT" > "$STAGE/tree/env"
    ( cd "$STAGE/fetch" && sha256sum $wanted ) > "$STAGE/tree/SHA256SUMS"
    rm -rf "$STAGE/tree/service/target"
    chown -R root:root "$STAGE/tree" && chmod -R a+rX,go-w "$STAGE/tree" || fail "permissions"

    report "plugin tinyasr: testing the new build"
    NEW="$STAGE/tree"
    answer=$(runuser -u nobody -- "$NEW/bin/tinyasr-service" --check --models "$NEW/models" --commit "$COMMIT" 2>>"$LOG") || fail "the new build failed its model check"
    case "$answer" in *'"ok":true'*) ;; *) fail "the new build failed its model check" ;; esac
    for name in $MODELS; do case "$answer" in *"\"$name\""*) ;; *) fail "model $name did not load" ;; esac; done
    runuser -u nobody -- "$NEW/bin/tinyasr-service" --port "$SMOKE_PORT" --models "$NEW/models" --commit "$COMMIT" >>"$LOG" 2>&1 &
    smoke=$!
    ok=0
    for attempt in $(seq 1 50); do
      if answer=$(printf '{"op":"info"}\n' | socat -t 5 - "TCP:127.0.0.1:$SMOKE_PORT" 2>/dev/null); then
        case "$answer" in *'"ok":true'*"\"commit\":\"$COMMIT\""*) ok=1; break ;; esac
      fi
      sleep 0.2
    done
    first=${MODELS%% *}
    lang=${first%%-*}
    if [ "$ok" = 1 ]; then
      answer=$( { printf '{"op":"transcribe","lang":"%s"}\n' "$lang"; head -c 128000 /dev/zero; printf '\255\336\300\177'; } | socat -t 20 - "TCP:127.0.0.1:$SMOKE_PORT" 2>/dev/null | tail -n 1)
      case "$answer" in '{"final":'*) ;; *) ok=0 ;; esac
    fi
    kill "$smoke" 2>/dev/null; wait "$smoke" 2>/dev/null
    [ "$ok" = 1 ] || fail "the new build did not answer on its socket"

    report "plugin tinyasr: switching to $COMMIT"
    old=$(readlink "$ROOT/current" 2>/dev/null || true)
    [ "${old:-}" = "builds/$COMMIT" ] && systemctl stop harness-tinyasr.service 2>/dev/null
    rm -rf "$BUILD"
    mv "$STAGE/tree" "$BUILD" || fail "move the build"
    cat > /etc/systemd/system/harness-tinyasr.service <<HARNESS_UNIT
    [Unit]
    Description=Agent harness tinyasr dictation service
    StartLimitIntervalSec=300
    StartLimitBurst=5
    [Service]
    User=nobody
    EnvironmentFile=$ROOT/current/env
    ExecStart=$ROOT/current/bin/tinyasr-service --port $PORT --models $ROOT/current/models --commit \${TINYASR_COMMIT}
    MemoryMax=$MEMORY_MAX
    Restart=on-failure
    RestartSec=2
    NoNewPrivileges=yes
    ProtectSystem=strict
    ProtectHome=yes
    PrivateTmp=yes
    PrivateDevices=yes
    IPAddressDeny=any
    IPAddressAllow=localhost
    [Install]
    WantedBy=multi-user.target
    HARNESS_UNIT
    cat > /etc/systemd/system/harness-tinyasr-listener.service <<HARNESS_UNIT
    [Unit]
    Description=Expose tinyasr to the host over vsock
    [Service]
    ExecStartPre=-/sbin/modprobe vmw_vsock_virtio_transport
    ExecStart=/usr/bin/socat -t 30 VSOCK-LISTEN:$PORT,reuseaddr,fork TCP:127.0.0.1:$PORT
    Restart=always
    RestartSec=1
    [Install]
    WantedBy=multi-user.target
    HARNESS_UNIT
    [ -n "${old:-}" ] && [ "$old" != "builds/$COMMIT" ] && ln -sfn "$old" "$ROOT/previous"
    ln -sfn "builds/$COMMIT" "$ROOT/current.new" && mv -T "$ROOT/current.new" "$ROOT/current" || fail "switch"
    systemctl daemon-reload
    systemctl enable harness-tinyasr.service harness-tinyasr-listener.service >>"$LOG" 2>&1 || fail "enable services"
    systemctl restart harness-tinyasr.service harness-tinyasr-listener.service >>"$LOG" 2>&1
    ready=0
    for attempt in $(seq 1 30); do
      answer=$(printf '{"op":"info"}\n' | socat -t 5 - "TCP:127.0.0.1:$PORT" 2>/dev/null)
      case "$answer" in *"\"commit\":\"$COMMIT\""*) ready=1; break ;; esac
      sleep 1
    done
    if [ "$ready" != 1 ]; then
      journalctl -u harness-tinyasr.service -n 30 --no-pager >>"$LOG"
      if [ -n "${old:-}" ] && [ "$old" != "builds/$COMMIT" ]; then
        ln -sfn "$old" "$ROOT/current.new" && mv -T "$ROOT/current.new" "$ROOT/current"
        systemctl restart harness-tinyasr.service >>"$LOG" 2>&1
        fail "the new build did not start; went back to ${old#builds/}"
      fi
      fail "tinyasr service did not start"
    fi
    keep="builds/$COMMIT"
    previous=$(readlink "$ROOT/previous" 2>/dev/null || true)
    for folder in "$ROOT"/builds/*; do
      case "builds/${folder##*/}" in "$keep"|"${previous:-none}") ;; *) rm -rf "$folder" ;; esac
    done
    rm -rf "$STAGE"
    report "plugin tinyasr: dictation service ready at $COMMIT"
    """#

    static let tinyasrService = #"""
    use std::collections::BTreeMap;
    use std::fs;
    use std::io::{BufRead, BufReader, ErrorKind, Read, Write};
    use std::net::{Shutdown, TcpListener, TcpStream};
    use std::panic::{catch_unwind, AssertUnwindSafe};
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::{Duration, Instant, SystemTime};

    use tinyasr::{Event, Files, Lang, Models, Options, Session, Word};

    const SAMPLE_RATE: u64 = 16_000;
    const HEADER_LIMIT: usize = 1024;
    const PUSH_SAMPLES: usize = 3_200;
    const END_MARK: u32 = 0x7fc0_dead;
    const CONNECTION_CAP: usize = 32;
    const VAD_FILE: &str = "silero_vad.onnx";

    struct Config {
        port: u16,
        models: PathBuf,
        commit: String,
        read_timeout: Duration,
        max_seconds: u64,
        max_loaded: usize,
        max_connections: usize,
    }

    struct Header {
        chunk_ms: u32,
        langs: Vec<Lang>,
    }

    struct Entry {
        name: String,
        path: PathBuf,
        header: Header,
    }

    type Stamp = (u64, Option<SystemTime>);

    struct Loaded {
        name: String,
        stamp: Stamp,
        models: Arc<Models>,
        used: u64,
    }

    #[derive(Default)]
    struct Cache {
        loaded: Vec<Loaded>,
        bad: BTreeMap<String, Stamp>,
        tick: u64,
    }

    struct Shared {
        config: Config,
        cache: Mutex<Cache>,
        active: AtomicUsize,
    }

    enum Failure {
        Message(&'static str),
        Gone,
    }

    fn known_langs(name: &str) -> Vec<Lang> {
        name.split('-').map(Lang::from_code).collect::<Option<Vec<Lang>>>().unwrap_or_default()
    }

    fn preferred(lang: Lang) -> &'static str {
        match lang.code() {
            "en" | "ru" | "uk" => "en-ru-uk",
            "es" | "it" | "pt" => "en-es-it-pt",
            "uz" => "en-ru-uz",
            "fa" => "en-fa",
            _ => "",
        }
    }

    fn read_header(path: &Path, name: &str) -> Option<Header> {
        let file = fs::File::open(path).ok()?;
        let mut bytes = Vec::new();
        file.take(65_536).read_to_end(&mut bytes).ok()?;
        if bytes.len() < 8 || (&bytes[..4] != b"TZF1" && &bytes[..4] != b"TZF2") {
            return None;
        }
        let mut at = 4;
        let mut take = |n: usize| -> Option<&[u8]> {
            let slice = bytes.get(at..at + n)?;
            at += n;
            Some(slice)
        };
        let count = u32::from_le_bytes(take(4)?.try_into().ok()?);
        if count > 1_024 {
            return None;
        }
        let mut cfg = BTreeMap::new();
        for _ in 0..count {
            let length = u16::from_le_bytes(take(2)?.try_into().ok()?) as usize;
            let key = std::str::from_utf8(take(length)?).ok()?.to_string();
            let value = i32::from_le_bytes(take(4)?.try_into().ok()?);
            cfg.insert(key, value);
        }
        let chunk = *cfg.get("chunk")?;
        if !(1..=200).contains(&chunk) {
            return None;
        }
        let mut langs = Vec::new();
        if cfg.contains_key("lang.0") {
            for index in 0..*cfg.get("n_langs")? {
                let code = *cfg.get(&format!("lang.{index}"))?;
                langs.push(*Lang::ALL.get(usize::try_from(code).ok()?)?);
            }
        } else {
            langs = known_langs(name);
        }
        Some(Header { chunk_ms: chunk as u32 * 20, langs })
    }

    fn catalog(dir: &Path) -> Vec<Entry> {
        let mut entries = Vec::new();
        if let Ok(listing) = fs::read_dir(dir) {
            for item in listing.flatten() {
                let path = item.path();
                if path.extension().and_then(|e| e.to_str()) != Some("tzf") {
                    continue;
                }
                let Some(name) = path.file_stem().and_then(|s| s.to_str()).map(String::from) else { continue };
                if let Some(header) = read_header(&path, &name) {
                    entries.push(Entry { name, path, header });
                }
            }
        }
        entries.sort_by(|a, b| a.name.cmp(&b.name));
        entries
    }

    fn pick(entries: &[Entry], lang: Lang) -> Option<&Entry> {
        let covers = |entry: &&Entry| entry.header.langs.contains(&lang);
        entries.iter().filter(covers).find(|entry| entry.name == preferred(lang)).or_else(|| entries.iter().find(covers))
    }

    fn stamp(path: &Path) -> Option<Stamp> {
        let meta = fs::metadata(path).ok()?;
        Some((meta.len(), meta.modified().ok()))
    }

    fn load(entry: &Entry, dir: &Path) -> Result<Models, &'static str> {
        let asr = fs::read(&entry.path).map_err(|_| "model file unreadable")?;
        let vad = fs::read(dir.join(VAD_FILE)).map_err(|_| "voice detector file missing")?;
        match catch_unwind(AssertUnwindSafe(|| Models::load(Files { asr: &asr, vad: &vad }))) {
            Ok(Ok(models)) => Ok(models),
            Ok(Err(reason)) => Err(reason),
            Err(_) => Err("model does not match this build"),
        }
    }

    impl Shared {
        fn models(&self, entry: &Entry) -> Result<Arc<Models>, Failure> {
            let current = stamp(&entry.path).ok_or(Failure::Message("language not installed"))?;
            let mut cache = self.cache.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            cache.tick += 1;
            let tick = cache.tick;
            cache.loaded.retain(|loaded| loaded.name != entry.name || loaded.stamp == current);
            if let Some(loaded) = cache.loaded.iter_mut().find(|loaded| loaded.name == entry.name) {
                loaded.used = tick;
                return Ok(loaded.models.clone());
            }
            if cache.bad.get(&entry.name) == Some(&current) {
                return Err(Failure::Message("model failed to load"));
            }
            let started = Instant::now();
            match load(entry, &self.config.models) {
                Ok(models) => {
                    let models = Arc::new(models);
                    cache.bad.remove(&entry.name);
                    cache.loaded.push(Loaded { name: entry.name.clone(), stamp: current, models: models.clone(), used: tick });
                    while cache.loaded.len() > self.config.max_loaded {
                        let Some(oldest) = cache.loaded.iter().enumerate().min_by_key(|(_, loaded)| loaded.used).map(|(index, _)| index) else { break };
                        let dropped = cache.loaded.remove(oldest);
                        eprintln!("tinyasr-service: unloaded {}", dropped.name);
                    }
                    eprintln!("tinyasr-service: loaded {} in {} ms", entry.name, started.elapsed().as_millis());
                    Ok(models)
                }
                Err(reason) => {
                    eprintln!("tinyasr-service: {} failed to load: {reason}", entry.name);
                    cache.bad.insert(entry.name.clone(), current);
                    Err(Failure::Message("model failed to load"))
                }
            }
        }
    }

    fn escape(text: &str) -> String {
        let mut out = String::with_capacity(text.len() + 2);
        out.push('"');
        for ch in text.chars() {
            match ch {
                '"' => out.push_str("\\\""),
                '\\' => out.push_str("\\\\"),
                '\n' => out.push_str("\\n"),
                '\r' => out.push_str("\\r"),
                '\t' => out.push_str("\\t"),
                ch if (ch as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", ch as u32)),
                ch => out.push(ch),
            }
        }
        out.push('"');
        out
    }

    fn parse_string(chars: &[char], at: &mut usize) -> Option<String> {
        if chars.get(*at) != Some(&'"') {
            return None;
        }
        *at += 1;
        let mut out = String::new();
        loop {
            let ch = *chars.get(*at)?;
            *at += 1;
            match ch {
                '"' => return Some(out),
                '\\' => {
                    let escaped = *chars.get(*at)?;
                    *at += 1;
                    match escaped {
                        '"' | '\\' | '/' => out.push(escaped),
                        'b' => out.push('\u{8}'),
                        'f' => out.push('\u{c}'),
                        'n' => out.push('\n'),
                        'r' => out.push('\r'),
                        't' => out.push('\t'),
                        'u' => {
                            let digits: String = chars.get(*at..*at + 4)?.iter().collect();
                            *at += 4;
                            out.push(char::from_u32(u32::from_str_radix(&digits, 16).ok()?).unwrap_or('\u{fffd}'));
                        }
                        _ => return None,
                    }
                }
                ch if (ch as u32) < 0x20 => return None,
                ch => out.push(ch),
            }
        }
    }

    fn parse_request(line: &str) -> Option<BTreeMap<String, String>> {
        let chars: Vec<char> = line.trim().chars().collect();
        let mut at = 0;
        let skip = |at: &mut usize| {
            while chars.get(*at).is_some_and(|ch| ch.is_whitespace()) {
                *at += 1;
            }
        };
        if chars.first() != Some(&'{') {
            return None;
        }
        at += 1;
        let mut fields = BTreeMap::new();
        skip(&mut at);
        if chars.get(at) == Some(&'}') {
            at += 1;
        } else {
            loop {
                skip(&mut at);
                let key = parse_string(&chars, &mut at)?;
                skip(&mut at);
                if chars.get(at) != Some(&':') {
                    return None;
                }
                at += 1;
                skip(&mut at);
                let value = if chars.get(at) == Some(&'"') {
                    parse_string(&chars, &mut at)?
                } else {
                    let start = at;
                    while chars.get(at).is_some_and(|ch| ch.is_ascii_alphanumeric() || "+-.".contains(*ch)) {
                        at += 1;
                    }
                    if at == start {
                        return None;
                    }
                    chars[start..at].iter().collect()
                };
                fields.insert(key, value);
                skip(&mut at);
                match chars.get(at) {
                    Some(',') => at += 1,
                    Some('}') => {
                        at += 1;
                        break;
                    }
                    _ => return None,
                }
            }
        }
        (at == chars.len()).then_some(fields)
    }

    fn timed_out(error: &std::io::Error) -> bool {
        matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut)
    }

    fn read_request(reader: &mut BufReader<TcpStream>) -> Result<String, Failure> {
        let mut line = Vec::new();
        loop {
            let available = match reader.fill_buf() {
                Ok(bytes) => bytes,
                Err(error) if error.kind() == ErrorKind::Interrupted => continue,
                Err(error) if timed_out(&error) => return Err(Failure::Message("timed out waiting for the request")),
                Err(_) => return Err(Failure::Gone),
            };
            if available.is_empty() {
                return Err(if line.is_empty() { Failure::Gone } else { Failure::Message("bad request") });
            }
            let end = available.iter().position(|byte| *byte == b'\n');
            let used = end.unwrap_or(available.len());
            if line.len() + used > HEADER_LIMIT {
                return Err(Failure::Message("request too long"));
            }
            line.extend_from_slice(&available[..used]);
            reader.consume(used + usize::from(end.is_some()));
            if end.is_some() {
                return String::from_utf8(line).map_err(|_| Failure::Message("bad request"));
            }
        }
    }

    fn send(out: &mut TcpStream, line: &str) -> Result<(), Failure> {
        out.write_all(line.as_bytes()).and_then(|_| out.write_all(b"\n")).map_err(|_| Failure::Gone)
    }

    fn join(words: &[Word], into: &mut String) {
        for word in words {
            if !into.is_empty() {
                into.push(' ');
            }
            into.push_str(&word.text);
        }
    }

    #[derive(Default)]
    struct Transcript {
        committed: String,
        volatile: String,
        sent: Option<(usize, String)>,
    }

    impl Transcript {
        fn apply(&mut self, events: Vec<Event>) {
            for event in events {
                match event {
                    Event::Commit(words) => {
                        join(&words, &mut self.committed);
                        self.volatile.clear();
                    }
                    Event::Partial { open, tail } => {
                        self.volatile.clear();
                        join(&open, &mut self.volatile);
                        join(&tail, &mut self.volatile);
                    }
                    Event::Language(_) | Event::Eou { .. } => {}
                }
            }
        }

        fn update(&mut self) -> Option<String> {
            let changed = match &self.sent {
                Some((length, volatile)) => *length != self.committed.len() || *volatile != self.volatile,
                None => !self.committed.is_empty() || !self.volatile.is_empty(),
            };
            if !changed {
                return None;
            }
            self.sent = Some((self.committed.len(), self.volatile.clone()));
            Some(format!("{{\"committed\":{},\"volatile\":{}}}", escape(&self.committed), escape(&self.volatile)))
        }
    }

    fn session(reader: &mut BufReader<TcpStream>, out: &mut TcpStream, models: &Models, lang: Lang, config: &Config) -> Result<(), Failure> {
        let mut session = Session::new(models, &[lang], Options::default());
        let mut transcript = Transcript::default();
        let limit = config.max_seconds * SAMPLE_RATE;
        let mut total = 0u64;
        let mut truncated = false;
        let mut ended = false;
        let mut pending: Vec<u8> = Vec::new();
        let mut buffer = vec![0u8; 16_384];
        let mut samples: Vec<f32> = Vec::new();
        while !truncated && !ended {
            let count = match reader.read(&mut buffer) {
                Ok(0) => break,
                Ok(count) => count,
                Err(error) if error.kind() == ErrorKind::Interrupted => continue,
                Err(error) if timed_out(&error) => return Err(Failure::Message("timed out waiting for audio")),
                Err(_) => return Err(Failure::Gone),
            };
            pending.extend_from_slice(&buffer[..count]);
            let whole = pending.len() / 4 * 4;
            samples.clear();
            for bytes in pending[..whole].chunks_exact(4) {
                let raw = [bytes[0], bytes[1], bytes[2], bytes[3]];
                if u32::from_le_bytes(raw) == END_MARK {
                    ended = true;
                    break;
                }
                let value = f32::from_le_bytes(raw);
                samples.push(if value.is_finite() { value.clamp(-1.0, 1.0) } else { 0.0 });
            }
            pending.drain(..whole);
            if total + samples.len() as u64 > limit {
                samples.truncate((limit - total) as usize);
                truncated = true;
            }
            total += samples.len() as u64;
            for piece in samples.chunks(PUSH_SAMPLES) {
                transcript.apply(session.push(piece));
                if let Some(line) = transcript.update() {
                    send(out, &line)?;
                }
            }
        }
        transcript.apply(session.finish());
        let extra = if truncated { ",\"truncated\":true" } else { "" };
        send(out, &format!("{{\"final\":{}{extra}}}", escape(&transcript.committed)))
    }

    fn info(shared: &Shared) -> String {
        let entries = catalog(&shared.config.models);
        let mut langs: Vec<Lang> = Vec::new();
        for entry in &entries {
            for lang in &entry.header.langs {
                if !langs.contains(lang) {
                    langs.push(*lang);
                }
            }
        }
        langs.sort_by_key(|lang| *lang as usize);
        let quoted = |items: Vec<&str>| items.iter().map(|item| escape(item)).collect::<Vec<_>>().join(",");
        format!(
            "{{\"ok\":true,\"commit\":{},\"models\":[{}],\"langs\":[{}],\"chunk_ms\":{}}}",
            escape(&shared.config.commit),
            quoted(entries.iter().map(|entry| entry.name.as_str()).collect()),
            quoted(langs.iter().map(|lang| lang.code()).collect()),
            entries.first().map_or(0, |entry| entry.header.chunk_ms)
        )
    }

    fn serve(reader: &mut BufReader<TcpStream>, out: &mut TcpStream, shared: &Shared) -> Result<(), Failure> {
        let line = read_request(reader)?;
        let request = parse_request(&line).ok_or(Failure::Message("bad request"))?;
        match request.get("op").map(String::as_str) {
            Some("info") => send(out, &info(shared)),
            Some("transcribe") => {
                let code = request.get("lang").ok_or(Failure::Message("missing lang"))?;
                let lang = Lang::from_code(code).ok_or(Failure::Message("language not installed"))?;
                let entries = catalog(&shared.config.models);
                let entry = pick(&entries, lang).ok_or(Failure::Message("language not installed"))?;
                if shared.active.load(Ordering::SeqCst) > shared.config.max_connections {
                    return Err(Failure::Message("busy"));
                }
                let models = shared.models(entry)?;
                if !models.langs().contains(&lang) {
                    return Err(Failure::Message("language not installed"));
                }
                let started = Instant::now();
                let result = catch_unwind(AssertUnwindSafe(|| session(reader, out, &models, lang, &shared.config)));
                eprintln!("tinyasr-service: {} session on {} ended after {} ms", lang.code(), entry.name, started.elapsed().as_millis());
                result.unwrap_or(Err(Failure::Message("recognizer failed")))
            }
            _ => Err(Failure::Message("unknown op")),
        }
    }

    struct Slot<'a>(&'a AtomicUsize);

    impl Drop for Slot<'_> {
        fn drop(&mut self) {
            self.0.fetch_sub(1, Ordering::SeqCst);
        }
    }

    fn handle(stream: TcpStream, shared: &Shared) {
        let _slot = Slot(&shared.active);
        let _ = stream.set_nodelay(true);
        let _ = stream.set_read_timeout(Some(shared.config.read_timeout));
        let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
        let Ok(read_half) = stream.try_clone() else { return };
        let mut out = stream;
        let mut reader = BufReader::with_capacity(65_536, read_half);
        let outcome = serve(&mut reader, &mut out, shared);
        if let Err(Failure::Message(message)) = outcome {
            let _ = send(&mut out, &format!("{{\"error\":{}}}", escape(message)));
        }
        let _ = out.shutdown(Shutdown::Write);
        let _ = out.set_read_timeout(Some(Duration::from_millis(250)));
        let deadline = Instant::now() + Duration::from_secs(2);
        let mut sink = [0u8; 16_384];
        while Instant::now() < deadline {
            match reader.read(&mut sink) {
                Ok(0) | Err(_) => break,
                Ok(_) => {}
            }
        }
        let _ = out.shutdown(Shutdown::Both);
    }

    fn check(shared: &Shared) -> i32 {
        let entries = catalog(&shared.config.models);
        if entries.is_empty() {
            println!("{{\"error\":\"no models\"}}");
            return 1;
        }
        let mut seed = 0x2545_f491u32;
        let clip: Vec<f32> = (0..2 * SAMPLE_RATE)
            .map(|_| {
                seed ^= seed << 13;
                seed ^= seed >> 17;
                seed ^= seed << 5;
                (seed as f32 / u32::MAX as f32 - 0.5) * 0.02
            })
            .collect();
        for entry in &entries {
            let Ok(models) = shared.models(entry) else {
                println!("{{\"error\":{}}}", escape(&format!("{} failed to load", entry.name)));
                return 1;
            };
            for lang in &entry.header.langs {
                let run = catch_unwind(AssertUnwindSafe(|| {
                    let mut session = Session::new(&models, &[*lang], Options::default());
                    let mut transcript = Transcript::default();
                    for piece in clip.chunks(PUSH_SAMPLES) {
                        transcript.apply(session.push(piece));
                    }
                    transcript.apply(session.finish());
                }));
                if run.is_err() {
                    println!("{{\"error\":{}}}", escape(&format!("{} failed on {}", entry.name, lang.code())));
                    return 1;
                }
            }
        }
        println!("{}", info(shared));
        0
    }

    fn main() {
        let mut config = Config { port: 0, models: PathBuf::new(), commit: String::new(), read_timeout: Duration::from_secs(30), max_seconds: 600, max_loaded: 2, max_connections: 4 };
        let mut checking = false;
        let mut args = std::env::args().skip(1);
        while let Some(flag) = args.next() {
            let mut value = || args.next().unwrap_or_default();
            match flag.as_str() {
                "--port" => config.port = value().parse().unwrap_or(0),
                "--models" => config.models = PathBuf::from(value()),
                "--commit" => config.commit = value(),
                "--read-timeout" => config.read_timeout = Duration::from_secs(value().parse().unwrap_or(30).max(1)),
                "--max-seconds" => config.max_seconds = value().parse().unwrap_or(600).max(1),
                "--check" => checking = true,
                other => {
                    eprintln!("tinyasr-service: unknown argument {other}");
                    std::process::exit(2);
                }
            }
        }
        if config.models.as_os_str().is_empty() || (!checking && config.port == 0) {
            eprintln!("usage: tinyasr-service --port <n> --models <dir> [--commit <hash>] [--read-timeout <s>] [--max-seconds <n>] [--check]");
            std::process::exit(2);
        }
        let port = config.port;
        let shared = Arc::new(Shared { config, cache: Mutex::new(Cache::default()), active: AtomicUsize::new(0) });
        if checking {
            std::process::exit(check(&shared));
        }
        let listener = match TcpListener::bind(("127.0.0.1", port)) {
            Ok(listener) => listener,
            Err(error) => {
                eprintln!("tinyasr-service: cannot listen on 127.0.0.1:{port}: {error}");
                std::process::exit(1);
            }
        };
        eprintln!("tinyasr-service: listening on 127.0.0.1:{port}, models in {}", shared.config.models.display());
        for stream in listener.incoming() {
            let Ok(stream) = stream else { continue };
            if shared.active.load(Ordering::SeqCst) >= CONNECTION_CAP {
                continue;
            }
            shared.active.fetch_add(1, Ordering::SeqCst);
            let shared_for_thread = shared.clone();
            let spawned = std::thread::Builder::new().stack_size(8 << 20).spawn(move || handle(stream, &shared_for_thread));
            if spawned.is_err() {
                shared.active.fetch_sub(1, Ordering::SeqCst);
            }
        }
    }
    """#
}

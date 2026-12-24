use std::{
    env,
    ffi::OsStr,
    fs,
    io::ErrorKind,
    path::{Path, PathBuf},
    process::Command,
};

fn with_fast_weights(reconstruction: &str) -> String {
    let (before, rest) = reconstruction.split_once("static void WeightPrediction (").unwrap();
    let after = rest.find("int32_t GetInterPred (").unwrap();
    format!("{before}{}\n{}", include_str!("src/weighted_prediction.h"), &rest[after..])
}

fn sources(folder: &Path, extension: &str) -> Vec<PathBuf> {
    let mut files: Vec<_> = fs::read_dir(folder).unwrap().map(|entry| entry.unwrap().path()).filter(|path| path.extension() == Some(OsStr::new(extension))).collect();
    files.sort();
    files
}

fn assemble(source: &Path, include: &Path, format: &[&str], output: &Path) -> PathBuf {
    let object = output.join(format!("{}_{}.o", source.ancestors().nth(2).unwrap().file_name().unwrap().display(), source.file_stem().unwrap().display()));
    let result = Command::new("nasm").args(format).arg("-DHAVE_AVX2").arg("-I").arg(include.join("")).arg("-o").arg(&object).arg(source).output();
    match result {
        Ok(output) if output.status.success() => object,
        Ok(output) => panic!("nasm can't assemble {}: {}", source.display(), String::from_utf8_lossy(&output.stderr)),
        Err(error) if error.kind() == ErrorKind::NotFound => panic!("nasm is not on PATH: the x86-64 build needs it for the fast code of the H.264 decoder. Install it with your package manager or from nasm.us and build again"),
        Err(error) => panic!("nasm can't start: {error}"),
    }
}

fn main() {
    let root = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let places = ["../../openh264", "../../../../core-xprojects/OpenH264/source"].map(|place| root.join(place).join("codec"));
    let codec = places.iter().find(|place| place.join("decoder").is_dir()).expect("the OpenH264 sources are missing");
    let [common, core, plus] = ["common", "decoder/core", "decoder/plus"].map(|folder| codec.join(folder));
    let output = PathBuf::from(env::var("OUT_DIR").unwrap());
    let system = env::var("CARGO_CFG_TARGET_OS").unwrap();

    let mut build = cc::Build::new();
    match (env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str(), system.as_str()) {
        ("x86_64", _) => {
            let format: &[&str] = match system.as_str() {
                "windows" => &["-f", "win64", "-DWIN64"],
                "macos" => &["-f", "macho64", "-DUNIX64", "-DPREFIX"],
                _ => &["-f", "elf64", "-DUNIX64"],
            };
            let include = common.join("x86");
            let files = [&common, &core].into_iter().flat_map(|folder| sources(&folder.join("x86"), "asm")).filter(|path| !path.ends_with("asm_inc.asm"));
            build.objects(files.map(|path| assemble(&path, &include, format, &output)));
            build.define("X86_ASM", None).define("HAVE_AVX2", None);
        }
        ("aarch64", "linux" | "macos") => {
            let files = [&common, &core].into_iter().flat_map(|folder| sources(&folder.join("arm64"), "S")).filter(|path| !path.ends_with("arm_arch64_common_macro.S"));
            build.files(files).include(common.join("arm64")).define("HAVE_NEON_AARCH64", None);
        }
        _ => {}
    }
    let reconstruction = output.join("reconstruction.cpp");
    fs::write(&reconstruction, with_fast_weights(&fs::read_to_string(core.join("src/rec_mb.cpp")).unwrap())).unwrap();
    let files = [&common, &core, &plus].into_iter().flat_map(|folder| sources(&folder.join("src"), "cpp")).filter(|path| !path.ends_with("decoder.cpp") && !path.ends_with("rec_mb.cpp"));
    build
        .cpp(true)
        .files(files)
        .file(reconstruction)
        .files(["src/client_h264.cpp", "src/weight.cpp"])
        .includes([codec.join("api/wels"), common.join("inc"), common.join("src"), core.join("inc"), core.join("src"), plus.join("inc")])
        .opt_level(3)
        .warnings(false)
        .flag_if_supported("-fno-strict-aliasing")
        .flag_if_supported("-fstack-protector-all")
        .compile("client_h264");
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-changed=src");
    println!("cargo::rerun-if-changed={}", codec.display());
}

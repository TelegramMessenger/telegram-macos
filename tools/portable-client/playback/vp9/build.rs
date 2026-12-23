use std::{env, fmt::Write, fs, path::PathBuf};

const SOURCES: &[(&str, &[&str])] = &[
    ("vpx/src", &["vpx_codec", "vpx_decoder", "vpx_image"]),
    ("vpx_mem", &["vpx_mem"]),
    ("vpx_util", &["vpx_thread"]),
    ("vpx_scale/generic", &["yv12config", "yv12extend"]),
    ("vpx_dsp", &["prob", "bitreader", "bitreader_buffer", "intrapred", "vpx_convolve", "loopfilter", "inv_txfm"]),
    ("vp9", &["vp9_iface_common", "vp9_dx_iface"]),
    (
        "vp9/common",
        &[
            "vp9_alloccommon", "vp9_blockd", "vp9_common_data", "vp9_entropy", "vp9_entropymode", "vp9_entropymv", "vp9_filter", "vp9_frame_buffers", "vp9_idct", "vp9_loopfilter", "vp9_mvref_common", "vp9_pred_common",
            "vp9_quant_common", "vp9_reconinter", "vp9_reconintra", "vp9_scale", "vp9_scan", "vp9_seg_common", "vp9_thread_common", "vp9_tile_common",
        ],
    ),
    ("vp9/decoder", &["vp9_decodeframe", "vp9_decodemv", "vp9_decoder", "vp9_detokenize", "vp9_dsubexp", "vp9_job_queue"]),
];

const FUNCTIONS: &[(&str, &str)] = &[("vp9_rtcd", "vp9/common/vp9_rtcd_defs.pl"), ("vpx_dsp_rtcd", "vpx_dsp/vpx_dsp_rtcd_defs.pl"), ("vpx_scale_rtcd", "vpx_scale/vpx_scale_rtcd.pl")];

const CONFIG: &str = "#pragma once\n#define CONFIG_DECODERS 1\n#define CONFIG_VP9 1\n#define CONFIG_VP9_DECODER 1\n#define CONFIG_VP9_POSTPROC 0\n#define CONFIG_SIZE_LIMIT 1\n#define INLINE inline\n#define RESTRICT\n";
const VERSION: &str = "#pragma once\n#define VERSION_MAJOR 0\n#define VERSION_MINOR 0\n#define VERSION_PATCH 0\n#define VERSION_EXTRA \"\"\n#define VERSION_PACKED 0\n#define VERSION_STRING_NOSP \"\"\n#define VERSION_STRING \"\"\n";

fn plain_functions(name: &str, definitions: &str) -> String {
    let mut header = format!("#pragma once\n#define {name}() ((void)0)\n");
    if let Some((_, rest)) = definitions.split_once("print <<EOF\n") {
        header.push_str(rest.split("\nEOF").next().unwrap());
        header.push('\n');
    }
    for prototype in definitions.split("add_proto qw/").skip(1) {
        let (declaration, rest) = prototype.split_once('/').unwrap();
        let Some((result, function)) = declaration.trim().rsplit_once(' ') else { continue };
        let arguments = rest.split('"').nth(1).unwrap();
        if !arguments.contains("InterpKernel12") {
            writeln!(header, "{result} {function}_c({arguments});\n#define {function} {function}_c").unwrap();
        }
    }
    header
}

fn main() {
    let root = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let places = ["../../libvpx", "../../../../submodules/telegram-ios/third-party/libvpx/libvpx"].map(|place| root.join(place));
    let Some(library) = places.iter().find(|place| place.join("vp9/vp9_dx_iface.c").is_file()) else {
        panic!("libvpx is missing: run git -C submodules/telegram-ios submodule update --init -- third-party/libvpx/libvpx");
    };
    let output = PathBuf::from(env::var("OUT_DIR").unwrap());
    fs::write(output.join("vpx_config.h"), CONFIG).unwrap();
    fs::write(output.join("vpx_version.h"), VERSION).unwrap();
    for (name, definitions) in FUNCTIONS {
        fs::write(output.join(name).with_extension("h"), plain_functions(name, &fs::read_to_string(library.join(definitions)).unwrap())).unwrap();
    }
    cc::Build::new()
        .files(SOURCES.iter().flat_map(|(folder, names)| names.iter().map(move |name| library.join(folder).join(name).with_extension("c"))))
        .file("src/decoder.c")
        .includes([&output, library])
        .define("DECODE_WIDTH_LIMIT", "512")
        .define("DECODE_HEIGHT_LIMIT", "512")
        .std("c11")
        .opt_level(3)
        .warnings(false)
        .compile("client_vp9");
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-changed=src/decoder.c");
    println!("cargo::rerun-if-changed={}", library.display());
}

use std::{
    collections::{HashMap, HashSet},
    env,
    fmt::Write,
    fs,
    path::PathBuf,
};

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

type Level = (&'static str, &'static str, &'static [&'static str]);

const ARM: &[Level] = &[(
    "neon",
    "",
    &[
        "vpx_dsp/arm/intrapred_neon", "vpx_dsp/arm/vpx_convolve_neon", "vpx_dsp/arm/vpx_convolve_copy_neon", "vpx_dsp/arm/vpx_convolve_avg_neon", "vpx_dsp/arm/vpx_convolve8_neon", "vpx_dsp/arm/vpx_scaled_convolve8_neon",
        "vpx_dsp/arm/loopfilter_neon", "vpx_dsp/arm/idct4x4_1_add_neon", "vpx_dsp/arm/idct4x4_add_neon", "vpx_dsp/arm/idct8x8_1_add_neon", "vpx_dsp/arm/idct8x8_add_neon", "vpx_dsp/arm/idct16x16_1_add_neon",
        "vpx_dsp/arm/idct16x16_add_neon", "vpx_dsp/arm/idct32x32_1_add_neon", "vpx_dsp/arm/idct32x32_34_add_neon", "vpx_dsp/arm/idct32x32_135_add_neon", "vpx_dsp/arm/idct32x32_add_neon",
        "vp9/common/arm/neon/vp9_iht4x4_add_neon", "vp9/common/arm/neon/vp9_iht8x8_add_neon", "vp9/common/arm/neon/vp9_iht16x16_add_neon",
    ],
)];
const X86: &[Level] = &[
    ("sse2", "", &["vpx_dsp/x86/inv_txfm_sse2", "vpx_dsp/x86/loopfilter_sse2", "vp9/common/x86/vp9_idct_intrin_sse2"]),
    ("ssse3", "-mssse3", &["vpx_dsp/x86/inv_txfm_ssse3", "vpx_dsp/x86/vpx_subpixel_8t_intrin_ssse3"]),
    ("avx2", "-mavx2", &["vpx_dsp/x86/inv_txfm_avx2", "vpx_dsp/x86/loopfilter_avx2", "vpx_dsp/x86/vpx_subpixel_8t_intrin_avx2"]),
];

const DECODER: &[&str] = &["_predictor_", "vpx_convolve", "vpx_scaled_2d", "vpx_lpf_", "vpx_idct", "vpx_iwht", "vp9_iht"];

/// Returns the header for `name` and adds each function with SIMD versions to `pointers` and `choices`.
fn functions(name: &str, definitions: &str, levels: &[Level], pointers: &mut String, choices: &mut String) -> String {
    let mut header = format!("#pragma once\n#define {name}() ((void)0)\n");
    if let Some((_, rest)) = definitions.split_once("print <<EOF\n") {
        header.push_str(rest.split("\nEOF").next().unwrap());
        header.push('\n');
    }
    let mut versions = HashMap::<&str, HashSet<&str>>::new();
    for line in definitions.split("specialize qw/").skip(1) {
        let mut words = line.split(';').next().unwrap().split(|letter: char| !letter.is_ascii_alphanumeric() && letter != '_');
        versions.entry(words.next().unwrap()).or_default().extend(words);
    }
    for prototype in definitions.split("add_proto qw/").skip(1) {
        let (declaration, rest) = prototype.split_once('/').unwrap();
        let Some((result, function)) = declaration.trim().rsplit_once(' ') else { continue };
        let arguments = rest.split('"').nth(1).unwrap();
        if arguments.contains("InterpKernel12") {
            continue;
        }
        writeln!(header, "{result} {function}_c({arguments});").unwrap();
        // libvpx names assembly "$ssse3_asm". These filters are C code that calls assembly, and src/kernels.c replaces that part.
        let is_filter = function.starts_with("vpx_convolve8") || function == "vpx_scaled_2d";
        let has = |level: &str| versions.get(function).is_some_and(|names| names.contains(level) || is_filter && level != "sse2" && names.contains(format!("{level}_asm").as_str()));
        let is_used = DECODER.iter().any(|part| function.contains(part)) && !function.contains("highbd");
        if !is_used || !levels.iter().any(|(level, ..)| has(level)) {
            writeln!(header, "#define {function} {function}_c").unwrap();
            continue;
        }
        writeln!(header, "extern {result} (*{function})({arguments});").unwrap();
        writeln!(pointers, "{result} (*{function})({arguments});").unwrap();
        writeln!(choices, "    {function} = {function}_c;").unwrap();
        // The DC transforms cannot overflow, the others get the C code for a block that can.
        let edge = ["idct", "iht"].iter().find_map(|kind| function.split_once(kind)?.1.split_once('x')?.0.parse::<usize>().ok()).filter(|_| !function.ends_with("_1_add"));
        for (index, (level, ..)) in levels.iter().enumerate().filter(|(_, (level, ..))| has(level)) {
            writeln!(header, "{result} {function}_{level}({arguments});").unwrap();
            writeln!(choices, "    if (level > {index}) {function} = {function}_{level};").unwrap();
        }
        if let Some(edge) = edge {
            let names = arguments.split(',').map(|argument| argument.rsplit([' ', '*']).next().unwrap()).collect::<Vec<_>>().join(", ");
            writeln!(pointers, "static {result} (*fast_{function})({arguments});\nstatic {result} checked_{function}({arguments}) {{\n    (client_vp9_fits(input, {edge} * {edge}) ? fast_{function} : {function}_c)({names});\n}}").unwrap();
            writeln!(choices, "    fast_{function} = {function};\n    {function} = checked_{function};").unwrap();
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
    let base = || {
        let mut build = cc::Build::new();
        build.includes([&output, library]).std("c11").opt_level(3).warnings(false);
        build
    };
    let compiler = base().get_compiler();
    let (levels, processor) = match env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => (ARM, "#define VPX_ARCH_AARCH64 1\n"),
        // GCC aligns the stack to 16 bytes on Windows, which is not enough for AVX2: https://gcc.gnu.org/bugzilla/show_bug.cgi?id=54412
        "x86_64" if env::var("CARGO_CFG_TARGET_OS").unwrap() == "windows" && compiler.is_like_gnu() => (&X86[..2], "#define VPX_ARCH_X86_64 1\n"),
        "x86_64" => (X86, "#define VPX_ARCH_X86_64 1\n"),
        _ => (&[][..], ""),
    };
    let mut config = format!("{CONFIG}{processor}");
    let (mut pointers, mut choices) = (String::new(), String::new());
    for (level, ..) in levels {
        writeln!(config, "#define HAVE_{} 1", level.to_uppercase()).unwrap();
    }
    fs::write(output.join("vpx_config.h"), config).unwrap();
    fs::write(output.join("vpx_version.h"), VERSION).unwrap();
    for (name, definitions) in FUNCTIONS {
        let definitions = fs::read_to_string(library.join(definitions)).unwrap();
        fs::write(output.join(name).with_extension("h"), functions(name, &definitions, levels, &mut pointers, &mut choices)).unwrap();
    }
    let select = format!("#include \"vp9_rtcd.h\"\n#include \"vpx_dsp_rtcd.h\"\n#include \"vp9/common/vp9_reconintra.h\"\nint client_vp9_fits(const tran_low_t *input, int count);\n{pointers}\nvoid client_vp9_select(int level) {{\n{choices}    vp9_init_intra_predictors();\n}}\n");
    fs::write(output.join("select.c"), select).unwrap();
    let mut decoder = base();
    for (level, flag, names) in levels {
        let mut build = base();
        build.files(names.iter().map(|name| library.join(name).with_extension("c")));
        if *level == "ssse3" {
            build.file("src/kernels.c");
        }
        match (compiler.is_like_msvc() && !compiler.is_like_clang_cl(), *level) {
            (true, "avx2") => _ = build.flag("/arch:AVX2"),
            (false, "ssse3" | "avx2") => _ = build.flag(flag),
            _ => {}
        }
        decoder.objects(build.compile_intermediates());
    }
    decoder
        .files(SOURCES.iter().flat_map(|(folder, names)| names.iter().map(move |name| library.join(folder).join(name).with_extension("c"))))
        .files([output.join("select.c"), PathBuf::from("src/decoder.c")])
        .define("DECODE_WIDTH_LIMIT", "512")
        .define("DECODE_HEIGHT_LIMIT", "512")
        .compile("client_vp9");
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-changed=src");
    println!("cargo::rerun-if-changed={}", library.display());
}

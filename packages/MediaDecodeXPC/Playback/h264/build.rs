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

fn replaced(source: &str, count: usize, old: &str, new: &str) -> String {
    assert_eq!(source.matches(old).count(), count, "the OpenH264 sources have changed at {old}");
    source.replace(old, new)
}

fn all_replaced(source: &str, changes: &[(&str, &str)]) -> String {
    changes.iter().fold(source.to_owned(), |source, (old, new)| replaced(&source, 1, old, new))
}

fn in_decoding_order(decoder: &str) -> String {
    replaced(decoder, 2, "ReorderPicturesInDisplay (pDecContext, ppDst, pDstInfo);", ";")
}

fn with_jumps(decoder: &str) -> String {
    let changes = [
        ("if (pCtx->bParamSetsLostFlag || pCtx->bNewSeqBegin)", "if (!playback_h264_is_jump () && (pCtx->bParamSetsLostFlag || pCtx->bNewSeqBegin))"),
        ("if (!kbIdrFlag  &&", "if (!kbIdrFlag && !playback_h264_is_jump () &&"),
        ("} else if (pCurDq->sLayerInfo.sNalHeaderExt.bIdrFlag\n", "} else if ((pCurDq->sLayerInfo.sNalHeaderExt.bIdrFlag || playback_h264_is_jump ())\n"),
    ];
    "bool playback_h264_is_jump ();\n".to_owned() + &all_replaced(decoder, &changes)
}

fn with_smoothed_skips(deblocking: &str) -> String {
    replaced(deblocking, 1, "if (IS_SKIP (iCurMbType)) {", "if (IS_SKIP (iCurMbType) && !bBSlice) {")
}

fn with_kept_types(prediction: &str) -> String {
    let store = "GetMbType (pCurDqLayer)[iMbXy] = mbType;\n\n  int16_t pMvd[4]";
    replaced(prediction, 1, store, &format!("if (bSkipOrDirect) {store}"))
}

const PLAIN_CHROMA: (&str, &str) = (
    "pCurDqLayer->pChromaQp[iMbXy][0] = pCurDqLayer->pChromaQp[iMbXy][1] = 0;",
    "for (int i = 0; i < 2; i++) pCurDqLayer->pChromaQp[iMbXy][i] = WELS_MAX (pCtx->pPps->iChromaQpIndexOffset[i], 0);",
);

fn with_exact_scales(slices: &str) -> String {
    let changes = [
        ("memset (pCurDqLayer->pChromaQp[iMbXy], 0, sizeof (pCurDqLayer->pChromaQp[iMbXy]));", PLAIN_CHROMA.1),
        ("q < 51;", "q < 52;"),
        ("g_kuiDequantCoeff[q][x & 0x07] :", "g_kuiDequantCoeff[q % 6][x & 0x07] :"),
        ("g_kuiDequantCoeff[q][x & 0x07];", "g_kuiDequantCoeff[q % 6][x & 0x07];"),
        ("pCtx->pDequant_coeff4x4[0][iQp][0] :", "pCtx->pDequant_coeff4x4[0][iQp][0] << iQp / 6 :"),
    ];
    all_replaced(&replaced(slices, 2, PLAIN_CHROMA.0, PLAIN_CHROMA.1), &changes)
}

fn with_fast_cabac(reader: &str) -> String {
    let (before, rest) = reader.split_once("static const int16_t g_kMaxPos ").unwrap();
    let (tables, rest) = rest.split_once("static uint32_t DecodeCabacIntraMbType (").unwrap();
    let (macroblocks, rest) = rest.split_once("int32_t ParseCbfInfoCabac (").unwrap();
    let after = rest.find("int32_t ParseIPCMInfoCabac (").unwrap();
    let macroblocks = macroblocks.replace("DecodeBinCabac (", "ReadBinCabac (").replace("DecodeUnaryBinCabac (", "ReadUnaryCabac (").replace("DecodeUEGMvCabac (", "ReadMotionCabac (");
    let raw_blocks = replaced(&rest[after..], 1, PLAIN_CHROMA.0, PLAIN_CHROMA.1);
    format!("{before}static const int16_t g_kMaxPos {tables}{}\nstatic uint32_t DecodeCabacIntraMbType ({macroblocks}{raw_blocks}", include_str!("src/cabac.h"))
}

fn with_exact_cavlc(reader: &str) -> String {
    let changes = [
        ("int8_t iref = ref_idx_list[listIdx][i];", "int8_t iref = pCurDqLayer->pDec->pRefIndex[listIdx][iMbXy][g_kuiScan4[i << 2]];"),
        ("(int64_t) kpDequantCoeff[0]) >> 5", "((int64_t) kpDequantCoeff[0] << uiQp / 6)) >> 5"),
        ("(iLevel[i] * kpDequantCoeff[j] + 8) >> 4", "(iLevel[i] * ((int64_t) kpDequantCoeff[j] << uiQp / 6) + 8) >> 4"),
    ];
    all_replaced(reader, &changes)
}

fn read(path: &Path) -> String {
    fs::read_to_string(path).unwrap().replace("\r\n", "\n")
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
    let changes: [(_, fn(&str) -> String); 8] = [
        ("rec_mb.cpp", with_fast_weights),
        ("welsDecoderExt.cpp", in_decoding_order),
        ("decoder_core.cpp", with_jumps),
        ("deblocking.cpp", with_smoothed_skips),
        ("mv_pred.cpp", with_kept_types),
        ("decode_slice.cpp", with_exact_scales),
        ("parse_mb_syn_cabac.cpp", with_fast_cabac),
        ("parse_mb_syn_cavlc.cpp", with_exact_cavlc),
    ];
    let files = [&common, &core, &plus].into_iter().flat_map(|folder| sources(&folder.join("src"), "cpp")).filter(|path| !path.ends_with("decoder.cpp"));
    let files = files.map(|path| {
        let Some((name, change)) = changes.iter().find(|(name, _)| path.ends_with(name)) else { return path };
        let changed = output.join(name);
        fs::write(&changed, change(&read(&path))).unwrap();
        changed
    });
    build
        .cpp(true)
        .files(files)
        .files(["src/h264_decoder.cpp", "src/weight.cpp"])
        .includes([codec.join("api/wels"), common.join("inc"), common.join("src"), core.join("inc"), core.join("src"), plus.join("inc")])
        .opt_level(3)
        .warnings(false)
        .flag_if_supported("-fno-strict-aliasing")
        .flag_if_supported("-fstack-protector-all")
        .compile("playback_h264");
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-changed=src");
    println!("cargo::rerun-if-changed={}", codec.display());
}

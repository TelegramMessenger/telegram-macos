use std::{env, fmt::Write, fs, path::Path, time::Instant};
use telegram_pdf::{
    File,
    budget::{Budget, PAGE_WORK},
    color::ColorSpace,
    function::Function,
};

const SEED: u64 = 4529;
const POWER: &str = "<</FunctionType 2/Domain[0 1]/C0[1 0 0]/C1[0 0 1]/N 1>>";
const TABLE: &str = "/FunctionType 0/Domain[0 1 0 1 0 1]/Size[8 8 8]/BitsPerSample 12/Range[0 1 0 1 0 1]";
const PROGRAM: &str = "/FunctionType 4/Domain[0 1 0 1 0 1]/Range[0 1 0 1 0 1 0 1]";
const CODE: &[u8] = b"{ 2 copy mul dup .5 lt { .1 add } { 1 exch sub } ifelse }";

fn pdf(resources: &str, objects: &[Vec<u8>]) -> Vec<u8> {
    let mut doc = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Page/Resources<<{resources}>>>>endobj\n"
    )
    .into_bytes();
    for (i, object) in objects.iter().enumerate() {
        doc.extend_from_slice(format!("{} 0 obj\n", 4 + i).as_bytes());
        doc.extend_from_slice(object);
        doc.extend_from_slice(b"\nendobj\n");
    }
    doc.extend_from_slice(b"trailer<</Root 1 0 R>>\n%%EOF");
    doc
}

fn stream(dict: &str, body: &[u8]) -> Vec<u8> {
    let mut data = format!("<<{dict}/Length {}>>stream\n", body.len()).into_bytes();
    data.extend_from_slice(body);
    data.extend_from_slice(b"\nendstream");
    data
}

fn workload() -> Vec<u8> {
    let samples: Vec<u8> = (0..=255).cycle().take(2304).collect();
    pdf("/Fn 4 0 R/CS[/DeviceN[/A/B/C]/DeviceCMYK 5 0 R]", &[stream(TABLE, &samples), stream(PROGRAM, CODE)])
}

fn cases(mut emit: impl FnMut(&str, Vec<u8>, usize, usize)) {
    emit("trilinear", workload(), 1024, 3);
    for (name, value) in [
        ("gray", "/G"),
        ("rgb", "/RGB"),
        ("cmyk", "/DeviceCMYK"),
        ("pattern", "[/Pattern/DeviceGray]"),
        ("lab", "[/Lab<</Range[-10 12 -2 3]>>]"),
        ("lab-default", "[/Lab]"),
        ("cal-gray", "[/CalGray<</WhitePoint[1 1 1]/Gamma 2>>]"),
        ("cal-rgb", "[/CalRGB<</WhitePoint[.96 1 .82]/Gamma[1 2 1]/Matrix[1 0 0 .1 .9 .1 0 .1 .9]>>]"),
        ("cal-extra", "[/CalRGB<</WhitePoint[1 1 1]/Matrix[1 0 0 0 1 0 0 0 1 0]>>]"),
        ("cal-invalid", "[/CalRGB<</WhitePoint[0 1 1]>>]"),
        ("named", "/Book/ColorSpace<</Book/DeviceRGB>>"),
        ("missing", "/Unknown"),
        ("indexed", "[/Indexed/DeviceRGB 1<FF00000000FF>]"),
        ("short-index", "[/I/DeviceCMYK 99<1234>]"),
        ("lab-index", "[/I[/Lab] 1<818080FF0000>]"),
        ("none", "[/Separation/None/G/Identity]"),
        ("inks", "[/DeviceN[/Ink/None]/DeviceGray/Identity]"),
        ("empty-inks", "[/DeviceN[]/G/Identity]"),
        ("wrong-components", "[/Separation/A/DeviceRGB/Identity]"),
        ("color-depth", "[/I[/I[/I[/I[/I[/I[/I[/I/G 0<>]0<>]0<>]0<>]0<>]0<>]0<>]0<>]"),
    ] {
        emit(name, pdf(&format!("/CS{value}"), &[]), 257, 4);
    }
    emit("icc-lab", pdf("/CS[/ICCBased 4 0 R]", &[stream("/N 3/Alternate[/Lab]", &[])]), 257, 3);
    emit("icc-cmyk", pdf("/CS[/ICCBased 4 0 R]", &[stream("/N 4/Alternate/G", &[])]), 257, 4);
    emit("index-stream", pdf("/CS[/I/DeviceRGB 1 4 0 R]", &[stream("", &[0, 255, 0, 255, 0, 0])]), 257, 1);
    emit("separation", pdf(&format!("/CS[/Separation/A/DeviceRGB{POWER}]"), &[]), 257, 1);
    for (name, function) in [
        ("identity", "/Identity"),
        ("power", POWER),
        ("square", "<</FunctionType 2/Domain[-1 1]/C0[0 1]/C1[1 0]/N 2/Range[0 .75 .2 1]>>"),
        ("stitch", "<</FunctionType 3/Domain[0 1]/Functions[/Identity/Identity]/Bounds[.4]/Encode[0 1 1 0]>>"),
        ("stitch-missing", "<</FunctionType 3/Domain[0 1]/Functions[null/Identity]/Bounds[]/Encode[1 0]>>"),
        ("list", "[/Identity<</FunctionType 2/Domain[0 1]/C0[1]/C1[0]>>]"),
        ("empty", "[]"),
        ("depth", "[[[[[[[[/Identity]]]]]]]]"),
        ("short-domain", "<</FunctionType 2/Domain[1]>>"),
    ] {
        emit(name, pdf(&format!("/Fn{function}"), &[]), 257, 2);
    }
    for bits in [1, 2, 4, 8, 12, 16, 24, 32, 3] {
        let dictionary = format!(
            "/FunctionType 0/Domain[0 1 0 1]/Range[0 1 -3 3]/Size[2 3]/Encode[1 0 0 2]/Decode[-1 2 4 -4]/BitsPerSample {bits}"
        );
        let bytes: Vec<_> = (0..48).map(|i| (37 * i + 11) as u8).collect();
        emit(&format!("sample-{bits}"), pdf("/Fn 4 0 R", &[stream(&dictionary, &bytes)]), 257, 2);
    }
    for (name, size) in [
        ("unit-axis", "1 1 1 1 1 1"),
        ("oversize", "65536 65536 65536 65536 65536 65536"),
        ("six-axes", "2 2 2 2 2 2"),
        ("short-samples", "2 2 2 2 2 3"),
    ] {
        let dictionary =
            format!("/FunctionType 0/Domain[0 1 0 1 0 1 0 1 0 1 0 1]/Range[0 1]/Size[{size}]/BitsPerSample 1");
        emit(name, pdf("/Fn 4 0 R", &[stream(&dictionary, &[0xA5; 8])]), 129, 6);
    }
    let calc = "/FunctionType 4/Domain[-1 1 -1 1 -1 1]/Range[-1000000000 1000000000 -1000000000 1000000000 -1000000000 1000000000 -1000000000 1000000000]";
    for (name, code) in [
        ("branches", "dup 0 lt { neg } { 1 sub } ifelse true { 3 copy } if"),
        ("stack", "2 copy exch 2 index 3 -1 roll pop"),
        ("negative", "-3 copy -1 index -3 99 roll"),
        ("booleans", "true false or not 2 xor 7 and -3 bitshift"),
        ("shift", "-1 33 bitshift 1 -99 bitshift"),
        ("round", "-.5 round -1.5 round -1.9 truncate 2.9 cvi cvr"),
        ("unary", "abs neg ceiling exch floor -1 sqrt"),
        ("trig", "0 sin 0 cos 1 ln 1 log"),
        ("binary", "dup mul 1 add 2 div 5 2 idiv 7 3 mod 2 3 exp"),
        ("angle", "0 1 atan"),
        ("zero-divisor", "0 mod 0 div 0 idiv"),
        ("compare", "2 copy eq 3 2 ne 1 3 gt 2 2 ge"),
        ("compare-2", "2 copy lt exch 4 le"),
        ("underflow", "pop pop pop pop 1 add"),
        ("unknown", "dup exit"),
        ("misplaced", "ifelse"),
    ] {
        emit(name, pdf("/Fn 4 0 R", &[stream(calc, format!("{{ {code} }}").as_bytes())]), 257, 3);
    }
    for (name, code) in [
        ("long-code", "pop ".repeat(65536)),
        ("step-limit", "1 pop ".repeat(10000)),
        ("copy-limit", format!("{} 128 copy 1", "3 ".repeat(245))),
        ("block-depth", format!("{} 1 {}", "{".repeat(32), "}".repeat(32))),
    ] {
        emit(name, pdf("/Fn 4 0 R", &[stream(calc, format!("{{ {code} }}").as_bytes())]), 1, 3);
    }
    let recursive = format!("<</FunctionType 3/Domain[0 1]/Bounds[]/Encode[0 1]/Functions[{}]>>", "4 0 R ".repeat(60));
    emit("self-reference", pdf("/Fn 4 0 R", &[recursive.into_bytes()]), 1, 1);
    emit("large-list", pdf(&format!("/Fn[{}]", "/Identity".repeat(33)), &[]), 1, 1);
}

fn run(data: &[u8], count: usize, mut state: u64, width: usize) -> (u64, usize, u128) {
    let Some(mut file) = File::open(data) else { return (0, 0, 0) };
    file.budget = Budget::new(PAGE_WORK, &|| false);
    let resources = file.pages[0].resources.clone();
    let f = Function::read(resources.get("Fn"), &mut file);
    let c = ColorSpace::read(resources.get("CS"), &resources, &mut file);
    let mut value = 14695981039346656037u64;
    let mut hash = |bits: u64| {
        value = (value ^ bits).wrapping_mul(1099511628211);
    };
    hash(f.as_ref().map_or(0, Function::outputs) as u64);
    hash(c.as_ref().map_or(0, ColorSpace::cost) as u64);
    hash(c.as_ref().map_or(0, ColorSpace::components) as u64);
    if let Some(c) = &c {
        for x in c.start().into_iter().chain(c.ranges(8)) {
            hash(x.to_bits());
        }
    }
    let mut input = vec![0.0; width];
    let mut output = [0.0; 32];
    let start = Instant::now();
    for _ in 0..count {
        for x in &mut input {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            *x = ((state >> 48) as f64 - 8192.0) / 49152.0;
        }
        if let Some(f) = &f {
            for x in f.evaluate(&input, &mut output, &mut file.budget) {
                hash(x.to_bits());
            }
        }
        if let Some(c) = &c {
            for x in c.color(&input, &mut file.budget) {
                hash(u64::from(x.to_bits()));
            }
        }
    }
    (value, file.budget.left(), start.elapsed().as_nanos())
}

fn main() {
    let arguments: Vec<_> = env::args_os().skip(1).collect();
    if arguments.first().is_some_and(|arg| arg == "--bench") {
        let count = arguments[1].to_string_lossy().parse().expect("number of evaluations");
        let (hash, left, elapsed) = run(&workload(), count, SEED, 3);
        println!("{hash} {left} {elapsed}");
        return;
    }
    if let Some(path) = arguments.first() {
        let dir = Path::new(path);
        fs::create_dir_all(dir).expect("create PDF directory");
        let mut index = String::new();
        cases(|name, data, count, width| {
            fs::write(dir.join(format!("{name}.pdf")), data).expect("export PDF");
            writeln!(&mut index, "{name} {count} {SEED} {width}").expect("write index");
        });
        fs::write(dir.join("cases.txt"), index).expect("export index");
        return;
    }
    let mut expected = include_str!("../tests/colors.txt").lines();
    let mut seen = 0;
    cases(|name, data, count, width| {
        let (hash, left, _) = run(&data, count, SEED, width);
        assert_eq!(expected.next(), Some(format!("{name} {hash} {left}").as_str()));
        seen += 1;
    });
    assert!(expected.next().is_none());
    println!("{seen} color space and function cases match Swift");
}

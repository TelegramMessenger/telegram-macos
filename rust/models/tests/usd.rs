use std::cell::RefCell;
use std::collections::HashMap;
use telegram_models::{Limits, NoResources, Resources, Texture, read, usd};

struct Files(HashMap<String, Vec<u8>>);

impl Resources for Files {
    fn file(&self, path: &str, maximum: usize) -> Option<Vec<u8>> {
        self.0.get(path).filter(|data| data.len() <= maximum).cloned()
    }

    fn texture(&self, data: &[u8], _: usize) -> Option<Texture> {
        if data.len() < 2 {
            return None;
        }
        let (width, height) = (usize::from(data[0]) % 5, usize::from(data[1]) % 5);
        if width == 0 || height == 0 {
            return None;
        }
        let mut pixels: Vec<u8> = (0..width * height * 4).map(|index| data[(index + 2) % data.len()]).collect();
        if data[0] & 0x80 != 0 {
            pixels.push(0);
        }
        Some(Texture { width, height, pixels })
    }
}

fn limits(index: usize) -> Limits {
    match index {
        0 => Limits::STANDARD,
        1 => Limits::PLUGIN,
        2 => Limits::UNTRUSTED,
        _ => Limits {
            max_file_size: 4096,
            max_meshes: 2,
            max_materials: 2,
            max_textures: 1,
            max_vertices: 30,
            max_triangles: 12,
            max_texture_dimension: 3,
            max_texture_bytes: 100,
            max_payload_bytes: 1500,
            ..Limits::UNTRUSTED
        },
    }
}

fn unhex(text: &str) -> Vec<u8> {
    text.as_bytes()
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).expect("hex"), 16).expect("hex"))
        .collect()
}

fn fingerprint(bytes: &[u8]) -> String {
    let hash = bytes
        .iter()
        .fold(0xcbf2_9ce4_8422_2325u64, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x0000_0100_0000_01b3));
    format!("{}:{hash:016x}", bytes.len())
}

const HALF_CLEAR: &str = "516:3adec90cf62fd3a0";

#[test]
fn answers_recorded_from_swift() {
    let lines: Vec<&str> = include_str!("usd.txt").lines().collect();
    assert!(lines.len() > 30);
    for line in &lines {
        let fields: Vec<&str> = line.split('\t').collect();
        let data = unhex(fields[2]);
        let files = fields[3]
            .split(',')
            .filter_map(|pair| pair.split_once(':'))
            .map(|(name, content)| (String::from_utf8(unhex(name)).expect("name"), unhex(content)))
            .collect();
        let result = read(&data, fields[0], limits(fields[1].parse().expect("limit")), &Files(files));
        let recorded_for = if cfg!(all(target_vendor = "apple", target_arch = "aarch64")) { fields.len() - 1 } else { 5 };
        let answer = match result {
            Ok(mut payload) => {
                if fields[recorded_for] == HALF_CLEAR {
                    assert_eq!(payload.materials[0].color[3], 0.5);
                    payload.materials[0].color[3] = 1.0;
                }
                fingerprint(&payload.encode())
            }
            Err(error) => format!("!{}", error.name()),
        };
        assert_eq!(answer, fields[recorded_for], "{} limit {} {}", fields[0], fields[1], fields[2]);
    }
}

#[test]
fn damaged_files_are_refused_without_a_panic() {
    let lines: Vec<&str> = include_str!("usd.txt").lines().filter(|line| !line.contains("\t!")).take(12).collect();
    for line in lines {
        let data = unhex(line.split('\t').nth(2).expect("data"));
        let files = Files(HashMap::new());
        for end in 0..data.len() {
            let _ = read(&data[..end], "usdc", Limits::STANDARD, &files);
        }
        for at in 0..data.len() {
            for value in [0u8, 1, 0x7f, 0x80, 0xff] {
                let mut copy = data.clone();
                copy[at] = value;
                let _ = read(&copy, "usdc", Limits::STANDARD, &files);
            }
        }
    }
}

#[test]
fn a_doubled_key_of_a_dictionary_takes_the_last_value() {
    let mut text = String::from("#usda 1.0\ndef \"A\" (\n customData = {\n");
    for index in 0..20 {
        text.push_str(&format!("int k{index} = {index}\n"));
    }
    text.push_str("int k0 = 7\n}\n) {\n}\n");
    let dump = usd::dump::layer(text.as_bytes()).expect("layer");
    assert_eq!(dump.matches("k0:").count(), 1, "{dump}");
    assert!(dump.contains("k0:n401c000000000000"), "{dump}");
}

#[test]
fn the_deepest_composition_fits_a_small_stack() {
    let mut text = String::from("#usda 1.0\n(\n defaultPrim = \"D0\"\n)\n");
    for index in 0..61 {
        text.push_str(&format!("def Xform \"D{index}\" {{\n"));
    }
    text.push_str("def Xform \"end\" (\n references = </C0>\n) {\n}\n");
    text.push_str(&"}\n".repeat(61));
    for index in 0..61 {
        text.push_str(&format!("def \"C{index}\" (\n references = </C{}>\n) {{\n}}\n", index + 1));
    }
    let nested = format!("{}1{}", "[".repeat(61), "]".repeat(61));
    let dictionaries = format!("{}{}", "{ dictionary d = ".repeat(60), "{}".to_string() + &" }".repeat(60));
    text.push_str(&format!("def Mesh \"C61\" (\n a = {nested}\n b = {dictionaries}\n) {{\n"));
    text.push_str("int[] faceVertexCounts = [3]\nint[] faceVertexIndices = [0, 1, 2]\n");
    text.push_str("point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n}\n");
    let thread = std::thread::Builder::new().stack_size(512 * 1024);
    let handle = thread.spawn(move || read(text.as_bytes(), "usda", Limits::STANDARD, &NoResources).map(|_| ()));
    assert_eq!(handle.expect("thread").join().expect("no overflow"), Ok(()));
}

#[test]
fn an_animation_with_different_key_times_is_mixed_for_each_joint() {
    let text = br#"#usda 1.0
( defaultPrim = "W"
  timeCodesPerSecond = 1 )
def SkelRoot "W" {
 def Skeleton "S" {
  uniform token[] joints = ["a", "a/b"]
  uniform matrix4d[] bindTransforms = [((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1)), ((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1))]
 }
 def SkelAnimation "A" {
  uniform token[] joints = ["a/b", "a"]
  float3[] translations.timeSamples = { 0: [(0,0,0), (8,0,0)], 4: [(4,8,0), (0,0,0)] }
  quatf[] rotations.timeSamples = { 1: [(1,0,0,0), (1,0,0,0)], 2: [(-1,0,0,0), (0,1,0,0)] }
  half3[] scales = [(1,2,1), (3,1,1)]
 }
 def Mesh "M" {
  int[] faceVertexCounts = [3]
  int[] faceVertexIndices = [0, 1, 2]
  point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
  int[] primvars:skel:jointIndices = [0, 0, 0] ( elementSize = 1 interpolation = "vertex" )
  float[] primvars:skel:jointWeights = [1, 1, 1] ( elementSize = 1 interpolation = "vertex" )
  rel skel:skeleton = </W/S>
 }
}
"#;
    let payload = read(text, "usda", Limits::STANDARD, &NoResources).expect("model");
    let [parent, child] = payload.animations[0].tracks.as_slice() else { panic!("tracks") };
    assert_eq!(child.times, [0., 1., 2., 4.]);
    assert_eq!(child.translations, [0., 0., 0., 1., 2., 0., 2., 4., 0., 4., 8., 0.]);
    assert_eq!(parent.translations, [8., 0., 0., 6., 0., 0., 4., 0., 0., 0., 0., 0.]);
    assert_eq!(child.scales, [1., 2., 1.].repeat(4));
    assert_eq!(parent.rotations[..8], [0., 0., 0., 1.].repeat(2));
    assert_eq!(parent.rotations[8..], [1., 0., 0., 0.].repeat(2));
}

fn package(files: &[(&str, &[u8])]) -> Vec<u8> {
    let (mut bytes, mut directory) = (Vec::new(), Vec::new());
    for (name, data) in files {
        let size = (data.len() as u32).to_le_bytes();
        let sizes = [[0; 4], size, size, (name.len() as u32).to_le_bytes()].concat();
        directory.extend([b"PK\x01\x02".as_slice(), &[0; 12], &sizes, &[0; 10]].concat());
        directory.extend((bytes.len() as u32).to_le_bytes());
        directory.extend(name.bytes());
        bytes.extend([b"PK\x03\x04".as_slice(), &[0; 10], &sizes, name.as_bytes(), data].concat());
    }
    let count = (files.len() as u16).to_le_bytes();
    let place = [directory.len() as u32, bytes.len() as u32].map(u32::to_le_bytes).concat();
    bytes.extend([directory.as_slice(), b"PK\x05\x06", &[0; 4], &count, &count, &place, &[0; 2]].concat());
    bytes
}

const TRIANGLE: &[u8] = br#"#usda 1.0
( defaultPrim = "M" )
def Mesh "M" {
    int[] faceVertexCounts = [3]
    int[] faceVertexIndices = [0, 1, 2]
    point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
}
"#;

#[test]
fn a_reference_can_select_a_non_root_layer_in_a_packaged_model() {
    let empty = b"#usda 1.0\n( defaultPrim = \"Root\" )\ndef Xform \"Root\" {}\n";
    let parts = package(&[("empty.usda", empty), ("triangle.usda", TRIANGLE)]);
    let meshes = |target: &str| {
        let root =
            format!("#usda 1.0\n( defaultPrim = \"Model\" )\ndef \"Model\" ( prepend references = @{target}@ ) {{}}\n");
        let data = package(&[("root.usda", root.as_bytes()), ("0/parts.usdz", &parts)]);
        read(&data, "usdz", Limits::STANDARD, &NoResources).map(|model| model.meshes.len())
    };
    assert_eq!(meshes("0/parts.usdz[triangle.usda]"), Ok(1));
    assert_eq!(meshes("0/parts.usdz"), Err(telegram_models::Error::EmptyModel));
    assert_eq!(meshes("0/parts.usdz[missing.usda]"), Err(telegram_models::Error::EmptyModel));
}

#[test]
fn a_reference_matches_usdz_package_extension_case_insensitively() {
    let empty = b"#usda 1.0\n( defaultPrim = \"Root\" )\ndef Xform \"Root\" {}\n";
    let parts = package(&[("empty.usda", empty), ("triangle.usda", TRIANGLE)]);
    for package_name in ["0/parts.USDZ", "0/parts.Usdz", "0/\u{044e}.USDZ"] {
        let root = format!(
            "#usda 1.0\n( defaultPrim = \"Model\" )\ndef \"Model\" ( prepend references = @{package_name}[triangle.usda]@ ) {{}}\n"
        );
        let data = package(&[("root.usda", root.as_bytes()), (package_name, &parts)]);
        let model = read(&data, "usdz", Limits::STANDARD, &NoResources).unwrap();
        assert_eq!(model.meshes.len(), 1, "{package_name}");
    }
}

fn named_package(member: &[u8]) -> (Vec<u8>, usize) {
    let root = b"#usda 1.0\ndef \"Model\" ( references = @parts.usdz[model.usdz]@ ) {}\n";
    let parts = package(&[("model.usdz", member)]);
    let data = package(&[("root.usda", root), ("parts.usdz", &parts)]);
    let bytes = data.len() + root.len() + parts.len() + member.len();
    (data, bytes)
}

#[test]
fn the_byte_limit_includes_the_package_of_a_named_layer() {
    let mut layer = TRIANGLE.to_vec();
    layer.extend([b' '; 1024]);
    let model = package(&[("triangle.usda", &layer)]);
    let (data, bytes) = named_package(&model);
    let limit = (bytes + layer.len()) / 3;
    assert!(data.len() < limit);
    let meshes = |size: usize| {
        let limits = Limits { max_file_size: size as u64, ..Limits::STANDARD };
        read(&data, "usdz", limits, &NoResources).map(|model| model.meshes.len())
    };
    assert_eq!(meshes(limit), Ok(1));
    assert_eq!(meshes(limit - 1), Err(telegram_models::Error::TooLarge));
}

#[test]
fn a_named_package_counts_as_the_first_level_of_nesting() {
    let mut model = package(&[("triangle.usda", TRIANGLE)]);
    for _ in 0..2 {
        model = package(&[("inner.usdz", &model)]);
    }
    let meshes =
        |member| read(&named_package(member).0, "usdz", Limits::STANDARD, &NoResources).map(|m| m.meshes.len());
    assert_eq!(meshes(&model), Ok(1));
    assert_eq!(meshes(&package(&[("inner.usdz", &model)])), Err(telegram_models::Error::TooComplex));
}

#[test]
fn named_layers_share_the_outer_package_count_and_can_refer_back_to_their_package() {
    let meshes = |count| {
        let mut root = String::from("#usda 1.0\n");
        let mut packages = Vec::new();
        for i in 0..count {
            let name = format!("p{i}.usdz");
            root.push_str(&format!("def \"M{i}\" ( references = @{name}[part.usda]@ ) {{}}\n"));
            let part = format!(
                "#usda 1.0\n( defaultPrim = \"Part\"\n subLayers = [@../{name}[part.usda]@] )\n\
                 def \"Part\" ( references = @../{name}[triangle.usda]@ ) {{}}\n"
            );
            packages.push((name, package(&[("part.usda", part.as_bytes()), ("triangle.usda", TRIANGLE)])));
        }
        let mut files = vec![("root.usda", root.as_bytes())];
        files.extend(packages.iter().map(|(name, data)| (name.as_str(), data.as_slice())));
        read(&package(&files), "usdz", Limits::STANDARD, &NoResources).map(|model| model.meshes.len())
    };
    assert_eq!(meshes(15), Ok(15));
    assert_eq!(meshes(16), Err(telegram_models::Error::TooComplex));
}

struct Seen(Vec<u8>, RefCell<Vec<(usize, Vec<u8>)>>);

impl Resources for Seen {
    fn file(&self, path: &str, _: usize) -> Option<Vec<u8>> {
        (path == "outer.usdz").then(|| self.0.clone())
    }

    fn texture(&self, data: &[u8], _: usize) -> Option<Texture> {
        self.1.borrow_mut().push((data.as_ptr() as usize, data.to_vec()));
        None
    }
}

#[test]
fn pictures_of_a_package_are_read_where_they_are() {
    let model = br#"#usda 1.0
( defaultPrim = "M" )
def Mesh "M" {
 int[] faceVertexCounts = [3]
 int[] faceVertexIndices = [0, 1, 2]
 point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
 rel material:binding = </M/L>
 def Material "L" {
  token outputs:surface.connect = </M/L/P.outputs:surface>
  def Shader "P" {
   uniform token info:id = "UsdPreviewSurface"
   color3f inputs:diffuseColor.connect = </M/L/T.outputs:rgb>
   token outputs:surface
  }
  def Shader "T" {
   uniform token info:id = "UsdUVTexture"
   asset inputs:file = @pictures/one.png@
   float3 outputs:rgb
  }
 }
}
"#;
    let inner = package(&[("model.usda", model), ("pictures/one.png", b"the picture")]);
    let outer = package(&[("inner.usdz", &inner), ("other", b"rest")]);
    let named = b"#usda 1.0\n( defaultPrim = \"R\" )\ndef \"R\" ( references = @outer.usdz@ ) {}\n";
    for (data, format) in [(&inner, "usdz"), (&outer, "usdz"), (&named.to_vec(), "usda")] {
        let seen = Seen(outer.clone(), RefCell::default());
        assert_eq!(read(data, format, Limits::STANDARD, &seen).expect("model").meshes.len(), 1);
        let seen = seen.1.into_inner();
        let [(place, picture)] = seen.as_slice() else { panic!("{} pictures", seen.len()) };
        assert_eq!(picture, b"the picture");
        assert_eq!(format == "usdz", data.as_ptr_range().contains(&(*place as *const u8)));
    }
}

#[test]
fn a_mesh_with_a_display_colour_for_each_face_shows_them() {
    let colours = |colours: &str, indices: &str| {
        let text = format!(
            "#usda 1.0\ndef Mesh \"A\" {{\n int[] faceVertexCounts = [4, 3, 3]\n int[] faceVertexIndices = [0,1,2,3, 0,1,4, 1,2,4]\n point3f[] points = [(0,0,0), (1,0,0), (1,1,0), (0,1,0), (0,0,1)]\n color3f[] primvars:displayColor = {colours} (\n interpolation = \"uniform\"\n )\n{indices}}}\n"
        );
        let payload = read(text.as_bytes(), "usda", Limits::STANDARD, &NoResources).expect("model");
        let shown =
            payload.meshes.iter().map(|mesh| (payload.materials[mesh.material as usize].color, mesh.indices.len() / 3));
        shown.collect::<Vec<_>>()
    };
    let expected = [([1.0, 0.0, 0.0, 1.0], 3), ([0.0, 0.0, 1.0, 1.0], 1)];
    assert_eq!(colours("[(1,0,0), (0,0,1), (1,0,0)]", ""), expected);
    assert_eq!(colours("[(1,0,0), (0,0,1)]", " int[] primvars:displayColor:indices = [0, 1, 0]\n"), expected);
    assert_eq!(colours("[(1,0,0), (0,0,1)]", ""), [([1.0; 4], 4)]);
}

#[test]
fn a_mesh_without_a_material_has_its_display_colour() {
    let mesh = |name: &str, extra: &str| {
        format!(
            "def Mesh \"{name}\" {{\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]\n{extra}}}\n"
        )
    };
    let red = " color3f[] primvars:displayColor = [(1, 0, 0)]\n float[] primvars:displayOpacity = [0.5]\n";
    let blue = " color3f[] primvars:displayColor = [(0,0,1), (0,0,1), (0,0,1)] (\n interpolation = \"vertex\"\n )\n";
    let mixed = " color3f[] primvars:displayColor = [(0,0,1), (0,1,0), (0,0,1)]\n";
    let unresolved = " color3f[] primvars:displayColor = [(0,1,0)]\n rel material:binding = </Nothing>\n";
    let text = [("A", red), ("B", blue), ("C", mixed), ("D", unresolved), ("E", "")]
        .map(|(name, extra)| mesh(name, extra))
        .concat();
    let payload = read(format!("#usda 1.0\n{text}").as_bytes(), "usda", Limits::STANDARD, &NoResources).expect("model");
    let colors: Vec<[f32; 4]> =
        payload.meshes.iter().map(|mesh| payload.materials[mesh.material as usize].color).collect();
    assert_eq!(colors, [[1.0, 0.0, 0.0, 0.5], [0.0, 0.0, 1.0, 1.0], [1.0; 4], [0.0, 1.0, 0.0, 1.0], [1.0; 4]]);
}

#[test]
fn a_mesh_has_the_constant_display_colour_of_its_parent() {
    let mesh = |name: &str, extra: &str| {
        format!(
            "def Mesh \"{name}\" {{\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]\n{extra}}}\n"
        )
    };
    let group = |name: &str, colour: &str, inside: String| {
        format!("def Xform \"{name}\" {{\n color3f[] primvars:displayColor = {colour}\n{inside}}}\n")
    };
    let own = " color3f[] primvars:displayColor = [(0,0,1)]\n";
    let red = format!("def Xform \"Deeper\" {{\n{}}}\n{}", mesh("A", ""), mesh("B", own));
    let varying = "[(1,0,0)] (\n interpolation = \"vertex\"\n )";
    let text = group("Red", "[(1,0,0)]", red) + &group("Varying", varying, mesh("C", ""));
    let payload = read(format!("#usda 1.0\n{text}").as_bytes(), "usda", Limits::STANDARD, &NoResources).expect("model");
    let colors: Vec<[f32; 4]> =
        payload.meshes.iter().map(|mesh| payload.materials[mesh.material as usize].color).collect();
    assert_eq!(colors, [[1.0, 0.0, 0.0, 1.0], [0.0, 0.0, 1.0, 1.0], [1.0; 4]]);
}

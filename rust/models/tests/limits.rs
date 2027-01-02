use telegram_models::{
    Assembly, Corner, Error, Limits, MeshSource, NoResources, math, read, read_with_threads, swift_double, swift_float,
};

fn unbounded() -> Limits {
    Limits {
        max_file_size: u64::MAX,
        max_triangles: usize::MAX / 8,
        max_vertices: usize::MAX / 8,
        max_payload_bytes: usize::MAX,
        ..Limits::STANDARD
    }
}

fn binary_header(count: u32) -> Vec<u8> {
    let mut file = vec![0u8; 80];
    file.extend_from_slice(&count.to_le_bytes());
    file
}

#[test]
fn a_header_that_promises_four_billion_triangles_reserves_nothing() {
    let file = binary_header(u32::MAX);
    assert_eq!(read(&file, "stl", unbounded(), &NoResources), Err(Error::Malformed));
    assert_eq!(read(&file, "stl", Limits::STANDARD, &NoResources), Err(Error::TooComplex));
}

#[test]
fn counts_of_elements_that_cannot_fit_in_the_file_are_refused_before_any_allocation() {
    let text = b"ply\nformat binary_little_endian 1.0\nelement vertex 4000000000\nproperty float x\nproperty float y\nproperty float z\nend_header\n";
    assert_eq!(read(text, "ply", unbounded(), &NoResources), Err(Error::Malformed));
    assert_eq!(read(text, "ply", Limits::STANDARD, &NoResources), Err(Error::Malformed));
}

#[test]
fn the_size_of_the_file_is_checked_first() {
    let limits = Limits { max_file_size: 10, ..Limits::STANDARD };
    assert_eq!(read(&[0u8; 11], "obj", limits, &NoResources), Err(Error::TooLarge));
    assert_eq!(read(&[], "obj", Limits::STANDARD, &NoResources), Err(Error::EmptyModel));
    assert_eq!(read(b"x", "gltf", Limits::STANDARD, &NoResources), Err(Error::UnsupportedFormat));
}

#[test]
fn the_triangle_limit_counts_across_threads() {
    let mut text = String::from("solid t\n");
    for _ in 0..40 {
        text.push_str("facet normal 0 0 1\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendfacet\n");
    }
    let limits = Limits { max_triangles: 39, ..Limits::STANDARD };
    for threads in [1, 2, 7] {
        assert_eq!(read_with_threads(text.as_bytes(), "stl", limits, &NoResources, threads), Err(Error::TooComplex));
        assert!(read_with_threads(text.as_bytes(), "stl", Limits::STANDARD, &NoResources, threads).is_ok());
    }
}

#[test]
fn a_polygon_longer_than_the_ear_limit_is_fanned() {
    let mut text = String::new();
    for index in 0..200 {
        let angle = f64::from(index) * std::f64::consts::TAU / 200.0;
        text.push_str(&format!("v {} {} 0\n", angle.cos(), angle.sin()));
    }
    text.push('f');
    for index in 1..=200 {
        text.push_str(&format!(" {index}"));
    }
    text.push('\n');
    let payload = read(text.as_bytes(), "obj", Limits::STANDARD, &NoResources).expect("a fan");
    assert_eq!(payload.meshes[0].indices.len(), 198 * 3);
}

#[test]
fn a_mirroring_transform_turns_the_triangles_around() {
    let source = MeshSource { positions: vec![0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0], ..MeshSource::default() };
    let corners = [Corner::new(0), Corner::new(1), Corner::new(2)];
    let mut mirror = math::IDENTITY;
    mirror[0] = -1.0;
    let mut assembly = Assembly::new(Limits::STANDARD, &NoResources);
    let material = assembly.default_material().expect("material");
    assembly.add(&source, &corners, &mirror, material).expect("added");
    let payload = assembly.finish(None, Vec::new()).expect("payload");
    assert_eq!(payload.meshes[0].positions, [0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0]);
    assert_eq!(payload.meshes[0].indices, [0, 1, 2]);
}

#[test]
fn the_largest_polygon_and_the_longest_text_run_on_a_small_stack() {
    let mut text = String::new();
    for index in 0..128 {
        let angle = f64::from(index) * std::f64::consts::TAU / 128.0;
        text.push_str(&format!("v {} {} 0\n", angle.cos(), angle.sin() * (1.0 + f64::from(index % 3) * 0.2)));
    }
    text.push('f');
    for index in 1..=128 {
        text.push_str(&format!(" {index}"));
    }
    let facets =
        "solid t\n".to_owned() + &"facet normal 0 0 1\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendfacet\n".repeat(50);
    let worker = std::thread::Builder::new()
        .stack_size(512 * 1024)
        .spawn(move || {
            assert!(read(text.as_bytes(), "obj", Limits::STANDARD, &NoResources).is_ok());
            assert!(read_with_threads(facets.as_bytes(), "stl", Limits::STANDARD, &NoResources, 7).is_ok());
            assert!(read_with_threads(text.as_bytes(), "obj", Limits::STANDARD, &NoResources, 7).is_ok());
        })
        .expect("thread");
    worker.join().expect("no overflow of the stack");
}

#[test]
fn small_groups_among_many_unused_vertices_are_read_the_same() {
    let text = |unused: usize| {
        let mut text = "v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\n".to_owned() + &"v 0 0 0\n".repeat(unused);
        for group in 0..8 {
            text.push_str(&format!("usemtl {group}\nf 1 2 3\nf 1 2 4\nf 1 2 3\n"));
        }
        text
    };
    let read = |unused| read(text(unused).as_bytes(), "obj", Limits::STANDARD, &NoResources).expect("a model").encode();
    assert_eq!(read(0), read(1000));
}

#[test]
fn a_zero_byte_ends_a_number_only_on_apple_systems() {
    let apple = cfg!(target_vendor = "apple");
    assert_eq!(swift_float(b"1\0abc").is_some(), apple);
    assert_eq!(swift_double(b"1\0").is_some(), apple);
    assert_eq!(swift_float(b"1"), Some(1.0));
}

#[test]
fn parallel_positions_stop_before_a_continued_line_and_obey_the_vertex_limit() {
    let mut text = "v 0 0 0 # origin\r\n".repeat(8193);
    text.push_str("v 1 0 0# right\nv 0 \\\n1 0\nf -3 -2 -1\n");
    let load = |threads, max_vertices| {
        let limits = Limits { max_vertices, ..Limits::STANDARD };
        read_with_threads(text.as_bytes(), "obj", limits, &NoResources, threads).map(|model| model.encode())
    };
    let expected = load(1, 8195).unwrap();
    for threads in [0, 4] {
        assert_eq!(load(threads, 8195).unwrap(), expected);
        assert_eq!(load(threads, 8194), Err(Error::TooComplex));
    }
}

#[test]
fn repeated_ply_vertex_elements_obey_the_vertex_limit() {
    let mut text = String::from(
        "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement vertex 2\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n",
    );
    text.push_str("0 0 0\n1 0 0\n0 1 0\n0 0 1\n1 1 0\n3 0 1 2\n");
    let load = |max_vertices| {
        let limits = Limits { max_vertices, ..Limits::STANDARD };
        read(text.as_bytes(), "ply", limits, &NoResources)
    };
    assert!(load(5).is_ok());
    assert_eq!(load(4), Err(Error::TooComplex));
}

#[test]
fn invalid_model_text_is_refused() {
    let ply = "ply\nformat ascii 1.0\n";
    let position = "property float x\nproperty float y\nproperty float z\n";
    let mut references = String::from("#usda 1.0\ndef \"P0\" { def Mesh \"M\" {} }\n");
    for level in 1..=30 {
        let parent = level - 1;
        references.push_str(&format!(
            "def \"P{level}\" {{ def \"a\" (references = </P{parent}>) {{}}\n def \"b\" (references = </P{parent}>) {{}} }}\n"
        ));
    }
    let cases = [
        ("obj", "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 4000000000\n".to_owned()),
        ("obj", "v nan 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".to_owned()),
        ("obj", "v 0 0 0\nf -9 -9 -9\n".to_owned()),
        ("ply", format!("{ply}element vertex 4000000000\n{position}end_header\n")),
        ("ply", format!("{ply}element vertex 3\n{position}element face 4000000000\nproperty list uint int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n4000000000 0\n")),
        ("usda", "#usda 1.0\n".to_owned() + &"def Xform \"a\" {\n".repeat(4000)),
        ("usda", "#usda 1.0\ndef Mesh \"M\" { point3f[] points = ".to_owned() + &"[".repeat(100_000)),
        ("usda", "#usda 1.0\ndef \"A\" (references = </B>) {}\ndef \"B\" (references = </A>) {}\n".to_owned()),
        ("usda", "#usda 1.0\ndef \"A\" { def \"B\" (references = </A>) {} }\n".to_owned()),
        ("usda", "#usda 1.0\ndef Mesh \"M\" { point3f[] points = [(0, 0, 0)]\n int[] faceVertexCounts = [2000000000]\n int[] faceVertexIndices = [0] }\n".to_owned()),
        ("usda", references),
    ];
    for (format, text) in cases {
        assert!(read(text.as_bytes(), format, Limits::STANDARD, &NoResources).is_err(), "{text:.120}");
    }
}

#[test]
fn invalid_model_binary_counts_are_refused() {
    let mut stl = binary_header(u32::MAX);
    stl.extend_from_slice(&[0; 50]);
    assert!(read(&stl, "stl", Limits::STANDARD, &NoResources).is_err());
    for header in [b"PXR-USDC".as_slice(), b"PK\x03\x04"] {
        let mut bytes = header.to_vec();
        bytes.extend_from_slice(&[0xff; 200]);
        assert!(read(&bytes, "usdz", Limits::STANDARD, &NoResources).is_err(), "{header:?}");
    }
}

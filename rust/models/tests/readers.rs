use loom_model_payload::Limits as ViewerLimits;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use telegram_models::{
    Error, Lighting, Limits, Mesh, NoResources, Payload, Resources, Texture, picture, read, read_with_threads,
};

struct Given<F, T>(F, T);

impl<F: Fn(&str) -> Option<Vec<u8>>, T: Fn(&[u8]) -> Option<Texture>> Resources for Given<F, T> {
    fn file(&self, path: &str, maximum: usize) -> Option<Vec<u8>> {
        (self.0)(path).filter(|data| data.len() <= maximum)
    }

    fn texture(&self, data: &[u8], _: usize) -> Option<Texture> {
        (self.1)(data)
    }
}

fn files<F: Fn(&str) -> Option<Vec<u8>>>(file: F) -> impl Resources {
    Given(file, |_: &[u8]| None)
}

fn model(text: &str, format: &str) -> Payload {
    read(text.as_bytes(), format, Limits::STANDARD, &NoResources).expect("model")
}

fn usda(text: &str) -> Payload {
    model(&format!("#usda 1.0\n{text}"), "usda")
}

fn vertices(mesh: &Mesh) -> usize {
    mesh.positions.len() / 3
}

fn close(value: f32, expected: f32, accuracy: f32) {
    assert!((value - expected).abs() <= accuracy, "{value} is not {expected}");
}

fn area(mesh: &Mesh) -> f32 {
    let point = |corner: u32| [mesh.positions[corner as usize * 3], mesh.positions[corner as usize * 3 + 1]];
    mesh.indices
        .as_chunks::<3>()
        .0
        .iter()
        .map(|face| {
            let [a, b, c] = face.map(point);
            let turn = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
            assert!(turn > 0.0, "{face:?}");
            turn / 2.0
        })
        .sum()
}

fn corners(mesh: &Mesh) -> Vec<[f32; 4]> {
    mesh.indices
        .iter()
        .map(|index| {
            let at = *index as usize;
            [
                mesh.positions[at * 3],
                mesh.positions[at * 3 + 1],
                mesh.texcoords[at * 2],
                1.0 - mesh.texcoords[at * 2 + 1],
            ]
        })
        .collect()
}

fn triangle(name: &str, height: u32, inside: &str) -> String {
    format!(
        "def Mesh \"{name}\" {{\n{inside} point3f[] points = [(0, 0, 0), (1, 0, 0), (0, {height}, 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n}}\n"
    )
}

const SQUARE: &str = "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\n";
const QUAD: &str = "point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]\nint[] faceVertexCounts = [3, 3]\nint[] faceVertexIndices = [0, 1, 2, 0, 2, 3]\n";

#[test]
fn texture_rows_start_at_the_top() {
    let payload = usda(
        "def Mesh \"Quad\" {\npoint3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]\nint[] faceVertexCounts = [4]\nint[] faceVertexIndices = [0, 1, 2, 3]\ntexCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (interpolation = \"vertex\")\n}\n",
    );
    assert_eq!(payload.meshes[0].texcoords, [0.0, 1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0]);
}

#[test]
fn openusd_hole_indices_skip_faces_in_plain_triangle_meshes() {
    let payload = model(include_str!("openusd_hole_indices.usda"), "usda");
    let plain = payload.meshes.iter().find(|mesh| mesh.positions[1] < 10.0).unwrap();
    assert_eq!(plain.indices.len() / 3, 2);
    assert!(plain.positions.as_chunks::<3>().0.iter().all(|point| point[0] <= 1.0));
}

#[test]
fn openusd_hole_indices_skip_subset_faces_and_keep_uniform_uvs() {
    let payload = model(include_str!("openusd_hole_indices.usda"), "usda");
    let subset = payload.meshes.iter().find(|mesh| mesh.positions[1] >= 10.0 && mesh.positions[1] <= 12.0).unwrap();
    assert_eq!(subset.indices.len() / 3, 1);
    assert!(subset.positions.as_chunks::<3>().0.iter().all(|point| point[1] >= 12.0));
    assert_eq!(subset.texcoords, [0.875, 0.25].repeat(3));
}

#[test]
fn missing_obj_texcoords_do_not_drop_the_others() {
    let payload = model(&format!("{SQUARE}vt 1 0\nf 1/1 2/1 3/1\nf 1 3 4\n"), "obj");
    assert_eq!(payload.meshes[0].texcoords.len(), vertices(&payload.meshes[0]) * 2);
}

#[test]
fn roughness_written_by_model_io_is_read() {
    let resources = files(|_| Some(b"newmtl a\nroughness 0.5 0.5 0.5\n".to_vec()));
    let text = b"mtllib a.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl a\nf 1 2 3\n";
    let payload = read(text, "obj", Limits::STANDARD, &resources).expect("model");
    assert_eq!(payload.materials.iter().map(|material| material.roughness).collect::<Vec<_>>(), [0.5]);
}

#[test]
fn a_mirrored_transform_keeps_front_faces() {
    for scale in [1, -1] {
        let inside =
            format!(" float3 xformOp:scale = ({scale}, 1, 1)\n uniform token[] xformOpOrder = [\"xformOp:scale\"]\n");
        close(area(&usda(&triangle("Triangle", 1, &inside)).meshes[0]), 0.5, 1e-6);
    }
}

const OPENUSD_Z_UP: &str = include_str!("openusd_z_up.usda");

#[test]
fn openusd_z_up_rotates_geometry_and_normals() {
    let payload = model(OPENUSD_Z_UP, "usda");
    let mesh = &payload.meshes[0];
    assert_eq!(mesh.positions, [0.0, 10.0, -7.0, 1.0, 10.0, -7.0, 0.0, 13.0, -7.0]);
    assert_eq!(mesh.normals, [0.0, 0.0, 1.0].repeat(3));
    assert_eq!(mesh.indices, [0, 1, 2]);
}

#[test]
fn openusd_z_up_applies_after_reset_xform_stack() {
    let payload = model(OPENUSD_Z_UP, "usda");
    let mesh = &payload.meshes[1];
    assert_eq!(mesh.positions, [0.0, 3.0, -2.0, 1.0, 3.0, -2.0, 0.0, 6.0, -2.0]);
    assert_eq!(mesh.indices, [0, 1, 2]);
}

#[test]
fn openusd_y_up_and_default_keep_their_coordinates() {
    for text in [OPENUSD_Z_UP.replace("\"Z\"", "\"Y\""), OPENUSD_Z_UP.replace("    upAxis = \"Z\"\n", "")] {
        let payload = model(&text, "usda");
        assert_eq!(payload.meshes[0].positions, [0.0, 7.0, 10.0, 1.0, 7.0, 10.0, 0.0, 7.0, 13.0]);
    }
}

#[test]
fn a_door_in_a_flat_usd_wall_stays_open() {
    let wall = ["0, 0", "2, 0", "2, 2", "3, 2", "3, 0", "5, 0", "5, 3", "2.5, 5", "0, 3"];
    for start in 0..wall.len() {
        for orientation in ["rightHanded", "leftHanded"] {
            let mut points: Vec<String> =
                (0..wall.len()).map(|step| format!("({}, 0)", wall[(start + step) % wall.len()])).collect();
            if orientation == "leftHanded" {
                points.reverse();
            }
            let payload = usda(&format!(
                "def Mesh \"Wall\" {{\n point3f[] points = [{}]\n int[] faceVertexCounts = [9]\n int[] faceVertexIndices = [0, 1, 2, 3, 4, 5, 6, 7, 8]\n uniform token orientation = \"{orientation}\"\n}}\n",
                points.join(", ")
            ));
            assert_eq!(payload.meshes[0].indices.len(), 21);
            close(area(&payload.meshes[0]), 18.0, 1e-5);
        }
    }
}

#[test]
fn a_usd_plane_is_a_two_sided_rectangle() {
    for (axis, normal, size) in
        [("X", [1.0, 0.0, 0.0], [0.0, 6.0, 4.0]), ("Y", [0.0, 1.0, 0.0], [4.0, 0.0, 6.0]), ("Z", [0.0, 0.0, 1.0], [4.0, 6.0, 0.0])]
    {
        let payload = usda(&format!(
            "def Plane \"floor\" {{\n uniform token axis = \"{axis}\"\n double width = 4\n double length = 6\n}}\n"
        ));
        let mesh = &payload.meshes[0];
        for side in 0..3 {
            let values = mesh.positions.iter().skip(side).step_by(3);
            let low = values.clone().copied().fold(f32::MAX, f32::min);
            let high = values.copied().fold(f32::MIN, f32::max);
            assert_eq!((low, high), (-size[side] / 2.0, size[side] / 2.0));
        }
        assert!(mesh.normals.chunks(3).all(|found| found == normal));
        let turn: f32 = mesh
            .indices
            .as_chunks::<3>()
            .0
            .iter()
            .map(|face| {
                let [a, b, c] = face.map(|corner| &mesh.positions[corner as usize * 3..][..3]);
                let (u, v) = ([0, 1, 2].map(|i| b[i] - a[i]), [0, 1, 2].map(|i| c[i] - a[i]));
                let cross = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
                (0..3).map(|i| cross[i] * normal[i]).sum::<f32>() / 2.0
            })
            .sum();
        close(turn, 24.0, 1e-5);
        assert!(payload.materials[mesh.material as usize].double_sided);
    }
    close(area(&usda("def Plane \"floor\" {}\n").meshes[0]), 4.0, 1e-6);
}

#[test]
fn polygons_and_strips_are_triangulated() {
    let points = "0 0 0\n1 0 0\n1 1 0\n0 1 0\n0.5 2 0\n";
    let header =
        "ply\nformat ascii 1.0\nelement vertex 5\nproperty float x\nproperty float y\nproperty float z\n";
    let sources = [
        ("obj", format!("{SQUARE}v 0.5 2 0\nl 1 2\nf 1 2 3 5 4\n")),
        (
            "ply",
            format!(
                "{header}element face 1\nproperty list uchar int vertex_indices\nelement edge 1\nproperty int vertex1\nproperty int vertex2\nend_header\n{points}5 0 1 2 4 3\n0 1\n"
            ),
        ),
        (
            "ply",
            format!(
                "{header}element tristrips 1\nproperty list int int vertex_indices\nend_header\n{points}5 0 1 3 2 4\n"
            ),
        ),
    ];
    for (format, source) in sources {
        let payload = model(&source, format);
        assert_eq!(payload.meshes.iter().map(|mesh| mesh.indices.len()).collect::<Vec<_>>(), [9], "{source}");
        close(area(&payload.meshes[0]), 1.5, 1e-6);
    }
}

#[test]
fn notches_and_holes_of_a_face_stay_open() {
    let notch = [[0, 1], [0, -1], [1, -1], [1, 0], [2, 0], [2, 1]];
    let divided = [[0, 1], [0, 0], [0, -1], [1, -1], [1, 0], [2, 0], [2, 1], [1, 1]];
    let letter = [[0, 0], [1, 0], [1, 2], [2, 2], [2, 0], [3, 0], [3, 5], [2, 5], [2, 3], [1, 3], [1, 5], [0, 5]];
    let hole = [[0, 0], [4, 0], [4, 4], [3, 1], [2, 1], [2, 2], [3, 2], [3, 1], [4, 4], [0, 4]];
    let outlines = [(&notch[..], 3.0), (&divided[..], 3.0), (&letter[..], 11.0), (&hole[..], 15.0)];
    for ((outline, expected), angle) in outlines.iter().flat_map(|outline| [(outline, 0.0f64), (outline, 0.5)]) {
        let (sine, cosine) = angle.sin_cos();
        let count = outline.len();
        for start in 0..count {
            let points: Vec<String> = (0..count)
                .map(|step| {
                    let [x, y] = outline[(start + step) % count].map(f64::from);
                    format!("{:.6} {:.6} 0\n", x * cosine - y * sine, x * sine + y * cosine)
                })
                .collect();
            let face = |first: usize| (first..first + count).map(|corner| format!(" {corner}")).collect::<String>();
            let obj = format!("v {}f{}\n", points.join("v "), face(1));
            let ply = format!(
                "ply\nformat ascii 1.0\nelement vertex {count}\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n{}{count}{}\n",
                points.concat(),
                face(0)
            );
            for (format, source) in [("obj", obj), ("ply", ply)] {
                let payload = model(&source, format);
                assert_eq!(payload.meshes[0].indices.len(), (count - 2) * 3, "{source}");
                close(area(&payload.meshes[0]), *expected, 1e-4);
            }
        }
    }
}

#[test]
fn sublayers_and_nested_references_are_composed() {
    let body = format!("#usda 1.0\ndef Xform \"World\" {{\n{}}}\n", triangle("Body", 1, ""));
    let tire = format!("#usda 1.0\n{}", triangle("Tire", 3, ""));
    let layers = HashMap::from([
        ("geometry/body.usda", "#usda 1.0\n(\n subLayers = [@./parts/shape.usda@]\n)\ndef Xform \"World\" { def \"Copy\" (references = @parts/wheel.usda@</Wheel>) {} }\n"),
        ("geometry/parts/shape.usda", &body),
        ("geometry/parts/wheel.usda", "#usda 1.0\ndef \"Wheel\" (references = @../tire.usda@</Tire>) {}\n"),
        ("geometry/tire.usda", &tire),
    ]);
    let opened = RefCell::new(Vec::new());
    let resources = files(|path| {
        opened.borrow_mut().push(path.to_owned());
        layers.get(path).map(|text| text.as_bytes().to_vec())
    });
    let root = "#usda 1.0\n(\n subLayers = [\n @geometry/body.usda@ (offset = 1),\n @missing.usda@\n ]\n)\nover \"World\" { over \"Body\" { double3 xformOp:translate = (5, 0, 0)\n uniform token[] xformOpOrder = [\"xformOp:translate\"] } }\n";
    let payload = read(root.as_bytes(), "usda", Limits::STANDARD, &resources).expect("model");
    drop(resources);
    assert_eq!(
        payload.meshes.iter().map(|mesh| mesh.positions.as_slice()).collect::<Vec<_>>(),
        [[5.0, 0.0, 0.0, 6.0, 0.0, 0.0, 5.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 3.0, 0.0]]
    );
    let mut opened = opened.into_inner();
    opened.sort();
    let mut expected: Vec<&str> = layers.keys().copied().chain(["missing.usda"]).collect();
    expected.sort_unstable();
    assert_eq!(opened, expected);
}

#[test]
fn a_point_instancer_places_every_instance() {
    let payload = usda(
        r#"def PointInstancer "field"
{
    rel prototypes = [</field/small>, </field/big>]
    int[] protoIndices = [0, 1, 0]
    point3f[] positions = [(0, 0, 0), (10, 0, 0), (20, 0, 0)]
    float3[] scales = [(1, 1, 1), (2, 2, 2), (3, 3, 3)]

    def Mesh "small"
    {
        int[] faceVertexCounts = [3]
        int[] faceVertexIndices = [0, 1, 2]
        point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
    }

    def Xform "big"
    {
        double3 xformOp:translate = (1, 0, 0)
        uniform token[] xformOpOrder = ["xformOp:translate"]

        def Mesh "face"
        {
            int[] faceVertexCounts = [3]
            int[] faceVertexIndices = [0, 1, 2]
            point3f[] points = [(0, 0, 0), (2, 0, 0), (0, 2, 0)]
        }
    }
}
"#,
    );
    let mut spans: Vec<(f32, f32)> = payload
        .meshes
        .iter()
        .map(|mesh| {
            let x = mesh.positions.iter().step_by(3);
            (x.clone().copied().fold(f32::MAX, f32::min), x.copied().fold(f32::MIN, f32::max))
        })
        .collect();
    spans.sort_by(|left, right| left.0.total_cmp(&right.0));
    assert_eq!(spans, [(0.0, 1.0), (12.0, 16.0), (20.0, 23.0)]);

    let field = format!(
        "def PointInstancer \"field\" {{\n rel prototypes = [</field/ball>]\n int[] protoIndices = [{}0]\n point3f[] positions = [{}(0, 0, 0)]\n def Sphere \"ball\" {{}}\n }}\ndef Cube \"floor\" {{}}\n",
        "0, ".repeat(99),
        "(0, 0, 0), ".repeat(99),
    );
    let limits = Limits { max_triangles: 1000, ..Limits::STANDARD };
    let crowd = read(format!("#usda 1.0\n{field}").as_bytes(), "usda", limits, &NoResources).unwrap();
    let triangles: usize = crowd.meshes.iter().map(|mesh| mesh.indices.len() / 3).sum();
    assert!((100..=1000).contains(&triangles), "{triangles}");
}

#[test]
fn a_file_cannot_ask_for_missing_files_without_end() {
    let asked = Cell::new(0);
    let resources = files(|_| {
        asked.set(asked.get() + 1);
        None
    });
    let missing: String = (0..20_000).map(|index| format!("@m{index}.usda@,")).collect();
    let copies: String = (0..4000).map(|index| format!("def \"B{index}\" (references = </A>) {{}}\n")).collect();
    let text = format!("#usda 1.0\ndef \"A\" (references = [{missing}]) {{}}\n{copies}");
    assert_eq!(read(text.as_bytes(), "usda", Limits::STANDARD, &resources).err(), Some(Error::TooComplex));
    assert!(asked.get() < 5000);
}

#[test]
fn broken_faces_are_skipped() {
    let obj = model("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 8\nf 1 2 3\n", "obj");
    let points = "point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n";
    let usd = usda(&format!(
        "def Mesh \"Broken\" {{\n{points}int[] faceVertexCounts = [1000000]\nint[] faceVertexIndices = [0, 1, 2]\n}}\ndef Mesh \"Good\" {{\n{points}int[] faceVertexCounts = [3, 3]\nint[] faceVertexIndices = [0, 1, 7, 0, 1, 2]\n}}\n"
    ));
    for payload in [obj, usd] {
        assert_eq!(payload.meshes.iter().map(|mesh| mesh.indices.as_slice()).collect::<Vec<_>>(), [[0, 1, 2]]);
    }
}

#[test]
fn stl_files_with_capitals_or_a_solid_binary_header_open() {
    let small =
        "solid part\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 2 0 0\nvertex 0 3 0\nendloop\nendfacet\n"
            .repeat(4);
    let capitals = small.to_uppercase();
    let mixed = small.replace("solid", "Solid").replace("facet", "Facet").replace("vertex", "Vertex");
    let wanted = model(&small, "stl");
    assert_eq!(area(&wanted.meshes[0]), 12.0);
    for text in [&capitals, &mixed] {
        for threads in [1, 3] {
            let payload = read_with_threads(text.as_bytes(), "stl", Limits::STANDARD, &NoResources, threads);
            assert_eq!(payload.as_ref(), Ok(&wanted), "{threads}");
        }
    }

    let mut binary = b"solid part".to_vec();
    binary.resize(80, b' ');
    binary.extend(4u32.to_le_bytes());
    for _ in 0..4 {
        for value in [0.0f32, 0.0, 1.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 3.0, 0.0] {
            binary.extend(value.to_le_bytes());
        }
        binary.extend([0, 0]);
    }
    for extra in ["", "\r\n", "made by a scanner"] {
        let file = [&binary, extra.as_bytes()].concat();
        assert_eq!(read(&file, "stl", Limits::STANDARD, &NoResources).as_ref(), Ok(&wanted), "{extra:?}");
    }
    let short = &binary[..binary.len() - 1];
    assert_eq!(read(short, "stl", Limits::STANDARD, &NoResources), Err(Error::EmptyModel));
}

#[test]
fn texcoords_with_their_own_indices_are_kept() {
    let sources = [
        ("usda", format!("#usda 1.0\ndef Mesh \"M\" {{\n{QUAD}texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0.5, 0), (1, 1), (0, 1)] (interpolation = \"faceVarying\")\n}}\n")),
        ("usda", format!("#usda 1.0\ndef Mesh \"M\" {{\n{QUAD}texCoord2f[] primvars:st = [(0, 1), (0.5, 0), (1, 1), (1, 0), (0, 0)] (interpolation = \"faceVarying\")\nint[] primvars:st:indices = [4, 3, 2, 1, 2, 0]\n}}\n")),
        ("obj", format!("{SQUARE}vt 0 0\nvt 1 0\nvt 1 1\nvt 0.5 0\nvt 1 1\nvt 0 1\nf 1/1 2/2 3/3\nf 1/4 3/5 4/6\n")),
    ];
    for (format, source) in sources {
        let payload = model(&source, format);
        assert_eq!(vertices(&payload.meshes[0]), 5, "{source}");
        assert_eq!(
            corners(&payload.meshes[0]),
            [
                [0.0, 0.0, 0.0, 0.0],
                [1.0, 0.0, 1.0, 0.0],
                [1.0, 1.0, 1.0, 1.0],
                [0.0, 0.0, 0.5, 0.0],
                [1.0, 1.0, 1.0, 1.0],
                [0.0, 1.0, 0.0, 1.0]
            ],
            "{source}"
        );
    }
}

#[test]
fn polygons_keep_the_uvs_of_their_corners() {
    let payload = model(
        &format!("{SQUARE}vt 0 0\nvt 1 0\nvt 1 1\nvt 0.25 0.25\nvt 0.75 0.75\nvt 0 1\nf 1/1 2/2 3/3 4/6\n"),
        "obj",
    );
    assert_eq!(vertices(&payload.meshes[0]), 4);
    assert_eq!(
        corners(&payload.meshes[0]),
        [
            [0.0, 0.0, 0.0, 0.0],
            [1.0, 0.0, 1.0, 0.0],
            [1.0, 1.0, 1.0, 1.0],
            [0.0, 0.0, 0.0, 0.0],
            [1.0, 1.0, 1.0, 1.0],
            [0.0, 1.0, 0.0, 1.0]
        ]
    );
}

#[test]
fn a_texcoord_index_out_of_range_drops_only_the_uvs() {
    let inside = " texCoord2f[] primvars:st = [(0, 0), (1, 0)] (interpolation = \"faceVarying\")\n int[] primvars:st:indices = [0, 1, 9]\n";
    for payload in [
        model("v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nf 1/1 2/2 3/10\n", "obj"),
        usda(&triangle("M", 1, inside)),
    ] {
        assert_eq!(payload.meshes[0].indices.len(), 3);
        assert!(payload.meshes[0].texcoords.is_empty());
    }
}

#[test]
fn equal_corners_share_one_vertex() {
    let side = 40;
    let mut text = String::from("vn 0 0 1\nvn 0 0 1\nvn 0 1 0\n");
    for row in 0..=side {
        for column in 0..=side {
            text += &format!("v {column} {row} 0\n");
        }
    }
    for row in 0..side {
        for column in 0..side {
            let first = row * (side + 1) + column + 1;
            let normal = if row == 0 { 3 } else { 1 + column % 2 };
            let face = [first, first + 1, first + side + 2, first + side + 1];
            text += &format!("f {}\n", face.map(|corner| format!("{corner}//{normal}")).join(" "));
        }
    }
    let payload = model(&text, "obj");
    let mesh = &payload.meshes[0];
    assert_eq!(mesh.indices.len(), side * side * 6);
    assert_eq!(vertices(mesh), (side + 1) * (side + 2));
    assert_eq!(mesh.indices.iter().collect::<std::collections::HashSet<_>>().len(), vertices(mesh));
}

#[test]
fn a_skeleton_with_weights_a_material_and_an_animation_is_read() {
    let matrices = "[((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1)), ((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 1, 0, 1))]";
    let payload = usda(&format!(
        r#"(
    timeCodesPerSecond = 10
)
def SkelRoot "Root" {{
    def Skeleton "Skel" {{
        uniform token[] joints = ["root", "root/child"]
        uniform matrix4d[] bindTransforms = {matrices}
        uniform matrix4d[] restTransforms = {matrices}
        rel skel:animationSource = </Root/Skel/wave>
        def SkelAnimation "wave" {{
            uniform token[] joints = ["root", "root/child"]
            float3[] translations.timeSamples = {{ 1: [(0, 0, 0), (0, 1, 0)], 6: [(0, 0, 0), (0, 1.5, 0)] }}
            quatf[] rotations.timeSamples = {{ 1: [(1, 0, 0, 0), (1, 0, 0, 0)], 6: [(1, 0, 0, 0), (0.70710677, 0, 0, 0.70710677)] }}
            half3[] scales = [(1, 1, 1), (1, 1, 1)]
        }}
    }}
    def Mesh "Body" {{
        point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 2, 0)]
        int[] faceVertexCounts = [3, 3]
        int[] faceVertexIndices = [0, 1, 2, 1, 3, 2]
        normal3f[] normals = [(0, 0, 1), (0, 0, 1), (0, 0, 1), (0, 0, 1)] (interpolation = "vertex")
        texCoord2f[] primvars:st = [(0, 0), (1, 0), (0, 0.5), (0, 1)] (interpolation = "vertex")
        int[] primvars:skel:jointIndices = [0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 1, 0, 1, 0, 0, 0] (elementSize = 4 interpolation = "vertex")
        float[] primvars:skel:jointWeights = [2, 0, 0, 0, 0.3, 0.7, 0, 0, 0.25, 0.25, 0.5, 0, 1, 0, 0, 0] (elementSize = 4 interpolation = "vertex")
        rel skel:skeleton = </Root/Skel>
        rel material:binding = </Root/PBR>
    }}
    def Material "PBR" {{
        token outputs:surface.connect = </Root/PBR/Surface.outputs:surface>
        def Shader "Surface" {{
            uniform token info:id = "UsdPreviewSurface"
            color3f inputs:diffuseColor = (0.2, 0.6, 0.9)
            float inputs:metallic = 0.3
            float inputs:roughness = 0.4
            token outputs:surface
        }}
    }}
}}
"#
    ));
    let joints = payload.skeleton.as_ref().expect("skeleton");
    assert_eq!(joints.iter().map(|joint| joint.parent).collect::<Vec<_>>(), [-1, 0]);
    close(joints[1].translation[1], 1.0, 1e-4);
    assert_eq!(payload.animations.len(), 1);
    let clip = &payload.animations[0];
    assert_eq!(clip.name, "wave");
    close(clip.duration, 0.5, 1e-4);
    assert_eq!(clip.tracks.iter().map(|track| track.joint).collect::<Vec<_>>(), [0, 1]);
    assert_eq!(clip.tracks[1].translations, [0.0, 1.0, 0.0, 0.0, 1.5, 0.0]);
    assert_eq!(payload.meshes.len(), 1);
    assert_eq!(payload.meshes[0].joint_indices.len(), 16);
    assert_eq!(payload.meshes[0].texcoords.len(), 8);
    assert_eq!(
        payload.meshes[0].joint_weights,
        [1.0, 0.0, 0.0, 0.0, 0.3, 0.7, 0.0, 0.0, 0.25, 0.75, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]
    );
    assert_eq!(payload.materials.len(), 1);
    close(payload.materials[0].metalness, 0.3, 1e-3);
    close(payload.materials[0].roughness, 0.4, 1e-3);
}

#[test]
fn a_material_bound_stronger_than_descendants_wins() {
    let material = |name: &str, red: f32| {
        format!(
            "def Material \"{name}\" {{ token outputs:surface.connect = </{name}/S.outputs:surface>\n def Shader \"S\" {{ uniform token info:id = \"UsdPreviewSurface\"\n color3f inputs:diffuseColor = ({red}, 0, 0)\n token outputs:surface }} }}\n"
        )
    };
    for (strength, expected) in [("strongerThanDescendants", 1), ("weakerThanDescendants", 2)] {
        let payload = usda(&format!(
            r#"{}{}{}
def Material "Broken" {{ token outputs:surface.connect = </Broken/Missing.outputs:surface> }}
def Xform "Root" {{
    rel material:binding = </Whole> ( bindMaterialAs = "{strength}" )
    def Mesh "M" {{
        {QUAD}
        rel material:binding = </Mesh> ( bindMaterialAs = "weakerThanDescendants" )
        def GeomSubset "Second" {{
            int[] indices = [0]
            rel material:binding = </Part>
        }}
    }}
}}
def Mesh "Plain" {{ {QUAD} rel material:binding = </Broken> }}
"#,
            material("Whole", 1.0),
            material("Part", 0.25),
            material("Mesh", 0.5)
        ));
        let mut used: Vec<_> =
            payload.meshes.iter().map(|mesh| &payload.materials[mesh.material as usize]).collect();
        let last = used.pop().expect("plain mesh");
        assert_eq!((last.color, last.lighting), ([1.0; 4], Lighting::Blinn));
        let reds: std::collections::HashSet<u32> = used.iter().map(|material| material.color[0].to_bits()).collect();
        assert_eq!(reds.len(), expected, "{strength}");
    }
}

#[test]
fn materials_share_the_same_texture() {
    let decoded = Cell::new(0);
    let resources = Given(
        |path: &str| (path == "a.png").then(|| vec![1]),
        |_: &[u8]| {
            decoded.set(decoded.get() + 1);
            Some(Texture { width: 1, height: 1, pixels: vec![1, 2, 3, 255] })
        },
    );
    let part = |name: &str| {
        format!(
            "def Material \"{name}\" {{ token outputs:surface.connect = </{name}/S.outputs:surface>\n def Shader \"S\" {{ uniform token info:id = \"UsdPreviewSurface\"\n color3f inputs:diffuseColor.connect = </{name}/T.outputs:rgb>\n token outputs:surface }}\n def Shader \"T\" {{ uniform token info:id = \"UsdUVTexture\"\n asset inputs:file = @./a.png@\n float3 outputs:rgb }} }}\n{}",
            triangle(&format!("Mesh{name}"), 1, &format!(" rel material:binding = </{name}>\n"))
        )
    };
    let source = format!("#usda 1.0\n{}{}", part("A"), part("B"));
    let payload = read(source.as_bytes(), "usda", Limits::STANDARD, &resources).expect("model");
    assert_eq!(payload.materials.iter().map(|material| material.texture).collect::<Vec<_>>(), [0, 0]);
    assert_eq!(payload.textures.len(), 1);
    assert_eq!(decoded.get(), 1);
}

#[test]
fn five_influences_and_the_bind_transform_are_read() {
    let names = ["b0", "b0/b1", "b0/b1/b2", "b0/b1/b2/b3", "b0/b1/b2/b3/b4"].map(|name| format!("\"{name}\""));
    let lifted = |height: f32| format!("((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, {height}, 0, 1))");
    let bind = [0.0, 0.5, 1.0, 1.5, 2.0].map(lifted).join(", ");
    let rest = [0.0, 0.5, 0.5, 0.5, 0.5].map(lifted).join(", ");
    let weights = ["0.05, 0.4, 0.25, 0.2, 0.1"; 3].join(", ");
    let payload = usda(&format!(
        r#"(
    timeCodesPerSecond = 10
)
def SkelRoot "Root" {{
    def Skeleton "Skel" {{
        uniform token[] joints = [{}]
        uniform matrix4d[] bindTransforms = [{bind}]
        uniform matrix4d[] restTransforms = [{rest}]
        def SkelAnimation "lift" {{
            uniform token[] joints = ["b0/b1"]
            float3[] translations.timeSamples = {{ 0: [(0, 0.5, 0)], 4: [(0, 1, 0)] }}
        }}
    }}
    def Mesh "Body" {{
        point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
        int[] faceVertexCounts = [3]
        int[] faceVertexIndices = [0, 1, 2]
        matrix4d primvars:skel:geomBindTransform = ((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (2, 0, 0, 1))
        int[] primvars:skel:jointIndices = [0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 0, 1, 2, 3, 4] (elementSize = 5 interpolation = "vertex")
        float[] primvars:skel:jointWeights = [{weights}] (elementSize = 5 interpolation = "vertex")
        rel skel:skeleton = </Root/Skel>
    }}
}}
"#,
        names.join(", ")
    ));
    assert_eq!(payload.skeleton.as_ref().map(Vec::len), Some(5));
    close(payload.meshes[0].positions[0], 2.0, 1e-4);
    assert_eq!(payload.meshes[0].joint_indices[..4], [1, 2, 3, 4]);
    close(payload.meshes[0].joint_weights[..4].iter().sum(), 1.0, 1e-4);
    assert_eq!(payload.animations.len(), 1);
    close(payload.animations[0].duration, 0.4, 1e-4);
    assert_eq!(payload.animations[0].tracks.iter().map(|track| track.joint).collect::<Vec<_>>(), [1]);
}

#[test]
fn references_under_names_of_any_script_keep_their_materials() {
    let mesh = triangle("M", 1, " rel material:binding = </Ваза/Glas>\n");
    let payload = usda(&format!(
        r#"def Xform "Ваза" {{
    def Material "Glas" {{ token outputs:surface.connect = </Ваза/Glas/S.outputs:surface>
        def Shader "S" {{ uniform token info:id = "UsdPreviewSurface"
            float inputs:roughness = 0.25
            token outputs:surface }} }}
    {mesh}
}}
def "Copy" (references = </Ваза>) {{}}
"#
    ));
    let rough: Vec<f32> =
        payload.meshes.iter().map(|mesh| payload.materials[mesh.material as usize].roughness).collect();
    assert_eq!(rough, [0.25, 0.25]);
}

#[test]
fn usda_dictionaries_and_ply_properties_nobody_needs_are_skipped() {
    let usd = usda(
        "(\n customLayerData = { string label = \"hi\\tthere\"\n int[] counts = [1, 2]\n dictionary nested = { token mode: \"fast\" } }\n)\ndef Mesh \"Box\" (variants = { string look = \"a\" }) {\n point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n variantSet \"look\" = { \"a\" { bool doubleSided = true } }\n}\n",
    );
    assert_eq!(usd.meshes.len(), 1);
    assert!(usd.materials[0].double_sided);
    let ply = model(
        "ply\nformat ascii 1.0\nelement vertex 3\nproperty list uchar int tags\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty float ignored_scalar\nproperty list uchar int extra_list\nproperty list uchar int vertex_indices\nelement trailing 1\nproperty list uchar int trailing_list\nproperty float trailing_scalar\nend_header\n2 9 8 0 0 0\n1 7 1 0 0\n0 0 1 0\n1.5 2 4 5 3 0 1 2\n1 3 9.0\n",
        "ply",
    );
    assert_eq!(ply.meshes.iter().map(|mesh| mesh.indices.len()).collect::<Vec<_>>(), [3]);
}

const FIXTURES: &str = "../../packages/TelegramXPC/Tests/ModelPreviewCoreTests/Fixtures/";

fn fixture(name: &str) -> Payload {
    let data = std::fs::read(format!("{}/{FIXTURES}{name}", env!("CARGO_MANIFEST_DIR"))).expect("fixture");
    let resources = Given(|_: &str| None, |image: &[u8]| picture(image, ViewerLimits::STANDARD));
    read(&data, "usdz", Limits::STANDARD, &resources).expect("model")
}

type Matrix = [[f32; 4]; 4];

fn times(a: &Matrix, b: &Matrix) -> Matrix {
    b.map(|column| std::array::from_fn(|row| (0..4).map(|k| a[k][row] * column[k]).sum()))
}

#[test]
fn the_skeleton_clips_and_texture_of_hero_are_read() {
    let payload = fixture("hero.usdz");
    let joints = payload.skeleton.as_ref().expect("skeleton");
    assert_eq!(joints.len(), 13);
    assert_eq!((joints[0].name.as_str(), joints[0].parent), ("root", -1));
    for name in ["root", "hips", "torso", "head", "leftArm", "rightHand", "leftLeg", "rightShin"] {
        assert!(joints.iter().any(|joint| joint.name == name), "{name}");
    }
    let mut world: Vec<Matrix> = Vec::new();
    for joint in joints {
        let [x, y, z, w] = joint.rotation;
        let turn = [
            [1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y + z * w), 2.0 * (x * z - y * w)],
            [2.0 * (x * y - z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z + x * w)],
            [2.0 * (x * z + y * w), 2.0 * (y * z - x * w), 1.0 - 2.0 * (x * x + y * y)],
        ];
        let mut local = [[0.0; 4]; 4];
        for axis in 0..3 {
            for row in 0..3 {
                local[axis][row] = turn[axis][row] * joint.scale[axis];
            }
        }
        local[3] = [joint.translation[0], joint.translation[1], joint.translation[2], 1.0];
        let placed = usize::try_from(joint.parent).map_or(local, |parent| times(&world[parent], &local));
        let inverse: Matrix = joint.inverse_bind.as_chunks::<4>().0.try_into().expect("matrix");
        for (column, values) in times(&placed, &inverse).iter().enumerate() {
            for (row, value) in values.iter().enumerate() {
                close(*value, f32::from(u8::from(column == row)), 1e-3);
            }
        }
        world.push(placed);
    }
    assert!(!payload.meshes.is_empty());
    for mesh in &payload.meshes {
        assert_eq!(mesh.joint_indices.len(), vertices(mesh) * 4);
        assert_eq!(mesh.joint_weights.len(), vertices(mesh) * 4);
        for weights in mesh.joint_weights.as_chunks::<4>().0 {
            close(weights.iter().sum(), 1.0, 1e-3);
        }
    }
    let mut names: Vec<&str> = payload.animations.iter().map(|clip| clip.name.as_str()).collect();
    names.sort_unstable();
    assert_eq!(names, ["idle", "jump", "run", "walk"]);
    let clip = |name: &str| payload.animations.iter().find(|clip| clip.name == name).expect("clip");
    close(clip("walk").duration, 1.0, 0.05);
    assert!(clip("walk").tracks.len() >= 8);
    close(clip("run").duration, 0.5, 0.05);
    close(clip("jump").duration, 0.75, 0.05);
    assert_eq!(payload.textures.iter().map(|texture| (texture.width, texture.height)).collect::<Vec<_>>(), [(64, 64)]);
    assert_eq!(payload.materials.len(), 1);
    assert_eq!((payload.materials[0].texture, payload.materials[0].lighting), (0, Lighting::PhysicallyBased));
    for limits in [ViewerLimits::STANDARD, ViewerLimits::PLUGIN] {
        let bytes = payload.encode();
        assert_eq!(loom_model_payload::decode(&bytes, limits).expect("payload").encoded(), bytes);
    }
}

#[test]
fn the_two_bones_bend_by_a_right_angle() {
    let payload = fixture("two_bone.usdz");
    let joints = payload.skeleton.as_ref().expect("skeleton");
    let named: Vec<_> = joints.iter().map(|joint| (joint.name.as_str(), joint.parent)).collect();
    assert_eq!(named, [("base", -1), ("tip", 0)]);
    close(joints[1].translation[1], 1.0, 1e-3);
    close(joints[1].inverse_bind[13], -1.0, 1e-3);
    let clip = payload.animations.iter().find(|clip| clip.name == "bend").expect("clip");
    close(clip.duration, 1.0, 0.05);
    let tip = clip.tracks.iter().find(|track| track.joint == 1).expect("track");
    assert!(tip.times.len() >= 2);
    let end = tip.rotations.as_chunks::<4>().0[tip.times.len() - 1];
    close(((end[2] + end[3]) * std::f32::consts::FRAC_1_SQRT_2).abs(), 1.0, 1e-3);
}

#[test]
fn clips_whose_names_are_canonically_equal_are_refused() {
    let mut payload = fixture("two_bone.usdz");
    let mut copy = payload.animations[0].clone();
    payload.animations[0].name = "\u{e9}".to_owned();
    copy.name = "e\u{301}".to_owned();
    payload.animations.push(copy);
    assert_eq!(telegram_models::validate(&payload, &Limits::STANDARD), Err(Error::Malformed));
    payload.animations[1].name = "e".to_owned();
    assert_eq!(telegram_models::validate(&payload, &Limits::STANDARD), Ok(()));
}

#[test]
fn obj_dissolve_makes_a_material_clear() {
    let library = b"newmtl glass\nKd 1 1 1\nd 0.25\nnewmtl wall\nKd 1 1 1\n";
    let text = format!("mtllib a.mtl\n{SQUARE}usemtl glass\nf 1 2 3\nusemtl wall\nf 1 3 4\n");
    let resources = files(|path| (path == "a.mtl").then(|| library.to_vec()));
    let payload = read(text.as_bytes(), "obj", Limits::STANDARD, &resources).expect("model");
    let alphas: Vec<f32> = payload.materials.iter().map(|material| material.color[3]).collect();
    assert_eq!(alphas, [0.25, 1.0]);
    let shown = telegram_models::viewer::shown(&payload.encode(), ViewerLimits::STANDARD).expect("shown");
    assert!(shown.is_clear);
}

#[test]
fn usd_opacity_makes_a_material_clear() {
    for (inputs, alpha) in [
        ("float inputs:opacity = 0.25", 0.25),
        ("", 1.0),
        ("float inputs:opacity = 0.75\nfloat inputs:opacityThreshold = 0.5", 1.0),
    ] {
        let payload = usda(&format!(
            "def Material \"Glass\" {{ token outputs:surface.connect = </Glass/S.outputs:surface>\n def Shader \"S\" {{ uniform token info:id = \"UsdPreviewSurface\"\n {inputs}\n token outputs:surface }} }}\n{}",
            triangle("Pane", 1, " rel material:binding = </Glass>\n")
        ));
        assert_eq!(payload.materials[0].color[3], alpha, "{inputs}");
    }
}

#[test]
fn usd_subsets_of_other_families_keep_the_material_faces() {
    let material = |name: &str, color: &str| {
        format!(
            "def Material \"{name}\" {{ token outputs:surface.connect = </{name}/S.outputs:surface>\n def Shader \"S\" {{ uniform token info:id = \"UsdPreviewSurface\"\n color3f inputs:diffuseColor = {color}\n token outputs:surface }} }}\n"
        )
    };
    for other in ["uniform token familyName = \"selection\"", "uniform token elementType = \"point\""] {
        let payload = usda(&format!(
            "{}{}def Mesh \"Square\" {{\n{QUAD}rel material:binding = </First>\ndef GeomSubset \"Group\" {{\n{other}\nint[] indices = [0, 1]\n}}\ndef GeomSubset \"Paint\" {{\nuniform token elementType = \"face\"\nuniform token familyName = \"materialBind\"\nint[] indices = [1]\nrel material:binding = </Second>\n}}\n}}\n",
            material("First", "(1, 0, 0)"),
            material("Second", "(0, 0, 1)")
        ));
        let blue = payload.materials.iter().position(|material| material.color[2] > 0.9 && material.color[0] < 0.1);
        let painted = payload.meshes.iter().find(|mesh| blue == usize::try_from(mesh.material).ok());
        assert_eq!(painted.map(|mesh| mesh.indices.len()), Some(3), "{other}");
    }
}

#[test]
fn a_proxy_is_not_drawn_over_the_render_geometry() {
    let mesh = |name: &str, purpose: &str| {
        format!(
            "def Mesh \"{name}\" {{ {purpose}\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n }}\n"
        )
    };
    let proxy = mesh("proxy", "uniform token purpose = \"proxy\"");
    let render = mesh("render", "uniform token purpose = \"render\"");
    let triangles = |text: &str| usda(text).meshes.iter().map(|mesh| mesh.indices.len() / 3).sum::<usize>();
    assert_eq!(triangles(&format!("{proxy}{render}")), 1);
    assert_eq!(triangles(&proxy), 1);
}

const TEXTURED_QUAD: &str = r#"#usda 1.0
def Mesh "Quad" {
    point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    int[] faceVertexCounts = [4]
    int[] faceVertexIndices = [0, 1, 2, 3]
    texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (interpolation = "vertex")
}"#;

fn summary(bytes: &[u8]) -> loom_model_payload::Summary {
    loom_model_payload::decode(bytes, ViewerLimits::STANDARD).unwrap().summary()
}

#[test]
fn import_quad_in_four_text_formats() {
    for (format, text) in [
        ("usda", TEXTURED_QUAD),
        ("obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n"),
        (
            "ply",
            "ply\nformat ascii 1.0\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n1 1 0\n0 1 0\n4 0 1 2 3\n",
        ),
        (
            "stl",
            "solid q\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 1 1 0\nendloop\nendfacet\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 1 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid q\n",
        ),
    ] {
        let stats = summary(&model(text, format).encode());
        assert_eq!(stats.triangles, 2, "{format}");
        assert_eq!(stats.lower, [0.; 3], "{format}");
        assert_eq!(stats.upper, [1., 1., 0.], "{format}");
    }
}

#[test]
fn import_obj_line_endings_comments_and_relative_indices() {
    let plain = model(&format!("{SQUARE}vn 0 0 1\nf 1//1 2//1 3//1 4//1\n"), "obj").encode();
    assert_eq!(summary(&plain).vertices, 4);
    for text in [
        "v 0 0 0\r\nv 1 0 0\r\nv 1 1 0\r\nv 0 1 0\r\nvn 0 0 1\r\nf 1//1 2//1 3//1 4//1",
        "# a\n  v 0 0 0 # b\nv\t1 0 0#c\rv 1 1 0\n\n\0v 5 5 5\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 \\\n3//1 4//1 # d\n",
        "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf -4//-1 -3//-1 -2//-1 -1//-1\n",
    ] {
        assert_eq!(model(text, "obj").encode(), plain, "{text}");
    }
}

#[test]
fn an_obj_comment_ending_in_a_backslash_keeps_the_next_line() {
    let faces = "vn 0 0 1\nf 1//1 2//1 3//1 4//1\n";
    let plain = model(&format!("{SQUARE}{faces}"), "obj").encode();
    for text in [
        format!("# from C:\\scans\\\n{SQUARE}{faces}"),
        format!("{SQUARE}# corners above \\\n{faces}"),
        format!("v 0 0 0 # first \\\nv 1 0 0\nv 1 1 0\nv 0 1 0\n{faces}"),
    ] {
        assert_eq!(model(&text, "obj").encode(), plain, "{text}");
    }
}

#[test]
fn import_small_glb_without_a_display() {
    let binary = [0f32, 0., 0., 1., 0., 0., 0., 1., 0.].map(f32::to_le_bytes).as_flattened().to_vec();
    let mut json = br#"{"asset":{"version":"2.0"},"buffers":[{"byteLength":36}],"bufferViews":[{"buffer":0,"byteLength":36}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}],"scene":0}"#.to_vec();
    json.resize(json.len().next_multiple_of(4), b' ');
    let length = (28 + json.len() + binary.len()) as u32;
    let mut glb: Vec<u8> =
        [0x4654_6c67, 2, length, json.len() as u32, 0x4e4f_534a].into_iter().flat_map(u32::to_le_bytes).collect();
    glb.extend(json);
    glb.extend((binary.len() as u32).to_le_bytes());
    glb.extend(0x004e_4942u32.to_le_bytes());
    glb.extend(&binary);
    let limits = ViewerLimits::UNTRUSTED;
    let bytes = loom_gltf::encoded_payload(&glb, limits.into(), None).unwrap();
    let stats = loom_model_payload::decode(&bytes, limits).unwrap().summary();
    assert_eq!([stats.meshes, stats.vertices, stats.triangles], [1, 3, 1]);
    assert!(bytes.windows(binary.len()).any(|part| part == binary));
}

#[test]
fn import_limits_and_empty_or_unsupported_inputs() {
    let quad = TEXTURED_QUAD.as_bytes();
    let one = Limits { max_triangles: 1, ..Limits::STANDARD };
    let small = Limits { max_file_size: 8, ..Limits::STANDARD };
    assert_eq!(read(quad, "usda", one, &NoResources), Err(Error::TooComplex));
    assert_eq!(read(quad, "usda", small, &NoResources), Err(Error::TooLarge));
    assert_eq!(read(b"", "obj", Limits::STANDARD, &NoResources), Err(Error::EmptyModel));
    assert_eq!(read(b"x", "fbx", Limits::STANDARD, &NoResources), Err(Error::UnsupportedFormat));
}

#[test]
fn import_rejects_bad_indices_counts_and_recursive_references() {
    let ply = "ply\nformat ascii 1.0\n";
    let position = "property float x\nproperty float y\nproperty float z\n";
    let mut tree = String::from("#usda 1.0\ndef \"P0\" { def Mesh \"M\" {} }\n");
    for level in 1..=30 {
        let parent = level - 1;
        tree.push_str(&format!("def \"P{level}\" {{ def \"a\" (references = </P{parent}>) {{}}\n def \"b\" (references = </P{parent}>) {{}} }}\n"));
    }
    for (format, text) in [
        ("obj", "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 4000000000\n".to_owned()),
        ("obj", "v nan 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".to_owned()),
        ("obj", "v 0 0 0\nf -9 -9 -9\n".to_owned()),
        ("ply", format!("{ply}element vertex 4000000000\n{position}end_header\n")),
        ("ply", format!("{ply}element vertex 3\n{position}element face 4000000000\nproperty list uint int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n4000000000 0\n")),
        ("usda", format!("#usda 1.0\n{}", "def Xform \"a\" {\n".repeat(4000))),
        ("usda", format!("#usda 1.0\ndef Mesh \"M\" {{ point3f[] points = {}", "[".repeat(100_000))),
        ("usda", "#usda 1.0\ndef \"A\" (references = </B>) {}\ndef \"B\" (references = </A>) {}\n".to_owned()),
        ("usda", "#usda 1.0\ndef \"A\" { def \"B\" (references = </A>) {} }\n".to_owned()),
        ("usda", "#usda 1.0\ndef Mesh \"M\" { point3f[] points = [(0, 0, 0)]\n int[] faceVertexCounts = [2000000000]\n int[] faceVertexIndices = [0] }\n".to_owned()),
        ("usda", tree),
    ] {
        assert!(read(text.as_bytes(), format, Limits::STANDARD, &NoResources).is_err(), "{text:.120}");
    }
}

#[test]
fn import_bounds_shared_points_and_growing_targets() {
    let copies: String = (0..4000).map(|i| format!("def \"B{i}\" (references = </A>) {{}}\n")).collect();
    let points = "(0, 0, 0),".repeat(60_000);
    let targets = "add rel x = </B>\n".repeat(20_000);
    for text in [
        format!("#usda 1.0\nclass Mesh \"A\" {{ point3f[] points = [{points}] }}\n{copies}"),
        format!("#usda 1.0\ndef \"A\" {{\n{targets}}}\n"),
    ] {
        assert_eq!(read(text.as_bytes(), "usda", Limits::STANDARD, &NoResources), Err(Error::TooComplex));
    }
}

#[test]
fn import_refuses_huge_binary_counts() {
    let mut stl = vec![0; 80];
    stl.extend(u32::MAX.to_le_bytes());
    stl.extend([0; 50]);
    assert!(read(&stl, "stl", Limits::STANDARD, &NoResources).is_err());
    for header in [&b"PXR-USDC"[..], b"PK\x03\x04"] {
        let bytes = [header, &[255; 200]].concat();
        assert!(read(&bytes, "usdz", Limits::STANDARD, &NoResources).is_err());
    }
}

fn archive(files: &[(&str, &[u8])]) -> Vec<u8> {
    telegram_zip_archive::store(files, u32::MAX as usize).unwrap()
}

#[test]
fn import_mutually_including_sublayers_once() {
    let layer = |name| format!("#usda 1.0\n(\n subLayers = [@b.usda@, @a.usda@]\n)\n{}", triangle(name, 1, ""));
    let data = archive(&[
        ("root.usda", b"#usda 1.0\n(\n subLayers = [@a.usda@]\n)\n"),
        ("a.usda", layer("A").as_bytes()),
        ("b.usda", layer("B").as_bytes()),
    ]);
    let payload = read(&data, "usdz", Limits::STANDARD, &NoResources).unwrap();
    assert_eq!(summary(&payload.encode()).meshes, 2);
}

#[test]
fn import_two_materials_decodes_the_packaged_texture_once() {
    let part = |name| {
        format!(
            r#"def Material "{name}" {{ token outputs:surface.connect = </{name}/S.outputs:surface>
 def Shader "S" {{ uniform token info:id = "UsdPreviewSurface"
 color3f inputs:diffuseColor.connect = </{name}/T.outputs:rgb>
 token outputs:surface }}
 def Shader "T" {{ uniform token info:id = "UsdUVTexture"
 asset inputs:file = @./a.png@
 float3 outputs:rgb }} }}
def Mesh "Mesh{name}" {{ point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
 int[] faceVertexCounts = [3]
 int[] faceVertexIndices = [0, 1, 2]
 rel material:binding = </{name}> }}
"#
        )
    };
    let source = format!("#usda 1.0\n{}{}", part("A"), part("B"));
    let data = archive(&[("root.usda", source.as_bytes()), ("a.png", &[1])]);
    let calls = Cell::new(0);
    let resources = Given(
        |_: &str| None,
        |bytes: &[u8]| {
            assert_eq!(bytes, [1]);
            calls.set(calls.get() + 1);
            Some(Texture { width: 1, height: 1, pixels: vec![1, 2, 3, 255] })
        },
    );
    let payload = read(&data, "usdz", Limits::STANDARD, &resources).unwrap().encode();
    assert_eq!(&payload[8..16], &[2, 0, 0, 0, 1, 0, 0, 0]);
    assert_eq!(&payload[92..104], &[1, 0, 0, 0, 1, 0, 0, 0, 1, 2, 3, 255]);
    assert_eq!(calls.get(), 1);
}

#[test]
fn import_nested_package_alongside_a_broken_one() {
    let part = format!("#usda 1.0\n{}", triangle("Part", 2, ""));
    let inner = archive(&[
        ("root.usda", b"#usda 1.0\ndef \"Inner\" (references = @./parts/part.usda@) {}\n"),
        ("parts/part.usda", part.as_bytes()),
    ]);
    let outer = archive(&[
        (
            "a.usda",
            b"#usda 1.0\ndef \"A\" (references = @0/inner.usdz@) {}\ndef \"B\" (references = @0/broken.usdz@) {}\n",
        ),
        ("0/inner.usdz", &inner),
        ("0/broken.usdz", &inner[..60]),
    ]);
    let bytes = read(&outer, "usdz", Limits::STANDARD, &NoResources).unwrap().encode();
    assert_eq!(summary(&bytes).meshes, 1);
    let points = [0f32, 0., 0., 1., 0., 0., 0., 2., 0.].map(f32::to_le_bytes);
    assert!(bytes.windows(36).any(|part| part == points.as_flattened()));
}

#[test]
fn import_rejects_truncated_mismatched_and_duplicate_archives() {
    let scene = format!("#usda 1.0\n{}", triangle("M", 1, ""));
    let entry = ("root.usda", scene.as_bytes());
    let mut inner = archive(&[entry]);
    let outer = archive(&[("a.usda", scene.as_bytes()), ("0/inner.usdz", &inner)]);
    inner[30] ^= 1;
    for bytes in [&outer[..outer.len() - 30], &inner, &archive(&[entry, entry])] {
        assert_eq!(read(bytes, "usdz", Limits::STANDARD, &NoResources), Err(Error::Malformed));
    }
}

#[test]
fn import_refuses_compressed_usdz_entries() {
    let mut data = std::fs::read(format!("{}/{FIXTURES}two_bone.usdz", env!("CARGO_MANIFEST_DIR"))).unwrap();
    let central = data.windows(4).position(|part| part == b"PK\x01\x02").unwrap();
    data[central + 10] = 8;
    assert_eq!(read(&data, "usdz", Limits::STANDARD, &NoResources), Err(Error::UnsupportedFormat));
}

fn reader_fixtures() -> Vec<(String, Vec<u8>)> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../packages/TelegramXPC/Tests");
    let mut seeds = Vec::new();
    for folder in ["ModelPreviewReadersTests/Fixtures", "ModelPreviewCoreTests/Fixtures"] {
        let mut paths: Vec<_> = root.join(folder).read_dir().unwrap().map(|file| file.unwrap().path()).collect();
        paths.sort();
        for path in paths {
            seeds.push((path.file_name().unwrap().to_str().unwrap().to_owned(), std::fs::read(path).unwrap()));
        }
    }
    seeds.push(("quad.usda".into(), TEXTURED_QUAD.as_bytes().to_vec()));
    seeds.push((
        "tri.obj".into(),
        b"mtllib a.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvn 0 0 1\nusemtl a\nf 1/1/1 2/1/1 3/1/1\n".to_vec(),
    ));
    let mut ply = b"ply\nformat binary_little_endian 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n".to_vec();
    ply.extend([0; 36]);
    ply.extend([3, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0]);
    seeds.push(("tri.ply".into(), ply));
    let mut stl = vec![0; 80];
    stl.extend(1u32.to_le_bytes());
    stl.extend([0; 50]);
    seeds.push(("tri.stl".into(), stl));
    seeds
}

#[test]
fn import_all_reader_fixtures() {
    for (name, data) in reader_fixtures() {
        let (_, format) = name.rsplit_once('.').unwrap();
        let model = read(&data, format, Limits::STANDARD, &NoResources).expect(&name);
        summary(&model.encode());
    }
}

fn check_untrusted(name: &str, data: &[u8]) {
    let (_, format) = name.rsplit_once('.').unwrap();
    let limits = Limits { max_file_size: 1 << 24, ..Limits::UNTRUSTED };
    if let Ok(payload) = read(data, format, limits, &NoResources) {
        let viewer = ViewerLimits { file_bytes: 1 << 24, ..ViewerLimits::UNTRUSTED };
        loom_model_payload::decode(&payload.encode(), viewer).expect(name).summary();
    }
}

#[test]
fn import_truncated_fixtures_only_returns_valid_payloads() {
    for (name, data) in reader_fixtures() {
        for end in (0..data.len()).step_by((data.len() / 3000).max(1)) {
            check_untrusted(&name, &data[..end]);
        }
    }
}

#[test]
fn import_mutated_fixtures_only_returns_valid_payloads() {
    use std::hash::{BuildHasher, RandomState};
    use std::time::{Duration, Instant};

    let seeds = reader_fixtures();
    let extremes = [0u32, 1, 2, 3, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0xffff_fffe, 0x7f80_0000, 0x7fc0_0000];
    let tokens = [
        "-1",
        "nan",
        "1e39",
        "4000000000",
        "[",
        "]",
        "(",
        ")",
        "{",
        "}",
        "<",
        ">",
        "@",
        "\"",
        "/",
        "..",
        "def ",
        "references",
        "\n",
    ];
    let random = RandomState::new();
    let mut index = 0u64;
    let mut pick = |bound: usize| {
        index += 1;
        random.hash_one(index) as usize % bound
    };
    let seconds = std::env::var("MODEL_FUZZ_SECONDS").ok().and_then(|s| s.parse().ok()).unwrap_or(0.);
    let start = Instant::now();
    let mut round = 0;
    let mut slowest = (Duration::ZERO, "");
    while round < 4000 || start.elapsed().as_secs_f64() < seconds {
        let (name, seed) = &seeds[round % seeds.len()];
        round += 1;
        let mut data = seed.clone();
        for _ in 0..=pick(4) {
            if data.len() <= 8 {
                break;
            }
            let at = pick(data.len() - 4);
            match pick(5) {
                0 => data[at] ^= 1 << pick(8),
                1 => data[at..at + 4].copy_from_slice(&extremes[pick(extremes.len())].to_le_bytes()),
                2 => data[at] = pick(256) as u8,
                3 => {
                    data.splice(at..at, tokens[pick(tokens.len())].bytes());
                }
                _ => {
                    data.drain(at..(at + 1 + pick(64)).min(data.len()));
                }
            }
        }
        let began = Instant::now();
        check_untrusted(name, &data);
        slowest = slowest.max((began.elapsed(), name));
    }
    eprintln!("fuzz: {round} inputs, slowest {slowest:?}");
    assert!(slowest.0 < Duration::from_secs(20));
}

#[test]
fn text_formats_read_the_same_quad() {
    let quad = r#"#usda 1.0
def Mesh "Quad" {
    point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    int[] faceVertexCounts = [4]
    int[] faceVertexIndices = [0, 1, 2, 3]
    texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (interpolation = "vertex")
}"#;
    for (format, source) in [
        ("usda", quad),
        ("obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n"),
        ("ply", "ply\nformat ascii 1.0\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n1 1 0\n0 1 0\n4 0 1 2 3\n"),
        ("stl", "solid q\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 1 1 0\nendloop\nendfacet\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 1 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid q\n"),
    ] {
        let bytes = model(source, format).encode();
        let summary = loom_model_payload::decode(&bytes, ViewerLimits::STANDARD).unwrap().summary();
        assert_eq!(summary.triangles, 2, "{format}");
        assert_eq!(summary.upper.into_iter().reduce(f32::max), Some(1.0), "{format}");
        assert_eq!(summary.lower.into_iter().reduce(f32::min), Some(0.0), "{format}");
    }
}

#[test]
fn obj_line_variants_write_identical_payloads() {
    let plain = model("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 3//1 4//1\n", "obj").encode();
    for text in [
        "v 0 0 0\r\nv 1 0 0\r\nv 1 1 0\r\nv 0 1 0\r\nvn 0 0 1\r\nf 1//1 2//1 3//1 4//1",
        "# a\n  v 0 0 0 # b\nv\t1 0 0#c\rv 1 1 0\n\n\0v 5 5 5\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 \\\n3//1 4//1 # d\n",
        "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf -4//-1 -3//-1 -2//-1 -1//-1\n",
    ] {
        assert_eq!(model(text, "obj").encode(), plain, "{text}");
    }
    assert_eq!(loom_model_payload::decode(&plain, ViewerLimits::STANDARD).unwrap().summary().vertices, 4);
}

#[test]
fn excessive_usda_lists_stop_at_the_work_limit() {
    let copies: String = (0..4000).map(|i| format!("def \"B{i}\" (references = </A>) {{}}\n")).collect();
    let files: String = (0..20_000).map(|i| format!("@m{i}.usda@,")).collect();
    let points = "(0, 0, 0),".repeat(60_000);
    let targets = "add rel x = </B>\n".repeat(20_000);
    for source in [
        format!("def \"A\" (references = [{files}]) {{}}\n{copies}"),
        format!("class Mesh \"A\" {{ point3f[] points = [{points}] }}\n{copies}"),
        format!("def \"A\" {{\n{targets}}}\n"),
    ] {
        let file = format!("#usda 1.0\n{source}");
        assert_eq!(read(file.as_bytes(), "usda", Limits::STANDARD, &NoResources).err(), Some(Error::TooComplex));
    }
}

#[test]
fn loads_cube_in_four_formats_and_rejects_bad_inputs() {
    let vertices: [[f32; 3]; 8] = [
        [0.0, 0.0, 0.0],
        [2.0, 0.0, 0.0],
        [2.0, 4.0, 0.0],
        [0.0, 4.0, 0.0],
        [0.0, 0.0, 6.0],
        [2.0, 0.0, 6.0],
        [2.0, 4.0, 6.0],
        [0.0, 4.0, 6.0],
    ];
    let triangles: [(usize, usize, usize); 12] = [
        (0, 2, 1),
        (0, 3, 2),
        (4, 5, 6),
        (4, 6, 7),
        (0, 1, 5),
        (0, 5, 4),
        (3, 6, 2),
        (3, 7, 6),
        (0, 4, 7),
        (0, 7, 3),
        (1, 2, 6),
        (1, 6, 5),
    ];

    let mut obj_lines: Vec<String> = vertices.iter().map(|v| format!("v {} {} {}", v[0], v[1], v[2])).collect();
    obj_lines.extend(triangles.iter().map(|t| format!("f {} {} {}", t.0 + 1, t.1 + 1, t.2 + 1)));
    let obj = format!("{}\n", obj_lines.join("\n"));

    let mut stl_lines = vec!["solid cube".to_string()];
    for &(i0, i1, i2) in &triangles {
        let (a, b, c) = (vertices[i0], vertices[i1], vertices[i2]);
        let u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
        let v = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
        let cross = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
        let length = (cross[0] * cross[0] + cross[1] * cross[1] + cross[2] * cross[2]).sqrt();
        stl_lines.push(format!("facet normal {} {} {}", cross[0] / length, cross[1] / length, cross[2] / length));
        stl_lines.push("outer loop".to_string());
        for vertex in [a, b, c] {
            stl_lines.push(format!("vertex {} {} {}", vertex[0], vertex[1], vertex[2]));
        }
        stl_lines.push("endloop".to_string());
        stl_lines.push("endfacet".to_string());
    }
    stl_lines.push("endsolid cube".to_string());
    let stl = format!("{}\n", stl_lines.join("\n"));

    let mut ply_lines = vec![
        "ply".to_string(),
        "format ascii 1.0".to_string(),
        format!("element vertex {}", vertices.len()),
        "property float x".to_string(),
        "property float y".to_string(),
        "property float z".to_string(),
        format!("element face {}", triangles.len()),
        "property list uchar int vertex_indices".to_string(),
        "end_header".to_string(),
    ];
    ply_lines.extend(vertices.iter().map(|v| format!("{} {} {}", v[0], v[1], v[2])));
    ply_lines.extend(triangles.iter().map(|t| format!("3 {} {} {}", t.0, t.1, t.2)));
    let ply = format!("{}\n", ply_lines.join("\n"));

    let points = vertices.iter().map(|v| format!("({}, {}, {})", v[0], v[1], v[2])).collect::<Vec<_>>().join(", ");
    let indices = triangles.iter().map(|t| format!("{}, {}, {}", t.0, t.1, t.2)).collect::<Vec<_>>().join(", ");
    let counts = vec!["3"; triangles.len()].join(", ");
    let usda = format!(
        "#usda 1.0\n(\n    defaultPrim = \"Cube\"\n    upAxis = \"Y\"\n)\n\ndef Mesh \"Cube\"\n{{\n    int[] faceVertexCounts = [{counts}]\n    int[] faceVertexIndices = [{indices}]\n    point3f[] points = [{points}]\n}}\n"
    );

    let expected_radius = 56.0_f32.sqrt() / 2.0;
    for (format, text) in [("obj", obj), ("stl", stl), ("ply", ply), ("usda", usda)] {
        let stats = summary(&model(&text, format).encode());
        assert!(stats.meshes >= 1, "{format}");
        assert_eq!(stats.triangles, 12, "{format}");
        assert!(stats.vertices >= 8, "{format}");
        let dimensions =
            [stats.upper[0] - stats.lower[0], stats.upper[1] - stats.lower[1], stats.upper[2] - stats.lower[2]];
        let center = [
            (stats.lower[0] + stats.upper[0]) / 2.0,
            (stats.lower[1] + stats.upper[1]) / 2.0,
            (stats.lower[2] + stats.upper[2]) / 2.0,
        ];
        let radius = (dimensions[0] * dimensions[0] + dimensions[1] * dimensions[1] + dimensions[2] * dimensions[2])
            .sqrt()
            / 2.0;
        close(dimensions[0], 2.0, 0.001);
        close(dimensions[1], 4.0, 0.001);
        close(dimensions[2], 6.0, 0.001);
        close(center[0], 1.0, 0.001);
        close(center[1], 2.0, 0.001);
        close(center[2], 3.0, 0.001);
        close(radius, expected_radius, 0.001);
    }

    assert_eq!(read(b"hello", "txt", Limits::STANDARD, &NoResources), Err(Error::UnsupportedFormat));
    assert!(read(b"not a model", "obj", Limits::STANDARD, &NoResources).is_err());
}

#[test]
fn obj_quad_refused_when_max_triangles_is_one() {
    let limits = Limits { max_triangles: 1, ..Limits::STANDARD };
    let quad = b"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n";
    assert_eq!(read(quad, "obj", limits, &NoResources), Err(Error::TooComplex));
}

#[test]
fn a_byte_order_mark_does_not_hide_the_first_line() {
    let obj = model("\u{feff}v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n", "obj");
    let stl = model(
        "\u{feff}solid one\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid one\n",
        "stl",
    );
    for payload in [obj, stl] {
        close(area(&payload.meshes[0]), 0.5, 1e-6);
    }
}

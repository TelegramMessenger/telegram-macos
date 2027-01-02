use telegram_models::{Limits, NoResources, read_with_threads};

#[test]
fn a_missing_normal_of_the_file_is_one_of_the_computed_in_their_order() {
    let points = "v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\n";
    for (number, expected) in [(1, [0.0, 0.0, 1.0]), (2, [1.0, 0.0, 0.0]), (3, [0.0, 1.0, 0.0])] {
        let faces = format!("f 1 2 3\nf 1 3 4\nf 1 4 2\nf 1//{number} 2//{number} 3//{number}\n");
        for threads in [1, 3] {
            let data = format!("{points}{faces}");
            let model = read_with_threads(data.as_bytes(), "obj", Limits::STANDARD, &NoResources, threads).unwrap();
            let mesh = &model.meshes[0];
            for index in &mesh.indices[9..] {
                assert_eq!(mesh.normals[*index as usize * 3..][..3], expected, "normal {number}");
            }
        }
    }
}

#[test]
fn ply_vertex_elements_with_mixed_normals_do_not_misalign_or_drop_normals() {
    let second_has_normals = "\
ply
format ascii 1.0
element vertex 3
property float x
property float y
property float z
element vertex 3
property float x
property float y
property float z
property float nx
property float ny
property float nz
element face 1
property list uchar int vertex_indices
end_header
0 0 0
1 0 0
0 1 0
0 0 1 1 0 0
1 0 1 1 0 0
0 1 1 1 0 0
3 0 1 2
";
    let first_has_normals = "\
ply
format ascii 1.0
element vertex 3
property float x
property float y
property float z
property float nx
property float ny
property float nz
element vertex 3
property float x
property float y
property float z
element face 2
property list uchar int vertex_indices
end_header
0 0 0 1 0 0
1 0 0 1 0 0
0 1 0 1 0 0
0 0 1
1 0 1
0 1 1
3 0 1 2
3 3 4 5
";
    for (name, data) in [("second_has_normals", second_has_normals), ("first_has_normals", first_has_normals)] {
        let model = read_with_threads(data.as_bytes(), "ply", Limits::STANDARD, &NoResources, 1).unwrap();
        let mesh = &model.meshes[0];
        assert_eq!(mesh.normals.len(), mesh.positions.len(), "{name}");
        for normal in mesh.normals.as_chunks::<3>().0 {
            assert_eq!(normal, &[0.0, 0.0, 1.0], "{name}");
        }
    }
}

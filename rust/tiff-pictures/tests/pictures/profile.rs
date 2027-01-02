pub const SRGB: [[f64; 3]; 3] = [[0.43607, 0.22249, 0.01392], [0.38515, 0.71687, 0.09708], [0.14307, 0.06061, 0.71410]];
pub const P3: [[f64; 3]; 3] = [[0.51512, 0.24120, -0.00105], [0.29198, 0.69225, 0.04189], [0.15710, 0.06657, 0.78407]];

fn fixed(value: f64) -> [u8; 4] {
    ((value * 65536.0).round() as i32).to_be_bytes()
}

fn profile(space: &[u8], tags: &[(&[u8], Vec<u8>)]) -> Vec<i64> {
    let start = 132 + tags.len() * 12;
    let (mut directory, mut body) = ((tags.len() as u32).to_be_bytes().to_vec(), Vec::new());
    for (name, content) in tags {
        directory.extend(*name);
        directory.extend(((start + body.len()) as u32).to_be_bytes());
        directory.extend((content.len() as u32).to_be_bytes());
        body.extend(content);
        body.resize(body.len().next_multiple_of(4), 0);
    }
    let mut file = vec![0; 128];
    file[..4].copy_from_slice(&((start + body.len()) as u32).to_be_bytes());
    file[16..20].copy_from_slice(space);
    file[20..24].copy_from_slice(b"XYZ ");
    file[36..40].copy_from_slice(b"acsp");
    [file, directory, body].concat().into_iter().map(i64::from).collect()
}

pub fn rgb(primaries: [[f64; 3]; 3]) -> Vec<i64> {
    let parameters = [2.4, 1.0 / 1.055, 0.055 / 1.055, 1.0 / 12.92, 0.04045];
    let curve = [b"para\0\0\0\0\0\x03\0\0".to_vec(), parameters.into_iter().flat_map(fixed).collect()].concat();
    let [red, green, blue] =
        primaries.map(|color| [b"XYZ \0\0\0\0".to_vec(), color.into_iter().flat_map(fixed).collect()].concat());
    let colors: [(&[u8], _); 3] = [(b"rXYZ", red), (b"gXYZ", green), (b"bXYZ", blue)];
    let curves: [(&[u8], _); 3] = [(b"rTRC", curve.clone()), (b"gTRC", curve.clone()), (b"bTRC", curve)];
    profile(b"RGB ", &[colors, curves].concat())
}

pub fn linear_gray() -> Vec<i64> {
    profile(b"GRAY", &[(b"kTRC", b"curv\0\0\0\0\0\0\0\x01\x01\0\0\0".to_vec())])
}

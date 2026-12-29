use path_raster::Contours;
use telegram_formula_raster::{Mask, raster, raster_packed};
fn sample() -> Vec<u8> {
    let mut b = Vec::new();
    for v in [4u32, 4, 1 << 23, 1, 1] { b.extend(v.to_le_bytes()); }
    for v in [0.2f32, 0.4, 0.6, 0.8] { b.extend(v.to_le_bytes()); }
    b.extend(4u32.to_le_bytes());
    for p in [[0f64,0.0],[3.0,0.0],[3.0,3.0],[0.0,3.0]] { for v in p { b.extend(v.to_le_bytes()); } }
    b.extend((-1i64).to_le_bytes()); b.extend(1i64.to_le_bytes());
    for v in [3u32, 1, 0] { b.extend(v.to_le_bytes()); }
    b.extend([10, 140, 255]); b
}
#[test]
fn exact_and_bounded() {
    let b = sample(); let mut out = [0; 64];
    assert_eq!(raster_packed(&b,&mut out), Some(()));
    let mut g = Contours::new(); g.push([[0.,0.],[3.,0.],[3.,3.],[0.,3.]]);
    let m = [Mask{x:-1,y:1,width:3,height:1,rgba:false,bytes:&[10,140,255]}];
    assert_eq!(out.as_slice(), raster(4,4,&g,&m,[0.2,0.4,0.6,0.8],1<<23).unwrap());
    for i in 0..b.len() { assert_eq!(raster_packed(&b[..i], &mut out), None); }
    for (offset, value) in [(0, 0u32), (8, u32::MAX), (12, u32::MAX), (16, u32::MAX), (20, f32::NAN.to_bits()), (36, u32::MAX), (128, 2)] {
        let mut bad = b.clone();bad[offset..offset+4].copy_from_slice(&value.to_le_bytes());assert_eq!(raster_packed(&bad,&mut out), None, "offset {offset}");
    }
    let mut trailing = b; trailing.push(0); assert_eq!(raster_packed(&trailing,&mut out), None);
    assert_eq!(raster_packed(&sample(),&mut out[..63]),None);
}

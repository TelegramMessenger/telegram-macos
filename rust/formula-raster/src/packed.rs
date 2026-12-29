use crate::{Mask, raster_into};
use path_raster::Contours;

struct Reader<'a>(&'a [u8]);
impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.0.split_at_checked(n)?;
        self.0 = tail;
        Some(head)
    }
    fn u32(&mut self) -> Option<u32> { Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?)) }
    fn count(&mut self) -> Option<usize> { usize::try_from(self.u32()?).ok() }
    fn i64(&mut self) -> Option<i64> { Some(i64::from_le_bytes(self.take(8)?.try_into().ok()?)) }
    fn f32(&mut self) -> Option<f32> { Some(f32::from_bits(self.u32()?)) }
    fn f64(&mut self) -> Option<f64> { Some(f64::from_le_bytes(self.take(8)?.try_into().ok()?)) }
}

pub fn raster_packed(input: &[u8], output: &mut [u8]) -> Option<()> {
    if input.len() > 96 * 1024 * 1024 { return None; }
    let mut r = Reader(input);
    let (width, height, work, contour_count, mask_count) = (r.count()?, r.count()?, r.count()?, r.count()?, r.count()?);
    if crate::checked_length(width, height)? != output.len() || work > 1 << 23
        || contour_count > 1 << 20 || mask_count > 65536 { return None; }
    let color = [r.f32()?, r.f32()?, r.f32()?, r.f32()?];
    if !color.iter().all(|v| (0.0..=1.0).contains(v)) { return None; }
    let mut geometry = Contours::new();
    let mut total_points = 0usize;
    for _ in 0..contour_count {
        let count = r.count()?;
        total_points = total_points.checked_add(count)?;
        if total_points > 1 << 20 || count.checked_mul(16)? > r.0.len() { return None; }
        let points = (0..count).map(|_| Some([r.f64()?, r.f64()?])).collect::<Option<Vec<_>>>()?;
        geometry.push(points);
    }
    let mut masks = Vec::new();
    let mut total_mask_bytes = 0usize;
    for _ in 0..mask_count {
        let (x, y, w, h) = (r.i64()?, r.i64()?, r.count()?, r.count()?);
        let rgba = match r.u32()? { 0 => false, 1 => true, _ => return None };
        let count = w.checked_mul(h)?.checked_mul(if rgba { 4 } else { 1 })?;
        total_mask_bytes = total_mask_bytes.checked_add(count)?;
        if total_mask_bytes > 64 * 1024 * 1024 { return None; }
        masks.push(Mask { x, y, width: w, height: h, rgba, bytes: r.take(count)? });
    }
    if !r.0.is_empty() { return None; }
    raster_into(width, height, &geometry, &masks, color, work, output)
}

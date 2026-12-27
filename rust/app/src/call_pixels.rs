use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_call_pixels::{Backdrop, Frame, Order, Plane, Size, Turn};

struct Job {
    whole: Size,
    target: Size,
    stride_y: usize,
    stride_u: usize,
    stride_v: usize,
    len_y: usize,
    len_u: usize,
    len_v: usize,
    turn: Turn,
    order: Order,
}

fn i64s(input: &[u8]) -> Option<Vec<i64>> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    Some(chunks.iter().map(|&c| i64::from_ne_bytes(c)).collect())
}

impl Job {
    fn frame<'a>(&self, input: &'a [u8]) -> Option<Frame<'a>> {
        let end_u = self.len_y.checked_add(self.len_u)?;
        let total = end_u.checked_add(self.len_v)?;
        if input.len() != total {
            return None;
        }
        let y = Plane {
            bytes: &input[..self.len_y],
            stride: self.stride_y,
        };
        let u = Plane {
            bytes: &input[self.len_y..end_u],
            stride: self.stride_u,
        };
        let v = Plane {
            bytes: &input[end_u..],
            stride: self.stride_v,
        };
        Frame::new(self.whole, y, u, v)
    }
}

pub(crate) fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |job: &Job| job.target.bytes(),
        || {
            let v = i64s(input)?;
            if v.len() != 12 {
                return None;
            }
            let whole = Size {
                width: usize::try_from(v[0]).ok()?,
                height: usize::try_from(v[1]).ok()?,
            };
            let target = Size {
                width: usize::try_from(v[2]).ok()?,
                height: usize::try_from(v[3]).ok()?,
            };
            let stride_y = usize::try_from(v[4]).ok()?;
            let stride_u = usize::try_from(v[5]).ok()?;
            let stride_v = usize::try_from(v[6]).ok()?;
            let len_y = usize::try_from(v[7]).ok()?;
            let len_u = usize::try_from(v[8]).ok()?;
            let len_v = usize::try_from(v[9]).ok()?;
            let angle = f32::from_bits(u32::try_from(v[10] as u64).ok()?);
            let flags = v[11] as u64;
            if flags & !7 != 0 {
                return None;
            }
            let turn = Turn::new(angle, flags & 1 != 0, flags & 2 != 0)?;
            let order = if flags & 4 != 0 {
                Order::Rgba
            } else {
                Order::Bgra
            };
            if whole.bytes() == 0
                || target.bytes() == 0
                || target.width > whole.width
                || target.height > whole.height
            {
                return None;
            }
            Some(Job {
                whole,
                target,
                stride_y,
                stride_u,
                stride_v,
                len_y,
                len_u,
                len_v,
                turn,
                order,
            })
        },
    )
}

pub(crate) fn paint(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(job) = find::<Job>(id) else {
        return false;
    };
    let Some(frame) = job.frame(input) else {
        return false;
    };
    frame.paint(job.target, job.turn, job.order, output)
}

pub(crate) fn backdrop_frame(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(job) = find::<Job>(id) else {
        return false;
    };
    let Some(frame) = job.frame(input) else {
        return false;
    };
    Backdrop::default().frame(&frame, output)
}

pub(crate) fn backdrop_bitmap(dims: u64, input: &[u8], output: &mut [u8]) -> bool {
    let width = (dims >> 32) as usize;
    let height = (dims as u32) as usize;
    Backdrop::default().bitmap(Size { width, height }, input, output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn words(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    #[test]
    fn paint_and_backdrops_through_border() {
        let cfg = words(&[4, 4, 4, 4, 4, 2, 2, 16, 4, 4, 0, 0]);
        let job = id(open(0, &cfg)).unwrap();
        let mut planes = vec![235u8; 16];
        planes.extend_from_slice(&[128u8; 8]);
        let mut rgba = vec![0u8; 64];
        assert!(paint(job, &planes, &mut rgba));
        assert_eq!(&rgba[..4], &[236, 234, 236, 255]);
        let mut back_from_frame = vec![0u8; Backdrop::SIDE * Backdrop::SIDE * 4];
        let mut back_from_bitmap = vec![0u8; Backdrop::SIDE * Backdrop::SIDE * 4];
        assert!(backdrop_frame(job, &planes, &mut back_from_frame));
        assert!(backdrop_bitmap(
            (4u64 << 32) | 4,
            &rgba,
            &mut back_from_bitmap
        ));
        assert_eq!(back_from_frame, back_from_bitmap);
        assert_eq!(&back_from_frame[..4], &[120, 120, 120, 255]);
    }

    #[test]
    fn invalid_configs_and_sizes_are_refused() {
        assert!(id(open(0, &[0; 16])).is_none());
        assert!(id(open(0, &words(&[4, 4, 5, 4, 4, 2, 2, 16, 4, 4, 0, 0]))).is_none());
        assert!(
            id(open(
                0,
                &words(&[4, 4, 4, 4, 4, 2, 2, 16, 4, 4, 1.0f32.to_bits() as i64, 0])
            ))
            .is_none()
        );
        assert!(id(open(0, &words(&[4, 4, 4, 4, 4, 2, 2, 16, 4, 4, 0, 8]))).is_none());
        let job = id(open(0, &words(&[4, 4, 4, 4, 4, 2, 2, 16, 4, 4, 0, 0]))).unwrap();
        assert!(!paint(job, &[0; 23], &mut [0; 64]));
        assert!(!paint(job, &[0; 24], &mut [0; 60]));
        assert!(!backdrop_bitmap(
            0,
            &[],
            &mut [0; Backdrop::SIDE * Backdrop::SIDE * 4]
        ));
    }
}

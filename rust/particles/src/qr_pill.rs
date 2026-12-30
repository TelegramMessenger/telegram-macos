#[derive(Clone, Copy)]
pub struct State {
    pub issued: f64,
    pub pour_from: f64,
    pub lifetime: f64,
}
type Particle = [f64; 6];
const BAND: f64 = 10.;
const EDGE: f64 = 4.;
const REFILL: f64 = 0.36;
fn hash(x: i32, y: i32) -> f64 {
    let mut h = (x as u32).wrapping_mul(0x8DA6_B343) ^ (y as u32).wrapping_mul(0xD816_3841);
    h ^= h >> 13;
    h = h.wrapping_mul(0x5BD1_E995);
    h ^= h >> 15;
    f64::from(h & 0xffff) / 65535.
}
fn smooth(x: f64) -> f64 {
    x * x * (3. - 2. * x)
}
fn noise(x: f64, y: f64) -> f64 {
    let ix = x.floor();
    let iy = y.floor();
    let ux = smooth(x - ix);
    let uy = smooth(y - iy);
    let i = ix as i32;
    let j = iy as i32;
    let a = hash(i, j);
    let b = hash(i.wrapping_add(1), j);
    let c = hash(i, j.wrapping_add(1));
    let d = hash(i.wrapping_add(1), j.wrapping_add(1));
    let ab = a + (b - a) * ux;
    ab + (c + (d - c) * ux - ab) * uy
}
fn ragged(y: f64, t: f64) -> f64 {
    0.55 * noise(y / 2.6 + 11., t * 0.7) + 0.45 * noise(y / 0.9 + 3., t * 1.6)
}
fn meniscus(y: f64, h: f64, t: f64) -> f64 {
    let u = (y - h / 2.) / (h / 2.);
    7. * u * u + 0.9 * (y * 0.7 + t * 16.).sin()
}
fn chord(y: f64, h: f64) -> f64 {
    let r = h / 2.;
    let dy = y - r;
    (r * r - dy * dy).max(0.).sqrt()
}
fn capsule_right(y: f64, w: f64, h: f64) -> f64 {
    w - h / 2. + chord(y, h)
}
fn capsule_left(y: f64, h: f64) -> f64 {
    h / 2. - chord(y, h)
}
fn front(s: State, w: f64, t: f64) -> f64 {
    let x = ((t - s.issued) / REFILL).clamp(0., 1.);
    let pour = s.pour_from + (1. - s.pour_from) * (0.55 * x + 0.45 * x * x);
    (w + BAND) * ((s.lifetime - (t - s.issued)).max(0.) / s.lifetime).min(pour)
}
fn burst(o: &mut Vec<Particle>, x: f64, y: f64, r: f64, a: f64) {
    o.push([x, y, r * 3.2, 0.3 * a, 1., 1.]);
    o.push([x, y, r, a, 1., 0.]);
}
fn pour(s: State, w: f64, h: f64, t: f64, o: &mut Vec<Particle>) {
    let since = t - s.issued;
    if since < 0. || since >= REFILL + 0.5 {
        return;
    }
    for k in 0..18 {
        let born = REFILL * k as f64 / 18.;
        let r = |salt| hash(k + 9000, salt);
        let life = 0.22 + 0.2 * r(3);
        let tau = since - born;
        if tau < 0. || tau >= life {
            continue;
        }
        let y = 2. + (h - 4.) * r(1);
        let bf = front(s, w, s.issued + born);
        let x0 = (bf - meniscus(y, h, s.issued + born)).min(capsule_right(y, w, h));
        let k01 = tau / life;
        burst(
            o,
            x0 + (-14. + 32. * r(4)) * tau,
            y - (20. + 40. * r(5)) * tau + 18. * tau * tau,
            (0.5 + 0.9 * r(8)) * (1. - 0.5 * k01),
            (1. - k01).powf(1.2),
        );
    }
    let dt = since - REFILL;
    if dt < 0. {
        return;
    }
    for k in 0..26 {
        let r = |salt| hash(k + 7000, salt);
        let life = 0.25 + 0.25 * r(3);
        if dt >= life {
            continue;
        }
        let k01 = dt / life;
        let angle = (r(1) - 0.5) * 2.5;
        let distance = (110. + 170. * r(4)) * (1. - (-6. * dt).exp()) / 6.;
        let y0 = h * (0.12 + 0.76 * r(2));
        let x0 = capsule_right(y0, w, h) - 2.;
        burst(
            o,
            x0 + angle.cos() * distance,
            y0 + angle.sin() * distance - 10. * dt,
            (0.7 + 1.4 * r(8)) * (1. - 0.6 * k01),
            (1. - k01).powf(1.3),
        );
    }
}
#[derive(Clone, Copy)]
struct DustSeed {
    born: f64,
    life: f64,
    spark: bool,
    y: f64,
    edge_x: f64,
    vx: f64,
    vy: f64,
    phase_x: f64,
    phase_y: f64,
    radius: f64,
}
type DustKey = [u64; 5];
type DustCache = Option<(DustKey, Vec<Option<(i64, Option<DustSeed>)>>)>;
thread_local! { static DUST: std::cell::RefCell<DustCache> = const { std::cell::RefCell::new(None) }; }
#[allow(clippy::approx_constant)] // 6.283 mirrors the Swift reference's turn value in the recorded frames
fn dust_seed(k: i64, s: State, w: f64, h: f64, start: f64) -> Option<DustSeed> {
    let born = start + k as f64 / 90.;
    let r = |salt| hash(k as i32, salt);
    let spark = r(9) > 0.92;
    let life = if spark {
        0.6 + 0.5 * r(3)
    } else {
        1.1 + 1.1 * r(3)
    };
    let bf = front(s, w, born);
    if bf <= 1. {
        return None;
    }
    let y = 1.5 + (h - 3.) * r(1);
    let edge_x = (bf - EDGE * ragged(y, born)).min(capsule_right(y, w, h)) - 0.8 + 1.4 * r(2);
    if edge_x <= 0. {
        return None;
    }
    let speed = if spark { 2.2 } else { 1. };
    Some(DustSeed {
        born,
        life,
        spark,
        y,
        edge_x,
        vx: (8. + 24. * r(4)) * speed,
        vy: (4. + 14. * r(5)) * speed,
        phase_x: 6.283 * r(6),
        phase_y: 6.283 * r(7),
        radius: if spark {
            0.6
        } else {
            0.45 + 1.3 * r(8).powf(2.2)
        },
    })
}
pub fn timer(s: State, w: f64, h: f64, t: f64) -> Vec<Particle> {
    let mut o = Vec::with_capacity(400);
    if w <= 0. {
        return o;
    }
    pour(s, w, h, t, &mut o);
    let start = s.issued + REFILL;
    if t <= start {
        return o;
    }
    let now = front(s, w, t);
    if now > 1. {
        for j in 0..8 {
            let y = 2. + (h - 4.) * j as f64 / 7.;
            let x = now - EDGE * ragged(y, t);
            if x >= capsule_right(y, w, h) - 0.5 {
                continue;
            }
            let flicker = noise(j as f64 * 3.1, t * 3.2);
            o.push([
                x,
                y,
                1.8 + 1.2 * flicker,
                0.15 * (0.5 + 0.5 * flicker),
                1.,
                1.,
            ]);
        }
    }
    let first = ((t - 2.2 - start) * 90.).floor().max(0.) as i64;
    let last = ((t - start) * 90.).floor() as i64;
    if last < first {
        return o;
    }
    DUST.with(|cache| {
        let mut cache = cache.borrow_mut();
        let key = [
            s.issued.to_bits(),
            s.pour_from.to_bits(),
            s.lifetime.to_bits(),
            w.to_bits(),
            h.to_bits(),
        ];
        if !cache.as_ref().is_some_and(|(old, _)| *old == key) {
            *cache = Some((key, vec![None; 256]));
        }
        let ring = &mut cache.as_mut().unwrap().1;
        for k in first..=last {
            let i = (k as usize) % ring.len();
            if !ring[i].is_some_and(|(old, _)| old == k) {
                ring[i] = Some((k, dust_seed(k, s, w, h, start)));
            }
            let Some((_, Some(d))) = ring[i] else {
                continue;
            };
            let tau = t - d.born;
            if tau < 0. || tau >= d.life {
                continue;
            }
            let k01 = tau / d.life;
            let px =
                d.edge_x + d.vx * tau + 7. * tau * tau + 2.2 * (2.6 * tau + d.phase_x).sin() * tau;
            let py = d.y - d.vy * tau - 6. * tau * tau + 1.8 * (3.3 * tau + d.phase_y).cos() * tau;
            let radius = d.radius * (1. - 0.5 * k01);
            let heat = (1. - k01 * if d.spark { 1.4 } else { 2.5 }).max(0.);
            let alpha = (tau * 12.).min(1.) * (1. - k01).powf(1.4) * 0.95;
            if heat > 0.05 {
                o.push([
                    px,
                    py,
                    radius * 3. * (0.6 + 0.4 * heat),
                    0.22 * alpha * heat,
                    heat,
                    1.,
                ]);
            }
            o.push([px, py, radius, alpha, heat, 0.]);
        }
    });

    o
}
#[derive(Clone, Copy)]
struct ShatterSeed {
    x: f64,
    y: f64,
    cos: f64,
    sin: f64,
    speed: f64,
    life: f64,
    fine: bool,
    phase: f64,
    fall: f64,
    size: f64,
}
thread_local! { static SHATTER: std::cell::RefCell<Option<(u64,u64,Vec<ShatterSeed>)>> = const { std::cell::RefCell::new(None) }; }
#[allow(clippy::approx_constant)] // 6.283 mirrors the Swift reference's turn value in the recorded frames
fn shatter_seeds(w: f64, front: f64) -> Vec<ShatterSeed> {
    let h = 24.;
    let count = (70. + 230. * front / w.max(1.)) as i32;
    let cx = front / 2.;
    let cy = h / 2.;
    let mut seeds = Vec::with_capacity(count as usize);
    for k in 0..count {
        let r = |salt| hash(k.wrapping_add(5000), salt);
        let y = 1. + (h - 2.) * r(2);
        let left = capsule_left(y, h);
        let right = front.min(capsule_right(y, w, h));
        if right <= left {
            continue;
        }
        let x = left + (right - left) * r(1);
        let dx0 = (x - cx) / cx.max(1.);
        let dy0 = (y - cy) / cy * 1.6;
        let a = dy0.atan2(dx0) + (r(3) - 0.5) * 1.6;
        let len = (dx0 * dx0 + dy0 * dy0).sqrt();
        let fine = r(8) < 0.82;
        let life = if fine {
            0.35 + 0.3 * r(5)
        } else {
            0.5 + 0.25 * r(5)
        };
        let speed = (if fine {
            150. + 300. * r(4)
        } else {
            80. + 120. * r(4)
        }) * (0.55 + 0.45 * len.min(1.));
        let size = if fine {
            0.45 + 0.9 * r(9).powf(1.6)
        } else {
            1.4 + 1.6 * r(9)
        };
        seeds.push(ShatterSeed {
            x,
            y,
            cos: a.cos(),
            sin: a.sin(),
            speed,
            life,
            fine,
            phase: 6.283 * r(6),
            fall: 10. + 16. * r(7),
            size,
        });
    }
    seeds
}
pub fn shatter(at: f64, w: f64, level: f64, t: f64) -> Vec<Particle> {
    let since = t - at;
    let front = w.min(level * (w + BAND));
    let mut o = Vec::new();
    if since < 0. || since >= 0.75 || front <= 1. {
        return o;
    }
    let heat = (1. - since / 0.2).max(0.);
    let fine_drag = 1. - (-6. * since).exp();
    let coarse_drag = 1. - (-4.5 * since).exp();
    SHATTER.with(|cache| {
        let mut cache = cache.borrow_mut();
        let key = (w.to_bits(), front.to_bits());
        if !cache.as_ref().is_some_and(|(a, b, _)| (*a, *b) == key) {
            *cache = Some((key.0, key.1, shatter_seeds(w, front)));
        }
        let seeds = &cache.as_ref().unwrap().2;
        o.reserve(seeds.len() * 2);
        for seed in seeds {
            if since >= seed.life {
                continue;
            }
            let travel = if seed.fine {
                seed.speed * fine_drag / 6.
            } else {
                seed.speed * coarse_drag / 4.5
            };
            let k01 = since / seed.life;
            let px = seed.x + seed.cos * travel + 2.4 * (5. * since + seed.phase).sin() * since;
            let py = seed.y + seed.sin * travel - seed.fall * since * since;
            let size = seed.size * (1. - 0.45 * k01);
            let alpha = (1. - k01).powf(1.25);
            if heat > 0.05 {
                o.push([px, py, size * 3., 0.28 * heat, heat, 1.]);
            }
            o.push([px, py, size, alpha, heat, 0.]);
        }
    });
    o
}
pub fn outline(front: f64, x: f64, y: f64, w: f64, h: f64, t: f64, liquid: f64) -> Vec<[f64; 2]> {
    let max_x = x + w;
    let max_y = y + h;
    if front >= max_x + BAND {
        return vec![
            [x - 2., y - 2.],
            [max_x + 2., y - 2.],
            [max_x + 2., max_y + 2.],
            [x - 2., max_y + 2.],
        ];
    }
    if front <= x {
        return vec![];
    }
    let mut o = Vec::with_capacity(29);
    o.push([x - 2., y - 2.]);
    for i in 0..=26 {
        let yy = y - 2. + (h + 4.) * i as f64 / 26.;
        o.push([
            front - EDGE * ragged(yy, t) * (1. - liquid) - meniscus(yy - y, h, t) * liquid,
            yy,
        ]);
    }
    o.push([x - 2., max_y + 2.]);
    o
}
pub fn wire(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let expected = match id {
        0 => 48,
        1 => 32,
        2 => 56,
        _ => return false,
    };
    if input.len() != expected || output.len() < 8 {
        return false;
    }
    let v: Vec<_> = input
        .chunks_exact(8)
        .map(|p| f64::from_le_bytes(p.try_into().unwrap()))
        .collect();
    if v.iter().any(|x| !x.is_finite() || x.abs() > 1e8) {
        return false;
    }
    fn write<const N: usize>(o: &mut [u8], rows: Vec<[f64; N]>) -> bool {
        let len = 8 + 8 * N * rows.len();
        if len > o.len() {
            return false;
        }
        o[..8].copy_from_slice(&(rows.len() as f64).to_le_bytes());
        for (dst, value) in o[8..len]
            .chunks_exact_mut(8)
            .zip(rows.into_iter().flatten())
        {
            dst.copy_from_slice(&value.to_le_bytes());
        }
        true
    }
    match (id, v.as_slice()) {
        (0, [issued, pour_from, lifetime, w, h, t])
            if *lifetime > 0. && *h > 0. && *w >= 0. && (*t - *issued).abs() < 1e7 =>
        {
            write(
                output,
                timer(
                    State {
                        issued: *issued,
                        pour_from: *pour_from,
                        lifetime: *lifetime,
                    },
                    *w,
                    *h,
                    *t,
                ),
            )
        }
        (1, [at, w, level, t]) if *w >= 0. => write(output, shatter(*at, *w, *level, *t)),
        (2, [f, x, y, w, h, t, l]) if *h > 0. && *w >= 0. => {
            write(output, outline(*f, *x, *y, *w, *h, *t, *l))
        }
        _ => false,
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capsule_at_center() {
        assert!(capsule_left(12., 24.).abs() <= 0.001);
        assert!((capsule_right(12., 100., 24.) - 100.).abs() <= 0.001);
    }
}

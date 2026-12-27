pub type Vec3 = [f32; 3];
pub type Vec4 = [f32; 4];
pub type Mat3 = [f32; 9];
pub type Mat4 = [f32; 16];

pub const IDENTITY: Mat4 = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0];

const APPLE: bool = cfg!(all(target_vendor = "apple", target_arch = "aarch64"));

#[inline(always)]
fn add_product(a: f32, b: f32, c: f32) -> f32 {
    if APPLE { a.mul_add(b, c) } else { a * b + c }
}

pub fn reciprocal_first(x: f32) -> f32 {
    if APPLE && x.is_normal() {
        let bits = x.abs().to_bits();
        let bucket = 256 + ((bits >> 15) & 255);
        let significand = (262_144 + bucket) / (2 * bucket + 1);
        let estimate = significand as f32 * 2f32.powi(-8 - ((bits >> 23) as i32 - 126));
        if x < 0.0 { -estimate } else { estimate }
    } else {
        x.recip()
    }
}

pub fn reciprocal(x: f32) -> f32 {
    if APPLE && x.is_normal() {
        let magnitude = x.abs();
        let bits = magnitude.to_bits();
        let bucket = 256 + ((bits >> 15) & 255);
        let significand = (262_144 + bucket) / (2 * bucket + 1);
        let exponent = (bits >> 23) as i32 - 126;
        let estimate = significand as f32 * 2f32.powi(-8 - exponent);
        let mut value = if x < 0.0 { -estimate } else { estimate };
        if !value.is_normal() {
            return x.recip();
        }
        for _ in 0..2 {
            value *= (-x).mul_add(value, 2.0);
        }
        value
    } else {
        x.recip()
    }
}

#[inline(always)]
pub fn cross(a: Vec3, b: Vec3) -> Vec3 {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}

fn simd_cross(a: Vec3, b: Vec3) -> Vec3 {
    if APPLE {
        std::array::from_fn(|i| {
            let (j, k) = ((i + 1) % 3, (i + 2) % 3);
            a[j].mul_add(b[k], -(a[k] * b[j]))
        })
    } else {
        cross(a, b)
    }
}

#[inline(always)]
pub fn dot(a: Vec3, b: Vec3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

#[inline(always)]
pub fn length(v: Vec3) -> f32 {
    dot(v, v).sqrt()
}

#[inline(always)]
pub fn direction(v: Vec3) -> Vec3 {
    let length = length(v);
    if length > 0.0 && length.is_finite() { [v[0] / length, v[1] / length, v[2] / length] } else { [0.0, 1.0, 0.0] }
}

pub fn is_finite(v: Vec3) -> bool {
    v[0].is_finite() && v[1].is_finite() && v[2].is_finite()
}

fn column3(m: &Mat3, index: usize) -> Vec3 {
    [m[index * 3], m[index * 3 + 1], m[index * 3 + 2]]
}

fn column4(m: &Mat4, index: usize) -> Vec4 {
    [m[index * 4], m[index * 4 + 1], m[index * 4 + 2], m[index * 4 + 3]]
}

pub fn linear(m: &Mat4) -> Mat3 {
    [m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]]
}

pub fn determinant3(m: &Mat3) -> f32 {
    dot(column3(m, 0), simd_cross(column3(m, 1), column3(m, 2)))
}

pub fn transpose3(m: &Mat3) -> Mat3 {
    [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]
}

pub fn inverse3(m: &Mat3) -> Mat3 {
    let (a, b, c) = (column3(m, 0), column3(m, 1), column3(m, 2));
    let scale = reciprocal(determinant3(m));
    let scaled = |v: Vec3| [v[0] * scale, v[1] * scale, v[2] * scale];
    let (x, y, z) = (scaled(simd_cross(b, c)), scaled(simd_cross(c, a)), scaled(simd_cross(a, b)));
    transpose3(&[x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]])
}

#[inline(always)]
pub fn mul_vec3(m: &Mat3, v: Vec3) -> Vec3 {
    let mut out = [0.0; 3];
    for (row, slot) in out.iter_mut().enumerate() {
        *slot = if APPLE {
            add_product(m[6 + row], v[2], add_product(m[3 + row], v[1], m[row] * v[0]))
        } else {
            m[row] * v[0] + m[3 + row] * v[1] + m[6 + row] * v[2]
        };
    }
    out
}

#[inline(always)]
pub fn mul_vec4(m: &Mat4, v: Vec4) -> Vec4 {
    let mut out = [0.0; 4];
    for (row, slot) in out.iter_mut().enumerate() {
        *slot = if APPLE {
            let first = add_product(m[4 + row], v[1], m[row] * v[0]);
            add_product(m[12 + row], v[3], add_product(m[8 + row], v[2], first))
        } else {
            let first = m[row] * v[0] + m[4 + row] * v[1];
            first + m[8 + row] * v[2] + m[12 + row] * v[3]
        };
    }
    out
}

pub fn mul_mat4(left: &Mat4, right: &Mat4) -> Mat4 {
    let mut out = [0.0; 16];
    for column in 0..4 {
        let product = mul_vec4(left, column4(right, column));
        out[column * 4..column * 4 + 4].copy_from_slice(&product);
    }
    out
}

pub fn transpose4(m: &Mat4) -> Mat4 {
    let mut out = [0.0; 16];
    for column in 0..4 {
        for row in 0..4 {
            out[row * 4 + column] = m[column * 4 + row];
        }
    }
    out
}

struct Minors {
    lower: [f32; 6],
    upper: [f32; 6],
}

fn pairs(a: Vec4, b: Vec4) -> [f32; 6] {
    [
        a[0] * b[1] - b[0] * a[1],
        a[0] * b[2] - b[0] * a[2],
        a[0] * b[3] - b[0] * a[3],
        a[1] * b[2] - b[1] * a[2],
        a[1] * b[3] - b[1] * a[3],
        a[2] * b[3] - b[2] * a[3],
    ]
}

impl Minors {
    fn new(m: &Mat4) -> Minors {
        Minors { lower: pairs(column4(m, 0), column4(m, 1)), upper: pairs(column4(m, 2), column4(m, 3)) }
    }

    fn determinant(&self) -> f32 {
        let (l, u) = (&self.lower, &self.upper);
        let first = l[0] * u[5] - l[1] * u[4] + l[2] * u[3];
        first + l[3] * u[2] - l[4] * u[1] + l[5] * u[0]
    }
}

pub fn determinant4(m: &Mat4) -> f32 {
    if APPLE {
        return determinant4_fused(m);
    }
    Minors::new(m).determinant()
}

fn determinant4_fused(m: &Mat4) -> f32 {
    let (c0, c1, c2, c3) = (column4(m, 0), column4(m, 1), column4(m, 2), column4(m, 3));
    let lane = |l: usize| {
        let at = |column: &Vec4, shift: usize| column[(l + shift) % 4];
        let (v4, v5, v6, v7, v16) = (at(&c1, 1), at(&c2, 2), at(&c3, 3), at(&c2, 3), at(&c3, 2));
        let first = v6.mul_add(v5, v7 * -v16);
        let (v18, v3, v2) = (at(&c1, 2), at(&c3, 1), at(&c2, 1));
        let second = v3.mul_add(v7, v2 * -v6);
        let third = first.mul_add(v4, v18 * second);
        let fourth = v16.mul_add(v2, v5 * -v3);
        c0[l] * fourth.mul_add(at(&c1, 3), third)
    };
    let products = [lane(0), lane(1), lane(2), lane(3)];
    (products[0] - products[1]) + (products[2] - products[3])
}

pub fn inverse4(m: &Mat4) -> Mat4 {
    let (a, b, c, d) = (column4(m, 0), column4(m, 1), column4(m, 2), column4(m, 3));
    let minors = Minors::new(m);
    let (l, u) = (&minors.lower, &minors.upper);
    let scale = 1.0 / minors.determinant();
    let columns = [
        [
            b[1] * u[5] - b[2] * u[4] + b[3] * u[3],
            a[2] * u[4] - a[1] * u[5] - a[3] * u[3],
            d[1] * l[5] - d[2] * l[4] + d[3] * l[3],
            c[2] * l[4] - c[1] * l[5] - c[3] * l[3],
        ],
        [
            b[2] * u[2] - b[0] * u[5] - b[3] * u[1],
            a[0] * u[5] - a[2] * u[2] + a[3] * u[1],
            d[2] * l[2] - d[0] * l[5] - d[3] * l[1],
            c[0] * l[5] - c[2] * l[2] + c[3] * l[1],
        ],
        [
            b[0] * u[4] - b[1] * u[2] + b[3] * u[0],
            a[1] * u[2] - a[0] * u[4] - a[3] * u[0],
            d[0] * l[4] - d[1] * l[2] + d[3] * l[0],
            c[1] * l[2] - c[0] * l[4] - c[3] * l[0],
        ],
        [
            b[1] * u[1] - b[0] * u[3] - b[2] * u[0],
            a[0] * u[3] - a[1] * u[1] + a[2] * u[0],
            d[1] * l[1] - d[0] * l[3] - d[2] * l[0],
            c[0] * l[3] - c[1] * l[1] + c[2] * l[0],
        ],
    ];
    let mut out = [0.0; 16];
    for (column, values) in columns.iter().enumerate() {
        for (row, value) in values.iter().enumerate() {
            out[column * 4 + row] = value * scale;
        }
    }
    out
}

pub fn normal_transform(m: &Mat4) -> (Mat3, bool) {
    let linear = linear(m);
    let determinant = determinant3(&linear);
    let matrix = if determinant.abs() > f32::MIN_POSITIVE { transpose3(&inverse3(&linear)) } else { linear };
    (matrix, determinant < 0.0)
}

pub fn length4(value: Vec4) -> f32 {
    let [x, y, z, w] = value.map(|part| part * part);
    if APPLE { ((x + z) + (y + w)).sqrt() } else { (x + y + z + w).sqrt() }
}

pub fn quaternion(value: Vec4) -> Vec4 {
    let length = length4(value);
    if length.is_finite() && length > 1e-6 {
        [value[0] / length, value[1] / length, value[2] / length, value[3] / length]
    } else {
        [0.0, 0.0, 0.0, 1.0]
    }
}

pub fn real_first_quaternion(w: f32, x: f32, y: f32, z: f32) -> Vec4 {
    quaternion([x, y, z, w])
}

pub fn quaternion_multiply(a: Vec4, b: Vec4) -> Vec4 {
    if APPLE {
        let first = [b[3], -b[2], b[1], -b[0]];
        let second = [b[2], b[3], -b[0], -b[1]];
        let third = [-b[1], b[0], b[3], -b[2]];
        return std::array::from_fn(|lane| {
            let left = third[lane].mul_add(a[2], b[lane] * a[3]);
            let right = first[lane].mul_add(a[0], second[lane] * a[1]);
            left + right
        });
    }
    let (ai, bi) = ([a[0], a[1], a[2]], [b[0], b[1], b[2]]);
    let c = cross(ai, bi);
    let mut out = [0.0; 4];
    for axis in 0..3 {
        out[axis] = a[3] * bi[axis] + b[3] * ai[axis] + c[axis];
    }
    out[3] = a[3] * b[3] - dot(ai, bi);
    out
}

pub fn matrix3_from_quaternion(q: Vec4) -> Mat3 {
    if APPLE {
        let mut m = [0.0; 9];
        for i in 0..3 {
            let (j, k) = ((i + 1) % 3, (i + 2) % 3);
            let next = (i + 1) % 4;
            let second = q[next] * q[next];
            let mut diagonal = add_product(q[i], q[i], if next == 3 { second } else { -second });
            for step in 2..4 {
                let axis = (i + step) % 4;
                let part = q[axis];
                diagonal = add_product(if axis == 3 { part } else { -part }, part, diagonal);
            }
            m[i * 3 + i] = diagonal;
            m[i * 3 + j] = 2.0 * add_product(q[i], q[j], q[k] * q[3]);
            m[i * 3 + k] = 2.0 * add_product(q[i], q[k], -q[j] * q[3]);
        }
        return m;
    }
    let (xx, yy, zz) = (q[0] * q[0], q[1] * q[1], q[2] * q[2]);
    let (xy, xz, yz) = (q[0] * q[1], q[0] * q[2], q[1] * q[2]);
    let (xw, yw, zw) = (q[0] * q[3], q[1] * q[3], q[2] * q[3]);
    [
        1.0 - 2.0 * (yy + zz),
        2.0 * (xy + zw),
        2.0 * (xz - yw),
        2.0 * (xy - zw),
        1.0 - 2.0 * (zz + xx),
        2.0 * (yz + xw),
        2.0 * (xz + yw),
        2.0 * (yz - xw),
        1.0 - 2.0 * (yy + xx),
    ]
}

pub fn matrix4_from_quaternion(q: Vec4) -> Mat4 {
    let m = matrix3_from_quaternion(q);
    [m[0], m[1], m[2], 0.0, m[3], m[4], m[5], 0.0, m[6], m[7], m[8], 0.0, 0.0, 0.0, 0.0, 1.0]
}

pub fn quaternion_from_axis_angle(angle: f32, axis: Vec3) -> Vec4 {
    let half = angle / 2.0;
    let sine = half.sin();
    [axis[0] * sine, axis[1] * sine, axis[2] * sine, half.cos()]
}

pub fn quaternion_from_matrix(m: &Mat3) -> Vec4 {
    let (a, b, c) = (column3(m, 0), column3(m, 1), column3(m, 2));
    let trace = a[0] + b[1] + c[2];
    let ratio = |value: f32, r: f32| if APPLE { value * reciprocal(r) } else { value / r };
    if trace >= 0.0 {
        let r = 2.0 * (1.0 + trace).sqrt();
        [ratio(b[2] - c[1], r), ratio(c[0] - a[2], r), ratio(a[1] - b[0], r), r * 0.25]
    } else if a[0] >= b[1] && a[0] >= c[2] {
        let r = 2.0 * (1.0 - b[1] - c[2] + a[0]).sqrt();
        [r * 0.25, ratio(a[1] + b[0], r), ratio(a[2] + c[0], r), ratio(b[2] - c[1], r)]
    } else if b[1] >= c[2] {
        let r = 2.0 * (1.0 - a[0] - c[2] + b[1]).sqrt();
        [ratio(a[1] + b[0], r), r * 0.25, ratio(b[2] + c[1], r), ratio(c[0] - a[2], r)]
    } else {
        let r = 2.0 * (1.0 - a[0] - b[1] + c[2]).sqrt();
        [ratio(a[2] + c[0], r), ratio(b[2] + c[1], r), r * 0.25, ratio(a[1] - b[0], r)]
    }
}

pub fn decompose(m: &Mat4) -> (Vec3, Vec4, Vec3) {
    let translation = [m[12], m[13], m[14]];
    let linear = linear(m);
    let columns = [column3(&linear, 0), column3(&linear, 1), column3(&linear, 2)];
    let mut scale = [length(columns[0]), length(columns[1]), length(columns[2])];
    if determinant3(&linear) < 0.0 {
        scale[0] = -scale[0];
    }
    let fallback = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    let mut rotation = [0.0; 9];
    for axis in 0..3 {
        let column = if scale[axis].abs() > 1e-7 {
            let s = scale[axis];
            [columns[axis][0] / s, columns[axis][1] / s, columns[axis][2] / s]
        } else {
            fallback[axis]
        };
        rotation[axis * 3..axis * 3 + 3].copy_from_slice(&column);
    }
    let rotation = quaternion_from_matrix(&rotation);
    for value in &mut scale {
        if !value.is_finite() {
            *value = 1.0;
        }
    }
    let translation = if is_finite(translation) { translation } else { [0.0; 3] };
    (translation, quaternion(rotation), scale)
}

pub fn dot4(a: Vec4, b: Vec4) -> f32 {
    let [x, y, z, w] = std::array::from_fn(|index| a[index] * b[index]);
    if APPLE { (x + z) + (y + w) } else { x + y + z + w }
}

pub fn rotation_normalize(value: Vec4) -> Vec4 {
    if !APPLE {
        let length = length4(value);
        return value.map(|part| part / length);
    }
    let [x, y, z, w] = value.map(|part| part * part);
    let square = (x + z) + (y + w);
    if square == 0.0 {
        return [0.0, 0.0, 0.0, 1.0];
    }
    if !(0.25..4.0).contains(&square) {
        return quaternion(value);
    }
    let base = if square >= 1.0 { 0.5 } else { 1.0 };
    let m = f64::from(square * base * base);
    let steps = if m < 0.5 { 512.0 } else { 256.0 };
    let midpoint = ((m * steps).floor() + 0.5) / steps;
    let mut estimate = (256.0 / midpoint.sqrt()).round() as f32 / 256.0 * base;
    for _ in 0..2 {
        estimate *= (-square).mul_add(estimate * estimate, 3.0) * 0.5;
    }
    value.map(|part| part * estimate)
}

pub fn slerp(start: Vec4, end: Vec4, t: f32) -> Vec4 {
    let sinc = |x: f32| if x == 0.0 { 1.0 } else { x.sin() / x };
    let to = if dot4(start, end) >= 0.0 { end } else { end.map(|part| -part) };
    let difference: Vec4 = std::array::from_fn(|index| start[index] - to[index]);
    let sum: Vec4 = std::array::from_fn(|index| start[index] + to[index]);
    let angle = 2.0 * length4(difference).atan2(length4(sum));
    let whole = sinc(angle);
    let scale = if APPLE { reciprocal(whole) } else { 1.0 / whole };
    let before = (1.0 - t) * angle;
    let first = if before.to_bits() == angle.to_bits() { whole } else { sinc(before) };
    let from_weight = first * scale * (1.0 - t);
    let to_weight = sinc(t * angle) * scale * t;
    let mixed: Vec4 = std::array::from_fn(|index| add_product(from_weight, start[index], to_weight * to[index]));
    rotation_normalize(mixed)
}

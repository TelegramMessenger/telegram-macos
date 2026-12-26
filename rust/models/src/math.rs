pub type Vec3 = [f32; 3];
pub type Vec4 = [f32; 4];
pub type Mat3 = [f32; 9];
pub type Mat4 = [f32; 16];

pub const IDENTITY: Mat4 = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0];

#[inline(always)]
pub fn cross(a: Vec3, b: Vec3) -> Vec3 {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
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
    dot(column3(m, 0), cross(column3(m, 1), column3(m, 2)))
}

pub fn transpose3(m: &Mat3) -> Mat3 {
    [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]
}

pub fn inverse3(m: &Mat3) -> Mat3 {
    let (a, b, c) = (column3(m, 0), column3(m, 1), column3(m, 2));
    let scale = 1.0 / determinant3(m);
    let scaled = |v: Vec3| [v[0] * scale, v[1] * scale, v[2] * scale];
    let (x, y, z) = (scaled(cross(b, c)), scaled(cross(c, a)), scaled(cross(a, b)));
    transpose3(&[x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]])
}

#[inline(always)]
pub fn mul_vec3(m: &Mat3, v: Vec3) -> Vec3 {
    let mut out = [0.0; 3];
    for (row, slot) in out.iter_mut().enumerate() {
        *slot = m[row] * v[0] + m[3 + row] * v[1] + m[6 + row] * v[2];
    }
    out
}

#[inline(always)]
pub fn mul_vec4(m: &Mat4, v: Vec4) -> Vec4 {
    let mut out = [0.0; 4];
    for (row, slot) in out.iter_mut().enumerate() {
        let first = m[row] * v[0] + m[4 + row] * v[1];
        *slot = first + m[8 + row] * v[2] + m[12 + row] * v[3];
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
    Minors::new(m).determinant()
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

pub fn quaternion(value: Vec4) -> Vec4 {
    let length = (value[0] * value[0] + value[1] * value[1] + value[2] * value[2] + value[3] * value[3]).sqrt();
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
    if trace >= 0.0 {
        let r = 2.0 * (1.0 + trace).sqrt();
        [(b[2] - c[1]) / r, (c[0] - a[2]) / r, (a[1] - b[0]) / r, r / 4.0]
    } else if a[0] >= b[1] && a[0] >= c[2] {
        let r = 2.0 * (1.0 - b[1] - c[2] + a[0]).sqrt();
        [r / 4.0, (a[1] + b[0]) / r, (a[2] + c[0]) / r, (b[2] - c[1]) / r]
    } else if b[1] >= c[2] {
        let r = 2.0 * (1.0 - a[0] - c[2] + b[1]).sqrt();
        [(a[1] + b[0]) / r, r / 4.0, (b[2] + c[1]) / r, (c[0] - a[2]) / r]
    } else {
        let r = 2.0 * (1.0 - a[0] - b[1] + c[2]).sqrt();
        [(a[2] + c[0]) / r, (b[2] + c[1]) / r, r / 4.0, (a[1] - b[0]) / r]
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

pub fn slerp(start: Vec4, end: Vec4, t: f32) -> Vec4 {
    let dot4 = |a: Vec4, b: Vec4| a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
    let len4 = |a: Vec4| dot4(a, a).sqrt();
    let sinc = |x: f32| if x == 0.0 { 1.0 } else { x.sin() / x };
    let to = if dot4(start, end) >= 0.0 { end } else { [-end[0], -end[1], -end[2], -end[3]] };
    let difference = [start[0] - to[0], start[1] - to[1], start[2] - to[2], start[3] - to[3]];
    let sum = [start[0] + to[0], start[1] + to[1], start[2] + to[2], start[3] + to[3]];
    let angle = 2.0 * len4(difference).atan2(len4(sum));
    let scale = 1.0 / sinc(angle);
    let from_weight = sinc((1.0 - t) * angle) * scale * (1.0 - t);
    let to_weight = sinc(t * angle) * scale * t;
    let mixed = [
        from_weight * start[0] + to_weight * to[0],
        from_weight * start[1] + to_weight * to[1],
        from_weight * start[2] + to_weight * to[2],
        from_weight * start[3] + to_weight * to[3],
    ];
    let length = len4(mixed);
    [mixed[0] / length, mixed[1] / length, mixed[2] / length, mixed[3] / length]
}

use crate::math::{Mat3, Mat4, Vec4, column3, column4, transpose4};

fn two_to(exponent: i32) -> f64 {
    2f64.powi(exponent)
}

fn parts(x: f32) -> (i32, u32) {
    let bits = f64::from(x.abs()).to_bits();
    ((bits >> 52) as i32 - 1023, 256 | ((bits >> 44) & 255) as u32)
}

fn reciprocal_estimate(x: f32) -> f32 {
    if x.is_nan() || x == 0.0 || x.is_infinite() {
        return x.recip();
    }
    let (exponent, bucket) = parts(x);
    if exponent < -128 {
        return f32::INFINITY.copysign(x);
    }
    let significand = (262_144 + bucket) / (2 * bucket + 1);
    ((f64::from(significand) * two_to(-9 - exponent)) as f32).copysign(x)
}

pub fn reciprocal(x: f32) -> f32 {
    let mut value = reciprocal_estimate(x);
    for _ in 0..2 {
        value *= if x == 0.0 || x.is_infinite() { 2.0 } else { (-x).mul_add(value, 2.0) };
    }
    value
}

fn reciprocal_root_estimate(x: f32) -> f32 {
    if x.is_nan() || x == 0.0 || x.is_infinite() {
        return x.recip();
    }
    let (exponent, bucket) = parts(x);
    let odd = exponent.rem_euclid(2);
    let middle = if odd == 1 { 2 * (bucket | 1) } else { bucket | 1 };
    let significand = (((1 << 28) - 1) / middle).isqrt().div_ceil(2);
    (f64::from(significand) * two_to(-9 - (exponent - odd) / 2)) as f32
}

pub fn reciprocal_root(x: f32) -> f32 {
    let mut value = reciprocal_root_estimate(x);
    for _ in 0..2 {
        value *= if x == 0.0 || x.is_infinite() { 1.5 } else { (-x).mul_add(value * value, 3.0) * 0.5 };
    }
    value
}

pub fn determinant3(m: &Mat3) -> f32 {
    let (a, b, c) = (column3(m, 0), column3(m, 1), column3(m, 2));
    let [x, y, z] = [(0, 1, 2), (1, 2, 0), (2, 0, 1)].map(|(i, j, k)| a[i] * b[j].mul_add(c[k], c[j] * -b[k]));
    x + y + z
}

pub fn inverse3(m: &Mat3) -> Mat3 {
    let (a, b, c) = (column3(m, 0), column3(m, 1), column3(m, 2));
    let first = c[2].mul_add(b[1], -(c[1] * b[2]));
    let second = c[2].mul_add(a[1], -(c[1] * a[2]));
    let third = b[2].mul_add(a[1], -(b[1] * a[2]));
    let determinant = c[0].mul_add(third, first.mul_add(a[0], -(b[0] * second)));
    let scale = 1.0 / determinant;
    [
        first,
        (-a[1]).mul_add(c[2], c[1] * a[2]),
        third,
        (-b[0]).mul_add(c[2], c[0] * b[2]),
        a[0].mul_add(c[2], -(c[0] * a[2])),
        (-a[0]).mul_add(b[2], b[0] * a[2]),
        b[0].mul_add(c[1], -(c[0] * b[1])),
        (-a[0]).mul_add(c[1], c[0] * a[1]),
        a[0].mul_add(b[1], -(b[0] * a[1])),
    ]
    .map(|value| value * scale)
}

fn halves([a, b, c, d]: Vec4) -> Vec4 {
    [c, d, a, b]
}

fn neighbours(left: Vec4, right: Vec4) -> Vec4 {
    let [a, b, c, d]: Vec4 = std::array::from_fn(|lane| left[lane] * right[lane]);
    [b, a, d, c]
}

fn plus(sum: Vec4, left: Vec4, right: Vec4) -> Vec4 {
    std::array::from_fn(|lane| left[lane].mul_add(right[lane], sum[lane]))
}

fn minus(sum: Vec4, left: Vec4, right: Vec4) -> Vec4 {
    std::array::from_fn(|lane| (-left[lane]).mul_add(right[lane], sum[lane]))
}

fn between(row: Vec4, pairs: Vec4) -> Vec4 {
    plus(std::array::from_fn(|lane| -(row[lane] * pairs[lane])), halves(pairs), row)
}

pub fn inverse4(m: &Mat4) -> Mat4 {
    let rows = transpose4(m);
    let first = column4(&rows, 0);
    let second = halves(column4(&rows, 1));
    let third = column4(&rows, 2);
    let turned = halves(third);
    let fourth = halves(column4(&rows, 3));

    let pairs = neighbours(third, fourth);
    let mut x = between(second, pairs);
    let mut y = halves(between(first, pairs));

    let pairs = neighbours(third, second);
    x = minus(plus(x, pairs, fourth), halves(pairs), fourth);
    let mut w = halves(between(first, pairs));

    let pairs = neighbours(halves(second), fourth);
    x = minus(plus(x, pairs, turned), halves(pairs), turned);
    let mut z = halves(between(first, pairs));

    let pairs = neighbours(first, second);
    z = plus(plus(z, pairs, fourth).map(|part| -part), halves(pairs), fourth);
    w = minus(plus(w.map(|part| -part), pairs, turned), halves(pairs), turned);

    let pairs = neighbours(first, fourth);
    y = plus(minus(y, pairs, turned), halves(pairs), turned);
    z = minus(plus(z, pairs, second), halves(pairs), second);

    let pairs = neighbours(first, turned);
    y = minus(plus(y, pairs, fourth), halves(pairs), fourth);
    w = plus(minus(w, pairs, second), halves(pairs), second);

    let [a, b, c, d]: Vec4 = std::array::from_fn(|lane| first[lane] * x[lane]);
    let scale = reciprocal((a + c) + (b + d));
    let columns = [x, y, z, w];
    std::array::from_fn(|index| columns[index / 4][index % 4] * scale)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn numbers(text: &str) -> Vec<f32> {
        text.split(' ')
            .map(
                |word| {
                    if word == "nan" { f32::NAN } else { f32::from_bits(u32::from_str_radix(word, 16).expect("hex")) }
                },
            )
            .collect()
    }

    #[test]
    fn answers_recorded_from_apple() {
        let mut checked = 0;
        for line in include_str!("../tests/apple.txt").lines() {
            let fields: Vec<&str> = line.split('\t').collect();
            let input = numbers(fields[1]);
            let answer = match fields[0] {
                "reciprocal" => vec![reciprocal(input[0])],
                "reciprocal_root" => vec![reciprocal_root(input[0])],
                "determinant3" => vec![determinant3(&input.try_into().expect("matrix"))],
                "inverse3" => inverse3(&input.try_into().expect("matrix")).to_vec(),
                "inverse4" => inverse4(&input.try_into().expect("matrix")).to_vec(),
                other => panic!("{other}"),
            };
            let bits = |values: &[f32]| -> Vec<Option<u32>> {
                values.iter().map(|value| (!value.is_nan()).then_some(value.to_bits())).collect()
            };
            assert_eq!(bits(&answer), bits(&numbers(fields[2])), "{line}");
            checked += 1;
        }
        assert_eq!(checked, 240);
    }
}

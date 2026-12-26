pub fn least(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

pub fn most(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

pub fn length([x, y]: [f64; 2]) -> f64 {
    (x * x + y * y).sqrt()
}

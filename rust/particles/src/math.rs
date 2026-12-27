use std::hint::black_box;

#[inline]
pub fn sin(x: f32) -> f32 {
    x.sin()
}

#[inline]
pub fn cos(x: f32) -> f32 {
    x.cos()
}

#[inline]
pub fn sin_cos(x: f32) -> (f32, f32) {
    x.sin_cos()
}

#[inline]
pub fn sin_cos_at_run_time(x: f64) -> (f64, f64) {
    black_box(x).sin_cos()
}

#[inline]
pub fn exp(x: f32) -> f32 {
    x.exp()
}

#[inline]
pub fn atan(x: f32) -> f32 {
    x.atan()
}

#[inline]
pub fn pow(x: f32, y: f32) -> f32 {
    x.powf(y)
}

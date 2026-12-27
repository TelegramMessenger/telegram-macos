// `f64::asinh` of Rust has its own formula, which differs from the system's in the last bits.
// Swift calls the C library, so this is the method of glibc (s_asinh.c, from Sun's fdlibm).
pub(crate) fn asinh(x: f64) -> f64 {
    let high = (x.to_bits() >> 32) as u32 & 0x7fff_ffff;
    // Infinity and NaN go back as they are; below 2^-28 the answer is the argument.
    if high >= 0x7ff0_0000 {
        return x + x;
    }
    if high < 0x3e30_0000 {
        return x;
    }
    let size = x.abs();
    let value = if high > 0x41b0_0000 {
        size.ln() + std::f64::consts::LN_2
    } else if high > 0x4000_0000 {
        (2.0 * size + 1.0 / ((x * x + 1.0).sqrt() + size)).ln()
    } else {
        let square = x * x;
        (size + square / (1.0 + (1.0 + square).sqrt())).ln_1p()
    };
    value.copysign(x)
}

use std::f64::consts::{LN_2, LOG2_E};

const STEPS: f64 = 32.0;
const EVEN: f64 = 6_755_399_441_055_744.0;
const LEAST: f32 = -103.972_08;

const POWERS: [u64; 32] = [
    0x3ff0_0000_0000_0000,
    0x3fef_d9b0_d315_8574,
    0x3fef_b558_6cf9_890f,
    0x3fef_9301_d012_5b51,
    0x3fef_72b8_3c7d_517b,
    0x3fef_5487_3168_b9aa,
    0x3fef_387a_6e75_6238,
    0x3fef_1e9d_f51f_dee1,
    0x3fef_06fe_0a31_b715,
    0x3fee_f1a7_373a_a9cb,
    0x3fee_dea6_4c12_3422,
    0x3fee_ce08_6061_892d,
    0x3fee_bfda_d536_2a27,
    0x3fee_b42b_569d_4f82,
    0x3fee_ab07_dd48_5429,
    0x3fee_a47e_b03a_5585,
    0x3fee_a09e_667f_3bcd,
    0x3fee_9f75_e8ec_5f74,
    0x3fee_a114_73eb_0187,
    0x3fee_a589_994c_ce13,
    0x3fee_ace5_422a_a0db,
    0x3fee_b737_b0cd_c5e5,
    0x3fee_c491_82a3_f090,
    0x3fee_d503_b23e_255d,
    0x3fee_e89f_995a_d3ad,
    0x3fee_ff76_f2fb_5e47,
    0x3fef_199b_dd85_529c,
    0x3fef_3720_dcef_9069,
    0x3fef_5818_dcfb_a487,
    0x3fef_7c97_337b_9b5f,
    0x3fef_a4af_a2a4_90da,
    0x3fef_d076_5b6e_4540,
];

const PIECES: [[f64; 2]; 16] = [
    [1.398907162146528, -0.33569133332882284],
    [1.3403141896637998, -0.2929040563774074],
    [1.286432210124115, -0.2518726580937369],
    [1.2367150214269895, -0.21245868807117255],
    [1.1906977166711752, -0.17453945183745634],
    [1.1479821020556429, -0.1380057072319758],
    [1.1082251448272158, -0.10275976698545139],
    [1.0711297413057381, -0.06871392447020525],
    [1.036437278977283, -0.0357891387398228],
    [1.0, 0.0],
    [0.9492859795739057, 0.05204517742929496],
    [0.8951049428609004, 0.11081431298787942],
    [0.8476821620351103, 0.1652495223695143],
    [0.8050314851692001, 0.21687389031699977],
    [0.7664671008843108, 0.2659635028121397],
    [0.731428603316328, 0.3127556664073557],
];

#[inline(always)]
pub fn exp(value: f32) -> f32 {
    if value < LEAST {
        return 0.0;
    }
    let steps = f64::from(value) * (LOG2_E * STEPS);
    let shifted = steps + EVEN;
    let (whole, part) = (shifted.to_bits(), steps - (shifted - EVEN));
    let power = f64::from_bits(POWERS[(whole % 32) as usize].wrapping_add(whole << 47));
    let high = 1.6938359250920212e-06 * part + 0.00023459809789509004;
    ((high * (part * part) + (0.021660849396613134 * part + 1.0)) * power) as f32
}

#[inline(always)]
pub fn ln(value: f32) -> f32 {
    let place = value.to_bits().wrapping_sub(0x3f33_0000);
    let [inverse, start] = PIECES[(place >> 19 & 15) as usize];
    let part = f64::from(f32::from_bits(value.to_bits().wrapping_sub(place & 0xff80_0000))) * inverse - 1.0;
    let start = start + f64::from(place as i32 >> 23) * LN_2;
    let square = part * part;
    let high = -0.25089342214237154 * square + (0.333456765744066 * part - 0.4999997485802103);
    (high * square + (start + part)) as f32
}

#[inline(always)]
pub fn cube_root(value: f32) -> f32 {
    const ROOT: f64 = 1.259_921_049_894_873_2;
    const SQUARE: f64 = 1.587_401_051_968_199_4;
    const FACTORS: [f64; 5] = [1.0 / SQUARE, 1.0 / ROOT, 1.0, ROOT, SQUARE];
    let bits = value.to_bits();
    let power = (bits >> 23) as i32 - 126;
    let part = f64::from(f32::from_bits(bits & 0x7f_ffff | 126 << 23));
    let guess = (0.492_659_620_528_969_55 + (0.697_570_460_207_922_8 - 0.191_502_161_678_719_07 * part) * part) as f32;
    let cube = f64::from(guess * guess * guess);
    let root = f64::from(guess) * (cube + 2.0 * part) / (2.0 * cube + part) * FACTORS[(2 + power % 3) as usize];
    root as f32 * f32::from_bits(((127 + power / 3) as u32) << 23)
}

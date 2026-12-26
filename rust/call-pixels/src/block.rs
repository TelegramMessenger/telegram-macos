pub const SIDE: usize = 16;

pub type Block = [u8; SIDE];

#[inline(always)]
pub fn woven<Value: Copy>(a: &[Value; SIDE], b: &[Value; SIDE]) -> [[Value; SIDE]; 2] {
    let [a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, aa, ab, ac, ad, ae, af] = *a;
    let [b0, b1, b2, b3, b4, b5, b6, b7, b8, b9, ba, bb, bc, bd, be, bf] = *b;
    [
        [a0, b0, a1, b1, a2, b2, a3, b3, a4, b4, a5, b5, a6, b6, a7, b7],
        [a8, b8, a9, b9, aa, ba, ab, bb, ac, bc, ad, bd, ae, be, af, bf],
    ]
}

#[inline(always)]
pub fn transposed<Value: Copy + Default>(rows: &[[Value; SIDE]; SIDE]) -> [[Value; SIDE]; SIDE] {
    let mut now = *rows;
    for _ in 0..SIDE.ilog2() {
        let mut next = [[Value::default(); SIDE]; SIDE];
        for pair in 0..SIDE / 2 {
            [next[pair * 2], next[pair * 2 + 1]] = woven(&now[pair], &now[pair + SIDE / 2]);
        }
        now = next;
    }
    now
}

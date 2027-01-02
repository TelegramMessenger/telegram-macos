pub struct Correction;

const POWERS: [u8; 510] = {
    let mut table = [0u8; 510];
    let mut value: u16 = 1;
    let mut i = 0;
    while i < 510 {
        table[i] = value as u8;
        value = (value << 1) ^ ((value >> 7) * 0x11D);
        i += 1;
    }
    table
};

const LOGARITHMS: [u8; 256] = {
    let mut table = [0u8; 256];
    let mut i = 0;
    while i < 255 {
        table[POWERS[i] as usize] = i as u8;
        i += 1;
    }
    table
};

static GF_MUL: [[u8; 256]; 256] = {
    let mut table = [[0u8; 256]; 256];
    let mut a = 1usize;
    while a < 256 {
        let la = LOGARITHMS[a] as usize;
        let mut b = 1usize;
        while b < 256 {
            table[a][b] = POWERS[la + LOGARITHMS[b] as usize];
            b += 1;
        }
        a += 1;
    }
    table
};

impl Correction {
    #[inline(always)]
    fn product(a: u8, b: u8) -> u8 {
        GF_MUL[a as usize][b as usize]
    }

    #[inline(always)]
    fn poly_value(poly: &[u8], exponent: usize) -> u8 {
        let row = &GF_MUL[POWERS[exponent] as usize];
        let mut acc = 0u8;
        for &coeff in poly.iter().rev() {
            acc = row[acc as usize] ^ coeff;
        }
        acc
    }

    fn compute_syndromes(block: &[u8], count: usize, out: &mut [u8]) -> bool {
        let mut nonzero = 0u8;
        let mut e = 0usize;
        let (chunks, rem) = block.as_chunks::<2>();
        while e + 4 <= count {
            let m0 = &GF_MUL[POWERS[e] as usize];
            let m1 = &GF_MUL[POWERS[e + 1] as usize];
            let m2 = &GF_MUL[POWERS[e + 2] as usize];
            let m3 = &GF_MUL[POWERS[e + 3] as usize];
            let q0 = &GF_MUL[POWERS[e * 2] as usize];
            let q1 = &GF_MUL[POWERS[(e + 1) * 2] as usize];
            let q2 = &GF_MUL[POWERS[(e + 2) * 2] as usize];
            let q3 = &GF_MUL[POWERS[(e + 3) * 2] as usize];
            let (mut a0, mut a1, mut a2, mut a3) = (0u8, 0u8, 0u8, 0u8);
            for &[b0, b1] in chunks {
                a0 = q0[a0 as usize] ^ m0[b0 as usize] ^ b1;
                a1 = q1[a1 as usize] ^ m1[b0 as usize] ^ b1;
                a2 = q2[a2 as usize] ^ m2[b0 as usize] ^ b1;
                a3 = q3[a3 as usize] ^ m3[b0 as usize] ^ b1;
            }
            for &b in rem {
                a0 = m0[a0 as usize] ^ b;
                a1 = m1[a1 as usize] ^ b;
                a2 = m2[a2 as usize] ^ b;
                a3 = m3[a3 as usize] ^ b;
            }
            out[e] = a0;
            out[e + 1] = a1;
            out[e + 2] = a2;
            out[e + 3] = a3;
            nonzero |= a0 | a1 | a2 | a3;
            e += 4;
        }
        while e < count {
            let m = &GF_MUL[POWERS[e] as usize];
            let q = &GF_MUL[POWERS[e * 2] as usize];
            let mut a = 0u8;
            for &[b0, b1] in chunks {
                a = q[a as usize] ^ m[b0 as usize] ^ b1;
            }
            for &b in rem {
                a = m[a as usize] ^ b;
            }
            out[e] = a;
            nonzero |= a;
            e += 1;
        }
        nonzero != 0
    }

    fn locator(syndromes: &[u8], out: &mut [u8; 257]) -> usize {
        let mut locator = [0u8; 257];
        let mut previous = [0u8; 257];
        locator[0] = 1;
        previous[0] = 1;
        let mut locator_len = 1usize;
        let mut previous_len = 1usize;
        let mut length = 0usize;
        let mut last = 1u8;
        for step in 0..syndromes.len() {
            previous.copy_within(0..previous_len, 1);
            previous[0] = 0;
            previous_len += 1;
            let limit = locator_len.min(step + 1);
            let mut difference = 0u8;
            for i in 0..limit {
                difference ^= Self::product(locator[i], syndromes[step - i]);
            }
            if difference == 0 {
                continue;
            }
            let factor = POWERS[LOGARITHMS[difference as usize] as usize + 255 - LOGARITHMS[last as usize] as usize];
            let factor_row = &GF_MUL[factor as usize];
            if length * 2 <= step {
                let mut old = [0u8; 257];
                let old_len = locator_len;
                old[..old_len].copy_from_slice(&locator[..old_len]);
                if previous_len > locator_len {
                    locator[locator_len..previous_len].fill(0);
                    locator_len = previous_len;
                }
                for i in 0..previous_len {
                    locator[i] ^= factor_row[previous[i] as usize];
                }
                length = step + 1 - length;
                previous[..old_len].copy_from_slice(&old[..old_len]);
                previous_len = old_len;
                last = difference;
            } else {
                if previous_len > locator_len {
                    locator[locator_len..previous_len].fill(0);
                    locator_len = previous_len;
                }
                for i in 0..previous_len {
                    locator[i] ^= factor_row[previous[i] as usize];
                }
            }
        }
        let mut last_nonzero = 0usize;
        for i in 0..locator_len {
            if locator[i] != 0 {
                last_nonzero = i;
            }
        }
        let trimmed = last_nonzero + 1;
        out[..trimmed].copy_from_slice(&locator[..trimmed]);
        trimmed
    }

    pub fn corrected(block: &[u8], check_length: usize, maximum_errors: usize) -> Option<Vec<u8>> {
        if check_length == 0 {
            return Some(block.to_vec());
        }
        if block.len() > 255 || check_length > block.len() {
            return None;
        }
        let mut syndromes = [0u8; 256];
        if !Self::compute_syndromes(block, check_length, &mut syndromes) {
            return Some(block.to_vec());
        }
        let mut locator_buf = [0u8; 257];
        let locator_len = Self::locator(&syndromes[..check_length], &mut locator_buf);
        let locator_deg = locator_len - 1;
        if locator_deg > maximum_errors || locator_deg > check_length {
            return None;
        }
        let locator = &locator_buf[..locator_len];
        let mut evaluator = [0u8; 256];
        for place in 0..locator_deg {
            let mut acc = 0u8;
            for i in 0..=place {
                acc ^= Self::product(syndromes[place - i], locator[i]);
            }
            evaluator[place] = acc;
        }
        let mut slope = [0u8; 257];
        for i in 0..locator_len {
            slope[i] = if i & 1 == 1 { locator[i] } else { 0 };
        }
        let mut terms = [(0usize, 0usize); 256];
        let mut term_count = 0usize;
        let len = block.len();
        let start_inverse = (255 - (len - 1)) % 255;
        for (i, &coeff) in locator.iter().enumerate().skip(1) {
            if coeff != 0 {
                let step = i % 255;
                let pos = (LOGARITHMS[coeff as usize] as usize + (start_inverse * step) % 255) % 255;
                terms[term_count] = (pos, step);
                term_count += 1;
            }
        }
        let mut result = block.to_vec();
        let mut errors = 0usize;
        let mut inverse = start_inverse;
        for slot in &mut result {
            let mut acc = locator[0];
            for (pos, step) in &mut terms[..term_count] {
                acc ^= POWERS[*pos];
                let next = *pos + *step;
                *pos = if next >= 255 { next - 255 } else { next };
            }
            if acc == 0 {
                let numerator = Self::poly_value(&evaluator[..locator_deg], inverse);
                let denominator = Self::poly_value(&slope[..locator_len], inverse);
                if numerator == 0 || denominator == 0 {
                    return None;
                }
                *slot ^=
                    POWERS[LOGARITHMS[numerator as usize] as usize + 255 - LOGARITHMS[denominator as usize] as usize];
                errors += 1;
            }
            inverse += 1;
            if inverse == 255 {
                inverse = 0;
            }
        }
        if errors != locator_deg {
            return None;
        }
        if Self::compute_syndromes(&result, check_length, &mut syndromes) {
            return None;
        }
        Some(result)
    }

    pub fn divisor(degree: usize) -> Option<Vec<u8>> {
        if degree == 0 || degree > 255 {
            return None;
        }
        let mut result = vec![0u8; degree];
        result[degree - 1] = 1;
        let mut root = 1u8;
        for _ in 0..degree {
            for index in 0..degree {
                let next = if index + 1 < degree { result[index + 1] } else { 0 };
                result[index] = Self::product(result[index], root) ^ next;
            }
            root = Self::product(root, 2);
        }
        Some(result)
    }

    pub fn remainder(data: &[u8], divisor: &[u8]) -> Vec<u8> {
        let degree = divisor.len();
        let mut exponents = Vec::with_capacity(degree);
        for &d in divisor {
            exponents.push(LOGARITHMS[d as usize] as usize);
        }
        let mut result = Vec::with_capacity(data.len() + degree);
        result.extend_from_slice(data);
        result.resize(data.len() + degree, 0);
        for start in 0..data.len() {
            let lead = result[start];
            if lead == 0 {
                continue;
            }
            let exponent = LOGARITHMS[lead as usize] as usize;
            for index in 0..degree {
                result[start + 1 + index] ^= POWERS[exponent + exponents[index]];
            }
        }
        result.split_off(data.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_product(a: u8, b: u8) -> u8 {
        if a == 0 || b == 0 { 0 } else { POWERS[LOGARITHMS[a as usize] as usize + LOGARITHMS[b as usize] as usize] }
    }

    fn reference_poly_value(poly: &[u8], exponent: usize) -> u8 {
        let mut acc = 0u8;
        for &coeff in poly.iter().rev() {
            let shifted = if acc == 0 { 0 } else { POWERS[LOGARITHMS[acc as usize] as usize + exponent] };
            acc = shifted ^ coeff;
        }
        acc
    }

    fn reference_syndromes(block: &[u8], count: usize, out: &mut [u8]) -> bool {
        let mut nonzero = false;
        for (exponent, slot) in out[..count].iter_mut().enumerate() {
            let mut acc = 0u8;
            for &byte in block {
                let shifted = if acc == 0 { 0 } else { POWERS[LOGARITHMS[acc as usize] as usize + exponent] };
                acc = shifted ^ byte;
            }
            *slot = acc;
            if acc != 0 {
                nonzero = true;
            }
        }
        nonzero
    }

    fn reference_locator(syndromes: &[u8], out: &mut [u8; 257]) -> usize {
        let mut locator = [0u8; 257];
        let mut previous = [0u8; 257];
        locator[0] = 1;
        previous[0] = 1;
        let mut locator_len = 1usize;
        let mut previous_len = 1usize;
        let mut length = 0usize;
        let mut last = 1u8;
        for step in 0..syndromes.len() {
            previous.copy_within(0..previous_len, 1);
            previous[0] = 0;
            previous_len += 1;
            let limit = locator_len.min(step + 1);
            let mut difference = 0u8;
            for i in 0..limit {
                difference ^= reference_product(locator[i], syndromes[step - i]);
            }
            if difference == 0 {
                continue;
            }
            let factor = POWERS[LOGARITHMS[difference as usize] as usize + 255 - LOGARITHMS[last as usize] as usize];
            let mut old = [0u8; 257];
            let old_len = locator_len;
            old[..old_len].copy_from_slice(&locator[..old_len]);
            if previous_len > locator_len {
                locator[locator_len..previous_len].fill(0);
                locator_len = previous_len;
            }
            for i in 0..previous_len {
                locator[i] ^= reference_product(factor, previous[i]);
            }
            if length * 2 <= step {
                length = step + 1 - length;
                previous[..old_len].copy_from_slice(&old[..old_len]);
                previous_len = old_len;
                last = difference;
            }
        }
        let mut last_nonzero = 0usize;
        for i in 0..locator_len {
            if locator[i] != 0 {
                last_nonzero = i;
            }
        }
        let trimmed = last_nonzero + 1;
        out[..trimmed].copy_from_slice(&locator[..trimmed]);
        trimmed
    }

    fn reference_corrected(block: &[u8], check_length: usize, maximum_errors: usize) -> Option<Vec<u8>> {
        if check_length == 0 {
            return Some(block.to_vec());
        }
        if block.len() > 255 || check_length > block.len() {
            return None;
        }
        let mut syndromes = [0u8; 256];
        if !reference_syndromes(block, check_length, &mut syndromes) {
            return Some(block.to_vec());
        }
        let mut locator_buf = [0u8; 257];
        let locator_len = reference_locator(&syndromes[..check_length], &mut locator_buf);
        let locator_deg = locator_len - 1;
        if locator_deg > maximum_errors || locator_deg > check_length {
            return None;
        }
        let locator = &locator_buf[..locator_len];
        let mut evaluator = [0u8; 256];
        for place in 0..locator_deg {
            let mut acc = 0u8;
            for i in 0..=place {
                acc ^= reference_product(syndromes[place - i], locator[i]);
            }
            evaluator[place] = acc;
        }
        let mut slope = [0u8; 257];
        for i in 0..locator_len {
            slope[i] = if i & 1 == 1 { locator[i] } else { 0 };
        }
        let mut result = block.to_vec();
        let mut errors = 0usize;
        let len = block.len();
        for index in 0..len {
            let exponent = len - 1 - index;
            let inverse = (255 - exponent) % 255;
            if reference_poly_value(locator, inverse) != 0 {
                continue;
            }
            let numerator = reference_poly_value(&evaluator[..locator_deg], inverse);
            let denominator = reference_poly_value(&slope[..locator_len], inverse);
            if numerator == 0 || denominator == 0 {
                return None;
            }
            result[index] ^=
                POWERS[LOGARITHMS[numerator as usize] as usize + 255 - LOGARITHMS[denominator as usize] as usize];
            errors += 1;
        }
        if errors != locator_deg {
            return None;
        }
        if reference_syndromes(&result, check_length, &mut syndromes) {
            return None;
        }
        Some(result)
    }

    #[test]
    fn gf_mul_matches_log_table_for_all_pairs() {
        for a in 0..=255u8 {
            for b in 0..=255u8 {
                assert_eq!(Correction::product(a, b), reference_product(a, b), "a={a} b={b}");
            }
        }
    }

    #[test]
    fn syndromes_and_correction_match_reference_on_boundaries() {
        let mut seed = 0x51a7_39f1_c2e4_8b63u64;
        let mut next = || {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (seed >> 56) as u8
        };
        let mut data = [0u8; 255];
        for slot in &mut data {
            *slot = next();
        }
        for len in [0, 1, 2, 3, 4, 5, 7, 8, 15, 26, 31, 64, 127, 128, 175, 254, 255] {
            for count in [0, 1, 2, 3, 4, 5, 7, 8, 15, 30, 127, 128, 254, 255] {
                if count > len {
                    continue;
                }
                let mut fast = [0u8; 256];
                let mut expected = [0u8; 256];
                let f = Correction::compute_syndromes(&data[..len], count, &mut fast);
                let e = reference_syndromes(&data[..len], count, &mut expected);
                assert_eq!(f, e, "len={len} count={count}");
                assert_eq!(&fast[..count], &expected[..count], "len={len} count={count}");
            }
        }
        for (data_len, check_len) in [(1, 1), (2, 2), (19, 7), (28, 28), (45, 30), (145, 30), (225, 30), (55, 200)] {
            let div = Correction::divisor(check_len).unwrap();
            let mut base = data[..data_len].to_vec();
            base.extend_from_slice(&Correction::remainder(&base, &div));
            let max_err = check_len / 2;
            for errors in [0, 1, max_err.min(4), max_err, max_err.saturating_add(1)] {
                let mut damaged = base.clone();
                for i in 0..errors {
                    let pos = (i * 13 + 1) % damaged.len();
                    damaged[pos] ^= next() | 1;
                }
                assert_eq!(
                    Correction::corrected(&damaged, check_len, max_err),
                    reference_corrected(&damaged, check_len, max_err),
                    "data_len={data_len} check_len={check_len} errors={errors}"
                );
            }
        }
        assert!(Correction::corrected(&data, 255, 127).is_none());
        assert_eq!(Correction::corrected(&data[..1], 1, 0), reference_corrected(&data[..1], 1, 0));
    }
}

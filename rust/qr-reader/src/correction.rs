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

impl Correction {
    #[inline(always)]
    fn product(a: u8, b: u8) -> u8 {
        if a == 0 || b == 0 { 0 } else { POWERS[LOGARITHMS[a as usize] as usize + LOGARITHMS[b as usize] as usize] }
    }

    #[inline(always)]
    fn poly_value(poly: &[u8], exponent: usize) -> u8 {
        let mut acc = 0u8;
        for &coeff in poly.iter().rev() {
            let shifted = if acc == 0 { 0 } else { POWERS[LOGARITHMS[acc as usize] as usize + exponent] };
            acc = shifted ^ coeff;
        }
        acc
    }

    fn compute_syndromes(block: &[u8], count: usize, out: &mut [u8]) -> bool {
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
            let mut old = [0u8; 257];
            let old_len = locator_len;
            old[..old_len].copy_from_slice(&locator[..old_len]);
            if previous_len > locator_len {
                locator[locator_len..previous_len].fill(0);
                locator_len = previous_len;
            }
            for i in 0..previous_len {
                locator[i] ^= Self::product(factor, previous[i]);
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
        let mut result = block.to_vec();
        let mut errors = 0usize;
        let len = block.len();
        for index in 0..len {
            let exponent = len - 1 - index;
            let inverse = (255 - exponent) % 255;
            if Self::poly_value(locator, inverse) != 0 {
                continue;
            }
            let numerator = Self::poly_value(&evaluator[..locator_deg], inverse);
            let denominator = Self::poly_value(&slope[..locator_len], inverse);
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

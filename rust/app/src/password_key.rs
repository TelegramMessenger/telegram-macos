use telegram_password_key::{Parameters, wipe};

fn argon2id(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((parameters, password, salt, secret, associated_data)) = decode(input) else {
        wipe(output);
        return false;
    };
    if parameters.argon2id(password, salt, secret, associated_data, output).is_ok() {
        true
    } else {
        wipe(output);
        false
    }
}

fn decode(input: &[u8]) -> Option<(Parameters, &[u8], &[u8], &[u8], &[u8])> {
    let (header, mut rest) = input.split_at_checked(28)?;
    let mut numbers = header.as_chunks::<4>().0.iter().map(|&bytes| u32::from_le_bytes(bytes));
    let parameters = Parameters {
        memory_kib: numbers.next()?,
        iterations: numbers.next()?,
        lanes: numbers.next()?,
    };
    let mut take = || -> Option<&[u8]> {
        let length = usize::try_from(numbers.next()?).ok()?;
        let (part, tail) = rest.split_at_checked(length)?;
        rest = tail;
        Some(part)
    };
    let parts = (take()?, take()?, take()?, take()?);
    rest.is_empty().then_some((parameters, parts.0, parts.1, parts.2, parts.3))
}

loom_bridge::border! {
    fill telegram_password_key_argon2id = argon2id;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(
        memory_kib: u32,
        iterations: u32,
        lanes: u32,
        password: &[u8],
        salt: &[u8],
        secret: &[u8],
        associated_data: &[u8],
    ) -> Vec<u8> {
        let mut input = Vec::with_capacity(
            28 + password.len() + salt.len() + secret.len() + associated_data.len(),
        );
        for value in [
            memory_kib,
            iterations,
            lanes,
            password.len() as u32,
            salt.len() as u32,
            secret.len() as u32,
            associated_data.len() as u32,
        ] {
            input.extend_from_slice(&value.to_le_bytes());
        }
        input.extend_from_slice(password);
        input.extend_from_slice(salt);
        input.extend_from_slice(secret);
        input.extend_from_slice(associated_data);
        input
    }

    fn hex(bytes: &[u8]) -> String {
        use std::fmt::Write;
        let mut out = String::with_capacity(bytes.len() * 2);
        for byte in bytes {
            write!(out, "{byte:02x}").unwrap();
        }
        out
    }

    #[test]
    fn rfc_9106_argon2id_through_border() {
        let input = pack(32, 3, 4, &[1; 32], &[2; 16], &[3; 8], &[4; 12]);
        let mut output = [0u8; 32];
        assert!(argon2id(0, &input, &mut output));
        assert_eq!(
            hex(&output),
            "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659"
        );
    }

    #[test]
    fn refuses_bad_wire_and_parameters_and_wipes_output() {
        let valid = pack(16, 1, 2, b"pw", &[1; 8], &[], &[]);
        let mut trailing = valid.clone();
        trailing.push(0);
        let mut truncated = valid.clone();
        truncated.pop();
        let mut overflow = vec![0u8; 28];
        overflow[0..4].copy_from_slice(&16u32.to_le_bytes());
        overflow[4..8].copy_from_slice(&1u32.to_le_bytes());
        overflow[8..12].copy_from_slice(&1u32.to_le_bytes());
        overflow[12..16].copy_from_slice(&u32::MAX.to_le_bytes());

        for bad in [
            vec![0u8; 27],
            trailing,
            truncated,
            overflow,
            pack(15, 1, 2, &[], &[1; 8], &[], &[]),
            pack(16, 0, 2, &[], &[1; 8], &[], &[]),
            pack(16, 1, 0, &[], &[1; 8], &[], &[]),
            pack(16, 1, u32::MAX, &[], &[1; 8], &[], &[]),
            pack(16, 1, 2, &[], &[1; 7], &[], &[]),
            pack(u32::MAX, 1, 1, &[], &[1; 8], &[], &[]),
        ] {
            let mut output = [0xAAu8; 32];
            assert!(!argon2id(0, &bad, &mut output));
            assert_eq!(output, [0u8; 32]);
        }

        let mut short_output = [0xAAu8; 3];
        assert!(!argon2id(0, &valid, &mut short_output));
        assert_eq!(short_output, [0u8; 3]);
    }
}

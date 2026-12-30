use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_digests::{
    AES_BLOCK, Aes256, KeyAgreement, Sha512, SharedSecret, Verifier, authenticate, public_key,
    shared_secret, sign,
};

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let (signature, key) = input.split_first_chunk()?;
            Verifier::new(signature, key.try_into().ok()?).map(Mutex::new)
        },
    )
}

fn update(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let Some(verifier) = find::<Mutex<Verifier>>(id) else {
        return false;
    };
    verifier
        .lock()
        .map(|mut verifier| verifier.update(input))
        .is_ok()
}

fn check(id: u64, _: &[u8], _: &mut [u8]) -> bool {
    let Some(verifier) = find::<Mutex<Verifier>>(id) else {
        return false;
    };
    verifier.lock().is_ok_and(|verifier| verifier.is_valid())
}

fn code(key: u64, input: &[u8], output: &mut [u8]) -> bool {
    let parts = usize::try_from(key)
        .ok()
        .and_then(|key| input.split_at_checked(key));
    parts.is_some_and(|(key, message)| copy(&authenticate(key, message), output))
}

fn compute(step: u64, input: &[u8], output: &mut [u8]) -> bool {
    if step == 8 {
        return copy(&Sha512::hash(&[input]), output);
    }
    let Some((key, rest)) = input.split_first_chunk::<32>() else {
        return false;
    };
    match step {
        0 => rest.is_empty() && copy(&public_key(key), output),
        1 => rest
            .split_first_chunk()
            .is_some_and(|(own, message)| copy(&sign(key, own, message), output)),
        2 => rest
            .try_into()
            .ok()
            .and_then(|other| shared_secret(key, other))
            .is_some_and(|secret| copy_secret(&secret, output)),
        3 => KeyAgreement::new(key)
            .filter(|_| rest.is_empty())
            .and_then(|key| key.public_key())
            .is_some_and(|(x, y)| copy([x, y].as_flattened(), output)),
        4 => agreed(key, rest).is_some_and(|secret| copy_secret(&secret, output)),
        5..=7 => transform(step, key, rest, output),
        _ => false,
    }
}

fn copy_secret(secret: &SharedSecret, output: &mut [u8]) -> bool {
    let Ok(exact) = output.try_into() else {
        return false;
    };
    secret.copy_to(exact);
    true
}

fn agreed(key: &[u8; 32], point: &[u8]) -> Option<SharedSecret> {
    let (x, y) = point.split_first_chunk()?;
    KeyAgreement::new(key)?.shared_secret(x, y.try_into().ok()?)
}

fn transform(step: u64, key: &[u8; 32], rest: &[u8], output: &mut [u8]) -> bool {
    let Some((start, data)) = rest.split_first_chunk::<AES_BLOCK>() else {
        return false;
    };
    let is_whole = step == 5 || data.len().is_multiple_of(AES_BLOCK);
    if !is_whole || !copy(data, output) {
        return false;
    }
    let cipher = Aes256::new(key);
    match step {
        5 => cipher.apply_counter(start, output),
        6 => cipher.encrypt_chain(start, output.as_chunks_mut().0),
        _ => cipher.decrypt_chain(start, output.as_chunks_mut().0),
    }
    true
}

fn copy(answer: &[u8], output: &mut [u8]) -> bool {
    let is_whole = answer.len() == output.len();
    if is_whole {
        output.copy_from_slice(answer);
    }
    is_whole
}

loom_bridge::border! {
    answer telegram_signature_open = open;
}

loom_bridge::border! {
    fill telegram_signature_update = update;
    fill telegram_signature_check = check;
    fill telegram_hmac_sha512 = code;
    fill telegram_digests_compute = compute;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_signature_is_checked_in_pieces() {
        let (seed, mut public, mut signature) = ([7; 32], [0; 32], [0; 64]);
        assert!(compute(0, &seed, &mut public));
        assert!(compute(
            1,
            &[&seed, &public, b"message".as_slice()].concat(),
            &mut signature
        ));
        let opened = open(0, &[signature.as_slice(), &public].concat());
        assert!(update(opened.id, b"mess", &mut []) && !check(opened.id, &[], &mut []));
        assert!(update(opened.id, b"age", &mut []) && check(opened.id, &[], &mut []));
        assert!(!update(u64::MAX, b"", &mut []) && !check(u64::MAX, &[], &mut []));
        assert_eq!(open(0, &signature).id, 0);
        assert_eq!(open(0, &[0; 97]).id, 0);
    }

    #[test]
    fn valid_inputs_require_exact_outputs() {
        fn check_length(size: usize, fill: impl Fn(&mut [u8]) -> bool) {
            assert!(fill(&mut vec![0; size]));
            for length in [size - 1, size + 1] {
                let mut output = vec![0xa5; length];
                assert!(!fill(&mut output));
                assert_eq!(output, vec![0xa5; length]);
            }
        }

        let seed = [7; 32];
        let public = public_key(&seed);
        let (x, y) = KeyAgreement::new(&seed).unwrap().public_key().unwrap();
        for (step, input, size) in [
            (0, seed.to_vec(), 32),
            (1, [seed.as_slice(), &public, b"message"].concat(), 64),
            (2, [seed, public].as_flattened().to_vec(), 32),
            (3, seed.to_vec(), 64),
            (4, [seed, x, y].as_flattened().to_vec(), 32),
            (5, vec![1; 65], 17),
            (6, vec![1; 64], 16),
            (7, vec![1; 64], 16),
            (8, b"message".to_vec(), 64),
        ] {
            check_length(size, |output| compute(step, &input, output));
        }
        check_length(64, |output| code(3, b"keymessage", output));
    }

    #[test]
    fn wrong_sizes_are_refused() {
        for step in [0, 1, 2, 3, 4, 5, 6, 7, 9] {
            for count in [0, 31, 33, 47, 63, 95, 97, 128] {
                for length in [0, 1, 31, 33, 63, 65] {
                    let fits = match step {
                        1 => count >= 64 && length == 64,
                        5 => count >= 48 && length == count - 48,
                        6 | 7 => count >= 48 && count % 16 == 0 && length == count - 48,
                        _ => false,
                    };
                    assert_eq!(
                        compute(step, &vec![1; count], &mut vec![0; length]),
                        fits,
                        "{step} {count} {length}"
                    );
                }
            }
        }
        assert!(!compute(8, b"", &mut [0; 63]) && compute(8, b"", &mut [0; 64]));
        assert!(!code(5, &[0; 4], &mut [0; 64]) && !code(u64::MAX, &[0; 4], &mut [0; 64]));
        assert!(!code(4, &[0; 4], &mut [0; 63]) && code(4, &[0; 4], &mut [0; 64]));
    }
}

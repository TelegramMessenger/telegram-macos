use telegram_password_key::{Error, Parameters, blake2b, wipe};

fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write;
    let mut result = String::new();
    for byte in bytes {
        write!(result, "{byte:02x}").unwrap();
    }
    result
}

#[test]
fn rfc_7693_blake2b_512() {
    let mut output = [0; 64];
    blake2b(&[b"a", b"", b"bc"], &mut output).unwrap();
    assert_eq!(
        hex(&output),
        concat!(
            "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1",
            "7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923"
        )
    );
}

#[test]
fn rfc_9106_argon2id() {
    let mut output = [0; 32];
    let parameters = Parameters { memory_kib: 32, iterations: 3, lanes: 4 };
    parameters.argon2id(&[1; 32], &[2; 16], &[3; 8], &[4; 12], &mut output).unwrap();
    assert_eq!(hex(&output), "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659");
    wipe(&mut output);
    assert_eq!(output, [0; 32]);
}

#[test]
fn reference_keys() {
    for (memory_kib, lanes, expected) in [
        (256, 1, "9dfeb910e80bad0311fee20f9c0e2b12c17987b4cac90c2ef54d5b3021c68bfe"),
        (256, 2, "6d093c501fd5999645e0ea3bf620d7b8be7fd2db59c20d9fff9539da2bf57037"),
        (65536, 1, "09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7"),
    ] {
        let mut output = [0; 32];
        Parameters { memory_kib, iterations: 2, lanes }
            .argon2id(b"password", b"somesalt", &[], &[], &mut output)
            .unwrap();
        assert_eq!(hex(&output), expected);
    }
}

#[test]
fn argon2id_matches_reference_for_other_shapes_of_input() {
    let bytes = |count: usize, first: usize| -> Vec<u8> { (0..count).map(|i| (first + i * 7) as u8).collect() };
    for (memory_kib, iterations, lanes, password, salt, secret, data, length, ends) in [
        (8, 1, 1, 0, 8, 0, 0, 4, "0bd45f480bd45f48"),
        (8, 2, 1, 7, 9, 1, 0, 63, "d7547344952ebfb6d970440dab3badbc"),
        (37, 3, 3, 129, 128, 0, 5, 64, "7dfaaed1145d9e0e1e1376896c71fb7c"),
        (47, 2, 1, 128, 60, 32, 129, 65, "fe6c514ab10fd3a0b29095f62ee0b6b9"),
        (600, 1, 1, 300, 16, 0, 0, 96, "dc62f3be7c7d9b49f44507ca49386e46"),
        (2100, 2, 4, 1, 256, 64, 33, 97, "75c20bf89226c647ddaa2fb205580655"),
        (1024, 4, 2, 13, 32, 0, 0, 1024, "a48b6226b581f81ba211019d78918165"),
    ] {
        let mut output = vec![0; length];
        Parameters { memory_kib, iterations, lanes }
            .argon2id(&bytes(password, 1), &bytes(salt, 2), &bytes(secret, 3), &bytes(data, 4), &mut output)
            .unwrap();
        let mut actual = output[..8.min(length)].to_vec();
        actual.extend_from_slice(&output[length.saturating_sub(8)..]);
        assert_eq!(hex(&actual), ends, "{memory_kib} {iterations} {lanes} {length}");
    }
}

#[test]
fn refuses_before_writing() {
    let mut valid = [0; 4];
    Parameters { memory_kib: 16, iterations: 1, lanes: 2 }.argon2id(&[], &[1; 8], &[], &[], &mut valid).unwrap();
    for (memory_kib, iterations, lanes, salt, length, error) in [
        (15, 1, 2, 8, 4, Error::Memory),
        (0, 1, 0, 8, 4, Error::Lanes),
        (16, 1, 0, 8, 4, Error::Lanes),
        (16, 1, u32::MAX, 8, 4, Error::Lanes),
        (1 << 27, 1, 1 << 24, 8, 4, Error::Lanes),
        (16, 0, 2, 8, 4, Error::Iterations),
        (16, 1, 2, 7, 4, Error::SaltLength),
        (16, 1, 2, 8, 3, Error::KeyLength),
    ] {
        let mut output = [9; 4];
        let parameters = Parameters { memory_kib, iterations, lanes };
        assert_eq!(parameters.argon2id(&[], &[1; 8][..salt], &[], &[], &mut output[..length]), Err(error));
        assert_eq!(output, [9; 4]);
    }
    assert_eq!(blake2b(&[], &mut []), Err(Error::DigestLength));
    assert_eq!(blake2b(&[], &mut [0; 65]), Err(Error::DigestLength));
}

#[test]
fn hidden_space_parameters() {
    assert_eq!(Parameters::STANDARD, Parameters { memory_kib: 64 * 1024, iterations: 3, lanes: 1 });
}

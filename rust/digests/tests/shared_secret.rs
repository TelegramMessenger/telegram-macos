#![forbid(unsafe_code)]

use telegram_digests::{public_key, shared_secret};

fn data(digits: &str) -> Vec<u8> {
    (0..digits.len()).step_by(2).map(|at| u8::from_str_radix(&digits[at..at + 2], 16).unwrap()).collect()
}

fn array<const COUNT: usize>(digits: &str) -> [u8; COUNT] {
    data(digits).try_into().unwrap()
}

fn secret(seed: &[u8; 32], key: &[u8; 32]) -> Option<[u8; 32]> {
    let mut output = [0; 32];
    shared_secret(seed, key)?.copy_to(&mut output);
    Some(output)
}

#[test]
fn secrets_recorded_from_the_library() {
    let seed = array("a9db8e6c03297521c487a1c016684494f5e0f1bb9dfb1d233f05a9ab2e623b9a");
    for (key, expected) in [
        (
            "6b0fc70c18a077a63382596bd03531e8ee7c0b46ee37c63abfcbe4f8daf6febc",
            "d3f9a3fb3a87ef971c6ba2dacf8753d5cb415964ce3e79ee6b74ec7409e1f20d",
        ),
        (
            "80759e58b93f3b625362aa56dc67ad8e273f03d406ac728c006ae314631b0846",
            "0c7f74d4fc15fd2754c539251a8a82b0d2c8b0b0e9cfc58bb33b2a58c9e92433",
        ),
        (
            "ea949b650314370178deb6d7e4439c9b2c4b8fe855114df43e76d109f0485804",
            "dd0cc5c24c9ddf70b7d954f9281fa11648741d151360b3a68c2357ae40e5d920",
        ),
    ] {
        let mut key = array::<32>(key);
        assert_eq!(secret(&seed, &key), Some(array(expected)));
        key[31] ^= 0x80;
        assert_eq!(secret(&seed, &key), Some(array(expected)));
    }
}

#[test]
fn keys_without_a_secret_are_refused() {
    let seed = [7; 32];
    assert!(secret(&seed, &public_key(&[9; 32])).is_some());
    for key in [
        "0100000000000000000000000000000000000000000000000000000000000000",
        "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "0000000000000000000000000000000000000000000000000000000000000000",
        "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
        "26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05",
    ] {
        let mut key = array::<32>(key);
        assert_eq!(secret(&seed, &key), None, "{key:x?}");
        key[31] |= 0x80;
        assert_eq!(secret(&seed, &key), None, "{key:x?}");
    }
}

#[test]
fn both_sides_get_one_secret() {
    for round in 0u8..20 {
        let first = std::array::from_fn(|index| round.wrapping_mul(17).wrapping_add(index as u8));
        let second = std::array::from_fn(|index| round.wrapping_mul(29).wrapping_add(index as u8 ^ 0x5a));
        let shared = secret(&first, &public_key(&second));
        assert!(shared.is_some(), "round {round}");
        assert_eq!(shared, secret(&second, &public_key(&first)), "round {round}");
        assert_ne!(shared, secret(&first, &public_key(&first)), "round {round}");
    }
}

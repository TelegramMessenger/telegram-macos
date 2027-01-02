#![forbid(unsafe_code)]

use telegram_digests::KeyAgreement;

const ORDER: &str = "ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551";
const PRIME: &str = "ffffffff00000001000000000000000000000000ffffffffffffffffffffffff";

fn data(digits: &str) -> Vec<u8> {
    (0..digits.len()).step_by(2).map(|at| u8::from_str_radix(&digits[at..at + 2], 16).unwrap()).collect()
}

fn array<const COUNT: usize>(digits: &str) -> [u8; COUNT] {
    data(digits).try_into().unwrap()
}

fn key(scalar: &str) -> KeyAgreement {
    KeyAgreement::new(&array(scalar)).unwrap()
}

fn secret(key: &KeyAgreement, x: &[u8; 32], y: &[u8; 32]) -> Option<[u8; 32]> {
    let mut output = [0; 32];
    key.shared_secret(x, y)?.copy_to(&mut output);
    Some(output)
}

fn check(scalar: &str, point: [&str; 2], peer: [&str; 2], expected: &str) {
    let key = key(scalar);
    assert_eq!(key.public_key(), Some((array(point[0]), array(point[1]))), "{scalar}");
    assert_eq!(secret(&key, &array(peer[0]), &array(peer[1])), Some(array(expected)), "{scalar}");
}

#[test]
fn agrees_like_the_published_examples() {
    check(
        "7d7dc5f71eb29ddaf80d6214632eeae03d9058af1fb6d22ed80badb62bc1a534",
        [
            "ead218590119e8876b29146ff89ca61770c4edbbf97d38ce385ed281d8a6b230",
            "28af61281fd35e2fa7002523acc85a429cb06ee6648325389f59edfce1405141",
        ],
        [
            "700c48f77f56584c5cc632ca65640db91b6bacce3a4df6b42ce7cc838833d287",
            "db71e509e3fd9b060ddb20ba5c51dcc5948d46fbf640dfe0441782cab85fa4ac",
        ],
        "46fc62106420ff012e54a434fbdd2d25ccc5852060561e68040dd7778997bd7b",
    );
    let first = [
        "c88f01f510d9ac3f70a292daa2316de544e9aab8afe84049c62a9c57862d1433",
        "dad0b65394221cf9b051e1feca5787d098dfe637fc90b9ef945d0c3772581180",
        "5271a0461cdb8252d61f1c456fa3e59ab1f45b33accf5f58389e0577b8990bb3",
    ];
    let second = [
        "c6ef9c5d78ae012a011164acb397ce2088685d8f06bf9be0b283ab46476bee53",
        "d12dfb5289c8d4f81208b70270398c342296970a0bccb74c736fc7554494bf63",
        "56fbf3ca366cc23e8157854c13c58d6aac23f046ada30f8353e74f33039872ab",
    ];
    let shared = "d6840f6b42f6edafd13116e0e12565202fef8e9ece7dce03812464d04b9442de";
    check(first[0], [first[1], first[2]], [second[1], second[2]], shared);
    check(second[0], [second[1], second[2]], [first[1], first[2]], shared);
}

#[test]
fn handles_the_edges_of_the_scalar_range() {
    let one = format!("{}1", "0".repeat(63));
    let two = format!("{}2", "0".repeat(63));
    let base = [
        "6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296",
        "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5",
    ];
    let double = [
        "7cf27b188d034f7e8a52380304b51ac3c08969e277f21b35a60b48fc47669978",
        "07775510db8ed040293d9ac69f7430dbba7dade63ce982299e04b79d227873d1",
    ];
    check(&one, base, double, double[0]);
    check(&two, double, base, double[0]);
    let below = &ORDER[..63];
    check(
        &format!("{below}0"),
        [base[0], "b01cbd1c01e58065711814b583f061e9d431cca994cea1313449bf97c840ae0a"],
        double,
        double[0],
    );
    check(
        &format!("{}4f", &ORDER[..62]),
        [double[0], "f888aaee24712fc0d6c26539608bcf244582521ac3167dd661fb4862dd878c2e"],
        base,
        double[0],
    );
    for scalar in ["0".repeat(64), ORDER.into(), format!("{below}2"), "f".repeat(64)] {
        let key = KeyAgreement::new(&array(&scalar)).and_then(|key| key.public_key());
        assert!(key.is_none(), "{scalar}");
    }
}

#[test]
fn agrees_for_every_digit_of_the_scalar() {
    let rising = "0123456789abcdef".repeat(4);
    let falling = "fedcba9876543210".repeat(4);
    let first = [
        "d8cd12ea5c67f2f8a00c1124893edcfa6754c4d6cede6be13bdf2295c810a97f",
        "a5a89d2d2a360c0ca9a4d6c7c9ed4b28d3e199d6627f2e696d689c310a5b0f48",
    ];
    let second = [
        "557b119063cf7ca9f131b4c4e36917e9b2c53f9799a2007e7bfec044be1ed541",
        "04197a1dc8a7f1430b8778c2904d448c7654b9dbb19d7190e49fe271537ca49e",
    ];
    let shared = "ea02474f30463aec881615af76abb4d32f982066fc37576a15e7bfc395921ff2";
    check(&rising, first, second, shared);
    check(&falling, second, first, shared);
    let sparse = key(&format!("f{}", "0".repeat(63)));
    let x = "03312db942a865b89af41a5ce58fa00339902e0c0a9f9b846414d65d3c119eff";
    let y = "6e3eda646b3724df104eea317809e86f0aec59db5f515585fe95a3a9f8b1b950";
    assert_eq!(sparse.public_key(), Some((array(x), array(y))));
}

#[test]
fn refuses_points_outside_the_curve() {
    let (key, peer) = (key(&"0123456789abcdef".repeat(4)), key(&"fedcba9876543210".repeat(4)));
    let (x, y) = key.public_key().unwrap();
    let (peer_x, peer_y) = peer.public_key().unwrap();
    assert_eq!(secret(&key, &peer_x, &peer_y), secret(&peer, &x, &y));
    let zero = [0; 32];
    let root = array("66485c780e2f83d72433bd5d84a06bb6541c2af31dae871728bf856a174f93f4");
    assert!(secret(&key, &zero, &root).is_some());
    assert!(secret(&key, &array(PRIME), &root).is_none());
    assert!(secret(&key, &zero, &zero).is_none());
    assert!(secret(&key, &peer_y, &peer_x).is_none());
    for bit in 0..256 {
        let mut changed = peer_y;
        changed[bit / 8] ^= 1 << (bit % 8);
        assert!(secret(&key, &peer_x, &changed).is_none(), "bit {bit}");
    }
}

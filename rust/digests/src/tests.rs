use crate::curve25519::{Field, montgomery_multiple};
use crate::ed25519::{bytes, reduced, words};
use crate::edwards::Point;
use crate::{Aes256, Sha512, SharedSecret, shared_secret};
use std::array::from_fn;

const ORDER: [u64; 4] = [0x5812_631a_5cf5_d3ed, 0x14de_f9de_a2f7_9cd6, 0, 1 << 60];

pub fn random_words(mut state: u64) -> impl FnMut() -> u64 {
    move || {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        match state % 8 {
            0 => 0,
            1 => u64::MAX,
            _ => state.wrapping_mul(0x2545_f491_4f6c_dd1d),
        }
    }
}

pub fn array<const COUNT: usize>(digits: &str) -> [u8; COUNT] {
    from_fn(|place| u8::from_str_radix(&digits[place * 2..][..2], 16).expect("a digit"))
}

fn hexadecimal(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[test]
fn published_digests() {
    assert_eq!(
        hexadecimal(&Sha512::hash(&[b"abc"])),
        "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a\
             2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
    );
    assert_eq!(
        hexadecimal(&Sha512::hash(&[&[0x61; 1_000_000]])),
        "e718483d0ce769644e2e42c7bc15b4638e1f98b13b2044285632a803afa973eb\
             de0ff244877ea60a4cb0432ce577c31beb009c5c2c49aa2e4eadb217ad8cc09b"
    );
}

#[test]
fn digests_of_lengths_around_the_blocks() {
    for (count, expected) in [
        (
            0,
            "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce\
             47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
        ),
        (
            111,
            "da780d8338a8a920ceb6892cb4ecbb0cc0c66956269aadd5dd0f48790a00857b\
             d975890f3b2955a317738cc7a770820c29f922ffbc22020f1909d594cc987d1b",
        ),
        (
            112,
            "053182f7fa4e59f8636e415a77ed4fdc650f0a43834c9d35adf899599c3ab9c4\
             153f02ff50bd01888060cd36a6fa12d9db242fc35164c80135613514186d5843",
        ),
        (
            127,
            "a7a75593826fd37d4e60f6101eabb9f8ab1cf4d5319ebc805266d5da8deb5097\
             de1a235fc5d9d3d73c50ac100ffc75089fb454674ab61232091bd19cbdc67396",
        ),
        (
            128,
            "df007a08f3aaae47e0c92ef840ecd43645ae6098c819f2a4a66174ef1cd49e5c\
             6dfccf0616895e570b7564af641de5863dff9f89c752913d30cf0ecf678e1635",
        ),
        (
            129,
            "a10ea769b79831bca33e9efb29fc501ded6e9c88885d079acb76eecaa8ac58d6\
             8bdc7e00103053e1519352c0d064c87accc3d553a6039decc2c4f1e7667eef79",
        ),
        (
            239,
            "38980139aa28f1ccec548e21fd73d927488c4aa749a4b304fe0c5f7797fb80a0\
             3bc0557584ef42f47e0d3ff4eee0011084ac8421cf08dd2cea6a132bcd075c90",
        ),
        (
            240,
            "eb5690f4b1753298de6626f031576ca2b93cec042d597a7a1f9e47534af610f4\
             09acb608d88fdaeade8b36fd09a6cd81f2ff8ec10962e79cd791eebc26d569f5",
        ),
        (
            65537,
            "2ed1307f04cbd29318ef78c12a1a29b23cbd1e6785b92ece5f8d9dd9fd83260d\
             2ec46a88e053880daaf79c58eab109f3a27cd8c6684c3c60a4115a73dd1c90c7",
        ),
    ] {
        let message: Vec<_> = (0..count).map(|index: u32| (index * 31 + 7) as u8).collect();
        assert_eq!(hexadecimal(&Sha512::hash(&[&message])), expected, "{count} bytes");
    }
}

#[test]
fn pieces_of_every_size_give_the_same_digest() {
    let message: Vec<_> = (0..1000).map(|index: u32| (index * 7) as u8).collect();
    for length in [0, 1, 111, 112, 127, 128, 129, 1000] {
        let whole = Sha512::hash(&[&message[..length]]);
        for piece in [1, 63, 127, 128, 129, 500] {
            let mut digest = Sha512::default();
            message[..length].chunks(piece).for_each(|part| digest.update(part));
            assert_eq!(digest.finish(), whole, "{length} by {piece}");
            assert_eq!(digest.finish(), whole);
        }
    }
}

fn is_below(left: &[u64], right: &[u64]) -> bool {
    left.iter().rev().lt(right.iter().rev())
}

fn remainder(wide: [u64; 8]) -> [u64; 4] {
    let mut result = [0; 4];
    for bit in (0..512).rev() {
        let mut carry = wide[bit / 64] >> (bit % 64) & 1;
        for word in &mut result {
            (*word, carry) = (*word << 1 | carry, *word >> 63);
        }
        if !is_below(&result, &ORDER) {
            let mut borrow = false;
            for (word, order) in result.iter_mut().zip(ORDER) {
                (*word, borrow) = word.borrowing_sub(order, borrow);
            }
        }
    }
    result
}

#[test]
fn reduction_matches_long_division() {
    let near = [ORDER[0], ORDER[0] - 1, ORDER[0] + 1].map(|low| [low, ORDER[1], ORDER[2], ORDER[3], 0, 0, 0, 0]);
    let high = [0, 0, 0, 0, ORDER[0], ORDER[1], ORDER[2], ORDER[3]];
    let mut random = random_words(7);
    let random = (0..20_000).map(|_| from_fn(|_| random()));
    for value in near.into_iter().chain([[0; 8], high, [u64::MAX; 8]]).chain(random) {
        assert_eq!(reduced(value), remainder(value), "{value:x?}");
    }
}

#[test]
fn squares_and_inverses_match_multiplication() {
    let top = u64::MAX >> 1;
    let edges = [
        [0, 0, 0, 0],
        [1, 0, 0, 0],
        [2, 0, 0, 0],
        [u64::MAX, u64::MAX, u64::MAX, top],
        [u64::MAX - 18, u64::MAX, u64::MAX, top],
        [u64::MAX - 19, u64::MAX, u64::MAX, top],
        [0, 0, 0, 1 << 62],
        [u64::MAX, 0, u64::MAX, 0],
        [1 << 51, 1 << 38, 1 << 25, 1 << 12],
    ];
    let mut random = random_words(11);
    for value in edges.into_iter().chain((0..5_000).map(|_| from_fn(|_| random()))) {
        let element = Field::new(value);
        let sum = element + element;
        assert_eq!(element.squared(), element * element, "{value:x?}");
        assert_eq!(sum.squared(), sum * sum, "{value:x?}");
        assert_eq!((Field::ZERO - element).squared(), element * element, "{value:x?}");
        if element != Field::ZERO {
            assert_eq!(element.inverse() * element, Field::ONE, "{value:x?}");
        }
    }
}

#[test]
fn both_ways_to_multiply_the_base_point_agree() {
    let base = Point::new([0x6666_6666_6666_6658, 0x6666_6666_6666_6666, 0x6666_6666_6666_6666, 0x6666_6666_6666_6666]);
    let base = base.expect("the base point");
    let small = (0..40).map(|value| [value, 0, 0, 0]);
    let bits = (0..253).map(|bit| from_fn(|word| if word == bit / 64 { 1 << (bit % 64) } else { 0 }));
    let mut random = random_words(13);
    let random = (0..100).map(|_| reduced(from_fn(|_| random())));
    for scalar in small.chain(bits).chain(random) {
        let secret = Point::base_by_secret(&scalar).words();
        assert_eq!(Point::base_multiple_plus(&scalar, &base, &[0; 4]).words(), secret, "{scalar:x?}");
        assert_eq!(Point::base_multiple_plus(&[0; 4], &base, &scalar).words(), secret, "{scalar:x?}");
    }
    for high in [
        [u64::MAX; 4],
        [u64::MAX - 1, u64::MAX, u64::MAX, u64::MAX],
        [0, 0, 0, 1 << 63],
        [0x8888_8888_8888_8888; 4],
        [0, 0, 0, 0xf << 60],
    ] {
        let expected = Point::base_by_secret(&reduced([high[0], high[1], high[2], high[3], 0, 0, 0, 0])).words();
        assert_eq!(Point::base_by_secret(&high).words(), expected, "{high:x?}");
    }
}

fn product(scalar: &[u8; 32], u: &[u8; 32]) -> [u8; 32] {
    let mut scalar = *scalar;
    scalar[0] &= 248;
    scalar[31] = scalar[31] & 127 | 64;
    bytes(montgomery_multiple(Field::new(words(u)), &words(&scalar)).words())
}

#[test]
fn published_products() {
    for (scalar, u, expected) in [
        (
            "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4",
            "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c",
            "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552",
        ),
        (
            "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d",
            "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493",
            "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957",
        ),
    ] {
        assert_eq!(hexadecimal(&product(&array(scalar), &array(u))), expected);
    }
    let (mut scalar, mut u) = (from_fn(|index| if index == 0 { 9 } else { 0 }), [0; 32]);
    u[0] = 9;
    for round in 0..1000 {
        (scalar, u) = (product(&scalar, &u), scalar);
        if round == 0 {
            assert_eq!(hexadecimal(&scalar), "422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079");
        }
    }
    assert_eq!(hexadecimal(&scalar), "684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51");
    assert!(shared_secret(&[7; 32], &from_fn(|index| u8::from(index == 0))).is_none());
}

#[test]
fn chains_of_blocks_match_single_blocks() {
    let cipher = Aes256::new(&from_fn(|byte| (byte * 19 + 3) as u8));
    let vector: [u8; 16] = from_fn(|byte| (byte * 29 + 7) as u8);
    for count in [0, 1, 2, 3, 4, 5, 15, 16, 17, 31, 32, 33, 64, 97] {
        let plain: Vec<[u8; 16]> =
            (0..count).map(|block| from_fn(|byte| ((block * 16 + byte) * 43 + count) as u8)).collect();
        let mut chain = plain.clone();
        cipher.encrypt_chain(&vector, &mut chain);
        let mut previous = vector;
        for (block, plain) in chain.iter().zip(&plain) {
            let counter = from_fn(|byte| plain[byte] ^ previous[byte]);
            previous = [0; 16];
            cipher.apply_counter(&counter, &mut previous);
            assert_eq!(*block, previous, "{count} blocks");
        }
        cipher.decrypt_chain(&vector, &mut chain);
        assert_eq!(chain, plain, "{count} blocks");
    }
}

#[test]
fn a_counter_carries_through_its_last_eight_bytes() {
    let cipher = Aes256::new(&from_fn(|byte| byte as u8));
    for last in [0u64, 3, 14, 15, 16, 31, 32, 250, 254, 255] {
        let start = u64::MAX - 255 + last;
        let counter = |block: u64| -> [u8; 16] {
            let tail = start.wrapping_add(block).to_be_bytes();
            from_fn(|byte| if byte < 8 { byte as u8 * 17 } else { tail[byte - 8] })
        };
        let mut stream = [0; 80 * 16];
        cipher.apply_counter(&counter(0), &mut stream);
        for (block, expected) in (0..).zip(stream.as_chunks::<16>().0) {
            let mut single = [0; 16];
            cipher.apply_counter(&counter(block), &mut single);
            assert_eq!(single, *expected, "block {block} after {last}");
        }
    }
}

#[test]
fn compares_every_bit_of_a_shared_secret() {
    let original = SharedSecret([0xa5; 32]);
    assert!(original == SharedSecret([0xa5; 32]));
    for bit in 0..256 {
        let mut changed = [0; 32];
        original.copy_to(&mut changed);
        changed[bit / 8] ^= 1 << (bit % 8);
        assert!(original != SharedSecret(changed));
    }
}

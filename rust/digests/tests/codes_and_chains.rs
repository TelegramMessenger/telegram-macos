#![forbid(unsafe_code)]

use telegram_digests::{AES_BLOCK, Aes256, authenticate};

fn data(digits: &str) -> Vec<u8> {
    (0..digits.len()).step_by(2).map(|at| u8::from_str_radix(&digits[at..at + 2], 16).unwrap()).collect()
}

fn array<const COUNT: usize>(digits: &str) -> [u8; COUNT] {
    data(digits).try_into().unwrap()
}

fn code(key: &[u8], message: &[u8]) -> String {
    authenticate(key, message).iter().map(|byte| format!("{byte:02x}")).collect()
}

#[test]
fn published_codes() {
    let long = [0xaa; 131];
    for (key, text, expected) in [
        (
            &[0x0b; 20][..],
            "Hi There",
            "87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cdedaa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854",
        ),
        (
            b"Jefe",
            "what do ya want for nothing?",
            "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737",
        ),
        (
            &long,
            "Test Using Larger Than Block-Size Key - Hash Key First",
            "80b24263c7c1a3ebb71493c1dd7be8b49b46d1f41b4aeec1121b013783f8f3526b56d037e05f2598bd0fd2215d6a1e5295e64f73f63f0aec8b915a985d786598",
        ),
        (
            &long,
            "This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.",
            "e37b6a775dc87dbaa4dfa9f96e5e3ffddebd71f8867289865df5a32d20cdc944b6022cac3c4982b10d5eeb55c3e4de15134676fb6de0446065c97440fa8c6a58",
        ),
    ] {
        assert_eq!(code(key, text.as_bytes()), expected, "{text}");
    }
}

#[test]
fn keys_around_the_block_length() {
    for (count, expected) in [
        (
            0,
            "08fce52f6395d59c2a3fb8abb281d74ad6f112b9a9c787bcea290d94dadbc82b2ca3e5e12bf2277c7fedbb0154d5493e41bb7459f63c8e39554ea3651b812492",
        ),
        (
            127,
            "9ef8ee8331cf6d984315ce149de88adc906315012cf5124ac905644b1ae3c78b06bbe4356de70829f0c7c66bace1de5eee72454d69c600ba0c6342fea78b93c3",
        ),
        (
            128,
            "09e8b25a533757b91bf999fcbeac8508f1c072880ef4249615cb761e9e70010cd6ba08c16d6e2b02f6cd49aec8f7e08f621177eb36fb0146e235ed8594a143ae",
        ),
        (
            129,
            "3ac604d90d84b2c5d5b85427169299bfb258d1f00803e40723f8fa85b3a13e0267a0d3689fdc97826679015fca6baff752bacc5184845d939ba34a57de1263c7",
        ),
    ] {
        let key: Vec<u8> = (0..count).map(|index: u32| index as u8).collect();
        assert_eq!(code(&key, b"message"), expected, "{count}");
    }
}

fn check_chain(key: &[u8; 32], vector: &[u8; AES_BLOCK], plain: &str, secret: &str) {
    let cipher = Aes256::new(key);
    let (plain, secret) = (data(plain), data(secret));
    let mut blocks = plain.as_chunks::<AES_BLOCK>().0.to_vec();
    cipher.encrypt_chain(vector, &mut blocks);
    assert_eq!(blocks.concat(), secret);
    cipher.decrypt_chain(vector, &mut blocks);
    assert_eq!(blocks.concat(), plain);
}

#[test]
fn matches_the_example_of_sp800_38a() {
    let key = array("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4");
    let vector = std::array::from_fn(|byte| byte as u8);
    check_chain(
        &key,
        &vector,
        "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710",
        "f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b",
    );
    check_chain(&key, &vector, "", "");
}

#[test]
fn matches_the_example_of_fips197() {
    let key = std::array::from_fn(|byte| byte as u8);
    check_chain(&key, &[0; AES_BLOCK], "00112233445566778899aabbccddeeff", "8ea2b7ca516745bfeafc49904b496089");
}

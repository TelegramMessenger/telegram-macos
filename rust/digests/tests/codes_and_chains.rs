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

fn fill_bytes(state: &mut u64, out: &mut [u8]) {
    for byte in out {
        *state ^= *state << 13;
        *state ^= *state >> 7;
        *state ^= *state << 17;
        *byte = (*state >> 56) as u8;
    }
}

#[test]
fn chain_roundtrips_zero_to_nineteen_blocks() {
    let mut state = 0x9e37_79b9_7f4a_7c15u64;
    for count in 0..20 {
        let mut key = [0u8; 32];
        let mut vector = [0u8; AES_BLOCK];
        fill_bytes(&mut state, &mut key);
        fill_bytes(&mut state, &mut vector);
        let mut plain = vec![[0u8; AES_BLOCK]; count];
        fill_bytes(&mut state, plain.as_flattened_mut());
        let cipher = Aes256::new(&key);
        let mut data = plain.clone();
        cipher.encrypt_chain(&vector, &mut data);
        cipher.decrypt_chain(&vector, &mut data);
        assert_eq!(data, plain, "count {count}");
    }
}

#[test]
fn counter_mode_matches_fips197_vector() {
    let key = std::array::from_fn(|index| index as u8);
    let block = std::array::from_fn(|index| (index * 0x11) as u8);
    let mut output = [0u8; AES_BLOCK];
    Aes256::new(&key).apply_counter(&block, &mut output);
    let hex: String = output.iter().map(|byte| format!("{byte:02x}")).collect();
    assert_eq!(hex, "8ea2b7ca516745bfeafc49904b496089");
}

#[test]
fn counter_carries_through_its_last_eight_bytes() {
    let cipher = Aes256::new(&std::array::from_fn(|index| index as u8));
    let mut counter = [0xffu8; AES_BLOCK];
    counter[15] = 0xfe;
    let mut stream = [0u8; 96];
    cipher.apply_counter(&counter, &mut stream);
    let mut wrapped_counter = [0u8; AES_BLOCK];
    wrapped_counter[..8].fill(0xff);
    let mut wrapped = [0u8; 64];
    cipher.apply_counter(&wrapped_counter, &mut wrapped);
    assert_eq!(&stream[32..], &wrapped);
}

#[test]
fn every_block_of_a_long_stream_belongs_to_its_counter() {
    let key = std::array::from_fn(|index| (index * 5 + 1) as u8);
    let cipher = Aes256::new(&key);
    for last in [0u8, 3, 250] {
        let mut counter = [0xffu8; AES_BLOCK];
        for (index, slot) in counter[..8].iter_mut().enumerate() {
            *slot = (index * 17) as u8;
        }
        counter[15] = last;
        let mut stream = [0u8; 40 * AES_BLOCK];
        cipher.apply_counter(&counter, &mut stream);
        for block in 0..40u64 {
            let low = (u64::MAX - 0xff + u64::from(last)).wrapping_add(block);
            let mut block_counter = counter;
            block_counter[8..].copy_from_slice(&low.to_be_bytes());
            let mut single = [0u8; AES_BLOCK];
            cipher.apply_counter(&block_counter, &mut single);
            let start = block as usize * AES_BLOCK;
            assert_eq!(&stream[start..start + AES_BLOCK], &single, "block {block} after {last}");
        }
    }
}

#[test]
fn every_length_is_a_prefix_and_leaves_the_rest_of_the_output() {
    let key = std::array::from_fn(|index| (32 + index) as u8);
    let counter = std::array::from_fn(|index| (100 + index) as u8);
    let cipher = Aes256::new(&key);
    let input: Vec<u8> = (0..600usize).map(|index| index.wrapping_mul(13) as u8).collect();
    let mut whole = input.clone();
    cipher.apply_counter(&counter, &mut whole);
    for count in (0..=40).chain(250..=262).chain([511, 512, 513, 599]) {
        let mut output = vec![0xa5u8; 600];
        output[..count].copy_from_slice(&input[..count]);
        cipher.apply_counter(&counter, &mut output[..count]);
        assert_eq!(&output[..count], &whole[..count], "count {count}");
        assert!(output[count..].iter().all(|&byte| byte == 0xa5), "count {count}");
    }
}

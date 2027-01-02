#![forbid(unsafe_code)]

use telegram_digests::{Verifier, public_key, sign};

const PUBLISHED: &[[&str; 5]] = &[
    [
        "RFC 8032 test 1",
        "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
        "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155",
        "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
        "",
    ],
    [
        "RFC 8032 test 2",
        "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
        "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da",
        "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
        "72",
    ],
    [
        "RFC 8032 test 3",
        "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
        "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac",
        "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
        "af82",
    ],
    [
        "RFC 8032 test SHA(abc)",
        "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf",
        "dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b589",
        "09351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704",
        "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
    ],
];

const ACCEPTED: &[[&str; 5]] = &[
    [
        "ordinary key",
        "834eb5791c40793948899007b493f32acf489d68374aa1f636910140560ac808",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "de803b4f716f0088ad26f917a8f154a20ab60f55e106549bd19265f06682ea0e",
        "656467652030",
    ],
    [
        "identity key and commitment, zero response",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "0000000000000000000000000000000000000000000000000000000000000000",
        "656467652030",
    ],
    [
        "key of order 8",
        "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
        "b8751ecf3df3e9c869a6c4161cfe10492588b7327d9b44988a1ff889a3ea8ba7",
        "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e",
        "656467652031",
    ],
    [
        "key of order 2",
        "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "5f4fcd59756a905d6d453c7886a47d86b9bba210c2d36c3c1e4b9965bfbb982a",
        "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e",
        "656467652033",
    ],
    [
        "mixed order key with a challenge that is 0 mod 8 only after reduction",
        "1f6ca7ca5db7cc82f0cea46572ac8d14db70b3da0dccda64fffc861704577b69",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "f7e024e3e16cc5f81f58a2f9915e427029776a1bfa623df3289c8d653930f40d",
        "656467652035",
    ],
    [
        "mixed order key and commitment that cancel out",
        "1f6ca7ca5db7cc82f0cea46572ac8d14db70b3da0dccda64fffc861704577b69",
        "b8751ecf3df3e9c869a6c4161cfe10492588b7327d9b44988a1ff889a3ea8ba7",
        "6c3892a263e4f469368e2d0eb45c433245500e08853fcc24438f828d89e83904",
        "656467652033",
    ],
];

const REFUSED: &[[&str; 5]] = &[
    [
        "response plus the group order",
        "834eb5791c40793948899007b493f32acf489d68374aa1f636910140560ac808",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "cb5431ac8bd212e083c3f0ba86eb33b70ab60f55e106549bd19265f06682ea1e",
        "656467652030",
    ],
    [
        "response plus seven group orders",
        "834eb5791c40793948899007b493f32acf489d68374aa1f636910140560ac808",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "594cf4d9292581f08970be8cbec66d340bb60f55e106549bd19265f06682ea7e",
        "656467652030",
    ],
    [
        "response equal to the group order",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010",
        "656467652030",
    ],
    [
        "identity key with the sign bit",
        "0100000000000000000000000000000000000000000000000000000000000080",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e",
        "656467652031",
    ],
    [
        "key of order 2 with the sign bit",
        "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
        "5f4fcd59756a905d6d453c7886a47d86b9bba210c2d36c3c1e4b9965bfbb982a",
        "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e",
        "656467652032",
    ],
    [
        "key with y equal to the field prime",
        "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "6f79e84089e2240dd2564b1afd5a51161f608fc0ba5039b13dd31d571f9ed237",
        "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e",
        "656467652032",
    ],
    [
        "key with y one above the field prime",
        "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "f8d3511661a7a28447af620bf13b790a4a52dfb69fdd0b3c559917cca1b0970e",
        "656467652031",
    ],
    [
        "commitment with y one above the field prime",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
        "0000000000000000000000000000000000000000000000000000000000000000",
        "656467652031",
    ],
    [
        "identity commitment with the sign bit",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "0100000000000000000000000000000000000000000000000000000000000080",
        "0000000000000000000000000000000000000000000000000000000000000000",
        "656467652031",
    ],
    [
        "commitment of order 8 that only a cofactored check accepts",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
        "0000000000000000000000000000000000000000000000000000000000000000",
        "656467652031",
    ],
    [
        "mixed order key with a challenge that is 0 mod 8 only before reduction",
        "1f6ca7ca5db7cc82f0cea46572ac8d14db70b3da0dccda64fffc861704577b69",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "db95dec3fda514c9d42d5fb67d0dc311162e9e2635ba04313ddcccac34cc1003",
        "656467652032",
    ],
    [
        "mixed order commitment",
        "834eb5791c40793948899007b493f32acf489d68374aa1f636910140560ac808",
        "b8751ecf3df3e9c869a6c4161cfe10492588b7327d9b44988a1ff889a3ea8ba7",
        "988ef1d758da6356ee0dab6ec5be3c9986f201e73f841c1e4538d4360dcf1902",
        "656467652033",
    ],
    [
        "key outside the curve",
        "0200000000000000000000000000000000000000000000000000000000000000",
        "8eb032a68a956fa292bac387795b827946445def3d2c93c3e1b4669a404467d5",
        "de803b4f716f0088ad26f917a8f154a20ab60f55e106549bd19265f06682ea0e",
        "656467652030",
    ],
    [
        "commitment outside the curve",
        "834eb5791c40793948899007b493f32acf489d68374aa1f636910140560ac808",
        "0200000000000000000000000000000000000000000000000000000000000000",
        "de803b4f716f0088ad26f917a8f154a20ab60f55e106549bd19265f06682ea0e",
        "656467652030",
    ],
];

const SEEDS: [&str; 4] = [
    "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
    "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb",
    "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7",
    "833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42",
];

fn data(digits: &str) -> Vec<u8> {
    (0..digits.len()).step_by(2).map(|at| u8::from_str_radix(&digits[at..at + 2], 16).unwrap()).collect()
}

fn array<const COUNT: usize>(digits: &str) -> [u8; COUNT] {
    data(digits).try_into().unwrap()
}

fn is_valid(signature: &[u8; 64], message: &[u8], key: &[u8; 32]) -> bool {
    let Some(mut verifier) = Verifier::new(signature, key) else {
        return false;
    };
    verifier.update(message);
    verifier.is_valid()
}

fn accepts([_, key, commitment, response, message]: &[&str; 5]) -> bool {
    is_valid(&array(&format!("{commitment}{response}")), &data(message), &array(key))
}

#[test]
fn published_vectors() {
    for vector in PUBLISHED {
        assert!(accepts(vector), "{}", vector[0]);
    }
}

#[test]
fn edge_cases() {
    for vector in ACCEPTED {
        assert!(accepts(vector), "{}", vector[0]);
    }
    for vector in REFUSED {
        assert!(!accepts(vector), "{}", vector[0]);
    }
}

#[test]
fn changed_inputs_are_refused() {
    let [_, key, commitment, response, message] = PUBLISHED[2];
    let (key, message) = (array::<32>(key), data(message));
    let signature = array::<64>(&format!("{commitment}{response}"));
    for index in 0..signature.len() {
        let mut changed = signature;
        changed[index] ^= 1 << (index % 8);
        assert!(!is_valid(&changed, &message, &key), "signature byte {index}");
    }
    for index in 0..key.len() {
        let mut changed = key;
        changed[index] ^= 1 << (index % 8);
        assert!(!is_valid(&signature, &message, &changed), "key byte {index}");
    }
    assert!(!is_valid(&signature, &[message, vec![0]].concat(), &key));
}

#[test]
fn signing_reproduces_the_published_signatures() {
    for (seed, [name, key, commitment, response, message]) in SEEDS.iter().zip(PUBLISHED) {
        let seed = array(seed);
        assert_eq!(public_key(&seed), array::<32>(key), "{name}");
        let signature = array::<64>(&format!("{commitment}{response}"));
        assert_eq!(sign(&seed, &public_key(&seed), &data(message)), signature, "{name}");
    }
}

use p256::ecdsa::signature::hazmat::PrehashVerifier;
use rsa::signature::Verifier;
use rsa::traits::PublicKeyParts;
use sha2::{Digest, Sha256};
use x509_cert::Certificate;
use x509_cert::der::Decode;
use x509_cert::der::referenced::OwnedToRef;
use x509_cert::spki::{ObjectIdentifier, SubjectPublicKeyInfoOwned};

use crate::memory::input;

const MAX_SIGNATURE_BYTES: usize = 8192;
const MAX_CERTIFICATE_BYTES: usize = 65536;
const MIN_RSA_BITS: usize = 1024;
const MAX_RSA_BITS: usize = 8192;

const ALGORITHM_RSA_SHA256: i32 = 1;
const ALGORITHM_ECDSA_SHA256: i32 = 2;

const OID_RSA_ENCRYPTION: ObjectIdentifier = ObjectIdentifier::new_unwrap("1.2.840.113549.1.1.1");
const OID_EC_PUBLIC_KEY: ObjectIdentifier = ObjectIdentifier::new_unwrap("1.2.840.10045.2.1");
const OID_PRIME256V1: ObjectIdentifier = ObjectIdentifier::new_unwrap("1.2.840.10045.3.1.7");
const OID_SECP384R1: ObjectIdentifier = ObjectIdentifier::new_unwrap("1.3.132.0.34");
const OID_SECP521R1: ObjectIdentifier = ObjectIdentifier::new_unwrap("1.3.132.0.35");

fn verify_rsa_sha256(spki: &SubjectPublicKeyInfoOwned, signature: &[u8], message: &[u8]) -> bool {
    if spki.algorithm.oid != OID_RSA_ENCRYPTION || spki.subject_public_key.as_bytes().is_none() {
        return false;
    }
    let Ok(key) = rsa::RsaPublicKey::try_from(spki.owned_to_ref()) else {
        return false;
    };
    let bits = key.n().bits();
    if !(MIN_RSA_BITS..=MAX_RSA_BITS).contains(&bits) || signature.len() != key.size() {
        return false;
    }
    let Ok(sig) = rsa::pkcs1v15::Signature::try_from(signature) else {
        return false;
    };
    rsa::pkcs1v15::VerifyingKey::<Sha256>::new(key).verify(message, &sig).is_ok()
}

fn verify_ecdsa_sha256(spki: &SubjectPublicKeyInfoOwned, signature: &[u8], message: &[u8]) -> bool {
    if spki.algorithm.oid != OID_EC_PUBLIC_KEY {
        return false;
    }
    let Some(parameters) = &spki.algorithm.parameters else {
        return false;
    };
    let Ok(curve) = parameters.decode_as::<ObjectIdentifier>() else {
        return false;
    };
    let Some(point) = spki.subject_public_key.as_bytes() else {
        return false;
    };
    let digest = Sha256::digest(message);
    if curve == OID_PRIME256V1 {
        let Ok(key) = p256::ecdsa::VerifyingKey::from_sec1_bytes(point) else {
            return false;
        };
        let Ok(sig) = p256::ecdsa::Signature::from_der(signature) else {
            return false;
        };
        key.verify_prehash(&digest, &sig).is_ok()
    } else if curve == OID_SECP384R1 {
        let Ok(key) = p384::ecdsa::VerifyingKey::from_sec1_bytes(point) else {
            return false;
        };
        let Ok(sig) = p384::ecdsa::Signature::from_der(signature) else {
            return false;
        };
        key.verify_prehash(&digest, &sig).is_ok()
    } else if curve == OID_SECP521R1 {
        let Ok(key) = p521::ecdsa::VerifyingKey::from_sec1_bytes(point) else {
            return false;
        };
        let Ok(sig) = p521::ecdsa::Signature::from_der(signature) else {
            return false;
        };
        let mut padded = [0u8; 66];
        padded[66 - digest.len()..].copy_from_slice(&digest);
        key.verify_prehash(&padded, &sig).is_ok()
    } else {
        false
    }
}

fn verify(algorithm: i32, signature: &[u8], message: &[u8], certificate: &[u8]) -> bool {
    if signature.is_empty()
        || signature.len() > MAX_SIGNATURE_BYTES
        || certificate.is_empty()
        || certificate.len() > MAX_CERTIFICATE_BYTES
    {
        return false;
    }
    let Ok(certificate) = Certificate::from_der(certificate) else {
        return false;
    };
    let spki = &certificate.tbs_certificate.subject_public_key_info;
    match algorithm {
        ALGORITHM_RSA_SHA256 => verify_rsa_sha256(spki, signature, message),
        ALGORITHM_ECDSA_SHA256 => verify_ecdsa_sha256(spki, signature, message),
        _ => false,
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_verify_x509_signature(
    algorithm: i32,
    signature: *const u8,
    signature_length: usize,
    message: *const u8,
    message_length: usize,
    certificate: *const u8,
    certificate_length: usize,
) -> bool {
    if signature.is_null()
        || signature_length == 0
        || signature_length > MAX_SIGNATURE_BYTES
        || certificate.is_null()
        || certificate_length == 0
        || certificate_length > MAX_CERTIFICATE_BYTES
        || (message.is_null() && message_length > 0)
    {
        return false;
    }
    let (signature, message, certificate) = unsafe {
        (
            input(signature, signature_length),
            input(message, message_length),
            input(certificate, certificate_length),
        )
    };
    verify(algorithm, signature, message, certificate)
}

#[cfg(test)]
mod tests {
    use base64::Engine;
    use base64::engine::general_purpose::STANDARD;

    use super::*;

    const ECDSA_P256_CERT: &str = concat!(
        "MIIBWDCB/qADAgECAhQVTD4yDR9XVEldHN8iqDYwtLkUXTAKBggqhkjOPQQDAjASMRAwDgYDVQQDDAdGaXh0dXJlMB4XDTI2MTIyMzA3MzM1OVoXDTM2MTIyMDA3MzM1OVowEjEQMA4GA1UEAwwHRml4dHVyZTBZMBMG",
        "ByqGSM49AgEGCCqGSM49AwEHA0IABIByA6TO8vAkSGzbvZNqEVCZDN6xVapD/rBXJeTRUy9/LJyV7QG/y5WvNw+CA5WvD8JhY+mA3q0aNThAUw9VwzqjMjAwMB0GA1UdDgQWBBSE2BFMdSnDVjIiiHpnCHKPfZ3RBTAP",
        "BgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0kAMEYCIQDZ/GhrEorthVCh2A1/yo7I8F1fbR5zrJ4evfBRDBwPrAIhAJhs4B6p7QVCGBDu6S40Blp/zEBgThLIa1ocC71/+PA2"
    );
    const ECDSA_P256_SIG: &str = "MEYCIQDwSPTNIG7H6Z7Rb4YkQOlTsd/0vByFv+e8EOREUhqJpQIhAMzh/phzYrKeGVAd9X+T2ARvYIaoXffXCPn1+sEaOSzg";

    const ECDSA_P384_CERT: &str = concat!(
        "MIIBijCCARCgAwIBAgIJAIDWnpKgWA4DMAoGCCqGSM49BAMCMCwxFDASBgNVBAoTC0ZpeHR1cmVUZWFtMRQwEgYDVQQDEwtGaXh0dXJlUDM4NDAeFw0yNjEyMjMxOTM4MjdaFw0zNjEyMjQxOTM4MjdaMCwxFDASBgNV",
        "BAoTC0ZpeHR1cmVUZWFtMRQwEgYDVQQDEwtGaXh0dXJlUDM4NDB2MBAGByqGSM49AgEGBSuBBAAiA2IABC8iKMFKftwbukx0UrLJyaCPO55JY4SyYdVaClRcTsAtdKRQ11HubR8GOmshGHGlt1e1k8CojOr/jK/xMXFh",
        "dLCgUdwvdTlDeviwXiSwIy9DhtGv2T/vIIwD617WXd8TDDAKBggqhkjOPQQDAgNoADBlAjBxTNvh+sosLfDoA1Eu9sZC/HKaQQOOS5rignMQcZe27qA+x4l3/V3kuZeKC1exPJwCMQCqjzdEv62xSAOhjebjOV07AZT6",
        "ZpUdFL8SU9pqwDi3ZhBuE0GjI7UzNhSX9ymIYJA="
    );
    const ECDSA_P384_SIG: &str = "MGQCMBp7X/prGBPSCrYSOijW4KL9GpCcnCdMfELhdm879ygJmT4WETJtwsHzUUEYbKUEwQIwKgedxGoRM48vgmthR5RauxA/+fFElcqKZjQee9cgO3d8KRn0r8vwau8NI7nUZdft";

    const ECDSA_P521_CERT: &str = concat!(
        "MIICFDCCAXWgAwIBAgIUM7yys1NMhE0dirElr/katxJ9OUkwCgYIKoZIzj0EAwIwLDEUMBIGA1UECgwLRml4dHVyZVRlYW0xFDASBgNVBAMMC0ZpeHR1cmVQNTIxMB4XDTI2MTIyNTAzNTIzOVoXDTM2MTIyMjAzNTIz",
        "OVowLDEUMBIGA1UECgwLRml4dHVyZVRlYW0xFDASBgNVBAMMC0ZpeHR1cmVQNTIxMIGbMBAGByqGSM49AgEGBSuBBAAjA4GGAAQBuj03An1StQJeMb5/V74Db2eCMz/I9p8z37qfnTzYLK5I+XSRFobS3vMzWrggR7zS",
        "dQ52kmylb4x6ubpSaGgqIkEAPNonyTADHQwirZJdcWP1lAWESKeWph69k+olMXmkkClTmvKnnXyo3qt8H2e/EFC5gPmzk+A0P9pkaFfCuNJJ1vOjMjAwMB0GA1UdDgQWBBT1pAtDXXv6IH3yxv2PMylzlc0oojAPBgNV",
        "HRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA4GMADCBiAJCAOVtieHLdui1klGM/DH+PWVWn9j3w1lV1MoI8tFAJr+AM/P/CbpaqYOPfjP30HcQswTasJdJV0AXJrD3t50nn74GAkIBH90yX/01LYIxLxh0GSONLFKEfp3T",
        "0CGYUwz6uLN9RwR9cpyHs++4NnuTAUwx5fyl4DaXv0wfO2yAFfTu3EMWtfo="
    );
    const ECDSA_P521_SIG: &str = "MIGIAkIBOQQWbHvaPwDUGlociY8hPMnimcGDabAgQM3CNDUMEIiK+j7oA6vlNKbDxhPLdx8LFnBDd7VQh/YtVDcwpqGvkMQCQgG0JyGI6MPZmD0hiJ0oupEYy3rhPQ/mg+gL6+/Don07TV9Y1Byl7c5ThW66XMDtJQ8mNgqz6ictgLXHYAH88SXqtg==";

    const RSA_512_CERT: &str = concat!(
        "MIIBZjCCARCgAwIBAgIUPB7+7sTyDHMkYSKEpHhlLRRk0PkwDQYJKoZIhvcNAQELBQAwGDEWMBQGA1UEAwwNRml4dHVyZVJTQTUxMjAeFw0yNjEyMjUwNDIwMjJaFw0zNjEyMjIwNDIwMjJaMBgxFjAUBgNVBAMMDUZp",
        "eHR1cmVSU0E1MTIwXDANBgkqhkiG9w0BAQEFAANLADBIAkEAzSUwrW98AtSI3XLkWAfU6MEKSalQk+OxjalaWpg2PKxJG1NqUSpj1VGEo3qfOgxOLHgzTmvndxCAAvPH+4YaMwIDAQABozIwMDAdBgNVHQ4EFgQUAEzO",
        "LDCwI/DDnLHTs7QXm0ozx/owDwYDVR0TAQH/BAUwAwEB/zANBgkqhkiG9w0BAQsFAANBAG2guitiSQ6FTHNhgWQuE+JQ+JWxQYtEDyagD6BAYVnnvqjvaGXJNmExtye+p+U+6Oylvd+UqRSykjXO5Yu69j8="
    );
    const RSA_512_SIG: &str = "X7SfEjHCsliOrN+wWymCd/Ir5+BUwkgohcan1L3d+z38QkzecX89156MohORrWZ7L7dZcsUo87aZ/87L5dBPNg==";

    const RSA_2048_CERT: &str = concat!(
        "MIIC1jCCAb6gAwIBAgIIFJ2F+9XvUFgwDQYJKoZIhvcNAQELBQAwKzEUMBIGA1UEChMLRml4dHVyZVRlYW0xEzARBgNVBAMTCkZpeHR1cmVSU0EwHhcNMjYxMjIzMTkzNzQwWhcNMzYxMjI0MTkzNzQwWjArMRQwEgYD",
        "VQQKEwtGaXh0dXJlVGVhbTETMBEGA1UEAxMKRml4dHVyZVJTQTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBANkpPrvYjM+Zu6SG7ZDUP/INjD5SAGwj5krlG9IH3Lnpirn2NmEe1GYBG97LLg85VefbmG/x",
        "LTaQjt7K6eboau4mL1F3YAQD1cLVFTuL4AmuVfXx7Z0EhSiXh2y9teKupp89n5kc2H4TbUAtdCaXi66UIX9WM002odV5jJaEkzL28ZGIuNrzSQuvKaTzSjnjkG8irLAIM2y3BDcLO0SP78HVTu8/wBO4sQhTfukgI0t0",
        "BDv9qeAfnFPNebRucZ9JmtZL6Opxr4xGFjI0P7HhyJOhsYf/MyuT3IXS+4aNE5QVgwl8sVShJEhMOKyG/4g1+rhs+u1hydFbZudDRNqzgwUCAwEAATANBgkqhkiG9w0BAQsFAAOCAQEAgZ+AnyqlSu6Wz19FMV6qslr8",
        "W/18z5Edi58dR4lDhSITmqkO2Upf6VS+SOTVWE7glx6VkWcyq0XhDHRTbo9mj1f/KocPRzlOALQHGFj2+F6WAEJknFWT+L9+OaRKxCCxySe05OY2A//Tn+BBzVrC9AqZ6DSYrxOzED9oVZTBXTz/ij3TDD6rapc6srUk",
        "93Au9d8aVJI5XhWhqeupZpbcOSUxDH13XduDprWSjKbVGuDsw9UHL7cTXiAwBnmOsjN6Tm94/iJO92PAM0iRjIhIy+mw+iFB7qZxOk4wcZMHX3IxWsvMZAbUpHFnM885ZiUGbIVEaCZmNWXG2Ye9Fgn5+A=="
    );
    const RSA_2048_SIG: &str = "K3ypw7yiAbq553Efw+5vdIBteL4qPCFfa9kW5NM2LgkPkzkI2WN+FAqq2Sp17pyAGZsDmFnzY4x22baSzd0D6eyuCvU/eeyyq9x7u6lDF2ATY3IBP9PKKEgCvTm+OSfJDapT7R6huvUiBPB6kaKaJeAQlSN6T1C62Yxml7ScboIDpGUNWRna02WVKh0DhaUR7I0USpqOvMPNXGA9GNqc8OpCZQ2dAcOGE+NLwOegwPrLEYtf9+VIzISfQc6EkbyrFLCTxYizjlka8C25cCqcvuhiDgefVnwMH4XF12SuMluSG/ZsQYHFVRYZEpQlloP3qI88Dw9BvyIovW6iwvqQGQ==";
    const RSA_2048_EMPTY_SIG: &str = "iWJ/Ird13zy6ls3iQFCdDFc/CINe5nhDn53Ttzf/3IjaWPyw9sbeXXnYkHj0YV9CfupCz4yYRamoH8j4xeiiYF4e4Wd5FFABBLAxBg/hU0wSvJuS7T5PABz/55T5qLZWzZBXijYWbCxGJMkjyIVMf72GZk26hMQyr3/5nuTKGSIuaYS3gDNEGblqay0vOHCmXul0YJVdqJ0/2VoGg+Gjaby+mERzVztwgYOvoDc2ZNl0iM76V7DThb6n6sE/H6Y74lLtJpf9vYZFiSPOiA9wVyYNaYo5h0uebOpv1cvvydX9pLfZmxQV3ZVOCltQ1GCFkAPCxgzj/7kJdUGekOMV6w==";

    const RSA_4096_CERT: &str = concat!(
        "MIIFHjCCAwagAwIBAgIUQrfzG/8MwvdFd1QDYpcyHQDvj4UwDQYJKoZIhvcNAQELBQAwLzEUMBIGA1UECgwLRml4dHVyZVRlYW0xFzAVBgNVBAMMDkZpeHR1cmVSU0E0MDk2MB4XDTI2MTIyNTAzNTI0N1oXDTM2MTIy",
        "MjAzNTI0N1owLzEUMBIGA1UECgwLRml4dHVyZVRlYW0xFzAVBgNVBAMMDkZpeHR1cmVSU0E0MDk2MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAi+kZ3vAbcRMUed6TrDsMnTwtVOQq7rovmn1pPEPZX/6e",
        "BLapHPKOqEM7HYsfyBFJd3luxxCKGYHXLzDvSU1tsKjwdlQBsp/NMUA/eXx0fKP6z2p8rMXcLIqNLJTn5VUs8SSUWYd9AQw0ns4mNhPuPtEaE+xgO5nP0TGk7NHBI+fXczCE973OKkEOnUC3S+G4m50mMMOqBfgqOOXBq",
        "znjRzqPvJ9QGrwHxCxmtzShBLrXaJedrgOXdOO3beyo1lmmgqs4YFqJfsPmkFNO47hqHYMGZvojXVFexIjhuGBQ/gzeMvoiGUWUiLkXIU191s0sYk9dyuv4roPAkBC77SjTHBSBUufzeXT51mb6FgSICA19zLwObfwsh",
        "8cNkGLjYa7+xoKnCgdCxlT9KQayuYkSm6daP0I2Do08KOLIDyVCjePAbDg1r6cg/MoTSOUpUg0JYoCBALrgaNU0V8GPtytuoeifo+CSt3XJGSpHoZkZbPTOcKZXwvN0pYURjFb5o+zWdFu76eoHId7M4meVKEqGAk2ip",
        "3NJZrcahG3O808u1FaRRCZkLm37iWaqUXczDYcLascRAHj9I+fPyQaEu7A/baGl4wlkcbKM7dNN/VUSkFts36cbKlv8tj88GSwsfnEleLHnHIg7PRjabxzX6n+zIE8+b8j95P8lLG94m17ESvsCAwEAAaMyMDAwHQYD",
        "VR0OBBYEFCrdrs47ofO0Af9MVOjB2sPMj18OMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQELBQADggIBAIhnal3XvOJKWbLwcumwvhhS1cKiQnPTMcK9xOiOiLWEhI3u2ORYwyU/mwHa73KVla4/TANdELxXRpJ6",
        "QemhZs8ySINiZw2DNzRFVGr6ANKtOdnOBFrzYaK6kf8Y+3Jo25JCcWEPq6wE4q8gXIpHn3Y6Xj8ynjFlXAM0VEdXc+u/r2dYmTOBGYNnWAkByrBR4L+VYrovOH0UEs39UoO32/bzndZg0ycR0Xkooir7CbnGTNWJKFjbd",
        "CbCyivKrZqI4T9AsqjPIuvPOJ0c1TawHdJqC0upmwXaLEqzmYRYqShIZ9FXhw3D6t80ChFJSVNthlI91uPAjdyavVdlY9S+mkLINfbBZZWwrkagMhcgin9VqT3j02zV6uoFIhRhlk8yfZPwBfz7DocnOPSAm3BmT0mq/+",
        "9JL5bYInw5qZT8q2JwAKg+bOtibPWP2O9Rt+jTy4yLvJepcHTXH3Tq7Z0bhYr09m5axlOoYklJzuLJypmr82oAdxbs4HT48gW8XoDZWf43hghyBLNhi311RoFEkycnCqkgfLqXQI7CisuuGJSrSKxanJ3hEb333m9fruf",
        "WwtH06PW1MQUmPuefxeeO2MD5Ev3Hbuv3uHJOEax+M7kxZZXEL7eUyYS99F2VNDUo46QmwE0wkQ5bgGtQvCWJCMTN08RY6JLNu2vYc6QagdvU"
    );
    const RSA_4096_SIG: &str = "hOlxELoPIPglCWEEYvKS8/2dz0MIjg/j18TL0WcW/2oRIdtgV6Gediqi5P19R58Hkc6DQyNUPLtUPsFr4PU3nOaVYdMKZbIypmxvvwfW2bBcn0VX6FlUFGrkSz8yiB81q3HYqPLncLpEuikFvYOUuHmsdBJn+AbjfBGuTUR5BUIoqQE4PlG+zReMiIV/MOTze9tDkJAHrWsABBz2SKrmwBVvahCo9u3218pM2YIRhNgkQWC6RpAXB1O0yPclJq+Xl3WR//UmwRRt1RLVZ6rxE78fMP1ULN7OGf4NRPOdYyE7xeE3rzGDZBquO4bfXH4hMjjJ1yvp8wypmilIjrfUDm5M5Jn86nxHapasKi32qpyf9ipCWT7FMMxCdaUskLahsM3+iPt7L6wBRpqwchlrvnS6pW2MVGWk6jzcCWvWORljT0gppdeptG+ZlM9SX/Avsl25ncfi1ljVZGHfOjdvuGaSLWKRzAx9izMNCUC4uLSBOvqDlAUePDC4hcT1T2FupkCam2kj9gGarrUA74eX72xoZJflaYfCyuAof6co8Xs12jhKbGf5aglcD8aazDmPvszYfdzUyEUeO2ild69Ll45D1wFQBasi0gHt1jPAxN4FyKAACWTlcbmc2+IbHqG+OyxHsw30/lFTW4opG74k3S53T4AmqSXDoh0R9c06Uq8=";

    fn b64(text: &str) -> Vec<u8> {
        STANDARD.decode(text).unwrap()
    }

    fn call(algorithm: i32, sig: &[u8], msg: &[u8], cert: &[u8]) -> bool {
        unsafe { pc_verify_x509_signature(algorithm, sig.as_ptr(), sig.len(), msg.as_ptr(), msg.len(), cert.as_ptr(), cert.len()) }
    }

    fn der_sig(r: &[u8], s: &[u8]) -> Vec<u8> {
        fn enc_int(v: &[u8]) -> Vec<u8> {
            let mut body = Vec::new();
            if v[0] & 0x80 != 0 {
                body.push(0);
            }
            body.extend_from_slice(v);
            let mut out = vec![0x02, body.len() as u8];
            out.extend_from_slice(&body);
            out
        }
        let mut body = enc_int(r);
        body.extend_from_slice(&enc_int(s));
        let mut out = if body.len() < 0x80 {
            vec![0x30, body.len() as u8]
        } else {
            vec![0x30, 0x81, body.len() as u8]
        };
        out.extend_from_slice(&body);
        out
    }

    #[test]
    fn verifies_openssl_ecdsa_and_rsa_vectors_and_rejects_tampering() {
        let message = b"message";
        let tampered = b"massage";

        let p256_cert = b64(ECDSA_P256_CERT);
        let p256_sig = b64(ECDSA_P256_SIG);
        assert!(call(ALGORITHM_ECDSA_SHA256, &p256_sig, message, &p256_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &p256_sig, message, &p256_cert));
        assert!(!call(99, &p256_sig, message, &p256_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p256_sig, tampered, &p256_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &[], message, &p256_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p256_sig, message, &[1]));
        let mut trailing_sig = p256_sig.clone();
        trailing_sig.push(0);
        assert!(!call(ALGORITHM_ECDSA_SHA256, &trailing_sig, message, &p256_cert));
        let mut trailing_cert = p256_cert.clone();
        trailing_cert.push(0);
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p256_sig, message, &trailing_cert));
        let mut flipped_p256 = p256_sig.clone();
        *flipped_p256.last_mut().unwrap() ^= 0x01;
        assert!(!call(ALGORITHM_ECDSA_SHA256, &flipped_p256, message, &p256_cert));

        let p384_cert = b64(ECDSA_P384_CERT);
        let p384_sig = b64(ECDSA_P384_SIG);
        assert!(call(ALGORITHM_ECDSA_SHA256, &p384_sig, message, &p384_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p384_sig, tampered, &p384_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p384_sig, message, &p256_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &p384_sig, message, &p384_cert));

        let p521_cert = b64(ECDSA_P521_CERT);
        let p521_sig = b64(ECDSA_P521_SIG);
        assert!(call(ALGORITHM_ECDSA_SHA256, &p521_sig, message, &p521_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p521_sig, tampered, &p521_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p521_sig, message, &p384_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &p521_sig, message, &p521_cert));

        let rsa512_cert = b64(RSA_512_CERT);
        let rsa512_sig = b64(RSA_512_SIG);
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa512_sig, message, &rsa512_cert));

        let rsa2048_cert = b64(RSA_2048_CERT);
        let rsa2048_sig = b64(RSA_2048_SIG);
        let rsa2048_empty_sig = b64(RSA_2048_EMPTY_SIG);
        assert!(call(ALGORITHM_RSA_SHA256, &rsa2048_sig, message, &rsa2048_cert));
        assert!(call(ALGORITHM_RSA_SHA256, &rsa2048_empty_sig, &[], &rsa2048_cert));
        assert!(unsafe {
            pc_verify_x509_signature(
                ALGORITHM_RSA_SHA256,
                rsa2048_empty_sig.as_ptr(),
                rsa2048_empty_sig.len(),
                std::ptr::null(),
                0,
                rsa2048_cert.as_ptr(),
                rsa2048_cert.len(),
            )
        });
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa2048_sig, tampered, &rsa2048_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &rsa2048_sig, message, &rsa2048_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa2048_sig, message, &p256_cert));
        let mut trailing_rsa_cert = rsa2048_cert.clone();
        trailing_rsa_cert.push(0);
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa2048_sig, message, &trailing_rsa_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa2048_sig[..rsa2048_sig.len() - 1], message, &rsa2048_cert));
        let mut flipped_rsa = rsa2048_sig.clone();
        flipped_rsa[0] ^= 0x80;
        assert!(!call(ALGORITHM_RSA_SHA256, &flipped_rsa, message, &rsa2048_cert));

        let rsa4096_cert = b64(RSA_4096_CERT);
        let rsa4096_sig = b64(RSA_4096_SIG);
        assert!(call(ALGORITHM_RSA_SHA256, &rsa4096_sig, message, &rsa4096_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa4096_sig, tampered, &rsa4096_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa4096_sig, message, &rsa2048_cert));
    }

    #[test]
    fn rejects_malformed_non_canonical_off_curve_and_oversized_inputs() {
        let message = b"message";
        let p256_cert = b64(ECDSA_P256_CERT);
        let p256_sig = b64(ECDSA_P256_SIG);

        let non_canonical: &[&[u8]] = &[
            &[],
            &[0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01],
            &[0x31, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02],
            &[0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02, 0x00],
            &[0x30, 0x09, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02, 0x02, 0x01, 0x03],
            &[0x30, 0x06, 0x02, 0x01, 0x80, 0x02, 0x01, 0x02],
            &[0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0xff],
            &[0x30, 0x07, 0x02, 0x02, 0x00, 0x01, 0x02, 0x01, 0x02],
            &[0x30, 0x06, 0x02, 0x01, 0x00, 0x02, 0x01, 0x02],
            &[0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x00],
            &[0x30, 0x80, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02],
            &[0x30, 0x81, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x02],
            &[0x30, 0x06, 0x03, 0x01, 0x01, 0x02, 0x01, 0x02],
            &[0x30, 0x05, 0x02, 0x00, 0x02, 0x01, 0x02],
        ];
        for candidate in non_canonical {
            assert!(!call(ALGORITHM_ECDSA_SHA256, candidate, message, &p256_cert));
        }

        let marker = [0x03u8, 0x42, 0x00, 0x04];
        let pos = p256_cert.windows(marker.len()).position(|w| w == marker).unwrap();
        let mut off_curve = p256_cert.clone();
        off_curve[pos + marker.len()] ^= 0x01;
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p256_sig, message, &off_curve));

        let mut nonzero_unused_bits = p256_cert.clone();
        nonzero_unused_bits[pos + 2] = 0x01;
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p256_sig, message, &nonzero_unused_bits));

        let mut malformed_point_tag = p256_cert.clone();
        malformed_point_tag[pos + 3] = 0x02;
        assert!(!call(ALGORITHM_ECDSA_SHA256, &p256_sig, message, &malformed_point_tag));

        let parsed = p256::ecdsa::Signature::from_der(&p256_sig).unwrap();
        let r_bytes = parsed.r().to_bytes();
        let s_bytes = parsed.s().to_bytes();
        let p256_order: [u8; 32] = [
            0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
            0xbc, 0xe6, 0xfa, 0xad, 0xa7, 0x17, 0x9e, 0x84, 0xf3, 0xb9, 0xca, 0xc2, 0xfc, 0x63, 0x25, 0x51,
        ];
        assert!(!call(ALGORITHM_ECDSA_SHA256, &der_sig(&p256_order, &s_bytes), message, &p256_cert));
        assert!(!call(ALGORITHM_ECDSA_SHA256, &der_sig(&r_bytes, &p256_order), message, &p256_cert));
        let mut wide_r = vec![0x01];
        wide_r.extend_from_slice(&r_bytes);
        assert!(!call(ALGORITHM_ECDSA_SHA256, &der_sig(&wide_r, &s_bytes), message, &p256_cert));

        let rsa2048_cert = b64(RSA_2048_CERT);
        let rsa2048_sig = b64(RSA_2048_SIG);
        assert!(!call(ALGORITHM_RSA_SHA256, &[0u8; 256], message, &rsa2048_cert));
        let mut one_sig = vec![0u8; 256];
        one_sig[255] = 1;
        assert!(!call(ALGORITHM_RSA_SHA256, &one_sig, message, &rsa2048_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &[0xffu8; 256], message, &rsa2048_cert));
        for cut in [1, 16, rsa2048_cert.len() / 2, rsa2048_cert.len() - 1] {
            assert!(!call(ALGORITHM_RSA_SHA256, &rsa2048_sig, message, &rsa2048_cert[..cut]));
        }

        assert!(!call(ALGORITHM_RSA_SHA256, &vec![1u8; MAX_SIGNATURE_BYTES + 1], message, &rsa2048_cert));
        assert!(!call(ALGORITHM_RSA_SHA256, &rsa2048_sig, message, &vec![0x30u8; MAX_CERTIFICATE_BYTES + 1]));

        unsafe {
            assert!(!pc_verify_x509_signature(ALGORITHM_RSA_SHA256, std::ptr::null(), 256, message.as_ptr(), message.len(), rsa2048_cert.as_ptr(), rsa2048_cert.len()));
            assert!(!pc_verify_x509_signature(ALGORITHM_RSA_SHA256, rsa2048_sig.as_ptr(), rsa2048_sig.len(), std::ptr::null(), 1, rsa2048_cert.as_ptr(), rsa2048_cert.len()));
            assert!(!pc_verify_x509_signature(ALGORITHM_RSA_SHA256, rsa2048_sig.as_ptr(), rsa2048_sig.len(), message.as_ptr(), message.len(), std::ptr::null(), rsa2048_cert.len()));
        }
    }
}

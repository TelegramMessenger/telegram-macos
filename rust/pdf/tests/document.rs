#![forbid(unsafe_code)]

mod support;

use std::cell::Cell;
use support::{BLACK, BLUE, Blocks, GREEN, RED, WHITE, base64_bytes, check, check_with_unpack, file, hex_bytes, sample};
use telegram_pdf::{Dict, Document, Unpack, budget::Budget};

const JPEG_FIXTURE: &str = "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQYEpRUk//2wBDAQ4ODhMREyYVFSZPNS01T09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT09PT0//wgARCAAQABADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAT/xAAVAQEBAAAAAAAAAAAAAAAAAAAEBf/aAAwDAQACEAMQAAABiB6//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABBQIf/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPwF//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPwF//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQAGPwIf/8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABPyEf/9oADAMBAAIAAwAAABD7/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAwEBPxB//8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAgBAgEBPxB//8QAFBABAAAAAAAAAAAAAAAAAAAAIP/aAAgBAQABPxAf/9k=";
const PERMISSIONS: &str = "JVBERi0xLjYKJb/3ov4KMSAwIG9iago8PCAvTWV0YWRhdGEgMTAgMCBSIC9QYWdlcyA0IDAgUiAvVHlwZSAvQ2F0YWxvZyA+PgplbmRvYmoKMiAwIG9iago8PCAvVHlwZSAvT2JqU3RtIC9MZW5ndGggMzA0IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9OIDcgL0ZpcnN0IDQwID4+CnN0cmVhbQrnyGEEa5HsQopeTYSWTgogGilXdKMV4PhlU1HycL742spUvJp3n0umuoQKagU70dgMdACoPkwceTtauTJ9/80a0W2EJm1zn/o5z/6Y3n6nOFA3TouEFD2e9V7O6vDWPg0zKhrQBoLNSkTV0RQrlndigl4pUcvOzQiv6GWj1a7jgnkDr27GoPuzlSgHEU5y+hrd6tv8bZsfYJKS2ukadAY2e04l442TZIgPfBo9COKDWeRmPiI/Ro4M73CKV/FTauMaf/5mcGp40CF8As9eiDkuo8milSwwTTz+XHQPLvdE/XjyLG5xu2EfTJO4ifUEx1d6p1Pl5I8IvLEYAKmTqKUP/c6D2wcPUhJcllrdecPt/JXyX5enpxmLm4wLngY8WCT0YTRvdjxwIsZEAougVqdHZW5kc3RyZWFtCmVuZG9iagoxMCAwIG9iago8PCAvU3VidHlwZSAvWE1MIC9UeXBlIC9NZXRhZGF0YSAvTGVuZ3RoIDU2MCAvRmlsdGVyIC9GbGF0ZURlY29kZSA+PgpzdHJlYW0Kk32YWdNuYOc0e17aIoxb3LWidVdH4J3BuisyAqKf6Usw2TnD7B/aYX8jrzou9d42krCnwBmejmdOKZplaDXN4s6n1quBy2Su88H9caMX3dm2oD4LuViXb0W4OE8wmNu+tUnnE6dn3VecwrQpBs73yoWa67HZIJFNFRYu2A1Tz/uC187NDw21rLoxblNzKTdA9RTKLjnZO4S6VO5X945PET4VtPPgoTv1ArVyVq4ZN/SR9xRVmyV0o8WtFNA5MTTzolIPQwcJpQd6/i8GI6J5wM6eLkvSYlJ2Eb/2Yc7QbTIzCx/yIygDsPGNUHoYBeHClcUcBcWX9DK3PZnUDaZM6lsLmww5YqMsd31IHnh5e5rFaYMCppHVM54QS8TzXG5zb175D8K24hb5mwEV5H1B5TILrJAtSMBlYFXVsU13LzvaI6ARejFA2e65+91gWscfnTgJY7vh88oEEFJ30yf5Zq9N/O9+BOJ1gcNBl9UQFdO4NDZW6hKtrtfuyO+j4qd6REp/0lxSIws4QWpaxiYBL+sUZy15QXBo3p0pXtRm+fJK8pMWfSr1AX/GLd9+86GP85J046H0boB8nJAnI7x4cCR6oOQnp22BJsfcYekuNKFCsVFSKBgGxkys0W6Qp/poVifnjKj5r01BhTlXqSygwX5j9NGVKYOAxej7EyPy9Volw6CeWwh0DfKinhfS3hXQb7uXCcp+Wc5uaBmEdAbzMMEpNpqhKK3gkqCmncar84plbmRzdHJlYW0KZW5kb2JqCjExIDAgb2JqCjw8IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9MZW5ndGggMTQ0ID4+CnN0cmVhbQpD92lHeJJUMicyiD1uBz7xGZbDwkRYcRqIs4p651eog/VewxAZihVh2MHcYkmOS7J1lq5AOXXlBw69vlYwcXwXkifv0jBsS7fK37LTqh46zrwB6iNfiE5LDOIge1s5mN2qe8u2xl0hmaT5wtBGNDSvRVML7GfLGV+UG21Hax2fRh1I0j8iut7gpa3T/+Oh1KdlbmRzdHJlYW0KZW5kb2JqCjEyIDAgb2JqCjw8IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9MZW5ndGggMTEyID4+CnN0cmVhbQrb/RBof75DwgHvfp7jgWlnxMYD8DyuMEAa9SbdReg9A1rEsjqAqKijqVCYXiBXQ7HOnwrVjerje/LBhBneL3jZylOpg/WRzxrL+UnTm24YrGQVJaP2q0oWVzTxr1RyGUNNnzLMEn2Xz5bBJHH4AeVNZW5kc3RyZWFtCmVuZG9iagoxMyAwIG9iago8PCAvQ0YgPDwgL1N0ZENGIDw8IC9BdXRoRXZlbnQgL0RvY09wZW4gL0NGTSAvQUVTVjIgL0xlbmd0aCAxNiA+PiA+PiAvRmlsdGVyIC9TdGFuZGFyZCAvTGVuZ3RoIDEyOCAvTyA8NTY2ZmE4NzNlZTMzYzc5N2NkM2I5MDRmZGFkZjgxNGFmYTM0ZGY5YTM4ZjZlZDQxYjk4NGUyYzZkYTJhYTZmNT4gL1AgLTIwNTYgL1IgNCAvU3RtRiAvU3RkQ0YgL1N0ckYgL1N0ZENGIC9VIDw2MDA3YTFkYjA1MTM4NzMwNDMzN2I2MWEyMzNmYWY0MTAxMjI0NTZhOTFiYWU1MTM0MjczYTZkYjEzNGM4N2M0PiAvViA0ID4+CmVuZG9iagoxNCAwIG9iago8PCAvVHlwZSAvWFJlZiAvTGVuZ3RoIDQ4IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9EZWNvZGVQYXJtcyA8PCAvQ29sdW1ucyA0IC9QcmVkaWN0b3IgMTIgPj4gL1cgWyAxIDIgMSBdIC9JbmZvIDMgMCBSIC9Sb290IDEgMCBSIC9TaXplIDE1IC9JRCBbPDdmYmM1NTFkN2FhYTBmZjVmODAzMDIwMTIxNmZlZTMzPjwwNzlkYTFjODMxOWRmYWE2YmMzYmE3ZmZmOTYxZmU2MD5dIC9FbmNyeXB0IDEzIDAgUiA+PgpzdHJlYW0KeJxjYgACJkYGfgYmBgYnEGsjiMXAiJv4z/j4FxMD8zSgOsYbIGIHiNBnAACbgQZhCmVuZHN0cmVhbQplbmRvYmoKc3RhcnR4cmVmCjE4NTAKJSVFT0YK";
const RC4: &str = "JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNwoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPEQ1QUYzQkI3MUE5RTY5OEQzMEU5RTM4OT4+Pj4+CmVuZG9iagoKMiAwIG9iago8PC9UeXBlL1BhZ2VzL0NvdW50IDEvS2lkc1s0IDAgUl0+PgplbmRvYmoKCjMgMCBvYmoKPDw+PgplbmRvYmoKCjQgMCBvYmoKPDwvVHlwZS9QYWdlL01lZGlhQm94WzAgMCAyMCAxMF0vUm90YXRlIDAvUmVzb3VyY2VzIDMgMCBSL1BhcmVudCAyIDAgUi9Db250ZW50c1s1IDAgUl0+PgplbmRvYmoKCjUgMCBvYmoKPDwvTGVuZ3RoIDMxPj4Kc3RyZWFtCqBa9Y1Ids15UnurqW0O6dJQQTNYV7K4TOT8DbUG+eAKZW5kc3RyZWFtCmVuZG9iagoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDQyIDAwMDAwIG4gCjAwMDAwMDAxMzIgMDAwMDAgbiAKMDAwMDAwMDE4NCAwMDAwMCBuIAowMDAwMDAwMjA1IDAwMDAwIG4gCjAwMDAwMDAzMTAgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFIvSURbPDE3M0MxOEMzOEZDMjg0QzI4M0MyODUzRkMzODIyMkMyPjxDNkQ4MDAzQ0ExMTQ0QUFERTk4NTgwRkQzMzlGODNFRj5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiAzL1YgMi9MZW5ndGggMTI4L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvTzw1NjZGQTg3M0VFMzNDNzk3Q0QzQjkwNEZEQURGODE0QUZBMzRERjlBMzhGNkVENDFCOTg0RTJDNkRBMkFBNkY1Pi9VPERBMTQwQTk1RjUwNjZGOTRGMDVGRTMwNDlCMzNBQ0I4MjhCRjRFNUU0RTc1OEE0MTY0MDA0RTU2RkZGQTAxMDg+Pj4+PgpzdGFydHhyZWYKMzkwCiUlRU9GCg==";
const AES: &str = "JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNwoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPEY1RjdBODU2NUUwNzA4ODIzRDJCMjA4MUQ0RDM2NEIyNTU0QTY3NTcwNzYwQkMyMzQ3QTk2OUQyRTZFNkI3OEY+Pj4+PgplbmRvYmoKCjIgMCBvYmoKPDwvVHlwZS9QYWdlcy9Db3VudCAxL0tpZHNbNCAwIFJdPj4KZW5kb2JqCgozIDAgb2JqCjw8Pj4KZW5kb2JqCgo0IDAgb2JqCjw8L1R5cGUvUGFnZS9NZWRpYUJveFswIDAgMjAgMTBdL1JvdGF0ZSAwL1Jlc291cmNlcyAzIDAgUi9QYXJlbnQgMiAwIFIvQ29udGVudHNbNSAwIFJdPj4KZW5kb2JqCgo1IDAgb2JqCjw8L0xlbmd0aCA0OD4+CnN0cmVhbQp/BRpJsibxAHF+HL5nxtfatcaFAoDDRmf9pPu8ZVcflA3N2sea9jwVGO7MFJJb6gIKZW5kc3RyZWFtCmVuZG9iagoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDQyIDAwMDAwIG4gCjAwMDAwMDAxNzIgMDAwMDAgbiAKMDAwMDAwMDIyNCAwMDAwMCBuIAowMDAwMDAwMjQ1IDAwMDAwIG4gCjAwMDAwMDAzNTAgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA2L1Jvb3QgMSAwIFIvSURbPDBEQzM4MUMzOEZDMkEzQzNBRjNDQzNCN0MzOUFDMzk1PjxCNjc3Q0Q5RDk5QTFBQzgxNEM4RjVBRTEzRDlCRTJEQT5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiA2L1YgNS9MZW5ndGggMjU2L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvU3RtRi9TdGRDRi9TdHJGL1N0ZENGL0NGPDwvU3RkQ0Y8PC9BdXRoRXZlbnQvRG9jT3Blbi9DRk0vQUVTVjMvTGVuZ3RoIDMyPj4+Pi9PPDAzNzhBNzIzMDUxRjA5MTIzMEVDOUE5REQ1QzFDNjA5NjJCMDQ1NzQ3REUxMjQ1OEI4NUZDMUQ3MDc0NEU2OTdGNDk2OTBGQzQ5MTBFRkIxOUQ3RkE2RUVDOERFNjc3MT4vVTxBRThGRURGQkM1QjM0MzE1NENCMTREMkMyQ0M5MEE3NEUzMEREQTA2QjQ3NjJCMzFEMDU2MjRENjlGOTI3NjA5RkY3MUE1QTEyNTE1MzNGQjU3NDFFQTRDMTk2QkE1MDU+L09FPDg2NTg0MTk1RkQ3RkU0NkY4MUUyMjEwMUVFRjA0QjNGRTY2QUQ5OEM2OUJBMTY4MzFCOEM4NjgyOEI2QzE5Mjc+L1VFPENGQTU0MTRFOURBOTk1N0U4MEQ3OUJBNUZCRDgzNDNDMDFGODk3MTNGMUQ0MzkxQkQzOEQ4QzE4NDQwQjY0ODA+L1Blcm1zPDAxRDBDMkMwMDQzNzkxMUQzOTQyRjY4ODY0Q0RCOUVFPj4+Pj4Kc3RhcnR4cmVmCjQ0NwolJUVPRgo=";

struct PermissionsUnpack {
    entries: Vec<(Vec<u8>, Vec<u8>)>,
}

impl PermissionsUnpack {
    fn new() -> Self {
        Self {
            entries: vec![
                (
                    hex_bytes("789c636200022646067e0626060627106b2388c5c0889bf8cff8f8171303f334a03ac61b20620788d06700009b810661"),
                    hex_bytes("02000000000201000f000200004200020100b10002000000010200000001020000000102000000010200000001020000000102ff01e3fa0200039600020001d800020001b8000200012f00"),
                ),
                (
                    hex_bytes(concat!(
                        "789ca591314fc3301484777ec56db44bfdec34498baa0ca56a91a0525498400c2679824828ae6207957fcf73a0a212034365cb8bbfbb776727204ca1758e143acb9121a11439928c304392679823d5d38bc502eaba631b1ad7ae6c608c5657864ca68d99e93431448f4497b2c7505b57ff87949dabfb8a3b8c36e51d366fce075f75cd3e40d384cc448f5114df435ddf0618a8dba6f6789298849d448be733d4c3e79ec5cebeb2ff55b481dbe0a5d540a92dd78d5dba83a849563a4f319b9aa82e6d27a43cc0c0edd8bbbeabc429daacc5461e62b891b8d53d073150e56a2d53f910445f1422722176a5d328c7244beb79b05137fcfec1a1a92cd47dff120632f2fa281bb01fd92e7e439cfba79039bbd0fcac42a7c9be00292596ce"
                    )),
                    b"3 0 4 117 5 167 6 305 7 360 8 376 9 514\n<< /CreationDate (D:20261228153200Z00'00') /ModDate (D:20261228153200Z00'00') /Producer (GPL Ghostscript 10.02.1) >>\n<< /Count 2 /Kids [ 5 0 R 8 0 R ] /Type /Pages >>\n<< /Contents 11 0 R /MediaBox [ 0 0 595 842 ] /Parent 4 0 R /Resources << /Font 7 0 R /ProcSet [ /PDF /Text ] >> /Rotate 0 /Type /Page >>\n<< /BaseFont /Helvetica /Subtype /Type1 /Type /Font >>\n<< /R7 6 0 R >>\n<< /Contents 12 0 R /MediaBox [ 0 0 595 842 ] /Parent 4 0 R /Resources << /Font 9 0 R /ProcSet [ /PDF /Text ] >> /Rotate 0 /Type /Page >>\n<< /R7 6 0 R >>\n".to_vec(),
                ),
                (
                    hex_bytes("789c2d4d410ec2300cbbe7153ec205dc1675e48ac40336f50368ea26212a58350efc9e14a648b6e5c4f1021e1cd866e3b10831cb22eee762a3b1e092e43874f0116992ffb143243a12a9c8ae7fdfea9aebe38321bf9e75dda7bb5c93f462af49ead93a82aad29b5032a8439d255afc647b8406be41cd982cf7055faa2228"),
                    b"q 0.1 0 0 0.1 0 0 cm\n0 g\nq\n10 0 0 10 0 0 cm BT\n/R7 26 Tf\n1 0 0 1 60 700 Tm\n(Quarterly Report)Tj\nET\nQ\n0.100098 0.399902 0.900391 rg\n600 4000 3000 2000 re f\nQ\n".to_vec(),
                ),
                (
                    hex_bytes("789c2b5430d03354300041289d9ccb65a090ce55c8650816558052c9b90a4e215cfa41e60a46660a21695c10c5860a66060ae606060a21b95c1ac1a9c9f979290a0189e9a99a21595cae215c81400800cac614f1"),
                    b"q 0.1 0 0 0.1 0 0 cm\n0 g\nq\n10 0 0 10 0 0 cm BT\n/R7 26 Tf\n1 0 0 1 60 700 Tm\n(Second Page)Tj\nET\nQ\nQ\n".to_vec(),
                ),
            ],
        }
    }
}

impl Unpack for PermissionsUnpack {
    fn unpack(&self, filter: &str, input: &[u8], _: &Dict<'_>, limit: usize, _: &mut Budget<'_>) -> Option<Vec<u8>> {
        if !matches!(filter, "FlateDecode" | "Fl") {
            return None;
        }
        self.entries.iter().find_map(|(packed, plain)| (input == packed.as_slice() && plain.len() <= limit).then(|| plain.clone()))
    }
}

#[test]
fn pages_have_their_size_and_are_turned() {
    let content = "1 0 0 rg 0 0 10 5 re f";
    check(&sample(content), &[(5, 17, RED), (5, 12, WHITE), (20, 17, WHITE)], 3);
    let turned = file(content, "", "/Rotate 90", &[], 40, 20, "");
    let mut document = Document::open(&turned, &Blocks).expect("turned");
    assert_eq!(document.page_count(), 1);
    assert_eq!(document.size(0), Some((20., 40.)));
    assert!(document.size(1).is_none());
    assert!(document.pixels(1, 10, 10).is_none());
    assert!(document.pixels(0, 0, 10).is_none());
    assert!(document.pixels(0, 1 << 20, 1 << 20).is_none());
    check(&turned, &[(2, 5, RED), (8, 5, WHITE), (2, 20, WHITE)], 3);
    check(&file(content, "", "/Rotate 180", &[], 40, 20, ""), &[(35, 2, RED), (5, 17, WHITE)], 3);
    check(&file(content, "", "/Rotate -90", &[], 40, 20, ""), &[(17, 35, RED), (2, 5, WHITE)], 3);
    check(&file(content, "", "/CropBox[5 0 40 20]", &[], 40, 20, ""), &[(2, 17, RED), (7, 17, WHITE)], 3);
    let large = file(content, "", "/UserUnit 2", &[], 40, 20, "");
    assert_eq!(Document::open(&large, &Blocks).unwrap().size(0), Some((80., 40.)));
    check(&large, &[(18, 32, RED), (18, 28, WHITE), (22, 32, WHITE)], 3);
}

#[test]
fn paths_are_filled_stroked_dashed_and_clipped() {
    check(&sample("0 0 1 RG 4 w 0 10 m 40 10 l S"), &[(20, 10, BLUE), (20, 6, WHITE)], 3);
    check(&sample("0 0 1 RG 4 w [10 10] 0 d 0 10 m 40 10 l S"), &[(5, 10, BLUE), (15, 10, WHITE), (25, 10, BLUE)], 3);
    check(
        &sample("q 0 0 10 20 re W n 1 0 0 rg 0 0 40 20 re f Q 0 1 0 rg 30 0 10 20 re f"),
        &[(5, 10, RED), (15, 10, WHITE), (35, 10, GREEN)],
        3,
    );
    check(&sample("0 0 40 20 re 10 5 20 10 re f*"), &[(2, 2, BLACK), (20, 10, WHITE)], 3);
    check(&sample("1 0 0 rg 0 10.2 40 0 re f"), &[(20, 9, RED), (20, 11, WHITE)], 3);
    check(&sample("0 1 1 0 k 0 0 20 20 re f .5 g 20 0 20 20 re f"), &[(5, 5, [237, 28, 36, 255]), (30, 5, [128, 128, 128, 255])], 3);
}

#[test]
fn images_use_their_colors_masks_and_filters() {
    let check_image = |objects: &[(&str, Option<&[u8]>)], points: &[(usize, usize, [u8; 4])], tolerance: i16| {
        check(&file("1 0 0 rg 40 0 0 20 0 0 cm /I Do", "/XObject<</I 5 0 R>>", "", objects, 40, 20, ""), points, tolerance);
    };
    check_image(
        &[("<</Type/XObject/Subtype/Image/Width 2/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8>>", Some(&[0, 0, 255, 0, 255, 0]))],
        &[(5, 10, BLUE), (35, 10, GREEN)],
        3,
    );
    check_image(
        &[("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 16/Decode[0 257 0 257 0 257]>>", Some(&[0, 0, 0, 0, 0, 0, 0, 255, 0, 255, 0, 255]))],
        &[(5, 10, BLACK), (35, 10, WHITE)],
        3,
    );
    check_image(
        &[("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceCMYK/BitsPerComponent 16>>", Some(&[255; 8]))],
        &[(20, 10, [7, 7, 7, 255])],
        3,
    );
    check_image(
        &[("<</Subtype/Image/Width 4/Height 1/ColorSpace[/Indexed/DeviceRGB 1<FF00000000FF>]/BitsPerComponent 1>>", Some(&[0x50]))],
        &[(5, 10, RED), (15, 10, BLUE), (25, 10, RED), (35, 10, BLUE)],
        3,
    );
    check_image(
        &[("<</Subtype/Image/ImageMask true/Width 4/Height 1/BitsPerComponent 1>>", Some(&[0x50]))],
        &[(5, 10, RED), (15, 10, WHITE)],
        3,
    );
    check_image(
        &[
            ("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/SMask 6 0 R>>", Some(&[0])),
            ("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8>>", Some(&[255, 0])),
        ],
        &[(5, 10, BLACK), (35, 10, WHITE)],
        3,
    );
    check_image(
        &[
            ("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceRGB/BitsPerComponent 8/SMask 6 0 R>>", Some(&[128, 0, 0])),
            ("<</Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Matte[0 0 0]>>", Some(&[128])),
        ],
        &[(20, 10, [255, 127, 127, 255])],
        3,
    );
    check_image(
        &[("<</Subtype/Image/Width 2/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8/Mask[0 10]>>", Some(&[0, 128]))],
        &[(5, 10, WHITE), (35, 10, [128, 128, 128, 255])],
        3,
    );
    check_image(
        &[("<</Subtype/Image/Width 2/Height 2/ColorSpace/DeviceGray/BitsPerComponent 8/Filter[/ASCIIHexDecode/RunLengthDecode]>>", Some(b"FF00 FFFF 80>"))],
        &[(5, 5, BLACK), (35, 15, WHITE)],
        3,
    );
    check_image(
        &[("<</Subtype/Image/Width 16/Height 4/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/CCITTFaxDecode/DecodeParms<</K -1/Columns 16/Rows 4/BlackIs1 true>>>>", Some(&[0x26, 0xA2, 0xFF, 0xE0, 0x02, 0x00, 0x20]))],
        &[(5, 10, WHITE), (35, 10, BLACK)],
        3,
    );
    let jpeg = base64_bytes(JPEG_FIXTURE);
    check_image(
        &[("<</Subtype/Image/Width 16/Height 16/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode>>", Some(&jpeg))],
        &[(20, 10, [200, 40, 40, 255])],
        6,
    );
    check(&sample("40 0 0 20 0 0 cm BI /W 2 /H 1 /CS /G /BPC 8 /F /AHx ID 00FF> EI"), &[(5, 10, BLACK), (35, 10, WHITE)], 3);
}

#[test]
fn bilevel_scans_are_drawn() {
    let arithmetic = "000000003000010000001300000008000000080000000000000000000000000000012600010000002400000008000000080000000000000000000003fffdff02fefefefec7f7a752fcc993ffac";
    let words = "000000003000010000001300000008000000080000000000000000000000000000010000010000001800010000000200000002e9c5f800f88888e88888888f008000000002062001010000002e00000008000000080000000000000000000011000000000002010000000000000000000000000000000000000340";
    let pictures = [
        (arithmetic, "######## ##...... ##...... ######.. ##...... ##...... ##...... ........"),
        (words, "#####... #...#... #...#... ###.#... #...#... #...#... #...#... #...####"),
    ];
    for (scan, picture) in pictures {
        let points: Vec<_> = picture
            .split(' ')
            .enumerate()
            .flat_map(|(y, row)| row.bytes().enumerate().map(move |(x, c)| (x, y, if c == b'#' { BLACK } else { WHITE })))
            .collect();
        let bytes = hex_bytes(scan);
        let image = [("<</Subtype/Image/Width 8/Height 8/ColorSpace/DeviceGray/BitsPerComponent 1/Filter/JBIG2Decode>>", Some(bytes.as_slice()))];
        check(&file("8 0 0 8 0 0 cm /I Do", "/XObject<</I 5 0 R>>", "", &image, 8, 8, ""), &points, 3);
    }
}

#[test]
fn blend_modes_preserve_rgb_with_half_opacity() {
    let content = ".2 .4 .8 rg 0 0 40 20 re f /G gs 1 .5 0 rg 0 0 20 20 re f";
    let cases = [
        ("Hue", [105, 93, 105, 255]),
        ("Saturation", [40, 103, 230, 255]),
        ("Color", [108, 92, 102, 255]),
        ("Luminosity", [79, 129, 230, 255]),
        ("SoftLight", [83, 102, 184, 255]),
        ("ColorDodge", [153, 153, 204, 255]),
        ("ColorBurn", [51, 51, 102, 255]),
    ];
    for (name, pixel) in cases {
        let data = file(content, &format!("/ExtGState<</G<</ca .5/BM/{name}>>>>"), "", &[], 40, 20, "");
        check(&data, &[(5, 10, pixel), (30, 10, [51, 102, 204, 255])], 0);
    }
}

#[test]
fn gradients_patterns_forms_and_transparency() {
    let line = "/Shading<</S<</ShadingType 2/ColorSpace/DeviceRGB/Coords[0 0 40 0]/Function<</FunctionType 2/Domain[0 1]/C0[1 0 0]/C1[0 0 1]/N 1>>>>>>";
    check(&file("/S sh", line, "", &[], 40, 20, ""), &[(0, 10, RED), (20, 10, [127, 0, 128, 255]), (39, 10, BLUE)], 6);
    let rings = "/Pattern<</P<</PatternType 2/Shading<</ShadingType 3/ColorSpace/DeviceGray/Coords[20 10 0 20 10 8]/Function<</FunctionType 2/Domain[0 1]/C0[0]/C1[0]/N 1>>>>>>>>";
    check(&file("/Pattern cs /P scn 0 0 40 20 re f", rings, "", &[], 40, 20, ""), &[(20, 10, BLACK), (2, 10, WHITE)], 3);
    let tiles = [("<</PatternType 1/PaintType 1/TilingType 1/BBox[0 0 10 10]/XStep 20/YStep 20/Resources<<>>>>", Some(b"0 1 0 rg 0 0 10 10 re f".as_slice()))];
    check(&file("/Pattern cs /P scn 0 0 40 20 re f", "/Pattern<</P 5 0 R>>", "", &tiles, 40, 20, ""), &[(5, 15, GREEN), (15, 15, WHITE), (25, 15, GREEN), (5, 5, WHITE)], 3);
    let form = [("<</Subtype/Form/BBox[0 0 10 10]/Matrix[1 0 0 1 20 0]/Group<</S/Transparency>>>>", Some(b"1 0 0 rg 0 0 40 20 re f 0 0 40 20 re f".as_slice()))];
    check(&file("/G gs /F Do", "/XObject<</F 5 0 R>>/ExtGState<</G<</ca .5>>>>", "", &form, 40, 20, ""), &[(25, 15, [255, 127, 127, 255]), (25, 5, WHITE), (5, 15, WHITE)], 3);
    check(
        &file("1 1 0 rg 0 0 40 20 re f /G gs 0 1 1 rg 0 0 20 20 re f", "/ExtGState<</G<</BM/Multiply>>>>", "", &[], 40, 20, ""),
        &[(5, 5, GREEN), (30, 5, [255, 255, 0, 255])],
        3,
    );
    let mask = [("<</Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency/CS/DeviceGray>>>>", Some(b"1 g 0 0 20 20 re f".as_slice()))];
    check(&file("/G gs 1 0 0 rg 0 0 40 20 re f", "/ExtGState<</G<</SMask<</S/Luminosity/G 5 0 R>>>>>>", "", &mask, 40, 20, ""), &[(5, 5, RED), (30, 5, WHITE)], 3);
}

#[test]
fn a_pattern_inside_a_soft_mask_is_placed_by_the_mask_form() {
    let gray = [(
        "<</Subtype/Form/BBox[0 0 400 200]/Group<</S/Transparency/CS/DeviceGray>>/Resources<</Pattern<</P<</PatternType 2/Matrix[10 0 0 10 0 0]/Shading<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 40 0]/Function<</FunctionType 2/Domain[0 1]/C0[1]/C1[0]/N 1>>>>>>>>>>>>",
        Some(b"/Pattern cs /P scn 0 0 400 200 re f".as_slice()),
    )];
    let data = file(
        ".1 0 0 .1 0 0 cm /G gs 1 0 0 rg 0 0 400 200 re f",
        "/ExtGState<</G<</SMask<</S/Luminosity/G 5 0 R>>>>>>",
        "",
        &gray,
        40,
        20,
        "",
    );
    check(&data, &[(0, 10, [255, 3, 3, 255]), (20, 10, [255, 131, 131, 255]), (39, 10, [255, 252, 252, 255])], 3);
}

#[test]
fn latin_widths_of_a_unicode_cmap_are_listed_by_character_id() {
    for (name, ordering, second) in [("UniGB-UCS2-H", "GB1", "0042"), ("UniJIS-UCS2-H", "Japan1", "005C")] {
        let font = format!(
            "<</Type/Font/Subtype/Type0/BaseFont/A/Encoding/{name}/DescendantFonts[<</Subtype/CIDFontType0/BaseFont/A/CIDSystemInfo<</Ordering({ordering})>>/DW 1000/W[34[200 200]97[200]]>>]>>"
        );
        let text = format!("BT /F 10 Tf <0041{second}> Tj ET");
        let data = file(&text, "/Font<</F 5 0 R>>", "", &[(font.as_str(), None)], 40, 20, "");
        check(&data, &[(1, 15, BLACK), (3, 15, BLACK), (6, 15, WHITE), (12, 15, WHITE)], 3);
    }
}

#[test]
fn text_is_drawn_and_read() {
    let fonts = "/Font<</F<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding/FirstChar 65/Widths[1000 1000 1000]>>>>";
    let data = file("1 0 0 rg BT /F 10 Tf 0 10 Td (AB) Tj 0 -10 Td [(A) -1000 (C)] TJ ET", fonts, "", &[], 40, 20, "");
    check(&data, &[(5, 5, RED), (15, 5, RED), (25, 5, WHITE), (5, 15, RED), (15, 15, WHITE), (25, 15, RED)], 3);
    let mut doc = Document::open(&data, &Blocks).unwrap();
    assert_eq!(doc.text(0).as_deref(), Some("AB\nA C"));
    assert!(doc.text(1).is_none());
    let map = b"/CIDInit /ProcSet findresource begin begincmap 1 begincodespacerange <0000> <FFFF> endcodespacerange 1 beginbfrange <0001> <0003> <0416> endbfrange endcmap";
    let wide = [
        ("<</Type/Font/Subtype/Type0/BaseFont/A/Encoding/Identity-H/ToUnicode 6 0 R/DescendantFonts[<</Subtype/CIDFontType2/BaseFont/A/CIDSystemInfo<<>>/DW 1000>>]>>", None),
        ("<<>>", Some(map.as_slice())),
    ];
    let other = file("BT /F 10 Tf <000100020003> Tj ET", "/Font<</F 5 0 R>>", "", &wide, 40, 20, "");
    check(&other, &[(5, 15, BLACK), (25, 15, BLACK), (35, 15, WHITE)], 3);
    assert_eq!(Document::open(&other, &Blocks).unwrap().text(0).as_deref(), Some("ЖЗИ"));
    let drawn = "/Font<</F<</Type/Font/Subtype/Type3/FontBBox[0 0 1 1]/FontMatrix[1 0 0 1 0 0]/FirstChar 97/Widths[1]/Encoding<</Differences[97/box]>>/CharProcs<</box 5 0 R>>>>>>";
    check(
        &file("0 0 1 rg BT /F 10 Tf (a) Tj ET", drawn, "", &[("<<>>", Some(b"1 0 0 0 1 1 d1 1 0 0 rg 0 0 1 1 re f".as_slice()))], 40, 20, ""),
        &[(5, 15, BLUE), (15, 15, WHITE)],
        3,
    );
}

#[test]
fn notes_and_hidden_layers() {
    let look = [("<</Subtype/Form/BBox[0 0 1 1]>>", Some(b"0 1 0 rg 0 0 1 1 re f".as_slice()))];
    check(
        &file("", "", "/Annots[<</Subtype/Stamp/Rect[0 0 20 20]/AP<</N 5 0 R>>>><</Subtype/Stamp/F 2/Rect[20 0 40 20]/AP<</N 5 0 R>>>>]", &look, 40, 20, ""),
        &[(10, 10, GREEN), (30, 10, WHITE)],
        3,
    );
    check(
        &file("", "", "/Annots[<</Subtype/Highlight/C[1 1 0]/Rect[0 0 20 20]/QuadPoints[0 20 20 20 0 0 20 0]>>]", &[], 40, 20, ""),
        &[(10, 10, [255, 255, 0, 255]), (30, 10, WHITE)],
        3,
    );
    let layered = file("/OC /A BDC 1 0 0 rg 0 0 40 20 re f EMC", "/Properties<</A 5 0 R>>", "", &[("<</Type/OCG/Name(A)>>", None)], 40, 20, "");
    check(&layered, &[(10, 10, RED)], 3);
    let hidden = String::from_utf8(layered)
        .unwrap()
        .replace("<</Type/Catalog/Pages 2 0 R>>", "<</Type/Catalog/Pages 2 0 R/OCProperties<</OCGs[5 0 R]/D<</OFF[5 0 R]>>>>>>")
        .into_bytes();
    check(&hidden, &[(10, 10, WHITE)], 3);
}

#[test]
fn packed_objects_are_read() {
    let mut data = b"%PDF-1.5\n".to_vec();
    let inner = [
        "<</Type/Catalog/Pages 2 0 R>>",
        "<</Type/Pages/Kids[3 0 R]/Count 1>>",
        "<</Type/Page/MediaBox[0 0 40 20]/Parent 2 0 R/Contents 4 0 R>>",
    ];
    let mut places = Vec::new();
    let mut header = String::new();
    let mut body = String::new();
    for (index, text) in inner.iter().enumerate() {
        header.push_str(&format!("{} {} ", index + 1, body.len()));
        body.push_str(text);
        body.push(' ');
    }
    for text in [
        "4 0 obj<</Length 24>>stream\n0 0 1 rg 0 0 40 20 re f \nendstream endobj\n".to_owned(),
        format!(
            "5 0 obj<</Type/ObjStm/N 3/First {}/Length {}>>stream\n{header}{body}\nendstream endobj\n",
            header.len(),
            header.len() + body.len()
        ),
    ] {
        places.push(data.len());
        data.extend_from_slice(text.as_bytes());
    }
    let start = data.len();
    let mut table = vec![0u8, 0, 0, 0];
    for index in 0..3u8 {
        table.extend([2, 0, 5, index]);
    }
    for place in places.into_iter().chain([start]) {
        table.extend([1, (place >> 8) as u8, (place & 255) as u8, 0]);
    }
    data.extend(format!("6 0 obj<</Type/XRef/Size 7/W[1 2 1]/Root 1 0 R/Length {}>>stream\n", table.len()).as_bytes());
    data.extend_from_slice(&table);
    data.extend(format!("\nendstream endobj\nstartxref\n{start}\n%%EOF").as_bytes());
    check(&data, &[(10, 10, BLUE)], 3);
}

#[test]
fn packed_objects_of_a_file_with_permissions_are_read() {
    let data = base64_bytes(PERMISSIONS);
    let unpack = PermissionsUnpack::new();
    check_with_unpack(&data, &unpack, &[(200, 342, [26, 102, 230, 255]), (500, 342, WHITE)], 3);
    let mut doc = Document::with_options(&data, &|| false, &unpack, &Blocks).unwrap();
    assert_eq!(doc.page_count(), 2);
    assert_eq!(doc.text(0).as_deref(), Some("Quarterly Report"));
    assert_eq!(doc.text(1).as_deref(), Some("Second Page"));
}

#[test]
fn files_locked_without_a_password_open() {
    for text in [RC4, AES] {
        check(&base64_bytes(text), &[(10, 5, BLUE)], 3);
    }
}

#[test]
fn a_file_with_only_its_attachments_locked_opens() {
    let zeros = "00".repeat(48);
    for (version, revision, method) in [(4, 4, "AESV2"), (5, 6, "AESV3")] {
        let trailer = format!(
            "/ID[<00><00>]/Encrypt<</Filter/Standard/V {version}/R {revision}/P -4/O<{zeros}>/U<{zeros}>/UE<{zeros}>/CF<</StdCF<</CFM/{method}/AuthEvent/EFOpen>>>>/StmF/Identity/StrF/Identity/EFF/StdCF>>"
        );
        let data = file("0 0 1 rg 0 0 40 20 re f", "", "", &[], 40, 20, &trailer);
        check(&data, &[(10, 10, BLUE)], 3);
        let locked = String::from_utf8(data).unwrap().replace("/StmF/Identity", "/StmF/StdCF");
        assert!(Document::open(locked.as_bytes(), &Blocks).is_none());
    }
}

#[test]
fn damaged_files_are_repaired_or_refused() {
    let good = sample("1 0 0 rg 0 0 40 20 re f");
    let text = String::from_utf8(good.clone()).unwrap();
    check(text.replace("startxref\n", "startxref\n9").as_bytes(), &[(10, 10, RED)], 3);
    check(text.split("xref\n0").next().unwrap().as_bytes(), &[(10, 10, RED)], 3);
    for bad in ["", "%PDF-1.4", "%PDF-1.4\nnot a page\n%%EOF", "GIF89a"] {
        assert!(Document::open(bad.as_bytes(), &Blocks).is_none());
    }
    let loops = [("<</Subtype/Form/BBox[0 0 40 20]/Resources<</XObject<</F 5 0 R>>>>>>", Some(b"/F Do /F Do 0 1 0 rg 0 0 40 20 re f".as_slice()))];
    check(&file("/F Do", "/XObject<</F 5 0 R>>", "", &loops, 40, 20, ""), &[(10, 10, GREEN)], 3);
    let objects = [("<</Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency>>>>", Some(b"0 1 0 rg 0 0 40 20 re f".as_slice()))];
    let rich = file(
        "q /G gs /F Do Q BT /T 9 Tf (AB) Tj ET 2 w [3 1] 0 d 0 0 m 9 9 30 9 40 0 c S",
        "/XObject<</F 5 0 R>>/ExtGState<</G<</ca .5/BM/Hue>>>>/Font<</T<</Subtype/Type1/BaseFont/Times>>>>",
        "",
        &objects,
        40,
        20,
        "",
    );
    let mut seed: u64 = 7;
    let mut next = |limit: usize| -> usize {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % limit
    };
    let rc4 = base64_bytes(RC4);
    for (source, count) in [(&good, 80), (&rich, 80), (&rc4, 20)] {
        for _ in 0..count {
            let mut bytes = source.clone();
            let edits = next(4);
            for _ in 0..=edits {
                let at = next(bytes.len());
                bytes[at] = next(256) as u8;
            }
            if next(5) == 0 {
                let drop_count = next(bytes.len());
                bytes.truncate(bytes.len() - drop_count);
            }
            let looks = Cell::new(0usize);
            let cancel = || {
                looks.set(looks.get() + 1);
                looks.get() > 3
            };
            if let Some(mut document) = Document::with_options(&bytes, &cancel, &(), &Blocks) {
                let _ = document.pixels(0, 20, 10);
                let _ = document.text(0);
            }
        }
    }
}

#[test]
fn a_page_found_without_the_tree_inherits_from_its_parents() {
    let form = "0 1 0 rg 0 0 40 20 re f";
    let bytes = format!(
        "%PDF-1.7\n1 0 obj<</Producer(x)>>endobj\n2 0 obj<</Type/Pages/MediaBox[0 0 40 20]/Resources<</XObject<</F 4 0 R>>>>>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/Contents 5 0 R>>endobj\n4 0 obj<</Subtype/Form/BBox[0 0 40 20]/Length {0}>>stream\n{form}\nendstream endobj\n5 0 obj<</Length 5>>stream\n/F Do\nendstream endobj\ntrailer<</Root 1 0 R>>\n%%EOF",
        form.len()
    );
    check(bytes.as_bytes(), &[(10, 10, GREEN)], 3);
}

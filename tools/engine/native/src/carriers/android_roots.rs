use std::{fs, path::Path};

use rustls::{
    RootCertStore,
    pki_types::{CertificateDer, pem::PemObject},
};

const FOLDERS: [&str; 2] = ["/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts"];

pub fn system() -> Option<RootCertStore> {
    FOLDERS.iter().find_map(|folder| roots(Path::new(folder)))
}

fn roots(folder: &Path) -> Option<RootCertStore> {
    let mut store = RootCertStore::empty();
    for file in fs::read_dir(folder).ok()?.flatten() {
        let Ok(text) = fs::read(file.path()) else { continue };
        store.add_parsable_certificates(CertificateDer::pem_slice_iter(&text).flatten());
    }
    (!store.is_empty()).then_some(store)
}

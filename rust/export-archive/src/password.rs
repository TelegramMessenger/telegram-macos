use crate::error::Error;
use crate::temporary::Random;
use telegram_digests::wipe;

pub const PASSWORD_LENGTH: usize = 10;
const CLASSES: [&[u8]; 4] = [b"ABCDEFGHJKLMNPQRSTUVWXYZ", b"abcdefghijkmnpqrstuvwxyz", b"23456789", b"!%*+-=?"];
const MOST_ATTEMPTS: usize = 1000;

pub fn new_password(random: &mut Random) -> Result<String, Error> {
    let alphabet = CLASSES.concat();
    let limit = 256 - 256 % alphabet.len();
    let mut password = [0; PASSWORD_LENGTH];
    for _ in 0..MOST_ATTEMPTS {
        let mut filled = 0;
        while filled < PASSWORD_LENGTH {
            let mut batch = [0; PASSWORD_LENGTH * 2];
            random(&mut batch)?;
            let letters = batch.iter().map(|&byte| usize::from(byte)).filter(|&byte| byte < limit);
            for (place, byte) in password[filled..].iter_mut().zip(letters) {
                *place = alphabet[byte % alphabet.len()];
                filled += 1;
            }
            wipe(&mut batch);
        }
        if CLASSES.iter().all(|class| password.iter().any(|letter| class.contains(letter))) {
            let text = password.iter().map(|&letter| char::from(letter)).collect();
            wipe(&mut password);
            return Ok(text);
        }
    }
    wipe(&mut password);
    Err(Error::RandomUnavailable(-1))
}

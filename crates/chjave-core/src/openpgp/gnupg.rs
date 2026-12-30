//! What GnuPG writes that rPGP does not read.
//!
//! GnuPG exports the secret of a key on a curve with its leading zeros when
//! nothing protects it: one key in 130 or so begins with one. RFC 9580
//! (section 3.2) wants them left out, and rPGP, which checks the sum of what
//! it would write itself, finds that "the checksum is invalid" and refuses
//! the whole key.

use std::io::{Cursor, Read};

use pgp::armor::Dearmor;
use zeroize::Zeroizing;

/// ECDH, ECDSA, EdDSA: one number is the whole secret.
const ON_A_CURVE: [u8; 3] = [18, 19, 22];

/// The same export with the secrets written as rPGP expects them; `None` when
/// there was nothing to repair.
pub(super) fn repaired(data: &[u8]) -> Option<Zeroizing<Vec<u8>>> {
    let binary = if super::is_armored(data) {
        // At its full size at once: a vector that grows leaves copies behind.
        let mut binary = Zeroizing::new(Vec::with_capacity(data.len()));
        Dearmor::new(Cursor::new(data))
            .read_to_end(&mut binary)
            .ok()?;
        binary
    } else {
        Zeroizing::new(data.to_vec())
    };
    let mut repaired = Zeroizing::new(Vec::with_capacity(binary.len() + 256));
    let mut any = false;
    let mut rest = binary.as_slice();
    while !rest.is_empty() {
        let packet = Packet::read(rest)?;
        let (whole, after) = rest.split_at(packet.size);
        match without_leading_zeros(&packet) {
            Some(body) => {
                any = true;
                repaired.extend([0xc0 | packet.tag, 0xff]);
                repaired.extend(u32::try_from(body.len()).ok()?.to_be_bytes());
                repaired.extend_from_slice(&body);
            }
            None => repaired.extend_from_slice(whole),
        }
        rest = after;
    }
    any.then_some(repaired)
}

/// A packet of RFC 9580, section 4.2.
struct Packet<'a> {
    tag: u8,
    body: &'a [u8],
    /// With its header.
    size: usize,
}

impl<'a> Packet<'a> {
    /// The first packet of `data`.
    fn read(data: &'a [u8]) -> Option<Self> {
        let head = *data.first()?;
        let big_endian = |bytes: &[u8]| {
            bytes
                .iter()
                .fold(0, |length, byte| length << 8 | usize::from(*byte))
        };
        let (tag, start, length) = if head & 0x40 != 0 {
            let (start, length) = match *data.get(1)? {
                short @ 0..192 => (2, usize::from(short)),
                long @ 192..224 => {
                    let second = usize::from(*data.get(2)?);
                    (3, ((usize::from(long) - 192) << 8) + second + 192)
                }
                255 => (6, big_endian(data.get(2..6)?)),
                // A length in parts: never for a key.
                _ => return None,
            };
            (head & 0x3f, start, length)
        } else {
            let start = match head & 3 {
                0 => 2,
                1 => 3,
                2 => 5,
                _ => return None,
            };
            (head >> 2 & 0x0f, start, big_endian(data.get(1..start)?))
        };
        let size = start.checked_add(length)?;
        Some(Self {
            tag,
            body: data.get(start..size)?,
            size,
        })
    }
}

/// The body of a secret key whose secret began with zeros, without them.
/// `None` for anything else: it stays as it is.
fn without_leading_zeros(packet: &Packet) -> Option<Zeroizing<Vec<u8>>> {
    let body = packet.body;
    let is_secret_key = matches!(packet.tag, 5 | 7);
    // Version 4, the date, the algorithm, then the curve and the public point.
    if !is_secret_key || *body.first()? != 4 || !ON_A_CURVE.contains(body.get(5)?) {
        return None;
    }
    let mut at = 6;
    at += 1 + usize::from(*body.get(at)?);
    at += 2 + bytes_of(body.get(at..at + 2)?);
    if body[5] == 18 {
        at += 1 + usize::from(*body.get(at)?);
    }
    // Zero: nothing protects the secret, and two bytes of sum follow it.
    if *body.get(at)? != 0 {
        return None;
    }
    let public = &body[..=at];
    let (secret, sum) = body.get(at + 1..)?.split_last_chunk::<2>()?;
    let (bits, number) = secret.split_first_chunk::<2>()?;
    let kept = &number[number.iter().position(|byte| *byte != 0)?..];
    let is_whole = bytes_of(bits) == number.len() && sum_of(secret) == u16::from_be_bytes(*sum);
    if !is_whole || kept.len() == number.len() {
        return None;
    }
    let bits = u16::try_from(kept.len() * 8).ok()? - u16::try_from(kept[0].leading_zeros()).ok()?;
    let mut repaired = Zeroizing::new(Vec::with_capacity(body.len()));
    repaired.extend_from_slice(public);
    repaired.extend(bits.to_be_bytes());
    repaired.extend_from_slice(kept);
    let sum = sum_of(&repaired[public.len()..]);
    repaired.extend(sum.to_be_bytes());
    Some(repaired)
}

/// How many bytes a number of that many bits takes.
fn bytes_of(bits: &[u8]) -> usize {
    bits.iter()
        .fold(0, |bits, byte| bits << 8 | usize::from(*byte))
        .div_ceil(8)
}

fn sum_of(bytes: &[u8]) -> u16 {
    bytes
        .iter()
        .fold(0, |sum: u16, byte| sum.wrapping_add(u16::from(*byte)))
}

#[cfg(test)]
mod tests {
    use data_encoding::BASE64;

    use super::repaired;
    use crate::crypto::Crypto;
    use crate::openpgp::Keyring;

    /// Made by GnuPG 2.5 for this test, on an empty home, and used nowhere:
    /// its secret begins with a zero.
    const BEGINS_WITH_ZERO: &str = "\
lFgEazRdPhYJKwYBBAHaRw8BAQdAT7OpZ2asSlWow3HwG7thV6pS7e8QgQ+R6wW/+m1n0v4AAQAA\
fgx6JIZRqBY5oKAx9Qcez3nGMuddg2nCONDZYEAGnw3atAVUMS0zOYivBBMWCgBXFiEEBqkLLvFc\
sCybW3+Aq+/qu9+77owFAms0XT4bFIAAAAAABAAObWFudTIsMi41KzEuMTIsMCwzAhsDBQsJCAcC\
AiICBhUKCQgLAgQWAgMBAh4HAheAAAoJEKvv6rvfu+6MSucA/2g06D2tptP1LLBjLTq/jMnZyaj1\
1tPMTuUDDt2BoZ11AP4lwpV6kxK3X5wEB7MCGxvxZgtRsnEFagiOlP2ntdHYAJxdBGs0X9cSCisG\
AQQBl1UBBQEBB0DQht1lA0mbnSn+dzVLyCIg4oKnjd3ikp9rmYi6RvPcbwMBCAcAAP92Z+ZgtuRg\
LLkZuwojAf0sKB2qxexCOTMuZZCncDN/6A9OiJQEGBYKADwWIQQGqQsu8VywLJtbf4Cr7+q737vu\
jAUCazRf1xsUgAAAAAAEAA5tYW51MiwyLjUrMS4xMiwwLDMCGwwACgkQq+/qu9+77ozXVgD+O7KG\
Hzgs2+DejmENdlgRflqzb9siwCwO3qRA9Qx+AA8A/29TazGKYZ/kvDp2XCrKJEmGWxO/TY8mTMFS\
FhFifYYO";

    #[test]
    fn a_secret_that_begins_with_a_zero_is_imported() {
        let export = BASE64.decode(BEGINS_WITH_ZERO.as_bytes()).unwrap();
        let keyring = Keyring::new();
        let keys = keyring.import_secret_keys(&export).unwrap();
        assert_eq!(
            keys[0].fingerprint,
            "06A90B2EF15CB02C9B5B7F80ABEFEABBDFBBEE8C"
        );
        keyring.unlock("").unwrap();
        let recipients = [keys[0].fingerprint.clone()];
        let written = keyring.encrypt(b"hello", &recipients).unwrap();
        assert_eq!(*keyring.decrypt(&written).unwrap(), b"hello");

        // Repaired once, there is nothing left to do.
        let again = repaired(&export).unwrap();
        assert_eq!(again.len(), export.len() + 6 - 2 - 1);
        assert!(repaired(&again).is_none());
    }

    #[test]
    fn a_damaged_key_is_not_repaired() {
        let mut export = BASE64.decode(BEGINS_WITH_ZERO.as_bytes()).unwrap();
        export[70] ^= 1;
        assert!(repaired(&export).is_none());
        assert!(repaired(&export[..60]).is_none());
        assert!(repaired(b"not a key").is_none());
        assert!(repaired(b"").is_none());
    }
}

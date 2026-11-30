//! Comparing emoji to verify a contact's key remotely (short authentication strings), after Matrix's `m.sas.v1`:
//!
//! 1. The initiator sends a start message (a transaction id and both key fingerprints).
//! 2. The responder sends a commitment: SHA-256 of its ephemeral X25519 public key and the start message.
//! 3. The initiator sends its ephemeral public key; then the responder sends its own, which must match the
//!    commitment. Neither side can pick its key after seeing the other's, so a man in the middle gets one guess at
//!    the 42-bit emoji string, not a search.
//! 4. Both derive seven emoji from the shared secret, bound to both fingerprints, both ephemeral keys and the
//!    transaction, and the users compare them.
//! 5. After "They match", each side sends a MAC of its own fingerprint under a key from the same secret; a valid
//!    MAC from the other side marks their key verified.
//!
//! Everything here is stateless: the app keeps the ephemeral secret (hex) in memory for the transaction.

use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use rand::thread_rng;
use sha2::{Digest, Sha256};
use x25519_dalek::{PublicKey, StaticSecret};
use zeroize::Zeroizing;

use crate::error::{Code, Failure, Result};

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex32(text: &str, what: &str) -> Result<Zeroizing<[u8; 32]>> {
    let bad = || Failure::new(Code::BadRequest, format!("{what} must be 64 hex digits"));
    if text.len() != 64 {
        return Err(bad());
    }
    let mut out = Zeroizing::new([0u8; 32]);
    for (i, pair) in text.as_bytes().chunks(2).enumerate() {
        let s = std::str::from_utf8(pair).map_err(|_| bad())?;
        out[i] = u8::from_str_radix(s, 16).map_err(|_| bad())?;
    }
    Ok(out)
}

/// A one-time secret for the in-person QR code (32 random bytes, hex): only a phone that scanned the screen
/// showing it knows it.
pub fn note_secret() -> String {
    let mut bytes = Zeroizing::new([0u8; 32]);
    rand::RngCore::fill_bytes(&mut thread_rng(), &mut bytes[..]);
    hex(&bytes[..])
}

fn note_hmac(secret: &str, scanner: &str, shown: &str) -> Result<Hmac<Sha256>> {
    let key = unhex32(secret, "secret")?;
    let mut m = Hmac::<Sha256>::new_from_slice(&key[..]).map_err(Failure::internal)?;
    m.update(format!("LUMIGRAM_VERIFY_NOTE_V1|{scanner}|{shown}").as_bytes());
    Ok(m)
}

/// The "I verified your key" note's MAC, under the secret read from the shown phone's QR code, over the scanner's
/// fingerprint and the shown key's.
pub fn note_mac(secret: &str, scanner: &str, shown: &str) -> Result<String> {
    Ok(hex(&note_hmac(secret, scanner, shown)?.finalize().into_bytes()))
}

/// Whether `mac` is the note's MAC under this phone's pending secret (compared in constant time).
pub fn check_note_mac(secret: &str, scanner: &str, shown: &str, mac: &str) -> Result<bool> {
    let Ok(given) = unhex32(mac, "mac") else {
        return Ok(false);
    };
    Ok(note_hmac(secret, scanner, shown)?.verify_slice(&given[..]).is_ok())
}

/// A new ephemeral key pair: (secret, public), both hex.
pub fn keypair() -> (String, String) {
    let secret = StaticSecret::random_from_rng(thread_rng());
    let public = PublicKey::from(&secret);
    (hex(secret.as_bytes()), hex(public.as_bytes()))
}

/// The responder's commitment to its ephemeral public key, over the start message exactly as it was sent.
pub fn commitment(public: &str, start: &str) -> Result<String> {
    let key = unhex32(public, "public key")?;
    let mut hash = Sha256::new();
    hash.update(&key[..]);
    hash.update(start.as_bytes());
    Ok(hex(&hash.finalize()))
}

/// Whether `public` is the key the responder committed to.
pub fn check_commitment(public: &str, start: &str, commitment: &str) -> Result<bool> {
    let expected = self::commitment(public, start)?;
    Ok(expected.len() == commitment.len()
        && expected.bytes().zip(commitment.to_ascii_lowercase().bytes()).fold(0u8, |acc, (a, b)| acc | (a ^ b)) == 0)
}

/// What both sides know about the transaction.
pub struct Transaction<'a> {
    pub id: &'a str,
    pub initiator_fingerprint: &'a str,
    pub initiator_key: &'a str,
    pub responder_fingerprint: &'a str,
    pub responder_key: &'a str,
}

fn shared_secret(secret: &str, their_public: &str) -> Result<Zeroizing<[u8; 32]>> {
    let secret = StaticSecret::from(*unhex32(secret, "secret")?);
    let public = PublicKey::from(*unhex32(their_public, "public key")?);
    let shared = secret.diffie_hellman(&public);
    // A low-order point would make the secret predictable; such a key is refused.
    if !shared.was_contributory() {
        return Err(Failure::new(Code::Malformed, "public key is not usable"));
    }
    Ok(Zeroizing::new(*shared.as_bytes()))
}

fn expand(shared: &[u8; 32], info: &str, out: &mut [u8]) -> Result<()> {
    Hkdf::<Sha256>::new(None, shared).expand(info.as_bytes(), out).map_err(Failure::internal)
}

/// The seven emoji (indices into the 64-emoji table) both users compare.
pub fn emoji(secret: &str, their_public: &str, t: &Transaction) -> Result<[u8; 7]> {
    let shared = shared_secret(secret, their_public)?;
    let info = format!(
        "LUMIGRAM_SAS_V1|{}|{}|{}|{}|{}",
        t.initiator_fingerprint, t.initiator_key, t.responder_fingerprint, t.responder_key, t.id
    );
    let mut bytes = [0u8; 6];
    expand(&shared, &info, &mut bytes)?;
    let bits = bytes.iter().fold(0u64, |acc, b| (acc << 8) | u64::from(*b));
    let mut out = [0u8; 7];
    for (i, index) in out.iter_mut().enumerate() {
        *index = ((bits >> (42 - 6 * i)) & 63) as u8;
    }
    Ok(out)
}

fn mac_key(
    secret: &str,
    their_public: &str,
    t: &Transaction,
    sender: &str,
    receiver: &str,
) -> Result<Zeroizing<[u8; 32]>> {
    let shared = shared_secret(secret, their_public)?;
    let info = format!("LUMIGRAM_MAC_V1|{sender}|{receiver}|{}|{}|{}", t.initiator_key, t.responder_key, t.id);
    let mut key = Zeroizing::new([0u8; 32]);
    expand(&shared, &info, &mut key[..])?;
    Ok(key)
}

/// The MAC `sender` sends of its own fingerprint once its user saw the emoji match.
pub fn mac(secret: &str, their_public: &str, t: &Transaction, sender: &str, receiver: &str) -> Result<String> {
    let key = mac_key(secret, their_public, t, sender, receiver)?;
    let mut m = Hmac::<Sha256>::new_from_slice(&key[..]).map_err(Failure::internal)?;
    m.update(format!("fingerprint:{sender}").as_bytes());
    Ok(hex(&m.finalize().into_bytes()))
}

/// Whether `mac` is `sender`'s MAC of its fingerprint, `sender` being the other side.
pub fn verify_mac(
    secret: &str,
    their_public: &str,
    t: &Transaction,
    sender: &str,
    receiver: &str,
    mac: &str,
) -> Result<bool> {
    let Ok(given) = unhex32(mac, "mac") else {
        return Ok(false);
    };
    let key = mac_key(secret, their_public, t, sender, receiver)?;
    let mut m = Hmac::<Sha256>::new_from_slice(&key[..]).map_err(Failure::internal)?;
    m.update(format!("fingerprint:{sender}").as_bytes());
    Ok(m.verify_slice(&given[..]).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn note_mac_needs_the_secret_and_both_fingerprints() {
        let secret = note_secret();
        assert_eq!(secret.len(), 64);
        let mac = note_mac(&secret, "SCANNER", "SHOWN").unwrap();
        assert!(check_note_mac(&secret, "SCANNER", "SHOWN", &mac).unwrap());
        assert!(!check_note_mac(&note_secret(), "SCANNER", "SHOWN", &mac).unwrap());
        assert!(!check_note_mac(&secret, "SHOWN", "SCANNER", &mac).unwrap());
        assert!(!check_note_mac(&secret, "SCANNER", "OTHER", &mac).unwrap());
        assert!(!check_note_mac(&secret, "SCANNER", "SHOWN", "zz").unwrap());
    }

    const A: &str = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    const B: &str = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";

    fn transaction<'a>(a_key: &'a str, b_key: &'a str) -> Transaction<'a> {
        Transaction {
            id: "t1",
            initiator_fingerprint: A,
            initiator_key: a_key,
            responder_fingerprint: B,
            responder_key: b_key,
        }
    }

    #[test]
    fn both_sides_see_the_same_emoji_and_accept_each_others_mac() {
        let (a_secret, a_public) = keypair();
        let (b_secret, b_public) = keypair();
        let start = r#"{"t":"t1","from":"A","to":"B"}"#;
        let c = commitment(&b_public, start).unwrap();
        assert!(check_commitment(&b_public, start, &c).unwrap());
        let t = transaction(&a_public, &b_public);
        let on_a = emoji(&a_secret, &b_public, &t).unwrap();
        let on_b = emoji(&b_secret, &a_public, &t).unwrap();
        assert_eq!(on_a, on_b);
        assert!(on_a.iter().all(|i| *i < 64));
        let from_b = mac(&b_secret, &a_public, &t, B, A).unwrap();
        assert!(verify_mac(&a_secret, &b_public, &t, B, A, &from_b).unwrap());
        let from_a = mac(&a_secret, &b_public, &t, A, B).unwrap();
        assert!(verify_mac(&b_secret, &a_public, &t, A, B, &from_a).unwrap());
        // A MAC is bound to its direction and fingerprint.
        assert!(!verify_mac(&a_secret, &b_public, &t, A, B, &from_b).unwrap());
        assert!(!verify_mac(&a_secret, &b_public, &t, "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", A, &from_b).unwrap());
        assert!(!verify_mac(&a_secret, &b_public, &t, B, A, "00").unwrap());
    }

    /// Someone in the middle with keys of their own: the commitment holds them to their key, and the emoji differ.
    #[test]
    fn a_man_in_the_middle_shows_different_emoji() {
        let (a_secret, a_public) = keypair();
        let (b_secret, b_public) = keypair();
        let (m_secret, m_public) = keypair();
        let start = "start";
        // The responder committed to its key; a swapped key fails the commitment.
        let c = commitment(&b_public, start).unwrap();
        assert!(!check_commitment(&m_public, start, &c).unwrap());
        assert!(!check_commitment(&b_public, "other start", &c).unwrap());
        // A sees the man in the middle's key, B sees it too: each side's emoji come from a different secret.
        let on_a = emoji(&a_secret, &m_public, &transaction(&a_public, &m_public)).unwrap();
        let on_b = emoji(&b_secret, &m_public, &transaction(&m_public, &b_public)).unwrap();
        assert_ne!(on_a, on_b);
        let _ = m_secret;
    }

    #[test]
    fn unusable_keys_are_refused() {
        let (a_secret, a_public) = keypair();
        let zero = "0".repeat(64);
        assert!(emoji(&a_secret, &zero, &transaction(&a_public, &zero)).is_err());
        assert!(emoji(&a_secret, "xyz", &transaction(&a_public, "xyz")).is_err());
        assert!(commitment("12", "start").is_err());
    }
}

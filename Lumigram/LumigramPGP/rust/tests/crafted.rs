//! Crafted messages from the security review: decompression bombs, weak hashes, re-addressed messages.

mod common;

use std::io::Write;
use std::time::{Duration, Instant};

use common::*;
use pgp::{
    composed::{
        ArmorOptions, Deserializable, EncryptionCaps, KeyType, MessageBuilder, PlainSessionKey, SecretKeyParamsBuilder,
        SignedPublicKey, SignedSecretKey, SubkeyParamsBuilder,
    },
    crypto::{hash::HashAlgorithm, sym::SymmetricKeyAlgorithm},
    packet::{Packet, PacketParser, PacketTrait, PublicKeyEncryptedSessionKey, SymEncryptedProtectedData},
    types::{DecryptionKey, EskType, KeyVersion, Password, Seipdv1ReadMode},
};
use rand::thread_rng;
use serde_json::{Value, json};

fn public_key(armored: &str) -> SignedPublicKey {
    SignedPublicKey::from_string(armored).unwrap().0
}

/// PKESK + SEIPDv1 around raw packets: a well-formed, integrity-protected message with any content.
fn seal(inner: &[u8], to: &SignedPublicKey) -> String {
    let mut rng = thread_rng();
    let alg = SymmetricKeyAlgorithm::AES256;
    let sk = alg.new_session_key(&mut rng);
    let pkesk = PublicKeyEncryptedSessionKey::from_session_key_v3(&mut rng, &sk, alg, &to.public_subkeys[0]).unwrap();
    let seipd = SymEncryptedProtectedData::encrypt_seipdv1(&mut rng, alg, sk.as_ref(), inner).unwrap();
    let mut out = Vec::new();
    pkesk.to_writer_with_header(&mut out).unwrap();
    seipd.to_writer_with_header(&mut out).unwrap();
    armor(&out)
}

fn header(tag: u8, len: usize) -> Vec<u8> {
    let mut h = vec![0xC0 | tag, 0xFF];
    h.extend((len as u32).to_be_bytes());
    h
}

fn zlib(data: &[u8]) -> Vec<u8> {
    let mut e = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::best());
    e.write_all(data).unwrap();
    let z = e.finish().unwrap();
    let mut p = header(8, z.len() + 1);
    p.push(2);
    p.extend(z);
    p
}

fn literal(data: &[u8]) -> Vec<u8> {
    let mut p = header(11, data.len() + 6);
    p.extend([b'b', 0, 0, 0, 0, 0]);
    p.extend(data);
    p
}

/// One-pass-signature packets in front of a tiny literal: rPGP collects them all before it reaches the text.
fn packet_flood(bytes: usize) -> Vec<u8> {
    let ops: [u8; 15] = [0xC4, 13, 3, 0, 8, 22, 1, 2, 3, 4, 5, 6, 7, 8, 0];
    let mut stream = Vec::with_capacity(bytes + 32);
    while stream.len() < bytes {
        stream.extend(ops);
    }
    stream.extend(literal(b"hi"));
    stream
}

fn timed_decrypt(armored: &str, secret: &str, senders: &[&str]) -> Value {
    assert!(armored.len() <= 4096, "must fit one Telegram message: {}", armored.len());
    let t = Instant::now();
    let v = decrypt(armored, secret, senders);
    assert!(t.elapsed() < Duration::from_secs(1), "took {:?}", t.elapsed());
    v
}

#[test]
fn packet_flood_through_two_compression_layers_is_refused_at_once() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    // 677 armored characters that used to take seconds and over a gigabyte.
    let msg = seal(&zlib(&zlib(&packet_flood(64 << 20))), &cert);
    let v = timed_decrypt(&msg, &alice.secret, &[]);
    assert!(v["ok"].is_null(), "{v}");
}

#[test]
fn packet_flood_in_one_compression_layer_is_capped() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    let msg = seal(&zlib(&packet_flood(1 << 20)), &cert);
    assert_eq!(timed_decrypt(&msg, &alice.secret, &[])["error"]["code"], "tooLarge");
}

#[test]
fn nested_compression_is_refused() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    let msg = seal(&zlib(&zlib(&literal(b"hi"))), &cert);
    assert_eq!(timed_decrypt(&msg, &alice.secret, &[])["error"]["code"], "unsupported");
    // One layer is fine: GnuPG compresses by default.
    let msg = seal(&zlib(&literal(b"hi")), &cert);
    assert_eq!(timed_decrypt(&msg, &alice.secret, &[])["ok"]["text"], "hi");
}

#[test]
fn small_message_cannot_expand_into_a_huge_text() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    // A megabyte of combining marks from under 2,000 characters would freeze the bubble's layout.
    let zalgo = "e\u{0301}\u{0302}\u{0303}".repeat(1024 * 1024 / 7);
    let msg = seal(&zlib(&literal(zalgo.as_bytes())), &cert);
    assert_eq!(timed_decrypt(&msg, &alice.secret, &[])["error"]["code"], "tooLarge");
    let fits = "x".repeat(15 * 1024);
    let msg = seal(&zlib(&literal(fits.as_bytes())), &cert);
    assert_eq!(timed_decrypt(&msg, &alice.secret, &[])["ok"]["text"], fits.as_str());
}

fn rsa_key() -> (SignedSecretKey, String) {
    let mut rng = thread_rng();
    let mut sub = SubkeyParamsBuilder::default();
    sub.version(KeyVersion::V4).key_type(KeyType::Rsa(2048)).can_encrypt(EncryptionCaps::All);
    let mut params = SecretKeyParamsBuilder::default();
    params
        .version(KeyVersion::V4)
        .key_type(KeyType::Rsa(2048))
        .can_certify(true)
        .can_sign(true)
        .primary_user_id("Rsa".into())
        .subkeys(vec![sub.build().unwrap()]);
    let key = params.build().unwrap().generate(&mut rng).unwrap();
    let public = key.to_public_key().to_armored_string(ArmorOptions::default()).unwrap();
    (key, public)
}

#[test]
fn weak_hash_signatures_are_not_verified() {
    let (key, public) = rsa_key();
    let bob = generate("Bob");
    let cert = public_key(&bob.public);
    let signed_with = |hash: HashAlgorithm| {
        let mut rng = thread_rng();
        let mut b = MessageBuilder::from_bytes("", b"weak".to_vec()).seipd_v1(&mut rng, SymmetricKeyAlgorithm::AES256);
        b.encrypt_to_key(&mut rng, &cert.public_subkeys[0]).unwrap();
        b.sign(&key.primary_key, Password::empty(), hash);
        b.to_armored_string(&mut rng, ArmorOptions::default()).unwrap()
    };
    let v = decrypt(&signed_with(HashAlgorithm::Sha256), &bob.secret, &[&public]);
    assert_eq!(v["ok"]["signature"]["status"], "verified", "{v}");
    for hash in [HashAlgorithm::Sha1, HashAlgorithm::Md5, HashAlgorithm::Ripemd160] {
        let v = decrypt(&signed_with(hash), &bob.secret, &[&public]);
        assert_eq!(v["ok"]["text"], "weak", "{hash:?}: {v}");
        assert_eq!(v["ok"]["signature"]["status"], "bad", "{hash:?}: {v}");
    }
}

/// Bob takes a message Alice signed for him and re-encrypts its signed inside to Carol.
#[test]
fn readdressed_message_is_not_shown_as_written_to_us() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let carol = generate("Carol");
    let to_bob = &encrypt("Yes, I agree. Send it.", &[&bob.public], &alice.secret);

    let v = decrypt(to_bob, &bob.secret, &[&alice.public]);
    assert_eq!(
        v["ok"]["signature"],
        json!({"status": "verified", "fingerprint": alice.fingerprint, "addressed": true})
    );
    // Alice reads her own copy as written by her, to Bob and herself.
    let v = decrypt(to_bob, &alice.secret, &[&alice.public]);
    assert_eq!(v["ok"]["signature"]["addressed"], true, "{v}");

    let bob_key = SignedSecretKey::from_string(&bob.secret).unwrap().0;
    let mut inner = None;
    let mut session: Option<PlainSessionKey> = None;
    for packet in PacketParser::new(&dearmor(to_bob)[..]) {
        match packet.unwrap() {
            Packet::PublicKeyEncryptedSessionKey(p) if session.is_none() => {
                // Bob's post-quantum subkey (both keys have one, so that is what the message uses).
                for sub in &bob_key.secret_subkeys {
                    if let Ok(Ok(k)) = sub.key.decrypt(&Password::empty(), p.values().unwrap(), EskType::V3_4) {
                        session = Some(k);
                    }
                }
            }
            Packet::SymEncryptedProtectedData(p) => {
                let Some(PlainSessionKey::V3_4 { sym_alg, key }) = &session else { panic!("no session key") };
                inner = Some(p.decrypt(key.as_ref(), Some(*sym_alg), Seipdv1ReadMode::default()).unwrap());
            }
            _ => {}
        }
    }
    let forged = seal(&inner.unwrap(), &public_key(&carol.public));
    let v = decrypt(&forged, &carol.secret, &[&alice.public]);
    assert_eq!(v["ok"]["text"], "Yes, I agree. Send it.");
    assert_eq!(v["ok"]["signature"], json!({"status": "readdressed", "fingerprint": alice.fingerprint}));
}

#[test]
fn own_key_status_reports_without_refusing() {
    let alice = generate("Alice");
    let v = ok(json!({"op": "ownKeyStatus", "secretKey": alice.secret}));
    assert_eq!(v["key"]["fingerprint"], alice.fingerprint);
    assert!(v["problem"].is_null(), "{v}");
    assert_eq!(v["key"]["sharedUserId"], "Alice");
    assert_eq!(error_code(json!({"op": "ownKeyStatus", "secretKey": alice.public})), "notASecretKey");
}

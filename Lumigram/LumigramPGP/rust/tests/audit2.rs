//! Regression tests for the second security review: vouches, merged key copies, chat binding and the output cap.

mod common;

use common::*;
use std::io::Write;

use pgp::{
    composed::{ArmorOptions, Deserializable, SignedPublicKey},
    crypto::{public_key::PublicKeyAlgorithm, sym::SymmetricKeyAlgorithm},
    packet::{PacketTrait, PublicKeyEncryptedSessionKey, SymEncryptedProtectedData},
    types::KeyDetails,
};
use rand::thread_rng;
use serde_json::json;

fn tmp(name: &str) -> String {
    let dir = std::env::temp_dir().join(format!("lg-audit2-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    dir.join(name).to_str().unwrap().to_owned()
}

/// M1: an ordinary certification (`gpg --sign-key`) is not "my earlier key vouches for this one".
#[test]
fn a_web_of_trust_signature_is_not_a_rotation() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let alice = gpg.gen_key("Alice <alice@example.org>", "pw", "never");
    let mallory = gpg.gen_key("Mallory <mallory@example.org>", "pw", "never");
    let out = gpg.run(&["--passphrase", "pw", "--local-user", &alice, "--quick-sign-key", &mallory], b"");
    assert!(out.success, "{}", out.stderr);
    let alice_public = ok(json!({ "op": "inspectPublic", "armored": gpg.export_public(&alice) }));
    let v = ok(
        json!({ "op": "certifiedBy", "armored": gpg.export_public(&mallory), "certifiers": [alice_public["publicKey"]] }),
    );
    assert_eq!(v["fingerprints"], json!([]));
}

/// M1: Lumigram's own vouch names the key it vouches for, and still counts.
#[test]
fn a_rotation_vouch_names_its_successor() {
    let (old, new) = (generate("Alice"), generate("Alice"));
    let shared = ok(json!({ "op": "shareKey", "secretKey": new.secret, "certifiers": [old.secret] }))["publicKey"]
        .as_str()
        .unwrap()
        .to_owned();
    let v = ok(json!({ "op": "certifiedBy", "armored": shared, "certifiers": [old.public] }));
    assert_eq!(v["fingerprints"], json!([old.fingerprint]));
    let (cert, _) = SignedPublicKey::from_string(&shared).unwrap();
    let vouch = cert.details.users[0]
        .signatures
        .iter()
        .find(|s| s.issuer_fingerprint().iter().any(|f| **f != cert.primary_key.fingerprint()))
        .unwrap();
    let notations = vouch.notations();
    assert_eq!(notations.len(), 1);
    assert_eq!(notations[0].name.as_ref(), b"rotation@lumigram.lumysia.net");
    assert_eq!(notations[0].value.as_ref(), new.fingerprint.as_bytes());
}

fn without_pq(public: &str) -> String {
    let (mut cert, _) = SignedPublicKey::from_string(public).unwrap();
    cert.public_subkeys.retain(|s| s.key.algorithm() != PublicKeyAlgorithm::MlKem768X25519);
    cert.to_armored_string(ArmorOptions::default()).unwrap()
}

/// M2: a copy of the key with the post-quantum subkey cut out can't take it away, in either order.
#[test]
fn merging_never_drops_the_post_quantum_subkey() {
    let bob = generate("Bob");
    let stripped = without_pq(&bob.public);
    assert_eq!(ok(json!({ "op": "inspectPublic", "armored": stripped }))["pq"], false);
    for (stored, incoming) in [(&bob.public, &stripped), (&stripped, &bob.public)] {
        let merged = ok(json!({ "op": "mergePublic", "stored": stored, "incoming": incoming }))["publicKey"].clone();
        let info = ok(json!({ "op": "inspectPublic", "armored": merged }));
        assert_eq!(info["fingerprint"], bob.fingerprint.as_str());
        assert_eq!(info["pq"], true);
    }
    let other = generate("Mallory");
    assert_eq!(
        error_code(json!({ "op": "mergePublic", "stored": bob.public, "incoming": other.public })),
        "badRequest"
    );
}

/// M2: an older copy without the revocation can't undo it.
#[test]
fn merging_keeps_a_revocation() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Gone <g@example.org>", "", "never");
    let before = gpg.export_public(&fp);
    let rev = std::fs::read_to_string(gpg.home.join("openpgp-revocs.d").join(format!("{fp}.rev"))).unwrap();
    gpg.import(&rev.replace(":-----BEGIN", "-----BEGIN"), "");
    let revoked = gpg.export_public(&fp);
    for (stored, incoming) in [(&revoked, &before), (&before, &revoked)] {
        let merged = ok(json!({ "op": "mergePublic", "stored": stored, "incoming": incoming }))["publicKey"].clone();
        assert_eq!(error_code(json!({ "op": "inspectPublic", "armored": merged })), "revoked");
    }
}

/// M8: a message signed for one chat shows as re-sent in another; without the notation (GnuPG) nothing changes.
#[test]
fn a_signature_names_its_chat() {
    let (alice, bob) = (generate("Alice"), generate("Bob"));
    let message = ok(json!({ "op": "encrypt", "text": "yes, do it", "recipients": [bob.public], "secretKey": alice.secret, "chat": "group:7" }))["message"]
        .as_str()
        .unwrap()
        .to_owned();
    let here = ok(
        json!({ "op": "decrypt", "message": message, "secretKey": bob.secret, "senders": [alice.public], "chat": "group:7" }),
    );
    assert_eq!(here["signature"]["status"], "verified");
    let elsewhere = ok(
        json!({ "op": "decrypt", "message": message, "secretKey": bob.secret, "senders": [alice.public], "chat": "users:1:2" }),
    );
    assert_eq!(elsewhere["signature"]["status"], "readdressed");
    let unbound =
        ok(json!({ "op": "decrypt", "message": message, "secretKey": bob.secret, "senders": [alice.public] }));
    assert_eq!(unbound["signature"]["status"], "verified");
    let plain = encrypt("from an app without chats", &[&bob.public], &alice.secret);
    let other = ok(
        json!({ "op": "decrypt", "message": plain, "secretKey": bob.secret, "senders": [alice.public], "chat": "users:1:2" }),
    );
    assert_eq!(other["signature"]["status"], "verified");
}

/// M8: the same for files, whose chat rides with the other notations.
#[test]
fn a_file_names_its_chat() {
    let (alice, bob) = (generate("Alice"), generate("Bob"));
    let (plain, sealed, out) = (tmp("c.txt"), tmp("c.pgp"), tmp("c.out"));
    std::fs::write(&plain, "See you at the usual place").unwrap();
    ok(
        json!({ "op": "encryptFile", "input": plain, "output": sealed, "recipients": [bob.public], "secretKey": alice.secret,
               "notations": [{ "name": "chat@lumigram.lumysia.net", "value": "group:7" }] }),
    );
    for (chat, status) in [("group:7", "verified"), ("users:1:2", "readdressed")] {
        let v = ok(
            json!({ "op": "decryptFile", "input": sealed, "output": out, "secretKeys": [bob.secret], "senders": [alice.public], "chat": chat }),
        );
        assert_eq!(v["signature"]["status"], status, "{chat}");
    }
    for f in [plain, sealed, out] {
        let _ = std::fs::remove_file(f);
    }
}

fn header(tag: u8, len: usize) -> Vec<u8> {
    let mut h = vec![0xC0 | tag, 0xFF];
    h.extend((len as u32).to_be_bytes());
    h
}

/// An encrypted file holding `data` compressed, unsigned: what a sender can craft to expand on the phone.
fn compressed_file(data: &[u8], to: &SignedPublicKey) -> Vec<u8> {
    let mut literal = header(11, data.len() + 7);
    literal.extend([b'b', 1, b'x', 0, 0, 0, 0]);
    literal.extend(data);
    let mut e = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
    e.write_all(&literal).unwrap();
    let z = e.finish().unwrap();
    let mut inner = header(8, z.len() + 1);
    inner.push(2);
    inner.extend(z);
    let mut rng = thread_rng();
    let alg = SymmetricKeyAlgorithm::AES256;
    let sk = alg.new_session_key(&mut rng);
    let mut out = Vec::new();
    PublicKeyEncryptedSessionKey::from_session_key_v3(&mut rng, &sk, alg, &to.public_subkeys[0])
        .unwrap()
        .to_writer_with_header(&mut out)
        .unwrap();
    SymEncryptedProtectedData::encrypt_seipdv1(&mut rng, alg, sk.as_ref(), &inner)
        .unwrap()
        .to_writer_with_header(&mut out)
        .unwrap();
    out
}

/// M5: files decrypted without a tap may grow only so much; the tap lifts that cap.
#[test]
fn automatic_decryption_has_a_smaller_cap() {
    let bob = generate("Bob");
    let cert = SignedPublicKey::from_string(&bob.public).unwrap().0;
    let (sealed, out) = (tmp("z.pgp"), tmp("z.out"));
    std::fs::write(&sealed, compressed_file(&vec![b'a'; 2 << 20], &cert)).unwrap();
    let size = std::fs::metadata(&sealed).unwrap().len();
    assert!(size < 1 << 20, "compressed: {size}");
    let capped = json!({ "op": "decryptFile", "input": sealed, "output": out, "secretKeys": [bob.secret], "senders": [], "maxOutput": 1 << 20 });
    assert_eq!(error_code(capped), "tooLarge");
    assert!(!std::path::Path::new(&out).exists(), "nothing left behind");
    let v =
        ok(json!({ "op": "decryptFile", "input": sealed, "output": out, "secretKeys": [bob.secret], "senders": [] }));
    assert_eq!(v["size"], 2 << 20);
    for f in [sealed, out] {
        let _ = std::fs::remove_file(f);
    }
}

fn subkey_fingerprints(gpg: &Gpg, fp: &str) -> Vec<String> {
    let out = gpg.run(&["--with-colons", "--list-keys", "--with-subkey-fingerprint", fp], b"");
    let listing = String::from_utf8_lossy(&out.stdout).into_owned();
    let mut subs = Vec::new();
    let mut in_sub = false;
    for line in listing.lines() {
        if line.starts_with("sub:") {
            in_sub = true;
        } else if line.starts_with("fpr:") && in_sub {
            subs.push(line.split(':').nth(9).unwrap().to_owned());
            in_sub = false;
        }
    }
    subs
}

/// A revoked subkey stays revoked in the copy we keep, so an older copy merged later can't bring it back, in
/// either order.
#[test]
fn an_older_copy_does_not_bring_back_a_revoked_subkey() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Bob <bob@example.org>", "", "never");
    std::thread::sleep(std::time::Duration::from_millis(1200));
    assert!(gpg.run(&["--passphrase", "", "--quick-add-key", &fp, "cv25519", "encr", "never"], b"").success);
    let subs = subkey_fingerprints(&gpg, &fp);
    assert_eq!(subs.len(), 2, "{subs:?}");
    let (e1, e2) = (subs[0].clone(), subs[1].clone());
    let older = gpg.export_public(&fp);
    std::thread::sleep(std::time::Duration::from_millis(1200));
    let out = gpg.run(
        &["--passphrase", "", "--command-fd", "0", "--edit-key", &fp],
        b"key 2\nrevkey\ny\n1\nleaked\n\ny\nsave\n",
    );
    let current = gpg.export_public(&fp);
    assert_eq!(gpg.packets(&current).matches("sigclass 0x28").count(), 1, "{}", out.stderr);
    let alice = generate("Alice");
    let target = |key: &str| {
        let p = gpg.packets(&encrypt("hi", &[key], &alice.secret)).to_uppercase();
        (p.contains(&e1[24..]), p.contains(&e2[24..]))
    };
    let stored = ok(json!({ "op": "inspectPublic", "armored": current }))["publicKey"].as_str().unwrap().to_owned();
    assert!(gpg.packets(&stored).contains("sigclass 0x28"), "the revocation is kept");
    assert_eq!(target(&stored), (true, false));
    let merged = ok(json!({ "op": "mergePublic", "stored": stored, "incoming": older }))["publicKey"]
        .as_str()
        .unwrap()
        .to_owned();
    assert_eq!(target(&merged), (true, false));
    let step1 = ok(json!({ "op": "mergePublic", "stored": older, "incoming": current }))["publicKey"]
        .as_str()
        .unwrap()
        .to_owned();
    let step2 = ok(json!({ "op": "mergePublic", "stored": step1, "incoming": older }))["publicKey"]
        .as_str()
        .unwrap()
        .to_owned();
    assert_eq!(target(&step1), (true, false));
    assert_eq!(target(&step2), (true, false));
}

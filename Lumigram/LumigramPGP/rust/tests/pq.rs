//! RFC 9980 hybrid post-quantum encryption: keys get an ML-KEM-768+X25519 subkey, messages use it only when every
//! recipient has one, and GnuPG 2.4 (no post-quantum support) keeps working through the classic subkey.

mod common;

use common::*;
use pgp::{
    composed::{Deserializable, SignedPublicKey},
    crypto::public_key::PublicKeyAlgorithm,
    packet::{Packet, PacketParser},
    types::KeyDetails,
};
use serde_json::json;

const TEXT: &str = "量子以后也读不了 🔒";

fn subkey_algorithms(armored: &str) -> Vec<PublicKeyAlgorithm> {
    let cert = SignedPublicKey::from_string(armored).unwrap().0;
    cert.public_subkeys.iter().map(|s| s.key.algorithm()).collect()
}

fn pkesk_algorithms(armored: &str) -> Vec<PublicKeyAlgorithm> {
    PacketParser::new(&dearmor(armored)[..])
        .filter_map(|p| match p.unwrap() {
            Packet::PublicKeyEncryptedSessionKey(p) => Some(p.algorithm().unwrap()),
            _ => None,
        })
        .collect()
}

#[test]
fn new_keys_have_a_post_quantum_subkey_beside_the_classic_one() {
    let alice = generate("Alice");
    assert_eq!(subkey_algorithms(&alice.public), vec![PublicKeyAlgorithm::ECDH, PublicKeyAlgorithm::MlKem768X25519]);
    let v = ok(json!({"op": "inspectPublic", "armored": alice.public}));
    assert_eq!(v["pq"], true);
    // A key message still fits one Telegram message.
    assert!(alice.public.len() < 3000, "{}", alice.public.len());
}

#[test]
fn adding_the_subkey_keeps_the_fingerprint_and_is_the_same_on_every_device() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Own <own@example.org>", "", "never");
    let imported = ok(json!({"op": "importSecret", "armored": gpg.export_secret(&fp, ""), "passphrase": ""}));
    assert_eq!(imported["key"]["pq"], false);
    let secret = imported["secretKey"].as_str().unwrap();

    let first = ok(json!({"op": "withPqSubkey", "secretKey": secret}));
    assert_eq!(first["added"], true);
    assert_eq!(first["key"]["fingerprint"], fp);
    assert_eq!(first["key"]["pq"], true);
    // Two devices holding the same key derive the same subkey: identical public keys, nothing to reconcile.
    let second = ok(json!({"op": "withPqSubkey", "secretKey": secret}));
    assert_eq!(first["key"]["publicKey"], second["key"]["publicKey"]);
    assert_eq!(first["secretKey"], second["secretKey"]);
    // Once it has one, nothing changes.
    let again = ok(json!({"op": "withPqSubkey", "secretKey": first["secretKey"]}));
    assert_eq!(again["added"], false);
    assert_eq!(again["secretKey"], first["secretKey"]);
    // A different key gets a different subkey.
    let other = generate("Other");
    assert_ne!(subkey_algorithms(&other.public).len(), 0);
    let mine = SignedPublicKey::from_string(first["key"]["publicKey"].as_str().unwrap()).unwrap().0;
    let theirs = SignedPublicKey::from_string(&other.public).unwrap().0;
    assert_ne!(mine.public_subkeys[1].key.fingerprint(), theirs.public_subkeys[1].key.fingerprint());
}

#[test]
fn post_quantum_only_when_everyone_has_it_and_never_mixed() {
    if !gpg_available() {
        return;
    }
    let alice = generate("Alice");
    let bob = generate("Bob");
    let both = encrypt_full(TEXT, &[&bob.public], &alice.secret);
    assert_eq!(both["quantumSafe"], true);
    let message = both["message"].as_str().unwrap();
    assert_eq!(pkesk_algorithms(message), vec![PublicKeyAlgorithm::MlKem768X25519; 2]);
    for reader in [&bob, &alice] {
        let v = decrypt(message, &reader.secret, &[&alice.public]);
        assert_eq!(v["ok"]["text"], TEXT, "{v}");
        assert_eq!(v["ok"]["quantumSafe"], true);
    }

    // One recipient on GnuPG 2.4: the whole message is classic, for everyone.
    let gpg = Gpg::new();
    let friend = gpg.gen_key("Friend <f@example.org>", "", "never");
    gpg.import(&alice.public, "");
    let mixed = encrypt_full(TEXT, &[&bob.public, &gpg.export_public(&friend)], &alice.secret);
    assert_eq!(mixed["quantumSafe"], false);
    let message = mixed["message"].as_str().unwrap();
    assert!(
        pkesk_algorithms(message).iter().all(|a| *a == PublicKeyAlgorithm::ECDH),
        "{:?}",
        pkesk_algorithms(message)
    );
    let out = gpg.decrypt(message, "");
    assert!(out.success, "{}", out.stderr);
    assert_eq!(String::from_utf8(out.stdout).unwrap(), TEXT);
    let v = decrypt(message, &bob.secret, &[&alice.public]);
    assert_eq!(v["ok"]["text"], TEXT);
    assert_eq!(v["ok"]["quantumSafe"], false);
}

#[test]
fn gnupg_2_4_imports_the_key_and_writes_to_the_classic_subkey() {
    if !gpg_available() {
        return;
    }
    let alice = generate("Alice");
    let gpg = Gpg::new();
    let friend = gpg.gen_key("Friend <f@example.org>", "", "never");
    gpg.import(&alice.public, "");
    let from_gpg = gpg.encrypt(&alice.fingerprint, TEXT, Some((&friend, "")));
    let v = decrypt(&from_gpg, &alice.secret, &[&gpg.export_public(&friend)]);
    assert_eq!(v["ok"]["text"], TEXT, "{v}");
    assert_eq!(v["ok"]["signature"]["status"], "verified");
    assert_eq!(v["ok"]["quantumSafe"], false);
}

#[test]
fn files_use_the_post_quantum_subkey_too() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let dir = std::env::temp_dir().join(format!("lgpgp-pq-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let input = dir.join("in.txt");
    std::fs::write(&input, TEXT.repeat(200)).unwrap();
    let sealed = dir.join("out.pgp");
    let opened = dir.join("opened");
    ok(json!({
        "op": "encryptFile", "input": input, "output": sealed,
        "recipients": [bob.public], "secretKey": alice.secret, "notations": [],
    }));
    let v = ok(json!({
        "op": "decryptFile", "input": sealed, "output": opened,
        "secretKeys": [bob.secret], "senders": [alice.public],
    }));
    assert_eq!(v["quantumSafe"], true);
    assert_eq!(std::fs::read_to_string(&opened).unwrap(), TEXT.repeat(200));
    std::fs::remove_dir_all(&dir).unwrap();
}

/// Damaged post-quantum session key packets: every byte position flipped somewhere, truncated, and padded. The
/// message is refused, never shown, and nothing panics.
#[test]
fn damaged_post_quantum_session_keys_are_refused() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let message = encrypt(TEXT, &[&bob.public], &alice.secret);
    let bytes = dearmor(&message);
    // The first PKESK starts the message; its body is the ML-KEM ciphertext, the X25519 share and the wrapped key.
    let mut refused = 0;
    for position in (3..1200).step_by(7) {
        let mut damaged = bytes.clone();
        damaged[position] ^= 0x41;
        let v = decrypt(&armor(&damaged), &bob.secret, &[&alice.public]);
        if v.get("ok").is_some() {
            // Only a flip in the other recipient's packet can leave Bob's intact.
            assert_eq!(v["ok"]["text"], TEXT);
        } else {
            refused += 1;
        }
    }
    assert!(refused > 100, "{refused}");
    for cut in [10, 100, 600, 1100] {
        let v = decrypt(&armor(&bytes[..cut]), &bob.secret, &[&alice.public]);
        assert!(v.get("error").is_some(), "{v}");
    }
}

/// A group of 200 people: one file to 199 members and the sender, each of whom can open it and see whom it was
/// written to. Inline it would never fit, which is why groups use the file.
#[test]
fn a_group_of_two_hundred_gets_one_file() {
    let alice = generate("Alice");
    let members: Vec<Key> = (0..199).map(|i| generate(&format!("M{i}"))).collect();
    let publics: Vec<&str> = members.iter().map(|m| m.public.as_str()).collect();
    let v = call(json!({ "op": "encrypt", "text": "hi", "recipients": publics, "secretKey": alice.secret }));
    assert_eq!(v["error"]["code"], "tooLarge", "{v}");

    let dir = std::env::temp_dir().join(format!("lgpgp-group-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let input = dir.join("in.txt");
    std::fs::write(&input, "大家好").unwrap();
    let sealed = dir.join("out.pgp");
    ok(json!({
        "op": "encryptFile", "input": input, "output": sealed,
        "recipients": publics, "secretKey": alice.secret, "notations": [],
    }));
    for reader in [&members[0], &members[150], &members[198]] {
        let opened = dir.join("opened");
        let v = ok(json!({
            "op": "decryptFile", "input": sealed, "output": opened,
            "secretKeys": [reader.secret], "senders": [alice.public],
        }));
        assert_eq!(std::fs::read_to_string(&opened).unwrap(), "大家好");
        assert_eq!(v["quantumSafe"], true);
        let named = v["recipients"].as_array().unwrap();
        assert_eq!(named.len(), 200);
        assert!(named.iter().any(|f| f == reader.fingerprint.as_str()));
        assert!(named.iter().any(|f| f == alice.fingerprint.as_str()));
    }
    // 256 recipients is past the limit.
    let too_many: Vec<&str> = std::iter::repeat_n(publics[0], 256).collect();
    let v = call(json!({
        "op": "encryptFile", "input": input, "output": sealed,
        "recipients": too_many, "secretKey": alice.secret, "notations": [],
    }));
    assert_eq!(v["error"]["code"], "badRequest", "{v}");
    std::fs::remove_dir_all(&dir).unwrap();
}

#[test]
fn a_message_names_whom_it_was_written_to() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let v = decrypt(&encrypt("hi", &[&bob.public], &alice.secret), &bob.secret, &[&alice.public]);
    let named: Vec<&str> = v["ok"]["recipients"].as_array().unwrap().iter().map(|f| f.as_str().unwrap()).collect();
    assert_eq!(named, vec![bob.fingerprint.as_str(), alice.fingerprint.as_str()]);
    // Unverified (no sender key given): nothing is claimed.
    let v = decrypt(&encrypt("hi", &[&bob.public], &alice.secret), &bob.secret, &[]);
    assert!(v["ok"]["recipients"].as_array().unwrap().is_empty());
}

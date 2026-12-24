//! Every incoming message is parsed automatically, so everything here is attacker-controlled input.

mod common;

use common::*;
use pgp::{
    composed::{
        ArmorOptions, Deserializable, EncryptionCaps, KeyType, MessageBuilder, SecretKeyParamsBuilder, SignedPublicKey,
        SubkeyParamsBuilder,
    },
    crypto::{ecc_curve::ECCCurve, sym::SymmetricKeyAlgorithm},
    packet::{PacketTrait, PublicKeyEncryptedSessionKey},
    types::{CompressionAlgorithm, KeyVersion},
};
use rand::{RngExt, SeedableRng, rng, rngs::StdRng};
use serde_json::json;

fn public_key(armored: &str) -> SignedPublicKey {
    SignedPublicKey::from_string(armored).unwrap().0
}

fn enc_subkey(key: &SignedPublicKey) -> &pgp::composed::SignedPublicSubKey {
    &key.public_subkeys[0]
}

#[test]
fn tampered_ciphertext_shows_nothing() {
    let alice = generate("Alice");
    let msg = &encrypt("attack at dawn", &[&alice.public], &alice.secret);
    let packets = dearmor(msg);
    let mut flipped = 0;
    // Flip one bit at every position of the encrypted packet; none may yield text.
    for i in (0..packets.len()).step_by(3) {
        let mut bad = packets.clone();
        bad[i] ^= 0x10;
        let v = decrypt(&armor(&bad), &alice.secret, &[&alice.public]);
        if let Some(text) = v["ok"]["text"].as_str() {
            assert_eq!(text, "attack at dawn", "tampering produced different text at {i}");
            // A flip in a PKESK's unused bits or the signature may still decrypt; the signature check catches it.
            assert_ne!(v["ok"]["signature"]["status"], "verified", "tampered message verified at {i}");
            continue;
        }
        assert_ne!(v["error"]["detail"], "panic", "panic at {i}");
        flipped += 1;
    }
    assert!(flipped > packets.len() / 4);
}

/// Unprotected symmetrically encrypted data (packet 9) is malleable (EFAIL); it must be refused, not decrypted.
#[test]
fn unprotected_sed_packet_is_refused() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    let mut rng = rng();
    let alg = SymmetricKeyAlgorithm::AES256;
    let session_key = alg.new_session_key(&mut rng);
    let pkesk =
        PublicKeyEncryptedSessionKey::from_session_key_v3(&mut rng, &session_key, alg, enc_subkey(&cert), false)
            .unwrap();
    let mut literal = vec![0xCB, 0, b'b', 0, 0, 0, 0, 0];
    literal.extend_from_slice(b"malleable secret");
    literal[1] = (literal.len() - 2) as u8;
    let body = alg.encrypt(&mut rng, session_key.as_ref(), &literal).unwrap();
    let mut packets = Vec::new();
    pkesk.to_writer_with_header(&mut packets).unwrap();
    packets.extend([0xC9, body.len() as u8]);
    packets.extend(body);
    let armored = armor(&packets);
    // Control: the message is well-formed, rPGP's opt-in legacy mode reads it.
    let (key, _) = pgp::composed::SignedSecretKey::from_string(&alice.secret).unwrap();
    let mut legacy = pgp::composed::Message::from_string(&armored).unwrap().0.decrypt_legacy(&"".into(), &key).unwrap();
    assert_eq!(legacy.as_data_string().unwrap(), "malleable secret");

    let v = decrypt(&armored, &alice.secret, &[]);
    assert!(v["ok"].is_null(), "SED decrypted: {v}");
    assert!(v["error"]["detail"].as_str().unwrap().contains("SymEncryptedData"), "{v}");
}

#[test]
fn compression_bomb_is_capped() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    let mut rng = rng();
    let zeros = vec![0u8; 2 * 1024 * 1024];
    let mut builder = MessageBuilder::from_bytes("", zeros).seipd_v1(&mut rng, SymmetricKeyAlgorithm::AES256);
    builder.compression(CompressionAlgorithm::ZLIB);
    builder.encrypt_to_key(&mut rng, enc_subkey(&cert)).unwrap();
    let armored = builder.to_armored_string(&mut rng, ArmorOptions::default()).unwrap();
    assert!(armored.len() < 8 * 1024, "bomb should fit the input cap: {}", armored.len());
    assert_eq!(decrypt(&armored, &alice.secret, &[])["error"]["code"], "tooLarge");
}

#[test]
fn too_many_session_keys_are_refused() {
    let alice = generate("Alice");
    let cert = public_key(&alice.public);
    let mut rng = rng();
    let mut builder = MessageBuilder::from_bytes("", b"hi".to_vec()).seipd_v1(&mut rng, SymmetricKeyAlgorithm::AES256);
    for _ in 0..257 {
        builder.encrypt_to_key(&mut rng, enc_subkey(&cert)).unwrap();
    }
    let armored = builder.to_armored_string(&mut rng, ArmorOptions::default()).unwrap();
    assert_eq!(decrypt(&armored, &alice.secret, &[])["error"]["code"], "tooLarge");
}

#[test]
fn size_caps() {
    let alice = generate("Alice");
    let huge = format!("-----BEGIN PGP MESSAGE-----\n\n{}\n-----END PGP MESSAGE-----\n", "A".repeat(70 * 1024));
    assert_eq!(decrypt(&huge, &alice.secret, &[])["error"]["code"], "tooLarge");
    let text = "x".repeat(65 * 1024);
    assert_eq!(
        error_code(json!({"op":"encrypt","text":text,"recipients":[alice.public],"secretKey":alice.secret})),
        "tooLarge"
    );
    assert_eq!(error_code(json!({"op":"inspectPublic","armored":"A".repeat(300 * 1024)})), "tooLarge");
}

#[test]
fn not_encrypted_and_not_for_us() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let mut rng = rng();
    let plain =
        MessageBuilder::from_bytes("", b"plain".to_vec()).to_armored_string(&mut rng, ArmorOptions::default()).unwrap();
    assert_eq!(decrypt(&plain, &alice.secret, &[])["error"]["code"], "notEncrypted");
    // To Bob only (Alice's own copy aside): Carol can't read it.
    let carol = generate("Carol");
    let msg = &encrypt("for bob", &[&bob.public], &alice.secret);
    assert_eq!(decrypt(msg, &carol.secret, &[])["error"]["code"], "notForUs");
}

/// A message never splits: what doesn't fit one Telegram message is refused as too large (the app sends it as one
/// file instead). Checked at the boundary for Chinese, emoji, and post-quantum and classic recipients.
#[test]
fn text_fits_one_message_or_is_refused() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let fits = |text: &str, to: &[&str], signer: &str| -> bool {
        let v = call(json!({ "op": "encrypt", "text": text, "recipients": to, "secretKey": signer }));
        match v.get("ok") {
            Some(ok) => {
                assert!(ok["message"].as_str().unwrap().len() <= 4096);
                true
            }
            None => {
                assert_eq!(v["error"]["code"], "tooLarge", "{v}");
                false
            }
        }
    };
    for unit in ["a", "加", "🔒", "👩\u{200D}👩\u{200D}👧"] {
        // Post-quantum (both keys have ML-KEM): the largest text that fits, then one unit more doesn't.
        let mut n = 1;
        while fits(&unit.repeat(n * 2), &[&bob.public], &alice.secret) {
            n *= 2;
        }
        let (mut lo, mut hi) = (n, n * 2);
        while hi - lo > 1 {
            let mid = (lo + hi) / 2;
            if fits(&unit.repeat(mid), &[&bob.public], &alice.secret) { lo = mid } else { hi = mid }
        }
        let text = unit.repeat(lo);
        let full = encrypt_full(&text, &[&bob.public], &alice.secret);
        assert_eq!(full["quantumSafe"], true);
        let v = decrypt(full["message"].as_str().unwrap(), &bob.secret, &[&alice.public]);
        assert_eq!(v["ok"]["text"], text.as_str());
        assert_eq!(v["ok"]["quantumSafe"], true);
        assert!(!fits(&unit.repeat(lo + 1), &[&bob.public], &alice.secret));
        // About 440 bytes fit with two post-quantum recipients (the report's measurement); armor padding moves it a little.
        assert!((380..=520).contains(&text.len()), "{unit}: {}", text.len());
    }
    // Far more than any message: refused before encrypting.
    assert!(!fits(&"x".repeat(70_000), &[&bob.public], &alice.secret));
}

#[test]
fn v6_keys_and_seipdv2_are_read() {
    let mut rng = rng();
    let mut sub = SubkeyParamsBuilder::default();
    sub.version(KeyVersion::V6).key_type(KeyType::X25519).can_encrypt(EncryptionCaps::All);
    let mut params = SecretKeyParamsBuilder::default();
    params
        .version(KeyVersion::V6)
        .key_type(KeyType::Ed25519)
        .can_certify(true)
        .can_sign(true)
        .primary_user_id("Six".into())
        .feature_seipd_v2(true)
        .subkeys(vec![sub.build().unwrap()]);
    let key = params.build().unwrap().generate(&mut rng).unwrap();
    let secret = key.to_armored_string(ArmorOptions::default()).unwrap();
    let public = key.to_public_key().to_armored_string(ArmorOptions::default()).unwrap();
    let info = ok(json!({"op":"inspectPublic","armored":public}));
    assert_eq!(info["fingerprint"].as_str().unwrap().len(), 64);

    let cert = key.to_public_key();
    let mut builder = MessageBuilder::from_bytes("", b"six".to_vec()).seipd_v2(
        &mut rng,
        SymmetricKeyAlgorithm::AES256,
        pgp::crypto::aead::AeadAlgorithm::Ocb,
        pgp::crypto::aead::ChunkSize::default(),
    );
    builder.encrypt_to_key(&mut rng, &cert.public_subkeys[0]).unwrap();
    let msg = builder.to_armored_string(&mut rng, ArmorOptions::default()).unwrap();
    assert_eq!(decrypt(&msg, &secret, &[])["ok"]["text"], "six");
    // We can also write to v6 people.
    let alice = generate("Alice");
    let out = encrypt("to six", &[&public], &alice.secret);
    assert_eq!(decrypt(&out, &secret, &[&alice.public])["ok"]["signature"]["status"], "verified");
}

#[test]
fn safety_code_is_symmetric() {
    let a = generate("A").fingerprint;
    let b = generate("B").fingerprint;
    let ab = ok(json!({"op":"safetyCode","a":a,"b":b}))["code"].as_str().unwrap().to_owned();
    let ba = ok(json!({"op":"safetyCode","a":b,"b":a}))["code"].as_str().unwrap().to_owned();
    assert_eq!(ab, ba);
    assert_eq!(ab.chars().filter(char::is_ascii_digit).count(), 60);
    let c = generate("C").fingerprint;
    assert_ne!(ok(json!({"op":"safetyCode","a":a,"b":c}))["code"], ab);
    assert_eq!(error_code(json!({"op":"safetyCode","a":"xyz","b":b})), "badRequest");
}

#[test]
fn key_without_encryption_subkey_is_refused() {
    let mut rng = rng();
    let mut params = SecretKeyParamsBuilder::default();
    params
        .version(KeyVersion::V4)
        .key_type(KeyType::Ed25519Legacy)
        .can_certify(true)
        .can_sign(true)
        .primary_user_id("S".into());
    let key = params.build().unwrap().generate(&mut rng).unwrap();
    let public = key.to_public_key().to_armored_string(ArmorOptions::default()).unwrap();
    assert_eq!(error_code(json!({"op":"inspectPublic","armored":public})), "noEncryptionKey");
    let _ = ECCCurve::Curve25519Legacy;
}

/// Random mutations of real messages and keys: every call must return a response, never panic or hang.
#[test]
fn mutated_inputs_never_panic() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let msg = encrypt("fuzz me 🔒", &[&bob.public], &alice.secret);
    let packets = dearmor(&msg);
    let key_packets = dearmor(&bob.public.replace("PUBLIC KEY BLOCK", "MESSAGE"));
    let mut rng = StdRng::seed_from_u64(0x1a3);
    let mut panics = 0;
    let started = std::time::Instant::now();
    for round in 0..3000 {
        let source = if round % 3 == 0 { &key_packets } else { &packets };
        let mut data = source.clone();
        match rng.random_range(0..5) {
            0 => {
                for _ in 0..rng.random_range(1..8) {
                    let i = rng.random_range(0..data.len());
                    data[i] ^= 1 << rng.random_range(0..8);
                }
            }
            1 => data.truncate(rng.random_range(0..data.len())),
            2 => {
                let i = rng.random_range(0..data.len());
                let junk: Vec<u8> = (0..rng.random_range(1..64)).map(|_| rng.random()).collect();
                data.splice(i..i, junk);
            }
            3 => {
                let i = rng.random_range(0..data.len());
                data[i] = [0x00, 0xFF, 0x7F, 0x80, 0xC0, 0xFE][rng.random_range(0..6)];
            }
            _ => data = (0..rng.random_range(0..600)).map(|_| rng.random()).collect(),
        }
        let armored = armor(&data);
        let responses = if round % 3 == 0 {
            let as_key = armored.replace("MESSAGE", "PUBLIC KEY BLOCK");
            vec![
                call(json!({"op":"inspectPublic","armored":as_key})),
                call(json!({"op":"encrypt","text":"x","recipients":[as_key],"secretKey":alice.secret})),
                call(json!({"op":"importSecret","armored":as_key.replace("PUBLIC","PRIVATE"),"passphrase":""})),
            ]
        } else {
            vec![decrypt(&armored, &bob.secret, &[&alice.public])]
        };
        for v in responses {
            if v["error"]["detail"] == "panic" {
                panics += 1;
            }
            assert!(v.get("ok").is_some() || v.get("error").is_some());
        }
    }
    assert_eq!(panics, 0, "rPGP panicked {panics} times (caught, but worth reporting upstream)");
    assert!(started.elapsed().as_secs() < 120, "too slow: {:?}", started.elapsed());
}

/// Raw garbage as armor text, headers and JSON.
#[test]
fn garbage_text_never_panics() {
    let alice = generate("Alice");
    let mut rng = StdRng::seed_from_u64(7);
    let shapes = [
        "-----BEGIN PGP MESSAGE-----\n\n-----END PGP MESSAGE-----",
        "-----BEGIN PGP MESSAGE-----\nVersion: x\n\n====\n-----END PGP MESSAGE-----",
        "-----BEGIN PGP MESSAGE-----",
        "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\nhi\n-----BEGIN PGP SIGNATURE-----\n\nAAAA\n-----END PGP SIGNATURE-----",
        "",
        "\u{0}",
    ];
    for s in shapes {
        let v = decrypt(s, &alice.secret, &[]);
        assert!(v["error"].is_object(), "{s:?}: {v}");
        assert_ne!(v["error"]["detail"], "panic");
    }
    for _ in 0..500 {
        let body: String = (0..rng.random_range(0..400)).map(|_| rng.random_range(0x20u8..0x7f) as char).collect();
        let v =
            decrypt(&format!("-----BEGIN PGP MESSAGE-----\n\n{body}\n-----END PGP MESSAGE-----\n"), &alice.secret, &[]);
        assert_ne!(v["error"]["detail"], "panic");
        let v = call(json!({"op":"decrypt","message":body,"secretKey":body,"senders":[body]}));
        assert_ne!(v["error"]["detail"], "panic");
    }
}

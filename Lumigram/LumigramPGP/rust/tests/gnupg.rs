//! Round trips with GnuPG in both directions.

mod common;

use common::*;
use serde_json::json;

const TEXT: &str = "Hello from Lumigram 🔒 你好，这是加密消息。\nSecond line.";

fn gpg_says(out: &GpgOutput, status: &str) -> bool {
    out.stderr.lines().any(|l| l.starts_with(&format!("[GNUPG:] {status}")))
}

#[test]
fn lumigram_to_gnupg_signed() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let bob = gpg.gen_key("Bob <bob@example.org>", "", "never");
    let alice = generate("Alice");
    gpg.import(&alice.public, "");

    let message = encrypt(TEXT, &[&gpg.export_public(&bob)], &alice.secret);
    let out = gpg.decrypt(&message, "");
    assert!(out.success, "{}", out.stderr);
    assert_eq!(String::from_utf8(out.stdout.clone()).unwrap(), TEXT);
    assert!(gpg_says(&out, "DECRYPTION_OKAY"), "{}", out.stderr);
    assert!(gpg_says(&out, "GOODSIG"), "{}", out.stderr);
    assert!(
        out.stderr.contains(&format!("VALIDSIG {}", alice.fingerprint)) || {
            // VALIDSIG names the signing key, then the primary key fingerprint last.
            out.stderr.lines().any(|l| l.starts_with("[GNUPG:] VALIDSIG") && l.ends_with(&alice.fingerprint))
        },
        "{}",
        out.stderr
    );
    // MDC-protected (SEIPDv1), never the unprotected packet.
    let packets = gpg.packets(&message);
    assert!(packets.contains("encrypted data packet") && packets.contains("mdc_method: 2"), "{packets}");
    // Encrypted to the sender too.
    assert_eq!(decrypt(&message, &alice.secret, &[&alice.public])["ok"]["text"], TEXT);
}

#[test]
fn gnupg_to_lumigram_signed_and_unsigned() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let bob = gpg.gen_key("Bob <bob@example.org>", "", "never");
    let bob_public = gpg.export_public(&bob);
    let alice = generate("Alice");
    gpg.import(&alice.public, "");

    let signed = gpg.encrypt(&alice.fingerprint, TEXT, Some((&bob, "")));
    let v = decrypt(&signed, &alice.secret, &[&bob_public]);
    assert_eq!(v["ok"]["text"], TEXT, "{v}");
    assert_eq!(v["ok"]["signature"]["status"], "verified");
    assert_eq!(v["ok"]["signature"]["fingerprint"], bob);

    // Same message, but we don't know who Bob is: decrypts, not verified.
    let v = decrypt(&signed, &alice.secret, &[]);
    assert_eq!(v["ok"]["text"], TEXT);
    assert_eq!(v["ok"]["signature"]["status"], "unknownSigner");

    let unsigned = gpg.encrypt(&alice.fingerprint, TEXT, None);
    let v = decrypt(&unsigned, &alice.secret, &[&bob_public]);
    assert_eq!(v["ok"]["text"], TEXT);
    assert_eq!(v["ok"]["signature"]["status"], "unsigned");
}

#[test]
fn signed_by_someone_else() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let mallory = gpg.gen_key("Mallory <m@example.org>", "", "never");
    let bob = gpg.gen_key("Bob <bob@example.org>", "", "never");
    let alice = generate("Alice");
    gpg.import(&alice.public, "");
    let msg = gpg.encrypt(&alice.fingerprint, TEXT, Some((&mallory, "")));
    let v = decrypt(&msg, &alice.secret, &[&gpg.export_public(&bob)]);
    assert_eq!(v["ok"]["signature"]["status"], "unknownSigner");
    assert_eq!(v["ok"]["signature"]["issuer"], mallory);
}

/// A GnuPG key with a passphrase (what someone brings from keys.openpgp.org or their laptop): import, decrypt
/// GnuPG's AEAD (OCB) messages to it, and sign messages GnuPG verifies.
#[test]
fn import_passphrase_protected_gnupg_key() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let own = gpg.gen_key("Own <own@example.org>", "correct horse", "never");
    let armored = gpg.export_secret(&own, "correct horse");
    assert!(armored.contains("BEGIN PGP PRIVATE KEY BLOCK"));

    assert_eq!(error_code(json!({"op":"importSecret","armored":armored,"passphrase":"wrong"})), "wrongPassphrase");
    let imported = ok(json!({"op":"importSecret","armored":armored,"passphrase":"correct horse"}));
    assert_eq!(imported["key"]["fingerprint"], own);
    assert_eq!(imported["key"]["userIds"][0], "Own <own@example.org>");
    let secret = imported["secretKey"].as_str().unwrap();

    let friend = gpg.gen_key("Friend <f@example.org>", "", "never");
    let from_gpg = gpg.encrypt(&own, TEXT, Some((&friend, "")));
    assert!(gpg.packets(&from_gpg).contains("aead encrypted packet"), "GnuPG should use its OCB packet here");
    let v = decrypt(&from_gpg, secret, &[&gpg.export_public(&friend)]);
    assert_eq!(v["ok"]["text"], TEXT, "{v}");
    assert_eq!(v["ok"]["signature"]["status"], "verified");

    let to_gpg = encrypt(TEXT, &[&gpg.export_public(&friend)], secret);
    let out = gpg.decrypt(&to_gpg, "");
    assert!(out.success && gpg_says(&out, "GOODSIG"), "{}", out.stderr);
    assert!(out.stderr.lines().any(|l| l.starts_with("[GNUPG:] VALIDSIG") && l.ends_with(&own)), "{}", out.stderr);
}

/// Export with a new passphrase, then GnuPG imports it and decrypts with it.
#[test]
fn exported_private_key_opens_in_gnupg() {
    if !gpg_available() {
        return;
    }
    let alice = generate("Alice");
    // Too short to protect a file that sits in Files or mail.
    let short = json!({"op":"exportSecret","secretKey":alice.secret,"passphrase":"new pass 1"});
    assert_eq!(error_code(short), "weakPassphrase");
    let exported = ok(json!({"op":"exportSecret","secretKey":alice.secret,"passphrase":"new pass phrase"}));
    let exported = exported["armored"].as_str().unwrap();
    assert!(exported.contains("BEGIN PGP PRIVATE KEY BLOCK"));
    // Protected: importing it back needs the passphrase.
    assert_eq!(error_code(json!({"op":"importSecret","armored":exported,"passphrase":""})), "wrongPassphrase");

    let gpg = Gpg::new();
    gpg.import(exported, "new pass phrase");
    let listing = gpg.run(&["--list-packets"], exported.as_bytes());
    let packets = String::from_utf8_lossy(&listing.stdout).into_owned();
    assert!(packets.contains("iter+salt S2K") && packets.contains("hash: 8"), "{packets}"); // 8 = SHA-256
    assert!(packets.contains("protect count: 65011712"), "{packets}"); // count byte 255, the maximum
    // To someone on GnuPG 2.4 (no post-quantum key), so Alice's own copy uses her classic subkey, which GnuPG reads.
    let other = Gpg::new();
    let friend = other.gen_key("Friend <f@example.org>", "", "never");
    let msg = encrypt(TEXT, &[&other.export_public(&friend)], &alice.secret);
    assert!(!gpg.decrypt(&msg, "not it").success);
    let out = gpg.decrypt(&msg, "new pass phrase");
    assert!(out.success, "{}", out.stderr);
    assert_eq!(String::from_utf8(out.stdout.clone()).unwrap(), TEXT);

    // And the export imports back unchanged.
    let back = ok(json!({"op":"importSecret","armored":exported,"passphrase":"new pass phrase"}));
    assert_eq!(back["key"]["fingerprint"], alice.fingerprint);
}

#[test]
fn expired_and_revoked_keys_are_refused() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Short <s@example.org>", "", "seconds=1");
    std::thread::sleep(std::time::Duration::from_secs(2));
    assert_eq!(error_code(json!({"op":"inspectPublic","armored":gpg.export_public(&fp)})), "expired");

    let fp = gpg.gen_key("Gone <g@example.org>", "", "never");
    let rev = std::fs::read_to_string(gpg.home.join("openpgp-revocs.d").join(format!("{fp}.rev"))).unwrap();
    gpg.import(&rev.replace(":-----BEGIN", "-----BEGIN"), "");
    assert_eq!(error_code(json!({"op":"inspectPublic","armored":gpg.export_public(&fp)})), "revoked");
}

#[test]
fn gnupg_public_key_is_minimized_and_usable() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Bob <bob@example.org>", "", "never");
    let info = ok(json!({"op":"inspectPublic","armored":gpg.export_public(&fp)}));
    assert_eq!(info["fingerprint"], fp);
    // GnuPG still reads the reduced key and can encrypt to it.
    let other = Gpg::new();
    other.import(info["publicKey"].as_str().unwrap(), "");
    let out = other.run(&["--armor", "--encrypt", "--recipient", &fp], b"x");
    assert!(out.success, "{}", out.stderr);
}

#[test]
fn sha1_self_signatures_are_refused() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let sha1 = ["--passphrase", "", "--cert-digest-algo", "SHA1"];
    for (uid, algo, sub) in
        [("Old <old@example.org>", "rsa2048", "rsa2048"), ("Older <o@example.org>", "ed25519", "cv25519")]
    {
        let out = gpg.run(&[&sha1[..], &["--quick-gen-key", uid, algo, "default", "never"]].concat(), b"");
        assert!(out.success, "{}", out.stderr);
        let listing = String::from_utf8(gpg.run(&["--with-colons", "--list-keys", uid], b"").stdout).unwrap();
        let fp = listing.lines().find(|l| l.starts_with("fpr:")).unwrap().split(':').nth(9).unwrap().to_owned();
        let out = gpg.run(&[&sha1[..], &["--quick-add-key", &fp, sub, "encr", "never"]].concat(), b"");
        assert!(out.success, "{}", out.stderr);
        let public = gpg.export_public(&fp);
        assert!(gpg.packets(&public).contains("digest algo 2"), "{algo}: not a SHA-1 key");
        assert_eq!(error_code(json!({"op":"inspectPublic","armored":public})), "weakHash", "{algo}");
    }
}

/// A key message carries one user ID, not every name and address on the key.
#[test]
fn shared_key_carries_only_the_primary_user_id() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Bob <bob@example.org>", "", "never");
    let out = gpg.run(&["--passphrase", "", "--quick-add-uid", &fp, "Robert Work <robert@work.example>"], b"");
    assert!(out.success, "{}", out.stderr);
    let out = gpg.run(&["--passphrase", "", "--quick-set-primary-uid", &fp, "Bob <bob@example.org>"], b"");
    assert!(out.success, "{}", out.stderr);
    let info = ok(json!({"op":"inspectPublic","armored":gpg.export_public(&fp)}));
    assert_eq!(info["userIds"].as_array().unwrap().len(), 2, "{info}");
    assert_eq!(info["sharedUserId"], "Bob <bob@example.org>");
    let shared = info["publicKey"].as_str().unwrap();
    let again = ok(json!({"op":"inspectPublic","armored":shared}));
    assert_eq!(again["userIds"], json!(["Bob <bob@example.org>"]));
    assert!(!gpg.packets(shared).contains("robert@work"));
    // GnuPG still imports it and encrypts to it.
    let other = Gpg::new();
    other.import(shared, "");
    assert!(other.run(&["--armor", "--encrypt", "--recipient", &fp], b"x").success);
}

/// When the own key expires, sending stops (nothing goes out in plaintext either; the app refuses), but what was
/// sent to it still opens.
#[test]
fn expired_own_key_still_decrypts() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Short <s@example.org>", "", "seconds=4");
    let secret = ok(json!({"op":"importSecret","armored":gpg.export_secret(&fp, ""),"passphrase":""}))["secretKey"]
        .as_str()
        .unwrap()
        .to_owned();
    let public = gpg.export_public(&fp);
    let alice = generate("Alice");
    let msg = encrypt("before it expired", &[&public], &alice.secret);
    std::thread::sleep(std::time::Duration::from_secs(5));

    let status = ok(json!({"op":"ownKeyStatus","secretKey":secret}));
    assert_eq!(status["problem"], "expired", "{status}");
    assert_eq!(status["key"]["fingerprint"], fp);
    assert_eq!(decrypt(&msg, &secret, &[&alice.public])["ok"]["text"], "before it expired");
    let refused = json!({"op":"encrypt","text":"x","recipients":[alice.public],"secretKey":secret});
    assert_eq!(error_code(refused), "expired");
}

#[test]
fn text_notations_ride_in_the_signature() {
    let bob = generate("Bob");
    let alice = generate("Alice");
    let entities = json!({ "name": "entities@lumigram.lumysia.net", "value": "[[\"e\",0,2,\"5368324170671202286\"],[\"b\",2,2]]" });
    let request = json!({ "op": "encrypt", "text": "😭喵喵", "recipients": [bob.public], "secretKey": alice.secret, "notations": [entities] });
    let message = ok(request)["message"].as_str().unwrap().to_owned();
    let out = decrypt(&message, &bob.secret, &[&alice.public]);
    assert_eq!(out["ok"]["text"], "😭喵喵");
    assert_eq!(out["ok"]["notations"], json!([entities]));
    // Without notations a message carries none.
    let plain = decrypt(&encrypt(TEXT, &[&bob.public], &alice.secret), &bob.secret, &[&alice.public]);
    assert_eq!(plain["ok"]["notations"], json!([]));
    // A bad notation name is refused, never sent without it.
    let bad = json!({ "op": "encrypt", "text": "hi", "recipients": [bob.public], "secretKey": alice.secret, "notations": [{ "name": "entities", "value": "[]" }] });
    assert_eq!(error_code(bad), "badRequest");

    if !gpg_available() {
        return;
    }
    // GnuPG reads the same message as the plain text it is, signature intact.
    let gpg = Gpg::new();
    let carol = gpg.gen_key("Carol <carol@example.org>", "", "never");
    gpg.import(&alice.public, "");
    let request = json!({ "op": "encrypt", "text": "😭喵喵", "recipients": [gpg.export_public(&carol)], "secretKey": alice.secret, "notations": [entities] });
    let out = gpg.decrypt(ok(request)["message"].as_str().unwrap(), "");
    assert!(out.success, "{}", out.stderr);
    assert_eq!(String::from_utf8(out.stdout.clone()).unwrap(), "😭喵喵");
    assert!(gpg_says(&out, "GOODSIG"), "{}", out.stderr);
}

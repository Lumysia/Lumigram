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

    let messages = encrypt(TEXT, &[&gpg.export_public(&bob)], &alice.secret);
    assert_eq!(messages.len(), 1);
    let out = gpg.decrypt(&messages[0], "");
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
    let packets = gpg.packets(&messages[0]);
    assert!(packets.contains("encrypted data packet") && packets.contains("mdc_method: 2"), "{packets}");
    // Encrypted to the sender too.
    assert_eq!(decrypt(&messages[0], &alice.secret, &[&alice.public])["ok"]["text"], TEXT);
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
    let own = gpg.gen_key("Livy <own@example.org>", "correct horse", "never");
    let armored = gpg.export_secret(&own, "correct horse");
    assert!(armored.contains("BEGIN PGP PRIVATE KEY BLOCK"));

    assert_eq!(error_code(json!({"op":"importSecret","armored":armored,"passphrase":"wrong"})), "wrongPassphrase");
    let imported = ok(json!({"op":"importSecret","armored":armored,"passphrase":"correct horse"}));
    assert_eq!(imported["key"]["fingerprint"], own);
    assert_eq!(imported["key"]["userIds"][0], "Livy <own@example.org>");
    let secret = imported["secretKey"].as_str().unwrap();

    let friend = gpg.gen_key("Friend <f@example.org>", "", "never");
    let from_gpg = gpg.encrypt(&own, TEXT, Some((&friend, "")));
    assert!(gpg.packets(&from_gpg).contains("aead encrypted packet"), "GnuPG should use its OCB packet here");
    let v = decrypt(&from_gpg, secret, &[&gpg.export_public(&friend)]);
    assert_eq!(v["ok"]["text"], TEXT, "{v}");
    assert_eq!(v["ok"]["signature"]["status"], "verified");

    let to_gpg = encrypt(TEXT, &[&gpg.export_public(&friend)], secret);
    let out = gpg.decrypt(&to_gpg[0], "");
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
    let exported = ok(json!({"op":"exportSecret","secretKey":alice.secret,"passphrase":"new pass"}));
    let exported = exported["armored"].as_str().unwrap();
    assert!(exported.contains("BEGIN PGP PRIVATE KEY BLOCK"));
    // Protected: importing it back needs the passphrase.
    assert_eq!(error_code(json!({"op":"importSecret","armored":exported,"passphrase":""})), "wrongPassphrase");

    let gpg = Gpg::new();
    gpg.import(exported, "new pass");
    let listing = gpg.run(&["--list-packets"], exported.as_bytes());
    let packets = String::from_utf8_lossy(&listing.stdout).into_owned();
    assert!(packets.contains("iter+salt S2K") && packets.contains("hash: 8"), "{packets}"); // 8 = SHA-256
    let msg = encrypt(TEXT, &[&alice.public], &alice.secret);
    assert!(!gpg.decrypt(&msg[0], "not it").success);
    let out = gpg.decrypt(&msg[0], "new pass");
    assert!(out.success, "{}", out.stderr);
    assert_eq!(String::from_utf8(out.stdout.clone()).unwrap(), TEXT);

    // And the export imports back unchanged.
    let back = ok(json!({"op":"importSecret","armored":exported,"passphrase":"new pass"}));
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

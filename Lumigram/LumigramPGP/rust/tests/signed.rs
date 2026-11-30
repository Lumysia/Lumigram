//! Cleartext-signed messages, key transitions vouched for by an earlier key, and the search index through the FFI.

mod common;

use common::*;
use serde_json::json;

#[test]
fn gnupg_cleartext_signature_is_verified() {
    if !gpg_available() {
        return;
    }
    let gpg = Gpg::new();
    let fp = gpg.gen_key("Carol <carol@example.org>", "pw", "never");
    let public = gpg.export_public(&fp);
    let text = "Meet at 7.\n- bring the keys\n第二行";
    let signed = String::from_utf8(gpg.run(&["--passphrase", "pw", "--clearsign"], text.as_bytes()).stdout).unwrap();
    assert!(signed.starts_with("-----BEGIN PGP SIGNED MESSAGE-----"), "{signed}");

    let v = ok(json!({ "op": "verifyClearsigned", "text": signed, "senders": [public] }));
    assert_eq!(v["signature"]["status"], "verified", "{v}");
    assert_eq!(v["signature"]["fingerprint"], fp.as_str());
    assert_eq!(v["text"], text);

    let stranger = generate("Stranger");
    let v = ok(json!({ "op": "verifyClearsigned", "text": signed, "senders": [stranger.public] }));
    assert_eq!(v["signature"]["status"], "unknownSigner", "{v}");

    let forged = signed.replace("Meet at 7.", "Meet at 9.");
    let v = ok(json!({ "op": "verifyClearsigned", "text": forged, "senders": [public] }));
    assert_eq!(v["signature"]["status"], "bad", "{v}");
    assert_eq!(v["text"], "Meet at 9.\n- bring the keys\n第二行", "the text is shown, marked as not verified");

    for broken in ["-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\nhi\n", "hello"] {
        assert_eq!(error_code(json!({ "op": "verifyClearsigned", "text": broken, "senders": [] })), "malformed");
    }
}

#[test]
fn new_key_vouched_for_by_the_earlier_one() {
    let old = generate("Alice");
    let new = generate("Alice");
    let shared = ok(json!({ "op": "shareKey", "secretKey": new.secret, "certifiers": [old.secret] }))["publicKey"]
        .as_str()
        .unwrap()
        .to_owned();
    // Still the same key to everyone else.
    let info = ok(json!({ "op": "inspectPublic", "armored": shared }));
    assert_eq!(info["fingerprint"], new.fingerprint.as_str());

    let v = ok(json!({ "op": "certifiedBy", "armored": shared, "certifiers": [old.public] }));
    assert_eq!(v["fingerprints"], json!([old.fingerprint]));

    // Another key, or the key itself, vouches for nothing.
    let other = generate("Mallory");
    let v = ok(json!({ "op": "certifiedBy", "armored": shared, "certifiers": [other.public, new.public] }));
    assert_eq!(v["fingerprints"], json!([]));
    // A key shared without certifiers carries none.
    let plain = ok(json!({ "op": "shareKey", "secretKey": new.secret }))["publicKey"].as_str().unwrap().to_owned();
    let v = ok(json!({ "op": "certifiedBy", "armored": plain, "certifiers": [old.public] }));
    assert_eq!(v["fingerprints"], json!([]));
    // Someone else certifying our new key doesn't make it ours.
    let mallory = ok(json!({ "op": "shareKey", "secretKey": other.secret, "certifiers": [other.secret] }));
    let v = ok(json!({ "op": "certifiedBy", "armored": mallory["publicKey"], "certifiers": [old.public] }));
    assert_eq!(v["fingerprints"], json!([]));
}

#[test]
fn gnupg_imports_the_vouched_key_with_its_certification() {
    if !gpg_available() {
        return;
    }
    let old = generate("Alice");
    let new = generate("Alice");
    let shared = ok(json!({ "op": "shareKey", "secretKey": new.secret, "certifiers": [old.secret] }))["publicKey"]
        .as_str()
        .unwrap()
        .to_owned();
    let gpg = Gpg::new();
    gpg.import(&old.public, "");
    gpg.import(&shared, "");
    let out = gpg.run(&["--with-colons", "--check-signatures", &new.fingerprint], b"");
    let listing = String::from_utf8_lossy(&out.stdout);
    let old_id = &old.fingerprint[24..];
    assert!(
        listing.lines().any(|l| l.starts_with("sig:!:") && l.contains(old_id)),
        "certification by the old key should verify in GnuPG:\n{listing}"
    );
}

#[test]
fn search_index_through_the_ffi() {
    let path = std::env::temp_dir().join(format!("lgidx-ffi-{}", std::process::id()));
    let _ = std::fs::remove_file(&path);
    let key = "0f".repeat(32);
    ok(json!({ "op": "indexAdd", "path": path, "key": key, "records": [
        { "account": 7, "chat": 42, "id": 1, "timestamp": 10, "text": "The wifi password is in the drawer" },
        { "account": 7, "chat": 43, "id": 5, "timestamp": 20, "text": "密码在抽屉里" },
    ]}));
    let hits = ok(
        json!({ "op": "indexSearch", "path": path, "key": key, "query": "password", "account": 7, "chat": null, "limit": 20 }),
    );
    assert_eq!(hits["hits"][0]["chat"], 42, "{hits}");
    let hits = ok(
        json!({ "op": "indexSearch", "path": path, "key": key, "query": "密码", "account": 7, "chat": 43, "limit": 20 }),
    );
    assert_eq!(hits["hits"][0]["id"], 5, "{hits}");
    ok(json!({ "op": "indexRemove", "path": path, "key": key, "account": 7, "chats": [43], "messages": null }));
    let hits = ok(
        json!({ "op": "indexSearch", "path": path, "key": key, "query": "密码", "account": 7, "chat": null, "limit": 20 }),
    );
    assert_eq!(hits["hits"], json!([]));
    ok(json!({ "op": "indexRemove", "path": path, "key": key, "account": 7, "chats": null, "messages": [[42, 1]] }));
    let hits = ok(
        json!({ "op": "indexSearch", "path": path, "key": key, "query": "wifi", "account": 7, "chat": null, "limit": 20 }),
    );
    assert_eq!(hits["hits"], json!([]));
    assert_eq!(
        error_code(
            json!({ "op": "indexSearch", "path": path, "key": "zz", "query": "x", "account": 7, "chat": null, "limit": 1 })
        ),
        "badRequest"
    );
    let _ = std::fs::remove_file(&path);
}

#[test]
fn clearsigned_notice_round_trip() {
    let alice = generate("Alice");
    let bob = generate("Bob");
    let text = "✅ Lumigram: verified\nAAAA\nBBBB";
    let armored = ok(json!({ "op": "clearsign", "text": text, "secretKey": alice.secret }))["armored"]
        .as_str()
        .unwrap()
        .to_owned();
    assert!(armored.starts_with("-----BEGIN PGP SIGNED MESSAGE-----"));
    let v = ok(json!({ "op": "verifyClearsigned", "text": armored, "senders": [alice.public] }));
    assert_eq!(v["text"], text);
    assert_eq!(v["signature"]["status"], "verified");
    assert_eq!(v["signature"]["fingerprint"], alice.fingerprint.as_str());
    // Someone else's key doesn't vouch for it, and a changed text doesn't verify.
    let v = ok(json!({ "op": "verifyClearsigned", "text": armored, "senders": [bob.public] }));
    assert_ne!(v["signature"]["status"], "verified");
    let tampered = armored.replace("AAAA", "CCCC");
    let v = call(json!({ "op": "verifyClearsigned", "text": tampered, "senders": [alice.public] }));
    assert_ne!(v["ok"]["signature"]["status"], "verified", "{v}");
}

//! Emoji verification through the C interface, both sides as the app drives them.

mod common;

use common::*;
use serde_json::{Value, json};

const A: &str = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
const B: &str = "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB";

fn keypair() -> (String, String) {
    let v = ok(json!({ "op": "sasKeypair" }));
    (v["secret"].as_str().unwrap().to_owned(), v["publicKey"].as_str().unwrap().to_owned())
}

fn transaction(a: &str, b: &str) -> Value {
    json!({ "id": "x1", "initiatorFingerprint": A, "initiatorKey": a, "responderFingerprint": B, "responderKey": b })
}

#[test]
fn a_full_exchange() {
    let start = r#"{"v":1,"t":"x1","from":"A","to":"B"}"#;
    let (a_secret, a_public) = keypair();
    let (b_secret, b_public) = keypair();
    // B commits before seeing A's key; A checks B's key against it once it arrives.
    let commitment = ok(json!({ "op": "sasCommitment", "publicKey": b_public, "start": start }))["commitment"].clone();
    let check =
        ok(json!({ "op": "sasCheckCommitment", "publicKey": b_public, "start": start, "commitment": commitment }));
    assert_eq!(check["matches"], true);
    let (_, other) = keypair();
    let check = ok(json!({ "op": "sasCheckCommitment", "publicKey": other, "start": start, "commitment": commitment }));
    assert_eq!(check["matches"], false, "a key swapped after the commitment");

    let t = transaction(&a_public, &b_public);
    let on_a =
        ok(json!({ "op": "sasEmoji", "secret": a_secret, "theirKey": b_public, "transaction": t }))["emoji"].clone();
    let on_b =
        ok(json!({ "op": "sasEmoji", "secret": b_secret, "theirKey": a_public, "transaction": t }))["emoji"].clone();
    assert_eq!(on_a, on_b);
    assert_eq!(on_a.as_array().unwrap().len(), 7);

    let mac = ok(json!({ "op": "sasMac", "secret": b_secret, "theirKey": a_public, "transaction": t, "sender": B, "receiver": A }))["mac"].clone();
    let verify = |sender: &str, mac: &Value| {
        ok(json!({ "op": "sasVerifyMac", "secret": a_secret, "theirKey": b_public, "transaction": t, "sender": sender, "receiver": A, "mac": mac }))["matches"].clone()
    };
    assert_eq!(verify(B, &mac), true);
    assert_eq!(verify(A, &mac), false);
    assert_eq!(verify(B, &json!("not hex")), false);
}

#[test]
fn bad_keys_are_refused() {
    let (a_secret, a_public) = keypair();
    let zero = "0".repeat(64);
    let v = call(
        json!({ "op": "sasEmoji", "secret": a_secret, "theirKey": zero, "transaction": transaction(&a_public, &zero) }),
    );
    assert_eq!(v["error"]["code"], "malformed", "{v}");
    let v = call(
        json!({ "op": "sasEmoji", "secret": "12", "theirKey": a_public, "transaction": transaction(&a_public, &a_public) }),
    );
    assert_eq!(v["error"]["code"], "badRequest", "{v}");
}

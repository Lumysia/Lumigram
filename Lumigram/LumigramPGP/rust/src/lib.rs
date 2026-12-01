//! OpenPGP for Lumigram's encrypted messages, on rPGP, behind a two-function C ABI.
//!
//! `lumigram_pgp_call` takes a JSON request and returns a JSON response, so the ABI stays two functions however
//! many operations there are, and Swift decodes with Codable. Every message a chat partner sends is parsed here
//! automatically, so a panic must never take the app (or the notification extension) down: the crate builds with
//! `panic=unwind` and every call runs under `catch_unwind`.

mod cert;
mod error;
pub mod files;
pub mod index;
pub mod ops;
pub mod sas;

use std::panic::{AssertUnwindSafe, catch_unwind};

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use zeroize::Zeroize;

pub use error::{Code, Failure};

/// Requests larger than this are refused before parsing.
pub const MAX_REQUEST: usize = 2 * 1024 * 1024;

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", rename_all_fields = "camelCase", deny_unknown_fields)]
enum Request {
    Generate {
        user_id: String,
    },
    ImportSecret {
        armored: String,
        passphrase: String,
    },
    ExportSecret {
        secret_key: String,
        passphrase: String,
    },
    InspectPublic {
        armored: String,
    },
    OwnKeyStatus {
        secret_key: String,
    },
    WithPqSubkey {
        secret_key: String,
    },
    Encrypt {
        text: String,
        recipients: Vec<String>,
        secret_key: String,
        chat: Option<String>,
        #[serde(default)]
        notations: Vec<ops::NamedValue>,
    },
    Decrypt {
        message: String,
        secret_key: String,
        senders: Vec<String>,
        chat: Option<String>,
    },
    SafetyCode {
        a: String,
        b: String,
    },
    EncryptFile {
        input: String,
        output: String,
        recipients: Vec<String>,
        secret_key: String,
        #[serde(default)]
        notations: Vec<ops::NamedValue>,
    },
    DecryptFile {
        input: String,
        output: String,
        secret_keys: Vec<String>,
        senders: Vec<String>,
        chat: Option<String>,
        /// A smaller cap on the decrypted size (files decrypted without a tap).
        max_output: Option<u64>,
    },
    Clearsign {
        text: String,
        secret_key: String,
    },
    VerifyClearsigned {
        text: String,
        senders: Vec<String>,
    },
    ShareKey {
        secret_key: String,
        #[serde(default)]
        certifiers: Vec<String>,
    },
    CertifiedBy {
        armored: String,
        certifiers: Vec<String>,
    },
    MergePublic {
        stored: String,
        incoming: String,
    },
    IndexAdd {
        path: String,
        key: String,
        records: Vec<index::Record>,
    },
    IndexSearch {
        path: String,
        key: String,
        query: String,
        account: i64,
        chat: Option<i64>,
        limit: usize,
    },
    SasKeypair,
    VerifyNoteSecret,
    VerifyNoteMac {
        secret: String,
        scanner: String,
        shown: String,
    },
    VerifyNoteCheck {
        secret: String,
        scanner: String,
        shown: String,
        mac: String,
    },
    SasCommitment {
        public_key: String,
        start: String,
    },
    SasCheckCommitment {
        public_key: String,
        start: String,
        commitment: String,
    },
    SasEmoji {
        secret: String,
        their_key: String,
        transaction: SasTransaction,
    },
    SasMac {
        secret: String,
        their_key: String,
        transaction: SasTransaction,
        sender: String,
        receiver: String,
    },
    SasVerifyMac {
        secret: String,
        their_key: String,
        transaction: SasTransaction,
        sender: String,
        receiver: String,
        mac: String,
    },
    IndexMessages {
        path: String,
        key: String,
        account: i64,
    },
    /// Removes an account's records: all of them, or those of `chats`, or the messages `(chat, id)`.
    IndexRemove {
        path: String,
        key: String,
        account: i64,
        chats: Option<Vec<i64>>,
        messages: Option<Vec<(i64, i32)>>,
    },
    #[cfg(test)]
    Panic,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct KeyInfoOut<'a> {
    fingerprint: &'a str,
    user_ids: &'a [String],
    shared_user_id: Option<&'a str>,
    created: u32,
    algorithm: &'a str,
    public_key: &'a str,
    pq: bool,
}

fn key_info(info: &ops::KeyInfo) -> Value {
    json!(KeyInfoOut {
        fingerprint: &info.fingerprint,
        user_ids: &info.user_ids,
        shared_user_id: info.shared_user_id.as_deref(),
        created: info.created,
        algorithm: &info.algorithm,
        public_key: &info.public_key,
        pq: info.pq,
    })
}

fn secret_info(info: ops::SecretInfo) -> Value {
    json!({ "secretKey": info.secret_key, "key": key_info(&info.info) })
}

/// Runs `f` and wipes the secrets the request carried, whatever the outcome.
fn wiping<T>(secrets: &mut [&mut String], f: impl FnOnce(&[&mut String]) -> T) -> T {
    let result = f(secrets);
    for s in secrets.iter_mut() {
        s.zeroize();
    }
    result
}

fn signature_json(status: ops::SignatureStatus) -> Value {
    match status {
        ops::SignatureStatus::Verified { fingerprint, addressed } => {
            json!({ "status": "verified", "fingerprint": fingerprint, "addressed": addressed })
        }
        ops::SignatureStatus::Readdressed(fp) => json!({ "status": "readdressed", "fingerprint": fp }),
        ops::SignatureStatus::Unsigned => json!({ "status": "unsigned" }),
        ops::SignatureStatus::UnknownSigner(issuer) => json!({ "status": "unknownSigner", "issuer": issuer }),
        ops::SignatureStatus::Bad => json!({ "status": "bad" }),
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct SasTransaction {
    id: String,
    initiator_fingerprint: String,
    initiator_key: String,
    responder_fingerprint: String,
    responder_key: String,
}

impl SasTransaction {
    fn view(&self) -> sas::Transaction<'_> {
        sas::Transaction {
            id: &self.id,
            initiator_fingerprint: &self.initiator_fingerprint,
            initiator_key: &self.initiator_key,
            responder_fingerprint: &self.responder_fingerprint,
            responder_key: &self.responder_key,
        }
    }
}

fn handle(request: Request) -> Result<Value, Failure> {
    Ok(match request {
        Request::Generate { user_id } => secret_info(ops::generate(&user_id)?),
        Request::ImportSecret { mut armored, mut passphrase } => {
            secret_info(wiping(&mut [&mut armored, &mut passphrase], |s| ops::import_secret(s[0], s[1]))?)
        }
        Request::ExportSecret { mut secret_key, mut passphrase } => {
            json!({ "armored": wiping(&mut [&mut secret_key, &mut passphrase], |s| ops::export_secret(s[0], s[1]))? })
        }
        Request::InspectPublic { armored } => key_info(&ops::inspect_public(&armored)?),
        Request::OwnKeyStatus { mut secret_key } => {
            let status = wiping(&mut [&mut secret_key], |s| ops::own_key_status(s[0]))?;
            json!({ "key": key_info(&status.info), "problem": status.problem })
        }
        Request::WithPqSubkey { mut secret_key } => {
            let (info, added) = wiping(&mut [&mut secret_key], |s| ops::with_pq_subkey(s[0]))?;
            let mut value = secret_info(info);
            value["added"] = json!(added);
            value
        }
        Request::Encrypt { text, recipients, mut secret_key, chat, notations } => {
            let e = wiping(&mut [&mut secret_key], |s| {
                ops::encrypt(&text, &recipients, s[0], chat.as_deref(), &notations)
            })?;
            json!({ "message": e.message, "quantumSafe": e.quantum_safe })
        }
        Request::Decrypt { message, mut secret_key, senders, chat } => {
            let d = wiping(&mut [&mut secret_key], |s| ops::decrypt(&message, s[0], &senders, chat.as_deref()))?;
            json!({
                "text": d.text,
                "signature": signature_json(d.signature),
                "quantumSafe": d.quantum_safe,
                "recipients": d.recipients,
                "notations": d.notations,
            })
        }
        Request::SafetyCode { a, b } => json!({ "code": ops::safety_code(&a, &b)? }),
        Request::EncryptFile { input, output, recipients, mut secret_key, notations } => {
            let size = wiping(&mut [&mut secret_key], |s| {
                files::encrypt_file(input.as_ref(), output.as_ref(), &recipients, s[0], &notations)
            })?;
            json!({ "size": size })
        }
        Request::DecryptFile { input, output, mut secret_keys, senders, chat, max_output } => {
            let mut refs: Vec<&mut String> = secret_keys.iter_mut().collect();
            let d = wiping(&mut refs, |s| {
                let keys: Vec<&str> = s.iter().map(|k| k.as_str()).collect();
                files::decrypt_file(input.as_ref(), output.as_ref(), &keys, &senders, chat.as_deref(), max_output)
            })?;
            json!({
                "fileName": d.file_name,
                "size": d.size,
                "signature": signature_json(d.signature),
                "notations": d.notations,
                "quantumSafe": d.quantum_safe,
                "recipients": d.recipients,
            })
        }
        Request::Clearsign { text, mut secret_key } => {
            json!({ "armored": wiping(&mut [&mut secret_key], |s| ops::clearsign(&text, s[0]))? })
        }
        Request::VerifyClearsigned { text, senders } => {
            let c = ops::verify_clearsigned(&text, &senders)?;
            json!({ "text": c.text, "signature": signature_json(c.signature) })
        }
        Request::ShareKey { mut secret_key, mut certifiers } => {
            let mut secrets: Vec<&mut String> = std::iter::once(&mut secret_key).chain(certifiers.iter_mut()).collect();
            let armored = wiping(&mut secrets, |s| {
                let older: Vec<&str> = s[1..].iter().map(|k| k.as_str()).collect();
                ops::share_key(s[0], &older)
            })?;
            json!({ "publicKey": armored })
        }
        Request::CertifiedBy { armored, certifiers } => {
            json!({ "fingerprints": ops::certified_by(&armored, &certifiers)? })
        }
        Request::MergePublic { stored, incoming } => json!({ "publicKey": ops::merge_public(&stored, &incoming)? }),
        Request::IndexAdd { path, mut key, records } => {
            let k = wiping(&mut [&mut key], |s| index::IndexKey::from_hex(s[0]))?;
            index::add(path.as_ref(), &k, &records)?;
            json!({})
        }
        Request::IndexSearch { path, mut key, query, account, chat, limit } => {
            let k = wiping(&mut [&mut key], |s| index::IndexKey::from_hex(s[0]))?;
            json!({ "hits": index::search(path.as_ref(), &k, &query, account, chat, limit)? })
        }
        Request::VerifyNoteSecret => json!({ "secret": sas::note_secret() }),
        Request::VerifyNoteMac { mut secret, scanner, shown } => {
            json!({ "mac": wiping(&mut [&mut secret], |s| sas::note_mac(s[0], &scanner, &shown))? })
        }
        Request::VerifyNoteCheck { mut secret, scanner, shown, mac } => {
            json!({ "matches": wiping(&mut [&mut secret], |s| sas::check_note_mac(s[0], &scanner, &shown, &mac))? })
        }
        Request::SasKeypair => {
            let (secret, public) = sas::keypair();
            json!({ "secret": secret, "publicKey": public })
        }
        Request::SasCommitment { public_key, start } => json!({ "commitment": sas::commitment(&public_key, &start)? }),
        Request::SasCheckCommitment { public_key, start, commitment } => {
            json!({ "matches": sas::check_commitment(&public_key, &start, &commitment)? })
        }
        Request::SasEmoji { mut secret, their_key, transaction } => {
            let emoji = wiping(&mut [&mut secret], |s| sas::emoji(s[0], &their_key, &transaction.view()))?;
            json!({ "emoji": emoji })
        }
        Request::SasMac { mut secret, their_key, transaction, sender, receiver } => {
            let mac =
                wiping(&mut [&mut secret], |s| sas::mac(s[0], &their_key, &transaction.view(), &sender, &receiver))?;
            json!({ "mac": mac })
        }
        Request::SasVerifyMac { mut secret, their_key, transaction, sender, receiver, mac } => {
            let ok = wiping(&mut [&mut secret], |s| {
                sas::verify_mac(s[0], &their_key, &transaction.view(), &sender, &receiver, &mac)
            })?;
            json!({ "matches": ok })
        }
        Request::IndexMessages { path, mut key, account } => {
            let k = wiping(&mut [&mut key], |s| index::IndexKey::from_hex(s[0]))?;
            json!({ "messages": index::messages(path.as_ref(), &k, account)? })
        }
        Request::IndexRemove { path, mut key, account, chats, messages } => {
            let k = wiping(&mut [&mut key], |s| index::IndexKey::from_hex(s[0]))?;
            index::remove(path.as_ref(), &k, |r| {
                r.account == account
                    && match (&chats, &messages) {
                        (Some(chats), _) => chats.contains(&r.chat),
                        (None, Some(messages)) => messages.contains(&(r.chat, r.id)),
                        (None, None) => true,
                    }
            })?;
            json!({})
        }
        #[cfg(test)]
        Request::Panic => panic!("test panic"),
    })
}

/// Runs one request. Never panics: a panic inside becomes an `internal` error.
pub fn call(request: &[u8]) -> Vec<u8> {
    let response = catch_unwind(AssertUnwindSafe(|| {
        if request.len() > MAX_REQUEST {
            return Err(Failure::new(Code::TooLarge, "request too large"));
        }
        let parsed: Request =
            serde_json::from_slice(request).map_err(|e| Failure::new(Code::BadRequest, e.to_string()))?;
        handle(parsed)
    }))
    .unwrap_or_else(|_| Err(Failure::new(Code::Internal, "panic")));
    let value = match response {
        Ok(ok) => json!({ "ok": ok }),
        Err(failure) => json!({ "error": failure }),
    };
    serde_json::to_vec(&value).unwrap_or_else(|_| br#"{"error":{"code":"internal","detail":"encoding"}}"#.to_vec())
}

#[repr(C)]
pub struct LumigramPGPBuffer {
    pub ptr: *mut u8,
    pub len: usize,
}

/// # Safety
/// `request` must point to `length` readable bytes (or be null with `length` 0). The result must be passed to
/// `lumigram_pgp_free` exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumigram_pgp_call(request: *const u8, length: usize) -> LumigramPGPBuffer {
    // A panic message could quote parts of a message or key; keep it out of the device log. The hook is this
    // library's own: its std is private to it (see lto.bzl).
    static QUIET: std::sync::Once = std::sync::Once::new();
    QUIET.call_once(|| std::panic::set_hook(Box::new(|_| {})));
    let input: &[u8] = if request.is_null() || length == 0 {
        &[]
    } else {
        // SAFETY: the caller guarantees `length` readable bytes at `request`.
        unsafe { std::slice::from_raw_parts(request, length) }
    };
    let out = catch_unwind(|| call(input)).unwrap_or_default().into_boxed_slice();
    let len = out.len();
    LumigramPGPBuffer { ptr: Box::into_raw(out).cast::<u8>(), len }
}

/// Wipes and frees a response; it may hold decrypted text or a secret key.
///
/// # Safety
/// `buffer` must come from `lumigram_pgp_call` and not have been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lumigram_pgp_free(buffer: LumigramPGPBuffer) {
    if buffer.ptr.is_null() {
        return;
    }
    // SAFETY: `ptr`/`len` came from `Box::into_raw` of a boxed slice in `lumigram_pgp_call`.
    let mut boxed = unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(buffer.ptr, buffer.len)) };
    boxed.zeroize();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn response(request: &str) -> Value {
        serde_json::from_slice(&call(request.as_bytes())).unwrap()
    }

    #[test]
    fn panic_becomes_error() {
        let v = response(r#"{"op":"panic"}"#);
        assert_eq!(v["error"]["code"], "internal");
    }

    #[test]
    fn bad_json_is_an_error() {
        for input in ["", "{", "null", r#"{"op":"nope"}"#, r#"{"op":"generate"}"#, "\u{0}\u{1}"] {
            assert_eq!(response(input)["error"]["code"], "badRequest", "{input:?}");
        }
    }

    #[test]
    fn ffi_round_trip_and_null() {
        let req = br#"{"op":"safetyCode","a":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","b":"BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"}"#;
        unsafe {
            let buf = lumigram_pgp_call(req.as_ptr(), req.len());
            let v: Value = serde_json::from_slice(std::slice::from_raw_parts(buf.ptr, buf.len)).unwrap();
            assert_eq!(v["ok"]["code"].as_str().unwrap().len(), 71);
            lumigram_pgp_free(buf);
            let buf = lumigram_pgp_call(std::ptr::null(), 0);
            assert!(buf.len > 0);
            lumigram_pgp_free(buf);
        }
    }

    #[test]
    fn oversized_request_is_refused() {
        let big = vec![b' '; MAX_REQUEST + 1];
        let v: Value = serde_json::from_slice(&call(&big)).unwrap();
        assert_eq!(v["error"]["code"], "tooLarge");
    }
}

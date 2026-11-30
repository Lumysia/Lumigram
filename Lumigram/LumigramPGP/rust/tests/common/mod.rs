#![allow(dead_code)]

use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};

use serde_json::{Value, json};

/// A throwaway GnuPG home. Tests skip GnuPG checks only if `gpg` is missing and `LUMIGRAM_PGP_REQUIRE_GPG` is unset.
pub struct Gpg {
    pub home: PathBuf,
}

static COUNTER: AtomicUsize = AtomicUsize::new(0);

pub fn gpg_available() -> bool {
    let ok = Command::new("gpg").arg("--version").output().is_ok_and(|o| o.status.success());
    if !ok && std::env::var_os("LUMIGRAM_PGP_REQUIRE_GPG").is_some() {
        panic!("gpg is required");
    }
    ok
}

pub struct GpgOutput {
    pub stdout: Vec<u8>,
    pub stderr: String,
    pub success: bool,
}

impl Gpg {
    pub fn new() -> Gpg {
        let n = COUNTER.fetch_add(1, Ordering::SeqCst);
        let home = std::env::temp_dir().join(format!("lgpgp-{}-{n}", std::process::id()));
        let _ = std::fs::remove_dir_all(&home);
        std::fs::create_dir_all(&home).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&home, std::fs::Permissions::from_mode(0o700)).unwrap();
        }
        Gpg { home }
    }

    pub fn run(&self, args: &[&str], stdin: &[u8]) -> GpgOutput {
        let mut child = Command::new("gpg")
            .arg("--homedir")
            .arg(&self.home)
            .args(["--batch", "--yes", "--pinentry-mode", "loopback", "--trust-model", "always", "--status-fd", "2"])
            .args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("spawn gpg");
        child.stdin.take().unwrap().write_all(stdin).unwrap();
        let out = child.wait_with_output().unwrap();
        GpgOutput {
            stdout: out.stdout,
            stderr: String::from_utf8_lossy(&out.stderr).into_owned(),
            success: out.status.success(),
        }
    }

    fn ok(&self, args: &[&str], stdin: &[u8]) -> GpgOutput {
        let out = self.run(args, stdin);
        assert!(out.success, "gpg {args:?} failed:\n{}", out.stderr);
        out
    }

    /// Ed25519 primary + Cv25519 subkey, as `gpg --quick-gen-key ... future-default` makes them.
    pub fn gen_key(&self, uid: &str, passphrase: &str, expire: &str) -> String {
        self.ok(&["--passphrase", passphrase, "--quick-gen-key", uid, "future-default", "default", expire], b"");
        let out = self.ok(&["--with-colons", "--list-keys", uid], b"");
        let listing = String::from_utf8(out.stdout).unwrap();
        listing.lines().find(|l| l.starts_with("fpr:")).unwrap().split(':').nth(9).unwrap().to_owned()
    }

    pub fn export_public(&self, fp: &str) -> String {
        String::from_utf8(self.ok(&["--armor", "--export", fp], b"").stdout).unwrap()
    }

    pub fn export_secret(&self, fp: &str, passphrase: &str) -> String {
        String::from_utf8(self.ok(&["--passphrase", passphrase, "--armor", "--export-secret-keys", fp], b"").stdout)
            .unwrap()
    }

    pub fn import(&self, armored: &str, passphrase: &str) {
        self.ok(&["--passphrase", passphrase, "--import"], armored.as_bytes());
    }

    pub fn encrypt(&self, to: &str, text: &str, signer: Option<(&str, &str)>) -> String {
        let mut args = vec!["--armor", "--encrypt", "--recipient", to];
        if let Some((fp, pw)) = signer {
            args.extend(["--sign", "--local-user", fp, "--passphrase", pw]);
        }
        String::from_utf8(self.ok(&args, text.as_bytes()).stdout).unwrap()
    }

    pub fn decrypt(&self, armored: &str, passphrase: &str) -> GpgOutput {
        self.run(&["--passphrase", passphrase, "--decrypt"], armored.as_bytes())
    }

    pub fn packets(&self, armored: &str) -> String {
        self.run(&["--list-packets"], armored.as_bytes()).stdout.iter().map(|&b| b as char).collect()
    }
}

impl Drop for Gpg {
    fn drop(&mut self) {
        let _ = Command::new("gpgconf").arg("--homedir").arg(&self.home).args(["--kill", "gpg-agent"]).output();
        let _ = std::fs::remove_dir_all(&self.home);
    }
}

pub fn call(request: Value) -> Value {
    serde_json::from_slice(&lumigram_pgp::call(&serde_json::to_vec(&request).unwrap())).unwrap()
}

pub fn ok(request: Value) -> Value {
    let v = call(request.clone());
    assert!(v.get("ok").is_some(), "{} failed: {v}", request["op"]);
    v["ok"].clone()
}

pub fn error_code(request: Value) -> String {
    let v = call(request.clone());
    v["error"]["code"].as_str().unwrap_or_else(|| panic!("{} should fail, got {v}", request["op"])).to_owned()
}

pub struct Key {
    pub secret: String,
    pub public: String,
    pub fingerprint: String,
}

pub fn generate(name: &str) -> Key {
    let v = ok(json!({ "op": "generate", "userId": name }));
    Key {
        secret: v["secretKey"].as_str().unwrap().to_owned(),
        public: v["key"]["publicKey"].as_str().unwrap().to_owned(),
        fingerprint: v["key"]["fingerprint"].as_str().unwrap().to_owned(),
    }
}

/// One armored message (it must fit one Telegram message).
pub fn encrypt(text: &str, to: &[&str], signer: &str) -> String {
    encrypt_full(text, to, signer)["message"].as_str().unwrap().to_owned()
}

pub fn encrypt_full(text: &str, to: &[&str], signer: &str) -> Value {
    ok(json!({ "op": "encrypt", "text": text, "recipients": to, "secretKey": signer }))
}

pub fn decrypt(message: &str, secret: &str, senders: &[&str]) -> Value {
    call(json!({ "op": "decrypt", "message": message, "secretKey": secret, "senders": senders }))
}

const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub fn base64(data: &[u8]) -> String {
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |acc, (i, &b)| acc | (u32::from(b) << (16 - 8 * i)));
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(B64[((n >> (18 - 6 * i)) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

pub fn unbase64(text: &str) -> Vec<u8> {
    let vals: Vec<u32> = text.bytes().filter_map(|c| B64.iter().position(|&b| b == c).map(|p| p as u32)).collect();
    let mut out = Vec::new();
    for chunk in vals.chunks(4) {
        let n = chunk.iter().enumerate().fold(0u32, |acc, (i, &v)| acc | (v << (18 - 6 * i)));
        for i in 0..chunk.len().saturating_sub(1) {
            out.push((n >> (16 - 8 * i)) as u8);
        }
    }
    out
}

/// The binary packets inside an armored message.
pub fn dearmor(armored: &str) -> Vec<u8> {
    let body: String = armored
        .lines()
        .skip_while(|l| !l.is_empty())
        .skip(1)
        .take_while(|l| !l.starts_with("-----") && !l.starts_with('='))
        .collect();
    unbase64(&body)
}

pub fn armor(data: &[u8]) -> String {
    let b = base64(data);
    let lines: Vec<&str> = b.as_bytes().chunks(64).map(|c| std::str::from_utf8(c).unwrap()).collect();
    format!("-----BEGIN PGP MESSAGE-----\n\n{}\n-----END PGP MESSAGE-----\n", lines.join("\n"))
}

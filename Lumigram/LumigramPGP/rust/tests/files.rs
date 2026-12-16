//! Encrypted media files: round trips, GnuPG both ways, and hostile files.

mod common;

use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::*;
use pgp::{
    composed::{Deserializable, SignedPublicKey},
    crypto::sym::SymmetricKeyAlgorithm,
    packet::{PacketTrait, PublicKeyEncryptedSessionKey, SymEncryptedProtectedData},
};
use rand::{RngCore, thread_rng};
use serde_json::{Value, json};

struct Dir(PathBuf);

impl Dir {
    fn new(name: &str) -> Dir {
        let path = std::env::temp_dir().join(format!("lgpgp-files-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).unwrap();
        Dir(path)
    }

    fn file(&self, name: &str) -> String {
        self.0.join(name).to_str().unwrap().to_owned()
    }

    fn write(&self, name: &str, data: &[u8]) -> String {
        let path = self.file(name);
        std::fs::write(&path, data).unwrap();
        path
    }

    /// Nothing but the files named: no `.partial` left behind.
    fn names(&self) -> Vec<String> {
        let mut names: Vec<String> =
            std::fs::read_dir(&self.0).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        names.sort();
        names
    }
}

impl Drop for Dir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn random(len: usize) -> Vec<u8> {
    let mut data = vec![0u8; len];
    thread_rng().fill_bytes(&mut data);
    data
}

// Bit 7 of a packet's first byte is always set, so these bytes can never start a valid packet.
fn junk(len: usize) -> Vec<u8> {
    let mut data = random(len);
    data[0] &= 0x7f;
    data
}

fn encrypt_file(input: &str, output: &str, name: &str, to: &[&str], signer: &str, notations: Value) -> Value {
    let mut notations = notations.as_array().unwrap().clone();
    if !notations.is_empty() {
        notations.push(json!({ "name": "filename@lumigram.lumysia.net", "value": name }));
    }
    call(json!({
        "op": "encryptFile", "input": input, "output": output,
        "recipients": to, "secretKey": signer, "notations": notations,
    }))
}

fn decrypt_file(input: &str, output: &str, secrets: &[&str], senders: &[&str]) -> Value {
    call(json!({ "op": "decryptFile", "input": input, "output": output, "secretKeys": secrets, "senders": senders }))
}

// Media details as the app writes them: Foundation's JSON escapes the slash, and a sticker names its emoji.
const MEDIA: &str =
    r#"{"kind":"sticker","mimeType":"video\/webm","width":512,"height":512,"duration":2.967,"emoji":"😭"}"#;

fn notations(caption: &str) -> Value {
    json!([
        { "name": "media@lumigram.lumysia.net", "value": MEDIA },
        { "name": "caption@lumigram.lumysia.net", "value": caption },
    ])
}

#[test]
fn round_trip_with_caption_and_media_details() {
    let dir = Dir::new("roundtrip");
    let (alice, bob) = (generate("Alice"), generate("Bob"));
    let data = random(3 * 1024 * 1024 + 17);
    let input = dir.write("photo.jpg", &data);
    let caption = "海边的日落 🌅 sunset";
    let v = encrypt_file(&input, &dir.file("out.pgp"), "photo.jpg", &[&bob.public], &alice.secret, notations(caption));
    assert!(v["ok"]["size"].as_u64().unwrap() > data.len() as u64, "{v}");

    let v = decrypt_file(&dir.file("out.pgp"), &dir.file("plain"), &[&bob.secret], &[&alice.public]);
    let ok = &v["ok"];
    // rPGP leaves the literal packet's name empty (RFC 9580 advises it); the name rides in a notation.
    assert_eq!(ok["fileName"], "", "{v}");
    assert_eq!(ok["size"].as_u64().unwrap(), data.len() as u64);
    assert_eq!(ok["signature"]["status"], "verified");
    assert_eq!(ok["signature"]["fingerprint"], alice.fingerprint.as_str());
    assert_eq!(ok["signature"]["addressed"], true);
    assert_eq!(ok["notations"][0]["value"], MEDIA);
    assert_eq!(ok["notations"][1]["value"], caption);
    assert_eq!(ok["notations"][2]["value"], "photo.jpg");
    assert_eq!(std::fs::read(dir.file("plain")).unwrap(), data);

    // The sender's other devices read it too, with any of the account's keys.
    let older = generate("Alice old");
    let v = decrypt_file(&dir.file("out.pgp"), &dir.file("again"), &[&older.secret, &alice.secret], &[&alice.public]);
    assert_eq!(v["ok"]["signature"]["status"], "verified", "{v}");
}

#[test]
fn group_file_goes_to_every_member() {
    let dir = Dir::new("group");
    let members: Vec<Key> = (0..9).map(|i| generate(&format!("Member {i}"))).collect();
    let publics: Vec<&str> = members[1..].iter().map(|m| m.public.as_str()).collect();
    let input = dir.write("doc.pdf", b"%PDF-1.7 tiny");
    let v = encrypt_file(&input, &dir.file("out.pgp"), "doc.pdf", &publics, &members[0].secret, json!([]));
    assert!(v["ok"].is_object(), "{v}");
    for m in &members {
        let v = decrypt_file(&dir.file("out.pgp"), &dir.file("plain"), &[&m.secret], &[&members[0].public]);
        assert_eq!(v["ok"]["signature"]["status"], "verified", "{v}");
    }
    let outsider = generate("Outsider");
    let v = decrypt_file(&dir.file("out.pgp"), &dir.file("x"), &[&outsider.secret], &[]);
    assert_eq!(v["error"]["code"], "notForUs");
}

#[test]
fn bad_notation_names_and_sizes_are_refused() {
    let dir = Dir::new("notations");
    let (alice, bob) = (generate("Alice"), generate("Bob"));
    let input = dir.write("a.txt", b"hello");
    let out = dir.file("out.pgp");
    let bad = encrypt_file(
        &input,
        &out,
        "a.txt",
        &[&bob.public],
        &alice.secret,
        json!([{ "name": "nodomain", "value": "x" }]),
    );
    assert_eq!(bad["error"]["code"], "badRequest");
    let big = "x".repeat(40 * 1024);
    let v =
        encrypt_file(&input, &out, "a.txt", &[&bob.public], &alice.secret, json!([{ "name": "a@b.c", "value": big }]));
    assert_eq!(v["error"]["code"], "tooLarge");
    assert_eq!(dir.names(), vec!["a.txt"]);
}

/// A tampered byte anywhere in the encrypted file means no output at all, not even a partial one.
#[test]
fn tampered_files_leave_nothing_behind() {
    let dir = Dir::new("tamper");
    let (alice, bob) = (generate("Alice"), generate("Bob"));
    let input = dir.write("v.mp4", &random(2 * 1024 * 1024));
    let v = encrypt_file(&input, &dir.file("out.pgp"), "v.mp4", &[&bob.public], &alice.secret, notations("c"));
    assert!(v["ok"].is_object());
    let good = std::fs::read(dir.file("out.pgp")).unwrap();
    let positions = [400, good.len() / 2, good.len() - 200, good.len() - 30, good.len() - 5, good.len() - 1];
    for pos in positions {
        let mut bad = good.clone();
        bad[pos] ^= 0x01;
        let path = dir.write("bad.pgp", &bad);
        let v = decrypt_file(&path, &dir.file("plain"), &[&bob.secret], &[&alice.public]);
        assert!(v["ok"].is_null(), "flip at {pos}/{} decrypted: {v}", good.len());
        assert!(!Path::new(&dir.file("plain")).exists(), "output left after flip at {pos}");
        assert!(!Path::new(&dir.file("plain.partial")).exists(), "partial left after flip at {pos}");
    }
    let truncated = dir.write("short.pgp", &good[..good.len() - 100]);
    let v = decrypt_file(&truncated, &dir.file("plain"), &[&bob.secret], &[&alice.public]);
    assert!(v["ok"].is_null(), "{v}");
    assert!(!Path::new(&dir.file("plain")).exists());
}

fn seal_binary(inner: &[u8], to: &SignedPublicKey, pkesk_count: usize) -> Vec<u8> {
    let mut rng = thread_rng();
    let alg = SymmetricKeyAlgorithm::AES256;
    let sk = alg.new_session_key(&mut rng);
    let mut out = Vec::new();
    for _ in 0..pkesk_count {
        let pkesk =
            PublicKeyEncryptedSessionKey::from_session_key_v3(&mut rng, &sk, alg, &to.public_subkeys[0]).unwrap();
        pkesk.to_writer_with_header(&mut out).unwrap();
    }
    let seipd = SymEncryptedProtectedData::encrypt_seipdv1(&mut rng, alg, sk.as_ref(), inner).unwrap();
    seipd.to_writer_with_header(&mut out).unwrap();
    out
}

fn header(tag: u8, len: usize) -> Vec<u8> {
    let mut h = vec![0xC0 | tag, 0xFF];
    h.extend((len as u32).to_be_bytes());
    h
}

fn zlib_packet(data: &[u8]) -> Vec<u8> {
    let mut e = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::best());
    e.write_all(data).unwrap();
    let z = e.finish().unwrap();
    let mut p = header(8, z.len() + 1);
    p.push(2);
    p.extend(z);
    p
}

fn literal(name: &str, data: &[u8]) -> Vec<u8> {
    let mut p = header(11, data.len() + 6 + name.len());
    p.extend([b'b', name.len() as u8]);
    p.extend(name.as_bytes());
    p.extend([0, 0, 0, 0]);
    p.extend(data);
    p
}

fn ops_flood(bytes: usize) -> Vec<u8> {
    let ops: [u8; 15] = [0xC4, 13, 3, 0, 8, 22, 1, 2, 3, 4, 5, 6, 7, 8, 0];
    let mut stream = Vec::with_capacity(bytes + 32);
    while stream.len() < bytes {
        stream.extend(ops);
    }
    stream.extend(literal("x", b"hi"));
    stream
}

fn timed(f: impl FnOnce() -> Value) -> Value {
    let t = Instant::now();
    let v = f();
    assert!(t.elapsed() < Duration::from_secs(5), "took {:?}", t.elapsed());
    v
}

#[test]
fn hostile_files_are_refused_quickly() {
    let dir = Dir::new("hostile");
    let bob = generate("Bob");
    let cert = SignedPublicKey::from_string(&bob.public).unwrap().0;
    let out = dir.file("plain");
    let cases: Vec<(&str, Vec<u8>, &str)> = vec![
        // 256 MiB of zeros in a quarter megabyte: past what a file this size may expand to.
        ("bomb", seal_binary(&zlib_packet(&literal("x", &vec![0u8; 256 << 20])), &cert, 1), "tooLarge"),
        // Packets the parser would collect before the data, plain and compressed.
        ("flood", seal_binary(&ops_flood(4 << 20), &cert, 1), "malformed"),
        ("zflood", seal_binary(&zlib_packet(&ops_flood(256 << 20)), &cert, 1), "malformed"),
        ("double", seal_binary(&zlib_packet(&zlib_packet(&literal("x", b"hi"))), &cert, 1), "unsupported"),
        ("esks", seal_binary(&literal("x", b"hi"), &cert, 300), "tooLarge"),
        ("plain", literal("x", b"not encrypted"), "notEncrypted"),
        ("garbage", junk(100_000), "malformed"),
        ("empty", Vec::new(), "malformed"),
    ];
    for (name, data, code) in cases {
        let path = dir.write(&format!("{name}.pgp"), &data);
        let v = timed(|| decrypt_file(&path, &out, &[&bob.secret], &[]));
        let got = v["error"]["code"].as_str().unwrap_or("ok");
        assert!(got != "ok", "{name}: {v}");
        // A flood stops in the middle of a packet, which rPGP reports as a broken stream.
        let accepted: &[&str] = if code == "malformed" { &["malformed", "integrityFailure"] } else { &[code] };
        assert!(accepted.contains(&got), "{name}: expected {code}, got {v}");
        assert!(!Path::new(&out).exists(), "{name} left output");
        let _ = std::fs::remove_file(&path);
    }
    assert!(dir.names().is_empty(), "{:?}", dir.names());
}

#[test]
fn compressed_file_within_limits_is_read() {
    let dir = Dir::new("compressed");
    let bob = generate("Bob");
    let cert = SignedPublicKey::from_string(&bob.public).unwrap().0;
    // Text compresses well; 8 MB from a small file is within the slack.
    let text: Vec<u8> = b"log line 12345 ok\n".iter().cycle().take(8 << 20).copied().collect();
    let path = dir.write("log.pgp", &seal_binary(&zlib_packet(&literal("server.log", &text)), &cert, 1));
    let v = decrypt_file(&path, &dir.file("plain"), &[&bob.secret], &[]);
    assert_eq!(v["ok"]["fileName"], "server.log", "{v}");
    assert_eq!(v["ok"]["signature"]["status"], "unsigned");
    assert_eq!(std::fs::read(dir.file("plain")).unwrap(), text);
}

#[test]
fn embedded_path_is_reduced_to_a_name() {
    let dir = Dir::new("names");
    let bob = generate("Bob");
    let cert = SignedPublicKey::from_string(&bob.public).unwrap().0;
    let path = dir.write("n.pgp", &seal_binary(&literal("../../Library/x.plist", b"data"), &cert, 1));
    let v = decrypt_file(&path, &dir.file("plain"), &[&bob.secret], &[]);
    assert_eq!(v["ok"]["fileName"], "x.plist", "{v}");
}

// GnuPG both ways.

fn gpg_file(gpg: &Gpg, args: &[&str]) -> GpgOutput {
    gpg.run(args, b"")
}

#[test]
fn gnupg_opens_lumigram_files_and_shows_the_caption() {
    if !gpg_available() {
        return;
    }
    let dir = Dir::new("to-gpg");
    let gpg = Gpg::new();
    let bob_fp = gpg.gen_key("Bob <bob@example.org>", "pw", "never");
    let alice = generate("Alice");
    gpg.import(&alice.public, "");
    let data = random(1024 * 1024 + 3);
    let input = dir.write("voice.ogg", &data);
    let enc = dir.file("encrypted.pgp");
    let v = encrypt_file(&input, &enc, "voice.ogg", &[&gpg.export_public(&bob_fp)], &alice.secret, notations("你好"));
    assert!(v["ok"].is_object(), "{v}");
    let plain = dir.file("from-gpg");
    let out = gpg_file(&gpg, &["--passphrase", "pw", "--verify-options", "show-notations", "-o", &plain, "-d", &enc]);
    assert!(out.success, "{}", out.stderr);
    assert!(out.stderr.contains("GOODSIG"), "{}", out.stderr);
    assert!(out.stderr.contains("caption@lumigram.lumysia.net"), "{}", out.stderr);
    assert_eq!(std::fs::read(&plain).unwrap(), data);
    let listing = gpg_file(&gpg, &["--list-packets", &enc]);
    let packets = String::from_utf8_lossy(&listing.stdout);
    assert!(!packets.contains("voice.ogg"), "file name must stay inside the encryption");
}

#[test]
fn lumigram_opens_gnupg_files() {
    if !gpg_available() {
        return;
    }
    let dir = Dir::new("from-gpg");
    let gpg = Gpg::new();
    let alice_fp = gpg.gen_key("Alice <alice@example.org>", "pw", "never");
    let alice_public = gpg.export_public(&alice_fp);
    let bob = generate("Bob");
    gpg.import(&bob.public, "");
    let data = random(2 * 1024 * 1024);
    let input = dir.write("holiday.jpg", &data);
    let bob_fp = bob.fingerprint.as_str();
    for (armor, compress) in [(false, "none"), (true, "zlib"), (false, "zip"), (false, "bzip2")] {
        let enc = dir.file(if armor { "g.asc" } else { "g.gpg" });
        let mut args = vec!["--passphrase", "pw", "--local-user", &alice_fp, "--compress-algo", compress];
        if armor {
            args.push("--armor");
        }
        args.extend(["--recipient", bob_fp, "-o", &enc, "--sign", "--encrypt", &input]);
        let out = gpg_file(&gpg, &args);
        assert!(out.success, "{}", out.stderr);
        let plain = dir.file("plain");
        let v = decrypt_file(&enc, &plain, &[&bob.secret], &[&alice_public]);
        let ok = &v["ok"];
        if compress == "bzip2" && ok.is_null() {
            // rPGP built without bzip2: refused, never misread.
            assert!(!Path::new(&plain).exists());
            continue;
        }
        assert_eq!(ok["fileName"], "holiday.jpg", "{armor} {compress}: {v}");
        assert_eq!(ok["signature"]["status"], "verified", "{armor} {compress}: {v}");
        assert_eq!(std::fs::read(&plain).unwrap(), data, "{armor} {compress}");
        std::fs::remove_file(&plain).unwrap();
    }
    // Encrypted without a signature.
    let enc = dir.file("unsigned.gpg");
    let out = gpg_file(&gpg, &["--recipient", bob_fp, "-o", &enc, "--encrypt", &input]);
    assert!(out.success, "{}", out.stderr);
    let v = decrypt_file(&enc, &dir.file("plain2"), &[&bob.secret], &[&alice_public]);
    assert_eq!(v["ok"]["signature"]["status"], "unsigned", "{v}");
}

//! A large file is encrypted and decrypted as a stream: memory stays flat whatever the file size. Its own test binary,
//! so the peak it measures is this test's alone.

mod common;

use std::io::Write;

use common::*;
use serde_json::json;

fn peak_rss_kb() -> u64 {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    status
        .lines()
        .find(|l| l.starts_with("VmHWM:"))
        .and_then(|l| l.split_whitespace().nth(1))
        .and_then(|v| v.parse().ok())
        .unwrap_or(0)
}

#[test]
fn large_file_streams_in_flat_memory() {
    if !std::path::Path::new("/proc/self/status").exists() {
        return;
    }
    let dir = std::env::temp_dir().join(format!("lgpgp-mem-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let (alice, bob) = (generate("Alice"), generate("Bob"));
    let input = dir.join("big.mov");
    let size: u64 = 768 << 20;
    {
        let mut f = std::io::BufWriter::new(std::fs::File::create(&input).unwrap());
        let chunk: Vec<u8> = (0..1 << 20).map(|i: u32| (i.wrapping_mul(2654435761) >> 13) as u8).collect();
        for _ in 0..(size >> 20) {
            f.write_all(&chunk).unwrap();
        }
    }
    let before = peak_rss_kb();
    let enc = dir.join("big.pgp");
    let v = call(json!({
        "op": "encryptFile", "input": input, "output": enc, "recipients": [bob.public], "secretKey": alice.secret,
    }));
    assert!(v["ok"].is_object(), "{v}");
    let out = dir.join("plain");
    let v = call(json!({
        "op": "decryptFile", "input": enc, "output": out, "secretKeys": [bob.secret], "senders": [alice.public],
    }));
    assert_eq!(v["ok"]["size"].as_u64(), Some(size), "{v}");
    assert_eq!(v["ok"]["signature"]["status"], "verified");
    let grown_mb = peak_rss_kb().saturating_sub(before) / 1024;
    let _ = std::fs::remove_dir_all(&dir);
    assert!(grown_mb < 64, "peak memory grew by {grown_mb} MB for a {} MB file", size >> 20);
}

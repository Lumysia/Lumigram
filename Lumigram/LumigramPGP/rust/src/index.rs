//! The on-device search index of decrypted messages, opt-in.
//!
//! Telegram's search runs on its servers, which only hold OpenPGP text, so encrypted messages can only be found by an
//! index on the device. This one is a file of records, each sealed on its own with AES-256-GCM under a key the app
//! keeps in the Keychain (never next to the file, unlike Postbox's database key). Adding a message appends a record;
//! a later record for the same message replaces it; removing rewrites the file without the removed ones. Search
//! reads the file as a stream, so memory grows with the matches, not with the index.

use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::path::Path;

use aes_gcm::{
    Aes256Gcm, Key, Nonce,
    aead::{Aead, KeyInit},
};
use rand::{RngCore, thread_rng};
use serde::{Deserialize, Serialize};
use zeroize::Zeroize;

use crate::error::{Code, Failure, Result};

const MAGIC: &[u8; 8] = b"LGIDX\x00\x00\x01";
const MAX_RECORD: usize = 80 * 1024;
const MAX_TEXT: usize = 64 * 1024;
/// About a hundred thousand long messages; a file past this is refused rather than read.
pub const MAX_INDEX: u64 = 512 * 1024 * 1024;
pub const MAX_RESULTS: usize = 500;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Record {
    pub account: i64,
    pub chat: i64,
    pub id: i32,
    pub timestamp: i32,
    pub text: String,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct Hit {
    pub chat: i64,
    pub id: i32,
    pub timestamp: i32,
    pub snippet: String,
}

pub struct IndexKey(Aes256Gcm);

impl IndexKey {
    /// From the 64 hex digits the app keeps in the Keychain.
    pub fn from_hex(hex: &str) -> Result<IndexKey> {
        let mut bytes = [0u8; 32];
        let bad = || Failure::new(Code::BadRequest, "index key must be 64 hex digits");
        if hex.len() != 64 {
            return Err(bad());
        }
        for (i, pair) in hex.as_bytes().chunks(2).enumerate() {
            let s = std::str::from_utf8(pair).map_err(|_| bad())?;
            bytes[i] = u8::from_str_radix(s, 16).map_err(|_| bad())?;
        }
        let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&bytes));
        bytes.zeroize();
        Ok(IndexKey(cipher))
    }

    fn seal(&self, record: &Record) -> Result<Vec<u8>> {
        let mut plain = serde_json::to_vec(record).map_err(Failure::internal)?;
        let mut nonce = [0u8; 12];
        thread_rng().fill_bytes(&mut nonce);
        let sealed = self.0.encrypt(Nonce::from_slice(&nonce), plain.as_slice()).map_err(|_| Failure::internal("seal"));
        plain.zeroize();
        let sealed = sealed?;
        let mut out = Vec::with_capacity(4 + 12 + sealed.len());
        out.extend(u32::try_from(12 + sealed.len()).map_err(Failure::internal)?.to_be_bytes());
        out.extend(nonce);
        out.extend(sealed);
        Ok(out)
    }

    fn open(&self, body: &[u8]) -> Option<Record> {
        if body.len() < 12 + 16 {
            return None;
        }
        let (nonce, sealed) = body.split_at(12);
        let mut plain = self.0.decrypt(Nonce::from_slice(nonce), sealed).ok()?;
        let record = serde_json::from_slice(&plain).ok();
        plain.zeroize();
        record
    }
}

/// Reads every record in order; a record that doesn't open (another key, damage) ends the reading, since what follows
/// can't be trusted to be aligned. Returns false then.
fn each_record(path: &Path, key: &IndexKey, mut f: impl FnMut(Record)) -> Result<bool> {
    let file = match File::open(path) {
        Ok(file) => file,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(true),
        Err(e) => return Err(Failure::internal(e)),
    };
    if file.metadata().map_err(Failure::internal)?.len() > MAX_INDEX {
        return Err(Failure::new(Code::TooLarge, "index too large"));
    }
    let mut reader = BufReader::with_capacity(256 * 1024, file);
    let mut magic = [0u8; 8];
    if reader.read_exact(&mut magic).is_err() || &magic != MAGIC {
        return Ok(false);
    }
    let mut len = [0u8; 4];
    let mut body = Vec::new();
    loop {
        match reader.read_exact(&mut len) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(true),
            Err(e) => return Err(Failure::internal(e)),
        }
        let n = u32::from_be_bytes(len) as usize;
        if n > MAX_RECORD {
            return Ok(false);
        }
        body.resize(n, 0);
        if reader.read_exact(&mut body).is_err() {
            return Ok(false);
        }
        match key.open(&body) {
            Some(record) => f(record),
            None => return Ok(false),
        }
    }
}

/// Appends records (a newer one for the same message replaces the older).
pub fn add(path: &Path, key: &IndexKey, records: &[Record]) -> Result<()> {
    let mut out = Vec::new();
    for r in records {
        if r.text.len() > MAX_TEXT {
            continue;
        }
        out.extend(key.seal(r)?);
    }
    let fresh = !path.exists() || fs::metadata(path).map(|m| m.len() == 0).unwrap_or(true);
    if !fresh && fs::metadata(path).map_err(Failure::internal)?.len() + out.len() as u64 > MAX_INDEX {
        return Err(Failure::new(Code::TooLarge, "index full"));
    }
    let mut file = OpenOptions::new().create(true).append(true).open(path).map_err(Failure::internal)?;
    if fresh {
        file.write_all(MAGIC).map_err(Failure::internal)?;
    }
    file.write_all(&out).map_err(Failure::internal)?;
    out.zeroize();
    file.sync_data().map_err(Failure::internal)
}

fn fold(text: &str) -> String {
    text.to_lowercase()
}

/// Up to `limit` messages of `account` (and `chat`, if given) whose text holds every word of `query`, newest first.
pub fn search(
    path: &Path,
    key: &IndexKey,
    query: &str,
    account: i64,
    chat: Option<i64>,
    limit: usize,
) -> Result<Vec<Hit>> {
    let words: Vec<String> = fold(query).split_whitespace().map(str::to_owned).collect();
    if words.is_empty() {
        return Ok(Vec::new());
    }
    let mut hits: HashMap<(i64, i32), Hit> = HashMap::new();
    let complete = each_record(path, key, |r| {
        if r.account != account || chat.is_some_and(|c| c != r.chat) {
            return;
        }
        let folded = fold(&r.text);
        if words.iter().all(|w| folded.contains(w.as_str())) {
            let snippet = snippet(&r.text, &folded, &words[0]);
            hits.insert((r.chat, r.id), Hit { chat: r.chat, id: r.id, timestamp: r.timestamp, snippet });
        } else {
            hits.remove(&(r.chat, r.id));
        }
    })?;
    if !complete && hits.is_empty() {
        return Err(Failure::new(Code::IntegrityFailure, "index can't be read with this key"));
    }
    let mut hits: Vec<Hit> = hits.into_values().collect();
    hits.sort_by_key(|h| std::cmp::Reverse((h.timestamp, h.chat, h.id)));
    hits.truncate(limit.min(MAX_RESULTS));
    Ok(hits)
}

/// About 120 characters around the first match, on character boundaries.
fn snippet(text: &str, folded: &str, word: &str) -> String {
    let chars: Vec<char> = text.chars().collect();
    // Lowercasing can change lengths; find the match position in characters of the folded text, close enough.
    let at = folded.find(word).map(|b| folded[..b].chars().count()).unwrap_or(0).min(chars.len());
    let start = at.saturating_sub(40);
    let end = (start + 120).min(chars.len());
    let mut s: String = chars[start..end].iter().collect::<String>().replace('\n', " ");
    if start > 0 {
        s.insert(0, '…');
    }
    if end < chars.len() {
        s.push('…');
    }
    s
}

/// The messages `(chat, id)` the index holds for `account`, so the app can drop those that were deleted.
pub fn messages(path: &Path, key: &IndexKey, account: i64) -> Result<Vec<(i64, i32)>> {
    let mut seen = std::collections::HashSet::new();
    let mut out = Vec::new();
    each_record(path, key, |mut r| {
        if r.account == account && seen.insert((r.chat, r.id)) {
            out.push((r.chat, r.id));
        }
        r.text.zeroize();
    })?;
    Ok(out)
}

/// Rewrites the index without the records `remove` picks (and without older copies of a message), or without
/// everything that no longer opens with `key`.
pub fn remove(path: &Path, key: &IndexKey, remove: impl Fn(&Record) -> bool) -> Result<()> {
    let mut latest: Vec<Record> = Vec::new();
    let mut position: HashMap<(i64, i64, i32), usize> = HashMap::new();
    each_record(path, key, |r| {
        let id = (r.account, r.chat, r.id);
        match position.get(&id) {
            Some(&i) => latest[i] = r,
            None => {
                position.insert(id, latest.len());
                latest.push(r);
            }
        }
    })?;
    let mut partial = path.as_os_str().to_owned();
    partial.push(".partial");
    let partial = std::path::PathBuf::from(partial);
    {
        let mut out = BufWriter::new(File::create(&partial).map_err(Failure::internal)?);
        out.write_all(MAGIC).map_err(Failure::internal)?;
        for r in latest.iter().filter(|r| !remove(r)) {
            out.write_all(&key.seal(r)?).map_err(Failure::internal)?;
        }
        out.into_inner().map_err(|e| Failure::internal(e.error()))?.sync_all().map_err(Failure::internal)?;
    }
    for r in &mut latest {
        r.text.zeroize();
    }
    fs::rename(&partial, path).map_err(Failure::internal)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(byte: char) -> IndexKey {
        IndexKey::from_hex(&byte.to_string().repeat(64)).unwrap()
    }

    fn rec(chat: i64, id: i32, t: i32, text: &str) -> Record {
        Record { account: 1, chat, id, timestamp: t, text: text.to_owned() }
    }

    fn temp(name: &str) -> std::path::PathBuf {
        let p = std::env::temp_dir().join(format!("lgidx-{}-{name}", std::process::id()));
        let _ = fs::remove_file(&p);
        p
    }

    #[test]
    fn add_search_replace_remove() {
        let path = temp("basic");
        let k = key('a');
        add(
            &path,
            &k,
            &[
                rec(10, 1, 100, "Dinner at Mario's tonight?"),
                rec(10, 2, 200, "明天一起吃晚饭吗"),
                rec(11, 3, 300, "dinner moved"),
            ],
        )
        .unwrap();
        let hits = search(&path, &k, "DINNER", 1, None, 10).unwrap();
        assert_eq!(hits.iter().map(|h| h.id).collect::<Vec<_>>(), vec![3, 1]);
        assert_eq!(search(&path, &k, "晚饭", 1, None, 10).unwrap()[0].id, 2);
        assert_eq!(search(&path, &k, "dinner", 1, Some(10), 10).unwrap().len(), 1);
        assert!(search(&path, &k, "dinner", 2, None, 10).unwrap().is_empty(), "other account");
        assert!(search(&path, &k, "dinner tonight", 1, None, 10).unwrap().len() == 1);
        // An edit replaces the old text.
        add(&path, &k, &[rec(10, 1, 100, "Lunch instead")]).unwrap();
        assert_eq!(search(&path, &k, "dinner", 1, None, 10).unwrap().len(), 1);
        assert_eq!(messages(&path, &k, 1).unwrap(), vec![(10, 1), (10, 2), (11, 3)]);
        assert!(messages(&path, &k, 2).unwrap().is_empty());
        remove(&path, &k, |r| r.chat == 11).unwrap();
        assert!(search(&path, &k, "dinner", 1, None, 10).unwrap().is_empty());
        assert_eq!(search(&path, &k, "lunch", 1, None, 10).unwrap().len(), 1);
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn nothing_readable_without_the_key() {
        let path = temp("key");
        add(&path, &key('a'), &[rec(1, 1, 1, "secret plans")]).unwrap();
        let raw = fs::read(&path).unwrap();
        assert!(!raw.windows(6).any(|w| w == b"secret"), "plaintext on disk");
        assert!(search(&path, &key('b'), "secret", 1, None, 10).is_err());
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn damaged_tail_keeps_what_came_before() {
        let path = temp("damaged");
        let k = key('c');
        add(&path, &k, &[rec(1, 1, 1, "first words"), rec(1, 2, 2, "second words")]).unwrap();
        let mut raw = fs::read(&path).unwrap();
        let n = raw.len();
        raw[n - 3] ^= 1;
        fs::write(&path, &raw).unwrap();
        assert_eq!(search(&path, &k, "words", 1, None, 10).unwrap().len(), 1);
        raw.extend([0xFF, 0xFF, 0xFF, 0xFF]);
        fs::write(&path, &raw).unwrap();
        assert_eq!(search(&path, &k, "first", 1, None, 10).unwrap().len(), 1);
        fs::remove_file(&path).unwrap();
    }

    #[test]
    fn snippets_cut_on_characters() {
        let long = format!("{}重要的事情{}", "前".repeat(100), "后".repeat(200));
        let s = snippet(&long, &fold(&long), "重要");
        assert!(s.starts_with('…') && s.ends_with('…') && s.contains("重要的事情"), "{s}");
    }
}

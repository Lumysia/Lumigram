//! Encrypted media: OpenPGP files GnuPG opens with `gpg -d`, made and read as streams so a large video never sits in
//! memory.
//!
//! The file is the original bytes in a literal packet, signed and encrypted like a text message. What Lumigram needs to
//! show it (the file name, the kind of media, its size on screen, the caption) rides in notations of the signature: inside the encryption, covered by the signature, and printed by `gpg --verify` for
//! anyone curious. Decryption writes to a private `.partial` file that becomes the output only once the integrity
//! check at the end of the stream and the signature both passed, so nothing unverified is ever shown.

use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use pgp::{
    composed::{DecryptionOptions, Message, MessageBuilder, TheRing},
    crypto::{hash::HashAlgorithm, sym::SymmetricKeyAlgorithm},
    packet::{Notation, Subpacket, SubpacketData},
    types::{Fingerprint, KeyDetails, Password, Seipdv1ReadMode},
};
use rand::thread_rng;
use serde::{Deserialize, Serialize};

use crate::error::{Code, Failure, Result};
use crate::ops;

/// Telegram's largest document (4 GB with Premium).
pub const MAX_FILE: u64 = 4 * 1024 * 1024 * 1024;
/// Bytes a message may hold before its literal data starts: session keys, one-pass signatures, packet headers. A
/// real one needs a few kilobytes; the limit stops a flood of tiny packets the parser would collect in memory.
pub const MAX_HEADER: u64 = 512 * 1024;
/// Signatures over one file; each one hashes the whole file again.
pub const MAX_SIGNATURES: usize = 4;
pub const MAX_NOTATIONS_BYTES: usize = 32 * 1024;
/// A compressed file may expand to this much plus `MAX_EXPANSION` times its own size, never past [`MAX_FILE`]: GnuPG
/// compresses by default, and a bomb shouldn't fill the phone.
pub const EXPANSION_SLACK: u64 = 16 * 1024 * 1024;
pub const MAX_EXPANSION: u64 = 64;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NamedValue {
    pub name: String,
    pub value: String,
}

/// Lets through at most `limit` bytes until its gate opens: everything a parser reads before the data starts.
#[derive(Debug)]
struct HeaderLimit<R> {
    inner: R,
    read: u64,
    limit: u64,
    open: Arc<AtomicBool>,
}

impl<R> HeaderLimit<R> {
    fn new(inner: R, limit: u64) -> (Self, Arc<AtomicBool>) {
        let open = Arc::new(AtomicBool::new(false));
        (HeaderLimit { inner, read: 0, limit, open: open.clone() }, open)
    }

    fn allowed(&self, wanted: usize) -> io::Result<usize> {
        if self.open.load(Ordering::Relaxed) {
            return Ok(wanted);
        }
        let left = self.limit.saturating_sub(self.read);
        if left == 0 {
            return Err(io::Error::other("message header too large"));
        }
        Ok(wanted.min(usize::try_from(left).unwrap_or(usize::MAX)))
    }
}

impl<R: Read> Read for HeaderLimit<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        let n = self.allowed(buf.len())?;
        let got = self.inner.read(&mut buf[..n])?;
        self.read += got as u64;
        Ok(got)
    }
}

impl<R: BufRead> BufRead for HeaderLimit<R> {
    fn fill_buf(&mut self) -> io::Result<&[u8]> {
        let open = self.open.load(Ordering::Relaxed);
        let left = self.limit.saturating_sub(self.read);
        if !open && left == 0 {
            return Err(io::Error::other("message header too large"));
        }
        let buf = self.inner.fill_buf()?;
        if open {
            return Ok(buf);
        }
        let n = buf.len().min(usize::try_from(left).unwrap_or(usize::MAX));
        Ok(&buf[..n])
    }

    fn consume(&mut self, amt: usize) {
        self.read += amt as u64;
        self.inner.consume(amt);
    }
}

/// A file being written that only appears under its real name once complete; dropped unfinished, it is removed.
struct Pending {
    partial: PathBuf,
    output: PathBuf,
    done: bool,
}

impl Pending {
    fn create(output: &Path) -> Result<(Self, BufWriter<File>)> {
        let mut name =
            output.file_name().ok_or_else(|| Failure::new(Code::BadRequest, "no output file name"))?.to_owned();
        name.push(".partial");
        let partial = output.with_file_name(name);
        let file = File::create(&partial).map_err(|e| Failure::new(Code::BadRequest, format!("output: {e}")))?;
        Ok((Pending { partial, output: output.to_owned(), done: false }, BufWriter::with_capacity(256 * 1024, file)))
    }

    fn finish(mut self, writer: BufWriter<File>) -> Result<()> {
        let file = writer.into_inner().map_err(|e| Failure::internal(e.error()))?;
        file.sync_all().map_err(Failure::internal)?;
        drop(file);
        fs::rename(&self.partial, &self.output).map_err(Failure::internal)?;
        self.done = true;
        Ok(())
    }
}

impl Drop for Pending {
    fn drop(&mut self) {
        if !self.done {
            let _ = fs::remove_file(&self.partial);
        }
    }
}

fn open_input(path: &Path) -> Result<(File, u64)> {
    let file = File::open(path).map_err(|e| Failure::new(Code::BadRequest, format!("input: {e}")))?;
    let size = file.metadata().map_err(Failure::internal)?.len();
    if size > MAX_FILE {
        return Err(Failure::new(Code::TooLarge, format!("{size} bytes, limit {MAX_FILE}")));
    }
    Ok((file, size))
}

fn check_notations(notations: &[NamedValue]) -> Result<()> {
    let total: usize = notations.iter().map(|n| n.name.len() + n.value.len()).sum();
    if total > MAX_NOTATIONS_BYTES {
        return Err(Failure::new(Code::TooLarge, "notations too large"));
    }
    for n in notations {
        // RFC 9580 5.2.3.24: names outside the IETF namespace are "name@domain".
        let Some((local, domain)) = n.name.split_once('@') else {
            return Err(Failure::new(Code::BadRequest, "notation name must be name@domain"));
        };
        if local.is_empty() || domain.is_empty() || n.name.len() > 255 {
            return Err(Failure::new(Code::BadRequest, "notation name must be name@domain"));
        }
    }
    Ok(())
}

/// Encrypts the file at `input` to `recipients` and the sender, signed with `notations`, into `output`.
pub fn encrypt_file(
    input: &Path,
    output: &Path,
    recipients: &[String],
    signer: &str,
    notations: &[NamedValue],
) -> Result<u64> {
    check_notations(notations)?;
    let (file, _) = open_input(input)?;
    let setup = ops::EncryptionSetup::new(recipients, signer)?;
    let mut extra = Vec::new();
    for n in notations {
        extra.push(
            Subpacket::regular(SubpacketData::Notation(Notation {
                readable: true,
                name: n.name.clone().into_bytes().into(),
                value: n.value.clone().into_bytes().into(),
            }))
            .map_err(Failure::internal)?,
        );
    }

    let mut rng = thread_rng();
    let reader = BufReader::with_capacity(256 * 1024, file);
    let mut builder = MessageBuilder::from_reader("", reader).seipd_v1(&mut rng, SymmetricKeyAlgorithm::AES256);
    for target in setup.targets() {
        target.add_to(&mut builder, &mut rng)?;
    }
    builder.sign_with_subpackets(
        setup.signing(),
        Password::empty(),
        HashAlgorithm::Sha256,
        ops::signature_subpackets(setup.signing(), &setup.intended, extra)?,
    );
    let (pending, writer) = Pending::create(output)?;
    let mut counter = CountingWriter { inner: writer, written: 0 };
    builder.to_writer(&mut rng, &mut counter).map_err(|e| Failure::new(Code::BadRequest, e.to_string()))?;
    let written = counter.written;
    pending.finish(counter.inner)?;
    Ok(written)
}

struct CountingWriter<W> {
    inner: W,
    written: u64,
}

impl<W: Write> Write for CountingWriter<W> {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        let n = self.inner.write(buf)?;
        self.written += n as u64;
        Ok(n)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.inner.flush()
    }
}

pub struct FileDecrypted {
    pub file_name: String,
    pub size: u64,
    pub signature: ops::SignatureStatus,
    pub notations: Vec<NamedValue>,
    pub quantum_safe: bool,
    pub recipients: Vec<String>,
}

fn is_armored(reader: &mut impl BufRead) -> Result<bool> {
    let head = reader.fill_buf().map_err(Failure::internal)?;
    let text = String::from_utf8_lossy(&head[..head.len().min(64)]);
    Ok(text.trim_start().starts_with("-----BEGIN PGP MESSAGE-----"))
}

fn integrity(e: impl std::fmt::Display) -> Failure {
    Failure::new(Code::IntegrityFailure, e.to_string())
}

/// Decrypts an OpenPGP file (binary or armored) with any of `secrets` into `output`, and checks its signature
/// against `senders`. `output` exists afterwards only if everything verified.
pub fn decrypt_file(
    input: &Path,
    output: &Path,
    secrets: &[&str],
    senders: &[String],
    chat: Option<&str>,
    max_output: Option<u64>,
) -> Result<FileDecrypted> {
    let (file, input_size) = open_input(input)?;
    if secrets.is_empty() || secrets.len() > 8 {
        return Err(Failure::new(Code::BadRequest, "1-8 secret keys"));
    }
    let keys = secrets.iter().map(|s| ops::parse_secret(s)).collect::<Result<Vec<_>>>()?;
    let sender_certs = senders.iter().filter_map(|s| ops::parse_public(s).ok()).collect::<Vec<_>>();
    let ours: Vec<Fingerprint> = keys.iter().map(|k| k.primary_key.fingerprint()).collect();

    let mut buffered = BufReader::with_capacity(256 * 1024, file);
    let armored = is_armored(&mut buffered)?;
    let (limited, outer_gate) = HeaderLimit::new(buffered, MAX_HEADER);
    let message = if armored {
        Message::from_armor(limited).map_err(Failure::malformed)?.0
    } else {
        Message::from_bytes(limited).map_err(Failure::malformed)?
    };
    let pq = match &message {
        Message::Encrypted { esk, .. } if esk.len() > ops::MAX_SESSION_KEY_PACKETS => {
            return Err(Failure::new(Code::TooLarge, "too many session key packets"));
        }
        Message::Encrypted { esk, .. } => ops::quantum_safe(esk),
        _ => return Err(Failure::new(Code::NotEncrypted, "not an encrypted message")),
    };
    let password = Password::empty();
    let passwords: Vec<&Password> = keys.iter().map(|_| &password).collect();
    let ring = TheRing {
        secret_keys: keys.iter().collect(),
        key_passwords: passwords,
        // The plaintext goes to a private file and is used only after the integrity check at the end passed.
        decrypt_options: DecryptionOptions::new().enable_gnupg_aead().set_seipdv1_read_mode(Seipdv1ReadMode::Streaming),
        ..Default::default()
    };
    let (mut message, _) = message.decrypt_the_ring(ring, true).map_err(|e| match e {
        pgp::errors::Error::MissingKey => Failure::new(Code::NotForUs, "not encrypted to this key"),
        other => integrity(other),
    })?;
    outer_gate.store(true, Ordering::Relaxed);

    let limit = if message.is_compressed() {
        EXPANSION_SLACK
            .saturating_add(input_size.saturating_mul(MAX_EXPANSION))
            .min(MAX_FILE)
            .min(max_output.unwrap_or(u64::MAX))
    } else {
        MAX_FILE
    };
    let (mut out, pending, writer) = if message.is_compressed() {
        let decompressor = pgp::packet::Decompressor::from_reader(&mut message).map_err(Failure::malformed)?;
        let (inner_limited, inner_gate) =
            HeaderLimit::new(BufReader::with_capacity(64 * 1024, decompressor), MAX_HEADER);
        let mut inner = Message::from_bytes(inner_limited).map_err(Failure::malformed)?;
        inner_gate.store(true, Ordering::Relaxed);
        read_out(&mut inner, output, limit, &sender_certs, &ours)?
    } else {
        read_out(&mut message, output, limit, &sender_certs, &ours)?
    };
    // Everything left in the encrypted packet is read, so its integrity check (at the very end) has run before the
    // file is used. A valid message has nothing left here.
    let mut rest = Vec::new();
    (&mut message).take(MAX_HEADER + 1).read_to_end(&mut rest).map_err(integrity)?;
    if rest.len() as u64 > MAX_HEADER {
        return Err(Failure::new(Code::Malformed, "trailing data"));
    }
    pending.finish(writer)?;
    out.quantum_safe = pq;
    // Written for another chat (its signature names that chat) and re-sent here.
    if let (Some(chat), ops::SignatureStatus::Verified { fingerprint, .. }) = (chat, &out.signature)
        && out.notations.iter().any(|n| n.name == ops::CHAT_NOTATION && n.value != chat)
    {
        out.signature = ops::SignatureStatus::Readdressed(fingerprint.clone());
    }
    Ok(out)
}

fn read_out(
    message: &mut Message<'_>,
    output: &Path,
    limit: u64,
    senders: &[pgp::composed::SignedPublicKey],
    ours: &[Fingerprint],
) -> Result<(FileDecrypted, Pending, BufWriter<File>)> {
    if message.is_compressed() || message.is_encrypted() {
        return Err(Failure::new(Code::Unsupported, "nested message"));
    }
    if let Message::Signed { reader, .. } = &*message
        && reader.num_signatures() > MAX_SIGNATURES
    {
        return Err(Failure::new(Code::TooLarge, "too many signatures"));
    }
    let file_name =
        message.literal_data_header().map(|h| String::from_utf8_lossy(h.file_name()).into_owned()).unwrap_or_default();
    let (pending, mut writer) = Pending::create(output)?;
    let mut buf = vec![0u8; 256 * 1024];
    let mut copied: u64 = 0;
    loop {
        let n = message.read(&mut buf).map_err(integrity)?;
        if n == 0 {
            break;
        }
        copied += n as u64;
        if copied > limit {
            return Err(Failure::new(Code::TooLarge, "decrypted file too large"));
        }
        writer.write_all(&buf[..n]).map_err(Failure::internal)?;
    }
    let (signature, verified) = ops::check_signatures_at(message, senders, ours);
    let notations = signature_notations(message, verified);
    let recipients = ops::signed_recipients(message, verified);
    let out = FileDecrypted {
        file_name: clean_file_name(&file_name),
        size: copied,
        signature,
        notations,
        quantum_safe: false,
        recipients,
    };
    Ok((out, pending, writer))
}

/// The notations of the signature that verified, or else of the first one (shown with a warning mark then).
fn signature_notations(message: &Message<'_>, verified: Option<usize>) -> Vec<NamedValue> {
    let sigs = ops::signatures(message);
    let Some(sig) = verified.and_then(|i| sigs.get(i)).or(sigs.first()) else {
        return Vec::new();
    };
    let mut total = 0;
    sig.notations()
        .into_iter()
        .filter(|n| n.readable)
        .filter_map(|n| {
            let name = String::from_utf8(n.name.to_vec()).ok()?;
            let value = String::from_utf8(n.value.to_vec()).ok()?;
            total += name.len() + value.len();
            (total <= MAX_NOTATIONS_BYTES).then_some(NamedValue { name, value })
        })
        .collect()
}

/// The embedded file name, reduced to a plain name: no folders, no control characters.
fn clean_file_name(name: &str) -> String {
    let base = name.rsplit(['/', '\\']).next().unwrap_or("");
    let cleaned: String = base.chars().filter(|c| !c.is_control()).take(200).collect();
    match cleaned.trim() {
        "" | "." | ".." => String::new(),
        _ => cleaned.trim().to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn file_names_are_cleaned() {
        assert_eq!(clean_file_name("../../etc/passwd"), "passwd");
        assert_eq!(clean_file_name("C:\\x\\photo.jpg"), "photo.jpg");
        assert_eq!(clean_file_name("a\u{0}b\nc.txt"), "abc.txt");
        assert_eq!(clean_file_name(".."), "");
        assert_eq!(clean_file_name("照片.heic"), "照片.heic");
    }

    #[test]
    fn header_limit_stops_until_opened() {
        let data = [7u8; 100];
        let (mut limited, gate) = HeaderLimit::new(&data[..], 10);
        let mut buf = [0u8; 64];
        assert_eq!(limited.read(&mut buf).unwrap(), 10);
        assert!(limited.read(&mut buf).is_err());
        gate.store(true, Ordering::Relaxed);
        let mut rest = Vec::new();
        limited.read_to_end(&mut rest).unwrap();
        assert_eq!(rest.len(), 90);
    }
}

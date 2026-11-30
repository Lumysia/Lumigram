//! The operations Lumigram needs, each with the input limits and policy checks rPGP leaves to its caller.

use std::io::Read;

use pgp::{
    composed::{
        ArmorOptions, CleartextSignedMessage, DecryptionOptions, Deserializable, EncryptionCaps, EncryptionSeipdV1,
        KeyType, Message, MessageBuilder, SecretKeyParamsBuilder, SignedPublicKey, SignedSecretKey,
        SubkeyParamsBuilder, SubpacketConfig, TheRing,
    },
    crypto::{ecc_curve::ECCCurve, hash::HashAlgorithm, sym::SymmetricKeyAlgorithm},
    packet::{Signature, SignatureType, Subpacket, SubpacketData},
    types::{
        CompressionAlgorithm, Fingerprint, KeyDetails, KeyVersion, Password, S2kParams, Seipdv1ReadMode, SigningKey,
        StringToKey, Tag, Timestamp,
    },
};
use rand::{Rng, rngs::ThreadRng, thread_rng};
use sha2::{Digest, Sha512};

use crate::cert::{self, CertView, Component, KeyRef};
use crate::error::{Code, Failure, Result};

/// Telegram's limit for one text message, in UTF-16 code units; armor is ASCII, so this counts bytes too.
pub const MAX_MESSAGE_CHARS: usize = 4096;
/// Plaintext bytes per chunk to start from. Ed25519/X25519 overhead keeps 2,000 bytes under 4,096 armored.
const CHUNK_BYTES: usize = 2000;
/// Telegram never delivers more than 4,096 characters; the rest is headroom for line endings and pasted messages.
pub const MAX_ARMORED_MESSAGE: usize = 8 * 1024;
pub const MAX_KEY: usize = 256 * 1024;
pub const MAX_PLAINTEXT: usize = 64 * 1024;
/// Decrypted (and decompressed) output. Four times what fits in one Telegram message, so a crafted message can't
/// hand the text bubble much more than Telegram itself would.
pub const MAX_OUTPUT: usize = 16 * 1024;
/// Exported secret keys sit in Files or mail, so the passphrase protecting them must hold up to guessing.
pub const MIN_EXPORT_PASSPHRASE: usize = 12;
pub const MAX_SESSION_KEY_PACKETS: usize = 16;

fn now() -> u32 {
    Timestamp::now().as_secs()
}

fn check_size(input: &str, limit: usize) -> Result<()> {
    if input.len() > limit {
        return Err(Failure::new(Code::TooLarge, format!("{} bytes, limit {limit}", input.len())));
    }
    Ok(())
}

pub fn hex(fp: &Fingerprint) -> String {
    fp.as_bytes().iter().map(|b| format!("{b:02X}")).collect()
}

pub fn parse_public(armored: &str) -> Result<SignedPublicKey> {
    check_size(armored, MAX_KEY)?;
    let (keys, _) = SignedPublicKey::from_string_many(armored).map_err(Failure::malformed)?;
    let mut keys = keys.take(2);
    let key = keys.next().ok_or_else(|| Failure::new(Code::Malformed, "no public key"))?.map_err(Failure::malformed)?;
    if keys.next().is_some() {
        return Err(Failure::new(Code::MultipleKeys, "more than one key"));
    }
    Ok(key)
}

pub fn parse_secret(armored: &str) -> Result<SignedSecretKey> {
    check_size(armored, MAX_KEY)?;
    let (keys, _) =
        SignedSecretKey::from_string_many(armored).map_err(|_| Failure::new(Code::NotASecretKey, "no secret key"))?;
    let mut keys = keys.take(2);
    let key = keys
        .next()
        .ok_or_else(|| Failure::new(Code::NotASecretKey, "no secret key"))?
        .map_err(|_| Failure::new(Code::NotASecretKey, "no secret key"))?;
    if keys.next().is_some() {
        return Err(Failure::new(Code::MultipleKeys, "more than one key"));
    }
    Ok(key)
}

pub struct KeyInfo {
    pub fingerprint: String,
    pub user_ids: Vec<String>,
    /// The one user ID a shared copy of the key carries (see [`cert::minimize`]).
    pub shared_user_id: Option<String>,
    pub created: u32,
    pub algorithm: String,
    pub public_key: String,
}

/// A certificate usable to talk with now: not revoked or expired, with keys to encrypt to and verify with.
fn usable_view(cert: &SignedPublicKey) -> Result<CertView> {
    let view = cert::evaluate(cert);
    key_problem(&view, now()).map_or(Ok(view), Err)
}

/// Why a certificate can't be used to talk with at `t`, if it can't.
fn key_problem(view: &CertView, t: u32) -> Option<Failure> {
    let weak = || Failure::new(Code::WeakHash, "self-signatures use a hash that is no longer safe (SHA-1, MD5)");
    if view.revoked {
        return Some(Failure::new(Code::Revoked, "key is revoked"));
    }
    if !view.bound {
        return Some(if view.weak_signatures {
            weak()
        } else {
            Failure::new(Code::Malformed, "no valid self-signature")
        });
    }
    if !view.is_valid_at(t) {
        return Some(Failure::new(Code::Expired, "key is expired"));
    }
    if view.encryption_key(t).is_none() {
        return Some(if view.weak_signatures {
            weak()
        } else {
            Failure::new(Code::NoEncryptionKey, "no usable encryption key")
        });
    }
    if view.signing_key(t).is_none() {
        return Some(if view.weak_signatures {
            weak()
        } else {
            Failure::new(Code::NoSigningKey, "no usable signing key")
        });
    }
    None
}

fn armored_public(cert: &SignedPublicKey, view: &CertView) -> Result<String> {
    cert::minimize(cert, view).to_armored_string(ArmorOptions::default()).map_err(Failure::internal)
}

fn key_info(cert: &SignedPublicKey, view: &CertView) -> Result<KeyInfo> {
    Ok(KeyInfo {
        fingerprint: hex(&view.fingerprint),
        user_ids: view.user_ids.clone(),
        shared_user_id: view.primary_user_id().map(str::to_owned),
        created: view.created,
        algorithm: format!("{:?}", cert.primary_key.algorithm()),
        public_key: armored_public(cert, view)?,
    })
}

/// A shared public key, checked and reduced to what we use.
pub fn inspect_public(armored: &str) -> Result<KeyInfo> {
    let cert = parse_public(armored)?;
    let view = usable_view(&cert)?;
    key_info(&cert, &view)
}

/// Which of `certifiers` (public keys) certified a user ID of `armored`: an account's earlier key vouching for its
/// new one, so a chat partner who trusted the earlier key takes the new one without a warning.
pub fn certified_by(armored: &str, certifiers: &[String]) -> Result<Vec<String>> {
    let cert = parse_public(armored)?;
    let view = usable_view(&cert)?;
    let mut found = Vec::new();
    for certifier in certifiers.iter().filter_map(|c| parse_public(c).ok()) {
        let certifier_view = cert::evaluate(&certifier);
        if certifier_view.revoked || certifier_view.fingerprint == view.fingerprint {
            continue;
        }
        let vouches = cert.details.users.iter().any(|user| {
            view.user_ids.iter().any(|u| u.as_bytes() == user.id.id())
                && user.signatures.iter().any(|sig| {
                    let made = sig.created().map(Timestamp::as_secs).unwrap_or(0);
                    sig.typ() == Some(SignatureType::CertGeneric)
                        && strong_hash(sig.hash_alg())
                        && certifier_view.is_valid_at(made)
                        && sig
                            .verify_third_party_certification(
                                &cert.primary_key,
                                &certifier.primary_key,
                                Tag::UserId,
                                &user.id,
                            )
                            .is_ok()
                })
        });
        if vouches {
            found.push(hex(&certifier_view.fingerprint));
        }
    }
    Ok(found)
}

/// The public key to share for `secret`, certified by each of `certifiers` (the account's earlier secret keys) on its
/// primary user ID: standard OpenPGP certifications, which GnuPG imports too.
pub fn share_key(secret: &str, certifiers: &[&str]) -> Result<String> {
    let key = parse_secret(secret)?;
    let cert = key.to_public_key();
    let view = usable_view(&cert)?;
    let mut shared = cert::minimize(&cert, &view);
    let mut rng = thread_rng();
    for certifier in certifiers {
        let Ok(old) = parse_secret(certifier) else { continue };
        if old.primary_key.secret_params().is_encrypted() || old.primary_key.fingerprint() == view.fingerprint {
            continue;
        }
        let old_view = cert::evaluate(&old.to_public_key());
        if !old_view.is_valid_at(now()) {
            continue;
        }
        let Some(user) = shared.details.users.first_mut() else { break };
        let signed = user
            .id
            .sign_third_party(
                &mut rng,
                &old.primary_key,
                &Password::empty(),
                &shared.primary_key,
                SignatureType::CertGeneric,
            )
            .map_err(Failure::internal)?;
        user.signatures.extend(signed.signatures);
    }
    shared.to_armored_string(ArmorOptions::default()).map_err(Failure::internal)
}

pub struct Clearsigned {
    /// The signed text with plain line breaks, dash-escaping removed.
    pub text: String,
    pub signature: SignatureStatus,
}

/// Checks a cleartext-signed message (`-----BEGIN PGP SIGNED MESSAGE-----`) against `senders`.
pub fn verify_clearsigned(armored: &str, senders: &[String]) -> Result<Clearsigned> {
    check_size(armored, MAX_ARMORED_MESSAGE)?;
    let (message, _) = CleartextSignedMessage::from_string(armored).map_err(Failure::malformed)?;
    if message.signatures().is_empty() || message.signatures().len() > crate::files::MAX_SIGNATURES {
        return Err(Failure::new(Code::Malformed, "no or too many signatures"));
    }
    let certs = senders.iter().filter_map(|s| parse_public(s).ok()).collect::<Vec<_>>();
    let signed = message.signed_text();
    let sigs: Vec<&Signature> = message.signatures().iter().collect();
    let verify = |index: usize, cert: &SignedPublicKey, k: &KeyRef| match k.component {
        Component::Primary => sigs[index].verify(&cert.primary_key, signed.as_bytes()).is_ok(),
        Component::Subkey(i) => sigs[index].verify(&cert.public_subkeys[i].key, signed.as_bytes()).is_ok(),
    };
    let (status, _) = judge_signatures(&sigs, &certs, &[], verify);
    // A cleartext signature is public; naming recipients doesn't bind it to anyone.
    let status = match status {
        SignatureStatus::Readdressed(fingerprint) => SignatureStatus::Verified { fingerprint, addressed: false },
        other => other,
    };
    Ok(Clearsigned { text: signed.replace("\r\n", "\n"), signature: status })
}

pub struct SecretInfo {
    pub secret_key: String,
    pub info: KeyInfo,
}

fn secret_info(key: &SignedSecretKey) -> Result<SecretInfo> {
    let cert = key.to_public_key();
    let view = usable_view(&cert)?;
    if secret_signer(key, &view).is_none() {
        return Err(Failure::new(Code::NoSigningKey, "no secret signing key"));
    }
    let secret_key = key.to_armored_string(ArmorOptions::default()).map_err(Failure::internal)?;
    Ok(SecretInfo { secret_key, info: key_info(&cert, &view)? })
}

/// The stored secret key as it is now. Unlike [`import_secret`] it accepts a key that has expired since it was
/// stored (it still decrypts what was sent to it); `problem` says why it can't sign or be encrypted to any more.
pub struct OwnKeyStatus {
    pub info: KeyInfo,
    pub problem: Option<Code>,
}

pub fn own_key_status(armored: &str) -> Result<OwnKeyStatus> {
    let key = parse_secret(armored)?;
    let cert = key.to_public_key();
    let view = cert::evaluate(&cert);
    let mut problem = key_problem(&view, now()).map(|f| f.code);
    if problem.is_none() && secret_signer(&key, &view).is_none() {
        problem = Some(Code::NoSigningKey);
    }
    Ok(OwnKeyStatus { info: key_info(&cert, &view)?, problem })
}

/// A v4 Ed25519 key with a Curve25519 encryption subkey: what GnuPG 2.4 and every other OpenPGP app reads.
pub fn generate(user_id: &str) -> Result<SecretInfo> {
    if user_id.trim().is_empty() || user_id.len() > 256 {
        return Err(Failure::new(Code::BadRequest, "user ID must be 1-256 bytes"));
    }
    let mut encryption = SubkeyParamsBuilder::default();
    encryption
        .version(KeyVersion::V4)
        .key_type(KeyType::ECDH(ECCCurve::Curve25519Legacy))
        .can_encrypt(EncryptionCaps::All);
    let mut params = SecretKeyParamsBuilder::default();
    params
        .version(KeyVersion::V4)
        .key_type(KeyType::Ed25519Legacy)
        .can_certify(true)
        .can_sign(true)
        .primary_user_id(user_id.to_owned())
        .preferred_symmetric_algorithms(
            [SymmetricKeyAlgorithm::AES256, SymmetricKeyAlgorithm::AES128].into_iter().collect(),
        )
        .preferred_hash_algorithms([HashAlgorithm::Sha512, HashAlgorithm::Sha256].into_iter().collect())
        .preferred_compression_algorithms([CompressionAlgorithm::Uncompressed].into_iter().collect())
        .feature_seipd_v1(true)
        .feature_seipd_v2(false)
        .subkeys(vec![encryption.build().map_err(Failure::internal)?]);
    let key = params.build().map_err(Failure::internal)?.generate(thread_rng()).map_err(Failure::internal)?;
    secret_info(&key)
}

/// Imports a secret key, unlocking it with `passphrase` so it can be used without prompts.
pub fn import_secret(armored: &str, passphrase: &str) -> Result<SecretInfo> {
    let mut key = parse_secret(armored)?;
    let password = Password::from(passphrase);
    let wrong = |_| Failure::new(Code::WrongPassphrase, "wrong passphrase");
    if key.primary_key.secret_params().is_encrypted() {
        key.primary_key.remove_password(&password).map_err(wrong)?;
    }
    for sub in &mut key.secret_subkeys {
        if sub.key.secret_params().is_encrypted() {
            sub.key.remove_password(&password).map_err(wrong)?;
        }
    }
    secret_info(&key)
}

/// The stored (unlocked) secret key, protected with `passphrase` for export (iterated and salted SHA-256, AES-256:
/// GnuPG 2.4 cannot read Argon2-protected keys).
pub fn export_secret(armored: &str, passphrase: &str) -> Result<String> {
    if passphrase.chars().count() < MIN_EXPORT_PASSPHRASE {
        return Err(Failure::new(Code::WeakPassphrase, format!("at least {MIN_EXPORT_PASSPHRASE} characters")));
    }
    let mut key = parse_secret(armored)?;
    let password = Password::from(passphrase);
    let version = key.primary_key.version();
    key.primary_key.set_password_with_s2k(&password, export_s2k(version)).map_err(Failure::internal)?;
    for sub in &mut key.secret_subkeys {
        sub.key.set_password_with_s2k(&password, export_s2k(version)).map_err(Failure::internal)?;
    }
    key.to_armored_string(ArmorOptions::default()).map_err(Failure::internal)
}

/// v4: AES-256 with iterated and salted SHA-256 at the largest count OpenPGP allows (about 65 MB hashed per
/// guess, GnuPG reads it). v6 keys keep rPGP's Argon2 default.
fn export_s2k(version: KeyVersion) -> S2kParams {
    let mut rng = thread_rng();
    match version {
        KeyVersion::V6 => S2kParams::new_default(rng, version),
        _ => {
            let sym_alg = SymmetricKeyAlgorithm::AES256;
            let mut iv = vec![0u8; sym_alg.block_size()];
            rng.fill(&mut iv[..]);
            S2kParams::Cfb { sym_alg, s2k: StringToKey::new_iterated(rng, HashAlgorithm::Sha256, 255), iv: iv.into() }
        }
    }
}

fn secret_signer<'k>(key: &'k SignedSecretKey, view: &CertView) -> Option<&'k dyn SigningKey> {
    let mut candidates = view.signing_keys_at(now());
    candidates.sort_by_key(|k| std::cmp::Reverse(k.created));
    candidates.into_iter().find_map(|k| -> Option<&'k dyn SigningKey> {
        let plain = |encrypted: bool| !encrypted;
        if k.fingerprint == key.primary_key.fingerprint() {
            return plain(key.primary_key.secret_params().is_encrypted())
                .then_some(&key.primary_key as &dyn SigningKey);
        }
        key.secret_subkeys
            .iter()
            .find(|s| s.key.fingerprint() == k.fingerprint && plain(s.key.secret_params().is_encrypted()))
            .map(|s| &s.key as &dyn SigningKey)
    })
}

/// Splits `text` into pieces of at most `budget` bytes, preferring line breaks, then spaces, and never inside a
/// character or right before a joiner, variation selector or combining mark.
pub fn split_text(text: &str, budget: usize) -> Vec<&str> {
    let mut pieces = Vec::new();
    let mut rest = text;
    while rest.len() > budget {
        let mut cut = budget;
        while cut > 0 && !(rest.is_char_boundary(cut) && !continues_cluster(&rest[cut..])) {
            cut -= 1;
        }
        if cut == 0 {
            // A single cluster longer than the budget: keep it whole.
            let mut chars = rest.char_indices().skip(1);
            cut = loop {
                match chars.next() {
                    Some((i, _)) if !continues_cluster(&rest[i..]) => break i,
                    Some(_) => {}
                    None => break rest.len(),
                }
            };
        }
        let head = &rest[..cut];
        let soft = head.rfind('\n').or_else(|| head.rfind(' ')).filter(|&i| i >= cut / 2).map(|i| i + 1);
        let cut = soft.unwrap_or(cut);
        pieces.push(&rest[..cut]);
        rest = &rest[cut..];
    }
    if !rest.is_empty() || pieces.is_empty() {
        pieces.push(rest);
    }
    pieces
}

fn continues_cluster(next: &str) -> bool {
    next.chars().next().is_some_and(|c| {
        matches!(c as u32,
            0x200D | 0xFE00..=0xFE0F | 0xE0100..=0xE01EF | 0x0300..=0x036F | 0x1AB0..=0x1AFF | 0x1DC0..=0x1DFF
            | 0x20D0..=0x20FF | 0xFE20..=0xFE2F | 0x1F3FB..=0x1F3FF | 0xE0020..=0xE007F | 0x3099..=0x309A)
    })
}

pub enum Recipient<'k> {
    Primary(&'k SignedPublicKey),
    Subkey(&'k pgp::composed::SignedPublicSubKey),
}

impl Recipient<'_> {
    pub fn add_to<R: Read>(
        &self,
        builder: &mut MessageBuilder<'_, R, EncryptionSeipdV1>,
        rng: &mut ThreadRng,
    ) -> Result<()> {
        match self {
            Recipient::Primary(k) => builder.encrypt_to_key(&mut *rng, *k),
            Recipient::Subkey(k) => builder.encrypt_to_key(&mut *rng, *k),
        }
        .map(|_| ())
        .map_err(Failure::internal)
    }
}

fn recipient<'k>(cert: &'k SignedPublicKey, key: &KeyRef) -> Recipient<'k> {
    match key.component {
        Component::Primary => Recipient::Primary(cert),
        Component::Subkey(i) => Recipient::Subkey(&cert.public_subkeys[i]),
    }
}

/// Everything a message to `recipients` from `signer` needs: their certificates checked, the sender's signing key,
/// and the fingerprints the signature names as recipients.
pub struct EncryptionSetup {
    key: SignedSecretKey,
    own: SignedPublicKey,
    own_view: CertView,
    certs: Vec<SignedPublicKey>,
    encryption_keys: Vec<(usize, KeyRef)>,
    pub intended: Vec<Fingerprint>,
}

impl EncryptionSetup {
    /// Recipients' certificates must be usable now; the sender is always a recipient too (their other devices).
    pub fn new(recipients: &[String], signer: &str) -> Result<EncryptionSetup> {
        if recipients.is_empty() || recipients.len() > MAX_SESSION_KEY_PACKETS - 1 {
            return Err(Failure::new(Code::BadRequest, "1-15 recipients"));
        }
        let key = parse_secret(signer)?;
        let own = key.to_public_key();
        let own_view = usable_view(&own)?;
        let certs = recipients.iter().map(|r| parse_public(r)).collect::<Result<Vec<_>>>()?;
        let views = certs.iter().map(usable_view).collect::<Result<Vec<_>>>()?;
        let t = now();
        let mut intended: Vec<Fingerprint> = Vec::new();
        let mut encryption_keys: Vec<(usize, KeyRef)> = Vec::new();
        for (index, view) in views.iter().chain(std::iter::once(&own_view)).enumerate() {
            if !intended.contains(&view.fingerprint) {
                intended.push(view.fingerprint.clone());
            }
            let k = view.encryption_key(t).expect("usable_view checked it");
            if !encryption_keys.iter().any(|(_, e)| e.fingerprint == k.fingerprint) {
                encryption_keys.push((index, k.clone()));
            }
        }
        if secret_signer(&key, &own_view).is_none() {
            return Err(Failure::new(Code::NoSigningKey, "no secret signing key"));
        }
        Ok(EncryptionSetup { key, own, own_view, certs, encryption_keys, intended })
    }

    pub fn signing(&self) -> &dyn SigningKey {
        secret_signer(&self.key, &self.own_view).expect("checked when set up")
    }

    pub fn targets(&self) -> Vec<Recipient<'_>> {
        self.encryption_keys
            .iter()
            .map(|(index, k)| recipient(self.certs.get(*index).unwrap_or(&self.own), k))
            .collect()
    }
}

/// Encrypts `text` to every recipient and to the sender (so their other devices can read it too), signed by the
/// sender. Returns one armored message per piece, each within Telegram's message limit.
pub fn encrypt(text: &str, recipients: &[String], signer: &str) -> Result<Vec<String>> {
    check_size(text, MAX_PLAINTEXT)?;
    if text.is_empty() {
        return Err(Failure::new(Code::BadRequest, "empty text"));
    }
    let setup = EncryptionSetup::new(recipients, signer)?;
    let targets = setup.targets();
    let mut budget = CHUNK_BYTES;
    'retry: loop {
        let mut out = Vec::new();
        for piece in split_text(text, budget) {
            let armored = encrypt_one(piece, &targets, &setup.intended, setup.signing())?;
            if armored.len() > MAX_MESSAGE_CHARS {
                if budget <= 64 {
                    return Err(Failure::new(Code::TooLarge, "recipients' keys leave no room for text"));
                }
                budget = budget * 3 / 4;
                continue 'retry;
            }
            out.push(armored);
        }
        return Ok(out);
    }
}

/// The signature names every recipient (RFC 9580 Intended Recipient Fingerprint), so it can't be re-encrypted to
/// someone else and still pass as written to them. `extra` adds hashed subpackets (notations).
pub fn signature_subpackets(
    signing: &dyn SigningKey,
    intended: &[Fingerprint],
    extra: Vec<Subpacket>,
) -> Result<SubpacketConfig> {
    let mut hashed = vec![
        Subpacket::regular(SubpacketData::IssuerFingerprint(signing.fingerprint())),
        Subpacket::regular(SubpacketData::SignatureCreationTime(Timestamp::now())),
    ];
    hashed
        .extend(intended.iter().map(|fp| Subpacket::regular(SubpacketData::IntendedRecipientFingerprint(fp.clone()))));
    let mut unhashed = Vec::new();
    if signing.version() <= KeyVersion::V4 {
        unhashed.push(Subpacket::regular(SubpacketData::IssuerKeyId(signing.legacy_key_id())));
    }
    let collect = |v: Vec<pgp::errors::Result<Subpacket>>| v.into_iter().collect::<pgp::errors::Result<Vec<_>>>();
    let mut hashed = collect(hashed).map_err(Failure::internal)?;
    hashed.extend(extra);
    Ok(SubpacketConfig::UserDefined { hashed, unhashed: collect(unhashed).map_err(Failure::internal)? })
}

fn encrypt_one(
    piece: &str,
    targets: &[Recipient],
    intended: &[Fingerprint],
    signing: &dyn SigningKey,
) -> Result<String> {
    let mut rng = thread_rng();
    let mut builder =
        MessageBuilder::from_bytes("", piece.as_bytes().to_vec()).seipd_v1(&mut rng, SymmetricKeyAlgorithm::AES256);
    for target in targets {
        match target {
            Recipient::Primary(k) => builder.encrypt_to_key(&mut rng, *k),
            Recipient::Subkey(k) => builder.encrypt_to_key(&mut rng, *k),
        }
        .map_err(Failure::internal)?;
    }
    builder.sign_with_subpackets(
        signing,
        Password::empty(),
        HashAlgorithm::Sha256,
        signature_subpackets(signing, intended, Vec::new())?,
    );
    builder.to_armored_string(&mut rng, ArmorOptions::default()).map_err(Failure::internal)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SignatureStatus {
    /// Signed by one of the expected senders' keys; holds that certificate's fingerprint, and whether the signature
    /// names us as a recipient (messages from apps that don't add Intended Recipient Fingerprints don't).
    Verified {
        fingerprint: String,
        addressed: bool,
    },
    /// A valid signature by an expected sender, made for other recipients only: re-encrypted to us by someone else.
    Readdressed(String),
    Unsigned,
    /// Signed, but not by any expected sender; holds the issuer fingerprint or key ID if the signature names one.
    UnknownSigner(Option<String>),
    /// Signed by an expected sender's key, but the signature does not verify.
    Bad,
}

pub struct Decrypted {
    pub text: String,
    pub signature: SignatureStatus,
}

/// Decrypts one armored message with `secret`, and checks its signature against `senders`.
/// Nothing is returned unless the whole message decrypted and its integrity protection verified.
pub fn decrypt(armored: &str, secret: &str, senders: &[String]) -> Result<Decrypted> {
    check_size(armored, MAX_ARMORED_MESSAGE)?;
    let key = parse_secret(secret)?;
    let sender_certs = senders.iter().filter_map(|s| parse_public(s).ok()).collect::<Vec<_>>();

    let (message, _) = Message::from_string(armored).map_err(Failure::malformed)?;
    match &message {
        Message::Encrypted { esk, .. } if esk.len() > MAX_SESSION_KEY_PACKETS => {
            return Err(Failure::new(Code::TooLarge, "too many session key packets"));
        }
        Message::Encrypted { .. } => {}
        _ => return Err(Failure::new(Code::NotEncrypted, "not an encrypted message")),
    }

    let password = Password::empty();
    let ring = TheRing {
        secret_keys: vec![&key],
        key_passwords: vec![&password],
        // GnuPG's OCB packet is authenticated encryption too; it is what GnuPG sends to keys advertising it.
        decrypt_options: DecryptionOptions::new()
            .enable_gnupg_aead()
            .set_seipdv1_read_mode(Seipdv1ReadMode::CheckFirst { max_message_size: MAX_ARMORED_MESSAGE }),
        ..Default::default()
    };
    let (mut message, _) = message.decrypt_the_ring(ring, true).map_err(|e| match e {
        pgp::errors::Error::MissingKey => Failure::new(Code::NotForUs, "not encrypted to this key"),
        other => Failure::new(Code::IntegrityFailure, other.to_string()),
    })?;
    // One compression layer, expanded by us under a cap: the packets inside (not only the text) are bounded.
    let mut packets = Vec::new();
    let mut message = if message.is_compressed() {
        let mut raw = Vec::new();
        (&mut message)
            .take(MAX_ARMORED_MESSAGE as u64 + 1)
            .read_to_end(&mut raw)
            .map_err(|e| Failure::new(Code::IntegrityFailure, e.to_string()))?;
        if raw.len() > MAX_ARMORED_MESSAGE {
            return Err(Failure::new(Code::TooLarge, "compressed data too large"));
        }
        pgp::packet::Decompressor::from_reader(&raw[..])
            .map_err(Failure::malformed)?
            .take(MAX_OUTPUT as u64 + 1)
            .read_to_end(&mut packets)
            .map_err(Failure::malformed)?;
        if packets.len() > MAX_OUTPUT {
            return Err(Failure::new(Code::TooLarge, "decrypted message too large"));
        }
        Message::from_bytes(&packets[..]).map_err(Failure::malformed)?
    } else {
        message
    };
    if message.is_compressed() || message.is_encrypted() {
        return Err(Failure::new(Code::Unsupported, "nested message"));
    }

    let mut data = Vec::new();
    (&mut message)
        .take(MAX_OUTPUT as u64 + 1)
        .read_to_end(&mut data)
        .map_err(|e| Failure::new(Code::IntegrityFailure, e.to_string()))?;
    if data.len() > MAX_OUTPUT {
        return Err(Failure::new(Code::TooLarge, "decrypted message too large"));
    }
    let signature = check_signatures(&message, &sender_certs, &[key.primary_key.fingerprint()]);
    let text = String::from_utf8(data).map_err(|_| Failure::new(Code::NotText, "not UTF-8 text"))?;
    Ok(Decrypted { text, signature })
}

pub fn signatures<'m>(message: &'m Message<'_>) -> Vec<&'m Signature> {
    match message {
        Message::Signed { reader, .. } => (0..reader.num_signatures()).filter_map(|i| reader.signature(i)).collect(),
        _ => Vec::new(),
    }
}

/// Hashes still safe for signatures; MD5, SHA-1 and RIPEMD-160 allow forgeries (rPGP only restricts post-quantum
/// algorithms itself).
pub fn strong_hash(alg: Option<HashAlgorithm>) -> bool {
    matches!(
        alg,
        Some(
            HashAlgorithm::Sha224
                | HashAlgorithm::Sha256
                | HashAlgorithm::Sha384
                | HashAlgorithm::Sha512
                | HashAlgorithm::Sha3_256
                | HashAlgorithm::Sha3_512
        )
    )
}

fn intended_recipients(sig: &Signature) -> Vec<&Fingerprint> {
    sig.config()
        .map(|c| {
            c.hashed_subpackets
                .iter()
                .filter_map(|p| match &p.data {
                    SubpacketData::IntendedRecipientFingerprint(fp) => Some(fp),
                    _ => None,
                })
                .collect()
        })
        .unwrap_or_default()
}

pub fn check_signatures(message: &Message<'_>, senders: &[SignedPublicKey], ours: &[Fingerprint]) -> SignatureStatus {
    check_signatures_at(message, senders, ours).0
}

/// The status, and which signature it comes from when one verified.
pub fn check_signatures_at(
    message: &Message<'_>,
    senders: &[SignedPublicKey],
    ours: &[Fingerprint],
) -> (SignatureStatus, Option<usize>) {
    let sigs = signatures(message);
    if sigs.is_empty() {
        return (SignatureStatus::Unsigned, None);
    }
    let verify = |index: usize, cert: &SignedPublicKey, k: &KeyRef| match k.component {
        Component::Primary => message.verify_nested_explicit(index, cert).is_ok(),
        Component::Subkey(i) => message.verify_nested_explicit(index, &cert.public_subkeys[i]).is_ok(),
    };
    judge_signatures(&sigs, senders, ours, verify)
}

/// The verdict over `sigs` (in a message or a cleartext signature), `verify` checking one with a sender's key.
pub fn judge_signatures(
    sigs: &[&Signature],
    senders: &[SignedPublicKey],
    ours: &[Fingerprint],
    verify: impl Fn(usize, &SignedPublicKey, &KeyRef) -> bool,
) -> (SignatureStatus, Option<usize>) {
    let views: Vec<CertView> = senders.iter().map(cert::evaluate).collect();
    let mut named_sender = false;
    for (index, sig) in sigs.iter().enumerate() {
        let made = sig.created().map(Timestamp::as_secs).unwrap_or(0);
        for (cert, view) in senders.iter().zip(&views) {
            for k in &view.signing {
                if !issued_by(sig, k) {
                    continue;
                }
                named_sender = true;
                let usable = view.signing_keys_at(made).iter().any(|u| u.fingerprint == k.fingerprint);
                let document = matches!(sig.typ(), Some(SignatureType::Binary | SignatureType::Text));
                if usable && document && strong_hash(sig.hash_alg()) && verify(index, cert, k) {
                    let recipients = intended_recipients(sig);
                    if !recipients.is_empty() && !recipients.iter().any(|r| ours.contains(r)) {
                        return (SignatureStatus::Readdressed(hex(&view.fingerprint)), Some(index));
                    }
                    let status = SignatureStatus::Verified {
                        fingerprint: hex(&view.fingerprint),
                        addressed: !recipients.is_empty(),
                    };
                    return (status, Some(index));
                }
            }
        }
    }
    if named_sender {
        return (SignatureStatus::Bad, None);
    }
    let issuer = sigs.first().and_then(|s| {
        s.issuer_fingerprint()
            .first()
            .map(|f| hex(f))
            .or_else(|| s.issuer_key_id().first().map(|id| id.as_ref().iter().map(|b| format!("{b:02X}")).collect()))
    });
    (SignatureStatus::UnknownSigner(issuer), None)
}

fn issued_by(sig: &Signature, key: &KeyRef) -> bool {
    let fps = sig.issuer_fingerprint();
    if !fps.is_empty() {
        return fps.iter().any(|f| **f == key.fingerprint);
    }
    let ids = sig.issuer_key_id();
    ids.is_empty() || ids.iter().any(|id| **id == key.key_id)
}

/// A 60-digit code both people see the same, from both fingerprints (as in Signal's safety numbers).
pub fn safety_code(a: &str, b: &str) -> Result<String> {
    let norm = |s: &str| -> Result<String> {
        let h: String = s.chars().filter(|c| !c.is_whitespace()).collect::<String>().to_ascii_uppercase();
        if h.len() < 32 || h.len() > 64 || !h.chars().all(|c| c.is_ascii_hexdigit()) {
            return Err(Failure::new(Code::BadRequest, "not a fingerprint"));
        }
        Ok(h)
    };
    let (a, b) = (norm(a)?, norm(b)?);
    let (lo, hi) = if a <= b { (a, b) } else { (b, a) };
    let mut digest = Sha512::digest(format!("lumigram-safety-code-1:{lo}:{hi}").as_bytes()).to_vec();
    for _ in 0..5200 {
        let mut h = Sha512::new();
        h.update(&digest);
        h.update(lo.as_bytes());
        h.update(hi.as_bytes());
        digest = h.finalize().to_vec();
    }
    let groups: Vec<String> = digest
        .chunks(5)
        .take(12)
        .map(|c| {
            let n = c.iter().fold(0u64, |acc, b| (acc << 8) | u64::from(*b));
            format!("{:05}", n % 100_000)
        })
        .collect();
    Ok(groups.join(" "))
}

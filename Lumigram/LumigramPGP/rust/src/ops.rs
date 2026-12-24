//! The operations Lumigram needs, each with the input limits and policy checks rPGP leaves to its caller.

use std::io::Read;

use pgp::{
    composed::{
        ArmorOptions, CleartextSignedMessage, DecryptionOptions, Deserializable, EncryptionCaps, EncryptionSeipdV1,
        KeyType, Message, MessageBuilder, SecretKeyParamsBuilder, SignedPublicKey, SignedSecretKey,
        SubkeyParamsBuilder, SubpacketConfig, TheRing,
    },
    crypto::{
        ecc_curve::ECCCurve, hash::HashAlgorithm, ml_kem768_x25519, public_key::PublicKeyAlgorithm,
        sym::SymmetricKeyAlgorithm,
    },
    packet::{
        KeyFlags, Notation, PubKeyInner, PublicSubkey, SecretSubkey, Signature, SignatureConfig, SignatureType,
        Subpacket, SubpacketData,
    },
    types::{
        CompressionAlgorithm, Fingerprint, KeyDetails, KeyVersion, Password, PlainSecretParams, PublicParams,
        S2kParams, SecretParams, Seipdv1ReadMode, SigningKey, StringToKey, Tag, Timestamp,
    },
};
use rand::{RngExt, rng, rngs::ThreadRng};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha512};

use crate::cert::{self, CertView, Component, KeyRef};
use crate::error::{Code, Failure, Result};

/// Telegram's limit for one text message, in UTF-16 code units; armor is ASCII, so this counts bytes too.
pub const MAX_MESSAGE_CHARS: usize = 4096;
/// Telegram never delivers more than 4,096 characters; the rest is headroom for line endings and pasted messages.
pub const MAX_ARMORED_MESSAGE: usize = 8 * 1024;
pub const MAX_KEY: usize = 256 * 1024;
pub const MAX_PLAINTEXT: usize = 64 * 1024;
/// Decrypted (and decompressed) output. Four times what fits in one Telegram message, so a crafted message can't
/// hand the text bubble much more than Telegram itself would.
pub const MAX_OUTPUT: usize = 16 * 1024;
/// Exported secret keys sit in Files or mail, so the passphrase protecting them must hold up to guessing.
pub const MIN_EXPORT_PASSPHRASE: usize = 12;
/// One per recipient: a group of up to 200 people, plus room for a sender's other keys.
pub const MAX_SESSION_KEY_PACKETS: usize = 256;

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
    /// Has a post-quantum encryption subkey usable now.
    pub pq: bool,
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
        pq: view.pq_encryption_key(now()).is_some(),
    })
}

/// A shared public key, checked and reduced to what we use.
pub fn inspect_public(armored: &str) -> Result<KeyInfo> {
    let cert = parse_public(armored)?;
    let view = usable_view(&cert)?;
    key_info(&cert, &view)
}

/// Two copies of the same key (same primary fingerprint) as one: every subkey, user ID and signature either has, so
/// a copy missing a part (the post-quantum subkey, a revocation, a newer binding) can't take it away. While the key is
/// usable the result is minimized like a shared key (live subkeys with their newest binding); once it is revoked or
/// expired the whole union is kept, so it stays unusable.
pub fn merge_public(stored: &str, incoming: &str) -> Result<String> {
    fn add_all(into: &mut Vec<Signature>, from: Vec<Signature>) {
        for sig in from {
            if !into.contains(&sig) {
                into.push(sig);
            }
        }
    }
    let mut merged = parse_public(stored)?;
    let other = parse_public(incoming)?;
    if merged.primary_key.fingerprint() != other.primary_key.fingerprint() {
        return Err(Failure::new(Code::BadRequest, "not the same key"));
    }
    add_all(&mut merged.details.revocation_signatures, other.details.revocation_signatures);
    add_all(&mut merged.details.direct_signatures, other.details.direct_signatures);
    for user in other.details.users {
        match merged.details.users.iter_mut().find(|u| u.id == user.id) {
            Some(existing) => add_all(&mut existing.signatures, user.signatures),
            None => merged.details.users.push(user),
        }
    }
    for subkey in other.public_subkeys {
        match merged.public_subkeys.iter_mut().find(|s| s.key.fingerprint() == subkey.key.fingerprint()) {
            Some(existing) => add_all(&mut existing.signatures, subkey.signatures),
            None => merged.public_subkeys.push(subkey),
        }
    }
    let result = match usable_view(&merged) {
        Ok(view) => cert::minimize(&merged, &view),
        Err(_) => merged,
    };
    let armored = result.to_armored_string(ArmorOptions::default()).map_err(Failure::internal)?;
    check_size(&armored, MAX_KEY)?;
    Ok(armored)
}

/// The notation a Lumigram vouch carries, valued with the new key's fingerprint: what makes a certification by the
/// earlier key a statement that it moved, not an ordinary signature on someone else's key (`gpg --sign-key`).
pub const ROTATION_NOTATION: &str = "rotation@lumigram.lumysia.net";

/// Which of `certifiers` (public keys) vouched for `armored` as their successor: an account's earlier key saying it
/// moved to this one (a certification carrying `ROTATION_NOTATION` with this key's fingerprint), so a chat partner who
/// trusted the earlier key takes the new one without a warning. Other certifications don't count.
pub fn certified_by(armored: &str, certifiers: &[String]) -> Result<Vec<String>> {
    let cert = parse_public(armored)?;
    let view = usable_view(&cert)?;
    let mut found = Vec::new();
    for certifier in certifiers.iter().filter_map(|c| parse_public(c).ok()) {
        let certifier_view = cert::evaluate(&certifier);
        if certifier_view.revoked || certifier_view.fingerprint == view.fingerprint {
            continue;
        }
        let successor = hex(&view.fingerprint);
        let vouches = cert.details.users.iter().any(|user| {
            view.user_ids.iter().any(|u| u.as_bytes() == user.id.id())
                && user.signatures.iter().any(|sig| {
                    let made = sig.created().map(Timestamp::as_secs).unwrap_or(0);
                    sig.typ() == Some(SignatureType::CertGeneric)
                        && sig.notations().iter().any(|n| {
                            n.name.as_ref() == ROTATION_NOTATION.as_bytes() && n.value.as_ref() == successor.as_bytes()
                        })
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
/// primary user ID with `ROTATION_NOTATION`: standard OpenPGP certifications, which GnuPG imports too.
pub fn share_key(secret: &str, certifiers: &[&str]) -> Result<String> {
    let key = parse_secret(secret)?;
    let cert = key.to_public_key();
    let view = usable_view(&cert)?;
    let mut shared = cert::minimize(&cert, &view);
    let mut rng = rng();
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
        let mut config = SignatureConfig::from_key(&mut rng, &old.primary_key, SignatureType::CertGeneric)
            .map_err(Failure::internal)?;
        let collect = |v: Vec<pgp::errors::Result<Subpacket>>| v.into_iter().collect::<pgp::errors::Result<Vec<_>>>();
        config.hashed_subpackets = collect(vec![
            Subpacket::regular(SubpacketData::SignatureCreationTime(Timestamp::now())),
            Subpacket::regular(SubpacketData::IssuerFingerprint(old.primary_key.fingerprint())),
            Subpacket::regular(SubpacketData::Notation(Notation {
                readable: true,
                name: ROTATION_NOTATION.as_bytes().to_vec().into(),
                value: hex(&view.fingerprint).into_bytes().into(),
            })),
        ])
        .map_err(Failure::internal)?;
        config.unhashed_subpackets =
            collect(vec![Subpacket::regular(SubpacketData::IssuerKeyId(old.primary_key.legacy_key_id()))])
                .map_err(Failure::internal)?;
        let signed = config
            .sign_certification_third_party(
                &old.primary_key,
                &Password::empty(),
                &shared.primary_key,
                Tag::UserId,
                &user.id,
            )
            .map_err(Failure::internal)?;
        user.signatures.push(signed);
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

/// `text` signed in the clear with `secret` (`-----BEGIN PGP SIGNED MESSAGE-----`): readable by anyone, and its
/// signature checks against our key. Used for short notices such as "I verified your key".
pub fn clearsign(text: &str, secret: &str) -> Result<String> {
    check_size(text, MAX_OUTPUT)?;
    let key = parse_secret(secret)?;
    let view = usable_view(&key.to_public_key())?;
    let signer = secret_signer(&key, &view).ok_or_else(|| Failure::new(Code::NoSigningKey, "no secret signing key"))?;
    let fingerprint = signer.fingerprint();
    let signed = if fingerprint == key.primary_key.fingerprint() {
        CleartextSignedMessage::sign(&mut rng(), text, &key.primary_key, &Password::empty())
    } else {
        let sub =
            key.secret_subkeys.iter().find(|s| s.key.fingerprint() == fingerprint).expect("the signer is a subkey");
        CleartextSignedMessage::sign(&mut rng(), text, &sub.key, &Password::empty())
    };
    signed.and_then(|m| m.to_armored_string(ArmorOptions::default())).map_err(Failure::internal)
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

/// A v4 Ed25519 key with a Curve25519 encryption subkey, which GnuPG 2.4 and every other OpenPGP app reads, and the
/// post-quantum subkey of [`with_pq_subkey`].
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
    let mut key = params.build().map_err(Failure::internal)?.generate(&mut rng()).map_err(Failure::internal)?;
    add_pq_subkey(&mut key)?;
    secret_info(&key)
}

/// Label for deriving the post-quantum subkey; a new derivation gets a new label.
const PQ_SUBKEY_INFO: &[u8] = b"Lumigram RFC9980 ML-KEM-768+X25519 subkey v1";

/// `armored` with an RFC 9980 ML-KEM-768+X25519 encryption subkey (algorithm 35, allowed on v4 keys), added if it has
/// none. The fingerprint stays, so contacts' trust and verification carry over; GnuPG 2.4 ignores the subkey and
/// keeps encrypting to the classic one. The subkey is derived from the primary secret key (HKDF-SHA256, salted with
/// the fingerprint) and dated at the key's creation, so every device holding the key derives the same one: two
/// devices upgrading the same synced key can't end up with different subkeys. Returns whether it changed.
pub fn with_pq_subkey(armored: &str) -> Result<(SecretInfo, bool)> {
    let mut key = parse_secret(armored)?;
    let added = add_pq_subkey(&mut key)?;
    Ok((secret_info(&key)?, added))
}

fn add_pq_subkey(key: &mut SignedSecretKey) -> Result<bool> {
    let view = cert::evaluate(&key.to_public_key());
    if key.primary_key.version() != KeyVersion::V4 || view.pq_encryption_key(now()).is_some() {
        return Ok(false);
    }
    let SecretParams::Plain(primary_secret) = key.primary_key.secret_params() else {
        return Ok(false);
    };
    let mut ikm = zeroize::Zeroizing::new(Vec::new());
    primary_secret.to_writer(&mut *ikm, KeyVersion::V4).map_err(Failure::internal)?;
    let fingerprint = key.primary_key.fingerprint();
    let mut okm = zeroize::Zeroizing::new([0u8; 96]);
    hkdf::Hkdf::<sha2::Sha256>::new(Some(fingerprint.as_bytes()), &ikm)
        .expand(PQ_SUBKEY_INFO, &mut *okm)
        .map_err(Failure::internal)?;
    let x25519: [u8; 32] = okm[..32].try_into().expect("fixed size");
    let ml_kem: [u8; 64] = okm[32..].try_into().expect("fixed size");
    let secret = ml_kem768_x25519::SecretKey::try_from_bytes(x25519, ml_kem).map_err(Failure::internal)?;
    let created = key.primary_key.created_at();
    let public = PublicSubkey::from_inner(
        PubKeyInner::new(
            KeyVersion::V4,
            PublicKeyAlgorithm::MlKem768X25519,
            created,
            None,
            PublicParams::MlKem768X25519((&secret).into()),
        )
        .map_err(Failure::internal)?,
    )
    .map_err(Failure::internal)?;
    let subkey = SecretSubkey::new(public.clone(), SecretParams::Plain(PlainSecretParams::MlKem768X25519(secret)))
        .map_err(Failure::internal)?;
    let mut flags = KeyFlags::default();
    flags.set_encrypt_comms(true);
    flags.set_encrypt_storage(true);
    let primary = &key.primary_key;
    let mut config =
        SignatureConfig::from_key(&mut rng(), primary, SignatureType::SubkeyBinding).map_err(Failure::internal)?;
    let collect = |v: Vec<pgp::errors::Result<Subpacket>>| v.into_iter().collect::<pgp::errors::Result<Vec<_>>>();
    config.hashed_subpackets = collect(vec![
        Subpacket::regular(SubpacketData::SignatureCreationTime(created)),
        Subpacket::regular(SubpacketData::KeyFlags(flags)),
        Subpacket::regular(SubpacketData::IssuerFingerprint(fingerprint)),
    ])
    .map_err(Failure::internal)?;
    config.unhashed_subpackets = collect(vec![Subpacket::regular(SubpacketData::IssuerKeyId(primary.legacy_key_id()))])
        .map_err(Failure::internal)?;
    let binding = config
        .sign_subkey_binding(primary, primary.public_key(), &Password::empty(), &public)
        .map_err(Failure::internal)?;
    key.secret_subkeys.push(pgp::composed::SignedSecretSubKey { key: subkey, signatures: vec![binding] });
    Ok(true)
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
    let mut rng = rng();
    match version {
        KeyVersion::V6 => S2kParams::new_default(&mut rng, version),
        _ => {
            let sym_alg = SymmetricKeyAlgorithm::AES256;
            let mut iv = vec![0u8; sym_alg.block_size()];
            rng.fill(&mut iv[..]);
            S2kParams::Cfb {
                sym_alg,
                s2k: StringToKey::new_iterated(&mut rng, HashAlgorithm::Sha256, 255),
                iv: iv.into(),
            }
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
    /// Every recipient gets the message through a post-quantum key.
    pub quantum_safe: bool,
}

impl EncryptionSetup {
    /// Recipients' certificates must be usable now; the sender is always a recipient too (their other devices).
    pub fn new(recipients: &[String], signer: &str) -> Result<EncryptionSetup> {
        if recipients.is_empty() || recipients.len() > MAX_SESSION_KEY_PACKETS - 1 {
            return Err(Failure::new(Code::BadRequest, format!("1-{} recipients", MAX_SESSION_KEY_PACKETS - 1)));
        }
        let key = parse_secret(signer)?;
        let own = key.to_public_key();
        let own_view = usable_view(&own)?;
        let certs = recipients.iter().map(|r| parse_public(r)).collect::<Result<Vec<_>>>()?;
        let views = certs.iter().map(usable_view).collect::<Result<Vec<_>>>()?;
        let t = now();
        let mut intended: Vec<Fingerprint> = Vec::new();
        let mut encryption_keys: Vec<(usize, KeyRef)> = Vec::new();
        // RFC 9980 3.1: one classic session key packet makes the whole message classic, so post-quantum keys are
        // used only when everyone has one, and then only they (never also the classic subkey beside them).
        let all = || views.iter().chain(std::iter::once(&own_view));
        let quantum_safe = all().all(|v| v.pq_encryption_key(t).is_some());
        for (index, view) in all().enumerate() {
            if !intended.contains(&view.fingerprint) {
                intended.push(view.fingerprint.clone());
            }
            let k = if quantum_safe { view.pq_encryption_key(t) } else { view.encryption_key(t) }
                .expect("usable_view checked it");
            if !encryption_keys.iter().any(|(_, e)| e.fingerprint == k.fingerprint) {
                encryption_keys.push((index, k.clone()));
            }
        }
        if secret_signer(&key, &own_view).is_none() {
            return Err(Failure::new(Code::NoSigningKey, "no secret signing key"));
        }
        Ok(EncryptionSetup { key, own, own_view, certs, encryption_keys, intended, quantum_safe })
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

pub struct Encrypted {
    pub message: String,
    pub quantum_safe: bool,
}

/// The notation naming the chat a message was written for (Lumigram's own id for it), in every signature Lumigram
/// makes there: a valid signature from one chat shown in another counts as re-sent, not as written there.
pub const CHAT_NOTATION: &str = "chat@lumigram.lumysia.net";

/// The chat notation subpacket for `chat`, if any.
pub fn chat_subpackets(chat: Option<&str>) -> Result<Vec<Subpacket>> {
    chat.map(|chat| {
        Subpacket::regular(SubpacketData::Notation(Notation {
            readable: true,
            name: CHAT_NOTATION.as_bytes().to_vec().into(),
            value: chat.as_bytes().to_vec().into(),
        }))
        .map_err(Failure::internal)
    })
    .into_iter()
    .collect()
}

/// The status once the chat is known: a signature naming another chat was written there and re-sent here.
/// Signatures without the notation (GnuPG, other apps) stay as they are.
pub fn bind_chat(status: SignatureStatus, sig: Option<&Signature>, chat: Option<&str>) -> SignatureStatus {
    let (Some(chat), Some(sig), SignatureStatus::Verified { fingerprint, .. }) = (chat, sig, &status) else {
        return status;
    };
    let named = sig.notations().into_iter().find(|n| n.name.as_ref() == CHAT_NOTATION.as_bytes());
    match named {
        Some(n) if n.value.as_ref() != chat.as_bytes() => SignatureStatus::Readdressed(fingerprint.clone()),
        _ => status,
    }
}

/// A name and value carried in a signature (an OpenPGP notation), inside the encryption.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NamedValue {
    pub name: String,
    pub value: String,
}

/// All notations of one signature together, names and values.
pub const MAX_NOTATIONS_BYTES: usize = 32 * 1024;

/// Hashed subpackets for `notations`, each named `name@domain` (RFC 9580 5.2.3.24).
pub fn notation_subpackets(notations: &[NamedValue]) -> Result<Vec<Subpacket>> {
    let total: usize = notations.iter().map(|n| n.name.len() + n.value.len()).sum();
    if total > MAX_NOTATIONS_BYTES {
        return Err(Failure::new(Code::TooLarge, "notations too large"));
    }
    notations
        .iter()
        .map(|n| {
            let valid = n.name.len() <= 255
                && n.name.split_once('@').is_some_and(|(local, domain)| !local.is_empty() && !domain.is_empty());
            if !valid {
                return Err(Failure::new(Code::BadRequest, "notation name must be name@domain"));
            }
            Subpacket::regular(SubpacketData::Notation(Notation {
                readable: true,
                name: n.name.clone().into_bytes().into(),
                value: n.value.clone().into_bytes().into(),
            }))
            .map_err(Failure::internal)
        })
        .collect()
}

/// The readable notations of the signature that verified, or else of the first one (shown with a warning mark
/// then), at most [`MAX_NOTATIONS_BYTES`] of them.
pub fn signature_notations(message: &Message<'_>, verified: Option<usize>) -> Vec<NamedValue> {
    let sigs = signatures(message);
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

/// Encrypts `text` to every recipient and to the sender (so their other devices can read it too), signed by the
/// sender, as one armored message. `TooLarge` if it doesn't fit one Telegram message: the app sends it as a file.
/// `notations` ride in the signature, so they are encrypted and signed with the text, and other apps ignore them.
pub fn encrypt(
    text: &str,
    recipients: &[String],
    signer: &str,
    chat: Option<&str>,
    notations: &[NamedValue],
) -> Result<Encrypted> {
    check_size(text, MAX_PLAINTEXT)?;
    if text.is_empty() {
        return Err(Failure::new(Code::BadRequest, "empty text"));
    }
    let setup = EncryptionSetup::new(recipients, signer)?;
    let mut extra = chat_subpackets(chat)?;
    extra.extend(notation_subpackets(notations)?);
    let message = encrypt_one(text, &setup.targets(), &setup.intended, setup.signing(), extra)?;
    if message.len() > MAX_MESSAGE_CHARS {
        return Err(Failure::new(Code::TooLarge, "doesn't fit one message"));
    }
    Ok(Encrypted { message, quantum_safe: setup.quantum_safe })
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
    extra: Vec<Subpacket>,
) -> Result<String> {
    let mut rng = rng();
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
        signature_subpackets(signing, intended, extra)?,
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
    pub quantum_safe: bool,
    /// The recipients the signature names (fingerprints), when it verified: who the sender encrypted it to.
    pub recipients: Vec<String>,
    pub notations: Vec<NamedValue>,
}

/// The Intended Recipient Fingerprints of the signature that verified.
pub fn signed_recipients(message: &Message<'_>, verified: Option<usize>) -> Vec<String> {
    verified
        .and_then(|i| signatures(message).get(i).copied())
        .map(|sig| intended_recipients(sig).into_iter().map(hex).collect())
        .unwrap_or_default()
}

/// Whether every public-key session key packet uses a post-quantum algorithm (and there is at least one).
pub fn quantum_safe(esk: &[pgp::composed::Esk]) -> bool {
    !esk.is_empty()
        && esk.iter().all(|e| match e {
            pgp::composed::Esk::PublicKeyEncryptedSessionKey(p) => p.algorithm().is_ok_and(cert::is_pq),
            pgp::composed::Esk::SymKeyEncryptedSessionKey(_) => false,
        })
}

/// Decrypts one armored message with `secret`, and checks its signature against `senders`.
/// Nothing is returned unless the whole message decrypted and its integrity protection verified.
pub fn decrypt(armored: &str, secret: &str, senders: &[String], chat: Option<&str>) -> Result<Decrypted> {
    check_size(armored, MAX_ARMORED_MESSAGE)?;
    let key = parse_secret(secret)?;
    let sender_certs = senders.iter().filter_map(|s| parse_public(s).ok()).collect::<Vec<_>>();

    let (message, _) = Message::from_string(armored).map_err(Failure::malformed)?;
    let pq = match &message {
        Message::Encrypted { esk, .. } if esk.len() > MAX_SESSION_KEY_PACKETS => {
            return Err(Failure::new(Code::TooLarge, "too many session key packets"));
        }
        Message::Encrypted { esk, .. } => quantum_safe(esk),
        _ => return Err(Failure::new(Code::NotEncrypted, "not an encrypted message")),
    };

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
    let (signature, verified) = check_signatures_at(&message, &sender_certs, &[key.primary_key.fingerprint()]);
    let signature = bind_chat(signature, verified.and_then(|i| signatures(&message).get(i).copied()), chat);
    let recipients = signed_recipients(&message, verified);
    let notations = signature_notations(&message, verified);
    let text = String::from_utf8(data).map_err(|_| Failure::new(Code::NotText, "not UTF-8 text"))?;
    Ok(Decrypted { text, signature, quantum_safe: pq, recipients, notations })
}

pub fn signatures<'m>(message: &'m Message<'_>) -> Vec<&'m Signature> {
    match message {
        Message::Signed { reader, .. } => {
            (0..reader.num_signatures().unwrap_or(0)).filter_map(|i| reader.signature(i).ok().flatten()).collect()
        }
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

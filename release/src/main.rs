//! Host development publisher. Signing keys are generated locally and never embedded in guest binaries.
use ed25519_dalek::{Signer, SigningKey};
use std::{
    env,
    error::Error,
    fs::{self, File, OpenOptions},
    io::{Read, Seek, SeekFrom, Write},
    os::unix::fs::OpenOptionsExt,
    path::Path,
};
use stone_component::{decode, encode, DISK_MAGIC, SIGNED_END};

type Result<T> = std::result::Result<T, Box<dyn Error>>;
fn new_file(path: &Path, private: bool, bytes: &[u8]) -> Result<()> {
    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(if private { 0o600 } else { 0o644 })
        .open(path)?;
    f.write_all(bytes)?;
    f.sync_all()?;
    Ok(())
}
fn run() -> Result<()> {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.as_slice() {
        [cmd, dir] if cmd == "keygen" => {
            let dir = Path::new(dir);
            fs::create_dir_all(dir)?;
            let mut seed = [0u8;32];
            File::open("/dev/urandom")?.read_exact(&mut seed)?;
            let signing = SigningKey::from_bytes(&seed);
            new_file(&dir.join("dev.secret"), true, &seed)?;
            new_file(&dir.join("dev.pub"), false, signing.verifying_key().as_bytes())?;
        }
        [cmd, file] if cmd == "disk" => {
            let mut disk = [0;4096];
            disk[..16].copy_from_slice(DISK_MAGIC);
            new_file(Path::new(file), false, &disk)?;
        }
        [cmd, key, version, text, out] if cmd == "pack" => {
            let bytes: [u8;32] = fs::read(key)?.try_into().map_err(|_| "invalid signing key length")?;
            let signing = SigningKey::from_bytes(&bytes);
            let version = version.parse()?;
            let mut record = encode(version, text.as_bytes()).ok_or("component format or content rejected")?;
            let sig = signing.sign(&record[..SIGNED_END]);
            record[SIGNED_END..].copy_from_slice(&sig.to_bytes());
            if decode(&record, &signing.verifying_key()) != Some((version, text.as_str())) {
                return Err("signed component failed round-trip verification".into());
            }
            new_file(Path::new(out), false, &record)?;
        }
        [cmd, package, disk] if cmd == "stage" => {
            let record = fs::read(package)?;
            if record.len() != 512 { return Err("expected one component record".into()); }
            let mut f = OpenOptions::new().read(true).write(true).open(disk)?;
            let info = f.metadata()?;
            let mut magic = [0;16];
            f.read_exact(&mut magic)?;
            if !info.is_file() || info.len() != 4096 || &magic != DISK_MAGIC {
                return Err("expected a Stone OS QEMU component disk file".into());
            }
            f.seek(SeekFrom::Start(512))?;
            f.write_all(&record)?;
            f.sync_all()?;
        }
        _ => return Err("usage: stone-release keygen DIR | disk FILE | pack KEY GENERATION MESSAGE OUT | stage PACKAGE DISK".into()),
    }
    Ok(())
}
fn main() {
    if let Err(e) = run() {
        eprintln!("{e}");
        std::process::exit(1);
    }
}

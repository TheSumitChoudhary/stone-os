//! Host development publisher. Signing keys are generated locally and never embedded in guest binaries.
use ed25519_dalek::{Signer, SigningKey, VerifyingKey};
use std::{
    env,
    error::Error,
    fs::{self, File, OpenOptions},
    io::{self, ErrorKind, Read, Seek, SeekFrom, Write},
    os::unix::fs::OpenOptionsExt,
    path::Path,
};
use stone_component::feed;
use stone_component::{decode, encode, DISK_MAGIC, SIGNED_END};

type Result<T> = std::result::Result<T, Box<dyn Error>>;
fn read_record<const N: usize>(path: &Path) -> io::Result<[u8; N]> {
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)?;
    let info = file.metadata()?;
    if !info.is_file() || info.len() != N as u64 {
        return Err(io::Error::new(
            ErrorKind::InvalidData,
            format!("expected a regular {N}-byte file"),
        ));
    }
    let mut bytes = [0; N];
    file.read_exact(&mut bytes)?;
    Ok(bytes)
}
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
fn keygen(dir: &Path) -> Result<()> {
    fs::create_dir_all(dir)?;
    let directory = File::open(dir)?;
    directory.lock()?;
    let public = dir.join("dev.pub");
    match public.symlink_metadata() {
        Ok(_) => return Err("development public key already exists".into()),
        Err(e) if e.kind() == ErrorKind::NotFound => {}
        Err(e) => return Err(e.into()),
    }
    let secret = dir.join("dev.secret");
    // If key generation stopped after saving the seed, restore the matching public key.
    let seed: [u8; 32] = match read_record(&secret) {
        Ok(bytes) => bytes,
        Err(e) if e.kind() == ErrorKind::NotFound => {
            let mut seed = [0; 32];
            File::open("/dev/urandom")?.read_exact(&mut seed)?;
            new_file(&secret, true, &seed)?;
            seed
        }
        Err(e) => return Err(e.into()),
    };
    new_file(
        &public,
        false,
        SigningKey::from_bytes(&seed).verifying_key().as_bytes(),
    )?;
    directory.sync_all()?;
    Ok(())
}
fn run() -> Result<()> {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.as_slice() {
        [cmd, dir] if cmd == "keygen" => keygen(Path::new(dir))?,
        [cmd, file] if cmd == "disk" => {
            let mut disk = [0;4096];
            disk[..16].copy_from_slice(DISK_MAGIC);
            new_file(Path::new(file), false, &disk)?;
        }
        [cmd, key, version, text, out] if cmd == "pack" => {
            let bytes = read_record(Path::new(key))?;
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
        [cmd, key, package, out] if cmd == "release-note" => {
            let signer = SigningKey::from_bytes(&read_record(Path::new(key))?);
            let raw = read_record(Path::new(package))?;
            let desc = feed::describe(&raw,&signer.verifying_key()).ok_or("invalid release package")?;
            let mut note = [0;feed::RELEASE_NOTE];
            note[..feed::DESCRIPTION].copy_from_slice(&desc);
            note[feed::DESCRIPTION..].copy_from_slice(&signer.sign(&desc).to_bytes());
            new_file(Path::new(out),false,&note)?;
        }
        [cmd, key, pubkey, package, note, out] if cmd == "sign-qualification" => {
            let qa = SigningKey::from_bytes(&read_record(Path::new(key))?);
            let release = VerifyingKey::from_bytes(&read_record(Path::new(pubkey))?).map_err(|_|"invalid release public key")?;
            let raw = read_record(Path::new(package))?;
            let note = read_record::<{feed::RELEASE_NOTE}>(Path::new(note))?;
            let mut manifest = [0;feed::MANIFEST];
            manifest[..feed::RELEASE_NOTE].copy_from_slice(&note);
            manifest[feed::RELEASE_NOTE..].copy_from_slice(&qa.sign(&note).to_bytes());
            let sector = feed::join(&raw,&manifest,&release,&qa.verifying_key()).ok_or("invalid qualification inputs")?;
            new_file(Path::new(out),false,&sector)?;
        }
        [cmd, package, disk] if cmd == "stage" => {
            let record = read_record::<512>(Path::new(package))?;
            let mut f = OpenOptions::new().read(true).write(true).open(disk)?;
            let info = f.metadata()?;
            if !info.is_file() || info.len() != 4096 {
                return Err("expected a Stone OS QEMU component disk file".into());
            }
            let mut magic = [0;16];
            f.read_exact(&mut magic)?;
            if &magic != DISK_MAGIC {
                return Err("expected a Stone OS QEMU component disk file".into());
            }
            f.seek(SeekFrom::Start(512))?;
            f.write_all(&record)?;
            f.sync_all()?;
        }
        _ => return Err("usage: stone-release keygen DIR | disk FILE | pack KEY GENERATION MESSAGE OUT | release-note KEY RAW OUT | sign-qualification TEST_KEY RELEASE_PUB RAW NOTE OUT | stage PACKAGE DISK".into()),
    }
    Ok(())
}
fn main() {
    if let Err(e) = run() {
        eprintln!("{e}");
        std::process::exit(1);
    }
}

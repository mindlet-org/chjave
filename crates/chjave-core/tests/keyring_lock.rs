//! What Chjave does of a lock GnuPG left behind, with the real `gpg`. Left
//! to itself, GnuPG waits for ever before an import, and says that the key
//! is missing before a decryption.
//!
//! There is one test on purpose: it sets environment variables, which are
//! shared by the whole process, so nothing else may run beside it.

mod common;

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant, SystemTime};

use chjave_core::Error;
use chjave_core::gpg::Gpg;
use chjave_core::{health, keyring_lock};
use common::GpgHome;

/// Leaves the lock of a process that is gone, under another machine name.
fn leave_lock(file: &Path) {
    fs::write(file, "     99999\nold-name.home\n").unwrap();
    let taken = SystemTime::now() - Duration::from_secs(3600);
    let file = fs::File::options().write(true).open(file).unwrap();
    file.set_modified(taken).unwrap();
}

/// A home with one key, and its backup.
fn home_with_key(folder: PathBuf, settings: &str) -> (GpgHome, PathBuf) {
    let backup = folder.with_extension("asc");
    let home = GpgHome::new(folder);
    fs::write(home.0.join("common.conf"), settings).unwrap();
    home.enter();
    let fingerprint = home.make_key("Ada Example <ada@example.com>", "");
    let export = home.gpg(&["--armor", "--export-secret-keys", &fingerprint]);
    fs::write(&backup, export).unwrap();
    (home, backup)
}

/// What `answer` gives, which must not wait for the lock: GnuPG alone needs
/// ten seconds to give up reading, and never gives up writing.
fn at_once<T>(answer: impl FnOnce() -> T) -> T {
    let started = Instant::now();
    let given = answer();
    assert!(started.elapsed() < Duration::from_secs(5));
    given
}

#[test]
fn a_lock_left_behind_is_said_then_removed() {
    if !common::is_possible() {
        return;
    }
    let sandbox = tempfile::tempdir().unwrap();
    let here = sandbox.path();
    common::live_in(here, "Ada");
    let gpg = Gpg::find().unwrap();

    // --- a keyring made of files: reading works, writing would never end
    let (home, backup) = home_with_key(here.join("files"), "");
    let lock = home.0.join("pubring.kbx.lock");
    leave_lock(&lock);
    assert_eq!(gpg.secret_keys().unwrap().len(), 1);
    assert!(matches!(
        at_once(|| gpg.import_keys(&backup)),
        Err(Error::KeyringBlocked { lock }) if lock.machine == "old-name.home"
    ));
    keyring_lock::remove_left_behind().unwrap();
    assert!(!lock.exists());
    assert_eq!(gpg.import_keys(&backup).unwrap().len(), 1);

    // --- a home that is not there: an error, not an empty keyring
    // SAFETY: this process runs one test, on one thread.
    unsafe { std::env::set_var("GNUPGHOME", here.join("missing")) };
    assert!(matches!(gpg.secret_keys(), Err(Error::Gpg { .. })));

    // --- keyboxd, since GnuPG 2.4: nothing works, not even reading
    let (home, backup) = home_with_key(here.join("keyboxd"), "use-keyboxd\n");
    if home.0.join("public-keys.d/pubring.db").exists() {
        let stop = ["--kill", "keyboxd"];
        common::run(Command::new("gpgconf").args(stop));
        let lock = home.0.join("public-keys.d/pubring.db.lock");
        leave_lock(&lock);
        let report = at_once(|| health::inspect(&here.join("store")));
        assert!(report.secret_keys.is_empty());
        assert!(matches!(
            report.keys_error,
            Some(Error::KeyringBlocked { .. })
        ));
        assert!(matches!(
            at_once(|| gpg.import_keys(&backup)),
            Err(Error::KeyringBlocked { .. })
        ));

        keyring_lock::remove_left_behind().unwrap();
        let report = health::inspect(&here.join("store"));
        assert_eq!(report.secret_keys.len(), 1);
        assert!(report.keys_error.is_none());
        // The lock keyboxd took again is its own: it stays.
        keyring_lock::remove_left_behind().unwrap();
        assert!(lock.exists());
    }
}

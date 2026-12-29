//! The locks GnuPG leaves behind.
//!
//! GnuPG keeps a `.lock` file beside its keyring while it writes there, and
//! `keyboxd` keeps one for as long as it runs. The file names the process
//! that holds it, and the machine. After a crash or a power cut it stays.
//!
//! GnuPG then removes it by itself, except when it names another machine:
//! that process cannot be looked for from here. A Mac changes its name with
//! the network it is on, so its own lock may look like someone else's.
//! GnuPG waits for it: ten seconds before it says that a key is missing,
//! for ever before an import.
//!
//! So Chjave looks before it starts GnuPG, and says what is in the way.

use std::env;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use crate::error::Result;

/// Younger than this, a lock may belong to a program at work where this
/// machine cannot see it, in a container for example: GnuPG waits a little.
const SETTLED: Duration = Duration::from_secs(10);

/// A lock whose program is gone, and that GnuPG will not remove.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KeyringLock {
    pub file: PathBuf,
    /// The machine that took it, as it was called then.
    pub machine: String,
    pub process: u32,
    /// Unix time.
    pub since: u64,
}

/// What GnuPG is about to do with its keyring.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Access {
    Read,
    Write,
}

/// The first lock left behind that would stop GnuPG.
pub(crate) fn in_the_way(access: Access) -> Option<KeyringLock> {
    left_behind(&gnupg_home(), access).into_iter().next()
}

/// Removes every lock left behind. They are looked for again first: one
/// that GnuPG holds by now is never removed.
pub fn remove_left_behind() -> Result<()> {
    for lock in left_behind(&gnupg_home(), Access::Write) {
        fs::remove_file(&lock.file)?;
    }
    Ok(())
}

/// Where `gpg` keeps its files: `$GNUPGHOME`, else `~/.gnupg`.
pub(crate) fn gnupg_home() -> PathBuf {
    match env::var_os("GNUPGHOME").filter(|home| !home.is_empty()) {
        Some(home) => home.into(),
        None => PathBuf::from(env::var_os("HOME").unwrap_or_default()).join(".gnupg"),
    }
}

fn left_behind(home: &Path, access: Access) -> Vec<KeyringLock> {
    lock_files(home, access)
        .iter()
        .filter_map(|file| read(file))
        .filter(is_left_behind)
        .collect()
}

/// The locks GnuPG takes for `access`. A lock it does not look at stops
/// nothing, however old.
fn lock_files(home: &Path, access: Access) -> Vec<PathBuf> {
    let mut names = Vec::new();
    if uses_keyboxd(home) {
        // Everything goes through keyboxd, which keeps this one to itself.
        names.push("public-keys.d/pubring.db.lock");
    } else if access == Access::Write {
        let is_recent = home.join("pubring.kbx").exists();
        names.push(if is_recent {
            "pubring.kbx.lock"
        } else {
            "pubring.gpg.lock"
        });
    }
    if access == Access::Write {
        names.push("trustdb.gpg.lock");
    }
    names.into_iter().map(|name| home.join(name)).collect()
}

/// GnuPG 2.4 and later write this setting in a new home.
fn uses_keyboxd(home: &Path) -> bool {
    fs::read_to_string(home.join("common.conf"))
        .is_ok_and(|settings| settings.lines().any(|line| line.trim() == "use-keyboxd"))
}

/// A lock file: the process on the first line, the machine on the second.
fn read(file: &Path) -> Option<KeyringLock> {
    let modified = fs::metadata(file).ok()?.modified().ok()?;
    let text = fs::read_to_string(file).ok()?;
    let mut lines = text.lines().map(str::trim);
    Some(KeyringLock {
        file: file.to_path_buf(),
        process: lines.next()?.parse().ok()?,
        machine: lines.next()?.to_string(),
        since: modified.duration_since(UNIX_EPOCH).ok()?.as_secs(),
    })
}

/// In doubt, no: GnuPG is then left to decide.
fn is_left_behind(lock: &KeyringLock) -> bool {
    let taken = UNIX_EPOCH + Duration::from_secs(lock.since);
    let is_settled = SystemTime::now()
        .duration_since(taken)
        .is_ok_and(|age| age > SETTLED);
    if !is_settled {
        return false;
    }
    match program(lock.process) {
        Ok(Some(program)) => !is_gnupg(&program),
        // GnuPG removes by itself a lock that names this machine.
        Ok(None) => machine_name().is_ok_and(|name| name != lock.machine),
        Err(_) => false,
    }
}

fn is_gnupg(program: &str) -> bool {
    let name = program.rsplit('/').next().unwrap_or(program);
    name.starts_with("gpg") || name == "keyboxd"
}

/// The program that `process` runs now. None when there is no such process.
fn program(process: u32) -> io::Result<Option<String>> {
    let output = Command::new("ps")
        .args(["-ww", "-o", "comm=", "-p", &process.to_string()])
        .stdin(Stdio::null())
        .output()?;
    // Not every `ps` knows these options: a complaint is not an answer.
    if !output.stderr.is_empty() {
        return Err(io::Error::other("ps did not answer"));
    }
    let name = String::from_utf8_lossy(&output.stdout).trim().to_string();
    Ok((!name.is_empty()).then_some(name))
}

/// The name GnuPG writes in its locks.
fn machine_name() -> io::Result<String> {
    let output = Command::new("uname")
        .arg("-n")
        .stdin(Stdio::null())
        .output()?;
    let name = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if name.is_empty() {
        return Err(io::Error::other("this machine has no name"));
    }
    Ok(name)
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    /// One more than the highest number macOS gives to a process.
    const NOBODY: u32 = 99_999;
    const DB: &str = "public-keys.d/pubring.db.lock";

    fn home(uses_keyboxd: bool) -> tempfile::TempDir {
        let home = tempfile::tempdir().unwrap();
        fs::create_dir(home.path().join("public-keys.d")).unwrap();
        fs::write(home.path().join("pubring.kbx"), "").unwrap();
        if uses_keyboxd {
            fs::write(home.path().join("common.conf"), "# made\nuse-keyboxd\n").unwrap();
        }
        home
    }

    fn lock(home: &Path, name: &str, process: u32, machine: &str, age: Duration) {
        let file = home.join(name);
        fs::write(&file, format!("{process:>10}\n{machine}\n")).unwrap();
        let taken = SystemTime::now() - age;
        let file = fs::File::options().write(true).open(file).unwrap();
        file.set_modified(taken).unwrap();
    }

    fn found(home: &Path, access: Access) -> Vec<String> {
        left_behind(home, access)
            .into_iter()
            .map(|lock| {
                let name = lock.file.strip_prefix(home).unwrap();
                name.display().to_string()
            })
            .collect()
    }

    const AN_HOUR: Duration = Duration::from_secs(3600);

    #[test]
    fn a_lock_under_another_name_is_found() {
        let home = home(true);
        lock(home.path(), DB, NOBODY, "old-name.home", AN_HOUR);
        let locks = left_behind(home.path(), Access::Read);
        assert_eq!(locks.len(), 1);
        assert_eq!(locks[0].machine, "old-name.home");
        assert_eq!(locks[0].process, NOBODY);
    }

    #[test]
    fn gnupg_settles_a_lock_under_our_name() {
        let home = home(true);
        let here = machine_name().unwrap();
        lock(home.path(), DB, NOBODY, &here, AN_HOUR);
        assert!(found(home.path(), Access::Write).is_empty());
    }

    #[test]
    fn the_number_of_a_process_may_serve_again() {
        // This test took the number: GnuPG would think the lock is held.
        let home = home(true);
        let here = machine_name().unwrap();
        lock(home.path(), DB, std::process::id(), &here, AN_HOUR);
        assert_eq!(found(home.path(), Access::Read), [DB]);
    }

    #[test]
    fn a_recent_lock_is_given_time() {
        let home = home(true);
        lock(home.path(), DB, NOBODY, "container", Duration::ZERO);
        assert!(found(home.path(), Access::Read).is_empty());
    }

    #[test]
    fn only_the_locks_gnupg_would_wait_for_count() {
        let keyboxd = home(true);
        let files = home(false);
        for home in [keyboxd.path(), files.path()] {
            for name in [DB, "pubring.kbx.lock", "trustdb.gpg.lock"] {
                lock(home, name, NOBODY, "old-name.home", AN_HOUR);
            }
        }
        assert_eq!(found(keyboxd.path(), Access::Read), [DB]);
        assert_eq!(
            found(keyboxd.path(), Access::Write),
            [DB, "trustdb.gpg.lock"]
        );
        // Without keyboxd, reading takes no lock.
        assert!(found(files.path(), Access::Read).is_empty());
        assert_eq!(
            found(files.path(), Access::Write),
            ["pubring.kbx.lock", "trustdb.gpg.lock"]
        );
    }

    #[test]
    fn the_programs_of_gnupg_are_known_by_name() {
        for name in ["gpg", "gpg2", "/opt/homebrew/bin/gpg", "keyboxd"] {
            assert!(is_gnupg(name), "{name}");
        }
        for name in ["/usr/libexec/mds", "zsh", "/opt/gpg/other"] {
            assert!(!is_gnupg(name), "{name}");
        }
    }

    #[test]
    fn anything_else_is_not_a_lock() {
        let home = home(true);
        for text in ["", "abc\nname\n", "12"] {
            fs::write(home.path().join(DB), text).unwrap();
            assert_eq!(read(&home.path().join(DB)), None, "{text:?}");
        }
    }
}

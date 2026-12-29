//! Someone who never used `pass`, GnuPG nor Git: a home folder with nothing
//! in it, and only the setup of Chjave to fill it.
//!
//! There is one test on purpose: it sets environment variables, which are
//! shared by the whole process, so nothing else may run beside it.
#![cfg(unix)]

mod common;

use std::env;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::process::Command;
use std::thread;

use chjave_core::github::GitHub;
use chjave_core::gpg::{Gpg, Protection};
use chjave_core::pinentry;
use chjave_core::secret::Secret;
use chjave_core::store::Store;
use common::git;

/// A window where someone types "correct horse" each time.
const PINENTRY: &str = r#"#!/bin/sh
echo "OK Pleased to meet you"
while read -r request rest; do
    case "$request" in
        GETPIN) echo "D correct horse" ;;
        BYE) echo OK; exit 0 ;;
    esac
    echo OK
done
"#;

/// Says what `gh` says, then waits for the browser: the file `done`.
const GH: &str = r#"#!/bin/sh
[ "$1 $2" = "auth login" ] || exit 1
echo "! One-time code (0A1B-2C3D) copied to clipboard" >&2
echo "Open this URL to continue in your web browser: https://github.com/login/device" >&2
while [ ! -f "$HOME/done" ]; do sleep 0.05; done
echo "Logged in as ada" >&2
"#;

fn program(file: &Path, script: &str) {
    fs::write(file, script).unwrap();
    fs::set_permissions(file, fs::Permissions::from_mode(0o755)).unwrap();
}

#[test]
fn everything_from_nothing() {
    if !common::is_possible() {
        return;
    }
    let sandbox = tempfile::tempdir().unwrap();
    let home = sandbox.path().join("home");
    // A folder with a space, as "Application Support" has.
    let programs = sandbox.path().join("my programs");
    for folder in [&home, &programs] {
        fs::create_dir(folder).unwrap();
    }
    program(&programs.join("pinentry-mac"), PINENTRY);
    program(&programs.join("gh"), GH);
    let mut path = vec![programs.clone()];
    path.extend(env::split_paths(&env::var_os("PATH").unwrap()));
    // SAFETY: this process runs one test, on one thread.
    unsafe {
        env::set_var("HOME", &home);
        env::set_var("PATH", env::join_paths(path).unwrap());
        env::set_var("GIT_CONFIG_NOSYSTEM", "1");
        for name in ["GNUPGHOME", "PASSWORD_STORE_DIR", "XDG_CONFIG_HOME"] {
            env::remove_var(name);
        }
    }
    let mut gnupg = home.join(".gnupg");
    if !cfg!(target_os = "macos") {
        // On Linux, the usual folder shares the agent of the session, which
        // may run already with the settings of another home.
        gnupg = home.join("gnupg");
        fs::create_dir(&gnupg).unwrap();
        fs::set_permissions(&gnupg, fs::Permissions::from_mode(0o700)).unwrap();
        // SAFETY: as above.
        unsafe { env::set_var("GNUPGHOME", &gnupg) };
    }

    // --- the key, whose passphrase is typed in a window
    let gpg = Gpg::find().unwrap();
    let data = home.join("Library/Application Support/Chjave");
    pinentry::prepare(&gpg, &data).unwrap();
    let settings = gnupg.join("gpg-agent.conf");
    let written = fs::read_to_string(&settings).unwrap();
    assert!(written.contains(programs.to_str().unwrap()), "{written}");
    let key = gpg
        .generate_key("Ada Example", "ada@example.com", Protection::Passphrase)
        .unwrap();

    // Nothing to do the second time, nor when the person chose their own.
    fs::write(&settings, "pinentry-program /bin/sh\n").unwrap();
    pinentry::prepare(&gpg, &data).unwrap();
    assert_eq!(
        fs::read_to_string(&settings).unwrap(),
        "pinentry-program /bin/sh\n"
    );
    fs::write(&settings, written).unwrap();

    // --- the store, signed by the owner of the key
    let root = home.join(".password-store");
    let store = Store::create(&root, std::slice::from_ref(&key.fingerprint), true).unwrap();
    let secret = Secret::parse("battery staple\n");
    store.add("team/bank", &secret).unwrap();
    assert_eq!(store.read("team/bank").unwrap(), secret);
    store.create_space("team", &[]).unwrap();
    for folder in [root.clone(), root.join("team")] {
        let author = git(&folder, &["log", "-1", "--format=%an <%ae> %cn <%ce>"]);
        assert_eq!(
            author.trim(),
            "Ada Example <ada@example.com> Ada Example <ada@example.com>"
        );
    }

    // --- GitHub, whose page is opened in the browser
    let github = GitHub::find().unwrap();
    let sign_in = github.sign_in().unwrap();
    assert_eq!(sign_in.code, "0A1B-2C3D");
    assert_eq!(sign_in.address, "https://github.com/login/device");
    thread::scope(|scope| {
        let waiting = scope.spawn(|| sign_in.wait().unwrap());
        fs::write(home.join("done"), "").unwrap();
        assert!(waiting.join().unwrap());
    });
    fs::remove_file(home.join("done")).unwrap();
    let sign_in = github.sign_in().unwrap();
    thread::scope(|scope| {
        let waiting = scope.spawn(|| sign_in.wait().unwrap());
        sign_in.cancel();
        assert!(!waiting.join().unwrap());
    });

    let _ = Command::new("gpgconf").args(["--kill", "all"]).output();
}

//! What a store writes when something is in the way: a file nobody can put
//! in Git, another capital, a name that is an option, a remote that moved on
//! in the meantime. With the real `gpg` and `git`, in a temporary folder.
//!
//! One test on purpose: it sets environment variables, shared by the whole
//! process.

mod common;

use std::fs;
use std::path::Path;
use std::process::Command;

use chjave_core::attachment::NewFile;
use chjave_core::audit::audit;
use chjave_core::dev::Day;
use chjave_core::gpg::{Gpg, Protection};
use chjave_core::secret::Secret;
use chjave_core::store::Store;
use chjave_core::{Error, share};
use common::{Someone, git, is_clean, last_message, make_remote, run, sync};

fn secret(text: &str) -> Secret {
    Secret::parse(text)
}

fn names(store: &Store) -> Vec<String> {
    let entries = store.entries().unwrap().into_iter();
    entries.map(|entry| entry.path).collect()
}

fn files(folder: &Path) -> Vec<String> {
    git(folder, &["ls-files"])
        .lines()
        .map(String::from)
        .collect()
}

#[test]
fn what_a_store_writes_when_something_is_in_the_way() {
    if !common::is_possible() {
        return;
    }
    let temporary = tempfile::tempdir().unwrap();
    let here = temporary.path();
    common::live_in(here, "Test");
    let ada = Someone::new(here, "Ada");
    let store = ada.acts();

    nothing_is_left_of_what_failed(store);
    git_does_not_know_every_file(store);
    another_capital_is_another_name(store);
    bytes_that_are_not_text_stay(store, &ada.fingerprint);
    an_option_is_not_a_key(store);
    a_settled_conflict_meets_a_remote_that_moved_on(here, store);
    an_entry_that_moved_did_not_change_its_password(store);
    a_recovery_code_is_used_once(store);
}

fn nothing_is_left_of_what_failed(store: &Store) {
    store.add("site", &secret("one")).unwrap();
    let lock = store.root().join(".git/index.lock");
    fs::write(&lock, "").unwrap();
    assert!(store.add("deep/new", &secret("two")).is_err());
    assert!(store.update("site", &secret("two"), &["password"]).is_err());
    let both = [
        ("a/first".to_string(), secret("1")),
        ("b/second".to_string(), secret("2")),
    ];
    assert!(store.import(&both).is_err());
    fs::remove_file(&lock).unwrap();
    assert_eq!(names(store), ["site"]);
    assert_eq!(store.read("site").unwrap().password, "one");
    assert!(!store.root().join("deep").exists());
    assert!(is_clean(store.root()));

    // Two names that are one file on most disks.
    let twice = [
        ("Amazon".to_string(), secret("1")),
        ("amazon".to_string(), secret("2")),
    ];
    assert!(matches!(
        store.import(&twice),
        Err(Error::EntryExists { .. })
    ));
    assert_eq!(names(store), ["site"]);
}

fn git_does_not_know_every_file(store: &Store) {
    // Written by hand, and never committed.
    let root = store.root();
    for name in ["loose", "gone"] {
        fs::copy(root.join("site.gpg"), root.join(format!("{name}.gpg"))).unwrap();
    }
    store.rename("loose", "kept/loose").unwrap();
    store.remove("gone").unwrap();
    assert_eq!(names(store), ["kept/loose", "site"]);
    assert!(is_clean(root));

    // What the Finder leaves is nobody's change.
    fs::write(root.join(".DS_Store"), "x").unwrap();
    let uncommitted = || store.repository().unwrap().status().unwrap().uncommitted;
    assert_eq!(uncommitted(), 0);
    fs::write(root.join("note.txt"), "x").unwrap();
    assert_eq!(uncommitted(), 1);
    fs::remove_file(root.join("note.txt")).unwrap();
    fs::remove_file(root.join(".DS_Store")).unwrap();

    // `pass git init` makes Git decrypt what it compares: with the key
    // locked, or for nothing, it must not.
    git(root, &["config", "diff.gpg.textconv", "false"]);
    fs::write(root.join(".gitattributes"), "*.gpg diff=gpg\n").unwrap();
    store
        .update("site", &secret("three"), &["password"])
        .unwrap();
    assert_eq!(last_message(root), "Edit site: password");
    git(root, &["config", "--unset", "diff.gpg.textconv"]);
    fs::remove_file(root.join(".gitattributes")).unwrap();
}

fn another_capital_is_another_name(store: &Store) {
    let root = store.root();
    store.add("clients/ovh", &secret("one")).unwrap();
    let file = NewFile {
        name: "contract.pdf".to_string(),
        content: b"a contract".to_vec().into(),
        quarantine: None,
        replace: false,
    };
    store.attach("clients/ovh", &[file]).unwrap();

    store.rename("clients/ovh", "clients/OVH").unwrap();
    assert!(names(store).contains(&"clients/OVH".to_string()));
    assert!(files(root).contains(&"clients/OVH.gpg".to_string()));
    assert!(!files(root).contains(&"clients/ovh.gpg".to_string()));
    assert_eq!(
        *store
            .read_attachment("clients/OVH", "contract.pdf")
            .unwrap(),
        b"a contract"
    );

    let renamed = store.rename_folder("clients", "Clients").unwrap();
    assert_eq!(
        renamed,
        [("clients/OVH".to_string(), "Clients/OVH".to_string())]
    );
    assert!(names(store).contains(&"Clients/OVH".to_string()));
    assert!(files(root).iter().all(|file| !file.starts_with("clients/")));
    assert!(is_clean(root));
    store.remove_folder("Clients").unwrap();
}

fn bytes_that_are_not_text_stay(store: &Store, key: &str) {
    // What `pass insert -m` takes: a key in binary.
    let plain = store.root().join("binary");
    fs::write(&plain, b"\x00\xff\xfe secret").unwrap();
    let encrypted = store.root().join("binary.gpg");
    run(Command::new("gpg")
        .args(["--batch", "--quiet", "--trust-model", "always"])
        .args(["--encrypt", "--recipient", key, "--output"])
        .args([&encrypted, &plain]));
    fs::remove_file(&plain).unwrap();

    assert_eq!(*store.read_bytes("binary").unwrap(), b"\x00\xff\xfe secret");
    let read = store.read("binary").unwrap();
    assert!(matches!(
        store.update("binary", &read, &["notes"]),
        Err(Error::NotText { .. })
    ));
    assert_eq!(*store.read_bytes("binary").unwrap(), b"\x00\xff\xfe secret");
    store.remove("binary").unwrap();

    // The same sign, written on purpose, is text.
    store.add("odd", &secret("a\u{fffd}b")).unwrap();
    store
        .update("odd", &secret("c\u{fffd}"), &["password"])
        .unwrap();
    store.remove("odd").unwrap();
}

fn an_option_is_not_a_key(store: &Store) {
    // Whoever shares a store writes this file.
    let folder = store.root().join("theirs");
    fs::create_dir(&folder).unwrap();
    let planted = store.root().join("planted");
    let option = format!("--output={}", planted.display());
    fs::write(folder.join(".gpg-id"), format!("{option}\n")).unwrap();
    assert!(store.add("theirs/site", &secret("x")).is_err());
    let gpg = Gpg::find().unwrap();
    assert!(gpg.public_key_text(&option).is_err());
    assert!(!planted.exists());
    fs::remove_dir_all(&folder).unwrap();
}

fn a_settled_conflict_meets_a_remote_that_moved_on(here: &Path, store: &Store) {
    let root = store.root();
    let address = make_remote(&here.join("remote.git"));
    git(root, &["remote", "add", "origin", &address]);
    git(root, &["push", "-q", "-u", "origin", "HEAD:main"]);
    let elsewhere = here.join("elsewhere");
    run(Command::new("git")
        .args(["clone", "-q", &address])
        .arg(&elsewhere));
    git(&elsewhere, &["config", "user.name", "Elsewhere"]);
    let other = Store::open(&elsewhere).unwrap();

    // The same entry on both sides, settled here…
    other
        .update("site", &secret("theirs"), &["password"])
        .unwrap();
    sync(&other);
    store
        .update("site", &secret("mine"), &["password"])
        .unwrap();
    let outcome = store.sync().unwrap().remove(0).1;
    assert!(matches!(outcome, Err(Error::Conflict)));
    store
        .settle(&[("site".to_string(), Some(secret("both")))])
        .unwrap();
    // …and before it is sent, the remote changes it once more, or not.
    other.add("news", &secret("n")).unwrap();
    sync(&other);
    let report = store.sync().unwrap().remove(0).1.unwrap();
    assert!(!report.received.is_empty());
    assert_eq!(store.read("site").unwrap().password, "both");
    assert_eq!(store.read("news").unwrap().password, "n");
    sync(&other);
    assert_eq!(other.read("site").unwrap().password, "both");
    assert!(is_clean(root) && is_clean(&elsewhere));
}

fn an_entry_that_moved_did_not_change_its_password(store: &Store) {
    let gpg = Gpg::find().unwrap();
    let nour = gpg
        .generate_key("Nour", "nour@example.com", Protection::None)
        .unwrap()
        .fingerprint;
    store.add("shared/moved", &secret("known to Nour")).unwrap();
    store
        .add("shared/changed", &secret("known to Nour"))
        .unwrap();
    let key = gpg.public_key_text(&nour).unwrap();
    share::add(store, &gpg, "shared", &key, &nour).unwrap();
    // The home of Ada holds the keys of Nour too: only that one is left.
    let could_read = ["shared/changed".to_string(), "shared/moved".to_string()];
    share::remove(store, &gpg, "shared", &nour, &could_read).unwrap();
    // Dates are seconds: what comes after must be seen as after.
    std::thread::sleep(std::time::Duration::from_millis(1100));
    store.rename("shared/moved", "shared/away").unwrap();
    store
        .update("shared/changed", &secret("new"), &["password"])
        .unwrap();
    let to_change: Vec<String> = audit(store, chjave_core::clock::now())
        .unwrap()
        .to_change
        .into_iter()
        .map(|item| item.path)
        .collect();
    assert_eq!(to_change, ["shared/away"]);
}

fn a_recovery_code_is_used_once(store: &Store) {
    let text = "one\nrecovery code: 1111-aaaa\nrecovery code: 2222-bbbb\n";
    store.add("codes", &secret(text)).unwrap();
    let day = Day::parse("2027-01-02");
    let used = "one\nrecovery code used 2027-01-02: 1111-aaaa\nrecovery code: 2222-bbbb\n";

    let marked = store.mark_recovery_code("codes", "1111-aaaa", day);
    assert_eq!(marked.unwrap().to_text().as_str(), used);
    assert_eq!(store.read_text("codes").unwrap().as_str(), used);
    assert_eq!(last_message(store.root()), "Edit codes: recovery");

    // Done already, or not there: nothing is written.
    let count = || store.versions("codes").unwrap().len();
    assert_eq!(count(), 2);
    store.mark_recovery_code("codes", "1111-aaaa", day).unwrap();
    store.mark_recovery_code("codes", "none", day).unwrap();
    assert_eq!(count(), 2);

    // An old version comes back, the code that was used since stays used.
    store
        .update("codes", &secret(&used.replace("one", "two")), &["password"])
        .unwrap();
    let first = store.versions("codes").unwrap().pop().unwrap();
    let back = store.restore("codes", &first, &["password", "recovery"]);
    assert_eq!(back.unwrap(), ["password"]);
    assert_eq!(store.read_text("codes").unwrap().as_str(), used);
    store.update("codes", &secret("three"), &[]).unwrap();
    store.update("codes", &secret(used), &[]).unwrap();
    assert!(store.bring_back("codes", &first).unwrap().is_empty());
    store
        .update("codes", &secret(&used.replace("one", "two")), &["password"])
        .unwrap();
    assert_eq!(store.bring_back("codes", &first).unwrap(), ["password"]);
    assert_eq!(store.read_text("codes").unwrap().as_str(), used);
}

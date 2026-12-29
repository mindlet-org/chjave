//! The window that asks for the passphrase.
//!
//! GnuPG asks through a program of its own, the pinentry. The one that comes
//! with it on a Mac writes in a terminal: started by an app it has none, and
//! every passphrase is refused before anyone could type it. `pinentry-mac`
//! opens a window, once `gpg-agent.conf` names it.

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;

use crate::error::Result;
use crate::files::write_atomically;
use crate::gpg::Gpg;
use crate::keyring_lock::gnupg_home;
use crate::tools;

const SETTING: &str = "pinentry-program";
const APP: &str = "pinentry-mac.app";
const USUAL_FOLDERS: &[&str] = &[
    "/opt/homebrew/bin",
    "/usr/local/bin",
    "/usr/local/MacGPG2/libexec/pinentry-mac.app/Contents/MacOS",
];

/// Makes sure that GnuPG can ask for a passphrase in a window, for Chjave and
/// for the terminal alike. A pinentry the person chose is left alone.
///
/// The one the app carries is copied in `data_dir` first: GnuPG must still
/// find it once Chjave was moved, or thrown away.
pub fn prepare(gpg: &Gpg, data_dir: &Path) -> Result<()> {
    let home = gnupg_home();
    if !home.exists() {
        // GnuPG makes its folder itself, with the settings of a new one.
        gpg.secret_keys()?;
    }
    let file = home.join("gpg-agent.conf");
    let settings = fs::read_to_string(&file).unwrap_or_default();
    if chosen(&settings).is_some_and(|program| program.exists()) {
        return Ok(());
    }
    let program = match tools::installed(&["pinentry-mac"], USUAL_FOLDERS) {
        Some(program) => program,
        None => match tools::carried(APP) {
            Some(app) => keep(&app, data_dir)?.join("Contents/MacOS/pinentry-mac"),
            // Nothing better to propose than what GnuPG has.
            None => return Ok(()),
        },
    };
    write_atomically(&file, with(&settings, &program).as_bytes())?;
    // The agent reads its settings when it starts. It starts again by itself.
    let _ = tools::command(&gpg.program().with_file_name("gpgconf"))
        .args(["--kill", "gpg-agent"])
        .stdin(Stdio::null())
        .output();
    Ok(())
}

/// The pinentry `gpg-agent.conf` names.
fn chosen(settings: &str) -> Option<PathBuf> {
    settings
        .lines()
        .rev()
        .find_map(value)
        .map(|program| program.trim_matches('"').into())
}

fn value(line: &str) -> Option<&str> {
    let value = line.trim().strip_prefix(SETTING)?;
    value
        .starts_with(char::is_whitespace)
        .then(|| value.trim())
        .filter(|value| !value.is_empty())
}

/// The settings with `program` as the pinentry, in place of one that is gone.
fn with(settings: &str, program: &Path) -> String {
    let mut lines: Vec<&str> = settings
        .lines()
        .filter(|line| value(line).is_none())
        .collect();
    let line = format!("{SETTING} {}", program.display());
    lines.push(&line);
    lines.join("\n") + "\n"
}

/// Copies the app in `folder`, unless the same is already there.
fn keep(app: &Path, folder: &Path) -> Result<PathBuf> {
    let kept = folder.join(APP);
    let program = |app: &Path| fs::read(app.join("Contents/MacOS/pinentry-mac"));
    if program(&kept).is_ok_and(|there| program(app).is_ok_and(|ours| ours == there)) {
        return Ok(kept);
    }
    fs::create_dir_all(folder)?;
    let arriving = folder.join(format!(".{APP}-{}", std::process::id()));
    let _ = fs::remove_dir_all(&arriving);
    let copied = copy(app, &arriving).and_then(|()| {
        if kept.exists() {
            fs::remove_dir_all(&kept)?;
        }
        fs::rename(&arriving, &kept)
    });
    if copied.is_err() {
        let _ = fs::remove_dir_all(&arriving);
    }
    copied?;
    Ok(kept)
}

fn copy(from: &Path, to: &Path) -> std::io::Result<()> {
    fs::create_dir(to)?;
    fs::set_permissions(to, fs::Permissions::from_mode(0o755))?;
    for item in fs::read_dir(from)? {
        let item = item?;
        let to = to.join(item.file_name());
        if item.file_type()?.is_dir() {
            copy(&item.path(), &to)?;
        } else {
            fs::copy(item.path(), &to)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_pinentry_that_was_chosen() {
        assert_eq!(chosen("default-cache-ttl 600\n"), None);
        assert_eq!(chosen("# pinentry-program /a\n"), None);
        assert_eq!(
            chosen("pinentry-program /a b/pinentry\nverbose\n"),
            Some("/a b/pinentry".into())
        );
        // GnuPG keeps the last one.
        assert_eq!(
            chosen("pinentry-program /a\n  pinentry-program /b\n"),
            Some("/b".into())
        );
    }

    #[test]
    fn keeps_the_other_settings() {
        let settings = "# mine\ndefault-cache-ttl 600\npinentry-program /gone\n";
        assert_eq!(
            with(settings, Path::new("/new place/pinentry-mac")),
            "# mine\ndefault-cache-ttl 600\npinentry-program /new place/pinentry-mac\n"
        );
        assert_eq!(with("", Path::new("/p")), "pinentry-program /p\n");
    }

    #[test]
    fn copies_the_app_once() {
        let folder = tempfile::tempdir().unwrap();
        let app = folder.path().join("app/pinentry-mac.app");
        let programs = app.join("Contents/MacOS");
        fs::create_dir_all(&programs).unwrap();
        fs::write(programs.join("pinentry-mac"), "one").unwrap();
        let data = folder.path().join("data");

        let kept = keep(&app, &data).unwrap();
        let program = kept.join("Contents/MacOS/pinentry-mac");
        assert_eq!(fs::read_to_string(&program).unwrap(), "one");

        // A new version of Chjave brings a new one.
        fs::write(programs.join("pinentry-mac"), "two").unwrap();
        keep(&app, &data).unwrap();
        assert_eq!(fs::read_to_string(&program).unwrap(), "two");
        assert_eq!(fs::read_dir(&data).unwrap().count(), 1);
    }
}

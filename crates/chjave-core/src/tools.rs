//! Where the programs Chjave starts are: `gpg`, `git`, `gh`.
//!
//! The person's own come first, in `PATH` then in the usual folders: they
//! are the ones their terminal uses. When there is none, the ones Chjave.app
//! carries, so that a Mac where nothing was ever installed works as it is.
//! `scripts/build-tools.sh` makes them.

use std::env;
use std::path::{Path, PathBuf};
use std::process::Command;

/// Says where the carried programs are. GnuPG reads it too, in the
/// `gpgconf.ctl` beside them: that is how it finds its agent and its words
/// wherever the app was put. Set by hand, it replaces those of the app.
const FOLDER: &str = "CHJAVE_TOOLS";

/// Looks for a program: on this machine, in `PATH` then in the `usual`
/// folders, else among those the app carries.
pub(crate) fn find(names: &[&str], usual: &[&str]) -> Option<PathBuf> {
    installed(names, usual).or_else(|| carried(&format!("bin/{}", names[0])))
}

/// The person's own program, whatever the app carries.
pub(crate) fn installed(names: &[&str], usual: &[&str]) -> Option<PathBuf> {
    let from_path = env::var_os("PATH")
        .map(|path| env::split_paths(&path).collect::<Vec<_>>())
        .unwrap_or_default();
    first_in(
        names,
        from_path.into_iter().chain(usual.iter().map(PathBuf::from)),
    )
}

fn first_in(names: &[&str], folders: impl IntoIterator<Item = PathBuf>) -> Option<PathBuf> {
    folders
        .into_iter()
        .flat_map(|folder| names.iter().map(move |name| folder.join(name)))
        .find(|program| program.is_file() && !is_placeholder(program, &developer_folders()))
}

/// A file or a folder the app carries: "bin/gpg".
pub(crate) fn carried(path: &str) -> Option<PathBuf> {
    let found = folder()?.join(path);
    found.exists().then_some(found)
}

/// The folder of the carried programs. The app and the command inside it are
/// both two levels under `Contents`: `MacOS/Chjave` and `Helpers/chjave`.
fn folder() -> Option<PathBuf> {
    if let Some(folder) = env::var_os(FOLDER).filter(|folder| !folder.is_empty()) {
        return Some(folder.into());
    }
    if !cfg!(target_os = "macos") {
        return None;
    }
    // The command may have been started through a link in `PATH`.
    let program = env::current_exe().ok()?.canonicalize().ok()?;
    let folder = program.parent()?.parent()?.join("SharedSupport/tools");
    folder.is_dir().then_some(folder)
}

/// A command that starts `program`, told where its own files are when it is
/// a carried one.
pub(crate) fn command(program: &Path) -> Command {
    let mut command = Command::new(program);
    if let Some(folder) = folder().filter(|folder| program.starts_with(folder)) {
        command.env(FOLDER, folder);
    }
    command
}

/// Whether `program` only stands for one that is not there. Every Mac has
/// `/usr/bin/git`, but without the developer tools of Apple it does nothing
/// except open a window that offers to install them.
fn is_placeholder(program: &Path, developer_folders: &[PathBuf]) -> bool {
    cfg!(target_os = "macos")
        && program == Path::new("/usr/bin/git")
        && !developer_folders
            .iter()
            .any(|folder| folder.join("usr/bin/git").is_file())
}

/// Where `/usr/bin/git` looks for the real one, as `xcode-select` does: the
/// folder that was chosen, else one of the two places Apple uses.
fn developer_folders() -> Vec<PathBuf> {
    if let Some(chosen) = env::var_os("DEVELOPER_DIR").filter(|folder| !folder.is_empty()) {
        return vec![chosen.into()];
    }
    let chosen = Path::new("/var/db/xcode_select_link");
    if chosen.is_symlink() {
        return vec![chosen.into()];
    }
    vec![
        "/Applications/Xcode.app/Contents/Developer".into(),
        "/Library/Developer/CommandLineTools".into(),
    ]
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::*;

    #[test]
    fn takes_the_first_program_it_meets() {
        let folder = tempfile::tempdir().unwrap();
        let [first, second] = ["first", "second"].map(|name| folder.path().join(name));
        for place in [&first, &second] {
            fs::create_dir(place).unwrap();
            fs::write(place.join("tool"), "").unwrap();
        }
        let missing = folder.path().join("missing");
        let found = first_in(&["other", "tool"], [missing.clone(), first.clone(), second]);
        assert_eq!(found, Some(first.join("tool")));
        assert_eq!(first_in(&["tool"], [missing]), None);
    }

    #[test]
    #[cfg(target_os = "macos")]
    fn the_git_of_apple_needs_the_developer_tools() {
        let git = Path::new("/usr/bin/git");
        let tools = tempfile::tempdir().unwrap();
        let folders = [tools.path().to_path_buf()];
        assert!(is_placeholder(git, &folders));
        fs::create_dir_all(tools.path().join("usr/bin")).unwrap();
        fs::write(tools.path().join("usr/bin/git"), "").unwrap();
        assert!(!is_placeholder(git, &folders));
        // Another git is a real one.
        assert!(!is_placeholder(Path::new("/opt/homebrew/bin/git"), &[]));
    }
}

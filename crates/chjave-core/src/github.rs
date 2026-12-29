//! GitHub, by asking its own program, `gh`.
//!
//! A shared folder needs a private repository and people allowed in it.
//! When `gh` is installed and signed in, Chjave does both. It never sees
//! a password or a token: `gh` keeps the session. Without it, everything
//! still works with an address made by hand, on any Git server.

use std::env;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Output, Stdio};
use std::sync::{Mutex, PoisonError};
use std::thread;
use std::time::Duration;

use serde::Deserialize;

use crate::error::{Error, Result};
use crate::tools;

const USUAL_FOLDERS: &[&str] = &["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"];

/// What the page of a repository says of it, on GitHub. The person invited
/// has nothing else to go by, and Chjave finds its invitations with it.
const DESCRIPTION: &str = "Passwords shared with Chjave";

/// The `gh` program on this machine.
#[derive(Debug, Clone)]
pub struct GitHub {
    program: PathBuf,
}

/// An invitation to a repository, waiting for an answer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Invitation {
    pub id: u64,
    /// "camille/acme-secrets".
    pub repository: String,
    /// The login of who sent it.
    pub from: String,
    /// Chjave made the repository, as far as one can tell from outside: it
    /// has the description Chjave gives.
    pub is_space: bool,
}

/// Signing in to GitHub, under way: the person types `code` on the page at
/// `address`, in their browser. `gh` waits for them, and keeps the session.
#[derive(Debug)]
pub struct SignIn {
    pub code: String,
    pub address: String,
    program: Mutex<Child>,
}

/// Someone who can reach a repository.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Member {
    pub login: String,
    /// Invited, and has not accepted yet.
    pub is_pending: bool,
}

impl GitHub {
    /// Finds `gh`: `$CHJAVE_GH`, then `PATH`, then the usual folders, then
    /// the one the app carries.
    pub fn find() -> Option<Self> {
        if let Some(program) = env::var_os("CHJAVE_GH") {
            return Some(Self {
                program: program.into(),
            });
        }
        tools::find(&["gh"], USUAL_FOLDERS).map(|program| Self { program })
    }

    /// Starts signing in, for the person to end in their browser.
    pub fn sign_in(&self) -> Result<SignIn> {
        let mut program = self
            .command(&[
                "auth",
                "login",
                "--hostname",
                "github.com",
                "--git-protocol",
                "https",
                "--skip-ssh-key",
                "--web",
            ])
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()?;
        let mut said = String::new();
        if let Some(answer) = program.stderr.take() {
            let mut answer = BufReader::new(answer);
            // It says the code, then the address, then waits in silence.
            while answer.read_line(&mut said)? > 0 {
                if let (Some(code), Some(address)) = (code_in(&said), address_in(&said)) {
                    // What it says at the end has to go somewhere.
                    thread::spawn(move || answer.read_to_end(&mut Vec::new()));
                    return Ok(SignIn {
                        code,
                        address,
                        program: Mutex::new(program),
                    });
                }
            }
        }
        let status = program.wait()?;
        read(&Output {
            status,
            stdout: Vec::new(),
            stderr: said.clone().into_bytes(),
        })?;
        Err(Error::GitHub { message: said })
    }

    /// The login `gh` is signed in with. None when it is not.
    pub fn account(&self) -> Result<Option<String>> {
        match self.run(&["api", "user", "--jq", ".login"]) {
            Ok(login) => Ok(Some(login.trim().to_string()).filter(|login| !login.is_empty())),
            Err(Error::Offline) => Err(Error::Offline),
            Err(_) => Ok(None),
        }
    }

    /// Where a repository can be created: the account, then its
    /// organizations.
    pub fn owners(&self) -> Result<Vec<String>> {
        let Some(account) = self.account()? else {
            return Ok(Vec::new());
        };
        let organizations = self.run(&["api", "user/orgs", "--paginate", "--jq", ".[].login"])?;
        let mut owners = vec![account];
        owners.extend(organizations.lines().map(str::to_string));
        Ok(owners)
    }

    /// Creates an empty private repository. Returns the address Git will
    /// use, in the way `gh` was told to reach GitHub: SSH or HTTPS.
    pub fn create_private(&self, owner: &str, name: &str) -> Result<String> {
        let repository = checked(owner, name)?;
        self.run(&[
            "repo",
            "create",
            &repository,
            "--private",
            "--description",
            DESCRIPTION,
            "--disable-issues",
            "--disable-wiki",
        ])?;
        self.address(&repository)
    }

    /// Makes sure "owner/name" is there and private, creating it if needed.
    /// One left by an attempt that stopped halfway is taken up again; a
    /// public one is refused. Returns its address for Git.
    pub fn prepare_private(&self, owner: &str, name: &str) -> Result<String> {
        let repository = checked(owner, name)?;
        let known = self.run(&["api", &format!("repos/{repository}"), "--jq", ".private"]);
        match known {
            Ok(private) if private.trim() == "true" => self.address(&repository),
            Ok(_) => Err(Error::GitHub {
                message: format!("{repository} is public"),
            }),
            Err(Error::Offline) => Err(Error::Offline),
            Err(_) => self.create_private(owner, name),
        }
    }

    /// The address of "owner/name" for Git.
    pub fn address(&self, repository: &str) -> Result<String> {
        let (owner, name) = repository.split_once('/').ok_or_else(|| Error::GitHub {
            message: format!("not a repository: {repository}"),
        })?;
        let repository = checked(owner, name)?;
        let protocol = self
            .run(&["config", "get", "git_protocol", "--host", "github.com"])
            .unwrap_or_default();
        Ok(if protocol.trim() == "ssh" {
            format!("git@github.com:{repository}.git")
        } else {
            format!("https://github.com/{repository}.git")
        })
    }

    /// Lets `login` read and write the repository. They receive an
    /// invitation, unless their organization already gives them access.
    pub fn invite(&self, repository: &str, login: &str) -> Result<()> {
        let endpoint = format!(
            "repos/{}/collaborators/{}",
            checked_repository(repository)?,
            checked_login(login)?
        );
        self.run(&["api", "--method", "PUT", &endpoint, "-f", "permission=push"])
            .map(drop)
    }

    /// Takes `login` off the repository, or withdraws their invitation.
    pub fn remove(&self, repository: &str, login: &str) -> Result<()> {
        let repository = checked_repository(repository)?;
        let login = checked_login(login)?;
        let endpoint = format!("repos/{repository}/invitations");
        let pending = self.run(&[
            "api",
            &endpoint,
            "--paginate",
            "--jq",
            ".[] | \"\\(.id) \\(.invitee.login)\"",
        ])?;
        let invitation = pending.lines().find_map(|line| {
            let (id, invitee) = line.split_once(' ')?;
            invitee.eq_ignore_ascii_case(login).then(|| id.to_string())
        });
        let endpoint = match invitation {
            Some(id) => format!("repos/{repository}/invitations/{id}"),
            None => format!("repos/{repository}/collaborators/{login}"),
        };
        self.run(&["api", "--method", "DELETE", &endpoint])
            .map(drop)
    }

    /// Who can reach the repository, those invited last.
    pub fn members(&self, repository: &str) -> Result<Vec<Member>> {
        let repository = checked_repository(repository)?;
        let list = |endpoint: String, field: &str, is_pending: bool| -> Result<Vec<Member>> {
            let logins = self.run(&["api", &endpoint, "--paginate", "--jq", field])?;
            Ok(logins
                .lines()
                .map(|login| Member {
                    login: login.to_string(),
                    is_pending,
                })
                .collect())
        };
        let mut members = list(
            format!("repos/{repository}/collaborators"),
            ".[].login",
            false,
        )?;
        members.extend(list(
            format!("repos/{repository}/invitations"),
            ".[].invitee.login",
            true,
        )?);
        Ok(members)
    }

    /// The invitations this account received.
    pub fn invitations(&self) -> Result<Vec<Invitation>> {
        read_invitations(&self.run(&["api", "user/repository_invitations"])?)
    }

    pub fn accept(&self, invitation: u64) -> Result<()> {
        let endpoint = format!("user/repository_invitations/{invitation}");
        self.run(&["api", "--method", "PATCH", &endpoint]).map(drop)
    }

    /// The command Git runs to sign in to GitHub over HTTPS: `gh` answers
    /// with its own session.
    pub fn credential_helper(&self) -> String {
        format!("!'{}' auth git-credential", self.program.display())
    }

    fn run(&self, arguments: &[&str]) -> Result<String> {
        read(&self.command(arguments).output()?)
    }

    fn command(&self, arguments: &[&str]) -> Command {
        let mut command = Command::new(&self.program);
        command
            .args(arguments)
            .stdin(Stdio::null())
            // Never stop to ask, never open a browser, no colours.
            .env("GH_PROMPT_DISABLED", "1")
            .env("GH_NO_UPDATE_NOTIFIER", "1")
            .env("NO_COLOR", "1");
        command
    }
}

impl SignIn {
    /// Waits for the person. False when they refused, took too long, or
    /// when it was cancelled.
    pub fn wait(&self) -> Result<bool> {
        loop {
            if let Some(status) = self.program().try_wait()? {
                return Ok(status.success());
            }
            thread::sleep(Duration::from_millis(200));
        }
    }

    /// Stops waiting. Nothing is kept: there is no session yet.
    pub fn cancel(&self) {
        let _ = self.program().kill();
    }

    fn program(&self) -> std::sync::MutexGuard<'_, Child> {
        self.program.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// A person who closes the window does not leave a program behind.
impl Drop for SignIn {
    fn drop(&mut self) {
        self.cancel();
        let _ = self.program().wait();
    }
}

/// The code to type: "ABCD-1234", four capitals or digits, twice.
fn code_in(text: &str) -> Option<String> {
    let is_half = |half: &str| {
        half.len() == 4
            && half
                .bytes()
                .all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit())
    };
    text.split(|letter: char| !letter.is_ascii_alphanumeric() && letter != '-')
        .find(|word| {
            word.split_once('-')
                .is_some_and(|(first, last)| is_half(first) && is_half(last))
        })
        .map(str::to_string)
}

/// The page where the code is typed. It is opened as it is: on GitHub, and
/// nowhere else.
fn address_in(text: &str) -> Option<String> {
    text.split_whitespace()
        .find(|word| word.starts_with("https://github.com/"))
        .map(str::to_string)
}

/// How Git signs in to `url`, when it is on GitHub over HTTPS and `gh` is
/// here: the setting to keep in the repository, and its value. Without it
/// a Mac where Git was never set up could not reach a private repository.
pub(crate) fn sign_in_for(url: &str) -> Option<(&'static str, String)> {
    if !url.starts_with("https://github.com/") {
        return None;
    }
    let github = GitHub::find()?;
    Some((
        "credential.https://github.com.helper",
        github.credential_helper(),
    ))
}

/// Whether `helper`, the value `credential_helper` gave once, starts a
/// program that is not there any more.
pub(crate) fn is_gone(helper: &str) -> bool {
    helper
        .strip_prefix("!'")
        .and_then(|rest| rest.strip_suffix("' auth git-credential"))
        .is_some_and(|program| !Path::new(program).exists())
}

/// "owner/name" when `url` is the address of a repository on GitHub.
pub fn repository_of(url: &str) -> Option<String> {
    let rest = url
        .strip_prefix("git@github.com:")
        .or_else(|| url.strip_prefix("ssh://git@github.com/"))
        .or_else(|| url.strip_prefix("https://github.com/"))?;
    let rest = rest.trim_end_matches('/');
    checked_repository(rest.strip_suffix(".git").unwrap_or(rest))
        .ok()
        .map(str::to_string)
}

fn read(output: &Output) -> Result<String> {
    if output.status.success() {
        return Ok(String::from_utf8_lossy(&output.stdout).into_owned());
    }
    let message = String::from_utf8_lossy(&output.stderr).trim().to_string();
    if message.contains("error connecting to") || message.contains("no such host") {
        return Err(Error::Offline);
    }
    Err(Error::GitHub { message })
}

/// These names end up in an address: letters, digits, and the few signs
/// GitHub allows.
fn is_name(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with(['-', '.'])
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
}

fn checked(owner: &str, name: &str) -> Result<String> {
    if is_name(owner) && is_name(name) {
        return Ok(format!("{owner}/{name}"));
    }
    Err(Error::GitHub {
        message: format!("not a repository: {owner}/{name}"),
    })
}

fn checked_repository(repository: &str) -> Result<&str> {
    match repository.split_once('/') {
        Some((owner, name)) if is_name(owner) && is_name(name) => Ok(repository),
        _ => Err(Error::GitHub {
            message: format!("not a repository: {repository}"),
        }),
    }
}

fn checked_login(login: &str) -> Result<&str> {
    if is_name(login) {
        return Ok(login);
    }
    Err(Error::GitHub {
        message: format!("not a login: {login}"),
    })
}

/// The invitations in the answer of GitHub that can be to a space: a space
/// is private, and an invitation ends after a week. Those Chjave knows come
/// first.
fn read_invitations(text: &str) -> Result<Vec<Invitation>> {
    #[derive(Deserialize)]
    struct Repository {
        full_name: String,
        #[serde(default)]
        private: bool,
        description: Option<String>,
    }
    #[derive(Deserialize)]
    struct Person {
        login: String,
    }
    #[derive(Deserialize)]
    struct Answer {
        id: u64,
        repository: Repository,
        inviter: Option<Person>,
        #[serde(default)]
        expired: bool,
    }
    let answers: Vec<Answer> = serde_json::from_str(text).map_err(|error| Error::GitHub {
        message: error.to_string(),
    })?;
    let mut invitations: Vec<Invitation> = answers
        .into_iter()
        .filter(|answer| answer.repository.private && !answer.expired)
        .map(|answer| Invitation {
            id: answer.id,
            is_space: answer.repository.description.as_deref() == Some(DESCRIPTION),
            repository: answer.repository.full_name,
            from: answer
                .inviter
                .map(|person| person.login)
                .unwrap_or_default(),
        })
        .collect();
    invitations.sort_by_key(|invitation| !invitation.is_space);
    Ok(invitations)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn knows_a_github_address() {
        for url in [
            "git@github.com:acme/secrets.git",
            "ssh://git@github.com/acme/secrets.git",
            "https://github.com/acme/secrets",
            "https://github.com/acme/secrets.git",
        ] {
            assert_eq!(repository_of(url).as_deref(), Some("acme/secrets"), "{url}");
        }
        for url in [
            "git@gitlab.com:acme/secrets.git",
            "https://github.com.evil.example/acme/secrets.git",
            "https://github.com/acme",
            "/srv/git/secrets.git",
        ] {
            assert_eq!(repository_of(url), None, "{url}");
        }
    }

    #[test]
    fn reads_the_code_of_a_sign_in() {
        // The words of gh changed with its versions.
        let page = "Open this URL to continue in your web browser: https://github.com/login/device";
        for said in [
            "! First copy your one-time code: 0A1B-2C3D",
            "! One-time code (0A1B-2C3D) copied to clipboard",
        ] {
            assert_eq!(code_in(said).as_deref(), Some("0A1B-2C3D"), "{said}");
            assert_eq!(address_in(said), None);
        }
        assert_eq!(code_in(page), None);
        assert_eq!(
            address_in(page).as_deref(),
            Some("https://github.com/login/device")
        );
        assert_eq!(address_in("https://github.com.evil.example/login"), None);
    }

    #[test]
    fn knows_a_helper_that_is_gone() {
        let helper = |program: &str| {
            GitHub {
                program: program.into(),
            }
            .credential_helper()
        };
        assert!(is_gone(&helper("/gone/Chjave.app/gh")));
        assert!(!is_gone(&helper("/bin/sh")));
        // One the person chose is theirs.
        assert!(!is_gone("osxkeychain"));
    }

    #[test]
    fn keeps_the_invitations_that_can_be_to_a_space() {
        let text = r#"[
            {"id": 1, "expired": false, "inviter": {"login": "ada"},
             "repository": {"full_name": "ada/game", "private": false, "description": null}},
            {"id": 2, "expired": false, "inviter": {"login": "ada"},
             "repository": {"full_name": "ada/work", "private": true, "description": "Our site"}},
            {"id": 3, "expired": true, "inviter": {"login": "ada"},
             "repository": {"full_name": "ada/old", "private": true,
                            "description": "Passwords shared with Chjave"}},
            {"id": 4, "expired": false, "inviter": null,
             "repository": {"full_name": "acme/pass-acme", "private": true,
                            "description": "Passwords shared with Chjave"}}
        ]"#;
        let kept: Vec<(u64, bool)> = read_invitations(text)
            .unwrap()
            .into_iter()
            .map(|invitation| (invitation.id, invitation.is_space))
            .collect();
        assert_eq!(kept, [(4, true), (2, false)]);
    }

    #[test]
    fn refuses_a_name_that_would_change_the_request() {
        for login in ["", "a/b", "a?x=1", "../orgs", "-X", "a b"] {
            assert!(checked_login(login).is_err(), "{login}");
        }
        assert!(checked("acme", "../user").is_err());
    }
}

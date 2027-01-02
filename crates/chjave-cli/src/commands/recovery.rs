//! `chjave recovery`: the codes a site gives to get back in without the
//! phone that makes the two-factor codes.
//!
//! A site takes each code once. `use` gives the next one and marks it, so
//! that nobody tries it again; `undo` is for one that was not used after
//! all. The codes are added as the site shows them, pasted in one go: the
//! core finds them among the numbers and the sentences.
//!
//! They open the account as the password does: masked unless asked, and
//! never read from an option.

use std::io::{self, IsTerminal, Read};

use chjave_core::dev::quote;
use chjave_core::recovery::{self, RecoveryCode};
use chjave_core::secret::Secret;
use chjave_core::store::Store;
use clap::{Args, ValueEnum};
use serde::Serialize;
use zeroize::Zeroizing;

use super::add::ask::{self, Screen};
use super::add::form::{Key, Progress};
use super::edit::is_key_file;
use super::sync::{Sending, send_after_change};
use super::{DOT, MASK, copied_line, copy, question};
use crate::context::Ctx;
use crate::exit::{Exit, Failure, Outcome};
use crate::messages::Messages;
use crate::picker::view::keys_line;
use crate::style::{Line, Role, pad_left};

#[derive(Args, Debug)]
pub struct RecoveryArgs {
    // The actions are listed in the translated help, not by `clap`.
    #[arg(value_enum, value_name = "ACTION", hide_possible_values = true)]
    pub action: RecoveryAction,

    #[arg(value_name = "ENTRY")]
    pub path: String,

    /// Which one, as `ls` counts them.
    #[arg(
        value_name = "N",
        value_parser = clap::value_parser!(u32).range(1..),
        required_if_eq("action", "undo")
    )]
    pub number: Option<u32>,

    #[arg(long)]
    pub reveal: bool,

    /// The new codes take the place of those that were there.
    #[arg(long)]
    pub replace: bool,

    #[arg(short, long, conflicts_with = "json")]
    pub clip: bool,

    #[arg(long, conflicts_with = "number")]
    pub used: bool,

    #[arg(long, conflicts_with_all = ["number", "used"])]
    pub all: bool,

    #[arg(short, long)]
    pub yes: bool,
}

#[derive(ValueEnum, Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryAction {
    Ls,
    Add,
    Use,
    Undo,
    Rm,
}

impl RecoveryAction {
    /// The command as typed, to write it in a suggestion.
    pub fn verb(self) -> &'static str {
        match self {
            RecoveryAction::Ls => "recovery ls",
            RecoveryAction::Add => "recovery add",
            RecoveryAction::Use => "recovery use",
            RecoveryAction::Undo => "recovery undo",
            RecoveryAction::Rm => "recovery rm",
        }
    }
}

pub fn run(ctx: &Ctx, args: &RecoveryArgs) -> Outcome {
    refuse_other_options(ctx, args)?;
    let store = ctx.store()?;
    let path = args.path.trim_matches('/');
    let secret = store.read(path)?;
    match args.action {
        RecoveryAction::Ls => list(ctx, path, &secret, args.reveal),
        RecoveryAction::Add => add(ctx, &store, path, secret, args.replace),
        RecoveryAction::Use => take(ctx, &store, path, &secret, args),
        RecoveryAction::Undo => undo(ctx, &store, path, &secret, args),
        RecoveryAction::Rm => remove(ctx, &store, path, secret, args),
    }
}

/// An option that would do nothing is a mistake: said, not ignored.
fn refuse_other_options(ctx: &Ctx, args: &RecoveryArgs) -> Result<(), Failure> {
    use RecoveryAction::{Add, Ls, Rm, Use};
    let given = [
        ("--reveal", args.reveal, Ls),
        ("--replace", args.replace, Add),
        ("--clip", args.clip, Use),
        ("--used", args.used, Rm),
        ("--all", args.all, Rm),
        ("--yes", args.yes, Rm),
    ];
    let wrong = given
        .iter()
        .find(|(_, is_given, action)| *is_given && *action != args.action);
    if let Some((option, _, action)) = wrong {
        let verb = action.verb();
        return Err(Failure::Usage(ctx.m.file_wrong_option(option, verb)));
    }
    match args.action {
        Ls | Add if args.number.is_some() => {
            let verb = args.action.verb();
            Err(Failure::Usage(ctx.m.recovery_takes_an_entry(verb)))
        }
        Rm if args.number.is_none() && !args.used && !args.all => {
            Err(Failure::Usage(ctx.m.recovery_say_which().to_string()))
        }
        _ => Ok(()),
    }
}

// ------------------------------------------------------------------- ls

#[derive(Serialize)]
struct CodesJson<'a> {
    path: &'a str,
    left: usize,
    total: usize,
    codes: Vec<CodeJson<'a>>,
}

#[derive(Serialize)]
struct CodeJson<'a> {
    number: usize,
    /// The day it was used: "2027-01-02".
    used: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    code: Option<&'a str>,
}

fn list(ctx: &Ctx, path: &str, secret: &Secret, reveal: bool) -> Outcome {
    let m = &ctx.m;
    ctx.remember(path, secret, false);
    let codes = &secret.recovery;
    if ctx.json {
        ctx.print_json(&CodesJson {
            path,
            left: recovery::left(codes),
            total: codes.len(),
            codes: codes
                .iter()
                .enumerate()
                .map(|(index, code)| CodeJson {
                    number: index + 1,
                    used: code.used.map(|day| day.to_string()),
                    code: reveal.then_some(code.code.as_str()),
                })
                .collect(),
        });
    } else if !ctx.out.is_terminal() {
        // In a pipe, those that still work.
        for code in codes.iter().filter(|code| code.used.is_none()) {
            ctx.out.raw(&code.code);
        }
    } else if codes.is_empty() {
        ctx.err.line(Line::mark("·").text(m.recovery_none(path)));
        ctx.err.line(to_add(ctx, path, false));
    } else {
        let left = m.recovery_left(recovery::left(codes), codes.len());
        ctx.out
            .line(Line::new().strong(path).dim(format!("{DOT}{left}")));
        for line in code_lines(m, codes, reveal) {
            ctx.out.line(line);
        }
    }
    Ok(Exit::Ok)
}

/// One line per code. One that was used is crossed out, with the day.
pub fn code_lines(m: &Messages, codes: &[RecoveryCode], reveal: bool) -> Vec<Line> {
    let width = codes.len().to_string().len();
    codes
        .iter()
        .enumerate()
        .map(|(index, code)| {
            let number = pad_left(&(index + 1).to_string(), width);
            let shown = if reveal { code.code.as_str() } else { MASK };
            let line = Line::new().dim(format!("  {number}  "));
            match code.used {
                None => line.text(shown),
                Some(day) => line
                    .push(Role::Gone, shown)
                    .dim(format!("{DOT}{}", m.recovery_used_on(day))),
            }
        })
        .collect()
}

/// "To add them: chjave recovery add mindlet/github".
fn to_add(ctx: &Ctx, path: &str, replace: bool) -> Line {
    let option = if replace { " --replace" } else { "" };
    Line::more()
        .dim(ctx.m.recovery_to_add())
        .text(format!("chjave recovery add {}{option}", quote(path)))
}

// ------------------------------------------------------------------ add

#[derive(Serialize)]
struct ChangedJson<'a> {
    path: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    added: Option<usize>,
    left: usize,
    total: usize,
    sent: bool,
}

fn add(ctx: &Ctx, store: &Store, path: &str, mut secret: Secret, replace: bool) -> Outcome {
    let m = &ctx.m;
    // A line added to a key file would break it.
    if is_key_file(&secret) {
        return Err(Failure::message(m.edit_key_file(path)));
    }
    let Some(text) = ask_codes(ctx, path)? else {
        ctx.err.line(Line::new().dim(m.add_cancelled()));
        return Ok(Exit::Error);
    };
    if recovery::read(&text).is_empty() {
        return Err(Failure::message(m.recovery_found_none()));
    }
    let had_codes = !secret.recovery.is_empty();
    if replace {
        secret.recovery.clear();
    }
    let added = recovery::add(&mut secret.recovery, &text);
    if added == 0 {
        ctx.err
            .line(Line::mark("·").text(m.recovery_all_there(path)));
        return Ok(Exit::Ok);
    }
    store.update(path, &secret, &["recovery"])?;
    let title = m.recovery_added(added, path);
    done(ctx, store, path, &secret, Some(added), &title);
    if had_codes && !replace {
        ctx.err.line(Line::more().dim(m.recovery_new_set()));
        ctx.err.line(to_add(ctx, path, true));
    }
    Ok(Exit::Ok)
}

/// What the site gave: the standard input, or pasted on the terminal. None
/// when the person gave up.
fn ask_codes(ctx: &Ctx, path: &str) -> Result<Option<Zeroizing<String>>, Failure> {
    let m = &ctx.m;
    if !io::stdin().is_terminal() {
        let mut text = Zeroizing::new(String::new());
        io::stdin()
            .lock()
            .read_to_string(&mut text)
            .map_err(|error| Failure::with_detail(m.input_not_text(), error.to_string()))?;
        return Ok(Some(text));
    }
    if !ctx.can_ask() {
        return Err(Failure::Usage(m.recovery_stdin_is_terminal(path)));
    }
    let mut paste = Paste::new(m, path);
    let progress = ask::fill(&mut paste, ctx.err.paint())
        .map_err(|error| Failure::with_detail(m.unexpected(), error.to_string()))?;
    match progress {
        Progress::Done => Ok(Some(paste.text)),
        Progress::Interrupted => Err(Failure::Quiet(Exit::Interrupted)),
        Progress::Cancelled | Progress::Continue => Ok(None),
    }
}

/// The question of `add`: the codes are pasted, counted, and never shown.
struct Paste<'a> {
    m: &'a Messages,
    path: &'a str,
    text: Zeroizing<String>,
}

impl<'a> Paste<'a> {
    fn new(m: &'a Messages, path: &'a str) -> Self {
        Self {
            m,
            path,
            text: Zeroizing::default(),
        }
    }
}

impl Screen for Paste<'_> {
    fn press(&mut self, key: Key) -> Progress {
        match key {
            Key::Interrupt => return Progress::Interrupted,
            Key::Esc => return Progress::Cancelled,
            Key::Save => return Progress::Done,
            // Typed by hand, they come one per line: an empty one ends.
            Key::Enter if self.text.is_empty() || self.text.ends_with('\n') => {
                return if self.text.is_empty() {
                    Progress::Cancelled
                } else {
                    Progress::Done
                };
            }
            Key::Enter => self.text.push('\n'),
            Key::Backspace => {
                self.text.pop();
            }
            Key::Clear => self.text.clear(),
            Key::Text(text) => {
                let text = text.replace("\r\n", "\n").replace('\r', "\n");
                self.text.push_str(&text);
            }
            Key::Tab | Key::Up | Key::Down => {}
        }
        Progress::Continue
    }

    fn lines(&mut self, done: bool) -> (Vec<Line>, Option<(usize, usize)>) {
        let m = self.m;
        let found = recovery::read(&self.text).len();
        let title = Line::new()
            .strong(self.path)
            .dim(format!("{DOT}{}", m.recovery_codes()));
        if done {
            return (
                vec![title, Line::mark("✓").text(m.recovery_found(found))],
                None,
            );
        }
        let answer = if self.text.is_empty() {
            Line::new().dim(m.recovery_paste())
        } else {
            Line::new().text(m.recovery_found(found))
        };
        let question = Line::new().push(Role::Good, " ? ").text(" ").join(answer);
        let keys = [
            ("↵ ↵", m.key_save()),
            ("ctrl-u", m.key_take_away()),
            ("esc", m.key_cancel()),
        ];
        (
            vec![title, question, Line::new(), keys_line(&keys)],
            Some((1, 4)),
        )
    }
}

// ------------------------------------------------------------------ use

#[derive(Serialize)]
struct UsedJson<'a> {
    path: &'a str,
    number: usize,
    code: &'a str,
    left: usize,
    sent: bool,
}

/// Gives the code first, then marks it: the day it is needed, nothing may
/// come in between.
fn take(ctx: &Ctx, store: &Store, path: &str, secret: &Secret, args: &RecoveryArgs) -> Outcome {
    let m = &ctx.m;
    let codes = &secret.recovery;
    let (number, code) = match args.number {
        Some(number) => (number as usize, find(ctx, path, codes, number)?),
        None => codes
            .iter()
            .enumerate()
            .find(|(_, code)| code.used.is_none())
            .map(|(index, code)| (index + 1, code))
            .ok_or_else(|| nothing_left(ctx, path, codes))?,
    };
    if let Some(day) = code.used {
        return Err(Failure::message(m.recovery_already_used(number, day)));
    }
    if args.clip {
        let seconds = copy(ctx, &code.code)?;
        let title = m.recovery_copied(number, path);
        ctx.err.line(copied_line(title, m.cleared_in(seconds)));
    } else if !ctx.json {
        ctx.out.line(Line::new().strong(code.code.as_str()));
    }
    let marked = store.mark_recovery_code(path, &code.code, Some(ctx.clock.today()))?;
    ctx.remember(path, &marked, true);
    let Sending { sent, warning } = send_after_change(ctx, store);
    let left = recovery::left(&marked.recovery);
    if ctx.json {
        ctx.print_json(&UsedJson {
            path,
            number,
            code: &code.code,
            left,
            sent,
        });
    }
    let left = m.recovery_left(left, marked.recovery.len());
    ctx.err.line(Line::more().dim(format!(
        "{}{DOT}{left}{}",
        m.recovery_marked(),
        sent_word(ctx, sent)
    )));
    if let Some(warning) = warning {
        ctx.err.line(warning);
    }
    Ok(Exit::Ok)
}

fn undo(ctx: &Ctx, store: &Store, path: &str, secret: &Secret, args: &RecoveryArgs) -> Outcome {
    let m = &ctx.m;
    let number = args.number.unwrap_or_default();
    let code = find(ctx, path, &secret.recovery, number)?;
    if code.used.is_none() {
        let text = m.recovery_was_not_used(number as usize);
        ctx.err.line(Line::mark("·").text(text));
        return Ok(Exit::Ok);
    }
    let secret = store.mark_recovery_code(path, &code.code, None)?;
    let title = m.recovery_good_again(number as usize);
    done(ctx, store, path, &secret, None, &title);
    Ok(Exit::Ok)
}

/// The code `ls` shows under this number.
fn find<'a>(
    ctx: &Ctx,
    path: &str,
    codes: &'a [RecoveryCode],
    number: u32,
) -> Result<&'a RecoveryCode, Failure> {
    if codes.is_empty() {
        return Err(nothing_left(ctx, path, codes));
    }
    codes
        .get((number as usize).wrapping_sub(1))
        .ok_or_else(|| Failure::not_found(ctx.m.recovery_no_such(number, codes.len())))
}

fn nothing_left(ctx: &Ctx, path: &str, codes: &[RecoveryCode]) -> Failure {
    let m = &ctx.m;
    if codes.is_empty() {
        return Failure::not_found(m.recovery_none(path));
    }
    Failure::Message {
        text: m.recovery_all_used(path),
        detail: Some(m.recovery_ask_the_site().to_string()),
        exit: Exit::NotFound,
    }
}

// ------------------------------------------------------------------- rm

fn remove(
    ctx: &Ctx,
    store: &Store,
    path: &str,
    mut secret: Secret,
    args: &RecoveryArgs,
) -> Outcome {
    let m = &ctx.m;
    let before = secret.recovery.len();
    if let Some(number) = args.number {
        find(ctx, path, &secret.recovery, number)?;
        secret.recovery.remove(number as usize - 1);
    } else if args.used {
        secret.recovery.retain(|code| code.used.is_none());
    } else {
        secret.recovery.clear();
    }
    let removed = before - secret.recovery.len();
    if removed == 0 {
        ctx.err.line(Line::new().dim(m.nothing_changed()));
        return Ok(Exit::Ok);
    }
    let question = m.rm_question(&m.recovery_count(removed));
    if !question::confirm(ctx, &question, args.yes)? {
        return Ok(Exit::Error);
    }
    store.update(path, &secret, &["recovery"])?;
    let title = m.recovery_removed(removed, path);
    done(ctx, store, path, &secret, None, &title);
    Ok(Exit::Ok)
}

// --------------------------------------------------------------- shared

fn sent_word(ctx: &Ctx, sent: bool) -> String {
    if sent {
        format!("{DOT}{}", ctx.m.word_sent())
    } else {
        String::new()
    }
}

/// Sends the change, and says so.
fn done(ctx: &Ctx, store: &Store, path: &str, secret: &Secret, added: Option<usize>, title: &str) {
    ctx.remember(path, secret, false);
    let Sending { sent, warning } = send_after_change(ctx, store);
    let (left, total) = (recovery::left(&secret.recovery), secret.recovery.len());
    if ctx.json {
        ctx.print_json(&ChangedJson {
            path,
            added,
            left,
            total,
            sent,
        });
    }
    let left = match total {
        0 => String::new(),
        _ => format!("{DOT}{}", ctx.m.recovery_left(left, total)),
    };
    let details = format!("{left}{}", sent_word(ctx, sent));
    ctx.err.line(Line::ok().strong(title).dim(details));
    if let Some(warning) = warning {
        ctx.err.line(warning);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::lang::Lang;

    fn play(keys: Vec<Key>) -> (Progress, String, Vec<String>) {
        let m = Messages::new(Lang::Fr);
        let mut paste = Paste::new(&m, "mindlet/github");
        let mut progress = Progress::Continue;
        for key in keys {
            progress = paste.press(key);
        }
        let lines = paste.lines(progress == Progress::Done).0;
        let text = paste.text.to_string();
        (progress, text, lines.iter().map(Line::plain).collect())
    }

    #[test]
    fn pasted_codes_are_counted_and_never_shown() {
        let codes = Key::Text("1. 1234 5678\r\n2. 2345 6789".to_string());
        let (progress, _, screen) = play(vec![codes.clone()]);
        assert_eq!(progress, Progress::Continue);
        assert!(screen[1].contains("2 codes trouvés"), "{screen:?}");
        assert!(!screen.join("\n").contains("1234"), "{screen:?}");

        let (progress, text, screen) = play(vec![codes, Key::Enter, Key::Enter]);
        assert_eq!(progress, Progress::Done);
        assert_eq!(recovery::read(&text), ["1234 5678", "2345 6789"]);
        assert!(!screen.join("\n").contains("1234"), "{screen:?}");
    }

    #[test]
    fn typed_by_hand_an_empty_line_ends() {
        let typed = |text: &str| Key::Text(text.to_string());
        let keys = vec![typed("aaaa1111"), Key::Enter, typed("bbbb2222"), Key::Enter];
        assert_eq!(play(keys.clone()).0, Progress::Continue);
        let (progress, text, _) = play([keys, vec![Key::Enter]].concat());
        assert_eq!(progress, Progress::Done);
        assert_eq!(text, "aaaa1111\nbbbb2222\n");
        // Nothing at all is giving up.
        assert_eq!(play(vec![Key::Enter]).0, Progress::Cancelled);
    }

    #[test]
    fn a_used_code_says_when() {
        let m = Messages::new(Lang::En);
        let secret = Secret::parse(
            "pw\nrecovery code: 1111\nrecovery code used 2027-01-02: 2222\nrecovery code: 3333",
        );
        let lines = |reveal| -> Vec<String> {
            let lines = code_lines(&m, &secret.recovery, reveal);
            lines.iter().map(Line::plain).collect()
        };
        assert_eq!(
            lines(true),
            ["  1  1111", "  2  2222 · used on 2027-01-02", "  3  3333"]
        );
        assert!(!lines(false).concat().contains("1111"));
    }
}

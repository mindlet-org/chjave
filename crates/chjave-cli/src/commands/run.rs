//! `chjave run`: a program, with its secrets in its environment.
//!
//! The secrets come from `.env.chjave` (or `--env-file`), a file that only
//! holds references and can be committed, and from `--with`, entries given
//! under the name of their own `env:` line. They go to the program alone:
//! nothing is written in the shell, its history, or a `.env` on disk.
//!
//! A key file (`?file`) is the exception: some programs only read a path.
//! It is written in a folder only its owner can open, and removed as soon
//! as the program ends, ctrl-c included.

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::process;

use chjave_core::clock;
use chjave_core::dev::{
    self, Binding, ENV_FILE, EnvFileError, EnvFileProblem, Part, Reference, ReferenceProblem,
    SCHEME, Value,
};
use chjave_core::expand::{ExpandError, Known, Origin, Scope, Template};
use chjave_core::secret::Secret;
use chjave_core::store::Store;
use zeroize::Zeroizing;

use super::DOT;
use crate::cli::{RunArgs, SourceArgs};
use crate::context::{Ctx, change_usage};
use crate::exit::{Exit, Failure, Outcome};
use crate::messages::Messages;
use crate::style::Line;

/// One variable for the program, decrypted.
pub struct Variable {
    pub name: String,
    pub value: Zeroizing<String>,
    /// What a key file holds, byte for byte: it may not be text.
    pub content: Option<Zeroizing<Vec<u8>>>,
    /// The entry it comes from. `None` for a value written in the file.
    pub source: Option<Reference>,
    /// `postgres://app:${DB_PASSWORD}@localhost`: how the file writes a
    /// value made of others, when one of them is not in the file. It is
    /// shown in place of the value, which may hold a secret.
    pub template: Option<String>,
}

impl Variable {
    /// `Some` when the value goes into a file: the name asked for, if any.
    fn file(&self) -> Option<&Option<String>> {
        self.source.as_ref().and_then(|source| source.file.as_ref())
    }
}

pub fn run(ctx: &Ctx, args: &RunArgs) -> Outcome {
    let m = &ctx.m;
    let variables = resolve(ctx, &args.source)?;
    let (program, arguments) = args
        .command
        .split_first()
        .ok_or_else(|| Failure::Usage(m.run_no_command()))?;

    let mut command = process::Command::new(program);
    let program = &program.to_string_lossy();
    command.args(arguments);
    let folder = if variables.iter().any(|variable| variable.file().is_some()) {
        // Before the first file: from here on, nothing ends Chjave without
        // its files being removed.
        signals::listen();
        Some(
            PrivateFolder::create()
                .map_err(|error| Failure::with_detail(m.run_files_failed(), error.to_string()))?,
        )
    } else {
        None
    };
    for variable in &variables {
        match (variable.file(), &folder) {
            (Some(name), Some(folder)) => {
                let fallback = variable
                    .source
                    .as_ref()
                    .map(|source| last_part(&source.path))
                    .unwrap_or("secret");
                let file = folder
                    .write(
                        &variable.name,
                        name.as_deref().unwrap_or(fallback),
                        variable
                            .content
                            .as_ref()
                            .map_or(variable.value.as_bytes(), |content| content),
                    )
                    .map_err(|error| {
                        Failure::with_detail(m.run_files_failed(), error.to_string())
                    })?;
                command.env(&variable.name, file);
            }
            _ => {
                command.env(&variable.name, variable.value.as_str());
            }
        }
    }

    // One grey line, for a person only: which names, never which values.
    if ctx.err.is_terminal() && !variables.is_empty() {
        let names: Vec<String> = variables.iter().map(|v| v.name.clone()).collect();
        ctx.err.line(
            Line::mark("·")
                .dim(m.run_giving(names.len(), program))
                .dim(format!("{DOT}{}", names.join(", "))),
        );
    }
    drop(variables);

    match folder {
        // Nothing to remove afterwards: the program takes the place of
        // Chjave, and gets every signal and its own exit code.
        None => start_in_place(ctx, program, command),
        Some(folder) => start_and_wait(ctx, program, command, folder),
    }
}

#[cfg(unix)]
fn start_in_place(ctx: &Ctx, program: &str, mut command: process::Command) -> Outcome {
    use std::os::unix::process::CommandExt;
    // `exec` only comes back when the program could not start.
    let error = command.exec();
    Err(not_started(&ctx.m, program, &error))
}

#[cfg(not(unix))]
fn start_in_place(ctx: &Ctx, program: &str, command: process::Command) -> Outcome {
    start_and_wait(ctx, program, command, PrivateFolder::none())
}

/// Starts the program, waits for it, removes the files, then ends with
/// its exit code.
fn start_and_wait(
    ctx: &Ctx,
    program: &str,
    mut command: process::Command,
    folder: PrivateFolder,
) -> Outcome {
    // Asked to stop while the files were written: the program never starts.
    if let Some(signal) = signals::asked() {
        drop(folder);
        process::exit(128 + signal);
    }
    let mut child = command
        .spawn()
        .map_err(|error| not_started(&ctx.m, program, &error))?;
    signals::forward_to(child.id());
    let status = child.wait();
    // Removed before anything else, whatever happened to the program.
    drop(folder);
    let status =
        status.map_err(|error| Failure::with_detail(ctx.m.unexpected(), error.to_string()))?;
    process::exit(exit_code(status));
}

/// The exit code of the program, as a shell gives it: 128 + the signal
/// when it was stopped by one.
fn exit_code(status: process::ExitStatus) -> i32 {
    #[cfg(unix)]
    {
        use std::os::unix::process::ExitStatusExt;
        if let Some(signal) = status.signal() {
            return 128 + signal;
        }
    }
    status.code().unwrap_or(1)
}

fn not_started(m: &Messages, program: &str, error: &io::Error) -> Failure {
    let text = if error.kind() == io::ErrorKind::NotFound {
        m.run_not_found(program)
    } else {
        m.run_not_started(program)
    };
    Failure::Message {
        text,
        detail: Some(error.to_string()),
        exit: Exit::NotStarted,
    }
}

// ---------------------------------------------------------- what to give

/// Every variable `source` asks for, decrypted. Each entry is decrypted
/// once, however many variables come from it.
pub fn resolve(ctx: &Ctx, source: &SourceArgs) -> Result<Vec<Variable>, Failure> {
    let m = &ctx.m;
    let mut decrypted = Decrypted::new(ctx);
    let mut variables = Vec::new();
    let now = clock::now();

    let file = match &source.env_file {
        Some(file) => Some(file.clone()),
        None if source.with.is_empty() => Some(PathBuf::from(ENV_FILE)),
        None => None,
    };
    if let Some(file) = file {
        let bindings = read_env_file(ctx, &file, source.env_file.is_some())?;
        decrypted.prepare(bindings.iter().filter_map(|binding| match &binding.value {
            Value::Secret(reference) => Some(reference.path.clone()),
            _ => None,
        }))?;
        // A variable that is not text counts as not set.
        let mut scope = Scope::new(|name: &str| std::env::var(name).ok());
        for binding in &bindings {
            let at = m.at_line(&file.display().to_string(), binding.line);
            let made = match &binding.value {
                Value::Template(template) if template.is_reference() => template
                    .reference(&scope)
                    .map(|reference| Made::Entry(reference, entry_as_written(template))),
                Value::Template(template) => template
                    .value(&scope)
                    .map(|known| Made::Value(known, Some(template))),
                Value::Secret(reference) => {
                    Ok(Made::Entry(reference.clone(), reference.path.clone()))
                }
                Value::Plain(value) => Ok(Made::Value(
                    Known {
                        value: Zeroizing::new(value.clone()),
                        origin: Origin::File,
                    },
                    None,
                )),
            }
            .map_err(|error| expand_failure(m, &bindings, binding, &error, &at))?;
            let made = variable(ctx, &mut decrypted, &mut scope, binding, made, &at, now)?;
            variables.push(made);
        }
    }

    for path in &source.with {
        let store = decrypted.store()?;
        let single = store.contains(path);
        let entries = entries_at(store, path)?;
        decrypted.prepare(entries.iter().cloned())?;
        for entry in entries {
            let text = decrypted.text(&entry)?;
            let secret = Secret::parse(&text);
            match secret.env() {
                Some(name) if dev::is_variable_name(name) => variables.push(Variable {
                    name: name.to_string(),
                    value: Zeroizing::new(secret.password.clone()),
                    content: None,
                    source: Some(Reference::password_of(&entry)),
                    template: None,
                }),
                Some(name) => return Err(Failure::Usage(m.bad_variable_in(&entry, name))),
                None if single => {
                    return Err(Failure::with_detail(
                        m.no_env_line(&entry),
                        m.no_env_line_hint(&dev::variable_for(&entry)),
                    ));
                }
                None => ctx
                    .err
                    .line(Line::mark("·").dim(m.skipped_without_env(&entry))),
            }
        }
    }

    let mut seen = HashSet::new();
    if let Some(twice) = variables.iter().find(|v| !seen.insert(v.name.as_str())) {
        return Err(Failure::Usage(m.variable_twice(&twice.name)));
    }
    // A key file may hold any byte; a variable ends at the first NUL.
    if let Some(cut) = variables
        .iter()
        .find(|v| v.file().is_none() && v.value.contains('\0'))
    {
        return Err(Failure::message(m.variable_with_nul(&cut.name)));
    }
    Ok(variables)
}

/// The bindings of the file. Without `--env-file`, a missing
/// `.env.chjave` means "nothing was said", and gets its own explanation.
fn read_env_file(ctx: &Ctx, file: &Path, named: bool) -> Result<Vec<Binding>, Failure> {
    let m = &ctx.m;
    let text = fs::read_to_string(file).map_err(|error| {
        if !named && error.kind() == io::ErrorKind::NotFound {
            Failure::with_detail(m.run_nothing(), m.run_nothing_hint())
        } else {
            Failure::with_detail(
                m.env_file_unreadable(&file.display().to_string()),
                error.to_string(),
            )
        }
    })?;
    dev::parse_env_file(&text).map_err(|error| env_file_failure(m, file, &error))
}

fn env_file_failure(m: &Messages, file: &Path, error: &EnvFileError) -> Failure {
    let text = match &error.problem {
        EnvFileProblem::NoEquals => m.env_line_no_equals(),
        EnvFileProblem::BadName(name) => m.bad_variable_name(name),
        EnvFileProblem::Duplicate(name) => m.variable_twice(name),
        EnvFileProblem::Unclosed(name) => m.env_line_unclosed(name),
        EnvFileProblem::BadReference { name, problem } => match problem {
            ReferenceProblem::BadPath => m.reference_bad_path(name),
            ReferenceProblem::UnknownPart(part) => m.reference_unknown_part(name, part),
            ReferenceProblem::UnknownOption(option) => m.reference_unknown_option(name, option),
            ReferenceProblem::BadFileName(file) => m.reference_bad_file(name, file),
        },
        EnvFileProblem::BadVariable {
            name,
            variable,
            problem,
        } => m.variable_problem(name, variable, *problem),
    };
    Failure::Message {
        text,
        detail: Some(m.at_line(&file.display().to_string(), error.line)),
        exit: Exit::Usage,
    }
}

/// Why a value made of others could not be. Names variables, never what
/// they hold.
fn expand_failure(
    m: &Messages,
    bindings: &[Binding],
    binding: &Binding,
    error: &ExpandError,
    at: &str,
) -> Failure {
    let name = &binding.name;
    let text = match error {
        ExpandError::Missing(missing) => {
            // Two lines that wait for each other end here too: a line only
            // sees the ones above it.
            match bindings
                .iter()
                .find(|other| other.name == *missing && other.line > binding.line)
            {
                Some(below) => m.variable_below(name, missing, below.line),
                None => m.variable_missing(name, missing),
            }
        }
        ExpandError::KeyFile(file) => m.variable_key_file(name, file),
        ExpandError::SecretInName(secret) => m.variable_secret_in_name(name, secret),
        ExpandError::TooLong => m.variable_too_long(name),
        // The path it makes is not shown: it comes from the environment.
        ExpandError::BadReference(_) => m.reference_bad_path(name),
    };
    Failure::Message {
        text,
        detail: Some(at.to_string()),
        exit: Exit::Usage,
    }
}

/// `mindlet/${STAGE}/stripe`: the entry as the file writes it, for a
/// message. What the environment holds is never repeated.
fn entry_as_written(template: &Template) -> String {
    let written = template.written.trim_start_matches(SCHEME);
    written
        .split(['?', '#'])
        .next()
        .unwrap_or(written)
        .to_string()
}

/// What a line stands for, once its variables are known.
enum Made<'a> {
    /// An entry to decrypt, and its name as the file writes it.
    Entry(Reference, String),
    Value(Known, Option<&'a Template>),
}

/// The variable of a line, decrypted if needed, and noted in `scope` for
/// the lines under it.
fn variable<E: Fn(&str) -> Option<String>>(
    ctx: &Ctx,
    decrypted: &mut Decrypted,
    scope: &mut Scope<E>,
    binding: &Binding,
    made: Made,
    at: &str,
    now: u64,
) -> Result<Variable, Failure> {
    let m = &ctx.m;
    let name = binding.name.clone();
    let (reference, written) = match made {
        Made::Entry(reference, written) => (reference, written),
        Made::Value(known, template) => {
            scope.set(&name, known.clone());
            return Ok(Variable {
                name,
                value: known.value,
                content: None,
                source: None,
                template: template
                    .filter(|_| known.origin > Origin::File)
                    .map(|template| template.written.clone()),
            });
        }
    };
    let text = match decrypted.text(&reference.path) {
        Err(Failure::Core(chjave_core::Error::EntryNotFound { .. })) => {
            return Err(Failure::Message {
                text: m.reference_no_entry(&name, &written),
                detail: Some(at.to_string()),
                exit: Exit::NotFound,
            });
        }
        other => other?,
    };
    let value = reference.value(&text, now)?.ok_or_else(|| {
        Failure::with_detail(
            m.reference_empty(&name, &written, reference.part.name()),
            at,
        )
    })?;
    let is_whole_file = reference.file.is_some() && reference.part == Part::All;
    let content = if is_whole_file {
        Some(decrypted.bytes(&reference.path)?)
    } else {
        None
    };
    if reference.file.is_some() {
        scope.set_key_file(&name);
    } else {
        scope.set(
            &name,
            Known {
                value: value.clone(),
                origin: Origin::Store,
            },
        );
    }
    Ok(Variable {
        name,
        value,
        content,
        source: Some(reference),
        template: None,
    })
}

/// `path` itself if it is an entry, else every entry of the folder.
fn entries_at(store: &Store, path: &str) -> Result<Vec<String>, Failure> {
    if store.contains(path) {
        return Ok(vec![path.to_string()]);
    }
    let prefix = format!("{}/", path.trim_end_matches('/'));
    let entries: Vec<String> = store
        .entries()?
        .into_iter()
        .map(|entry| entry.path)
        .filter(|entry| entry.starts_with(&prefix))
        .collect();
    if entries.is_empty() {
        return Err(chjave_core::Error::EntryNotFound {
            path: path.to_string(),
        }
        .into());
    }
    Ok(entries)
}

fn last_part(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

/// The store, opened only if a secret is needed, and what was already
/// decrypted from it.
struct Decrypted<'a> {
    ctx: &'a Ctx,
    store: Option<Store>,
    contents: HashMap<String, Zeroizing<Vec<u8>>>,
}

impl<'a> Decrypted<'a> {
    fn new(ctx: &'a Ctx) -> Self {
        Self {
            ctx,
            store: None,
            contents: HashMap::new(),
        }
    }

    fn store(&mut self) -> Result<&Store, Failure> {
        if self.store.is_none() {
            self.store = Some(self.ctx.store()?);
        }
        Ok(self.store.as_ref().expect("opened above"))
    }

    /// Decrypts these entries side by side: twenty secrets then take the time
    /// of a few. One that cannot be read is left for its own line of the file
    /// to say so.
    fn prepare(&mut self, paths: impl Iterator<Item = String>) -> Result<(), Failure> {
        let mut paths: Vec<String> = paths
            .filter(|path| !self.contents.contains_key(path))
            .collect();
        paths.sort();
        paths.dedup();
        if paths.len() < 2 {
            return Ok(());
        }
        let names: Vec<&str> = paths.iter().map(String::as_str).collect();
        let read = self.store()?.read_all(&names)?;
        let read = names
            .iter()
            .zip(read)
            .filter_map(|(path, content)| Some((path.to_string(), content.ok()?)));
        self.keep(read.collect());
        Ok(())
    }

    fn bytes(&mut self, path: &str) -> Result<Zeroizing<Vec<u8>>, Failure> {
        if !self.contents.contains_key(path) {
            let content = self.store()?.read_bytes(path)?;
            self.keep(vec![(path.to_string(), content)]);
        }
        Ok(self.contents[path].clone())
    }

    fn text(&mut self, path: &str) -> Result<Zeroizing<String>, Failure> {
        let content = self.bytes(path)?;
        Ok(Zeroizing::new(
            String::from_utf8_lossy(&content).into_owned(),
        ))
    }

    fn keep(&mut self, read: Vec<(String, Zeroizing<Vec<u8>>)>) {
        // What the app lists as secrets for developers comes from here.
        change_usage(|usage| {
            for (path, content) in &read {
                usage.learn(path, &Secret::parse(&String::from_utf8_lossy(content)));
            }
        });
        self.contents.extend(read);
    }
}

// ------------------------------------------------------------ key files

/// A folder in the temporary folder that only its owner can open. It and
/// everything in it are removed when it is dropped.
struct PrivateFolder {
    path: Option<PathBuf>,
}

impl PrivateFolder {
    fn create() -> io::Result<Self> {
        let mut random = [0u8; 8];
        getrandom(&mut random)?;
        let name: String = random.iter().map(|byte| format!("{byte:02x}")).collect();
        let path = std::env::temp_dir().join(format!("chjave-run-{name}"));
        let mut builder = fs::DirBuilder::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            builder.mode(0o700);
        }
        builder.create(&path)?;
        Ok(Self { path: Some(path) })
    }

    #[cfg(not(unix))]
    fn none() -> Self {
        Self { path: None }
    }

    /// Writes `content` as `<folder>/<variable>/<name>`, readable by its
    /// owner only, and gives its path. One folder per variable: two key
    /// files can have the same name.
    fn write(&self, variable: &str, name: &str, content: &[u8]) -> io::Result<PathBuf> {
        let folder = self
            .path
            .as_ref()
            .ok_or_else(|| io::Error::other("no folder"))?
            .join(variable);
        fs::create_dir(&folder)?;
        let file = folder.join(name);
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        io::Write::write_all(&mut options.open(&file)?, content)?;
        Ok(file)
    }
}

impl Drop for PrivateFolder {
    fn drop(&mut self) {
        if let Some(path) = &self.path {
            let _ = fs::remove_dir_all(path);
        }
    }
}

/// Random bytes from the system, for a name nobody can guess.
fn getrandom(bytes: &mut [u8]) -> io::Result<()> {
    io::Read::read_exact(&mut fs::File::open("/dev/urandom")?, bytes)
}

/// From the first key file on, Chjave must outlive the program to remove
/// them. ctrl-c reaches the program directly (same group of processes):
/// Chjave lets it decide. A `kill` sent to Chjave alone is passed on. What
/// comes before the program started is kept for it.
#[cfg(unix)]
mod signals {
    use std::sync::atomic::{AtomicI32, Ordering};

    static CHILD: AtomicI32 = AtomicI32::new(0);
    static ASKED: AtomicI32 = AtomicI32::new(0);

    /// Sent to every program of the terminal.
    const SHARED: [libc::c_int; 2] = [libc::SIGINT, libc::SIGQUIT];
    /// Sent to Chjave alone. Each of them would otherwise end it.
    const ALONE: [libc::c_int; 5] = [
        libc::SIGTERM,
        libc::SIGHUP,
        libc::SIGUSR1,
        libc::SIGUSR2,
        libc::SIGALRM,
    ];

    extern "C" fn pass_on(signal: libc::c_int) {
        let child = CHILD.load(Ordering::SeqCst);
        if child > 0 {
            // `kill` is safe to call from a signal handler.
            unsafe { libc::kill(child, signal) };
        } else {
            ASKED.store(signal, Ordering::SeqCst);
        }
    }

    extern "C" fn leave_to_the_program(signal: libc::c_int) {
        if CHILD.load(Ordering::SeqCst) == 0 {
            ASKED.store(signal, Ordering::SeqCst);
        }
    }

    /// Handlers, not SIG_IGN: the program gets the default ones when it
    /// starts.
    pub fn listen() {
        let handle = |signals: &[libc::c_int], function: extern "C" fn(libc::c_int)| {
            for signal in signals {
                // SAFETY: both handlers only read and write atomics, and call
                // `kill`.
                unsafe { libc::signal(*signal, function as libc::sighandler_t) };
            }
        };
        handle(&SHARED, leave_to_the_program);
        handle(&ALONE, pass_on);
    }

    /// The signal that came before the program started.
    pub fn asked() -> Option<i32> {
        Some(ASKED.load(Ordering::SeqCst)).filter(|signal| *signal != 0)
    }

    pub fn forward_to(child: u32) {
        CHILD.store(child as i32, Ordering::SeqCst);
        // Between the last look and the start of the program.
        if let Some(signal) = asked() {
            unsafe { libc::kill(child as i32, signal) };
        }
    }
}

#[cfg(not(unix))]
mod signals {
    pub fn listen() {}
    pub fn asked() -> Option<i32> {
        None
    }
    pub fn forward_to(_: u32) {}
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_file_is_private_and_removed() {
        let folder = PrivateFolder::create().unwrap();
        let root = folder.path.clone().unwrap();
        let file = folder
            .write("APPLE_KEY", "AuthKey.p8", b"-----BEGIN")
            .unwrap();
        assert_eq!(fs::read_to_string(&file).unwrap(), "-----BEGIN");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = |path: &Path| fs::metadata(path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode(&root), 0o700);
            assert_eq!(mode(&file), 0o600);
        }
        drop(folder);
        assert!(!root.exists());
    }

    #[test]
    fn a_signal_is_counted_as_shells_do() {
        #[cfg(unix)]
        {
            use std::os::unix::process::ExitStatusExt;
            assert_eq!(exit_code(process::ExitStatus::from_raw(2)), 130);
            assert_eq!(exit_code(process::ExitStatus::from_raw(3 << 8)), 3);
        }
    }
}

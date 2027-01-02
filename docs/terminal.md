# The terminal

`chjave` works on the same store as the apps and as `pass`.

## Install it

From the Mac app: *Settings › Terminal & browser*. Without the app, on a Mac or on Linux:

```bash
cargo install --git https://github.com/mindlet-org/chjave chjave-cli
```

## Every day

```bash
chjave                                 # search, then ↵ copies the password
chjave show home/bank                  # an entry, password masked
chjave otp home/bank -c                # copy its 2FA code
chjave recovery use home/bank -c       # copy a recovery code, and cross it out
chjave add                             # create an entry, step by step
chjave gen --length 32 --no-symbols    # a password, stored nowhere
chjave sync                            # send and receive the changes
```

| | |
| --- | --- |
| **Read** | `show`, `otp`, `recovery`, `ls` |
| **Write** | `add`, `gen`, `edit`, `mv`, `rm` |
| **History** | `log`, `restore` |
| **Files** | `file ls`, `file add`, `file get`, `file rm` |
| **Develop** | `run`, `env`, `hook`: see [Secrets for developers](dev-secrets.md) |
| **Share** | `share`, `space`: see [Spaces](spaces.md) |
| **Sync** | `sync`, `status` |
| **Set up** | `init`, `doctor`, `browser`, `mcp`, `completion` |

`chjave <command> --help` gives examples for each. `chjave doctor` checks what Chjave depends
on, and says how to repair it.

## Recovery codes

A site gives them for the day the phone that makes the 2FA codes is lost. Give them as they
come, the numbers and the sentences around them included:

```bash
chjave recovery add home/bank                 # paste them, then ↵ twice
chjave recovery add home/bank < codes.txt     # or the file the site gives
chjave recovery ls home/bank                  # those left, and those used
chjave recovery use home/bank                 # the next one, crossed out
chjave recovery undo home/bank 3              # the third was not used after all
chjave recovery add home/bank --replace       # a new set: the old one no longer works
```

In the entry, each one is a line that `pass` shows as it is:

```
recovery code: 1234-5678
recovery code used 2027-01-02: 8765-4321
```

## In a script

`--json` prints JSON, `--no-input` never asks a question, and the exit code says what
happened: `chjave help codes` lists them.

## Completion

`Tab` completes the commands and their options, and finds entries by their letters: `gthb`
gives `home/github`, the most used first, with their 2FA code, variable and expiry beside
them. One line, in the file of your shell:

```bash
eval "$(chjave completion zsh)"      # ~/.zshrc, after compinit
eval "$(chjave completion bash)"     # ~/.bashrc, or ~/.bash_profile on a Mac
chjave completion fish | source      # ~/.config/fish/config.fish
```

The bash of macOS (3.2) is enough. In zsh, it can also be written once in a folder of your
`$fpath`: `chjave completion zsh > ~/.zfunc/_chjave`.

//! What `chjave recovery` says, and what the other commands say about
//! recovery codes.

use chjave_core::dev::{Day, quote};

use super::Messages;
use crate::lang::Lang;

impl Messages {
    pub(super) fn recovery_about(&self) -> &'static str {
        self.pick(
            "Keep the recovery codes of a site, and cross out those that were used.",
            "Garder les codes de secours d'un site, et rayer ceux qui ont servi.",
        )
    }

    pub(super) fn recovery_examples(&self) -> Vec<(&'static str, &'static str)> {
        vec![
            (
                "chjave recovery add mindlet/github",
                self.pick(
                    "paste them all, as the site shows them",
                    "les coller tous, comme le site les montre",
                ),
            ),
            (
                "chjave recovery add mindlet/github < codes.txt",
                self.pick("from the file it gives", "depuis le fichier qu'il donne"),
            ),
            (
                "chjave recovery ls mindlet/github",
                self.pick(
                    "those left, and those used",
                    "ceux qui restent, ceux qui ont servi",
                ),
            ),
            (
                "chjave recovery use mindlet/github -c",
                self.pick(
                    "copy the next one and cross it out",
                    "copier le prochain et le rayer",
                ),
            ),
            (
                "chjave recovery undo mindlet/github 3",
                self.pick(
                    "the third was not used after all",
                    "le troisième n'a pas servi, finalement",
                ),
            ),
            (
                "chjave recovery add mindlet/github --replace",
                self.pick(
                    "a new set, in place of the old one",
                    "une nouvelle série, à la place de l'ancienne",
                ),
            ),
        ]
    }

    pub(super) fn recovery_option(&self, argument: &str) -> &'static str {
        match argument {
            "action" => self.pick("ls, add, use, undo or rm", "ls, add, use, undo ou rm"),
            "path" => self.pick("the entry of the account", "l'entrée du compte"),
            "number" => self.pick(
                "use, undo, rm: which code, as ls counts them",
                "use, undo, rm : quel code, comme ls les compte",
            ),
            "reveal" => self.pick("ls: show them in clear", "ls : les afficher en clair"),
            "replace" => self.pick(
                "add: take the place of the codes that are there",
                "add : prendre la place des codes déjà là",
            ),
            "clip" => self.pick(
                "use: copy instead of printing",
                "use : copier au lieu d'afficher",
            ),
            "used" => self.pick(
                "rm: all those that were used",
                "rm : tous ceux qui ont servi",
            ),
            "all" => self.pick("rm: all of them", "rm : tous"),
            "yes" => self.pick(
                "rm: do not ask to confirm (for scripts)",
                "rm : ne pas demander de confirmer (pour les scripts)",
            ),
            _ => "",
        }
    }

    pub fn label_recovery(&self) -> &'static str {
        self.pick("recovery", "secours")
    }

    pub fn recovery_codes(&self) -> &'static str {
        self.pick("recovery codes", "codes de secours")
    }

    /// "1 recovery code", "8 recovery codes".
    pub fn recovery_count(&self, n: usize) -> String {
        self.count(
            n,
            ("recovery code", "recovery codes"),
            ("code de secours", "codes de secours"),
        )
    }

    /// "7 of 8 codes left".
    pub fn recovery_left(&self, left: usize, total: usize) -> String {
        match self.lang {
            Lang::En => format!("{left} of {total} codes left"),
            Lang::Fr => format!(
                "{} sur {total}",
                self.count(left, ("", ""), ("code restant", "codes restants"))
            ),
        }
    }

    pub fn recovery_used_on(&self, day: Day) -> String {
        match self.lang {
            Lang::En => format!("used on {day}"),
            Lang::Fr => format!("utilisé le {day}"),
        }
    }

    pub fn recovery_none(&self, path: &str) -> String {
        match self.lang {
            Lang::En => format!("{path} has no recovery codes."),
            Lang::Fr => format!("{path} n'a pas de codes de secours."),
        }
    }

    pub fn recovery_to_add(&self) -> &'static str {
        self.pick("To add them: ", "Pour les ajouter : ")
    }

    pub fn recovery_paste(&self) -> &'static str {
        self.pick(
            "paste all the codes, as the site shows them",
            "colle tous les codes, comme le site les montre",
        )
    }

    pub fn recovery_found(&self, n: usize) -> String {
        match self.lang {
            Lang::En => format!("{} found", self.count(n, ("code", "codes"), ("", ""))),
            Lang::Fr => self.count(n, ("", ""), ("code trouvé", "codes trouvés")),
        }
    }

    pub fn recovery_found_none(&self) -> &'static str {
        self.pick(
            "There is no code in what you gave: nothing was changed.",
            "Aucun code dans ce que tu as donné : rien n'a été modifié.",
        )
    }

    pub fn recovery_all_there(&self, path: &str) -> String {
        match self.lang {
            Lang::En => format!("{path} has these codes already: nothing to add."),
            Lang::Fr => format!("{path} a déjà ces codes : rien à ajouter."),
        }
    }

    pub fn recovery_added(&self, n: usize, path: &str) -> String {
        let codes = self.recovery_count(n);
        match (self.lang, n) {
            (Lang::En, _) => format!("{codes} added to {path}"),
            (Lang::Fr, 1) => format!("{codes} ajouté à {path}"),
            (Lang::Fr, _) => format!("{codes} ajoutés à {path}"),
        }
    }

    /// Why there are two sets now, and maybe one too many.
    pub fn recovery_new_set(&self) -> &'static str {
        self.pick(
            "If the site made a new set, the codes from before no longer work.",
            "Si le site a fait une nouvelle série, les codes d'avant ne marchent plus.",
        )
    }

    pub fn recovery_copied(&self, number: usize, path: &str) -> String {
        match self.lang {
            Lang::En => format!("recovery code {number} for {path} copied"),
            Lang::Fr => format!("code de secours {number} de {path} copié"),
        }
    }

    pub fn recovery_marked(&self) -> &'static str {
        self.pick("crossed out", "rayé de la liste")
    }

    pub fn recovery_already_used(&self, number: usize, day: Day) -> String {
        match self.lang {
            Lang::En => format!("Code {number} was used on {day}: the site will refuse it."),
            Lang::Fr => format!("Le code {number} a servi le {day} : le site le refusera."),
        }
    }

    pub fn recovery_was_not_used(&self, number: usize) -> String {
        match self.lang {
            Lang::En => format!("Code {number} was not crossed out."),
            Lang::Fr => format!("Le code {number} n'était pas rayé."),
        }
    }

    pub fn recovery_good_again(&self, number: usize) -> String {
        match self.lang {
            Lang::En => format!("code {number} is good again"),
            Lang::Fr => format!("le code {number} est de nouveau bon"),
        }
    }

    pub fn recovery_no_such(&self, number: u32, total: usize) -> String {
        let codes = self.recovery_count(total);
        match self.lang {
            Lang::En => format!("There is no code {number}: this entry has {codes}."),
            Lang::Fr => format!("Il n'y a pas de code {number} : cette entrée a {codes}."),
        }
    }

    pub fn recovery_all_used(&self, path: &str) -> String {
        match self.lang {
            Lang::En => format!("All the recovery codes of {path} were used."),
            Lang::Fr => format!("Tous les codes de secours de {path} ont servi."),
        }
    }

    pub fn recovery_ask_the_site(&self) -> &'static str {
        self.pick(
            "The site can make a new set, in its security settings.",
            "Le site peut en faire une nouvelle série, dans ses réglages de sécurité.",
        )
    }

    pub fn recovery_removed(&self, n: usize, path: &str) -> String {
        let codes = self.recovery_count(n);
        match (self.lang, n) {
            (Lang::En, _) => format!("{codes} taken off {path}"),
            (Lang::Fr, 1) => format!("{codes} retiré de {path}"),
            (Lang::Fr, _) => format!("{codes} retirés de {path}"),
        }
    }

    pub fn recovery_say_which(&self) -> &'static str {
        self.pick(
            "Say which codes: a number, --used or --all.",
            "Dis quels codes : un numéro, --used ou --all.",
        )
    }

    pub fn recovery_takes_an_entry(&self, verb: &str) -> String {
        match self.lang {
            Lang::En => format!("chjave {verb} takes an entry, and nothing else."),
            Lang::Fr => format!("chjave {verb} prend une entrée, et rien d'autre."),
        }
    }

    pub fn recovery_stdin_is_terminal(&self, path: &str) -> String {
        let path = quote(path);
        match self.lang {
            Lang::En => {
                format!("Give the codes through a file: chjave recovery add {path} < codes.txt")
            }
            Lang::Fr => {
                format!("Donne les codes par un fichier : chjave recovery add {path} < codes.txt")
            }
        }
    }
}

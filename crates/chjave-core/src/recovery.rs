//! Recovery codes: what a site gives to get back in, the day the phone that
//! makes the two-factor codes is lost.
//!
//! Most sites give five to sixteen of them at once, each good for a single
//! sign-in, and a new set cancels the one before. Some give only one, or a
//! phrase of a dozen words. So each has its own line, and one that was used
//! stays there, with the day:
//!
//! ```text
//! recovery code: 100200301
//! recovery code used 2027-01-02: 400500602
//! ```
//!
//! `pass` shows them as lines of notes: nothing breaks.

use std::collections::HashSet;
use std::fmt;

use zeroize::Zeroize;

use crate::dev::Day;

const LINE: &str = "recovery code";
const USED: &str = " used ";

/// One code, as the site wrote it.
#[derive(Clone, PartialEq, Eq, Zeroize)]
pub struct RecoveryCode {
    pub code: String,
    /// The day it was used. A site takes each code once.
    #[zeroize(skip)]
    pub used: Option<Day>,
}

impl RecoveryCode {
    /// A code that was never used.
    pub fn new(code: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            used: None,
        }
    }

    /// The code a line of an entry holds: `key` is what comes before its
    /// first ":", in lower case. None for a line about something else, or
    /// with a day that is not one: it stays in the notes, as written.
    pub(crate) fn from_line(key: &str, value: &str) -> Option<Self> {
        let used = match key.strip_prefix(LINE)? {
            "" => None,
            rest => Some(Day::parse(rest.strip_prefix(USED)?)?),
        };
        Some(Self {
            code: value.to_string(),
            used,
        })
    }

    /// What comes before the code on its line.
    pub(crate) fn label(&self) -> String {
        match self.used {
            None => format!("{LINE}: "),
            Some(day) => format!("{LINE}{USED}{day}: "),
        }
    }

    /// Whether both are the same code: "1234 5678" is "12345678".
    fn is(&self, other: &Self) -> bool {
        let signs = |code: &Self| {
            let code: Vec<char> = code.code.chars().filter(|c| c.is_alphanumeric()).collect();
            code
        };
        self.code == other.code || (!signs(self).is_empty() && signs(self) == signs(other))
    }
}

/// Never prints the code, even in a debug log.
impl fmt::Debug for RecoveryCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("RecoveryCode")
            .field("code", &"<hidden>")
            .field("used", &self.used)
            .finish()
    }
}

fn find<'a>(codes: &'a [RecoveryCode], code: &RecoveryCode) -> Option<&'a RecoveryCode> {
    codes.iter().find(|known| known.is(code))
}

/// How many were not used yet.
pub fn left(codes: &[RecoveryCode]) -> usize {
    codes.iter().filter(|code| code.used.is_none()).count()
}

/// Adds the codes `text` holds, except those already there. Gives how many
/// were added.
pub fn add(codes: &mut Vec<RecoveryCode>, text: &str) -> usize {
    let before = codes.len();
    for code in read(text).into_iter().map(RecoveryCode::new) {
        if find(codes, &code).is_none() {
            codes.push(code);
        }
    }
    codes.len() - before
}

/// Marks a code as used on a day, or as good again. False when it is not
/// among them, or was so already.
pub fn mark(codes: &mut [RecoveryCode], code: &str, used: Option<Day>) -> bool {
    let wanted = RecoveryCode::new(code);
    match codes.iter_mut().find(|known| known.is(&wanted)) {
        // The day it was first used is the true one.
        Some(known) if known.used.is_some() != used.is_some() => {
            known.used = used;
            true
        }
        _ => false,
    }
}

/// A code used on one side is used: a site does not take it back.
pub fn keep_used(codes: &mut [RecoveryCode], others: &[RecoveryCode]) {
    for code in codes.iter_mut().filter(|code| code.used.is_none()) {
        code.used = find(others, code).and_then(|other| other.used);
    }
}

/// The codes `now`, with what a person changed in a form from `opened` to
/// `edited`. One that another device used or added meanwhile stays so.
pub(crate) fn with_changes(
    now: &[RecoveryCode],
    opened: &[RecoveryCode],
    edited: &[RecoveryCode],
) -> Vec<RecoveryCode> {
    let was_removed =
        |code: &RecoveryCode| find(opened, code).is_some() && find(edited, code).is_none();
    let mut codes: Vec<RecoveryCode> = now
        .iter()
        .filter(|code| !was_removed(code))
        .map(|code| match (find(opened, code), find(edited, code)) {
            (Some(before), Some(after)) if before.used != after.used => after.clone(),
            _ => code.clone(),
        })
        .collect();
    for code in edited {
        if find(opened, code).is_none() && find(&codes, code).is_none() {
            codes.push(code.clone());
        }
    }
    codes
}

// ------------------------------------------------------- what sites give

/// How many words a recovery phrase has (BIP 39).
const PHRASE: [usize; 5] = [12, 15, 18, 21, 24];
/// Shorter, it is a number in a list, not a code.
const SHORTEST: usize = 4;
/// From this length on, what a space separates is another code; under it,
/// another part of the same one: "1234 5678".
const WHOLE: usize = 6;

/// The codes of a text, as copied from the page of a site or from the file
/// it gives: one per line, in columns, numbered or not, among sentences.
/// Or a phrase, in one line or word by word.
///
/// Sites agree on no format, so this is a guess: show what it found before
/// it is kept. When nothing looks like a code, each line is one.
pub fn read(text: &str) -> Vec<String> {
    let lines: Vec<Vec<&str>> = text
        .split(['\n', '\r'])
        .map(|line| line.split(is_gap).filter(|word| !word.is_empty()).collect())
        .filter(|words: &Vec<&str>| !words.is_empty())
        .collect();
    if let Some(phrase) = read_phrase(&lines) {
        return vec![phrase];
    }

    let mut found: Vec<Found> = Vec::new();
    for line in text.split(['\n', '\r']) {
        read_line(line, &mut found);
    }
    let shapes: Vec<Vec<char>> = found
        .iter()
        .filter(|found| found.is_sure)
        .map(|found| shape(&found.code))
        .collect();
    let mut codes: Vec<String> = if shapes.is_empty() {
        // Nothing but words: what was typed, line by line.
        lines
            .iter()
            .map(|words| value_of(without_mark(words)).join(" "))
            .filter(|line| !line.is_empty() && !line.ends_with(':'))
            .collect()
    } else {
        // A code may have letters alone, as a title does: its shape tells.
        found
            .into_iter()
            .filter(|found| found.is_sure || shapes.contains(&shape(&found.code)))
            .map(|found| found.code)
            .collect()
    };
    let mut seen = HashSet::new();
    codes.retain(|code| seen.insert(code.clone()));
    codes
}

struct Found {
    code: String,
    /// It has a digit, which a title has not.
    is_sure: bool,
}

/// A space, or a sign that does not show and would end up in the entry.
fn is_gap(c: char) -> bool {
    c.is_whitespace() || c.is_control() || matches!(c, '\u{200b}' | '\u{feff}')
}

/// A phrase, each word on its own line or all on one, numbered or not.
fn read_phrase(lines: &[Vec<&str>]) -> Option<String> {
    let words: Vec<&str> = lines
        .iter()
        .flatten()
        .copied()
        .filter(|word| !is_mark(word))
        .collect();
    let is_word = |word: &&str| word.chars().all(|c| c.is_alphabetic() && c.is_lowercase());
    (PHRASE.contains(&words.len()) && words.iter().all(is_word)).then(|| words.join(" "))
}

fn read_line(line: &str, found: &mut Vec<Found>) {
    let words: Vec<&str> = line.split(is_gap).filter(|word| !word.is_empty()).collect();
    let value = value_of(without_mark(&words));
    // "Your code: 1234-5678" holds one code, "Made on: Jan 2, 2027" none.
    if value.len() < without_mark(&words).len() {
        let value = value.join(" ");
        if !value.contains([',', ';']) {
            read_cell(&value, found);
        }
        return;
    }
    // A tab, two spaces or a comma: columns.
    let line = line.replace('\u{a0}', " ");
    for part in line.split(['\t', ',', ';', '|']) {
        for cell in part.split("  ") {
            read_cell(cell, found);
        }
    }
}

/// What a column holds: one code, several with a space in between, or words.
fn read_cell(cell: &str, found: &mut Vec<Found>) {
    let words: Vec<&str> = cell
        .split(is_gap)
        .map(|word| word.trim_matches(['"', '\'', '`', '“', '”', '«', '»', '[', ']']))
        .filter(|word| !word.is_empty())
        .collect();
    let words = without_mark(&words);
    let Some(first) = words.first() else { return };
    let length = |word: &str| word.chars().count();
    let has_digit = |word: &&&str| word.chars().any(|c| c.is_ascii_digit());
    // An address, a link, the end of a sentence.
    let is_text =
        |word: &&str| word.contains(['@', '(', ')', ':', '!', '?']) || word.ends_with('.');
    if words.iter().any(is_text) || words.iter().map(|word| length(word)).sum::<usize>() < SHORTEST
    {
        return;
    }
    let digits = words.iter().filter(has_digit).count();
    if digits == words.len() && words.iter().all(|word| length(word) >= WHOLE) {
        found.extend(words.iter().map(|word| Found {
            code: word.to_string(),
            is_sure: true,
        }));
        return;
    }
    // "f3a9 bcde": a part may have no digit, when all have the same length.
    let is_even = words.iter().all(|word| length(word) == length(first));
    let is_sure = digits == words.len() || (digits > 0 && is_even);
    if is_sure || words.len() == 1 {
        found.push(Found {
            code: words.join(" "),
            is_sure,
        });
    }
}

/// "1.", "12)", "-", "•", "[ ]": what a list puts before its lines.
fn is_mark(word: &str) -> bool {
    let number = word.strip_suffix(['.', ')', ':']).unwrap_or_default();
    let is_number = matches!(number.len(), 1..=2) && number.bytes().all(|b| b.is_ascii_digit());
    is_number || word.chars().all(|c| !c.is_alphanumeric())
}

fn without_mark<'a, 'b>(words: &'a [&'b str]) -> &'a [&'b str] {
    let marks = words.iter().take_while(|word| is_mark(word)).count();
    &words[marks..]
}

/// What follows a title on its line: "Recovery code: 1234-5678".
fn value_of<'a, 'b>(words: &'a [&'b str]) -> &'a [&'b str] {
    let title = words.iter().rposition(|word| word.ends_with(':'));
    match title {
        Some(title) if title + 1 < words.len() => &words[title + 1..],
        _ => words,
    }
}

/// Two codes of a set have the same length, and the same signs at the same
/// places.
fn shape(code: &str) -> Vec<char> {
    code.chars()
        .map(|c| if c.is_alphanumeric() { 'x' } else { c })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn day(text: &str) -> Option<Day> {
        Day::parse(text)
    }

    fn codes(text: &str) -> Vec<RecoveryCode> {
        text.split(' ')
            .map(|word| match word.strip_suffix('*') {
                Some(code) => RecoveryCode {
                    code: code.to_string(),
                    used: day("2027-01-02"),
                },
                None => RecoveryCode::new(word),
            })
            .collect()
    }

    #[test]
    fn one_per_line() {
        // Cloudflare.
        assert_eq!(
            read("100200301\n400500602\n\n012345678\n"),
            ["100200301", "400500602", "012345678"]
        );
        // GitHub, its `github-recovery-codes.txt`: some have no digit.
        assert_eq!(
            read("1a2b3-c4d5e\r\nabcde-fghij\r\n9f8e7-d6c5b\r\n"),
            ["1a2b3-c4d5e", "abcde-fghij", "9f8e7-d6c5b"]
        );
    }

    #[test]
    fn numbered_in_columns_among_sentences() {
        // Google, its `backup-codes.txt`.
        let text = "SAVE YOUR BACKUP CODES\n\
            Keep these backup codes somewhere safe but accessible.\n\n\
            \u{20}1. 1234 5678\t\t 6. 0987 6543\n\
            \u{20}2. 2345 6789\t\t 7. 9876 5432\n\
            10. 3456 7890\n\n\
            (ada@example.com)\n\n\
            * You can only use each backup code once.\n\
            * Need more? Visit https://g.co/2sv\n\
            * These codes were generated on: Jan 2, 2027\n";
        assert_eq!(
            read(text),
            [
                "1234 5678",
                "0987 6543",
                "2345 6789",
                "9876 5432",
                "3456 7890"
            ]
        );
    }

    #[test]
    fn a_list_with_a_title() {
        let text = "These are your Discord backup codes for account ada, keep them safe!\n\n\
            * k3f9-x2ab\n* 77aa-pqrs\n* abcd-efgh\n";
        assert_eq!(read(text), ["k3f9-x2ab", "77aa-pqrs", "abcd-efgh"]);
        assert_eq!(
            read("Backup codes\n- [ ] aaaa1111\n- [ ] bbbb2222"),
            ["aaaa1111", "bbbb2222"]
        );
        assert_eq!(
            read("1) f3a9 bcde\n2) 1234 5678"),
            ["f3a9 bcde", "1234 5678"]
        );
    }

    #[test]
    fn all_on_one_line() {
        assert_eq!(read("100200301 400500602"), ["100200301", "400500602"]);
        assert_eq!(
            read("aaaa1111, bbbb2222,cccc3333"),
            ["aaaa1111", "bbbb2222", "cccc3333"]
        );
        assert_eq!(
            read("[\"aaaa1111\", \"bbbb2222\"]"),
            ["aaaa1111", "bbbb2222"]
        );
    }

    #[test]
    fn a_single_one() {
        let apple = "ABCD-1234-EFGH-5678-IJKL-9012-MNOP";
        assert_eq!(read(apple), [apple]);
        assert_eq!(read(&format!("Your recovery key: {apple}")), [apple]);
        assert_eq!(read("recovery code: 100200301"), ["100200301"]);
        assert_eq!(read("123"), ["123"]);
    }

    #[test]
    fn a_phrase_is_one_code() {
        let phrase =
            "abandon ability able about above absent absorb abstract absurd abuse access accident";
        assert_eq!(read(phrase), [phrase]);
        let numbered: String = phrase
            .split(' ')
            .enumerate()
            .map(|(index, word)| format!("{}. {word}\n", index + 1))
            .collect();
        assert_eq!(read(&numbered), [phrase]);
        assert_eq!(
            read("Recovery phrase:\ncorrect horse battery staple"),
            ["correct horse battery staple"]
        );
    }

    #[test]
    fn nothing_gives_nothing() {
        assert!(read("").is_empty());
        assert!(read(" \n\t\n").is_empty());
    }

    #[test]
    fn a_code_already_there_is_not_added_twice() {
        let mut kept = codes("12345678* aaaa-1111");
        assert_eq!(add(&mut kept, "1234 5678\naaaa-1111\nbbbb-2222"), 1);
        assert_eq!(kept, codes("12345678* aaaa-1111 bbbb-2222"));
        assert_eq!(left(&kept), 2);
    }

    #[test]
    fn a_code_is_marked_once_and_can_be_put_back() {
        let mut kept = codes("aaaa1111 bbbb2222");
        assert!(mark(&mut kept, "aaaa1111", day("2027-01-02")));
        assert_eq!(kept, codes("aaaa1111* bbbb2222"));
        // The first day stays.
        assert!(!mark(&mut kept, "aaaa1111", day("2027-05-05")));
        assert!(!mark(&mut kept, "cccc3333", day("2027-05-05")));
        assert!(mark(&mut kept, "aaaa1111", None));
        assert_eq!(kept, codes("aaaa1111 bbbb2222"));
    }

    #[test]
    fn what_another_device_did_while_a_form_was_open_stays() {
        let opened = codes("a1 b2 c3");
        // Here `a1` was taken off and `d4` added; there `b2` was used, and
        // `e5` added.
        let merged = with_changes(&codes("a1 b2* c3 e5"), &opened, &codes("b2 c3 d4"));
        assert_eq!(merged, codes("b2* c3 e5 d4"));
        // Marked here, used there too, or put back here.
        assert_eq!(
            with_changes(&opened, &opened, &codes("a1* b2 c3")),
            codes("a1* b2 c3")
        );
        let used = codes("a1* b2 c3");
        assert_eq!(with_changes(&used, &used, &opened), opened);
        // Taken off elsewhere: it does not come back.
        assert_eq!(with_changes(&codes("a1"), &opened, &opened), codes("a1"));
    }

    #[test]
    fn a_code_used_on_one_side_is_used() {
        let mut mine = codes("a1* b2 c3");
        keep_used(&mut mine, &codes("a1 b2* d4*"));
        assert_eq!(mine, codes("a1* b2* c3"));
    }

    #[test]
    fn debug_output_hides_the_code() {
        assert!(!format!("{:?}", codes("hunter2")).contains("hunter2"));
    }
}

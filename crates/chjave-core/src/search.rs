//! Search over the entries of a store, from a few letters of a few words.
//!
//! A query is cut into words, in any order: "letter indi" finds
//! "clients/indigo/prod/lettermint". Each word must be found in the path,
//! in the best of these ways:
//!
//! 1. **side by side**: "indi" in "indigo", better at the start of a word;
//! 2. **glued**: "letterindi" is the start of two words of the path;
//! 3. **roughly**: "lettremint", a slip of the finger, or "gthb", letters in
//!    order with gaps between them.
//!
//! Only the best kind found is kept: when some entries hold the words as
//! typed, those that merely look like them are noise.
//!
//! Among the hits, a word found in the name counts more than in a folder,
//! and in a folder near the name more than in one far above: with every
//! client under "mindlet/", typing "mindlet" still says something.

use crate::store::Entry;
use crate::text::plain;

/// An entry that matches a query.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Hit {
    pub entry: Entry,
    /// Higher is better. Only compare the scores of one search.
    pub score: i32,
    /// Which characters of `entry.path` were found, in ascending order.
    pub positions: Vec<usize>,
}

impl Hit {
    /// The found characters that fall inside `entry.name`, counted from the
    /// start of the name. This is what a list highlights.
    pub fn name_positions(&self) -> Vec<usize> {
        let name_start = name_start(&self.entry);
        self.positions
            .iter()
            .filter(|&&position| position >= name_start)
            .map(|position| position - name_start)
            .collect()
    }

    /// The found characters that fall inside `entry.folder`: why this
    /// "lettermint" and not another.
    pub fn folder_positions(&self) -> Vec<usize> {
        let folder_length = self.entry.folder.chars().count();
        self.positions
            .iter()
            .copied()
            .filter(|&position| position < folder_length)
            .collect()
    }
}

/// Keeps the entries that match `query`, best first.
///
/// An empty query keeps everything, in the order given.
pub fn search(entries: &[Entry], query: &str) -> Vec<Hit> {
    Index::of(entries).hits(entries, query)
}

/// The paths of a store, read once and ready to be searched at each key
/// typed.
#[derive(Debug, Clone)]
pub struct Index {
    paths: Vec<Path>,
}

/// A path of an [`Index`] that matches a query.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Match {
    /// Its place among the paths the index was made of.
    pub index: usize,
    /// Higher is better. Only compare the scores of one search.
    pub score: i32,
    /// Which characters of the path were found, in ascending order.
    pub positions: Vec<usize>,
}

impl Index {
    /// `paths` in the order that settles between entries as good: the most
    /// used first.
    pub fn new<'a>(paths: impl IntoIterator<Item = &'a str>) -> Self {
        Self {
            paths: paths.into_iter().map(Path::new).collect(),
        }
    }

    pub fn of(entries: &[Entry]) -> Self {
        Self::new(entries.iter().map(|entry| entry.path.as_str()))
    }

    /// What [`search`] gives for `entries`, the ones this index was made of.
    pub fn hits(&self, entries: &[Entry], query: &str) -> Vec<Hit> {
        self.search(query)
            .into_iter()
            .map(|found| Hit {
                entry: entries[found.index].clone(),
                score: found.score,
                positions: found.positions,
            })
            .collect()
    }

    /// The paths that match `query`, best first. An empty query keeps them
    /// all, in their order.
    pub fn search(&self, query: &str) -> Vec<Match> {
        let mut words: Vec<Word> = query.split_whitespace().map(Word::new).collect();
        // The longest first: it says the most, so it picks its letters first.
        words.sort_by_key(|word| std::cmp::Reverse(word.text.len()));

        // Only the best kind is kept: the next one, longer to look for, is
        // worth it when nothing was found the better way.
        let mut found = Vec::new();
        for least in [Kind::AsTyped, Kind::Glued, Kind::Roughly] {
            found = self
                .paths
                .iter()
                .enumerate()
                .filter_map(|(index, path)| {
                    let (score, positions) = match_path(path, &words, least)?;
                    Some(Match {
                        index,
                        score,
                        positions,
                    })
                })
                .collect();
            if !found.is_empty() {
                break;
            }
        }
        // Best score first. The sort is stable: paths with the same score
        // keep the order they came in.
        found.sort_by_key(|found| std::cmp::Reverse(found.score));
        found
    }
}

/// How a word can be found, the best first.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Kind {
    /// As typed, letters side by side.
    AsTyped,
    /// As the starts of several words of the path, glued.
    Glued,
    /// With a slip of the finger, or letters skipped.
    Roughly,
}

/// A way to find one word of the query in a path.
#[derive(Debug, Clone)]
struct Found {
    score: i32,
    positions: Vec<usize>,
}

// What finding a word is worth, by how it was found.
/// Side by side, from the start of a word of the path.
const AT_A_START: i32 = 100;
/// The word of the path ends there too: "git" in "git-server".
const WHOLE_WORD: i32 = 6;
/// It is the whole name, or the whole folder.
const WHOLE_SEGMENT: i32 = 4;
/// Side by side, in the middle of a word.
const INSIDE: i32 = 60;
/// Glued from two words. Each word more takes `GLUED_MORE` away.
const GLUED: i32 = 80;
const GLUED_MORE: i32 = 10;
/// One letter wrong, missing, added, or two swapped.
const ONE_SLIP: i32 = 50;
const TWO_SLIPS: i32 = 40;
/// Letters in order with gaps: at most this, when the gaps are small.
const WITH_GAPS: i32 = 45;

// What the place adds.
/// In the name.
const IN_NAME: i32 = 40;
/// In the folder just above the name; less for each folder further up.
const IN_FOLDER: i32 = 24;
const FURTHER_UP: i32 = 4;
/// Taken away when another word of the query already took these letters:
/// in "letter in", "in" means "indigo", not the end of "lettermint".
const ALREADY_TAKEN: i32 = 50;

/// How short a piece of a glued word can be, and how many there can be.
const SHORTEST_PIECE: usize = 2;
const MOST_PIECES: usize = 4;

/// A word of the query, in lower case, without accents.
struct Word {
    text: Vec<char>,
    /// Without its separators: "indigo-legit" is also found in
    /// "indigo/legit".
    letters: Letters,
}

impl Word {
    fn new(word: &str) -> Self {
        let text: Vec<char> = word
            .chars()
            .filter(|c| !is_accent_alone(*c))
            .map(plain)
            .collect();
        let letters: Vec<char> = text
            .iter()
            .copied()
            .filter(|character| !is_separator(*character))
            .collect();
        Self {
            letters: Letters::of(&letters),
            text,
        }
    }
}

/// Which characters a text holds, one bit each: most paths are left out by
/// a look at it, without being read.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Letters(u64);

impl Letters {
    fn of(text: &[char]) -> Self {
        // Two characters may share a bit: a path is then read for nothing,
        // never left out by mistake.
        Self(text.iter().fold(0, |all, &c| all | 1 << (c as u32 % 64)))
    }

    fn holds(self, other: Self) -> bool {
        self.lacks(other) == 0
    }

    /// How many characters of `other` are not here, at least. A slip of the
    /// finger explains one of them, no more.
    fn lacks(self, other: Self) -> usize {
        (other.0 & !self.0).count_ones() as usize
    }
}

/// An accent written after its letter, as some systems do: "é" in two
/// characters. It is not looked for.
fn is_accent_alone(character: char) -> bool {
    ('\u{300}'..='\u{36f}').contains(&character)
}

/// A word of a path: "legit" and "conseil" in "clients/legit-conseil".
#[derive(Debug, Clone, Copy)]
struct Part {
    start: usize,
    end: usize,
    letters: Letters,
}

/// The path of an entry, ready to be searched.
#[derive(Debug, Clone)]
struct Path {
    /// In lower case, without accents.
    text: Vec<char>,
    letters: Letters,
    /// Where each character of `text` is in the path, when accents written
    /// alone were left out: else, at the same place.
    origins: Option<Vec<usize>>,
    words: Vec<Part>,
    /// For each character, how many folders down the name is: 0 in the name.
    depths: Vec<i32>,
}

impl Path {
    fn new(path: &str) -> Self {
        let origins: Option<Vec<usize>> = path.chars().any(is_accent_alone).then(|| {
            let characters = path.chars().enumerate();
            characters
                .filter(|(_, character)| !is_accent_alone(*character))
                .map(|(index, _)| index)
                .collect()
        });
        let text: Vec<char> = path
            .chars()
            .filter(|character| !is_accent_alone(*character))
            .map(plain)
            .collect();
        let part = |start, end| Part {
            start,
            end,
            letters: Letters::of(&text[start..end]),
        };
        let mut words = Vec::new();
        let mut start = None;
        for (index, &character) in text.iter().enumerate() {
            match (is_separator(character), start) {
                (false, None) => start = Some(index),
                (true, Some(first)) => {
                    words.push(part(first, index));
                    start = None;
                }
                _ => {}
            }
        }
        if let Some(first) = start {
            words.push(part(first, text.len()));
        }
        let mut depth = 0;
        let mut depths = vec![0; text.len()];
        for index in (0..text.len()).rev() {
            if text[index] == '/' {
                depth += 1;
            }
            depths[index] = depth;
        }
        Self {
            letters: Letters::of(&text),
            text,
            origins,
            words,
            depths,
        }
    }

    fn starts_word(&self, index: usize) -> bool {
        self.words.iter().any(|word| word.start == index)
    }

    fn ends_word(&self, end: usize) -> bool {
        self.words.iter().any(|word| word.end == end)
    }

    /// What a word found at `index` earns for its place.
    fn place(&self, index: usize) -> i32 {
        match self.depths[index] {
            0 => IN_NAME,
            depth => (IN_FOLDER - FURTHER_UP * depth).max(FURTHER_UP),
        }
    }
}

/// The score of `path`, and where every word of the query was found in it,
/// each in a way at least as good as `least`.
fn match_path(path: &Path, words: &[Word], least: Kind) -> Option<(i32, Vec<usize>)> {
    // A letter that is nowhere in the path: only a slip explains it.
    let may_match = |word: &Word| match least {
        Kind::Roughly => path.letters.lacks(word.letters) <= most_slips(&word.text),
        _ => path.letters.holds(word.letters),
    };
    if !words.iter().all(may_match) {
        return None;
    }
    if words.is_empty() {
        return Some((0, Vec::new()));
    }
    let mut score = 0;
    let mut taken = vec![false; path.text.len()];
    for word in words {
        let found = find_word(path, &word.text, &taken, least)?;
        score += found.score;
        for position in found.positions {
            taken[position] = true;
        }
    }
    let positions = (0..taken.len())
        .filter(|&index| taken[index])
        .map(|index| {
            path.origins
                .as_ref()
                .map_or(index, |origins| origins[index])
        })
        .collect();
    Some((score, positions))
}

/// The best way to find `word` in `path`, if it is as good as `least`.
/// `taken` says which letters other words of the query already found.
fn find_word(path: &Path, word: &[char], taken: &[bool], least: Kind) -> Option<Found> {
    if let Some(found) = as_typed(path, word, taken) {
        return Some(found);
    }
    // "indigo/letter", "mindlet-github": each part on its own.
    if word.iter().any(|&character| is_separator(character)) {
        return in_parts(path, word, taken, least);
    }
    if least == Kind::AsTyped {
        return None;
    }
    let letters = Letters::of(word);
    let has_every_letter = path.letters.holds(letters);
    let found = has_every_letter.then(|| glued(path, word, taken)).flatten();
    if found.is_some() || least == Kind::Glued {
        return found;
    }
    let with_gaps = has_every_letter.then(|| with_gaps(path, word)).flatten();
    [with_slips(path, word, letters), with_gaps]
        .into_iter()
        .flatten()
        .max_by_key(|found| found.score)
}

fn as_typed(path: &Path, word: &[char], taken: &[bool]) -> Option<Found> {
    let length = word.len();
    let mut best: Option<Found> = None;
    for start in 0..(path.text.len() + 1).saturating_sub(length) {
        let end = start + length;
        if path.text[start..end] != *word {
            continue;
        }
        let mut score = path.place(start);
        if path.starts_word(start) {
            score += AT_A_START;
            if path.ends_word(end) {
                score += WHOLE_WORD;
            }
            let fills_segment = (start == 0 || path.text[start - 1] == '/')
                && path.text.get(end).is_none_or(|&next| next == '/');
            if fills_segment {
                score += WHOLE_SEGMENT;
            }
        } else {
            score += INSIDE;
        }
        if taken[start..end].contains(&true) {
            score -= ALREADY_TAKEN;
        }
        if best.as_ref().is_none_or(|best| score > best.score) {
            best = Some(Found {
                score,
                positions: (start..end).collect(),
            });
        }
    }
    best
}

/// A word of the query with separators in it, not found as typed: every
/// part must be found.
fn in_parts(path: &Path, word: &[char], taken: &[bool], least: Kind) -> Option<Found> {
    let mut taken = taken.to_vec();
    let mut whole: Option<Found> = None;
    for part in word.split(|&character| is_separator(character)) {
        if part.is_empty() {
            continue;
        }
        let found = find_word(path, part, &taken, least)?;
        for &position in &found.positions {
            taken[position] = true;
        }
        whole = Some(match whole {
            None => found,
            Some(mut whole) => {
                whole.score += found.score;
                whole.positions.extend(found.positions);
                whole
            }
        });
    }
    whole
}

/// "letterindi" for "indigo/…/lettermint": the word is cut into pieces,
/// each the start of a different word of the path, in any order.
fn glued(path: &Path, word: &[char], taken: &[bool]) -> Option<Found> {
    /// Tries every way to cut what is left of the word, and keeps the best.
    fn cut(
        path: &Path,
        rest: &[char],
        taken: &[bool],
        pieces: &mut Vec<(usize, usize)>,
        best: &mut Option<Found>,
    ) {
        if rest.is_empty() {
            let count = pieces.len() as i32;
            let places: i32 = pieces.iter().map(|&(start, _)| path.place(start)).sum();
            let score = GLUED - GLUED_MORE * (count - 2) + places / count;
            if best.as_ref().is_none_or(|best| score > best.score) {
                *best = Some(Found {
                    score,
                    positions: pieces
                        .iter()
                        .flat_map(|&(start, length)| start..start + length)
                        .collect(),
                });
            }
            return;
        }
        if pieces.len() == MOST_PIECES {
            return;
        }
        for target in &path.words {
            if taken[target.start] || pieces.iter().any(|&(start, _)| start == target.start) {
                continue;
            }
            let common = path.text[target.start..target.end]
                .iter()
                .zip(rest)
                .take_while(|(a, b)| a == b)
                .count();
            for length in (SHORTEST_PIECE..=common).rev() {
                pieces.push((target.start, length));
                cut(path, &rest[length..], taken, pieces, best);
                pieces.pop();
            }
        }
    }

    let mut best = None;
    cut(path, word, taken, &mut Vec::new(), &mut best);
    best
}

/// "lettremint" for "lettermint": a word of the path starts almost like
/// `word`. One slip from four letters on, two from eight.
fn with_slips(path: &Path, word: &[char], letters: Letters) -> Option<Found> {
    let allowed = slips_in(word);
    if allowed == 0 {
        return None;
    }
    let mut best: Option<Found> = None;
    for target in &path.words {
        if target.letters.lacks(letters) > allowed {
            continue;
        }
        let text = &path.text[target.start..target.end];
        let Some((length, slips)) = closest_start(text, word) else {
            continue;
        };
        if slips > allowed {
            continue;
        }
        let score = if slips <= 1 { ONE_SLIP } else { TWO_SLIPS } + path.place(target.start);
        if best.as_ref().is_none_or(|best| score > best.score) {
            best = Some(Found {
                score,
                positions: (target.start..target.start + length).collect(),
            });
        }
    }
    best
}

/// How many slips a word of the query may hold.
fn slips_in(word: &[char]) -> usize {
    match word.len() {
        0..=3 => 0,
        4..=7 => 1,
        _ => 2,
    }
}

/// The same for what was typed without a space: "indigo/letter" is two words.
fn most_slips(word: &[char]) -> usize {
    word.split(|&character| is_separator(character))
        .map(slips_in)
        .sum()
}

/// The start of `text` closest to `word`: its length, and how many slips
/// separate them (a letter wrong, missing, added, or two neighbours swapped).
fn closest_start(text: &[char], word: &[char]) -> Option<(usize, usize)> {
    // rows[i][j]: slips between the first i letters of `word` and the
    // first j of `text`.
    let mut rows = vec![vec![0; text.len() + 1]; word.len() + 1];
    for (j, cell) in rows[0].iter_mut().enumerate() {
        *cell = j;
    }
    for i in 1..=word.len() {
        rows[i][0] = i;
        for j in 1..=text.len() {
            let wrong = usize::from(word[i - 1] != text[j - 1]);
            let mut slips = (rows[i - 1][j - 1] + wrong)
                .min(rows[i - 1][j] + 1)
                .min(rows[i][j - 1] + 1);
            if i > 1 && j > 1 && word[i - 1] == text[j - 2] && word[i - 2] == text[j - 1] {
                slips = slips.min(rows[i - 2][j - 2] + 1);
            }
            rows[i][j] = slips;
        }
    }
    (1..=text.len())
        .map(|length| (length, rows[word.len()][length]))
        .min_by_key(|&(length, slips)| (slips, length.abs_diff(word.len())))
}

/// "gthb" for "github": every letter, in order, the closest together.
fn with_gaps(path: &Path, word: &[char]) -> Option<Found> {
    let mut best: Option<Found> = None;
    for start in 0..path.text.len() {
        if path.text[start] != *word.first()? {
            continue;
        }
        let mut positions = vec![start];
        for &letter in &word[1..] {
            let after = positions[positions.len() - 1] + 1;
            match path.text[after..].iter().position(|&here| here == letter) {
                Some(gap) => positions.push(after + gap),
                // Nor from any later start.
                None => return best,
            }
        }
        let spread = positions[positions.len() - 1] + 1 - start;
        // Letters lost across the whole path say nothing.
        let from_a_start = path.starts_word(start);
        if spread > word.len() * if from_a_start { 5 } else { 2 } + 1 {
            continue;
        }
        let mut score = WITH_GAPS * word.len() as i32 / spread as i32 + path.place(start);
        if from_a_start {
            score += WHOLE_WORD;
        }
        if best.as_ref().is_none_or(|best| score > best.score) {
            best = Some(Found { score, positions });
        }
    }
    best
}

fn is_separator(character: char) -> bool {
    matches!(character, '/' | '-' | '_' | '.' | ' ' | '@')
}

/// Where the name starts in the path, counted in characters.
fn name_start(entry: &Entry) -> usize {
    entry.path.chars().count() - entry.name.chars().count()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entries(paths: &[&str]) -> Vec<Entry> {
        paths
            .iter()
            .map(|path| Entry::from_path(path.to_string()))
            .collect()
    }

    fn found(paths: &[&str], query: &str) -> Vec<String> {
        search(&entries(paths), query)
            .into_iter()
            .map(|hit| hit.entry.path)
            .collect()
    }

    const STORE: &[&str] = &[
        "banque/qonto",
        "clients/legit-conseil",
        "mindlet/github",
        "mindlet/gitlab",
        "perso/github",
    ];

    #[test]
    fn an_empty_query_keeps_everything_in_order() {
        assert_eq!(found(STORE, ""), STORE);
        assert_eq!(found(STORE, "   "), STORE);
    }

    #[test]
    fn keeps_only_what_matches() {
        assert_eq!(found(STORE, "qon"), ["banque/qonto"]);
        assert!(found(STORE, "zzz").is_empty());
    }

    #[test]
    fn letters_need_not_be_side_by_side() {
        assert_eq!(found(STORE, "gthb"), ["mindlet/github", "perso/github"]);
    }

    #[test]
    fn ignores_case() {
        assert_eq!(found(STORE, "QONTO"), ["banque/qonto"]);
        assert_eq!(found(&["Perso/GitHub"], "github"), ["Perso/GitHub"]);
    }

    #[test]
    fn the_start_of_a_name_beats_the_middle_of_a_word() {
        // "legit-conseil" contains "git" too, but in the middle of a word.
        let paths = found(STORE, "git");
        assert_eq!(paths.last().unwrap(), "clients/legit-conseil");
        assert_eq!(paths.len(), 4);
    }

    #[test]
    fn every_word_must_match() {
        assert_eq!(
            found(STORE, "min git"),
            ["mindlet/github", "mindlet/gitlab"]
        );
        assert_eq!(found(STORE, "git perso"), ["perso/github"]);
    }

    #[test]
    fn reports_which_characters_were_found() {
        let hits = search(&entries(&["mindlet/github"]), "git");
        assert_eq!(hits[0].positions, [8, 9, 10]);
        assert_eq!(hits[0].name_positions(), [0, 1, 2]);

        let hits = search(&entries(&["mindlet/github"]), "min hub");
        assert_eq!(hits[0].positions, [0, 1, 2, 11, 12, 13]);
        assert_eq!(hits[0].name_positions(), [3, 4, 5]);
    }

    #[test]
    fn counts_characters_not_bytes() {
        let hits = search(&entries(&["santé/sécu"]), "cu");
        assert_eq!(hits[0].positions, [8, 9]);
        assert_eq!(hits[0].name_positions(), [2, 3]);
    }

    #[test]
    fn skips_as_few_letters_as_it_can() {
        // Both "a…b" pairs are possible; the close one wins.
        let hits = search(&entries(&["a-x-ab"]), "ab");
        assert_eq!(hits[0].positions, [4, 5]);
    }

    /// The same service at several clients, as in a real store.
    const CLIENTS: &[&str] = &[
        "mindlet/clients/indigo/prod/lettermint",
        "mindlet/clients/nordlys/lettermint",
        "mindlet/mailbox/hello@indigo.example",
        "mindlet/prod/vela/lettermint",
        "mindlet/prod/mindlet/lettermint",
        "mindlet/prod/mindlet/lettermint-console",
        "perso/openrouter.ai",
    ];

    #[test]
    fn a_few_letters_of_the_service_and_of_the_client() {
        for query in ["letter indigo", "letter indi", "indi lett", "l indi"] {
            assert_eq!(found(CLIENTS, query)[0], CLIENTS[0], "{query}");
        }
        assert_eq!(found(CLIENTS, "letter indigo"), [CLIENTS[0]]);
        assert_eq!(found(CLIENTS, "letter vela"), [CLIENTS[3]]);
    }

    #[test]
    fn a_word_does_not_take_the_letters_of_another() {
        // "in" is also inside "lettermint": the client comes first.
        assert_eq!(found(CLIENTS, "letter in")[0], CLIENTS[0]);
    }

    #[test]
    fn a_separator_stands_for_any_other() {
        let entries = entries(&["indigo/legit", "indigo-legit", "indigo/other"]);
        for query in ["indigo-legit", "indigo/legit", "indigo-legti"] {
            assert_eq!(search(&entries, query).len(), 2, "{query}");
        }
    }

    #[test]
    fn words_can_be_glued() {
        for query in ["letterindigo", "indigoletter", "letindi", "letter/indi"] {
            assert_eq!(found(CLIENTS, query), [CLIENTS[0]], "{query}");
        }
        assert_eq!(found(CLIENTS, "openai"), ["perso/openrouter.ai"]);
    }

    #[test]
    fn forgives_a_slip_of_the_finger() {
        for query in ["lettremint indigo", "letter indgio", "lettermint indibo"] {
            assert_eq!(found(CLIENTS, query), [CLIENTS[0]], "{query}");
        }
        // Too short to guess.
        assert!(found(CLIENTS, "xsp").is_empty());
    }

    #[test]
    fn the_folder_nearest_to_the_name_says_the_most() {
        let paths = found(CLIENTS, "lettermint mindlet");
        assert_eq!(paths[0], "mindlet/prod/mindlet/lettermint");
        // Everything is in "mindlet/": the others are still there, after.
        assert_eq!(paths.len(), 5);
    }

    #[test]
    fn what_only_looks_like_the_word_is_left_out() {
        // "legit-conseil" holds the letters of "leil", with gaps.
        let store = ["clients/legit-conseil", "perso/leila"];
        assert_eq!(found(&store, "leil"), ["perso/leila"]);
        assert_eq!(found(&store[..1], "leil"), ["clients/legit-conseil"]);
    }

    #[test]
    fn entries_as_good_keep_the_order_of_use() {
        let mut used = CLIENTS.to_vec();
        used.swap(0, 3);
        assert_eq!(found(&used, "letter")[0], "mindlet/prod/vela/lettermint");
    }

    #[test]
    fn accents_need_not_be_typed() {
        assert_eq!(found(&["santé/sécu"], "secu sante"), ["santé/sécu"]);
        assert_eq!(found(&["perso/cafe"], "café"), ["perso/cafe"]);
    }

    #[test]
    fn an_accent_may_be_written_after_its_letter() {
        // "é" in two characters, as some systems name files.
        let path = "mindlet/e\u{301}quipe";
        for query in ["équipe", "equipe", "e\u{301}quipe"] {
            let hits = search(&entries(&[path, "mindlet/github"]), query);
            assert_eq!(hits.len(), 1, "{query}");
            // The accent itself is not one of the letters found.
            assert_eq!(hits[0].positions, [8, 10, 11, 12, 13, 14], "{query}");
        }
    }

    #[test]
    fn an_index_is_searched_again_and_again() {
        let index = Index::new(STORE.iter().copied());
        for query in ["git", "", "gthb", "zzz"] {
            let found: Vec<String> = index
                .search(query)
                .iter()
                .map(|found| STORE[found.index].to_string())
                .collect();
            let hits = search(&entries(STORE), query);
            let expected: Vec<String> = hits.into_iter().map(|hit| hit.entry.path).collect();
            assert_eq!(found, expected, "{query}");
        }
    }

    #[test]
    fn says_where_the_folder_matched() {
        let hits = search(&entries(CLIENTS), "letter indi");
        assert_eq!(hits[0].name_positions(), [0, 1, 2, 3, 4, 5]);
        assert_eq!(hits[0].folder_positions(), [16, 17, 18, 19]);
    }
}

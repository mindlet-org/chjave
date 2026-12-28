//! Which entries to offer a page, and which one may be given to it.
//!
//! One rule for the browsers of the Mac (`chjave browser`) and for AutoFill
//! on the iPhone:
//!
//! - offering decrypts nothing: the address of an entry comes from its name,
//!   or from what decrypting it once taught ([`crate::usage`]);
//! - giving reads the address again in the decrypted entry ([`check`]). When
//!   it is another site, the answer is no, and nothing can change that. When
//!   there is no address, the answer is no until the person said they know;
//!   the site they said it for is then remembered.

use serde::Serialize;

use crate::search::search;
use crate::site::{Address, Nearness, Page};
use crate::store::Entry;
use crate::usage::{Record, Usage};

/// Whether an entry belongs to the page, as far as one knows without
/// decrypting it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Fit {
    Here,
    /// No address is known: it may be this site or another.
    Unknown,
    Elsewhere,
}

/// An entry, seen from a page.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Offer {
    pub entry: Entry,
    pub fit: Fit,
    /// The site it is known to be for: `github.com`.
    pub address: Option<String>,
    pub has_otp: Option<bool>,
}

/// Why an entry is not given to a page.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Refusal {
    /// The entry itself says it is for this other site.
    OtherSite(String),
    /// Nothing says which site it is for.
    NoAddress,
}

/// The address of an entry without decrypting it: what decrypting it taught
/// last time, else its name.
pub fn known_address(path: &str, record: Option<&Record>) -> Option<Address> {
    record
        .and_then(|record| record.site.as_deref())
        .and_then(Address::parse)
        .or_else(|| Address::from_name(path))
}

/// The sites the person chose for an entry that names none.
pub fn chosen_addresses(record: Option<&Record>) -> impl Iterator<Item = Address> {
    record
        .into_iter()
        .flat_map(|record| &record.chosen_sites)
        .filter_map(|site| Address::parse(site))
}

fn chosen_nearness(record: Option<&Record>, page: &Page) -> Option<Nearness> {
    chosen_addresses(record)
        .filter_map(|address| address.nearness(page))
        .min()
}

fn offer(entry: Entry, usage: &Usage, page: &Page) -> (Option<Nearness>, Offer) {
    let record = usage.record(&entry.path);
    let address = known_address(&entry.path, record);
    let nearness = match &address {
        Some(address) => address.nearness(page),
        None => chosen_nearness(record, page),
    };
    let offer = Offer {
        fit: match (&address, nearness) {
            (_, Some(_)) => Fit::Here,
            (Some(_), None) => Fit::Elsewhere,
            (None, None) => Fit::Unknown,
        },
        address: address.map(|address| address.to_string()),
        has_otp: record.and_then(|record| record.has_otp),
        entry,
    };
    (nearness, offer)
}

/// The entries of the site, the nearest address first, then the most used.
pub fn matching(entries: &[Entry], usage: &Usage, page: &Page, now: u64) -> Vec<Offer> {
    let mut entries = entries.to_vec();
    usage.sort(&mut entries, now);
    let mut near: Vec<(Nearness, Offer)> = entries
        .into_iter()
        .filter_map(|entry| {
            let (nearness, offer) = offer(entry, usage, page);
            nearness.map(|nearness| (nearness, offer))
        })
        .collect();
    near.sort_by_key(|(nearness, _)| *nearness);
    near.into_iter().map(|(_, offer)| offer).collect()
}

/// The entries of any site, found by name as everywhere in Chjave. Those of
/// this site come first, and those that would be refused last.
pub fn found(entries: &[Entry], usage: &Usage, page: &Page, query: &str, now: u64) -> Vec<Offer> {
    let mut entries = entries.to_vec();
    usage.sort(&mut entries, now);
    let mut offers: Vec<Offer> = search(&entries, query)
        .into_iter()
        .map(|hit| offer(hit.entry, usage, page).1)
        .collect();
    offers.sort_by_key(|offer| offer.fit);
    offers
}

/// Whether what a decrypted entry says of its site allows this page.
/// `record` is what is remembered of it: when it says nothing, a site chosen
/// before is right again. `without_address`: the person was told that it says
/// nothing, and wants it all the same.
pub fn check(
    address: Option<&Address>,
    record: Option<&Record>,
    page: &Page,
    without_address: bool,
) -> Result<(), Refusal> {
    match address {
        Some(address) if address.nearness(page).is_some() => Ok(()),
        // Said by the entry itself: no question changes it.
        Some(address) => Err(Refusal::OtherSite(address.to_string())),
        None if without_address || chosen_nearness(record, page).is_some() => Ok(()),
        None => Err(Refusal::NoAddress),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::secret::Secret;

    #[test]
    fn a_site_chosen_once_is_offered_again_and_no_other() {
        let mut usage = Usage::default();
        let path = "clients/vela/directory";
        let page = Page::parse("https://login.vela.example").unwrap();
        let trap = Page::parse("https://vela.example.evil.example").unwrap();
        let allowed = |usage: &Usage, page: &Page, insists: bool| {
            check(None, usage.record(path), page, insists).is_ok()
        };
        assert!(!allowed(&usage, &page, false));
        assert!(allowed(&usage, &page, true));

        usage.choose_site(path, page.address().to_string());
        assert!(allowed(&usage, &page, false));
        assert!(!allowed(&usage, &trap, false));

        // The entry names its site: what was chosen before no longer counts.
        let secret = Secret::parse("hunter2\nurl: github.com");
        usage.learn(path, &secret);
        let address = Address::of_secret(path, &secret);
        assert_eq!(
            check(address.as_ref(), usage.record(path), &page, true),
            Err(Refusal::OtherSite("github.com".into()))
        );
    }

    #[test]
    fn a_chosen_site_keeps_its_port() {
        let usage = &mut Usage::default();
        let page = |origin| Page::parse(origin).unwrap();
        usage.choose_site("dev", page("http://localhost:3000").address().to_string());
        let record = usage.record("dev");
        assert!(check(None, record, &page("http://localhost:3000"), false).is_ok());
        assert!(check(None, record, &page("http://localhost:4000"), false).is_err());
    }
}

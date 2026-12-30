//! One change at a time in the files of a store.
//!
//! A sync replays commits while the person goes on: saving an entry in the
//! middle of it would leave a file Git does not expect, and one of the two
//! would fail. Each takes its turn instead. Only the part that touches the
//! files does: nobody waits for the network.

use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::thread::{self, ThreadId};

/// Who has the turn, and how many times it was taken: what changes a store
/// often calls something else that does.
static HOLDER: Mutex<Option<(ThreadId, usize)>> = Mutex::new(None);
static FREE: Condvar = Condvar::new();

/// Held while the files change. The next one goes when it is dropped.
#[must_use]
pub(crate) struct Turn(());

impl Turn {
    /// Waits for the change under way on another thread, if there is one.
    pub fn take() -> Self {
        let me = thread::current().id();
        let mut holder = holder();
        loop {
            match *holder {
                None => {
                    *holder = Some((me, 1));
                    return Self(());
                }
                Some((thread, times)) if thread == me => {
                    *holder = Some((me, times + 1));
                    return Self(());
                }
                Some(_) => {
                    holder = FREE.wait(holder).unwrap_or_else(PoisonError::into_inner);
                }
            }
        }
    }
}

impl Drop for Turn {
    fn drop(&mut self) {
        let mut holder = holder();
        *holder = match *holder {
            Some((thread, times)) if times > 1 => Some((thread, times - 1)),
            _ => None,
        };
        if holder.is_none() {
            FREE.notify_one();
        }
    }
}

fn holder() -> MutexGuard<'static, Option<(ThreadId, usize)>> {
    HOLDER.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn changes_never_overlap_and_may_be_nested() {
        let inside = AtomicUsize::new(0);
        thread::scope(|scope| {
            for _ in 0..8 {
                scope.spawn(|| {
                    for _ in 0..50 {
                        let _turn = Turn::take();
                        let _nested = Turn::take();
                        assert_eq!(inside.fetch_add(1, Ordering::SeqCst), 0);
                        thread::yield_now();
                        inside.fetch_sub(1, Ordering::SeqCst);
                    }
                });
            }
        });
    }
}

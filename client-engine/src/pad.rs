// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Game controllers: the platform reads its controllers ([`PadReader`]: XInput on
//! Windows, evdev on Linux), [`start`] polls them on a thread of their own while the
//! stream window has focus and sends each change as `InputEvent::Pad`, and the host's
//! `Msg::PadRumble` comes back to the controller through [`PadLink::rumble`].
//!
//! The host makes a virtual Xbox 360 pad of each one, so every controller is read in
//! the Xbox layout. Input events are redundant until acknowledged, so a change is sent
//! once; a new connection, or focus coming back, sends every controller's state again.
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use remote_core::msg::{InputEvent, PAD_MAX, PadState};

use crate::App;

/// How often the controllers are read: 250 Hz, as fast as a wired Xbox pad reports.
pub const POLL: Duration = Duration::from_millis(4);

/// Every controller slot, by id.
pub type Slots = [Option<PadState>; PAD_MAX as usize];

/// The platform's controllers.
pub trait PadReader: Send {
    /// Each connected controller's state now, in its slot (`id` is set from the slot).
    fn read(&mut self, out: &mut Slots);
    /// Sets controller `id`'s motors (`Msg::PadRumble`): 0 is still.
    fn rumble(&mut self, id: u8, low: u16, high: u16);
}

/// What the window and the network side tell the pad thread.
pub struct PadLink {
    /// The stream window has focus: controllers go to the host.
    active: AtomicBool,
    rumble: Mutex<Option<Sender<(u8, u16, u16)>>>,
}

impl Default for PadLink {
    fn default() -> PadLink {
        PadLink { active: AtomicBool::new(false), rumble: Mutex::new(None) }
    }
}

impl PadLink {
    /// The window took or lost focus.
    pub fn set_active(&self, on: bool) {
        self.active.store(on, Ordering::Relaxed);
    }

    pub fn active(&self) -> bool {
        self.active.load(Ordering::Relaxed)
    }

    /// The host's `Msg::PadRumble`.
    pub fn rumble(&self, id: u8, low: u16, high: u16) {
        if let Some(tx) = &*self.rumble.lock().unwrap() {
            let _ = tx.send((id, low, high));
        }
    }
}

/// The last state sent of each controller: a change is an event.
#[derive(Default)]
pub struct PadTracker {
    last: Slots,
}

impl PadTracker {
    /// The events that bring the host from what was sent to `now`.
    pub fn update(&mut self, now: &Slots, out: &mut Vec<InputEvent>) {
        for (id, (last, now)) in self.last.iter_mut().zip(now).enumerate() {
            match now {
                Some(s) => {
                    let s = PadState { id: id as u8, ..*s };
                    if *last != Some(s) {
                        out.push(InputEvent::Pad(s));
                        *last = Some(s);
                    }
                }
                None if last.take().is_some() => out.push(InputEvent::PadRemoved { id: id as u8 }),
                None => {}
            }
        }
    }

    /// Every controller sent puts its pad at rest (nothing held, sticks centred), and
    /// is forgotten: the next update sends it again.
    pub fn rest(&mut self, out: &mut Vec<InputEvent>) {
        for (id, last) in self.last.iter_mut().enumerate() {
            if last.take().is_some() {
                out.push(InputEvent::Pad(PadState { id: id as u8, ..Default::default() }));
            }
        }
    }

    /// Forget what was sent: the next update sends every controller again.
    pub fn forget(&mut self) {
        self.last = Slots::default();
    }
}

/// Polls `reader` until the app quits. Controllers are read and sent only while the
/// window has focus; when it goes, the host's pads are put at rest.
pub fn start(app: &Arc<App>, reader: Box<dyn PadReader>) {
    let (tx, rx) = channel();
    *app.pads.rumble.lock().unwrap() = Some(tx);
    let app = app.clone();
    let _ = std::thread::Builder::new().name("pads".into()).spawn(move || run(app, reader, rx));
}

fn run(app: Arc<App>, mut reader: Box<dyn PadReader>, rumble: Receiver<(u8, u16, u16)>) {
    let mut tracker = PadTracker::default();
    let (mut was_active, mut generation) = (false, None);
    let mut out = Vec::new();
    // Motors that were set: stopped when focus goes, so a pad doesn't buzz on.
    let mut spinning = [false; PAD_MAX as usize];
    while !app.quitting() {
        let active = app.pads.active() && app.live().is_some();
        for (id, low, high) in rumble.try_iter() {
            if active && id < PAD_MAX {
                reader.rumble(id, low, high);
                spinning[id as usize] = low != 0 || high != 0;
            }
        }
        let live = app.live().map(|l| l.generation);
        if live != generation {
            tracker.forget();
            generation = live;
        } else if !active {
            tracker.rest(&mut out);
            for ev in out.drain(..) {
                app.send_input(ev);
            }
        }
        if was_active && !active {
            for (id, s) in spinning.iter_mut().enumerate() {
                if std::mem::take(s) {
                    reader.rumble(id as u8, 0, 0);
                }
            }
        }
        was_active = active;
        if active {
            let mut slots = Slots::default();
            reader.read(&mut slots);
            tracker.update(&slots, &mut out);
            if !out.is_empty() {
                // A controller is in use: an older host, or one that can't make pads, is said once.
                app.check_feature(remote_core::msg::feature::PADS);
            }
            for ev in out.drain(..) {
                app.send_input(ev);
            }
        }
        std::thread::sleep(if active { POLL } else { POLL * 25 });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use remote_core::msg::pad;

    #[test]
    fn a_controller_is_sent_when_it_changes_and_removed_when_it_goes() {
        let mut t = PadTracker::default();
        let mut out = Vec::new();
        let mut now = Slots::default();
        now[1] = Some(PadState { id: 9, buttons: pad::A, ..Default::default() });
        t.update(&now, &mut out);
        assert_eq!(out, [InputEvent::Pad(PadState { id: 1, buttons: pad::A, ..Default::default() })]);
        out.clear();
        t.update(&now, &mut out);
        assert!(out.is_empty(), "no change, nothing sent");
        now[1] = None;
        t.update(&now, &mut out);
        assert_eq!(out, [InputEvent::PadRemoved { id: 1 }]);
        out.clear();
        now[0] = Some(PadState::default());
        t.update(&now, &mut out);
        t.forget();
        t.update(&now, &mut out);
        assert_eq!(out.len(), 2, "forgetting sends the state again");
    }

    #[test]
    fn losing_focus_puts_every_pad_sent_at_rest() {
        let mut t = PadTracker::default();
        let mut out = Vec::new();
        let mut now = Slots::default();
        now[2] = Some(PadState { buttons: pad::B, left_x: 900, ..Default::default() });
        t.update(&now, &mut out);
        out.clear();
        t.rest(&mut out);
        assert_eq!(out, [InputEvent::Pad(PadState { id: 2, ..Default::default() })]);
        out.clear();
        t.rest(&mut out);
        assert!(out.is_empty(), "once");
    }
}

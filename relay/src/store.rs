// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! The little state that outlives a restart: registered devices and each host's
//! signed paired-client list. One JSON file, replaced atomically: at once for a change
//! that must not be lost, within [`FLUSH_AFTER`] for one that can wait.

use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use anyhow::Context;
use serde::{Deserialize, Serialize};

use crate::proto::{DeviceId, Role};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeviceRec {
    pub role: Role,
    pub first_seen: u64,
    pub last_seen: u64,
    /// When a host sent its sleep notice; cleared when it authenticates again.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub asleep_since: Option<u64>,
    /// The account of the token it registered with, if any.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub account: Option<String>,
}

/// A host's paired-client list exactly as it signed it, plus the parsed fields.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PairedRec {
    pub seq: u64,
    /// base64url of the signed payload bytes.
    pub list: String,
    pub sig: String,
    pub clients: Vec<DeviceId>,
}

#[derive(Debug, Default, Serialize, Deserialize)]
pub struct StoreData {
    pub devices: BTreeMap<DeviceId, DeviceRec>,
    pub paired: BTreeMap<DeviceId, PairedRec>,
}

/// How long a change that can wait (a time seen, a sleep notice) stays in memory only.
pub const FLUSH_AFTER: Duration = Duration::from_secs(30);

pub struct Store {
    path: PathBuf,
    pub data: StoreData,
    /// Since when changes have waited for the next write.
    dirty_since: Option<Instant>,
}

impl Store {
    pub fn open(dir: &Path) -> anyhow::Result<Self> {
        fs::create_dir_all(dir).with_context(|| format!("creating {}", dir.display()))?;
        let path = dir.join("state.json");
        let data = match fs::read(&path) {
            Ok(bytes) => serde_json::from_slice(&bytes)
                .with_context(|| format!("parsing {}", path.display()))?,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => StoreData::default(),
            Err(e) => return Err(e).with_context(|| format!("reading {}", path.display())),
        };
        Ok(Self {
            path,
            data,
            dirty_since: None,
        })
    }

    /// Writes the state to a temporary file, syncs it and renames it over the old one.
    pub fn save(&mut self) -> anyhow::Result<()> {
        self.write()?;
        self.dirty_since = None;
        Ok(())
    }

    /// Notes a change that can wait for the next [`flush`](Self::flush).
    pub fn mark(&mut self) {
        self.dirty_since.get_or_insert_with(Instant::now);
    }

    /// Saves changes that have waited [`FLUSH_AFTER`], or any that wait when `all`.
    pub fn flush(&mut self, all: bool) {
        if self
            .dirty_since
            .is_some_and(|t| all || t.elapsed() >= FLUSH_AFTER)
        {
            if let Err(e) = self.save() {
                tracing::error!(error = %e, "saving state failed");
            }
        }
    }

    fn write(&self) -> anyhow::Result<()> {
        let tmp = self.path.with_extension("json.tmp");
        let mut opts = fs::OpenOptions::new();
        opts.write(true).create(true).truncate(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        let mut f = opts.open(&tmp)?;
        f.write_all(&serde_json::to_vec(&self.data)?)?;
        f.sync_all()?;
        fs::rename(&tmp, &self.path)?;
        #[cfg(unix)]
        if let Some(dir) = self.path.parent() {
            fs::File::open(dir)?.sync_all()?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_change_that_can_wait_is_written_by_a_flush() {
        let dir = std::env::temp_dir().join(format!("remote-store-flush-{}", std::process::id()));
        let mut store = Store::open(&dir).unwrap();
        store.mark();
        store.flush(false);
        assert!(!dir.join("state.json").exists(), "not due yet");
        store.flush(true);
        assert!(dir.join("state.json").exists());
        assert!(store.dirty_since.is_none());
        store.dirty_since = Some(Instant::now() - FLUSH_AFTER);
        std::fs::remove_file(dir.join("state.json")).unwrap();
        store.flush(false);
        assert!(dir.join("state.json").exists(), "due");
        let _ = std::fs::remove_dir_all(dir);
    }
}

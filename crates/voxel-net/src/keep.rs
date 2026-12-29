//! The world on disk: what has been done to the ground since it was made, and nothing else, so a save is as big as
//! the digging. Written by a thread of its own, to a file beside the old one that then takes its place: whatever
//! stops the server in the middle of it, one whole save is there.
//!
//! The file: `VOXELS1\n`, the untouched ground's digest (u64), a sum of the rest (u64), then `terrain::changes`.

use std::fs::{File, OpenOptions, TryLockError};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::thread::JoinHandle;
use terrain::{Key, World};

const MAGIC: &[u8; 8] = b"VOXELS2\n";
const MAGIC_1: &[u8; 8] = b"VOXELS1\n";

/// A tree that is down: its number, the column it stood in, and 1 for a stump left or 2 for none.
pub type Down = (u32, i32, i32, u8);

/// The changed ground at a moment, and which chunks of it to write.
pub struct Moment {
    pub world: World,
    pub keys: Vec<Key>,
    pub ops: u32,
    pub felled: Vec<Down>,
}

fn sum(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, b| (h ^ *b as u64).wrapping_mul(0x0000_0100_0000_01b3))
}

/// What is in a save made on this ground, or why it cannot be used. `None` if there is none yet.
pub fn read(file: &Path, untouched: u64) -> Result<Option<(Vec<Down>, Vec<u8>)>, String> {
    let all = match std::fs::read(file) {
        Ok(v) => v,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(format!("cannot read {}: {e}", file.display())),
    };
    let number = |at: usize| all.get(at..at + 8).map(|b| u64::from_le_bytes(b.try_into().unwrap()));
    let old = all.get(..8) == Some(MAGIC_1);
    match (old || all.get(..8) == Some(MAGIC), number(8), number(16)) {
        (true, Some(ground), Some(added)) if added == sum(&all[24..]) => {
            if ground != untouched {
                return Err(format!("{} was dug in other ground than this server makes (terrain::demo has changed since)", file.display()));
            }
            let damaged = || format!("{} is damaged, or not a voxel world", file.display());
            let mut felled = Vec::new();
            let mut at = 24;
            if !old {
                let n = all.get(at..at + 4).map(|b| u32::from_le_bytes(b.try_into().unwrap())).ok_or_else(damaged)? as usize;
                at += 4;
                for _ in 0..n {
                    let b = all.get(at..at + 13).ok_or_else(damaged)?;
                    let n = |i: usize| u32::from_le_bytes(b[i * 4..i * 4 + 4].try_into().unwrap());
                    felled.push((n(0), n(1) as i32, n(2) as i32, b[12]));
                    at += 13;
                }
            }
            Ok(Some((felled, all[at..].to_vec())))
        }
        _ => Err(format!("{} is damaged, or not a voxel world", file.display())),
    }
}

fn beside(file: &Path, more: &str) -> PathBuf {
    let mut name = file.as_os_str().to_owned();
    name.push(more);
    name.into()
}

fn write(file: &Path, untouched: u64, felled: &[Down], changes: &[u8]) -> io::Result<()> {
    let mut body = (felled.len() as u32).to_le_bytes().to_vec();
    for (id, cx, cy, how) in felled {
        body.extend_from_slice(&id.to_le_bytes());
        body.extend_from_slice(&cx.to_le_bytes());
        body.extend_from_slice(&cy.to_le_bytes());
        body.push(*how);
    }
    body.extend_from_slice(changes);
    let new = beside(file, ".new");
    let mut f = File::create(&new)?;
    f.write_all(MAGIC)?;
    f.write_all(&untouched.to_le_bytes())?;
    f.write_all(&sum(&body).to_le_bytes())?;
    f.write_all(&body)?;
    f.sync_all()?;
    std::fs::rename(&new, file)
}

/// Writes saves, one at a time, off the world's thread.
pub struct Keeper {
    to: Option<Sender<Moment>>,
    done: Receiver<(u32, Result<usize, String>)>,
    thread: Option<JoinHandle<()>>,
    busy: bool,
    /// Changes in the last good save.
    pub kept: u32,
    /// Held while we run: two servers on one file would each undo the other's.
    _lock: File,
}

impl Keeper {
    pub fn new(file: &Path, base: Arc<World>, untouched: u64) -> Result<Keeper, String> {
        let wrong = |e: io::Error| format!("cannot keep the world in {}: {e}", file.display());
        if let Some(dir) = file.parent() {
            std::fs::create_dir_all(dir).map_err(wrong)?;
        }
        let lock = OpenOptions::new().create(true).append(true).open(beside(file, ".lock")).map_err(wrong)?;
        match lock.try_lock() {
            Ok(()) => {}
            Err(TryLockError::WouldBlock) => return Err(format!("another server is keeping its world in {}", file.display())),
            Err(TryLockError::Error(e)) => return Err(wrong(e)),
        }
        let (to, moments) = channel::<Moment>();
        let (say, done) = channel();
        let file = file.to_owned();
        let thread = std::thread::spawn(move || {
            for m in moments {
                let changes = m.world.changes_from(&base, m.keys);
                let how = write(&file, untouched, &m.felled, &changes).map(|()| changes.len()).map_err(|e| format!("cannot save to {}: {e}", file.display()));
                if say.send((m.ops, how)).is_err() {
                    break;
                }
            }
        });
        Ok(Keeper { to: Some(to), done, thread: Some(thread), busy: false, kept: 0, _lock: lock })
    }

    /// Whether it can take another.
    pub fn ready(&self) -> bool {
        !self.busy
    }

    pub fn save(&mut self, m: Moment) {
        self.busy = self.to.as_ref().unwrap().send(m).is_ok();
    }

    /// How the last save went, once it has.
    pub fn news(&mut self) -> Option<Result<usize, String>> {
        let (ops, how) = self.done.try_recv().ok()?;
        Some(self.heard(ops, how))
    }

    fn heard(&mut self, ops: u32, how: Result<usize, String>) -> Result<usize, String> {
        self.busy = false;
        if how.is_ok() {
            self.kept = ops;
        }
        how
    }

    /// Waits for the save on its way, if there is one.
    pub fn wait(&mut self) -> Option<Result<usize, String>> {
        if !self.busy {
            return None;
        }
        let (ops, how) = self.done.recv().ok()?;
        Some(self.heard(ops, how))
    }
}

impl Drop for Keeper {
    fn drop(&mut self) {
        self.to = None;
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

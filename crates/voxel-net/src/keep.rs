//! The world on disk: what has been done to the ground since it was made, and nothing else, so a save is as big as
//! the digging. Written by a thread of its own, to a file beside the old one that then takes its place: whatever
//! stops the server in the middle of it, one whole save is there.
//!
//! The file: `VOXELS2\n`, the untouched ground's digest (u64), a sum of the rest (u64), the trees that are down,
//! then `terrain::changes`. Beside it, `<file>.people`: who has been here and how they left (`Kept`).

use std::collections::HashMap;
use std::fs::{File, OpenOptions, TryLockError};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Arc;
use std::thread::JoinHandle;
use terrain::bag::Bag;
use terrain::craft::Kit;
use terrain::{Key, Vec3, World};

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

/// What is remembered of somebody between visits: where they stood, what they carried, what they had made and
/// knew. Kept by their identity's public key, which only they can prove is theirs.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Kept {
    pub at: Vec3,
    pub bag: Bag,
    pub kit: Kit,
}
pub type People = HashMap<[u8; 32], Kept>;

const PEOPLE_MAGIC: &[u8; 8] = b"VOXFOLK1";

/// Everybody remembered, as it is written beside the world. Each says how much of a bag and a kit it holds, so a
/// file from before there were more materials or tools is still read.
pub fn people_bytes(people: &People) -> Vec<u8> {
    let mut body = (people.len() as u32).to_le_bytes().to_vec();
    let mut all: Vec<_> = people.iter().collect();
    all.sort_by_key(|(who, _)| **who);
    for (who, k) in all {
        body.extend_from_slice(who);
        for c in k.at {
            body.extend_from_slice(&c.to_le_bytes());
        }
        body.push(k.bag.len() as u8);
        for n in k.bag {
            body.extend_from_slice(&n.to_le_bytes());
        }
        let kit = k.kit.bytes();
        body.push(kit.len() as u8);
        body.extend_from_slice(&kit);
    }
    let mut out = PEOPLE_MAGIC.to_vec();
    out.extend_from_slice(&sum(&body).to_le_bytes());
    out.extend(body);
    out
}

fn people_from(all: &[u8]) -> Option<People> {
    if all.get(..8)? != PEOPLE_MAGIC || u64::from_le_bytes(all.get(8..16)?.try_into().ok()?) != sum(&all[16..]) {
        return None;
    }
    let mut at = 16;
    let mut take = |n: usize| {
        let b = all.get(at..at + n)?;
        at += n;
        Some(b)
    };
    let f = |b: &[u8]| f32::from_le_bytes(b.try_into().unwrap());
    let mut people = People::new();
    for _ in 0..u32::from_le_bytes(take(4)?.try_into().ok()?) {
        let who: [u8; 32] = take(32)?.try_into().ok()?;
        let p = take(12)?;
        let mut k = Kept { at: [f(&p[..4]), f(&p[4..8]), f(&p[8..])], bag: [0.0; terrain::demo::MATERIALS], kit: Kit::default() };
        let n = take(1)?[0] as usize;
        for (i, b) in take(n * 4)?.chunks(4).enumerate() {
            // A count that is not one is nothing carried.
            if i < k.bag.len() && f(b).is_finite() {
                k.bag[i] = f(b).clamp(0.0, 60000.0);
            }
        }
        let n = take(1)?[0] as usize;
        // A kit of another shape (the tools have changed) is forgotten; the bag and the place are not.
        k.kit = Kit::from_bytes(take(n)?).unwrap_or_default();
        if k.at.iter().all(|c| c.is_finite()) {
            people.insert(who, k);
        }
    }
    Some(people)
}

/// Who is remembered beside a world's save. Nobody, if there is no such file.
pub fn read_people(file: &Path) -> Result<People, String> {
    let file = beside(file, ".people");
    match std::fs::read(&file) {
        Ok(all) => people_from(&all).ok_or(format!("{} is damaged, or not who was in a voxel world", file.display())),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(People::new()),
        Err(e) => Err(format!("cannot read {}: {e}", file.display())),
    }
}

fn write_people(file: &Path, bytes: &[u8]) -> io::Result<()> {
    let to = beside(file, ".people");
    let new = beside(file, ".people.new");
    let mut f = File::create(&new)?;
    f.write_all(bytes)?;
    f.sync_all()?;
    std::fs::rename(&new, to)
}

enum Job {
    World(Moment),
    People(Vec<u8>),
    /// Answers when everything before it is written.
    Settle(Sender<()>),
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
    to: Option<Sender<Job>>,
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
        let (to, jobs) = channel::<Job>();
        let (say, done) = channel();
        let file = file.to_owned();
        let thread = std::thread::spawn(move || {
            for job in jobs {
                let m = match job {
                    Job::World(m) => m,
                    Job::People(bytes) => {
                        // Told with the world's next save, or when asked to wait: a word of its own would
                        // look like a save of the world done.
                        if let Err(e) = write_people(&file, &bytes) {
                            eprintln!("cannot save who is here beside {}: {e}", file.display());
                        }
                        continue;
                    }
                    Job::Settle(done) => {
                        let _ = done.send(());
                        continue;
                    }
                };
                let changes = m.world.changes_from(&base, m.keys);
                let how = write(&file, untouched, &m.felled, &changes).map(|()| changes.len()).map_err(|e| format!("cannot save to {}: {e}", file.display()));
                if say.send((m.ops, how)).is_err() {
                    break;
                }
            }
        });
        Ok(Keeper { to: Some(to), done, thread: Some(thread), busy: false, kept: 0, _lock: lock })
    }

    /// Waits until who is remembered is written.
    pub fn settle(&mut self) {
        let (say, done) = channel();
        if self.to.as_ref().unwrap().send(Job::Settle(say)).is_ok() {
            let _ = done.recv();
        }
    }

    /// Whether it can take another.
    pub fn ready(&self) -> bool {
        !self.busy
    }

    pub fn save(&mut self, m: Moment) {
        self.busy = self.to.as_ref().unwrap().send(Job::World(m)).is_ok();
    }

    /// Writes who is remembered (`people_bytes`), after whatever is already on its way.
    pub fn people(&mut self, bytes: Vec<u8>) {
        let _ = self.to.as_ref().unwrap().send(Job::People(bytes));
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

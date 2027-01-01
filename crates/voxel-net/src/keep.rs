//! The world on disk: what has been done to the ground since it was made, and nothing else, so a save is as big as
//! the digging. Written by a thread of its own, to a file beside the old one that then takes its place: whatever
//! stops the server in the middle of it, one whole save is there.
//!
//! The file: `VOXELS2\n`, the untouched ground's digest (u64), a sum of the rest (u64), the trees that are down,
//! then `terrain::changes`. A country is kept by region (`VOXELS3\n`): that file holds only the trees, and the
//! ground is in `<file>.d/<rx>_<ry>`, a file for each 256 units square with anything changed in it, of which a
//! save writes only those changed since the last. Beside it, `<file>.people`: who has been here and how they left (`Kept`).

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
/// Kept by region: the trees that are down here, the ground in `<file>.d/<rx>_<ry>`.
const MAGIC_3: &[u8; 8] = b"VOXELS3\n";
const REGION_MAGIC: &[u8; 8] = b"VOXREGN1";
const MAGIC_1: &[u8; 8] = b"VOXELS1\n";

/// A tree that is down: its number, the column it stood in, and 1 for a stump left or 2 for none.
pub type Down = (u32, i32, i32, u8);

/// The changed ground at a moment, and which chunks of it to write.
pub struct Moment {
    pub world: World,
    pub keys: Vec<Key>,
    pub ops: u32,
    pub felled: Vec<Down>,
    /// For a world kept by region: the regions to write, with the chunks of each that are changed. `keys` is
    /// then all of those.
    pub regions: Option<Vec<(Region, Vec<Key>)>>,
}

fn sum(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, b| (h ^ *b as u64).wrapping_mul(0x0000_0100_0000_01b3))
}

/// A region of a country's save: this many columns of chunks each way (256 units), in a file of its own.
pub const REGION: i32 = 16;
pub type Region = (i32, i32);

pub fn region_of(k: Key) -> Region {
    (k.0.div_euclid(REGION), k.1.div_euclid(REGION))
}

fn region_dir(file: &Path) -> PathBuf {
    beside(file, ".d")
}

fn region_file(file: &Path, r: Region) -> PathBuf {
    region_dir(file).join(format!("{}_{}", r.0, r.1))
}

/// How long since a region of a save was last written, which is how long since anything was done in it.
pub fn region_age(file: &Path, r: Region) -> Option<std::time::Duration> {
    std::fs::metadata(region_file(file, r)).ok()?.modified().ok()?.elapsed().ok()
}

/// What a save holds.
pub struct Saved {
    pub felled: Vec<Down>,
    pub changes: Vec<u8>,
    /// Whether it is kept by region: if not, it will be from its next save.
    pub by_region: bool,
    /// The regions it has, each whole and of this ground: read when somebody comes near (`read_region`).
    pub regions: Vec<Region>,
}

/// What was changed in a region of a save kept by region: nothing, if it has no such region.
pub fn read_region(file: &Path, r: Region, untouched: u64) -> Result<Vec<u8>, String> {
    let f = region_file(file, r);
    match std::fs::read(&f) {
        Ok(all) => Ok(opened(&all, &[REGION_MAGIC], untouched, &f)?.1.to_vec()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(format!("cannot read {}: {e}", f.display())),
    }
}

/// A header, a sum of the rest, and the rest: what it holds, if it is whole and of this ground.
fn opened<'a>(all: &'a [u8], magics: &[&[u8; 8]], untouched: u64, file: &Path) -> Result<(usize, &'a [u8]), String> {
    let number = |at: usize| all.get(at..at + 8).map(|b| u64::from_le_bytes(b.try_into().unwrap()));
    let which = magics.iter().position(|m| all.get(..8) == Some(&m[..]));
    match (which, number(8), number(16)) {
        (Some(which), Some(ground), Some(added)) if added == sum(&all[24..]) => {
            if ground != untouched {
                return Err(format!("{} was dug in other ground than this server makes (terrain::demo has changed since)", file.display()));
            }
            Ok((which, &all[24..]))
        }
        _ => Err(format!("{} is damaged, or not a voxel world", file.display())),
    }
}

/// What is in a save made on this ground, or why it cannot be used. `None` if there is none yet.
pub fn read(file: &Path, untouched: u64) -> Result<Option<Saved>, String> {
    let cannot = |f: &Path, e: io::Error| format!("cannot read {}: {e}", f.display());
    let all = match std::fs::read(file) {
        Ok(v) => v,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(cannot(file, e)),
    };
    let (which, body) = opened(&all, &[MAGIC_3, MAGIC, MAGIC_1], untouched, file)?;
    let damaged = || format!("{} is damaged, or not a voxel world", file.display());
    let mut felled = Vec::new();
    let mut at = 0;
    if which != 2 {
        let n = body.get(..4).map(|b| u32::from_le_bytes(b.try_into().unwrap())).ok_or_else(damaged)? as usize;
        at = 4;
        for _ in 0..n {
            let b = body.get(at..at + 13).ok_or_else(damaged)?;
            let n = |i: usize| u32::from_le_bytes(b[i * 4..i * 4 + 4].try_into().unwrap());
            felled.push((n(0), n(1) as i32, n(2) as i32, b[12]));
            at += 13;
        }
    }
    let changes = body[at..].to_vec();
    let mut regions = Vec::new();
    if which == 0 {
        // The ground is in the regions beside it: each whole, or the save is not to be used.
        let dir = region_dir(file);
        let mut files: Vec<PathBuf> = match std::fs::read_dir(&dir) {
            Ok(d) => d.filter_map(|e| Some(e.ok()?.path())).filter(|p| p.extension().is_none()).collect(),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Vec::new(),
            Err(e) => return Err(cannot(&dir, e)),
        };
        files.sort();
        for f in files {
            // Looked at now, so a save that cannot be used is refused before anybody is in it; taken up later.
            let all = std::fs::read(&f).map_err(|e| cannot(&f, e))?;
            opened(&all, &[REGION_MAGIC], untouched, &f)?;
            let name = f.file_name().and_then(|n| n.to_str()).unwrap_or("");
            let r = name.split_once('_').and_then(|(x, y)| Some((x.parse().ok()?, y.parse().ok()?)));
            regions.push(r.ok_or(format!("{} is not a region of a voxel world", f.display()))?);
        }
    }
    Ok(Some(Saved { felled, changes, by_region: which == 0, regions }))
}

/// What is remembered of somebody between visits: where they stood, what they carried, what they had made and
/// knew. Kept by their identity's public key, which only they can prove is theirs.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Kept {
    pub at: Vec3,
    pub bag: Bag,
    pub kit: Kit,
    pub health: f32,
}
pub type People = HashMap<[u8; 32], Kept>;

const PEOPLE_MAGIC: &[u8; 8] = b"VOXFOLK2";
/// From before health was kept: everybody in it is well.
const PEOPLE_MAGIC_1: &[u8; 8] = b"VOXFOLK1";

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
        body.extend_from_slice(&k.health.to_le_bytes());
    }
    let mut out = PEOPLE_MAGIC.to_vec();
    out.extend_from_slice(&sum(&body).to_le_bytes());
    out.extend(body);
    out
}

fn people_from(all: &[u8]) -> Option<People> {
    let old = all.get(..8)? == PEOPLE_MAGIC_1;
    if !(old || all.get(..8)? == PEOPLE_MAGIC) || u64::from_le_bytes(all.get(8..16)?.try_into().ok()?) != sum(&all[16..]) {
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
        let mut k = Kept { at: [f(&p[..4]), f(&p[4..8]), f(&p[8..])], bag: [0.0; terrain::demo::MATERIALS], kit: Kit::default(), health: 100.0 };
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
        if !old {
            // Nobody is kept fallen: they would have woken where everybody begins.
            let h = f(take(4)?);
            k.health = if h.is_finite() { h.clamp(1.0, 100.0) } else { 100.0 };
        }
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

fn put(file: &Path, magic: &[u8; 8], untouched: u64, body: &[u8]) -> io::Result<()> {
    let new = beside(file, ".new");
    let mut f = File::create(&new)?;
    f.write_all(magic)?;
    f.write_all(&untouched.to_le_bytes())?;
    f.write_all(&sum(body).to_le_bytes())?;
    f.write_all(body)?;
    f.sync_all()?;
    std::fs::rename(&new, file)
}

fn felled_bytes(felled: &[Down]) -> Vec<u8> {
    let mut body = (felled.len() as u32).to_le_bytes().to_vec();
    for (id, cx, cy, how) in felled {
        body.extend_from_slice(&id.to_le_bytes());
        body.extend_from_slice(&cx.to_le_bytes());
        body.extend_from_slice(&cy.to_le_bytes());
        body.push(*how);
    }
    body
}

/// A world in one file: all of it written each time.
fn write(file: &Path, untouched: u64, felled: &[Down], changes: &[u8]) -> io::Result<()> {
    let mut body = felled_bytes(felled);
    body.extend_from_slice(changes);
    put(file, MAGIC, untouched, &body)
}

/// A world by region: each region that has changed in a file of its own (none, if nothing in it is changed any
/// more), then the file that says it is such a world and which trees are down. Returns the bytes written.
fn write_regions(file: &Path, untouched: u64, m: &Moment, base: &World, regions: &[(Region, Vec<Key>)]) -> io::Result<usize> {
    std::fs::create_dir_all(region_dir(file))?;
    let mut bytes = 0;
    for (r, keys) in regions {
        let changes = m.world.changes_from(base, keys.iter().copied());
        let to = region_file(file, *r);
        if changes.is_empty() {
            match std::fs::remove_file(&to) {
                Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
                _ => {}
            }
        } else {
            put(&to, REGION_MAGIC, untouched, &changes)?;
            bytes += changes.len();
        }
    }
    let felled = felled_bytes(&m.felled);
    put(file, MAGIC_3, untouched, &felled)?;
    Ok(bytes + felled.len())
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
                let how = match &m.regions {
                    Some(regions) => write_regions(&file, untouched, &m, &base, regions),
                    None => {
                        let changes = m.world.changes_from(&base, m.keys.iter().copied());
                        write(&file, untouched, &m.felled, &changes).map(|()| changes.len())
                    }
                }
                .map_err(|e| format!("cannot save to {}: {e}", file.display()));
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

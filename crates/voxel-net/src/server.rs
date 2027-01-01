//! The one that decides: holds the ground, steps every body, and tells everybody what is near them.

use crate::keep::{self, Down, Keeper, Kept, Moment, People};
use crate::msg::{key, pitch_of, yaw_of, Face, Frame, FromClient, FromServer, Input, Op, Other, State, PEOPLE_MOST, SLUMP};
use crate::{content_hash, ground_id, Land, DT, HZ};
use proto::secure::{addr_bytes, data_sid, ServerKeys, Session, GUEST};
use proto::wire::{kind, reject};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet, VecDeque};
use std::io;
use std::net::{SocketAddr, SocketAddrV4, ToSocketAddrs, UdpSocket};
use std::path::Path;
use std::sync::Arc;
use terrain::body::{look, Body, Place, Pool, Wish, RADIUS};
use terrain::land::Tree;
use terrain::{Key, Kind, Vec3, World, CHUNK};

/// Steps between what everybody is told: 30 times a second.
const TELL_EVERY: u32 = 2;
/// Steps without a word before somebody is taken to have gone.
const GONE_AFTER: u32 = 10 * HZ;
/// A body whose player has not been heard from for this many steps is stepped with no keys down, so nobody hangs in
/// the air by saying nothing.
const IDLE_AFTER: u32 = HZ / 2;
/// How many inputs may be waiting. More are dropped: a player that far behind is put right by the next state.
const WAITING_MOST: usize = 30;
/// Steps between one use of a tool and the next, how far it reaches and the sizes of brush.
const TOOL_EVERY: u32 = 7;
/// Steps between one block laid and the next, with the button held: 0.3 s, as a game alone has it.
const BLOCK_EVERY: u32 = 18;
const REACH: f32 = 6.0;
const BRUSH: (f32, f32) = (0.5, 6.0);
/// An axe reaches less far than a pick, and a blow of it takes this many steps.
const AXE_REACH: f32 = 3.2;
const AXE_EVERY: u32 = 37;
/// The fewest steps between two things one player says.
const TALK_EVERY: u32 = 15;
/// Somebody this near one who makes a thing learns how it is made.
const TEACH_REACH: f32 = 5.0;
/// Loose ground slumps at this many places at once, this often, this much, and for no longer than this.
const SITES_MOST: usize = 24;
const SLUMP_EVERY: u32 = 3;
const SLUMP_ROUNDS: u8 = 3;
const SLUMP_CALLS: u32 = 400;
/// What was done to the ground is sent on ahead of what a player is known to have, this many bytes at most, and
/// when nothing more of it is heard to have arrived for this many steps it is sent again from there.
const AHEAD_MOST: u32 = 96 << 10;
const AGAIN_AFTER: u32 = HZ / 3;
/// A part they say was lost on the way (later parts have come) is sent again at once, and again after this many
/// steps if it is still wanting.
const MEND_AFTER: u32 = HZ / 6;
/// States to a player in one telling, when there is that much waiting for them; and when there is a great deal,
/// as on coming into a much dug country.
const STATES_MOST: usize = 3;
/// Steps between tellings of who the others are to look at.
const WHO_EVERY: u32 = 30;
const STATES_FLOOD: usize = 16;
/// A player with this much waiting for them is let go: they join again with the ground as it is.
const BEHIND_MOST: usize = 64 << 20;
/// Nobody digs below this, or builds higher than this over the top of the land: the ground kept stays bounded.
const FLOOR: f32 = 2.0;
const OVER_TOP: f32 = 16.0;
/// Steps between saves, when there is anything to save.
const SAVE_EVERY: u32 = 10 * HZ;
/// Landing faster than this hurts (a drop of about 4.6 units), by this much for each unit a second over.
const FALL_HARMS: f32 = 9.5;
const FALL_HARM: f32 = 8.0;
/// How long a breath lasts with the head under, what the water then does a second, and how fast breath comes back.
const BREATH_SECS: f32 = 22.0;
const DROWN_HARM: f32 = 14.0;
/// Unhurt this long, health mends, by this much a second.
const MEND_UNHURT: u32 = 6 * HZ;
const MEND: f32 = 2.5;
/// How often each is looked at for breath and mending, and how long the fallen lie before they wake.
const FARE_EVERY: u32 = HZ / 4;
const DOWN_FOR: u32 = HZ * 8 / 5;

/// In a country somebody is told of what is done within this many columns of chunks of them (16 m each), and goes
/// on being told of a column until it is further than `FAR`. Ground changed nearer than `NEAR` while they were away
/// is sent as it stands when they come back.
pub const NEAR: i32 = 14;
pub const FAR: i32 = 16;
/// The ground a body stands on is held this many columns round it, and that many made in a step.
const HOLD: i32 = 2;
const MAKE_MOST: usize = 2;
/// Steps between looks at who is near what, and between sendings of ground that could not be sent as changes.
const LOOK_EVERY: u32 = HZ / 4;
const FRESH_EVERY: u32 = HZ / 2;
/// In a country nobody is told of people further off than this.
const SEEN_TO: f32 = 600.0;

type Col = (i32, i32);

struct Player {
    id: u16,
    /// What they are called and look like, as they last said.
    face: Face,
    /// Their own face, a picture, once all of it has come; and what has come of one on its way (what stands for
    /// it, how long it will be, its bytes so far).
    pic: Vec<u8>,
    pic_in: (u32, u16, Vec<u8>),
    /// The number of the last thing they said that was taken, and the tick it was said on.
    talked: (u32, u32),
    addr: SocketAddrV4,
    client_pub: [u8; 32],
    /// Who they say they are (`GUEST`: nobody, and nothing is remembered), and whether they have shown it: a
    /// session made for an identity can only be used by whoever holds its secret, so the first packet that
    /// opens is the proof.
    who: [u8; 32],
    proven: bool,
    accept: Vec<u8>,
    session: Session,
    heard: u32,
    /// What was done to the ground near them, from `base` on: what they are not yet known to have. They are in
    /// the world once they have it as far as `ready`. `ahead` is how far it has been sent, `moved` when they were
    /// last heard to have more of it.
    out: VecDeque<u8>,
    base: u32,
    ready: u32,
    ahead: u32,
    moved: u32,
    /// Where what they lack ends, if they have later parts (`base` if not), and what was last sent again and when.
    gap: u32,
    mended: (u32, u32),
    /// The columns they have as they are, and chunks of those they are to be sent whole.
    known: HashSet<Col>,
    stale: BTreeSet<Key>,
    looked: u32,
    /// Whether the ground under them is held.
    placed: bool,
    body: Body,
    waiting: VecDeque<(u32, Input)>,
    /// The last input taken in, and the last stepped by.
    taken: u32,
    done: u32,
    /// Steps they may take: one more each tick, so keys sent faster than time passes gain nothing.
    allowed: f32,
    last: Input,
    tool_wait: u32,
    /// What they carry of each material: what they have dug, less what they have built with.
    bag: terrain::bag::Bag,
    /// The tree they are felling, and how many blows it has had.
    chop: (u32, u32),
    /// What they have made and know.
    kit: terrain::craft::Kit,
    /// How they are, of a hundred, and the breath they have left of a hundred; when they were last hurt; and,
    /// fallen, the tick at which they wake where everybody begins (0: on their feet).
    health: f32,
    breath: f32,
    hurt_at: u32,
    down: u32,
}

impl Player {
    /// Hurt by so much. With none left they are down, and lie there a moment.
    fn harm(&mut self, much: f32, tick: u32) {
        if self.down != 0 || much <= 0.0 {
            return;
        }
        self.health = (self.health - much).max(0.0);
        self.hurt_at = tick;
        if self.health <= 0.0 {
            self.down = tick + DOWN_FOR;
        }
    }
    fn is_in(&self) -> bool {
        self.base.wrapping_sub(self.ready) < u32::MAX / 2
    }
    fn push(&mut self, f: &Frame) {
        let mut b = Vec::new();
        f.put(&mut b);
        self.out.extend(b);
    }
}

/// Somewhere loose ground is still slumping.
struct Site {
    at: Vec3,
    radius: f32,
    wait: u32,
    calls: u32,
}

pub struct Server {
    sock: UdpSocket,
    keys: ServerKeys,
    hash: u64,
    land: Land,
    country: Option<Arc<terrain::land::Land>>,
    top: f32,
    start: [f32; 2],
    /// Where the trader stands, in a country.
    post: Option<Vec3>,
    base: Arc<World>,
    keeper: Option<Keeper>,
    /// Everybody who has been here as somebody, and how they left; and whether that is yet to be written.
    people: People,
    people_new: bool,
    /// The regions of a country changed since they were last written, and those being written now.
    unsaved: HashSet<keep::Region>,
    sending: HashSet<keep::Region>,
    /// Regions with changes in memory, and those with changes only on disk (taken up when somebody comes near);
    /// one that could not be read is `broken`, and left alone. `file` is where, and the ground's number.
    awake: HashSet<keep::Region>,
    asleep: HashSet<keep::Region>,
    broken: HashSet<keep::Region>,
    file: Option<(std::path::PathBuf, u64)>,
    pub world: World,
    pool: Option<Pool>,
    /// Every chunk that is not as it was made; by column; and each as it is sent, until it changes again.
    changed: BTreeSet<Key>,
    by_col: HashMap<Col, BTreeSet<Key>>,
    sent_as: HashMap<Key, Arc<Vec<u8>>>,
    /// Trees that are down: 1 for a stump left, 2 for none.
    felled: HashMap<u32, (Col, u8)>,
    /// The blocks of a castle still to lay (`terrain::castle`), lowest first.
    raising: std::collections::VecDeque<Op>,
    /// What has been said and not yet passed on: who, and what.
    said: Vec<(u16, String)>,
    felled_in: HashMap<Col, Vec<u32>>,
    /// When each came down, by the tick (one down before the server started: when it started): it grows again.
    felled_at: HashMap<u32, u32>,
    /// How long one stays down: three days of the world's clock (an hour), unless a test says otherwise.
    pub regrow_ticks: u32,
    /// And how many columns off anybody must be for it to come up unseen.
    pub regrow_clear: i32,
    /// Diggings nobody has worked for this long fall in (`cave_in`): a week, unless a test says otherwise.
    pub cave_secs: u64,
    /// Chunks that have fallen in since the server started, by column: whoever comes near is told each is as
    /// the land made it, for they may hold it as it was dug. And when each region was last looked over.
    fallen: HashMap<Col, Vec<Key>>,
    looked_over: HashMap<keep::Region, u32>,
    /// Water let in to diggings, by column: when worked out, where, and whether nothing near has changed since.
    /// And the columns with no water near enough to come.
    wet: HashMap<Col, (u32, Arc<HashMap<(i32, i32), f32>>, bool)>,
    dry: HashSet<Col>,
    trees: HashMap<Col, Arc<Vec<Tree>>>,
    made: u32,
    players: BTreeMap<u32, Player>,
    sites: Vec<Site>,
    next_sid: u32,
    pub tick: u32,
    /// How many may be in at once. Each is told of the nearest `PEOPLE_MOST - 1` others.
    pub most: usize,
    /// Building costs nothing: nobody needs to have dug what they build with.
    pub free: bool,
    /// Lines worth printing.
    pub news: Vec<String>,
}

fn col_of(voxel: f32, x: f32, y: f32) -> Col {
    let edge = CHUNK as f32 * voxel;
    ((x / edge).floor() as i32, (y / edge).floor() as i32)
}

fn apart(a: Col, b: Col) -> i32 {
    (a.0 - b.0).abs().max((a.1 - b.1).abs())
}

impl Server {
    pub fn new(listen: impl ToSocketAddrs, keys: ServerKeys, land: Land) -> io::Result<Server> {
        let sock = UdpSocket::bind(listen)?;
        sock.set_nonblocking(true)?;
        let base = Arc::new(land.make());
        let country = base.land().cloned().map(Arc::new);
        let (top, start, pool) = match &country {
            Some(c) => (terrain::land::TOP, [c.start()[0], c.start()[1]], None),
            None => {
                let l = land.layout();
                (l.top, [l.cave[0][0] - 9.0, l.cave[0][1]], Some(Pool::find(&base, l.hollow, l.top)))
            }
        };
        Ok(Server {
            sock,
            keys,
            hash: content_hash(&base),
            land,
            post: country.as_ref().map(|c| c.post()),
            country,
            top,
            start,
            pool,
            world: (*base).clone(),
            base,
            keeper: None,
            people: People::new(),
            people_new: false,
            unsaved: HashSet::new(),
            sending: HashSet::new(),
            awake: HashSet::new(),
            asleep: HashSet::new(),
            broken: HashSet::new(),
            file: None,
            changed: BTreeSet::new(),
            by_col: HashMap::new(),
            sent_as: HashMap::new(),
            felled: HashMap::new(),
            raising: Default::default(),
            said: Vec::new(),
            felled_in: HashMap::new(),
            felled_at: HashMap::new(),
            regrow_ticks: 3 * 1200 * 60,
            regrow_clear: 2,
            cave_secs: 7 * 24 * 3600,
            fallen: HashMap::new(),
            wet: HashMap::new(),
            dry: HashSet::new(),
            looked_over: HashMap::new(),
            trees: HashMap::new(),
            made: 0,
            players: BTreeMap::new(),
            sites: Vec::new(),
            next_sid: 1,
            tick: 0,
            most: PEOPLE_MOST,
            free: false,
            news: Vec::new(),
        })
    }

    pub fn addr(&self) -> io::Result<SocketAddr> {
        self.sock.local_addr()
    }
    pub fn public_key(&self) -> [u8; 32] {
        self.keys.public
    }
    /// How many changes have been made to the ground, trees felled among them.
    pub fn ops_made(&self) -> u32 {
        self.made
    }
    /// Everybody in the world: their number and body.
    pub fn people(&self) -> Vec<(u16, Body)> {
        self.players.values().filter(|p| p.is_in()).map(|p| (p.id, p.body)).collect()
    }
    /// What somebody carries of each material, in cubic units.
    pub fn bag_of(&self, id: u16) -> Option<terrain::bag::Bag> {
        self.players.values().find(|p| p.id == id).map(|p| p.bag)
    }
    /// How many seats are taken, those still being sent the ground among them.
    /// How somebody is, of a hundred: none is fallen.
    pub fn health_of(&self, id: u16) -> Option<f32> {
        self.players.values().find(|p| p.id == id).map(|p| if p.down != 0 { 0.0 } else { p.health })
    }
    /// What somebody has made and knows.
    pub fn kit_of(&self, id: u16) -> Option<terrain::craft::Kit> {
        self.players.values().find(|p| p.id == id).map(|p| p.kit)
    }
    pub fn seats(&self) -> usize {
        self.players.len()
    }
    /// Whether loose ground is still on the move.
    pub fn slumping(&self) -> bool {
        !self.sites.is_empty()
    }
    /// The chunks that are not as they were made.
    pub fn changed(&self) -> Vec<Key> {
        self.changed.iter().copied().collect()
    }
    /// The trees that are down.
    pub fn felled(&self) -> Vec<u32> {
        self.felled.keys().copied().collect()
    }
    /// Whether somebody is told of what is done in a column, and how much is waiting to be sent to them.
    pub fn knows(&self, id: u16, col: (i32, i32)) -> bool {
        self.country.is_none() || self.players.values().any(|p| p.id == id && p.known.contains(&col))
    }
    pub fn waiting_for(&self, id: u16) -> usize {
        self.players.values().find(|p| p.id == id).map_or(0, |p| p.out.len() + p.stale.len())
    }
    /// Gives somebody so much of a material: for trying things, and for whoever runs the world.
    pub fn give(&mut self, id: u16, material: u8, much: f32) {
        if let Some(p) = self.players.values_mut().find(|p| p.id == id) {
            p.bag[material as usize] = (p.bag[material as usize] + much).clamp(0.0, 60000.0);
        }
    }
    /// Where the trader stands, in a country.
    pub fn post(&self) -> Option<Vec3> {
        self.post
    }
    /// Puts somebody elsewhere: for trying things, and for whoever runs the world.
    pub fn put(&mut self, id: u16, at: Vec3) {
        if let Some(p) = self.players.values_mut().find(|p| p.id == id) {
            p.body = Body::at(at);
            p.placed = false;
        }
    }

    /// Keeps the world in a file: takes up what is in it, and saves to it from now on. Before anybody joins.
    /// Returns whether there was a world there. A file that cannot be used is left as it is.
    pub fn keep_in(&mut self, file: &Path) -> Result<bool, String> {
        let untouched = ground_id(&self.base);
        // Its lock first: nobody else is to write what is about to be read.
        let keeper = Keeper::new(file, self.base.clone(), untouched)?;
        let saved = keep::read(file, untouched)?;
        self.unsaved.clear();
        self.people = keep::read_people(file)?;
        if let Some(keep::Saved { felled, changes, regions, .. }) = &saved {
            // A country in one file is taken up whole, and goes into regions at its next save. One kept by
            // region is left on disk: each region is taken up when somebody comes near it (`wake`).
            let dirty = self.world.take_changes(changes).ok_or(format!("{} makes no sense", file.display()))?;
            self.note(dirty);
            self.asleep = regions.iter().copied().collect();
            for &(id, cx, cy, how) in felled {
                self.felled.insert(id, ((cx, cy), how));
                self.felled_in.entry((cx, cy)).or_default().push(id);
            }
            self.world.tidy();
        }
        if self.country.is_some() {
            self.file = Some((file.to_owned(), untouched));
        }
        self.keeper = Some(keeper);
        Ok(saved.is_some())
    }

    /// Takes up what was changed in a region that is on disk and not in memory.
    fn wake(&mut self, r: keep::Region) {
        if !self.asleep.remove(&r) {
            return;
        }
        let Some((file, untouched)) = self.file.clone() else { return };
        let was_unsaved = self.unsaved.contains(&r);
        let took = keep::read_region(&file, r, untouched).and_then(|changes| self.world.take_changes(&changes).ok_or(format!("region {r:?} of {} makes no sense", file.display())));
        match took {
            Ok(dirty) => {
                self.note(dirty);
                // It is as it is on disk.
                if !was_unsaved {
                    self.unsaved.remove(&r);
                }
            }
            Err(e) => {
                // It was whole when the server started. Left as it is on disk, and never written over.
                self.broken.insert(r);
                self.news.push(e);
            }
        }
    }

    /// Takes up every region the save has: for looking at all of a world at once.
    pub fn wake_all(&mut self) {
        for r in self.asleep.clone() {
            self.wake(r);
        }
    }

    /// The regions that come within sight of a column: all that somebody standing there is told of.
    fn regions_near(c: Col) -> impl Iterator<Item = keep::Region> {
        let (lo, hi) = (keep::region_of((c.0 - FAR - 1, c.1 - FAR - 1, 0)), keep::region_of((c.0 + FAR + 1, c.1 + FAR + 1, 0)));
        (lo.0..=hi.0).flat_map(move |x| (lo.1..=hi.1).map(move |y| (x, y)))
    }

    fn wake_near(&mut self, c: Col) {
        if !self.asleep.is_empty() {
            for r in Self::regions_near(c) {
                self.wake(r);
            }
        }
    }

    /// Lets go of regions nobody is near, once they are on disk as they stand: a country much dug is then in
    /// memory only where somebody is.
    fn sleep(&mut self) {
        if self.file.is_none() || self.keeper.is_none() || self.awake.is_empty() {
            return;
        }
        let voxel = self.land.voxel;
        let wanted: HashSet<keep::Region> = self.players.values().flat_map(|p| Self::regions_near(col_of(voxel, p.body.pos[0], p.body.pos[1]))).collect();
        let edge = keep::REGION;
        let idle: Vec<keep::Region> = self.awake.iter().copied().filter(|r| !wanted.contains(r) && !self.unsaved.contains(r) && !self.sending.contains(r) && !self.broken.contains(r)).collect();
        for r in idle {
            // Not while its ground is still coming to rest.
            if self.sites.iter().any(|s| keep::region_of((col_of(voxel, s.at[0], s.at[1]).0, col_of(voxel, s.at[0], s.at[1]).1, 0)) == r) {
                continue;
            }
            let mut keys = Vec::new();
            for x in r.0 * edge..(r.0 + 1) * edge {
                keys.extend(self.changed.range((x, r.1 * edge, i32::MIN)..(x, (r.1 + 1) * edge, i32::MIN)).copied());
            }
            for k in &keys {
                self.changed.remove(k);
                self.sent_as.remove(k);
                if self.by_col.remove(&(k.0, k.1)).is_some() {
                    self.world.forget_column(k.0, k.1);
                }
            }
            self.awake.remove(&r);
            if !keys.is_empty() {
                self.asleep.insert(r);
            }
        }
    }

    /// Takes note of how somebody is, for when they come back. Only of those who have shown who they are.
    fn remember(&mut self, sid: u32) {
        let Some(p) = self.players.get(&sid).filter(|p| p.proven && p.who != GUEST) else { return };
        // Somebody lying fallen is kept as they will wake: where everybody begins, and well.
        let now = if p.down != 0 { Kept { at: self.spot(p.id), bag: p.bag, kit: p.kit, health: 100.0 } } else { Kept { at: p.body.pos, bag: p.bag, kit: p.kit, health: p.health } };
        if self.people.insert(p.who, now) != Some(now) {
            self.people_new = true;
        }
    }

    /// Who is remembered, and how.
    pub fn remembered(&self) -> &People {
        &self.people
    }

    fn save_people(&mut self) {
        let sids: Vec<u32> = self.players.keys().copied().collect();
        for sid in sids {
            self.remember(sid);
        }
        if let Some(k) = self.keeper.as_mut().filter(|_| self.people_new) {
            k.people(keep::people_bytes(&self.people));
            self.people_new = false;
        }
    }

    fn save(&mut self) {
        self.save_people();
        let ops = self.made;
        let Some(k) = &mut self.keeper else { return };
        if k.ready() && k.kept != ops {
            let felled: Vec<Down> = self.felled.iter().map(|(id, (c, how))| (*id, c.0, c.1, *how)).collect();
            // A country by region, and only the regions changed since they were last written; a square whole.
            let regions = self.country.is_some().then(|| {
                self.sending = std::mem::take(&mut self.unsaved);
                let mut all: Vec<_> = self.sending.iter().copied().filter(|r| !self.broken.contains(r)).collect();
                all.sort();
                let edge = keep::REGION;
                all.into_iter()
                    .map(|r| {
                        let mut keys = Vec::new();
                        for x in r.0 * edge..(r.0 + 1) * edge {
                            keys.extend(self.changed.range((x, r.1 * edge, i32::MIN)..(x, (r.1 + 1) * edge, i32::MIN)).copied());
                        }
                        (r, keys)
                    })
                    .collect::<Vec<_>>()
            });
            let keys: Vec<Key> = match &regions {
                Some(r) => r.iter().flat_map(|(_, keys)| keys.iter().copied()).collect(),
                None => self.changed.iter().copied().collect(),
            };
            k.save(Moment { world: self.world.only(&keys), keys, ops, felled, regions });
        }
    }

    /// A save has been heard of: the regions it was to write are written, or still to write.
    fn written(&mut self, how: &Option<Result<usize, String>>) {
        match how {
            Some(Ok(_)) => self.sending.clear(),
            Some(Err(_)) => self.unsaved.extend(self.sending.drain()),
            None => {}
        }
    }

    /// Saves what is not saved yet and waits until it is.
    pub fn save_now(&mut self) -> Result<(), String> {
        // One may be on its way, of the ground as it was a moment ago.
        for _ in 0..2 {
            let how = self.keeper.as_mut().and_then(Keeper::wait);
            self.written(&how);
            self.save();
        }
        let how = self.keeper.as_mut().and_then(Keeper::wait);
        self.written(&how);
        if let Some(k) = &mut self.keeper {
            k.settle();
        }
        match how {
            Some(Err(e)) => Err(e),
            _ => Ok(()),
        }
    }

    /// Takes note of chunks that may have changed; which of them have.
    fn note(&mut self, dirty: Vec<Key>) -> Vec<Key> {
        // In a country the world knows what was written; a square is held against the ground as it was made
        // when it is sent, so a chunk only looked at costs a look.
        let touched: Vec<Key> = if self.country.is_some() { dirty.into_iter().filter(|k| self.world.is_edited(*k)).collect() } else { dirty };
        for k in &touched {
            // Water by it may have somewhere new to go, or have lost it.
            if !self.wet.is_empty() {
                for (dx, dy) in (-2..=2).flat_map(|x| (-2..=2).map(move |y| (x, y))) {
                    if let Some(w) = self.wet.get_mut(&(k.0 + dx, k.1 + dy)) {
                        w.2 = false;
                    }
                }
            }
            self.awake.insert(keep::region_of(*k));
            self.unsaved.insert(keep::region_of(*k));
            self.changed.insert(*k);
            self.by_col.entry((k.0, k.1)).or_default().insert(*k);
            self.sent_as.remove(k);
        }
        touched
    }

    /// A chunk as it is sent: what of it is not as it was made.
    fn chunk_as_sent(&mut self, key: Key) -> Arc<Vec<u8>> {
        if let Some(b) = self.sent_as.get(&key) {
            return b.clone();
        }
        let b = Arc::new(self.world.changes_from(&self.base, [key]));
        if self.sent_as.len() > 4096 {
            self.sent_as.clear();
        }
        self.sent_as.insert(key, b.clone());
        b
    }

    /// Changes the ground, and tells those near.
    pub fn change(&mut self, op: Op) -> bool {
        if !self.asleep.is_empty() {
            // What is on disk there first: the change is to the ground as it stands.
            let [lo, hi] = self.world.columns_of(op.at, op.reach());
            for r in [keep::region_of((lo[0], lo[1], 0)), keep::region_of((hi[0], lo[1], 0)), keep::region_of((lo[0], hi[1], 0)), keep::region_of((hi[0], hi[1], 0))] {
                self.wake(r);
            }
        }
        let dirty = op.apply(&mut self.world);
        if dirty.is_empty() {
            return false;
        }
        let touched = self.note(dirty);
        self.made += 1;
        let [lo, hi] = self.world.columns_of(op.at, op.reach());
        for p in self.players.values_mut() {
            if self.country.is_none() {
                p.push(&Frame::Op(op));
                continue;
            }
            // Somebody who has all the ground it touches as it was makes the same change. Somebody who has part
            // of it is sent what became of that part.
            let has = |c: Col| p.known.contains(&c);
            let cols = || (lo[0]..=hi[0]).flat_map(|x| (lo[1]..=hi[1]).map(move |y| (x, y)));
            if cols().all(has) && !touched.iter().any(|k| p.stale.contains(k)) {
                p.push(&Frame::Op(op));
            } else if cols().any(has) {
                let theirs: Vec<Key> = touched.iter().copied().filter(|k| p.known.contains(&(k.0, k.1))).collect();
                p.stale.extend(theirs);
            }
        }
        true
    }

    fn trees_in(&mut self, c: Col) -> Arc<Vec<Tree>> {
        if let Some(t) = self.trees.get(&c) {
            return t.clone();
        }
        if self.trees.len() > 8192 {
            self.trees.clear();
        }
        let t = Arc::new(self.country.as_ref().map_or(Vec::new(), |l| l.trees(c.0, c.1)));
        self.trees.insert(c, t.clone());
        t
    }

    /// A tree comes down, and its wood is whoever's brought it down.
    fn fell(&mut self, tree: &Tree, way: f32, roots: bool, sid: u32) {
        let col = tree.column(self.land.voxel);
        if self.felled.insert(tree.id, (col, 1 + roots as u8)).is_some() {
            return;
        }
        self.felled_in.entry(col).or_default().push(tree.id);
        self.felled_at.insert(tree.id, self.tick);
        self.made += 1;
        let op = Op::fell(tree.at, way, roots);
        for p in self.players.values_mut() {
            if p.known.contains(&col) {
                p.push(&Frame::Op(op));
            }
        }
        if let Some(p) = self.players.get_mut(&sid) {
            let wood = &mut p.bag[terrain::demo::WOOD as usize];
            *wood = (*wood + tree.wood()).min(60000.0);
            self.news.push(format!("player {} fells a tree for {:.0} wood", p.id, tree.wood()));
        }
    }

    /// Old diggings fall in. A region of the country that nobody is near, and in which nothing has been done
    /// for `cave_secs`, has its chunks under the ground put back as the land made them, seams and all: but not
    /// a chunk with anything built in it (a prop of timber holds a working open, and a cellar is a cellar), nor
    /// any chunk beside one, nor any that reaches the surface (the mouth of a shaft stays a pit). One region a
    /// time, and each looked over once a day at most.
    pub fn cave_in(&mut self) {
        let Some((file, _)) = self.file.clone() else { return };
        let Some(land) = self.country.clone() else { return };
        let (tick, day) = (self.tick, 24 * 3600 * HZ);
        let secs = self.cave_secs;
        let Some(r) = self.asleep.iter().copied().find(|r| {
            !self.broken.contains(r)
                && self.looked_over.get(r).map_or(true, |at| tick.wrapping_sub(*at) >= day)
                && keep::region_age(&file, *r).map_or(false, |age| age.as_secs() >= secs)
        }) else { return };
        self.looked_over.insert(r, tick);
        self.wake(r);
        if self.broken.contains(&r) {
            return;
        }
        let edge = keep::REGION;
        let mut keys: Vec<Key> = Vec::new();
        for x in r.0 * edge..(r.0 + 1) * edge {
            keys.extend(self.changed.range((x, r.1 * edge, i32::MIN)..(x, (r.1 + 1) * edge, i32::MIN)).copied());
        }
        let built: HashSet<Key> = keys.iter().copied().filter(|k| self.world.chunk(*k).map_or(false, |c| match c {
            terrain::chunk::Chunk::Uniform { material, .. } => terrain::demo::built(*material),
            terrain::chunk::Chunk::Dense { mat, .. } => mat.iter().any(|m| terrain::demo::built(*m)),
        })).collect();
        let side = CHUNK as f32 * self.land.voxel;
        let mut fell = 0;
        for k in keys {
            let held = (-1..=1).any(|x| (-1..=1).any(|y| (-1..=1).any(|z| built.contains(&(k.0 + x, k.1 + y, k.2 + z)))));
            let (x, y, top) = (k.0 as f32 * side, k.1 as f32 * side, (k.2 + 1) as f32 * side);
            let ground = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0), (0.5, 0.5)].iter().map(|(a, b)| land.height(x + a * side, y + b * side)).fold(f32::MAX, f32::min);
            if held || top > ground - 2.0 {
                continue;
            }
            self.world.reset(k);
            self.changed.remove(&k);
            self.sent_as.remove(&k);
            if let Some(col) = self.by_col.get_mut(&(k.0, k.1)) {
                col.remove(&k);
                if col.is_empty() {
                    self.by_col.remove(&(k.0, k.1));
                }
            }
            self.fallen.entry((k.0, k.1)).or_default().push(k);
            fell += 1;
        }
        if fell > 0 {
            self.unsaved.insert(r);
            self.made += 1;
            self.news.push(format!("old diggings fall in: {fell} chunks of region {r:?}"));
        }
    }

    /// Trees grow again: one down for `REGROW_TICKS` stands as it did, once nobody is near enough to see it
    /// come (a tree cannot well spring up in front of somebody). Those who hold its column are told.
    fn regrow(&mut self) {
        let voxel = self.land.voxel;
        let near: Vec<Col> = self.players.values().map(|p| col_of(voxel, p.body.pos[0], p.body.pos[1])).collect();
        let tick = self.tick;
        let clear = self.regrow_clear;
        let due: Vec<u32> = self.felled.iter().filter(|(id, (col, _))| {
            tick.wrapping_sub(*self.felled_at.get(*id).unwrap_or(&0)) >= self.regrow_ticks
                && !near.iter().any(|n| (n.0 - col.0).abs() <= clear && (n.1 - col.1).abs() <= clear)
        }).map(|(id, _)| *id).collect();
        for id in due {
            let Some((col, _)) = self.felled.remove(&id) else { continue };
            self.felled_at.remove(&id);
            if let Some(ids) = self.felled_in.get_mut(&col) {
                ids.retain(|i| *i != id);
            }
            self.made += 1;
            for p in self.players.values_mut() {
                if p.known.contains(&col) {
                    p.push(&Frame::Felled(id, 0));
                }
            }
            self.news.push(format!("tree {id} has grown again"));
        }
    }

    /// One step of the world: 60 a second.
    pub fn step(&mut self) {
        self.tick += 1;
        self.listen();
        self.hold();
        self.fare();
        let sids: Vec<u32> = self.players.keys().copied().collect();
        for sid in sids {
            self.move_player(sid);
        }
        self.raise();
        self.slump();
        if self.tick % 600 == 0 {
            self.regrow();
        }
        if self.tick % 3600 == 1800 {
            self.cave_in();
        }
        // What was said goes to everybody who is in, whoever said it among them.
        for (id, words) in std::mem::take(&mut self.said) {
            self.news.push(format!("player {id} says: {words}"));
            let said = Frame::Said(id, words);
            for p in self.players.values_mut().filter(|p| p.is_in()) {
                p.push(&said);
            }
        }
        match self.keeper.as_mut().and_then(Keeper::news) {
            Some(Ok(bytes)) => {
                self.sending.clear();
                self.news.push(format!("saved, {bytes} bytes"));
            }
            Some(Err(e)) => {
                // What was not written is still to write.
                self.unsaved.extend(self.sending.drain());
                self.news.push(e);
            }
            None => {}
        }
        if self.tick % SAVE_EVERY == 0 {
            self.save();
        }
        let tick = self.tick;
        let gone: Vec<u32> = self.players.iter().filter(|(_, p)| tick - p.heard > GONE_AFTER || p.out.len() > BEHIND_MOST).map(|(s, _)| *s).collect();
        for sid in gone {
            self.remember(sid);
            let p = self.players.remove(&sid).unwrap();
            self.news.push(format!("player {} has gone quiet and is let go", p.id));
        }
        if self.tick % TELL_EVERY == 0 {
            let sids: Vec<u32> = self.players.keys().copied().collect();
            for sid in sids {
                self.look(sid, false);
            }
            self.tell();
        }
    }

    /// Holds the country's ground under everybody, and lets go of what nobody stands near.
    fn hold(&mut self) {
        if self.country.is_none() {
            return;
        }
        let voxel = self.land.voxel;
        if !self.asleep.is_empty() {
            let at: Vec<Col> = self.players.values().map(|p| col_of(voxel, p.body.pos[0], p.body.pos[1])).collect();
            for c in at {
                self.wake_near(c);
            }
        }
        let mut budget = MAKE_MOST;
        for p in self.players.values_mut() {
            let c = col_of(voxel, p.body.pos[0], p.body.pos[1]);
            let mut placed = true;
            // The nearest first.
            for ring in 0..=HOLD {
                for dx in -ring..=ring {
                    for dy in -ring..=ring {
                        if dx.abs().max(dy.abs()) != ring || self.world.has_column(c.0 + dx, c.1 + dy) {
                            continue;
                        }
                        if budget > 0 {
                            budget -= 1;
                            self.world.load_column(c.0 + dx, c.1 + dy);
                        } else if ring <= 1 {
                            placed = false;
                        }
                    }
                }
            }
            if placed && !p.placed {
                // Put down on the ground as it now is there, dug or not.
                let from = [p.body.pos[0], p.body.pos[1], self.top];
                if let Some(down) = self.world.raycast(from, [0.0, 0.0, -1.0], self.top) {
                    p.body.pos[2] = p.body.pos[2].max(self.top - down + 0.2);
                }
            }
            p.placed = placed;
        }
        if self.tick % HZ == 0 {
            let at: Vec<Col> = self.players.values().map(|p| col_of(voxel, p.body.pos[0], p.body.pos[1])).collect();
            for c in self.world.columns() {
                if at.iter().all(|a| apart(*a, c) > HOLD + 1) {
                    self.world.drop_column(c.0, c.1);
                }
            }
            self.world.tidy();
            self.sleep();
        }
    }

    /// Who is near what: somebody come near a column is sent what has been done there, as it stands.
    fn look(&mut self, sid: u32, now: bool) {
        if self.country.is_none() {
            return;
        }
        let p = self.players.get_mut(&sid).unwrap();
        let fresh = self.tick % FRESH_EVERY == sid % FRESH_EVERY;
        if !now && !fresh && self.tick - p.looked < LOOK_EVERY {
            return;
        }
        p.looked = self.tick;
        let c = col_of(self.land.voxel, p.body.pos[0], p.body.pos[1]);
        p.known.retain(|k| apart(*k, c) <= FAR);
        let known = &p.known;
        p.stale.retain(|k| known.contains(&(k.0, k.1)));
        let mut frames: Vec<Frame> = Vec::new();
        // Ground that changed in a way they could not be told as a change.
        let stale: Vec<Key> = if now || fresh { std::mem::take(&mut p.stale).into_iter().collect() } else { Vec::new() };
        let mut come: Vec<Col> = Vec::new();
        for x in c.0 - NEAR..=c.0 + NEAR {
            for y in c.1 - NEAR..=c.1 + NEAR {
                if p.known.insert((x, y)) {
                    come.push((x, y));
                }
            }
        }
        let mut keys = stale;
        for col in &come {
            if let Some(k) = self.by_col.get(col) {
                keys.extend(k.iter().copied());
            }
            for id in self.felled_in.get(col).into_iter().flatten() {
                frames.push(Frame::Felled(*id, self.felled[id].1));
            }
            // What has fallen in here, and not been dug again: as the land made it, whatever they hold.
            for k in self.fallen.get(col).into_iter().flatten() {
                if !self.changed.contains(k) {
                    keys.push(*k);
                }
            }
        }
        for key in keys {
            let bytes = self.chunk_as_sent(key);
            frames.push(Frame::Chunk(key, (*bytes).clone()));
        }
        let p = self.players.get_mut(&sid).unwrap();
        frames.iter().for_each(|f| p.push(f));
    }

    fn listen(&mut self) {
        let mut buf = [0u8; 2048];
        let mut plain = Vec::new();
        // No more than this in a step, so a flood cannot stop the world.
        for _ in 0..4096 {
            // An error here is an earlier packet nobody was there to take, on some systems: the next may be good.
            let (n, addr) = match self.sock.recv_from(&mut buf) {
                Ok(v) => v,
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                Err(_) => continue,
            };
            let SocketAddr::V4(addr) = addr else { continue };
            let pkt = &buf[..n];
            match pkt.first() {
                Some(&kind::HELLO) => {
                    if let Some(out) = self.keys.on_hello(&addr_bytes(addr.ip().octets(), addr.port()), pkt, self.tick / HZ) {
                        let _ = self.sock.send_to(&out, addr);
                    }
                }
                Some(&kind::CONNECT) => self.connect(addr, pkt),
                Some(&kind::DATA) => {
                    let Some(p) = data_sid(pkt).and_then(|sid| self.players.get_mut(&sid)) else { continue };
                    let Some(said) = p.session.open(pkt, &mut plain).and_then(FromClient::decode) else { continue };
                    p.addr = addr;
                    p.heard = self.tick;
                    let sid = data_sid(pkt).unwrap();
                    if !p.proven {
                        p.proven = true;
                        // Here twice is here once: whoever was here as them before is let go, as they stand.
                        let who = p.who;
                        let old: Vec<u32> = self.players.iter().filter(|(s, o)| **s != sid && who != GUEST && o.who == who).map(|(s, _)| *s).collect();
                        for o in old {
                            if let Some(o) = self.players.remove(&o) {
                                self.news.push(format!("player {} has come in again from elsewhere", o.id));
                            }
                        }
                    }
                    self.heard(sid, said);
                }
                _ => {}
            }
        }
    }

    /// Where somebody new is put, and the fallen wake: side by side, not inside each other.
    fn spot(&self, id: u16) -> Vec3 {
        let (x, y) = (self.start[0], self.start[1] + (id as f32 * 0.5).floor() * if id % 2 == 0 { 1.5 } else { -1.5 });
        let z = match &self.country {
            Some(c) => c.height(x, y) + 0.2,
            None => self.top - 1.0 - self.world.raycast([x, y, self.top - 1.0], [0.0, 0.0, -1.0], self.top).unwrap_or(0.0) + 0.2,
        };
        [x, y, z]
    }

    /// What the world does to each body, and its getting over it: breath under water, mending, and the
    /// fallen waking where everybody begins. (A hard landing is felt where the body is stepped.)
    fn fare(&mut self) {
        let tick = self.tick;
        let sids: Vec<u32> = self.players.keys().copied().collect();
        for sid in sids {
            let p = &self.players[&sid];
            if p.down != 0 {
                if tick >= p.down {
                    let at = self.spot(p.id);
                    let country = self.country.is_some();
                    let p = self.players.get_mut(&sid).unwrap();
                    p.body = Body::at(at);
                    p.placed = !country;
                    (p.health, p.breath, p.down, p.hurt_at) = (100.0, 100.0, 0, tick);
                    let id = p.id;
                    self.news.push(format!("player {id} fell, and wakes where everybody begins"));
                }
                continue;
            }
            if tick % FARE_EVERY != sid % FARE_EVERY || !p.is_in() {
                continue;
            }
            let eye = p.body.eye();
            let (_, sea) = self.round(p.body.pos);
            let under = sea.as_ref().or(self.pool.as_ref()).is_some_and(|w| w.over(eye) > 0.0);
            let dt = FARE_EVERY as f32 * DT;
            let p = self.players.get_mut(&sid).unwrap();
            p.breath = (p.breath + dt * 100.0 * if under { -1.0 / BREATH_SECS } else { 0.5 }).clamp(0.0, 100.0);
            if p.breath <= 0.0 {
                p.harm(DROWN_HARM * dt, tick);
            }
            if tick.wrapping_sub(p.hurt_at) > MEND_UNHURT && p.down == 0 {
                p.health = (p.health + MEND * dt).min(100.0);
            }
        }
    }

    fn connect(&mut self, addr: SocketAddrV4, pkt: &[u8]) {
        let from = addr_bytes(addr.ip().octets(), addr.port());
        let Some(hdr) = self.keys.check_connect(&from, pkt, self.tick / HZ) else { return };
        // Asked again: the answer was lost.
        if let Some(p) = self.players.values().find(|p| p.client_pub == hdr.client_pub) {
            let _ = self.sock.send_to(&p.accept, addr);
            return;
        }
        let Some(open) = self.keys.open_connect(&hdr, pkt) else { return };
        let refuse = |why: u8| {
            let _ = self.sock.send_to(&[kind::REJECT, why], addr);
        };
        if open.defs_hash != self.hash {
            return refuse(reject::CONTENT_MISMATCH);
        }
        // Somebody new from the same address and port is the same program started again.
        self.players.retain(|_, p| p.addr != addr);
        if self.players.len() >= self.most {
            return refuse(reject::SERVER_FULL);
        }
        let sid = self.next_sid;
        self.next_sid += 1;
        let id = (1..).find(|i| self.players.values().all(|p| p.id != *i)).unwrap();
        let Some((accept, session)) = self.keys.accept(&open, sid, &id.to_le_bytes()) else { return };
        let _ = self.sock.send_to(&accept, addr);
        let [x, y, z] = self.spot(id);
        // Somebody who has been here before is as they left. Whoever only says they are that one is put there
        // too, and can neither hear nor say a thing: the session's keys need the identity's secret.
        let back = self.people.get(&open.id_pub).copied().filter(|_| open.id_pub != GUEST);
        let new = Kept { at: [x, y, z], bag: terrain::bag::starting(), kit: Default::default(), health: 100.0 };
        let was = back.unwrap_or(new);
        let mut p = Player {
            id,
            face: Face::default(),
            pic: Vec::new(),
            pic_in: (0, 0, Vec::new()),
            talked: (0, 0),
            addr,
            client_pub: hdr.client_pub,
            who: open.id_pub,
            proven: false,
            accept,
            session,
            heard: self.tick,
            out: VecDeque::new(),
            base: 0,
            ready: 0,
            ahead: 0,
            moved: self.tick,
            gap: 0,
            mended: (u32::MAX, 0),
            known: HashSet::new(),
            stale: BTreeSet::new(),
            looked: 0,
            placed: self.country.is_none(),
            body: Body::at(was.at),
            waiting: VecDeque::new(),
            taken: 0,
            done: 0,
            allowed: 0.0,
            last: Input::default(),
            tool_wait: 0,
            bag: was.bag,
            chop: (0, 0),
            kit: was.kit,
            health: was.health,
            breath: 100.0,
            hurt_at: self.tick,
            down: 0,
        };
        if p.kit != Default::default() {
            p.push(&Frame::Kit(p.kit));
        }
        // The ground as it stands: all of a square, and of a country what is near (`look`).
        if self.country.is_none() {
            for key in self.changed.clone() {
                let bytes = self.chunk_as_sent(key);
                if !bytes.is_empty() {
                    p.push(&Frame::Chunk(key, (*bytes).clone()));
                }
            }
        }
        let c = col_of(self.land.voxel, p.body.pos[0], p.body.pos[1]);
        self.wake_near(c);
        self.players.insert(sid, p);
        self.look(sid, true);
        let p = self.players.get_mut(&sid).unwrap();
        p.ready = p.out.len() as u32;
        self.news.push(format!("player {id} {}; {} bytes of changed ground to send", if back.is_some() { "is back" } else { "joins" }, p.ready));
    }

    fn heard(&mut self, sid: u32, said: FromClient) {
        let tick = self.tick;
        let p = self.players.get_mut(&sid).unwrap();
        match said {
            FromClient::Say { have, next, first, inputs } => {
                // Packets come out of order: only more is news, and nobody has what was not sent.
                let more = have.wrapping_sub(p.base);
                if more > 0 && more <= p.ahead.wrapping_sub(p.base) {
                    let was_in = p.is_in();
                    p.out.drain(..more as usize);
                    p.base = have;
                    p.moved = tick;
                    p.gap = have;
                    if !was_in && p.is_in() {
                        self.news.push(format!("player {} is in the world", p.id));
                    }
                }
                if have == p.base && next.wrapping_sub(have) <= p.ahead.wrapping_sub(have) {
                    p.gap = next;
                }
                if !p.is_in() {
                    return;
                }
                for (k, i) in inputs.into_iter().enumerate() {
                    let n = first.wrapping_add(k as u32);
                    if n > p.taken && p.waiting.len() < WAITING_MOST {
                        p.taken = n;
                        p.waiting.push_back((n, i));
                    }
                }
            }
            FromClient::Me(face) => p.face = face,
            // Each thing said is sent more than once: only the first of a number is taken, and nobody says
            // more than a line in half a second.
            FromClient::Talk { n, words } => {
                if n > p.talked.0 && !words.is_empty() && (p.talked.0 == 0 || tick.saturating_sub(p.talked.1) >= TALK_EVERY) {
                    p.talked = (n, tick);
                    self.said.push((p.id, words));
                }
            }
            // Their own face, a piece at a time and in order: what does not follow on from what has come is not
            // taken, and they are told how far it has come either way.
            FromClient::PicUp { hash, total, at, data } => {
                use crate::msg::{pic_hash, PIC_MOST};
                if total as usize > PIC_MOST || total == 0 {
                    return;
                }
                if pic_hash(&p.pic) != hash || p.pic.len() != total as usize {
                    if p.pic_in.0 != hash || p.pic_in.1 != total {
                        p.pic_in = (hash, total, Vec::new());
                    }
                    if at as usize == p.pic_in.2.len() && p.pic_in.2.len() + data.len() <= total as usize {
                        p.pic_in.2.extend_from_slice(&data);
                    }
                    if p.pic_in.2.len() == total as usize {
                        let whole = std::mem::take(&mut p.pic_in.2);
                        p.pic_in = (0, 0, Vec::new());
                        if pic_hash(&whole) == hash {
                            p.pic = whole;
                        }
                    }
                }
                let have = if pic_hash(&p.pic) == hash && p.pic.len() == total as usize { total } else { p.pic_in.2.len() as u16 };
                let mut out = Vec::new();
                if p.session.seal(&FromServer::PicHas { hash, have }.encode(), &mut out) {
                    let _ = self.sock.send_to(&out, p.addr);
                }
            }
            FromClient::PicAsk { id, hash, at } => {
                let addr = p.addr;
                let Some(theirs) = self.players.values().find(|o| o.id == id && !o.pic.is_empty() && crate::msg::pic_hash(&o.pic) == hash).map(|o| o.pic.clone()) else { return };
                let at_ = (at as usize).min(theirs.len());
                let data = theirs[at_..(at_ + crate::msg::PIC_PIECE).min(theirs.len())].to_vec();
                let m = FromServer::Pic { id, hash, total: theirs.len() as u16, at, data }.encode();
                let p = self.players.get_mut(&sid).unwrap();
                let mut out = Vec::new();
                if p.session.seal(&m, &mut out) {
                    let _ = self.sock.send_to(&out, addr);
                }
            }
            FromClient::Bye => {
                self.news.push(format!("player {} leaves", p.id));
                self.remember(sid);
                self.players.remove(&sid);
            }
        }
    }

    /// What stands in a body's way besides the ground, and the water it may be in.
    fn round(&mut self, pos: Vec3) -> (Vec<[f32; 4]>, Option<Pool>) {
        let Some(land) = self.country.clone() else { return (Vec::new(), None) };
        let c = col_of(self.land.voxel, pos[0], pos[1]);
        let mut rocks = Vec::new();
        for dx in -1..=1 {
            for dy in -1..=1 {
                let trees = self.trees_in((c.0 + dx, c.1 + dy));
                terrain::land::trunks(&trees, pos, |id| self.felled.get(&id).map_or(0, |f| f.1), &mut rocks);
            }
        }
        let pool = land.pool_at(pos[0], pos[1]).or_else(|| {
            // Water let in to a digging by a lake or river (`terrain::flood`), as the game draws it.
            let level = *self.let_in(c)?.get(&(pos[0].floor() as i32, pos[1].floor() as i32))?;
            Some(Pool { at: [pos[0], pos[1], level], shore: vec![1e9; terrain::body::SPOKES] })
        });
        (rocks, pool)
    }

    /// Where water has been let in to a column somebody is in: worked out when ground near it has changed, and
    /// no oftener than twice a second; never for a column with no water near it.
    fn let_in(&mut self, c: Col) -> Option<Arc<HashMap<(i32, i32), f32>>> {
        if self.dry.contains(&c) {
            return None;
        }
        let land = self.country.clone()?;
        if let Some((at, cells, fresh)) = self.wet.get(&c) {
            if *fresh || self.tick.wrapping_sub(*at) < HZ / 2 {
                return Some(cells.clone());
            }
        } else if !terrain::flood::any_near(&land, c.0, c.1) {
            if self.dry.len() > 65536 {
                self.dry.clear();
            }
            self.dry.insert(c);
            return None;
        }
        if self.wet.len() > 1024 {
            self.wet.clear();
        }
        let cells = Arc::new(terrain::flood::let_in(&land, &self.world, c.0, c.1));
        self.wet.insert(c, (self.tick, cells.clone(), true));
        Some(cells)
    }

    fn move_player(&mut self, sid: u32) {
        let p = self.players.get_mut(&sid).unwrap();
        if !p.is_in() || !p.placed {
            return;
        }
        // A little over one a tick, so a clock a shade faster than ours never falls behind; a few saved up, for
        // inputs that come in a bunch.
        p.allowed = (p.allowed + 1.02).min(12.0);
        // One a tick, and quicker through any that have piled up.
        let n = if p.waiting.len() > 3 { 2 } else { 1 };
        for _ in 0..n {
            let pos = self.players[&sid].body.pos;
            let (rocks, sea) = self.round(pos);
            let p = self.players.get_mut(&sid).unwrap();
            let place = Place { world: &self.world, pool: sea.as_ref().or(self.pool.as_ref()), rocks: &rocks, top: self.top };
            if p.allowed < 1.0 {
                return;
            }
            let Some((n, i)) = p.waiting.pop_front() else {
                if self.tick - p.heard > IDLE_AFTER {
                    p.body.step(&place, &Wish { crouch: p.body.crouching, ..Default::default() }, DT);
                }
                return;
            };
            p.allowed -= 1.0;
            p.done = n;
            if p.down != 0 {
                // Fallen, they do nothing until they wake.
                p.last = i;
                continue;
            }
            let make = i.has(key::MAKE) && !p.last.has(key::MAKE);
            let trade = i.has(key::TRADE) && !p.last.has(key::TRADE);
            p.last = i;
            p.tool_wait = p.tool_wait.saturating_sub(1);
            let felt = p.body.step(&place, &i.wish(), DT);
            if felt.landed > FALL_HARMS {
                p.harm((felt.landed - FALL_HARMS) * FALL_HARM, self.tick);
            }
            if p.down != 0 {
                continue;
            }
            if p.tool_wait == 0 && i.has(key::DIG | key::FILL | key::SMOOTH | key::FLATTEN) {
                let body = p.body;
                let wait = self.tool(sid, &body, &i);
                self.players.get_mut(&sid).unwrap().tool_wait = wait;
            }
            if make && i.material >= crate::msg::WEAR {
                // A thing to wear, made or (standing by the trader) bought.
                let p = self.players.get_mut(&sid).unwrap();
                let near = self.post.is_some_and(|at| (0..3).map(|k| (p.body.pos[k] - at[k]).powi(2)).sum::<f32>().sqrt() <= terrain::craft::TRADE_REACH);
                let wear = (i.material - crate::msg::WEAR) as usize;
                if p.kit.have(&mut p.bag, wear, near).is_ok() {
                    let (kit, id) = (Frame::Kit(p.kit), p.id);
                    p.push(&kit);
                    self.news.push(format!("player {id} has a {}", terrain::craft::WEARS[wear].name));
                }
            } else if i.has(key::CASTLE) {
                self.castle(sid, &i);
            } else if make {
                self.make(sid, i.material as usize);
            } else if trade {
                // Only standing by the trader, who is where the land says.
                let p = self.players.get_mut(&sid).unwrap();
                let near = self.post.is_some_and(|at| (0..3).map(|k| (p.body.pos[k] - at[k]).powi(2)).sum::<f32>().sqrt() <= terrain::craft::TRADE_REACH);
                if near && terrain::craft::trade(&mut p.bag, i.material as usize).is_ok() {
                    let id = p.id;
                    self.news.push(format!("player {id} trades: {}", terrain::craft::TRADES[i.material as usize].name));
                }
            }
            // What they carry may have shown them something.
            let p = self.players.get_mut(&sid).unwrap();
            if p.kit.discover(&p.bag) != 0 || p.kit.earn(&p.bag) != 0 {
                let kit = Frame::Kit(p.kit);
                p.push(&kit);
            }
        }
    }

    /// A castle is begun ahead of a player, its gate towards them and its floor the ground there: one at a
    /// time in the world. A gift: it is not out of anybody's bag.
    fn castle(&mut self, sid: u32, i: &Input) {
        if !self.raising.is_empty() {
            return;
        }
        let p = &self.players[&sid];
        let (pos, id) = (p.body.pos, p.id);
        let dir = look(yaw_of(i.yaw), 0.0);
        let ahead = terrain::castle::ahead_of([dir[0], dir[1]]);
        let gate = terrain::castle::gate(pos, ahead);
        let from = [gate[0], gate[1], pos[2] + 40.0];
        self.world.realise(from, 4.0);
        let Some(t) = self.world.raycast(from, [0.0, 0.0, -1.0], 120.0) else { return };
        let blocks = terrain::castle::plan(gate, from[2] - t, ahead);
        self.news.push(format!("player {id} raises a castle: {} blocks", blocks.len()));
        self.raising = blocks.into_iter().map(|at| Op::block(at, terrain::castle::BLOCK, terrain::demo::BRICK, false)).collect();
    }

    /// A few blocks of the castle that is rising are laid: where blocks may be, and not on anybody.
    fn raise(&mut self) {
        const A_STEP: usize = 12;
        let size = self.country.as_ref().map_or(self.land.across as f32 * CHUNK as f32 * self.land.voxel, |c| c.size);
        for _ in 0..A_STEP {
            let Some(op) = self.raising.pop_front() else { return };
            let inside = (0..2).all(|k| op.at[k] >= 0.0 && op.at[k] <= size);
            let kept = self.post.is_some_and(|post| terrain::craft::kept(post, op.at, op.reach()));
            let on_somebody = self.players.values().any(|p| {
                let mid = [p.body.pos[0], p.body.pos[1], p.body.pos[2] + p.body.height() * 0.5];
                p.is_in() && (0..2).all(|k| (mid[k] - op.at[k]).abs() < op.radius + RADIUS + 0.15) && (mid[2] - op.at[2]).abs() < op.radius + p.body.height() * 0.5
            });
            if !inside || kept || on_somebody || op.at[2] + op.reach() > self.top + OVER_TOP {
                continue;
            }
            self.world.realise(op.at, op.reach());
            self.change(op);
        }
    }

    /// Makes a thing out of what a player carries. Whoever stands by and sees it made knows how it is done.
    fn make(&mut self, sid: u32, recipe: usize) {
        let p = self.players.get_mut(&sid).unwrap();
        if p.kit.make(&mut p.bag, recipe).is_err() {
            return;
        }
        let (kit, at, id) = (Frame::Kit(p.kit), p.body.pos, p.id);
        p.push(&kit);
        self.news.push(format!("player {id} makes {}", terrain::craft::RECIPES[recipe].name));
        for o in self.players.values_mut() {
            let far = (0..3).map(|k| (o.body.pos[k] - at[k]).powi(2)).sum::<f32>().sqrt();
            if o.id != id && o.is_in() && far < TEACH_REACH && o.kit.taught(recipe) {
                let kit = Frame::Kit(o.kit);
                o.push(&kit);
            }
        }
    }

    /// Digs, fills or shapes the ground a player is looking at, or fells the tree.
    fn tool(&mut self, sid: u32, body: &Body, i: &Input) -> u32 {
        let dir = look(yaw_of(i.yaw), pitch_of(i.pitch));
        let from = body.eye();
        let ground = self.world.raycast(from, dir, REACH);
        if let (Some(land), true) = (self.country.clone(), i.has(key::DIG)) {
            if let Some((tree, far)) = land.tree_struck(from, dir, REACH.min(AXE_REACH), |id| self.felled.contains_key(&id)) {
                if ground.map_or(true, |t| far < t) {
                    let p = self.players.get_mut(&sid).unwrap();
                    p.chop = (tree.id, if p.chop.0 == tree.id { p.chop.1 + 1 } else { 1 });
                    if p.kit.chopped() {
                        let kit = Frame::Kit(p.kit);
                        p.push(&kit);
                    }
                    if p.chop.1 >= p.kit.blows(tree.blows()) {
                        // Away from whoever cut it.
                        self.fell(&tree, dir[1].atan2(dir[0]), false, sid);
                    }
                    return AXE_EVERY;
                }
            }
        }
        let Some(t) = ground else { return TOOL_EVERY };
        let on = |k: f32| [from[0] + dir[0] * k, from[1] + dir[1] * k, from[2] + dir[2] * k];
        let hit = on(t);
        let brush = (i.brush as f32 * 0.25).clamp(BRUSH.0, BRUSH.1);
        // Wood is carried and sawn, not built with as it is.
        let material = if terrain::demo::buildable(i.material) { i.material } else { terrain::demo::SOIL };
        let has = self.players[&sid].bag[material as usize];
        let (op, loose) = if i.has(key::DIG) {
            (Op::edit(Kind::Dig, hit, brush, 0, 1.0), true)
        } else if i.has(key::FILL) {
            // Back from the surface a little, so the new ground stands on the old; and not over anybody.
            // What is built is laid as a block on the grid, the rest heaped as a ball.
            let block = terrain::demo::built(material).then(|| terrain::edit::block_at(hit, dir, brush, self.land.voxel, i.has(key::TURNED)));
            let at = block.map_or(on(t - brush * 0.4), |b| b.0);
            let buried = |b: &Body| {
                let mid = [b.pos[0], b.pos[1], b.pos[2] + b.height() * 0.5];
                match block {
                    // A block shuts in whoever its sides would close on.
                    // (Turned, its corners reach further: the same box, half as wide again.)
                    Some((_, half)) => (0..2).all(|k| (mid[k] - at[k]).abs() < half * if i.has(key::TURNED) { 1.42 } else { 1.0 } + RADIUS + 0.15) && (mid[2] - at[2]).abs() < half + b.height() * 0.5,
                    None => (0..3).map(|k| (mid[k] - at[k]).powi(2)).sum::<f32>().sqrt() <= brush + b.height() * 0.5 + RADIUS * 0.3,
                }
            };
            // Nor out of nothing: it is built with what they carry.
            if (has < 0.5 && !self.free) || self.players.values().any(|p| p.is_in() && buried(&p.body)) {
                return TOOL_EVERY;
            }
            (block.map_or(Op::edit(Kind::Fill, at, brush, material, 1.0), |(at, half)| Op::block(at, half, material, i.has(key::TURNED))), true)
        } else if i.has(key::FLATTEN) {
            // Level with their own feet, so holding it while walking lays a path.
            (Op::edit(Kind::Flatten, [hit[0], hit[1], body.pos[2]], brush * 1.6, material, 0.6), false)
        } else {
            (Op::edit(Kind::Smooth, hit, brush * 1.5, 0, 0.8), false)
        };
        let size = self.country.as_ref().map_or(self.land.across as f32 * CHUNK as f32 * self.land.voxel, |c| c.size);
        let inside = (0..2).all(|k| op.at[k] >= 0.0 && op.at[k] <= size);
        let too_deep = i.has(key::DIG) && op.at[2] - op.radius < FLOOR;
        // The trader's ground is nobody's to dig or build on (under it they may go).
        let kept = self.post.is_some_and(|post| terrain::craft::kept(post, op.at, op.reach()));
        if !inside || too_deep || kept || op.at[2] + op.reach() > self.top + OVER_TOP {
            return TOOL_EVERY;
        }
        // What came out of the ground is theirs, and what went into it was.
        self.world.realise(op.at, op.reach());
        let before = self.world.tally(op.at, op.reach());
        let changed = self.change(op);
        if changed {
            let after = self.world.tally(op.at, op.reach());
            let p = self.players.get_mut(&sid).unwrap();
            let had = p.bag[material as usize];
            terrain::bag::carry(&mut p.bag, &before, &after);
            // A block laid makes a builder, and a builder wastes less of each.
            if i.has(key::FILL) && terrain::demo::built(material) {
                let spent = (had - p.bag[material as usize]).max(0.0);
                p.bag[material as usize] += spent * p.kit.spares();
                if p.kit.laid() {
                    let kit = Frame::Kit(p.kit);
                    p.push(&kit);
                }
            }
        }
        if changed && loose {
            self.disturb(op.at, brush + 5.0);
        }
        // What was built on ground that is dug away, or on blocks that are, comes down if nothing else holds it.
        if changed && i.has(key::DIG) && self.world.built_near(op.at, op.radius + 1.5) && self.change(Op::fall(op.at)) {
            self.disturb(op.at, 12.0);
        }
        // A tree whose roots are dug out comes down, roots and all.
        if let (true, true, Some(land)) = (changed, i.has(key::DIG), self.country.clone()) {
            for tree in land.trees_rooted(op.at, op.radius) {
                self.fell(&tree, dir[1].atan2(dir[0]), true, sid);
            }
        }
        // A blow of the pick takes as long as what it struck is hard.
        if i.has(key::DIG) {
            let p = self.players.get_mut(&sid).unwrap();
            if changed && p.kit.struck() {
                let kit = Frame::Kit(p.kit);
                p.push(&kit);
            }
            ((terrain::bag::effort(&before) * self.players[&sid].kit.pick() / DT).round() as u32).max(TOOL_EVERY)
        } else if changed && i.has(key::FILL) && terrain::demo::built(material) {
            // A block a click: held, one after another at the pace a game alone lays them, and not a column of
            // them up the line of sight into the builder's face before the button is let go.
            BLOCK_EVERY
        } else {
            TOOL_EVERY
        }
    }

    /// Ground cut or heaped here may not stand as it was left: it slumps until it is at rest.
    fn disturb(&mut self, at: Vec3, radius: f32) {
        let near = |s: &&mut Site| (0..3).map(|k| (s.at[k] - at[k]).powi(2)).sum::<f32>() < 1.5 * 1.5;
        if let Some(s) = self.sites.iter_mut().find(near) {
            s.radius = s.radius.max(radius);
            s.calls = 0;
            return;
        }
        if self.sites.len() >= SITES_MOST {
            self.sites.remove(0);
        }
        self.sites.push(Site { at, radius, wait: 0, calls: 0 });
    }

    fn slump(&mut self) {
        let mut sites = std::mem::take(&mut self.sites);
        sites.retain_mut(|s| {
            s.wait = s.wait.saturating_sub(1);
            if s.wait > 0 {
                return true;
            }
            s.wait = SLUMP_EVERY;
            s.calls += 1;
            let op = Op { what: SLUMP, at: s.at, radius: s.radius, material: 0, much: SLUMP_ROUNDS };
            self.change(op) && s.calls <= SLUMP_CALLS
        });
        self.sites = sites;
    }

    fn tell(&mut self) {
        let everybody: Vec<Other> = self
            .players
            .values()
            .filter(|p| p.is_in())
            .map(|p| Other {
                id: p.id,
                pos: p.body.pos,
                yaw: p.last.yaw,
                pitch: p.last.pitch,
                crouching: p.body.crouching,
                swimming: p.body.swimming,
                lamp: p.last.has(key::LAMP),
                emote: p.last.emote,
            })
            .collect();
        let seen_to = if self.country.is_some() { SEEN_TO * SEEN_TO } else { f32::MAX };
        let mut out = Vec::new();
        // Who each of them is to look at, twice a second: by number, so it need not go with where they are.
        let faces: Vec<(u16, Face, u32)> = if self.tick % WHO_EVERY == 0 { self.players.values().filter(|p| p.is_in()).map(|p| (p.id, Face { pic: if !p.pic.is_empty() && crate::msg::pic_hash(&p.pic) == p.face.pic { p.face.pic } else { 0 }, ..p.face.clone() }, p.kit.owns)).collect() } else { Vec::new() };
        for p in self.players.values_mut() {
            let far = |o: &Other| (0..3).map(|k| (o.pos[k] - p.body.pos[k]).powi(2)).sum::<f32>();
            let mut others: Vec<Other> = if p.is_in() { everybody.iter().filter(|o| o.id != p.id && far(o) < seen_to).copied().collect() } else { Vec::new() };
            if others.len() > PEOPLE_MOST - 1 {
                // More than a packet has room for: the nearest, who are the ones to be seen.
                others.select_nth_unstable_by(PEOPLE_MOST - 1, |a, b| far(a).total_cmp(&far(b)));
                others.truncate(PEOPLE_MOST - 1);
            }
            if !faces.is_empty() && p.is_in() {
                let who: Vec<(u16, Face, u32)> = others.iter().filter_map(|o| faces.iter().find(|f| f.0 == o.id).cloned()).collect();
                for some in who.chunks(crate::msg::WHO_MOST) {
                    if p.session.seal(&FromServer::Who(some.to_vec()).encode(), &mut out) {
                        let _ = self.sock.send_to(&out, p.addr);
                    }
                }
            }
            let room = FromServer::room(others.len()) as u32;
            let end = p.base.wrapping_add(p.out.len() as u32);
            // What they say was lost, at once; and with nothing heard to have arrived for a while (the last of it
            // lost, and nothing after to show it), the first of what they lack.
            let lost = p.gap.wrapping_sub(p.base);
            let mut mend = if lost > 0 && (p.mended.0 != p.base || self.tick - p.mended.1 >= MEND_AFTER) {
                lost.min(4 * room)
            } else if p.ahead != p.base && self.tick - p.moved >= AGAIN_AFTER {
                room.min(p.ahead.wrapping_sub(p.base))
            } else {
                0
            };
            if mend > 0 {
                p.mended = (p.base, self.tick);
                p.moved = self.tick;
            }
            let mut mended = 0;
            let most = if p.out.len() > 8 * room as usize { STATES_FLOOD } else { STATES_MOST };
            for nth in 0..most {
                let sent = p.ahead.wrapping_sub(p.base);
                let (at, bytes): (u32, Vec<u8>) = if mend > 0 {
                    let n = room.min(mend);
                    let bytes = p.out.iter().skip(mended as usize).take(n as usize).copied().collect();
                    mend -= n;
                    mended += n;
                    (p.base.wrapping_add(mended - n), bytes)
                } else if p.ahead != end && sent < AHEAD_MOST {
                    if sent == 0 {
                        p.moved = self.tick;
                    }
                    let n = room.min(end.wrapping_sub(p.ahead));
                    let bytes = p.out.iter().skip(sent as usize).take(n as usize).copied().collect();
                    p.ahead = p.ahead.wrapping_add(n);
                    (p.ahead.wrapping_sub(n), bytes)
                } else if nth == 0 {
                    (p.base, Vec::new()) // nothing new of the ground: where they and the others are
                } else {
                    break;
                };
                let m = FromServer::State(State { tick: self.tick, done: p.done, body: p.body, ready: p.ready, at, bytes, others: others.clone(), bag: p.bag.map(|n| n as u16), health: if p.down != 0 { 0 } else { p.health.ceil().clamp(1.0, 100.0) as u8 } });
                if p.session.seal(&m.encode(), &mut out) {
                    let _ = self.sock.send_to(&out, p.addr);
                }
            }
        }
    }
}

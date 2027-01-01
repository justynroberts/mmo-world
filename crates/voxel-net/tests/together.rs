//! People in one world over real UDP, through a relay that loses, delays and shuffles packets as a poor connection does.

use std::collections::VecDeque;
use std::net::{SocketAddr, UdpSocket};
use std::sync::OnceLock;
use proto::secure::ServerKeys;
use terrain::body::Pool;
use terrain::World;
use voxel_net::client::{Client, Stage};
use voxel_net::msg::{key, pack_pitch, pack_yaw, Input};
use voxel_net::server::Server;
use voxel_net::Land;

fn made() -> &'static World {
    static W: OnceLock<World> = OnceLock::new();
    W.get_or_init(|| Land::default().make())
}

struct Dice(u32);
impl Dice {
    fn roll(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 17;
        self.0 ^= self.0 << 5;
        (self.0 >> 8) as f32 / (1u32 << 24) as f32
    }
}

/// Between one client and the server. `delay` and `wander` are in steps each way, `loss` a share.
struct Relay {
    near: UdpSocket,
    far: UdpSocket,
    server: SocketAddr,
    client: Option<SocketAddr>,
    held: VecDeque<(u32, bool, Vec<u8>)>,
    dice: Dice,
    delay: u32,
    wander: u32,
    loss: f32,
    bytes_down: usize,
}

impl Relay {
    fn new(server: SocketAddr, seed: u32, delay: u32, wander: u32, loss: f32) -> Relay {
        let open = || {
            let s = UdpSocket::bind("127.0.0.1:0").unwrap();
            s.set_nonblocking(true).unwrap();
            s
        };
        Relay { near: open(), far: open(), server, client: None, held: VecDeque::new(), dice: Dice(seed), delay, wander, loss, bytes_down: 0 }
    }
    fn step(&mut self, now: u32) {
        let mut buf = [0u8; 2048];
        for up in [true, false] {
            while let Ok((n, from)) = if up { self.near.recv_from(&mut buf) } else { self.far.recv_from(&mut buf) } {
                if up {
                    self.client = Some(from);
                } else {
                    self.bytes_down += n;
                }
                if self.dice.roll() >= self.loss {
                    let at = now + self.delay + (self.dice.roll() * self.wander as f32) as u32;
                    self.held.push_back((at, up, buf[..n].to_vec()));
                }
            }
        }
        let (due, wait): (VecDeque<_>, VecDeque<_>) = std::mem::take(&mut self.held).into_iter().partition(|h| h.0 <= now);
        self.held = wait;
        for (_, up, bytes) in due {
            if up {
                self.far.send_to(&bytes, self.server).unwrap();
            } else if let Some(c) = self.client {
                self.near.send_to(&bytes, c).unwrap();
            }
        }
    }
}

struct Person {
    relay: Relay,
    client: Client,
    world: World,
    pool: Pool,
    top: f32,
    input: Input,
}

impl Person {
    fn new(server: &Server, seed: u32, delay: u32, wander: u32, loss: f32) -> Person {
        Person::known(server, seed, delay, wander, loss, None)
    }
    /// As somebody the server can know again.
    fn known(server: &Server, seed: u32, delay: u32, wander: u32, loss: f32, identity: Option<[u8; 32]>) -> Person {
        let relay = Relay::new(server.addr().unwrap(), seed, delay, wander, loss);
        let world = made().clone();
        let l = Land::default().layout();
        let pool = Pool::find(&world, l.hollow, l.top);
        let client = Client::new(relay.near.local_addr().unwrap(), Some(server.public_key()), &world, identity).unwrap();
        Person { relay, client, world, pool, top: l.top, input: Input { brush: 6, material: 1, ..Default::default() } }
    }
    fn step(&mut self, now: u32) {
        self.client.step(&mut self.world, Some(&self.pool), &[], self.top, self.input);
        self.relay.step(now);
    }
    /// Looks along the ground towards a point.
    fn face(&mut self, to: [f32; 3]) -> f32 {
        let (dx, dy) = (to[0] - self.client.body.pos[0], to[1] - self.client.body.pos[1]);
        self.input.yaw = pack_yaw((-dx).atan2(-dy));
        (dx * dx + dy * dy).sqrt()
    }
}

fn server() -> Server {
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::default()).unwrap();
    // These are about the ground and the wire, and heap what nobody has dug: `what_is_dug_is_carried` is the
    // one about the bag.
    s.free = true;
    s
}

/// Ore is sold to the trader for coin and coin buys what is built with: standing by them, and nowhere else.
#[test]
fn ore_is_sold_to_the_trader_and_nowhere_else() {
    use terrain::demo::{COIN, GOLD, TIMBER};
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    let post = s.post().unwrap();
    let mut all = vec![Settler::new(&s, 5, 0.0)];
    rest(&mut s, &mut all);
    let id = all[0].client.id;
    s.give(id, GOLD, 2.0);
    let ask = |s: &mut Server, all: &mut Vec<Settler>, which: u8| {
        all[0].input = Input { keys: key::TRADE, material: which, ..all[0].input };
        live(s, all, 2);
        all[0].input = Input { keys: 0, material: 1, ..all[0].input };
        live(s, all, 30);
    };
    // Where everybody begins is a short walk from the trader: too far to trade.
    let from = s.people()[0].1.pos;
    assert!(apart(from, post) > terrain::craft::TRADE_REACH && apart(from, post) < 300.0, "{from:?} and the trader at {post:?}");
    ask(&mut s, &mut all, 3);
    assert_eq!(s.bag_of(id).unwrap()[COIN as usize], 0.0, "sold with nobody to sell to");
    s.put(id, [post[0] + 2.0, post[1], post[2] + 0.3]);
    rest(&mut s, &mut all);
    ask(&mut s, &mut all, 3);
    ask(&mut s, &mut all, 5);
    ask(&mut s, &mut all, 99);
    let bag = s.bag_of(id).unwrap();
    assert_eq!((bag[GOLD as usize], bag[COIN as usize], bag[TIMBER as usize]), (1.0, 12.0, 6.0));
    assert_eq!(all[0].client.bag[COIN as usize], 12, "not told what is in the purse");
}

/// A hard landing hurts and health mends; a fall from far too high is the end, and they wake where everybody
/// begins, well, with what they carried.
#[test]
fn a_long_fall_hurts_and_a_longer_one_is_woken_from() {
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    let mut all = vec![Settler::new(&s, 5, 0.0)];
    rest(&mut s, &mut all);
    let id = all[0].client.id;
    let began = s.people()[0].1.pos;
    assert_eq!((s.health_of(id), all[0].client.health), (Some(100.0), 100));
    s.give(id, terrain::demo::GOLD, 3.0);
    // Ten units up, a little way off: it hurts, and they are told so.
    s.put(id, [began[0] + 12.0, began[1], began[2] + 10.0]);
    live(&mut s, &mut all, 240);
    let hurt = s.health_of(id).unwrap();
    assert!(hurt > 0.0 && hurt < 95.0, "a fall of ten units left them at {hurt}");
    assert!((all[0].client.health as f32 - hurt).abs() <= 1.0, "told {} of {hurt}", all[0].client.health);
    assert!(apart(s.people()[0].1.pos, began) > 8.0, "they did not land where they fell");
    // Left alone a while, they mend.
    live(&mut s, &mut all, 1200);
    let mended = s.health_of(id).unwrap();
    assert!(mended > hurt + 20.0, "{hurt} mended only to {mended}");
    // From a hundred and fifty up it is the end: down a moment, then awake where everybody begins.
    s.put(id, [began[0] + 12.0, began[1], began[2] + 150.0]);
    let mut lay = false;
    for _ in 0..1500 {
        live(&mut s, &mut all, 1);
        lay |= s.health_of(id) == Some(0.0) && all[0].client.health == 0;
        if lay && s.health_of(id) == Some(100.0) {
            break;
        }
    }
    assert!(lay, "they never fell: {:?}", s.health_of(id));
    rest(&mut s, &mut all);
    assert_eq!(s.health_of(id), Some(100.0));
    assert!(apart(s.people()[0].1.pos, began) < 3.0, "woke at {:?}, not where everybody begins", s.people()[0].1.pos);
    assert!(apart(all[0].client.body.pos, s.people()[0].1.pos) < 0.5, "they think they are elsewhere");
    assert_eq!(s.bag_of(id).unwrap()[terrain::demo::GOLD as usize], 3.0);
}

/// Somebody who comes back is where they left, carrying what they carried and knowing what they knew: after
/// leaving, after the server is started again, and whoever else has come and gone meanwhile. A guest is nobody.
#[test]
fn who_comes_back_is_as_they_left() {
    use terrain::craft::WOODWORK;
    use terrain::demo::{TIMBER, WOOD};
    let file = std::env::temp_dir().join(format!("voxel-people-{}", std::process::id()));
    let _ = std::fs::remove_file(&file);
    let _ = std::fs::remove_file(file.with_extension("people"));
    let me = proto::secure::new_identity();
    let mut s = server();
    s.free = false;
    assert_eq!(s.keep_in(&file), Ok(false));
    let mut all = vec![Person::known(&s, 5, 1, 0, 0.0, Some(me)), Person::new(&s, 6, 1, 0, 0.0)];
    wait_to_play(&mut s, &mut all);
    let (a, guest) = (all[0].client.id, all[1].client.id);
    let began = s.people().iter().find(|p| p.0 == a).unwrap().1.pos;
    // They walk off, come by some wood and saw it.
    s.give(a, WOOD, 4.0);
    all[0].input = Input { keys: key::AHEAD, ..all[0].input };
    go(&mut s, &mut all, 120);
    all[0].input = Input { keys: key::MAKE, material: 0, ..all[0].input };
    go(&mut s, &mut all, 1);
    all[0].input = Input { keys: 0, material: 1, ..all[0].input };
    go(&mut s, &mut all, 60);
    let left = s.people().iter().find(|p| p.0 == a).unwrap().1.pos;
    let (bag, kit) = (s.bag_of(a).unwrap(), s.kit_of(a).unwrap());
    assert!(apart(left, began) > 3.0, "did not walk: {began:?} to {left:?}");
    assert!(bag[TIMBER as usize] == 6.0 && kit.knows(WOODWORK), "{bag:?} {kit:?}");
    s.give(guest, WOOD, 9.0);
    for p in &mut all {
        p.client.leave();
    }
    go(&mut s, &mut all, 30);
    assert_eq!(s.people().len(), 0);
    assert_eq!(s.remembered().len(), 1, "a guest is remembered, or somebody is not");

    // Back at once, and a newcomer beside them who is nobody they know.
    let same = |s: &mut Server, when: &str| {
        let mut all = vec![Person::known(s, 7, 1, 0, 0.0, Some(me)), Person::known(s, 8, 1, 0, 0.0, Some(proto::secure::new_identity()))];
        wait_to_play(s, &mut all);
        let (a, other) = (all[0].client.id, all[1].client.id);
        let at = s.people().iter().find(|p| p.0 == a).unwrap().1.pos;
        assert!(apart(at, left) < 0.5, "{when}: left at {left:?} and is back at {at:?}");
        assert!(apart(all[0].client.body.pos, left) < 0.5, "{when}: thinks they are at {:?}", all[0].client.body.pos);
        assert_eq!((s.bag_of(a).unwrap(), s.kit_of(a).unwrap()), (bag, kit), "{when}");
        assert_eq!(all[0].client.kit, kit, "{when}: not told what they know");
        assert_eq!(all[0].client.bag[TIMBER as usize], 6, "{when}: not told what they carry");
        assert_eq!((s.bag_of(other).unwrap(), s.kit_of(other).unwrap()), (terrain::bag::starting(), terrain::craft::Kit::newcomer()), "{when}");
        for p in &mut all {
            p.client.leave();
        }
        go(s, &mut all, 30);
    };
    same(&mut s, "at once");
    s.save_now().unwrap();
    drop(s);
    let mut back = server();
    back.free = false;
    assert_eq!(back.keep_in(&file), Ok(false), "nothing was dug, so there is no world to take up");
    assert_eq!(back.remembered().len(), 2);
    same(&mut back, "after the server started again");

    // Here twice is here once: the one who was here is let go when the same one comes in from elsewhere.
    let mut first = vec![Person::known(&back, 9, 1, 0, 0.0, Some(me))];
    wait_to_play(&mut back, &mut first);
    let mut second = vec![Person::known(&back, 10, 1, 0, 0.0, Some(me))];
    for now in 0..600 {
        back.step();
        second[0].step(now);
        if second[0].client.stage == Stage::Playing {
            break;
        }
    }
    assert_eq!(back.people().len(), 1, "the same one is here twice");
    drop(back);
    // A file that is not what it should be is said so, and left.
    let people = file.with_extension("people");
    let mut bytes = std::fs::read(&people).unwrap();
    let last = bytes.len() - 1;
    bytes[last] ^= 1;
    std::fs::write(&people, bytes).unwrap();
    assert!(server().keep_in(&file).unwrap_err().contains("damaged"));
    let _ = std::fs::remove_file(&people);
    let _ = std::fs::remove_file(&file);
}

/// Digging fills the bag with what came out of the ground, building empties it of what went in, and nobody
/// builds with what they have not got.
#[test]
fn what_is_dug_is_carried() {
    use terrain::demo::{ROCK, SAND, SOIL};
    let mut s = server();
    s.free = false;
    let mut all = vec![Person::new(&s, 5, 1, 0, 0.0)];
    wait_to_play(&mut s, &mut all);
    let id = all[0].client.id;
    let had = s.bag_of(id).unwrap();
    assert!(had[SOIL as usize] > 10.0 && had[SAND as usize] == 0.0);
    // No sand: none is heaped.
    let made = s.ops_made();
    all[0].input = voxel_net::msg::Input { keys: key::FILL, yaw: 0, pitch: pack_pitch(-0.33), brush: 6, material: SAND, emote: 0 };
    go(&mut s, &mut all, 60);
    assert_eq!(s.ops_made(), made, "built with sand they have not got");
    // Soil they have, and what is heaped is spent.
    all[0].input.material = SOIL;
    go(&mut s, &mut all, 40);
    all[0].input.keys = 0;
    go(&mut s, &mut all, 30);
    let built = s.bag_of(id).unwrap();
    assert!(built[SOIL as usize] < had[SOIL as usize] - 3.0, "{} then {}", had[SOIL as usize], built[SOIL as usize]);
    // Digging down: turf, soil and then rock come out, and are carried.
    all[0].input.keys = key::DIG;
    all[0].input.pitch = pack_pitch(-0.9);
    go(&mut s, &mut all, 700);
    all[0].input.keys = 0;
    go(&mut s, &mut all, 30);
    let dug = s.bag_of(id).unwrap();
    assert!(dug[SOIL as usize] > built[SOIL as usize] + 5.0 && dug[ROCK as usize] > 10.0, "{dug:?}");
    // The player is told the same, to the unit.
    assert_eq!(all[0].client.bag, dug.map(|n| n as u16));
}

/// What one says the other reads, and the one who said it too, once each, though packets are lost; and nobody
/// says more than a line in half a second.
#[test]
fn what_is_said_is_read_by_everybody() {
    let mut s = server();
    let mut all = vec![Person::new(&s, 5, 2, 1, 0.3), Person::new(&s, 6, 2, 1, 0.3)];
    wait_to_play(&mut s, &mut all);
    let (a, b) = (all[0].client.id, all[1].client.id);
    let mut read: Vec<Vec<(u16, String)>> = vec![Vec::new(), Vec::new()];
    let mut hear = |s: &mut Server, all: &mut [Person], steps: u32, read: &mut Vec<Vec<(u16, String)>>| {
        for n in 0..steps {
            s.step();
            for (k, p) in all.iter_mut().enumerate() {
                let news = p.client.step(&mut p.world, Some(&p.pool), &[], p.top, p.input);
                p.relay.step(n);
                read[k].extend(news.said);
            }
        }
    };
    all[0].client.talk("  anybody seen any bronze?\n");
    hear(&mut s, &mut all, 90, &mut read);
    all[1].client.talk("under the hill, east");
    all[1].client.talk("deep");
    hear(&mut s, &mut all, 90, &mut read);
    let want = vec![(a, "anybody seen any bronze?".to_string()), (b, "deep".to_string())];
    assert_eq!(read[0], want, "what the first read");
    assert_eq!(read[1], want, "what the second read");
}

/// Digging makes a miner, and the player is told how far they have come. What is built and dug from under does
/// not hang there: it comes down, for the server and for whoever is watching alike.
#[test]
fn who_digs_is_the_better_at_it_and_what_is_built_falls_when_it_is_cut_from_under() {
    use terrain::craft::MINING;
    use terrain::demo::BRICK;
    let mut s = server();
    let mut all = vec![Person::new(&s, 5, 1, 0, 0.0), Person::new(&s, 6, 1, 0, 0.0)];
    wait_to_play(&mut s, &mut all);
    let id = all[0].client.id;
    assert_eq!(s.kit_of(id).unwrap().level(MINING), 0);
    // A pillar of four blocks, where the first is looking: its foot is what their pick will strike.
    let pitch = pack_pitch(-0.33);
    let dir = terrain::body::look(voxel_net::msg::yaw_of(0), voxel_net::msg::pitch_of(pitch));
    let eye = all[0].client.body.eye();
    let far = all[0].world.raycast(eye, dir, 8.0).expect("ground ahead");
    let flat = (dir[0] * dir[0] + dir[1] * dir[1]).sqrt();
    let ground = eye[2] + dir[2] * far;
    let snap = |v: f32| (v / 0.5).round() * 0.5;
    let foot = [snap(eye[0] + dir[0] * far - dir[0] / flat), snap(eye[1] + dir[1] * far - dir[1] / flat), snap(ground) + 0.5];
    for k in 0..4 {
        assert!(s.change(voxel_net::msg::Op::block([foot[0], foot[1], foot[2] + k as f32], 0.5, BRICK, false)));
    }
    go(&mut s, &mut all, 60);
    let top = [foot[0], foot[1], foot[2] + 3.0];
    for p in &all {
        assert!(p.world.built_near(top, 0.4), "the pillar is not there for {}", p.client.id);
    }
    // Its foot dug out: the rest is not left in the air, for either of them.
    all[0].input = voxel_net::msg::Input { keys: key::DIG, yaw: 0, pitch, brush: 6, material: 1, emote: 0 };
    go(&mut s, &mut all, 900);
    all[0].input.keys = 0;
    go(&mut s, &mut all, 200);
    for p in &all {
        assert!(!p.world.built_near(top, 0.8), "the top of the pillar hangs there for {}", p.client.id);
    }
    let (cx, cy, cz) = ((foot[0] / 0.5) as i32, (foot[1] / 0.5) as i32, (foot[2] / 0.5) as i32);
    for z in cz - 8..cz + 14 {
        for y in cy - 10..=cy + 10 {
            for x in cx - 10..=cx + 10 {
                assert_eq!(all[0].world.sample(x, y, z), all[1].world.sample(x, y, z), "they do not see the same ground at {x} {y} {z}");
            }
        }
    }
    // And the digger is a miner of some sort, and knows it.
    let kit = s.kit_of(id).unwrap();
    assert!(kit.skill[MINING] >= 2 && all[0].client.kit == kit, "{kit:?} and told {:?}", all[0].client.kit);
    assert_eq!(s.kit_of(all[1].client.id).unwrap().skill[MINING], 0);
}

/// What is carried shows how a thing is made, the server makes it out of the bag, and whoever stands by has
/// learned how by watching.
#[test]
fn what_is_made_is_known_and_taught() {
    use terrain::craft::{STONECUT, STONE_AXE, TOOLS, WOODWORK};
    use terrain::demo::{BRICK, ROCK, TIMBER, WOOD};
    let mut s = server();
    s.free = false;
    let mut all = vec![Person::new(&s, 5, 1, 1, 0.05), Person::new(&s, 6, 1, 1, 0.05)];
    wait_to_play(&mut s, &mut all);
    let (a, b) = (all[0].client.id, all[1].client.id);
    let make = |s: &mut Server, all: &mut Vec<Person>, recipe: u8| {
        all[0].input = Input { keys: key::MAKE, material: recipe, ..all[0].input };
        go(s, all, 1);
        all[0].input = Input { keys: 0, material: 1, ..all[0].input };
        go(s, all, 40);
    };
    // Knowing nothing, asking makes nothing.
    make(&mut s, &mut all, 0);
    assert_eq!(s.kit_of(a).unwrap(), terrain::craft::Kit::newcomer());
    s.give(a, WOOD, 6.0);
    s.give(a, ROCK, 24.0);
    go(&mut s, &mut all, 40);
    let kit = s.kit_of(a).unwrap();
    assert!(kit.knows(WOODWORK) && kit.knows(STONECUT) && !kit.knows(TOOLS), "{kit:?}");
    assert_eq!(all[0].client.kit, kit, "not told what they know");
    make(&mut s, &mut all, 0);
    make(&mut s, &mut all, 1);
    make(&mut s, &mut all, 2);
    let kit = s.kit_of(a).unwrap();
    let bag = s.bag_of(a).unwrap();
    assert_eq!((bag[TIMBER as usize], bag[BRICK as usize], kit.made[STONE_AXE]), (6.0, 4.0, terrain::craft::LASTS[STONE_AXE]), "{kit:?} {bag:?}");
    assert_eq!(all[0].client.kit, kit);
    assert_eq!(bag[WOOD as usize], 2.0);
    assert_eq!(all[0].client.bag[WOOD as usize], 2);
    // The one beside them made nothing and carries nothing, and knows all three for having watched.
    let theirs = s.kit_of(b).unwrap();
    assert!(theirs.knows(WOODWORK) && theirs.knows(STONECUT) && theirs.knows(TOOLS) && theirs.made == [0, 0, 0, terrain::craft::LASTS[terrain::craft::BRICK_MOULD], 0, 0, 0], "{theirs:?}");
    assert_eq!(all[1].client.kit, theirs);

    // Bricks are laid as a block on the grid, out of the bag, and it is brick that then stands there: for both.
    let was = s.ops_made();
    all[0].input = Input { keys: key::FILL, pitch: pack_pitch(-0.5), brush: 6, material: BRICK, ..all[0].input };
    go(&mut s, &mut all, 8);
    all[0].input.keys = 0;
    go(&mut s, &mut all, 60);
    assert!(s.ops_made() > was, "nothing was laid");
    let left = s.bag_of(a).unwrap()[BRICK as usize];
    assert!(left < 4.0 && left >= 0.0, "{left} bricks left of 4");
    let whole = terrain::mesh_all(&s.world);
    let bricks = whole.built.iter().filter(|b| b[0] > 0.5).count();
    assert!(bricks > 12, "{bricks} vertices of brick");
    // Its faces lie along the grid: of so small a block most vertices are on an edge or a corner, and still a
    // good share look squarely along an axis, which none of a heaped ball's do but a few at its poles.
    let square = whole.built.iter().zip(&whole.normals).filter(|(b, n)| b[0] > 0.5 && n.iter().any(|c| c.abs() > 0.9)).count();
    assert!(square * 3 >= bricks, "{square} of {bricks} brick vertices face along the grid");
    assert!(all.iter().all(|p| p.world.digest() == s.world.digest()), "the block is not the same for both");
    // With none left, none is laid.
    s.give(a, BRICK, -left);
}

fn go(s: &mut Server, all: &mut [Person], steps: u32) {
    for _ in 0..steps {
        s.step();
        for p in all.iter_mut() {
            p.step(s.tick);
        }
    }
}

fn wait_to_play(s: &mut Server, all: &mut [Person]) {
    for _ in 0..1200 {
        go(s, all, 1);
        if all.iter().all(|p| p.client.stage == Stage::Playing) {
            return go(s, all, 90);
        }
    }
    panic!("not in the world: {:?}", all.iter().map(|p| p.client.stage.clone()).collect::<Vec<_>>());
}

fn apart(a: [f32; 3], b: [f32; 3]) -> f32 {
    (0..3).map(|k| (a[k] - b[k]).powi(2)).sum::<f32>().sqrt()
}

#[test]
fn two_people_walk_into_the_cave_and_dig_over_a_poor_connection() {
    let mut s = server();
    // About 100 ms there and back and more, one packet in ten lost each way.
    let mut all = vec![Person::new(&s, 11, 3, 3, 0.1), Person::new(&s, 77, 4, 3, 0.1)];
    wait_to_play(&mut s, &mut all);
    let cave = Land::default().layout().cave;

    // Both run to the mouth, then walk in to the chamber.
    let mut leg = [0; 2];
    for _ in 0..4200 {
        for (p, leg) in all.iter_mut().zip(&mut leg) {
            let far = p.face(cave[*leg]);
            if far < 1.5 && *leg < 1 {
                *leg += 1;
            }
            p.input.keys = if *leg == 1 && far < 1.5 { 0 } else if *leg == 0 { key::AHEAD | key::RUN } else { key::AHEAD };
        }
        go(&mut s, &mut all, 1);
    }
    go(&mut s, &mut all, 60);
    let people = s.people();
    for (p, (id, body)) in all.iter().zip(&people) {
        assert_eq!(p.client.id, *id);
        assert!(apart(body.pos, cave[1]) < 8.0, "in the chamber: {:?}", body.pos);
        assert!(s.world.raycast(body.eye(), [0.0, 0.0, 1.0], 15.0).is_some(), "under its roof");
        // Where they think they are is where they are.
        assert!(apart(p.client.body.pos, body.pos) < 0.01, "{} apart", apart(p.client.body.pos, body.pos));
    }
    // Each sees the other where the server has them.
    for (a, b) in [(0, 1), (1, 0)] {
        let seen = all[a].client.others();
        assert_eq!(seen.len(), 1);
        assert!(apart(seen[0].pos, people[b].1.pos) < 0.05, "seen {:?}, is {:?}", seen[0].pos, people[b].1.pos);
        let t = all[a].client.tally;
        println!("walking: {t:?}");
        // Nobody else changed the ground, so running ahead was right nearly always.
        assert!((t.corrected as f32) < t.states as f32 * 0.05, "{t:?}");
    }

    // Both dig at once, walking on into what they dig, and then back out heaping sand, which slumps.
    for (p, turn) in all.iter_mut().zip([0.0, 1.5]) {
        p.input.keys = key::DIG | key::AHEAD;
        p.input.yaw = pack_yaw(turn);
    }
    // Looking up and down the face as anybody digging does: with a fixed look a lip is left at the feet.
    for t in 0..600 {
        for p in &mut all {
            p.input.pitch = pack_pitch(-0.45 + (t as f32 * 0.07).sin() * 0.55);
        }
        go(&mut s, &mut all, 1);
    }
    for p in &mut all {
        p.input.keys = key::FILL | key::BACK;
        p.input.pitch = pack_pitch(-0.35);
        p.input.material = terrain::demo::SAND;
    }
    go(&mut s, &mut all, 240);
    for p in &mut all {
        p.input.keys = 0;
    }
    // Until the heaps have come to rest, and then two seconds for the last of it to reach everybody.
    let (mut waited, mut quiet) = (0, 0);
    while quiet < 120 && waited < 3000 {
        go(&mut s, &mut all, 1);
        waited += 1;
        quiet = if s.slumping() { 0 } else { quiet + 1 };
    }
    assert!(s.ops_made() > 60, "{} changes", s.ops_made());
    for p in &all {
        println!("digging: {} changes, {:?}, {} kB down", p.client.ops_made(), p.client.tally, p.relay.bytes_down / 1000);
        assert_eq!(p.client.ops_made(), s.ops_made());
        assert!(p.world.digest() == s.world.digest(), "the ground is not the same");
        let body = s.people().iter().find(|b| b.0 == p.client.id).unwrap().1;
        assert!(apart(p.client.body.pos, body.pos) < 0.01);
    }

    // Somebody comes late, over a worse connection still, and has the ground as it is now.
    let mut late = vec![Person::new(&s, 5, 6, 6, 0.2)];
    wait_to_play(&mut s, &mut late);
    assert!(late[0].world.digest() == s.world.digest(), "the late ground is not the same");
    println!("late: {} kB down", late[0].relay.bytes_down / 1000);
}

#[test]
fn a_face_of_their_own_reaches_the_other_over_a_poor_connection() {
    let mut s = server();
    let mut all = [Person::new(&s, 31, 3, 2, 0.1), Person::new(&s, 32, 2, 3, 0.1)];
    wait_to_play(&mut s, &mut all);
    let picture: Vec<u8> = (0..40_000u32).map(|k| (k.wrapping_mul(2_654_435_761) >> 13) as u8).collect();
    all[0].client.me = Some(voxel_net::msg::Face { name: "Aoife".into(), ..Default::default() });
    all[0].client.set_pic(picture.clone());
    all[1].client.me = Some(voxel_net::msg::Face { name: "Brid".into(), ..Default::default() });
    let got = |p: &Person| p.client.faces.keys().find_map(|id| p.client.pic_of(*id).map(|(_, b)| b.to_vec()));
    for _ in 0..40 {
        go(&mut s, &mut all, 60);
        if got(&all[1]).is_some() {
            break;
        }
    }
    assert_eq!(got(&all[1]), Some(picture), "the picture came whole");
    assert_eq!(got(&all[0]), None, "and nobody is given one who has none");
    // They take it off again: the other is told there is none.
    all[0].client.set_pic(Vec::new());
    go(&mut s, &mut all, 200);
    assert_eq!(got(&all[1]), None);
}

#[test]
fn nobody_goes_faster_by_saying_more() {
    let mut s = server();
    let mut all = vec![Person::new(&s, 3, 0, 0, 0.0)];
    wait_to_play(&mut s, &mut all);
    let from = s.people()[0].1.pos;
    all[0].face(Land::default().layout().cave[0]);
    all[0].input.keys = key::AHEAD;
    for _ in 0..120 {
        s.step();
        for _ in 0..5 {
            all[0].step(s.tick);
        }
    }
    let went = apart(s.people()[0].1.pos, from);
    assert!(went < terrain::body::WALK * 2.0 * 1.25, "{went} units in two seconds' walk");
}

#[test]
fn the_wrong_ground_the_wrong_key_and_nobody_there_are_said_so() {
    let mut s = server();
    let at = s.addr().unwrap();
    let mut other = made().clone();
    other.apply(&terrain::Edit::dig([100.0, 100.0, 10.0], 3.0));
    let why = |s: &mut Server, mut c: Client| {
        let mut w = World::new(0.5);
        for _ in 0..700 {
            s.step();
            c.step(&mut w, None, &[], 64.0, Input::default());
            if let Stage::Lost(why) = &c.stage {
                return why.clone();
            }
        }
        panic!("{:?}", c.stage)
    };
    let c = Client::new(at, None, &other, None).unwrap();
    assert!(why(&mut s, c).contains("other ground"));
    let c = Client::new(at, Some([9; 32]), made(), None).unwrap();
    assert!(why(&mut s, c).contains("key"));
    let c = Client::new("127.0.0.1:9", None, made(), None).unwrap();
    assert!(why(&mut s, c).contains("no answer"));
    // One who leaves is gone at once, and one who goes quiet is after a while.
    let mut all = vec![Person::new(&s, 1, 0, 0, 0.0), Person::new(&s, 2, 0, 0, 0.0)];
    wait_to_play(&mut s, &mut all);
    all[0].client.leave();
    go(&mut s, &mut all, 30); // through the server and the relay to the other
    assert_eq!(s.people().len(), 1);
    assert!(all[1].client.others().is_empty());
    for _ in 0..700 {
        s.step();
    }
    assert!(s.people().is_empty());
}

#[test]
fn what_is_dug_is_there_when_the_server_starts_again() {
    let dir = std::env::temp_dir().join(format!("voxel-keep-{}", std::process::id()));
    let file = dir.join("a.world");
    let dig = |s: &mut Server, x: f32| {
        for k in 0..6 {
            let z = 63.0 - s.world.raycast([x, 60.0, 63.0], [0.0, 0.0, -1.0], 63.0).unwrap();
            let kind = if k % 3 == 2 { terrain::Kind::Fill } else { terrain::Kind::Dig };
            assert!(s.change(voxel_net::msg::Op::edit(kind, [x, 60.0, z], 2.0, terrain::demo::SAND, 1.0)));
        }
    };
    let mut s = server();
    assert_eq!(s.keep_in(&file), Ok(false));
    assert!(server().keep_in(&file).unwrap_err().contains("another server"));
    dig(&mut s, 60.0);
    // Saved by itself in a while, off the world's thread; as a server that is killed leaves it.
    for _ in 0..620 {
        s.step();
    }
    let from = std::time::Instant::now();
    while !s.news.iter().any(|n| n.starts_with("saved")) {
        assert!(from.elapsed().as_secs() < 20, "never saved: {:?}", s.news);
        std::thread::sleep(std::time::Duration::from_millis(5));
        s.step();
    }
    let killed = dir.join("killed.world");
    std::fs::copy(&file, &killed).unwrap();
    let was = s.world.digest();
    let mut back = server();
    assert_eq!(back.keep_in(&killed), Ok(true));
    assert!(back.world.digest() == was, "not as it was left");

    // Dug on after it was brought back, stopped properly and started again: old and new are both there, and
    // somebody who joins has them too.
    dig(&mut back, 90.0);
    back.save_now().unwrap();
    let was = back.world.digest();
    drop(back);
    let mut again = server();
    assert_eq!(again.keep_in(&killed), Ok(true));
    assert!(again.world.digest() == was);
    let mut all = vec![Person::new(&again, 9, 1, 0, 0.0)];
    wait_to_play(&mut again, &mut all);
    assert!(all[0].world.digest() == was, "who joins has other ground");
    drop(again);

    // A damaged save is refused and left alone.
    let good = std::fs::read(&killed).unwrap();
    for (at, cut) in [(good.len() / 2, good.len()), (0, good.len()), (30, good.len() - 5), (0, 10)] {
        let mut bad = good[..cut].to_vec();
        if at < bad.len() {
            bad[at] ^= 1;
        }
        std::fs::write(&killed, &bad).unwrap();
        assert!(server().keep_in(&killed).unwrap_err().contains("damaged"));
        assert_eq!(std::fs::read(&killed).unwrap(), bad);
    }
    let mut other = good.clone();
    other[8] ^= 1;
    std::fs::write(&killed, &other).unwrap();
    assert!(server().keep_in(&killed).unwrap_err().contains("other ground"));
    std::fs::remove_dir_all(&dir).unwrap();
}

fn memory_mb() -> f64 {
    let out = std::process::Command::new("ps").args(["-o", "rss=", "-p", &std::process::id().to_string()]).output();
    out.ok().and_then(|o| String::from_utf8_lossy(&o.stdout).trim().parse::<f64>().ok()).unwrap_or(0.0) / 1024.0
}

/// How many can play, and doing how much: a table of the server's step and what it sends, for more and more people
/// (past the 32 a packet tells of, each hears of the nearest 31) at three kinds of play: `walking` (nobody touches
/// the ground), `mixed` (as in the bake-in: about half the time a tool is in use) and `digging` (everybody at the
/// ground all the time, close together). Each case is a server of its own, 20 s of play on fair connections
/// (17 to 50 ms each way, one packet in fifty lost), then everybody stops and must come to have the server's
/// ground. `SIM_PEOPLE=1,8,32` and `SIM_STEPS=1200` change it. The clients run in this process too, on the one
/// thread, so the time it takes says nothing: the server's own step is what is timed.
#[test]
#[ignore]
fn how_many_can_play() {
    let counts: Vec<usize> = std::env::var("SIM_PEOPLE").unwrap_or("1,4,8,16,32,64,128".into()).split(',').filter_map(|n| n.trim().parse().ok()).collect();
    let steps: u32 = std::env::var("SIM_STEPS").ok().and_then(|s| s.parse().ok()).unwrap_or(1200);
    let l = Land::default().layout();
    let middle = [l.hollow[0], l.hollow[1], 0.0];
    println!("sim: {:>6} {:>8} | {:>7} {:>7} {:>7} | {:>9} {:>9} {:>9} | {:>8} {:>8} | {:>7}", "people", "play", "mean ms", "99% ms", "worst", "changes/s", "kB/s each", "Mbit/s", "moved %", "worst u", "settle s");
    for &n in &counts {
        for (play, tools, reach) in [("walking", 0.0f32, 60.0f32), ("mixed", 0.5, 30.0), ("digging", 1.0, 12.0)] {
            let mut s = server();
            s.most = n;
            let mut seed = 500u32;
            let mut all: Vec<Person> = Vec::new();
            // In a few at a time: the server takes so many joining at once and no more.
            while all.len() < n {
                for _ in 0..(n - all.len()).min(8) {
                    seed += 7;
                    all.push(Person::new(&s, seed, 1 + seed % 3, seed % 2, 0.02));
                }
                wait_to_play(&mut s, &mut all);
            }
            let mut dice = Dice(977 + n as u32);
            let mut until = vec![0u32; n];
            let mut goal = vec![middle; n];
            let before: usize = all.iter().map(|p| p.relay.bytes_down).sum();
            let was = s.ops_made();
            let mut took = Vec::with_capacity(steps as usize);
            for t in 0..steps {
                for (i, p) in all.iter_mut().enumerate() {
                    if t >= until[i] {
                        until[i] = t + 40 + (dice.roll() * 200.0) as u32;
                        // More people stand over more ground, or they would be one on top of another.
                        let wide = reach * (n as f32 / 8.0).sqrt().max(1.0);
                        goal[i] = [middle[0] + (dice.roll() - 0.5) * 2.0 * wide, middle[1] + (dice.roll() - 0.5) * 2.0 * wide, 0.0];
                        p.input.material = (dice.roll() * 4.0) as u8 % 4;
                        p.input.brush = 2 + (dice.roll() * 10.0) as u8;
                        let tool = [key::DIG, key::DIG, key::FILL, key::FILL, key::SMOOTH, key::FLATTEN][(dice.roll() * 6.0) as usize % 6];
                        let walk = [key::AHEAD, key::AHEAD | key::RUN, key::AHEAD | key::RUN | key::JUMP, 0][(dice.roll() * 4.0) as usize % 4];
                        p.input.keys = walk | if dice.roll() < tools { tool } else { 0 };
                    }
                    p.face(goal[i]);
                    p.input.pitch = pack_pitch(-0.5 + ((t + i as u32 * 37) as f32 * 0.05).sin() * 0.7);
                }
                let from = std::time::Instant::now();
                s.step();
                took.push(from.elapsed().as_secs_f64() * 1000.0);
                for p in all.iter_mut() {
                    p.step(s.tick);
                }
            }
            let down: usize = all.iter().map(|p| p.relay.bytes_down).sum::<usize>() - before;
            let changes = s.ops_made() - was;
            for p in &mut all {
                p.input.keys = 0;
            }
            let mut waited = 0u32;
            while (s.slumping() || all.iter().any(|p| s.waiting_for(p.client.id) != 0)) && waited < 7200 {
                go(&mut s, &mut all, 1);
                waited += 1;
            }
            let same = all.iter().all(|p| p.world.digest() == s.world.digest());
            let (mut corrected, mut states, mut worst) = (0u32, 0u32, 0.0f32);
            for p in &all {
                corrected += p.client.tally.corrected;
                states += p.client.tally.states;
                worst = worst.max(p.client.tally.worst);
            }
            took.sort_by(|a, b| a.partial_cmp(b).unwrap());
            let secs = steps as f64 / 60.0;
            println!("sim: {:>6} {:>8} | {:>7.2} {:>7.2} {:>7.1} | {:>9.0} {:>9.1} {:>9.2} | {:>8.1} {:>8.2} | {:>7}{}", n, play,
                took.iter().sum::<f64>() / steps as f64, took[took.len() * 99 / 100], took[took.len() - 1], changes as f64 / secs,
                down as f64 / 1000.0 / secs / n as f64, down as f64 * 8.0 / 1e6 / secs, corrected as f64 * 100.0 / states.max(1) as f64, worst,
                format!("{:.1}", waited as f64 / 60.0), if same { "" } else { "  NOT THE SAME GROUND" });
        }
    }
}

/// The bake-in: a full house on poor connections, everybody running about, digging, heaping sand, smoothing and
/// flattening at once, people leaving and others taking their place, for `SOAK_STEPS` steps (60 to a second of the
/// game; 7,200 if not said). Then all stop, and every one of them must have the ground the server has and stand
/// where it has them; so must somebody who joins after it all, and a server started again from what was saved.
///   SOAK_STEPS=36000 cargo test -p voxel-net --release a_full_house -- --ignored --nocapture
#[test]
#[ignore]
fn a_full_house_digs_for_a_long_while() {
    let steps: u32 = std::env::var("SOAK_STEPS").ok().and_then(|s| s.parse().ok()).unwrap_or(7200);
    let most = voxel_net::msg::PEOPLE_MOST;
    let dir = std::env::temp_dir().join(format!("voxel-soak-{}", std::process::id()));
    let file = dir.join("soak.world");
    let mut s = server();
    assert_eq!(s.keep_in(&file), Ok(false));
    let l = Land::default().layout();
    let middle = [l.hollow[0], l.hollow[1], 0.0];
    let before = memory_mb();
    let mut seed = 1000u32;
    let mut join = |s: &Server| {
        seed += 7;
        // From a good line to a bad one: up to 200 ms there and back, wandering, up to one packet in five lost.
        Person::new(s, seed, 1 + seed % 6, seed % 5, (seed % 4) as f32 * 0.066)
    };
    let mut all: Vec<Person> = (0..most).map(|_| join(&s)).collect();
    wait_to_play(&mut s, &mut all);
    let full = memory_mb();
    let mut dice = Dice(4242);
    let mut until = vec![0u32; most];
    let mut goal = vec![middle; most];
    let (mut slow, mut slowest, mut spent) = (Vec::with_capacity(steps as usize), 0.0f64, 0.0f64);
    let (mut came, mut bytes) = (0u32, 0usize);
    let mut going: Option<usize> = None;
    let began = std::time::Instant::now();
    for t in 0..steps {
        for (i, p) in all.iter_mut().enumerate() {
            if t >= until[i] {
                until[i] = t + 40 + (dice.roll() * 260.0) as u32;
                // Most of the time near the others, where what one does is under another's feet.
                let reach = if dice.roll() < 0.7 { 14.0 } else { 70.0 };
                goal[i] = [middle[0] + (dice.roll() - 0.5) * 2.0 * reach, middle[1] + (dice.roll() - 0.5) * 2.0 * reach, 0.0];
                p.input.material = (dice.roll() * 4.0) as u8 % 4;
                p.input.brush = 2 + (dice.roll() * 10.0) as u8;
                p.input.keys = match (dice.roll() * 10.0) as u32 {
                    0 => 0,
                    1 | 2 => key::AHEAD | key::RUN,
                    3 => key::AHEAD | key::RUN | key::JUMP,
                    4 | 5 => key::DIG | key::AHEAD,
                    6 => key::FILL | key::BACK,
                    7 => key::FILL | key::AHEAD | key::JUMP,
                    8 => key::SMOOTH | key::LEFT,
                    _ => key::FLATTEN | key::RIGHT | key::CROUCH,
                };
            }
            if p.client.stage == Stage::Playing {
                p.face(goal[i]);
                p.input.pitch = pack_pitch(-0.5 + ((t + i as u32 * 37) as f32 * 0.05).sin() * 0.7);
            }
        }
        // Every ten seconds somebody goes, and somebody new comes in over the top of all this.
        // Their place is taken once the server has let it go, which is at once if it heard them say so and
        // ten seconds on if that was lost on the way.
        if t % 600 == 599 && going.is_none() {
            let i = (dice.roll() * most as f32) as usize % most;
            all[i].client.leave();
            going = Some(i);
        }
        if let Some(i) = going {
            if s.seats() < most {
                bytes += all[i].relay.bytes_down;
                all[i] = join(&s);
                until[i] = 0;
                came += 1;
                going = None;
            }
        }
        let from = std::time::Instant::now();
        s.step();
        let took = from.elapsed().as_secs_f64() * 1000.0;
        slow.push(took);
        slowest = slowest.max(took);
        spent += took;
        for p in all.iter_mut() {
            p.step(s.tick);
        }
        if t % 3600 == 3599 {
            println!("soak: {} s of the game in {:.0} s, {} changes, {} playing, server step {:.2} ms (worst {:.1}), {:.0} MB",
                (t + 1) / 60, began.elapsed().as_secs_f64(), s.ops_made(), all.iter().filter(|p| p.client.stage == Stage::Playing).count(),
                spent / (t + 1) as f64, slowest, memory_mb());
        }
    }
    // Everybody stops; what is still sliding comes to rest; the last of it reaches everyone.
    if let Some(i) = going {
        while s.seats() >= most {
            go(&mut s, &mut all, 1);
        }
        all[i] = join(&s);
    }
    for p in &mut all {
        p.input.keys = 0;
    }
    wait_to_play(&mut s, &mut all);
    let mut waited = 0;
    while (s.slumping() || waited < 600 || all.iter().any(|p| s.waiting_for(p.client.id) != 0)) && waited < 12000 {
        go(&mut s, &mut all, 1);
        waited += 1;
    }
    // The last of the ground has only now arrived: a few seconds for everybody to come to rest on it.
    go(&mut s, &mut all, 300);
    slow.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let people = s.people();
    assert_eq!(people.len(), most, "everybody is still in");
    let (mut corrected, mut states, mut worst) = (0u32, 0u32, 0.0f32);
    let short: Vec<_> = all.iter().filter(|p| s.waiting_for(p.client.id) != 0)
        .map(|p| (p.client.id, p.client.ops_made(), p.client.stage.clone(), p.relay.delay, p.relay.loss, p.client.tally)).collect();
    assert!(short.is_empty(), "short of the server's {} changes after {waited} steps: {short:?}\nthe server said last: {:?}", s.ops_made(),
        s.news.iter().rev().take(12).collect::<Vec<_>>());
    for p in &all {
        assert!(p.world.digest() == s.world.digest(), "somebody's ground is not the server's");
        let body = people.iter().find(|b| b.0 == p.client.id).expect("the server has them").1;
        assert!(apart(p.client.body.pos, body.pos) < 0.01, "{} from where the server has them", apart(p.client.body.pos, body.pos));
        corrected += p.client.tally.corrected;
        states += p.client.tally.states;
        worst = worst.max(p.client.tally.worst);
        bytes += p.relay.bytes_down;
    }
    println!("soak: the ground was {} when the wait ended", if s.slumping() { "still slumping" } else { "at rest" });
    let secs = (steps + waited) as f64 / 60.0;
    println!("soak: {} steps, {} changes to the ground, {came} came and went, settled in {waited} more steps", steps, s.ops_made());
    println!("soak: server step mean {:.2} ms, half under {:.2}, 99% under {:.2}, worst {:.1} (16.7 is the budget)",
        spent / steps as f64, slow[slow.len() / 2], slow[slow.len() * 99 / 100], slowest);
    println!("soak: {:.1} kB a second down to each, {:.1}% of states moved a body (worst {:.2} units)",
        bytes as f64 / 1000.0 / secs / most as f64, corrected as f64 * 100.0 / states.max(1) as f64, worst);
    println!("soak: memory {before:.0} MB before, {full:.0} with everybody in, {:.0} at the end", memory_mb());
    assert!(slow[slow.len() * 99 / 100] < 16.7, "the server cannot keep its step");

    // Somebody who comes after it all has it all, and so has a server started from what was saved.
    all[0].client.leave();
    for _ in 0..900 {
        if s.seats() < most {
            break;
        }
        go(&mut s, &mut all, 1);
    }
    all[0] = Person::new(&s, 5, 6, 6, 0.2);
    let from = s.tick;
    wait_to_play(&mut s, &mut all);
    for _ in 0..3000 {
        if s.waiting_for(all[0].client.id) == 0 {
            break;
        }
        go(&mut s, &mut all, 1);
    }
    assert!(all[0].world.digest() == s.world.digest(), "who comes late has other ground");
    println!("soak: who came late took {} kB and {:.1} s to be in", all[0].relay.bytes_down / 1000, (s.tick - from) as f32 / 60.0);
    s.save_now().unwrap();
    let was = s.world.digest();
    let size = std::fs::metadata(&file).map(|m| m.len()).unwrap_or(0);
    drop(s);
    let mut back = server();
    assert_eq!(back.keep_in(&file), Ok(true));
    assert!(back.world.digest() == was, "the saved ground is not what was left");
    println!("soak: saved in {} kB and read back the same", size / 1000);
    std::fs::remove_dir_all(&dir).ok();
}

// ---- a country: nobody holds it all, and each is told of what is near ----

fn country() -> &'static terrain::land::Land {
    static L: OnceLock<terrain::land::Land> = OnceLock::new();
    L.get_or_init(|| terrain::land::Land::new(7))
}

/// Somebody in the country: holds the ground round them, as the game does, and keeps count of the trees down.
struct Settler {
    relay: Relay,
    client: Client,
    world: World,
    felled: std::collections::HashMap<u32, u8>,
    input: Input,
}

impl Settler {
    fn new(server: &Server, seed: u32, loss: f32) -> Settler {
        let relay = Relay::new(server.addr().unwrap(), seed, 1, 1, loss);
        let world = World::of(country().clone());
        let client = Client::new(relay.near.local_addr().unwrap(), Some(server.public_key()), &world, None).unwrap();
        Settler { relay, client, world, felled: Default::default(), input: Input { brush: 6, material: 1, ..Default::default() } }
    }
    fn step(&mut self, now: u32) {
        let (land, pos) = (country(), self.client.body.pos);
        let edge = terrain::CHUNK as f32 * land.voxel;
        let c = ((pos[0] / edge).floor() as i32, (pos[1] / edge).floor() as i32);
        let mut rocks = Vec::new();
        for dx in -1..=1 {
            for dy in -1..=1 {
                self.world.load_column(c.0 + dx, c.1 + dy);
                terrain::land::trunks(&land.trees(c.0 + dx, c.1 + dy), pos, |id| self.felled.get(&id).copied().unwrap_or(0), &mut rocks);
            }
        }
        let pool = land.pool_at(pos[0], pos[1]);
        let news = self.client.step(&mut self.world, pool.as_ref(), &rocks, terrain::land::TOP, self.input);
        for op in news.fell {
            let tree = land.tree_at(op.at[0], op.at[1]).expect("a tree was felled where none stands");
            self.felled.insert(tree.id, 1 + op.material);
        }
        self.felled.extend(news.down);
        self.relay.step(now);
    }
    fn face(&mut self, to: [f32; 3]) {
        let (dx, dy) = (to[0] - self.client.body.pos[0], to[1] - self.client.body.pos[1]);
        self.input.yaw = pack_yaw((-dx).atan2(-dy));
    }
    /// How many of the chunks the server has changed are not the same here.
    fn wrong(&self, s: &Server) -> usize {
        s.changed().into_iter().filter(|k| !self.world.same_at(&s.world, *k)).count()
    }
}

fn live(s: &mut Server, all: &mut [Settler], steps: u32) {
    for _ in 0..steps {
        s.step();
        for p in all.iter_mut() {
            p.step(s.tick);
        }
    }
}

/// Goes on until the ground is at rest and everybody has been sent all that is theirs.
fn rest(s: &mut Server, all: &mut [Settler]) {
    let mut quiet = 0;
    for _ in 0..6000 {
        live(s, all, 1);
        quiet = if s.slumping() || all.iter().any(|p| s.waiting_for(p.client.id) != 0) { 0 } else { quiet + 1 };
        if quiet > 90 {
            return;
        }
    }
    panic!("never came to rest");
}

/// Two in a country 16 km across. What one digs the other has while near; one who is far off is told nothing of
/// it, and has it as it stands on coming back; a felled tree is down for everybody, those who come later too.
#[test]
fn in_a_country_each_is_told_of_what_is_near() {
    let land = country();
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    s.free = true;
    let mut all = vec![Settler::new(&s, 11, 0.03), Settler::new(&s, 12, 0.03)];
    for _ in 0..1200 {
        live(&mut s, &mut all, 1);
        if all.iter().all(|p| p.client.stage == Stage::Playing && p.client.placed()) {
            break;
        }
    }
    assert!(all.iter().all(|p| p.client.stage == Stage::Playing), "not in the country");
    live(&mut s, &mut all, 120);
    let (a, b) = (all[0].client.id, all[1].client.id);
    let home = s.people().iter().find(|p| p.0 == a).unwrap().1.pos;
    assert!(home[2] > terrain::land::SEA, "started under the sea: {home:?}");
    // Both stand on the ground the server has them on.
    for p in &all {
        let body = s.people().iter().find(|b| b.0 == p.client.id).unwrap().1;
        assert!(apart(p.client.body.pos, body.pos) < 0.05, "{:?} here, {:?} there", p.client.body.pos, body.pos);
        assert!(body.on_ground, "hanging in the air: {body:?}");
    }

    // One digs, and both have what was dug.
    all[0].input.keys = key::DIG;
    all[0].input.pitch = pack_pitch(-0.8);
    live(&mut s, &mut all, 420);
    all[0].input.keys = 0;
    rest(&mut s, &mut all);
    let dug = s.changed().len();
    assert!(dug > 0 && s.ops_made() > 5, "{dug} chunks changed by {} changes", s.ops_made());
    assert_eq!((all[0].wrong(&s), all[1].wrong(&s)), (0, 0), "near, and not the same ground");

    // The other goes a long way off, and is told nothing of what is done here.
    let (x, y) = (home[0] + 700.0, home[1]);
    s.put(b, [x, y, land.height(x, y).max(terrain::land::SEA) + 1.0]);
    live(&mut s, &mut all, 240);
    assert!(!s.knows(b, ((home[0] / 16.0) as i32, (home[1] / 16.0) as i32)));
    let (told, down) = (all[1].client.ops_made(), all[1].relay.bytes_down);
    all[0].input.keys = key::DIG | key::AHEAD;
    live(&mut s, &mut all, 300);
    all[0].input.keys = key::FILL;
    all[0].input.pitch = pack_pitch(-0.35);
    live(&mut s, &mut all, 200);
    all[0].input.keys = 0;
    rest(&mut s, &mut all);
    assert!(s.changed().len() >= dug);
    assert_eq!(all[0].wrong(&s), 0, "the digger has other ground than the server");
    assert_eq!(all[1].client.ops_made(), told, "told of what was done 700 m away");
    assert!(all[1].wrong(&s) > 0, "has what nobody sent");
    println!("country: away, {} bytes a second down", (all[1].relay.bytes_down - down) * 60 / 500);

    // Back again, it has the ground as it now stands.
    s.put(b, [home[0] + 3.0, home[1] + 3.0, home[2] + 3.0]);
    live(&mut s, &mut all, 60);
    rest(&mut s, &mut all);
    assert_eq!(all[1].wrong(&s), 0, "back, and not the same ground");

    // A tree is felled: it is down for both, and its wood is the feller's.
    let edge = 16.0;
    let c = ((home[0] / edge) as i32, (home[1] / edge) as i32);
    let mut trees: Vec<terrain::land::Tree> = Vec::new();
    for ring in 0..40i32 {
        for dx in -ring..=ring {
            for dy in -ring..=ring {
                if dx.abs().max(dy.abs()) == ring {
                    trees.extend(land.trees(c.0 + dx, c.1 + dy).into_iter().filter(|t| !s.felled().contains(&t.id)));
                }
            }
        }
        // One to be struck from its west side on the level: a common tree, alone, on ground that does not fall away.
        // And clear of what has been dug at the start.
        trees.retain(|t| t.size < 1.3 && (land.height(t.at[0] - 1.3, t.at[1]) - t.at[2]).abs() < 0.25 && (t.at[0] - home[0]).abs().max((t.at[1] - home[1]).abs()) > 14.0);
        let alone = trees.iter().find(|t| trees.iter().all(|o| o.id == t.id || (o.at[0] - t.at[0]).powi(2) + (o.at[1] - t.at[1]).powi(2) > 16.0)).copied();
        if let Some(t) = alone {
            trees = vec![t];
            break;
        }
        trees.clear();
    }
    let tree = *trees.first().expect("no tree within 640 m of the start");
    s.put(a, [tree.at[0] - 1.3, tree.at[1], tree.at[2] + 1.5]);
    live(&mut s, &mut all, 180);
    all[0].face(tree.at);
    all[0].input.pitch = pack_pitch(0.0);
    all[0].input.keys = key::DIG;
    let wood = s.bag_of(a).unwrap()[terrain::demo::WOOD as usize];
    for _ in 0..(tree.blows() + 3) * 40 {
        live(&mut s, &mut all, 1);
        all[0].face(tree.at);
        if s.felled().contains(&tree.id) {
            break;
        }
    }
    all[0].input.keys = 0;
    assert!(s.felled().contains(&tree.id), "the tree still stands after {} blows' worth", tree.blows() + 3);
    rest(&mut s, &mut all);
    let got = s.bag_of(a).unwrap()[terrain::demo::WOOD as usize] - wood;
    assert!((got - tree.wood()).abs() < 0.01, "{got} wood of {}", tree.wood());
    assert_eq!(all[0].client.bag[terrain::demo::WOOD as usize], (wood + got) as u16);
    for p in &all {
        if s.knows(p.client.id, tree.column(0.5)) {
            assert_eq!(p.felled.get(&tree.id), Some(&1), "player {} does not see it down", p.client.id);
        }
    }
    assert_eq!(all[0].felled.get(&tree.id), Some(&1));

    // Somebody who comes afterwards finds the ground dug and the tree down, if they come near it.
    s.save_now().ok();
    all.push(Settler::new(&s, 13, 0.1));
    for _ in 0..1800 {
        live(&mut s, &mut all, 1);
        if all[2].client.stage == Stage::Playing {
            break;
        }
    }
    assert_eq!(all[2].client.stage, Stage::Playing);
    rest(&mut s, &mut all);
    assert_eq!(all[2].wrong(&s), 0, "who comes late has other ground");
    if s.knows(all[2].client.id, tree.column(0.5)) {
        assert_eq!(all[2].felled.get(&tree.id), Some(&1), "who comes late sees the tree standing");
    }
    // The server holds the ground under people and no more of the country than that.
    assert!(s.world.columns_held() <= 3 * 49, "{} columns held for three people", s.world.columns_held());
    println!("country: {} chunks changed, {} trees down, {} columns held, late {} kB", s.changed().len(), s.felled().len(), s.world.columns_held(), all[2].relay.bytes_down / 1000);

    // It grows again in time (here at once, and with people standing by): up for the server, and for all who saw it down.
    s.regrow_ticks = 0;
    s.regrow_clear = -1;
    live(&mut s, &mut all, 700);
    assert!(!s.felled().contains(&tree.id), "the tree never grew again");
    for p in &all {
        if s.knows(p.client.id, tree.column(0.5)) {
            assert_eq!(p.felled.get(&tree.id), Some(&0), "player {} still sees it down", p.client.id);
        }
    }
}

/// What is dug and felled in a country is there when its server starts again.
#[test]
fn a_country_is_kept() {
    let dir = std::env::temp_dir().join(format!("voxel-country-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("country.world");
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(s.keep_in(&file), Ok(false));
    let mut all = vec![Settler::new(&s, 21, 0.0)];
    for _ in 0..1200 {
        live(&mut s, &mut all, 1);
        if all[0].client.stage == Stage::Playing && all[0].client.placed() {
            break;
        }
    }
    live(&mut s, &mut all, 60);
    all[0].input.keys = key::DIG;
    all[0].input.pitch = pack_pitch(-0.8);
    live(&mut s, &mut all, 300);
    all[0].input.keys = 0;
    rest(&mut s, &mut all);
    let changed = s.changed();
    assert!(!changed.is_empty());
    s.save_now().unwrap();
    let was = s.world.digest();
    drop(s);
    let mut back = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(back.keep_in(&file), Ok(true));
    // Nothing of it is in memory until somebody comes near, or all of it is asked for.
    assert!(back.changed().is_empty(), "taken up with nobody there");
    back.wake_all();
    assert_eq!(back.changed(), changed);
    assert!(back.world.digest() == was, "the saved country is not what was left");
    // It is kept by region: a file for each 256 units square that anything was done in, and no ground in the
    // file that names it. Digging somewhere far off writes that region and leaves the first as it was.
    let regions = dir.join("country.world.d");
    let listed = || {
        let mut all: Vec<_> = std::fs::read_dir(&regions).unwrap().map(|e| e.unwrap().path()).collect();
        all.sort();
        all
    };
    let first = listed();
    assert!(!first.is_empty() && first.len() <= 4, "{first:?}");
    assert!(std::fs::metadata(&file).unwrap().len() < 100, "the ground is in the file that should only name it");
    let stamp = |f: &std::path::PathBuf| (std::fs::read(f).unwrap(), std::fs::metadata(f).unwrap().modified().unwrap());
    let before: Vec<_> = first.iter().map(stamp).collect();
    std::thread::sleep(std::time::Duration::from_millis(1100));
    // The middle of a region four on, so the hole is in one region whatever the land.
    let far = back.post().unwrap().map(|c| ((c / 256.0).floor() + 4.5) * 256.0);
    let high = terrain::land::Land::new(7).height(far[0], far[1]);
    assert!(back.change(voxel_net::msg::Op::edit(terrain::Kind::Dig, [far[0], far[1], high], 2.0, 0, 1.0)));
    back.save_now().unwrap();
    let both = listed();
    assert_eq!(both.len(), first.len() + 1, "{both:?}");
    assert!(first.iter().map(stamp).collect::<Vec<_>>() == before, "a region nothing was done in was written again");
    // (Chunk by chunk: `back` still holds the ground it made round the hole to dig it, which is not kept.)
    let now = back.changed();
    assert!(now.len() > changed.len());
    let was = back.world.only(&now);
    drop(back);
    let mut again = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(again.keep_in(&file), Ok(true));
    // Somebody who comes in where everybody begins brings the hole there into memory, and not the far one;
    // when they have gone and it has been a while, that is let go of again. Asked for, it is all there.
    assert!(again.changed().is_empty());
    let mut one = vec![Settler::new(&again, 22, 0.0)];
    rest(&mut again, &mut one);
    assert_eq!(again.changed(), changed, "what is near somebody is not what was dug there");
    assert_eq!(one[0].wrong(&again), 0, "they have other ground than the server");
    one[0].client.leave();
    live(&mut again, &mut one, 150);
    assert!(again.changed().is_empty(), "held with nobody near: {:?}", again.changed());
    again.wake_all();
    // (A chunk a change reached and left as it was made is counted changed until the server starts again.)
    let has = again.changed();
    assert!(has.len() > changed.len() && has.iter().all(|k| now.contains(k)), "{has:?} is not of {now:?}");
    assert!(now.iter().all(|k| again.world.same_at(&was, *k)), "the far hole was not kept");
    drop(again);
    // A region that is damaged is said so, and nothing is taken up.
    let bad = &both[0];
    let mut bytes = std::fs::read(bad).unwrap();
    let last = bytes.len() - 1;
    bytes[last] ^= 1;
    std::fs::write(bad, &bytes).unwrap();
    let mut hurt = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert!(hurt.keep_in(&file).unwrap_err().contains("damaged"));
    drop(hurt);
    bytes[last] ^= 1;
    std::fs::write(bad, &bytes).unwrap();
    // Another country will not take it.
    let mut other = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(8)).unwrap();
    assert!(other.keep_in(&file).is_err());
    std::fs::remove_dir_all(&dir).ok();
}

/// Old diggings fall in: what was dug under the ground of a country and left is as the land made it again, but
/// not the pit at the surface, and not a working with timber set in it.
#[test]
fn old_diggings_fall_in_but_not_a_propped_one() {
    let dir = std::env::temp_dir().join(format!("voxel-cavein-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("country.world");
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(s.keep_in(&file), Ok(false));
    let land = terrain::land::Land::new(7);
    let post = s.post().unwrap();
    let key_of = |at: [f32; 3]| ((at[0] / 16.0).floor() as i32, (at[1] / 16.0).floor() as i32, (at[2] / 16.0).floor() as i32);
    // The middle of a chunk well under the ground, so a small hole is in that chunk alone.
    let deep_at = |x: f32, y: f32| {
        let (x, y) = ((x / 16.0).floor() * 16.0 + 8.0, (y / 16.0).floor() * 16.0 + 8.0);
        [x, y, ((land.height(x, y) - 40.0) / 16.0).floor() * 16.0 + 8.0]
    };
    let left = deep_at(post[0] + 40.0, post[1]);
    let propped = deep_at(post[0] - 90.0, post[1]);
    let pit = [post[0] + 40.0, post[1] + 60.0, land.height(post[0] + 40.0, post[1] + 60.0)];
    for at in [left, propped, pit] {
        assert!(s.change(voxel_net::msg::Op::edit(terrain::Kind::Dig, at, 2.5, 0, 1.0)), "nothing dug at {at:?}");
    }
    assert!(s.change(voxel_net::msg::Op::block([propped[0], propped[1], propped[2] - 1.5], terrain::castle::BLOCK, terrain::demo::TIMBER, false)));
    s.save_now().unwrap();
    let before = s.changed();
    assert!(before.contains(&key_of(left)) && before.contains(&key_of(propped)) && before.contains(&key_of(pit)), "{before:?}");
    drop(s);

    // A week is not up: nothing falls.
    let mut back = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(back.keep_in(&file), Ok(true));
    for _ in 0..4 {
        back.cave_in();
    }
    back.wake_all();
    assert_eq!(back.changed(), before, "it fell in at once");
    drop(back);

    // It is: the one left has fallen in, the propped one and the pit have not, and it is so on disk.
    let mut back = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(back.keep_in(&file), Ok(true));
    back.cave_secs = 0;
    for _ in 0..8 {
        back.cave_in();
    }
    back.wake_all();
    let after = back.changed();
    assert!(!after.contains(&key_of(left)), "the old digging is still open");
    assert!(after.contains(&key_of(propped)), "the propped working fell in");
    assert!(after.contains(&key_of(pit)), "the pit at the surface was filled");
    back.save_now().unwrap();
    // Whoever comes has the ground the server has.
    let mut one = vec![Settler::new(&back, 31, 0.0)];
    rest(&mut back, &mut one);
    assert_eq!(one[0].wrong(&back), 0, "they have other ground than the server");
    drop(back);
    let mut again = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    assert_eq!(again.keep_in(&file), Ok(true));
    again.wake_all();
    assert_eq!(again.changed(), after, "what fell in was not kept so");

    // Somebody who saw a digging open, went away and came back after it fell in has it as the server has.
    assert!(again.change(voxel_net::msg::Op::edit(terrain::Kind::Dig, left, 2.5, 0, 1.0)));
    again.save_now().unwrap();
    let mut one = vec![Settler::new(&again, 32, 0.0)];
    rest(&mut again, &mut one);
    assert!(again.knows(one[0].client.id, (key_of(left).0, key_of(left).1)), "they were never near it");
    assert_eq!(one[0].wrong(&again), 0);
    let home = one[0].client.body.pos;
    again.put(one[0].client.id, [home[0] + 3000.0, home[1], land.height(home[0] + 3000.0, home[1]) + 2.0]);
    live(&mut again, &mut one, 400);
    rest(&mut again, &mut one);
    again.cave_secs = 0;
    for _ in 0..8 {
        again.cave_in();
    }
    again.put(one[0].client.id, home);
    live(&mut again, &mut one, 400);
    rest(&mut again, &mut one);
    assert!(!again.changed().contains(&key_of(left)), "it did not fall in while they were away");
    assert_eq!(one[0].wrong(&again), 0, "they still have the digging that fell in");
    std::fs::remove_dir_all(&dir).ok();
}

/// Somebody in a pit cut through to a river swims in it, as the server has it: the water came in.
#[test]
fn a_pit_cut_through_to_the_river_is_swum_in() {
    let mut s = Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::country(7)).unwrap();
    let l = terrain::land::Land::new(7);
    let from = s.post().unwrap();
    let mut found = None;
    'look: for r in (10..600).step_by(4) {
        for k in 0..32 {
            let a = k as f32 * std::f32::consts::TAU / 32.0;
            let (x, y) = (from[0] + a.cos() * r as f32, from[1] + a.sin() * r as f32);
            if let Some((level, _)) = l.water_by(x, y).filter(|w| w.0 > terrain::land::SEA + 0.01) {
                for back in 1..40 {
                    let (bx, by) = (x - a.cos() * back as f32, y - a.sin() * back as f32);
                    if l.water_by(bx, by).is_none() {
                        found = Some(([bx, by], [-a.cos(), -a.sin()], level));
                        break 'look;
                    }
                }
            }
        }
    }
    let (bank, out, level) = found.expect("no water within 600 of where people start");
    let mut all = vec![Settler::new(&s, 41, 0.0)];
    rest(&mut s, &mut all);
    let id = all[0].client.id;
    let pit = [bank[0] + out[0] * 5.0, bank[1] + out[1] * 5.0];
    // A pit in the dry, deep under the river's level, the bank standing: they stand on its floor in the air.
    for depth in 0..5 {
        assert!(s.change(voxel_net::msg::Op::edit(terrain::Kind::Dig, [pit[0], pit[1], level + 1.0 - depth as f32], 1.5, 0, 1.0)));
    }
    s.put(id, [pit[0], pit[1], level - 1.0]);
    live(&mut s, &mut all, 240);
    let body = s.people()[0].1;
    assert!(!body.swimming, "swimming in a dry pit");
    assert!(body.pos[2] < level - 1.5, "not down in the pit: {} under a level of {level}", body.pos[2]);
    // The bank cut through: the water is in, and they are afloat in it near its level.
    for step in -1..5 {
        for depth in 0..4 {
            s.change(voxel_net::msg::Op::edit(terrain::Kind::Dig, [bank[0] + out[0] * step as f32, bank[1] + out[1] * step as f32, level + 0.5 - depth as f32], 1.5, 0, 1.0));
        }
    }
    s.put(id, [pit[0], pit[1], level - 1.0]);
    live(&mut s, &mut all, 240);
    let body = s.people()[0].1;
    assert!(body.swimming, "not swimming in a pit the river has come in to, at {:?} with the level {level}", body.pos);
    assert!(body.pos[2] > level - 2.2, "sunk: {} under a level of {level}", body.pos[2]);
}

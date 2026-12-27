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
        let relay = Relay::new(server.addr().unwrap(), seed, delay, wander, loss);
        let world = made().clone();
        let l = Land::default().layout();
        let pool = Pool::find(&world, l.hollow, l.top);
        let client = Client::new(relay.near.local_addr().unwrap(), Some(server.public_key()), &world).unwrap();
        Person { relay, client, world, pool, top: l.top, input: Input { brush: 6, material: 1, ..Default::default() } }
    }
    fn step(&mut self, now: u32) {
        self.client.step(&mut self.world, Some(&self.pool), self.top, self.input);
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
    Server::new("127.0.0.1:0", ServerKeys::generate().0, Land::default()).unwrap()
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
    let mut waited = 0;
    while (s.slumping() || waited < 120) && waited < 3000 {
        go(&mut s, &mut all, 1);
        waited += 1;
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
    assert_eq!(late[0].client.ops_made(), s.ops_made());
    assert!(late[0].world.digest() == s.world.digest(), "the late ground is not the same");
    println!("late: {} kB down", late[0].relay.bytes_down / 1000);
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
            c.step(&mut w, None, 64.0, Input::default());
            if let Stage::Lost(why) = &c.stage {
                return why.clone();
            }
        }
        panic!("{:?}", c.stage)
    };
    let c = Client::new(at, None, &other).unwrap();
    assert!(why(&mut s, c).contains("other ground"));
    let c = Client::new(at, Some([9; 32]), made()).unwrap();
    assert!(why(&mut s, c).contains("key"));
    let c = Client::new("127.0.0.1:9", None, made()).unwrap();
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

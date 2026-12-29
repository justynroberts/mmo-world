//! `voxel-server [--listen 127.0.0.1:7870] [--key FILE] [--world FILE] [--most N] [--free] [--country SEED] [--square] [--check]`: one voxel world for several people.

use proto::secure::{from_hex32, to_hex, ServerKeys};
use std::io::Write;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};
use voxel_net::server::Server;
use voxel_net::{Land, HZ};

const USAGE: &str = "voxel-server [--listen ADDR:PORT] [--key FILE] [--world FILE] [--most N] [--free] [--country SEED] [--square] [--check]
  --listen  where to listen (127.0.0.1:7870: this computer only; 0.0.0.0:7870 lets others on the network in)
  --key     keep the server's key in this file, so it is the same next time (made if it is not there)
  --world   keep what is dug and built in this file, and beside it who has been here (data/voxel.country, or
            data/voxel.world for a square; \"none\" keeps nothing)
  --most    how many may play at once (32; each is shown the 31 nearest, so more is a matter of the line: about
            45 kB a second down to each with 128 digging)
  --country the 16 km country grown from this seed (7 unless given, and the game's own): what is played, and each
            player is sent only what is near them
  --square  the 256 m square it began as, in place of the country (clients join with --square too)
  --free    building costs nothing: nobody needs to have dug what they build with
  --check   say what the ground adds up to every ten seconds, to hold against what a client has";

static STOP: AtomicBool = AtomicBool::new(false);

extern "C" fn on_signal(_: libc::c_int) {
    STOP.store(true, Ordering::Relaxed);
}

fn stop(why: String) -> ! {
    eprintln!("{why}");
    std::process::exit(1)
}

fn keys(file: Option<&str>) -> ServerKeys {
    let Some(file) = file else { return ServerKeys::generate().0 };
    match std::fs::read_to_string(file) {
        Ok(s) => match from_hex32(s.trim()) {
            Some(secret) => ServerKeys::from_secret(secret),
            None => stop(format!("{file} does not hold a key")),
        },
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            let (keys, secret) = ServerKeys::generate();
            let mut how = std::fs::OpenOptions::new();
            how.write(true).create_new(true);
            #[cfg(unix)]
            std::os::unix::fs::OpenOptionsExt::mode(&mut how, 0o600);
            if let Err(e) = how.open(file).and_then(|mut f| f.write_all(to_hex(&secret).as_bytes())) {
                stop(format!("cannot write {file}: {e}"));
            }
            keys
        }
        Err(e) => stop(format!("cannot read {file}: {e}")),
    }
}

fn main() {
    let (mut listen, mut key, mut check) = ("127.0.0.1:7870".to_string(), None, false);
    let (mut most, mut free) = (None, false);
    // The country unless told otherwise, kept apart from a square's world.
    let mut world = "data/voxel.country".to_string();
    let mut land = Land::country(7);
    let mut args = std::env::args().skip(1).peekable();
    while let Some(a) = args.next() {
        if a == "--free" {
            free = true;
            continue;
        }
        if a == "--country" {
            let seed = args.peek().and_then(|v| v.parse::<u32>().ok());
            if seed.is_some() {
                args.next();
            }
            land = Land::country(seed.unwrap_or(7));
            continue;
        }
        if a == "--square" {
            land = Land::default();
            if world == "data/voxel.country" {
                world = "data/voxel.world".to_string();
            }
            continue;
        }
        if a == "--check" {
            check = true;
            continue;
        }
        match (a.as_str(), args.next()) {
            ("--listen", Some(v)) => listen = v,
            ("--most", Some(v)) => most = Some(v.parse::<usize>().ok().filter(|n| (1..=1024).contains(n)).unwrap_or_else(|| stop(format!("--most {v}: a number from 1 to 1024")))),
            ("--key", Some(v)) => key = Some(v),
            ("--world", Some(v)) => world = v,
            _ => stop(USAGE.to_string()),
        }
    }
    let mut server = Server::new(&listen, keys(key.as_deref()), land).unwrap_or_else(|e| stop(format!("cannot listen on {listen}: {e}")));
    server.most = most.unwrap_or(server.most);
    server.free = free;
    if world != "none" {
        match server.keep_in(Path::new(&world)) {
            Ok(true) => println!("the world as it was left, from {world}"),
            Ok(false) => println!("a new world, to be kept in {world}"),
            Err(e) => stop(e),
        }
    }
    // Asked to stop, it saves first.
    unsafe {
        let on = on_signal as extern "C" fn(libc::c_int) as libc::sighandler_t;
        libc::signal(libc::SIGINT, on);
        libc::signal(libc::SIGTERM, on);
    }
    println!("voxel world on {}, key {}", server.addr().map_or(listen, |a| a.to_string()), to_hex(&server.public_key()));
    let step = Duration::from_secs(1) / HZ;
    let mut next = Instant::now();
    let (mut worst, mut spent, mut ops) = (Duration::ZERO, Duration::ZERO, u32::MAX);
    while !STOP.load(Ordering::Relaxed) {
        let from = Instant::now();
        server.step();
        let took = from.elapsed();
        worst = worst.max(took);
        spent += took;
        for line in server.news.drain(..) {
            println!("{line}");
        }
        if server.tick % (10 * HZ) == 0 {
            if check && server.ops_made() != ops {
                // Everybody with this many changes made has this ground, or something is wrong.
                println!("{} changes to the ground, now {:016x}", server.ops_made(), server.world.digest());
                ops = server.ops_made();
            }
            if !server.people().is_empty() {
                println!("{} here; a step takes {:.2} ms, {:.1} at worst", server.people().len(), spent.as_secs_f64() * 1000.0 / (10 * HZ) as f64, worst.as_secs_f64() * 1000.0);
            }
            (worst, spent) = (Duration::ZERO, Duration::ZERO);
        }
        next += step;
        match next.checked_duration_since(Instant::now()) {
            Some(rest) => std::thread::sleep(rest),
            // Far behind (the computer slept): go on from now and not through all that was missed.
            None if next.elapsed() > Duration::from_millis(250) => next = Instant::now(),
            None => {}
        }
    }
    if let Err(e) = server.save_now() {
        stop(e);
    }
    println!("stopped{}", if world == "none" { String::new() } else { format!("; the world is in {world}") });
}

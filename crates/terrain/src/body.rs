//! How a body moves over, under and through the ground: walks, runs, crouches, jumps, climbs ledges, slides off
//! what is too steep and swims. One step of it is the same code for the server, a client running ahead of the
//! server, and the offline demo, so what a player sees is what the server will say happened.
//!
//! Yaw and pitch are the client's: looking along yaw 0 is towards -y, and yaw turns left.

use crate::world::World;
use crate::Vec3;

pub const RADIUS: f32 = 0.35;
pub const STAND: f32 = 1.8;
pub const CROUCH: f32 = 1.0;
pub const EYE_BELOW_TOP: f32 = 0.15;
pub const WALK: f32 = 1.5;
pub const RUN: f32 = 6.0;
pub const CREEP: f32 = 1.0;
const ACCEL: f32 = 14.0;
const AIR_ACCEL: f32 = 3.0;
const GRAVITY: f32 = 9.8;
const JUMP: f32 = 4.4;
/// The ground's normal must be at least this upright to stand on (45 degrees), and less than `SLIDES` it cannot
/// even be climbed (50 degrees). Steeper than loose earth lies when it has slumped (`demo::repose`: soil at 40
/// degrees, and a degree or two over in places): at 40 whoever dug a pit could not walk out of it.
const WALKABLE: f32 = 0.707;
const SLIDES: f32 = 0.643;
/// A ledge this far above the feet, or more, is climbed and not stepped onto.
const LEDGE_LOW: f32 = 0.6;
const LEDGE_HIGH: f32 = 2.05;
const CLIMB_SECS: f32 = 0.55;
/// How fast a face too high to reach the top of is gone up, hand over hand.
pub const SCALE: f32 = 1.3;
/// Deeper than this over the feet and it is swimming, not wading.
const WADE: f32 = 0.9;
const SWIM: f32 = 1.3;
const SWIM_FAST: f32 = 2.2;
/// How much of the body is under when it floats.
const FLOATS_AT: f32 = 1.45;

/// Still water in a hollow: its middle at the surface, and how far out the shore is along each spoke from there.
#[derive(Clone, Debug)]
pub struct Pool {
    pub at: Vec3,
    pub shore: Vec<f32>,
}

pub const SPOKES: usize = 48;

impl Pool {
    /// Fills a hollow to just under where it would spill. Its shore is found by walking out from the middle each
    /// way until the ground comes up out of the water.
    pub fn find(w: &World, middle: [f32; 2], top: f32) -> Pool {
        let high = |x: f32, y: f32| top - 0.5 - w.raycast([x, y, top - 0.5], [0.0, 0.0, -1.0], top + 10.0).unwrap_or(top);
        let way = |k: usize| {
            let a = k as f32 * std::f32::consts::TAU / SPOKES as f32;
            [a.cos(), a.sin()]
        };
        let bed = high(middle[0], middle[1]);
        let mut spill = f32::MAX;
        for k in 0..SPOKES {
            let d = way(k);
            let rim = (1..41).map(|s| high(middle[0] + d[0] * s as f32, middle[1] + d[1] * s as f32)).fold(f32::MIN, f32::max);
            spill = spill.min(rim);
        }
        let level = (bed + 2.2).min(spill - 0.3);
        let shore = (0..SPOKES)
            .map(|k| {
                let d = way(k);
                let mut out = 0.5;
                while out < 60.0 && high(middle[0] + d[0] * out, middle[1] + d[1] * out) < level {
                    out += 0.5;
                }
                out
            })
            .collect();
        Pool { at: [middle[0], middle[1], level], shore }
    }

    /// How deep the water is over a point: nothing outside the pool, or above its surface.
    pub fn over(&self, p: Vec3) -> f32 {
        if p[2] >= self.at[2] {
            return 0.0;
        }
        let (dx, dy) = (p[0] - self.at[0], p[1] - self.at[1]);
        let spoke = dy.atan2(dx).rem_euclid(std::f32::consts::TAU) / std::f32::consts::TAU * SPOKES as f32;
        let k = spoke as usize % SPOKES;
        let reach = self.shore[k] + (self.shore[(k + 1) % SPOKES] - self.shore[k]) * (spoke - spoke.floor()) + 1.0;
        if (dx * dx + dy * dy).sqrt() < reach { self.at[2] - p[2] } else { 0.0 }
    }
}

/// What there is to move about in.
pub struct Place<'a> {
    pub world: &'a World,
    pub pool: Option<&'a Pool>,
    /// Rocks standing on the ground: middle, top and how wide, in the way like walls.
    pub rocks: &'a [[f32; 4]],
    /// Where a body that fell off the bottom of the world comes back.
    pub top: f32,
}

/// What the body is asked to do for one step.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Wish {
    /// 1 on, -1 back; 1 right, -1 left.
    pub ahead: f32,
    pub side: f32,
    pub jump: bool,
    pub crouch: bool,
    pub run: bool,
    pub yaw: f32,
    pub pitch: f32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Climb {
    pub from: Vec3,
    pub to: Vec3,
    pub t: f32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Body {
    /// The feet.
    pub pos: Vec3,
    pub vel: Vec3,
    pub on_ground: bool,
    pub crouching: bool,
    pub swimming: bool,
    pub climb: Option<Climb>,
}

/// What a step did that is worth hearing.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Felt {
    /// How fast it was falling when it landed, or went into the water; 0 if it did not.
    pub landed: f32,
    pub splashed: f32,
    pub climbed: bool,
    /// Going up a face hand over hand, this step.
    pub scaling: bool,
}

fn towards(a: f32, b: f32, most: f32) -> f32 {
    if (b - a).abs() <= most { b } else { a + most * (b - a).signum() }
}
fn dot(a: Vec3, b: Vec3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}
fn len(a: Vec3) -> f32 {
    dot(a, a).sqrt()
}
fn up(p: Vec3, by: f32) -> Vec3 {
    [p[0], p[1], p[2] + by]
}
fn ease(from: f32, to: f32, x: f32) -> f32 {
    let t = ((x - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Which way a yaw and pitch look.
pub fn look(yaw: f32, pitch: f32) -> Vec3 {
    [-yaw.sin() * pitch.cos(), -yaw.cos() * pitch.cos(), pitch.sin()]
}

impl Body {
    pub fn at(pos: Vec3) -> Body {
        Body { pos, ..Default::default() }
    }

    pub fn height(&self) -> f32 {
        if self.crouching { CROUCH } else { STAND }
    }

    pub fn eye(&self) -> Vec3 {
        up(self.pos, self.height() - EYE_BELOW_TOP)
    }

    /// Moves it on by `dt` seconds.
    pub fn step(&mut self, g: &Place, i: &Wish, dt: f32) -> Felt {
        let mut felt = Felt::default();
        if let Some(mut c) = self.climb {
            // Up first, then forward: the path hands and knees take.
            c.t = (c.t + dt / CLIMB_SECS).min(1.0);
            let (rise, along) = (ease(0.0, 0.7, c.t), ease(0.45, 1.0, c.t));
            for k in 0..3 {
                self.pos[k] = c.from[k] + (c.to[k] - c.from[k]) * if k == 2 { rise } else { along };
            }
            self.climb = Some(c);
            if c.t >= 1.0 {
                self.climb = None;
                self.on_ground = true;
                felt.climbed = true;
            }
            return felt;
        }
        let w = g.world;
        let (sin, cos) = i.yaw.sin_cos();
        let (forward, right) = ([-sin, -cos], [cos, -sin]);
        let mut wish = [forward[0] * i.ahead + right[0] * i.side, forward[1] * i.ahead + right[1] * i.side];
        let long = (wish[0] * wish[0] + wish[1] * wish[1]).sqrt();
        if long > 0.0 {
            wish = [wish[0] / long, wish[1] / long];
        }

        // Crouching is at once; standing up needs the room.
        if i.crouch {
            self.crouching = true;
        } else if self.crouching && w.distance(up(self.pos, STAND - RADIUS)) > RADIUS {
            self.crouching = false;
        }

        // A ledge ahead, with jump held: up onto it.
        if i.jump && !self.crouching && wish[0] * forward[0] + wish[1] * forward[1] > 0.5 {
            if let Some(to) = self.ledge(w, forward) {
                self.climb = Some(Climb { from: self.pos, to, t: 0.0 });
                self.vel = [0.0; 3];
                return felt;
            }
        }

        // In water over the waist it swims.
        let under = g.pool.map_or(0.0, |p| p.over(self.pos)).clamp(0.0, STAND);
        let was_swimming = self.swimming;
        self.swimming = under > WADE && !(self.on_ground && under < FLOATS_AT - 0.15);
        if self.swimming {
            if !was_swimming && self.vel[2] < -2.5 {
                felt.splashed = -self.vel[2];
            }
            self.swim(g, i, under, right, dt);
            return felt;
        }

        // A face ahead too high to reach the top of, with jump held: up it hand over hand, pressed to it, until
        // there is a top within reach (and then onto that, as onto any ledge). So no hole is too deep to leave.
        if i.jump && !self.crouching && wish[0] * forward[0] + wish[1] * forward[1] > 0.5 && self.faced(w, forward) {
            self.vel = [forward[0] * 0.5, forward[1] * 0.5, SCALE];
            self.on_ground = false;
            self.travel(g, dt);
            self.on_ground = false;
            felt.scaling = true;
            return felt;
        }

        let speed = if self.crouching { CREEP } else if i.run { RUN } else { WALK };
        // Wading is slow going, the more the deeper.
        let speed = speed * (1.0 - 0.5 * (under / WADE).clamp(0.0, 1.0));
        let rate = if self.on_ground { ACCEL } else if long > 0.0 { AIR_ACCEL } else { 0.0 };
        for k in 0..2 {
            self.vel[k] = towards(self.vel[k], wish[k] * speed, rate * dt);
        }
        if self.on_ground {
            // Pressed onto the ground, so walking downhill follows it instead of stepping off into the air.
            self.vel[2] = -2.0;
            if i.jump && !self.crouching {
                self.vel[2] = JUMP;
                self.on_ground = false;
            }
        } else {
            self.vel[2] -= GRAVITY * dt;
        }
        let was_on_ground = self.on_ground;
        let falling = -self.vel[2];
        self.travel(g, dt);
        if self.on_ground && !was_on_ground {
            felt.landed = falling.max(0.0);
        }
        felt
    }

    /// In short steps, so a fast fall cannot pass through a thin roof.
    fn travel(&mut self, g: &Place, dt: f32) {
        let n = ((len(self.vel) * dt / (RADIUS * 0.5)).ceil() as i32).clamp(1, 8);
        for _ in 0..n {
            for k in 0..3 {
                self.pos[k] += self.vel[k] * (dt / n as f32);
            }
            self.collide(g);
        }
    }

    fn swim(&mut self, g: &Place, i: &Wish, under: f32, right: [f32; 2], dt: f32) {
        self.crouching = false;
        let ahead = look(i.yaw, i.pitch);
        let mut want = [ahead[0] * i.ahead + right[0] * i.side, ahead[1] * i.ahead + right[1] * i.side, ahead[2] * i.ahead];
        want[2] += i.jump as i32 as f32 - i.crouch as i32 as f32;
        let long = len(want);
        if long > 0.0 {
            want = want.map(|v| v / long);
        }
        let speed = if i.run { SWIM_FAST } else { SWIM };
        self.vel[0] = towards(self.vel[0], want[0] * speed, 5.0 * dt);
        self.vel[1] = towards(self.vel[1], want[1] * speed, 5.0 * dt);
        // Up and down only when asked: otherwise that is the water's business.
        if want[2].abs() > 0.01 {
            self.vel[2] = towards(self.vel[2], want[2] * speed, 5.0 * dt);
        }
        // Pushed up while more of it is under than floats, let down when less, so it bobs to rest.
        self.vel[2] += (under - FLOATS_AT) * 9.0 * dt;
        self.vel[2] *= (1.0 - 2.2 * dt).max(0.0);
        // Nothing swims up out of the water into the air.
        if under < FLOATS_AT && self.vel[2] > 0.0 && want[2] > 0.0 {
            self.vel[2] = self.vel[2].min((FLOATS_AT - under) * -2.0 + 0.6);
        }
        self.travel(g, dt);
    }

    fn collide(&mut self, g: &Place) {
        let w = g.world;
        self.on_ground = false;
        // The feet. On ground that can be stood on they are lifted straight up, never pushed sideways, so standing
        // on a slope is standing still. On steeper ground they are pushed out and slide.
        let feet = up(self.pos, RADIUS);
        let d = w.distance(feet);
        if d < RADIUS + 0.06 {
            let n = w.gradient(feet);
            if n[2] >= WALKABLE && self.vel[2] <= 0.0 {
                self.pos[2] += (RADIUS - d).max(0.0) / n[2];
                self.on_ground = true;
            } else if d < RADIUS {
                let out = w.push_out(feet, RADIUS);
                // Too steep to stand on: what speed goes into the slope is lost, the rest carries it down.
                let into = dot(self.vel, n);
                for k in 0..3 {
                    self.pos[k] += out[k] - feet[k];
                    if into < 0.0 {
                        self.vel[k] -= n[k] * into;
                    }
                }
                if n[2] >= SLIDES && self.vel[2] <= 0.0 {
                    self.on_ground = true;
                }
            }
        }
        // The middle and the head: walls and roofs.
        let h = self.height();
        for high in [h * 0.5, h - RADIUS] {
            if high <= RADIUS {
                continue;
            }
            let c = up(self.pos, high);
            let out = w.push_out(c, RADIUS);
            let push = [out[0] - c[0], out[1] - c[1], out[2] - c[2]];
            let far = len(push);
            if far > 1e-6 {
                let n = push.map(|v| v / far);
                let into = dot(self.vel, n);
                for k in 0..3 {
                    self.pos[k] += push[k];
                    if into < 0.0 {
                        self.vel[k] -= n[k] * into;
                    }
                }
            }
        }
        // A rock is walked round, or stood over if it is low enough: the body is set back to its side.
        for r in g.rocks {
            let off = [self.pos[0] - r[0], self.pos[1] - r[1]];
            let far = (off[0] * off[0] + off[1] * off[1]).sqrt();
            let short = r[3] + RADIUS * 0.6 - far;
            if short > 0.0 && self.pos[2] < r[2] && self.pos[2] > r[2] - 3.0 {
                let way = if far > 0.01 { [off[0] / far, off[1] / far] } else { [1.0, 0.0] };
                self.pos[0] += way[0] * short.min(0.12);
                self.pos[1] += way[1] * short.min(0.12);
            }
        }
        // Off the bottom of the world: back to the top.
        if self.pos[2] < -40.0 {
            self.pos[2] = g.top;
            self.vel = [0.0; 3];
        }
    }

    /// A face to go up: ground in the way at the chest or at the knee, too steep there to walk. (The side of a
    /// pit of earth is one as much as a wall of rock is: steeper than can be walked, it is scrambled up.)
    fn faced(&self, w: &World, forward: [f32; 2]) -> bool {
        let p = self.pos;
        [(1.1, 0.25), (0.45, 0.3)].into_iter().any(|(h, near)| {
            let at = [p[0] + forward[0] * 0.6, p[1] + forward[1] * 0.6, p[2] + h];
            w.distance(at) <= near && w.gradient(at)[2] < WALKABLE
        })
    }

    /// Something in the way at chest height, a top to it within reach, and room to stand on that top.
    fn ledge(&self, w: &World, forward: [f32; 2]) -> Option<Vec3> {
        let p = self.pos;
        if w.distance([p[0] + forward[0] * 0.6, p[1] + forward[1] * 0.6, p[2] + 1.1]) > 0.25 {
            return None;
        }
        let over = [p[0] + forward[0] * 0.8, p[1] + forward[1] * 0.8, p[2] + LEDGE_HIGH + 0.4];
        if w.distance(over) < 0.0 {
            return None;
        }
        let top = over[2] - w.raycast(over, [0.0, 0.0, -1.0], LEDGE_HIGH + 0.4)?;
        if !(LEDGE_LOW..=LEDGE_HIGH).contains(&(top - p[2])) {
            return None;
        }
        let stand = [over[0], over[1], top + 0.03];
        if w.gradient(up(stand, RADIUS))[2] < WALKABLE || w.distance(up(stand, STAND - RADIUS)) < RADIUS {
            return None;
        }
        Some(stand)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Edit;

    /// A shaft eight deep is stood in, not got out of by walking or jumping, and gone up hand over hand with
    /// jump held, out over its lip.
    #[test]
    fn a_deep_hole_is_climbed_out_of() {
        let mut w = World::new(0.5);
        for x in 0..16 {
            for y in 0..16 {
                for z in 0..6 {
                    w.apply(&Edit::fill([x as f32 * 2.0 + 1.0, y as f32 * 2.0 + 1.0, z as f32 * 2.0 + 1.0], 2.0, crate::demo::ROCK));
                }
            }
        }
        for k in 0..16 {
            w.apply(&Edit::dig([16.0, 16.0, 12.0 - k as f32 * 0.5], 1.3));
        }
        let place = Place { world: &w, pool: None, rocks: &[], top: 40.0 };
        let mut b = Body { pos: [16.0, 16.0, 6.0], ..Default::default() };
        let still = Wish::default();
        for _ in 0..120 {
            b.step(&place, &still, 1.0 / 60.0);
        }
        let floor = b.pos[2];
        assert!(b.on_ground && floor < 6.0, "{b:?}");
        // Walking at the wall, and jumping at it, leave them in the hole.
        let walk = Wish { ahead: 1.0, ..still };
        for _ in 0..180 {
            b.step(&place, &walk, 1.0 / 60.0);
        }
        assert!(b.pos[2] < floor + 0.6, "walked up a wall: {b:?}");
        // Jump held, walking into it: up, and out.
        let climb = Wish { ahead: 1.0, jump: true, ..still };
        let (mut scaled, mut out) = (0, None);
        for n in 0..900 {
            let felt = b.step(&place, &climb, 1.0 / 60.0);
            scaled += felt.scaling as u32;
            if b.on_ground && b.pos[2] > 11.0 {
                out = Some(n);
                break;
            }
        }
        assert!(out.is_some() && scaled > 100, "not out of it: {b:?}, {scaled} steps on the face");
        // The side of a pit of earth, at sixty degrees: not walked up, and scrambled up with jump held.
        let mut bank = World::new(0.5);
        for x in 0..40 {
            for y in 0..16 {
                let top = 2.0 + (x as f32 - 12.0).max(0.0) * 1.7;
                let mut z = 0.5;
                while z < top.min(20.0) {
                    bank.apply(&Edit::fill([x as f32 * 0.5 + 0.25, y as f32 * 0.5 + 0.25, z], 0.6, crate::demo::SOIL));
                    z += 0.5;
                }
            }
        }
        let on_bank = Place { world: &bank, pool: None, rocks: &[], top: 60.0 };
        let east = -std::f32::consts::FRAC_PI_2;
        let mut b = Body { pos: [3.0, 4.0, 4.0], ..Default::default() };
        for _ in 0..120 {
            b.step(&on_bank, &still, 1.0 / 60.0);
        }
        let foot = b.pos[2];
        for _ in 0..400 {
            b.step(&on_bank, &Wish { ahead: 1.0, yaw: east, ..still }, 1.0 / 60.0);
        }
        assert!(b.pos[2] < foot + 2.0, "walked up a bank too steep to walk: {b:?} from {foot}");
        for _ in 0..900 {
            b.step(&on_bank, &Wish { ahead: 1.0, jump: true, yaw: east, ..still }, 1.0 / 60.0);
        }
        assert!(b.pos[2] > foot + 6.0, "not up the bank: {b:?} from {foot}");
        // Let go half way and they come down again.
        let mut b = Body { pos: [16.0, 16.0, floor], on_ground: true, ..Default::default() };
        for _ in 0..200 {
            b.step(&place, &climb, 1.0 / 60.0);
        }
        let high = b.pos[2];
        for _ in 0..200 {
            b.step(&place, &still, 1.0 / 60.0);
        }
        assert!(high > floor + 2.0 && b.pos[2] < floor + 0.3 && b.on_ground, "{high} then {b:?}");
    }
}

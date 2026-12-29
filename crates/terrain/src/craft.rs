//! What somebody has made and what they know how to make.
//!
//! Knowledge is anything learned, taught or discovered: a set of named things known (`Kit::known`), each of which
//! opens recipes. It gates what can be made, never what can be dug. It comes three ways: found out by doing
//! (`discover`: from what is carried and what has been made), taught (`taught`: standing by somebody who makes a
//! thing teaches what it takes to make it), and, not built yet, learned from something found.
//!
//! The server and a player alone use these same rules.

use crate::bag::Bag;
use crate::demo::{BRONZE, COAL, ROCK, WOOD};

/// The things that are made, not dug. A kit holds a count of each.
pub const THINGS: usize = 5;
pub const PLANK: usize = 0;
pub const BRICK: usize = 1;
pub const STONE_AXE: usize = 2;
pub const BRONZE_PICK: usize = 3;
pub const BRONZE_AXE: usize = 4;
pub const THING_NAMES: [&str; THINGS] = ["planks", "bricks", "stone axe", "bronze pick", "bronze axe"];

/// What can be known.
pub const KNOWN: usize = 4;
pub const WOODWORK: u8 = 0;
pub const STONECUT: u8 = 1;
pub const TOOLS: u8 = 2;
pub const BRONZEWORK: u8 = 3;
pub const KNOWN_NAMES: [&str; KNOWN] = ["Woodworking", "Stone cutting", "Tool making", "Bronze working"];
/// How each is come by, for whoever has not yet.
pub const KNOWN_HOW: [&str; KNOWN] = [
    "fell a tree and carry its wood",
    "carry 20 of rock",
    "make planks and cut bricks",
    "know tool making, and carry 3 of bronze with coal to smelt it",
];

pub struct Recipe {
    pub makes: usize,
    pub count: u16,
    /// What it takes out of the bag: a material and how much.
    pub needs: &'static [(u8, f32)],
    pub knows: u8,
    pub what: &'static str,
}

pub const RECIPES: [Recipe; THINGS] = [
    Recipe { makes: PLANK, count: 4, needs: &[(WOOD, 2.0)], knows: WOODWORK, what: "sawn wood, to build with" },
    Recipe { makes: BRICK, count: 4, needs: &[(ROCK, 2.0)], knows: STONECUT, what: "stone cut to blocks a hand can lay" },
    Recipe { makes: STONE_AXE, count: 1, needs: &[(WOOD, 2.0), (ROCK, 2.0)], knows: TOOLS, what: "fells a tree in two thirds of the blows" },
    Recipe { makes: BRONZE_PICK, count: 1, needs: &[(BRONZE, 5.0), (COAL, 2.0), (WOOD, 2.0)], knows: BRONZEWORK, what: "digs nearly twice as fast" },
    Recipe { makes: BRONZE_AXE, count: 1, needs: &[(BRONZE, 4.0), (COAL, 2.0), (WOOD, 2.0)], knows: BRONZEWORK, what: "fells a tree in a third of the blows" },
];

/// What somebody has made and knows.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Kit {
    pub made: [u16; THINGS],
    /// A bit for each thing known, and for each thing ever made.
    pub known: u8,
    pub ever: u8,
}

/// Why a thing was not made.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Why {
    NoSuchThing,
    NotKnown,
    Lacks(u8),
    HasOne,
}

impl Kit {
    pub fn knows(&self, what: u8) -> bool {
        self.known >> what & 1 == 1
    }

    /// What can be found out from what is carried and what has been made: the bits newly known.
    pub fn discover(&mut self, bag: &Bag) -> u8 {
        let has = |m: u8| bag[m as usize];
        let ever = |t: usize| self.ever >> t & 1 == 1;
        let mut now = self.known;
        if has(WOOD) >= 1.0 {
            now |= 1 << WOODWORK;
        }
        if has(ROCK) >= 20.0 {
            now |= 1 << STONECUT;
        }
        if ever(PLANK) && ever(BRICK) {
            now |= 1 << TOOLS;
        }
        if now >> TOOLS & 1 == 1 && has(BRONZE) >= 3.0 && has(COAL) >= 1.0 {
            now |= 1 << BRONZEWORK;
        }
        let new = now & !self.known;
        self.known = now;
        new
    }

    /// Whether a recipe can be made now.
    pub fn can(&self, bag: &Bag, recipe: usize) -> Result<(), Why> {
        let r = RECIPES.get(recipe).ok_or(Why::NoSuchThing)?;
        if !self.knows(r.knows) {
            return Err(Why::NotKnown);
        }
        // One of a tool is enough: it does not wear out yet.
        if r.makes >= STONE_AXE && self.made[r.makes] > 0 {
            return Err(Why::HasOne);
        }
        match r.needs.iter().find(|(m, n)| bag[*m as usize] < *n) {
            Some((m, _)) => Err(Why::Lacks(*m)),
            None => Ok(()),
        }
    }

    /// Makes it, out of the bag.
    pub fn make(&mut self, bag: &mut Bag, recipe: usize) -> Result<(), Why> {
        self.can(bag, recipe)?;
        let r = &RECIPES[recipe];
        for (m, n) in r.needs {
            bag[*m as usize] -= n;
        }
        self.made[r.makes] = self.made[r.makes].saturating_add(r.count);
        self.ever |= 1 << r.makes;
        Ok(())
    }

    /// Learns what it takes to make a recipe, from watching it made: whether that was news.
    pub fn taught(&mut self, recipe: usize) -> bool {
        let Some(r) = RECIPES.get(recipe) else { return false };
        let news = !self.knows(r.knows);
        self.known |= 1 << r.knows;
        news
    }

    /// How long a blow of the pick takes, against the pick everybody starts with.
    pub fn pick(&self) -> f32 {
        if self.made[BRONZE_PICK] > 0 { 0.55 } else { 1.0 }
    }

    /// How many blows a tree takes, of the `blows` it takes with the pick everybody starts with.
    pub fn blows(&self, blows: u32) -> u32 {
        let share = if self.made[BRONZE_AXE] > 0 {
            0.34
        } else if self.made[STONE_AXE] > 0 {
            0.67
        } else {
            1.0
        };
        ((blows as f32 * share).ceil() as u32).max(2)
    }

    /// As it is kept and sent: the counts, then what is known and what was ever made.
    pub fn bytes(&self) -> [u8; THINGS * 2 + 2] {
        let mut b = [0u8; THINGS * 2 + 2];
        for (k, n) in self.made.iter().enumerate() {
            b[k * 2..k * 2 + 2].copy_from_slice(&n.to_le_bytes());
        }
        b[THINGS * 2] = self.known;
        b[THINGS * 2 + 1] = self.ever;
        b
    }

    pub fn from_bytes(b: &[u8]) -> Option<Kit> {
        if b.len() != THINGS * 2 + 2 {
            return None;
        }
        let made = std::array::from_fn(|k| u16::from_le_bytes([b[k * 2], b[k * 2 + 1]]));
        Some(Kit { made, known: b[THINGS * 2] & ((1 << KNOWN) - 1), ever: b[THINGS * 2 + 1] & ((1 << THINGS) - 1) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::demo::MATERIALS;

    #[test]
    fn knowledge_comes_by_doing_and_opens_what_can_be_made() {
        let mut kit = Kit::default();
        let mut bag: Bag = [0.0; MATERIALS];
        // Knowing nothing, nothing is made, whatever is carried.
        bag[WOOD as usize] = 0.5;
        assert_eq!(kit.discover(&bag), 0);
        assert_eq!(kit.make(&mut bag, 0), Err(Why::NotKnown));
        // A tree's wood in the bag is woodworking; rock enough is stone cutting.
        bag[WOOD as usize] = 9.0;
        assert_eq!(kit.discover(&bag), 1 << WOODWORK);
        assert_eq!(kit.discover(&bag), 0, "learned twice");
        assert_eq!(kit.make(&mut bag, 0), Ok(()));
        assert_eq!((kit.made[PLANK], bag[WOOD as usize]), (4, 7.0));
        assert_eq!(kit.make(&mut bag, 1), Err(Why::NotKnown));
        bag[ROCK as usize] = 21.0;
        assert_eq!(kit.discover(&bag), 1 << STONECUT);
        assert_eq!(kit.make(&mut bag, 2), Err(Why::NotKnown), "tools before bricks were ever cut");
        assert_eq!(kit.make(&mut bag, 1), Ok(()));
        // Having made both, tools follow; a tool is made once, and tells.
        assert_eq!(kit.discover(&bag), 1 << TOOLS);
        assert_eq!((kit.blows(8), kit.pick()), (8, 1.0));
        assert_eq!(kit.make(&mut bag, 2), Ok(()));
        assert_eq!(kit.make(&mut bag, 2), Err(Why::HasOne));
        assert_eq!(kit.blows(8), 6);
        // Bronze wants ore and coal to smelt it, and says what is lacking.
        bag[BRONZE as usize] = 9.5;
        assert_eq!(kit.discover(&bag), 0, "smelting without coal");
        bag[COAL as usize] = 3.0;
        assert_eq!(kit.discover(&bag), 1 << BRONZEWORK);
        assert_eq!(kit.make(&mut bag, 3), Ok(()));
        assert_eq!(kit.make(&mut bag, 4), Err(Why::Lacks(COAL)));
        bag[COAL as usize] = 2.0;
        assert_eq!(kit.make(&mut bag, 4), Ok(()));
        assert!(kit.pick() < 0.6 && kit.blows(8) == 3 && kit.blows(3) == 2);
        assert!(bag.iter().all(|n| *n >= 0.0), "{bag:?}");
        // It comes back from its bytes as it was, and somebody who watched knows without having done.
        assert_eq!(Kit::from_bytes(&kit.bytes()), Some(kit));
        let mut other = Kit::default();
        assert!(other.taught(3) && !other.taught(3) && other.knows(BRONZEWORK) && !other.knows(TOOLS));
    }
}

//! What somebody has made and what they know how to make.
//!
//! Knowledge is anything learned, taught or discovered: a set of named things known (`Kit::known`), each of which
//! opens recipes. It gates what can be made, never what can be dug. It comes three ways: found out by doing
//! (`discover`: from what is carried and what has been made), taught (`taught`: standing by somebody who makes a
//! thing teaches what it takes to make it), and, not built yet, learned from something found.
//!
//! The server and a player alone use these same rules.

use crate::bag::Bag;
use crate::demo::{BRICK, BRONZE, COAL, COIN, DIAMOND, GOLD, ROCK, SAND, SILVER, SOIL, TIMBER, WOOD};

/// The tools that are made. A kit holds how many blows each has left in it: tools wear, and are made again.
pub const THINGS: usize = 7;
pub const STONE_AXE: usize = 0;
pub const BRONZE_PICK: usize = 1;
pub const BRONZE_AXE: usize = 2;
/// A wooden frame soil is pressed into: bricks of earth want one, and each pressing wears it.
pub const BRICK_MOULD: usize = 3;
/// A pick headed with stone: the first better than the one everybody has. And one edged with diamond: the last.
pub const STONE_PICK: usize = 4;
pub const DIAMOND_PICK: usize = 5;
/// A saw: a trunk sawn with one goes more than twice as far.
pub const SAW: usize = 6;
pub const THING_NAMES: [&str; THINGS] = ["stone axe", "bronze pick", "bronze axe", "brick mould", "stone pick", "diamond pick", "saw"];
/// How many blows a new one is good for: stone some eight trees, bronze many times that.
pub const LASTS: [u16; THINGS] = [150, 900, 500, 40, 300, 3000, 120];

/// What is got better at by doing it. Each is so much done (`Kit::skill`), which is a level (`level_of`), and
/// each level is the work done quicker or with less: the levels are not kept for their own sake.
pub const SKILLS: usize = 4;
pub const MINING: usize = 0;
pub const WOODCUTTING: usize = 1;
pub const BUILDING: usize = 2;
pub const CRAFTING: usize = 3;
pub const SKILL_NAMES: [&str; SKILLS] = ["Mining", "Woodcutting", "Building", "Crafting"];
/// How each is come by, and what a level of it is worth.
/// (Mining three a blow, woodcutting two, building one a block, crafting three a making and twelve a tool.)
pub const SKILL_BY: [&str; SKILLS] = ["every blow of the pick", "every blow at a tree", "every block laid", "everything made"];
pub const SKILL_GIVES: [&str; SKILLS] = ["digs 2.5% quicker a level", "2% fewer blows to a tree a level", "a block takes 2% less a level", "5% more of what is made a level"];
pub const LEVEL_MOST: u8 = 20;
/// The miner's sense of what lies under their feet: the level of mining at which each ore's seams are felt.
pub const SENSED_AT: [(u8, u8); 5] = [(COAL, 1), (BRONZE, 2), (SILVER, 4), (GOLD, 6), (DIAMOND, 6)];

/// How much must be done to be of a level: 40 for the first, 120 the second, 8,400 the twentieth.
pub fn done_for(level: u8) -> u16 {
    20 * level as u16 * (level as u16 + 1)
}

pub fn level_of(done: u16) -> u8 {
    (1..=LEVEL_MOST).take_while(|l| done >= done_for(*l)).last().unwrap_or(0)
}

/// What can be known.
pub const KNOWN: usize = 5;
pub const WOODWORK: u8 = 0;
pub const STONECUT: u8 = 1;
pub const TOOLS: u8 = 2;
pub const BRONZEWORK: u8 = 3;
pub const EARTHWORK: u8 = 4;
pub const KNOWN_NAMES: [&str; KNOWN] = ["Woodworking", "Stone cutting", "Tool making", "Bronze working", "Brick making"];
/// How each is come by, for whoever has not yet.
pub const KNOWN_HOW: [&str; KNOWN] = [
    "fell a tree and carry its wood",
    "carry 20 of rock",
    "saw timber and cut bricks",
    "know tool making, and carry 3 of bronze with coal to smelt it",
    "carry soil",
];

/// What a recipe makes: so much of a material to build with, into the bag, or a tool.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Makes {
    Stuff(u8, f32),
    Tool(usize),
}

pub struct Recipe {
    pub name: &'static str,
    pub makes: Makes,
    /// What it takes out of the bag: a material and how much.
    pub needs: &'static [(u8, f32)],
    pub knows: u8,
    pub what: &'static str,
    /// A made thing it is made with, which must be to hand and is the worse for it.
    pub with: Option<usize>,
    /// A skill it wants, and the level of it.
    pub skill: Option<(usize, u8)>,
}

pub const SAW_TIMBER: usize = 0;
pub const CUT_BRICKS: usize = 1;
pub const RECIPES: [Recipe; 12] = [
    Recipe { name: "timber", makes: Makes::Stuff(TIMBER, 6.0), needs: &[(WOOD, 2.0)], knows: WOODWORK, what: "sawn wood, laid in blocks: floors, walls, roofs", with: None, skill: None },
    Recipe { name: "bricks", makes: Makes::Stuff(BRICK, 4.0), needs: &[(ROCK, 4.0)], knows: STONECUT, what: "stone cut to blocks, laid as walls that stand", with: None, skill: None },
    Recipe { name: "stone axe", makes: Makes::Tool(STONE_AXE), needs: &[(WOOD, 2.0), (ROCK, 2.0)], knows: TOOLS, what: "fells a tree in two thirds of the blows", with: None, skill: None },
    Recipe { name: "bronze pick", makes: Makes::Tool(BRONZE_PICK), needs: &[(BRONZE, 5.0), (COAL, 2.0), (WOOD, 2.0)], knows: BRONZEWORK, what: "digs nearly twice as fast", with: None, skill: None },
    Recipe { name: "bronze axe", makes: Makes::Tool(BRONZE_AXE), needs: &[(BRONZE, 4.0), (COAL, 2.0), (WOOD, 2.0)], knows: BRONZEWORK, what: "fells a tree in a third of the blows", with: None, skill: None },
    // (At the end: which recipe is asked for travels as its place here, and what was ever made is kept by it.)
    Recipe { name: "earth bricks", makes: Makes::Stuff(BRICK, 8.0), needs: &[(SOIL, 4.0)], knows: EARTHWORK, what: "soil pressed in a mould and dried to blocks, laid as stone ones are", with: Some(BRICK_MOULD), skill: None },
    Recipe { name: "brick mould", makes: Makes::Tool(BRICK_MOULD), needs: &[(WOOD, 2.0)], knows: EARTHWORK, what: "a wooden frame: presses soil into bricks, forty times", with: None, skill: None },
    Recipe { name: "stone pick", makes: Makes::Tool(STONE_PICK), needs: &[(WOOD, 2.0), (ROCK, 3.0)], knows: TOOLS, what: "digs a quarter quicker", with: None, skill: None },
    Recipe { name: "saw", makes: Makes::Tool(SAW), needs: &[(BRONZE, 2.0), (COAL, 1.0), (WOOD, 1.0)], knows: BRONZEWORK, what: "saws a trunk into more than twice the timber", with: None, skill: None },
    Recipe { name: "sawn timber", makes: Makes::Stuff(TIMBER, 14.0), needs: &[(WOOD, 2.0)], knows: WOODWORK, what: "timber cut true with a saw: more from every trunk", with: Some(SAW), skill: Some((WOODCUTTING, 2)) },
    Recipe { name: "dressed stone", makes: Makes::Stuff(BRICK, 10.0), needs: &[(ROCK, 4.0)], knows: STONECUT, what: "rock split along its grain: more bricks from the same stone", with: None, skill: Some((CRAFTING, 3)) },
    Recipe { name: "diamond pick", makes: Makes::Tool(DIAMOND_PICK), needs: &[(DIAMOND, 2.0), (BRONZE, 4.0), (COAL, 2.0), (WOOD, 2.0)], knows: BRONZEWORK, what: "digs three times as fast, and lasts", with: None, skill: Some((MINING, 6)) },
];

/// What the trader at the post (`Land::post`) will do: so much of one thing for so much of another. Ore is sold
/// for coin at what it is worth (`demo::WORTH`); what is bought costs more than the making of it would.
pub struct Trade {
    pub name: &'static str,
    pub takes: (u8, f32),
    pub gives: (u8, f32),
    pub what: &'static str,
}

/// How near the trader a trade is made.
pub const TRADE_REACH: f32 = 6.0;

/// The ground the trader's stall stands on is nobody's to dig, heap or shape: this far round the post, from this
/// far under the turf to this far over it. Deeper than that it is ground like any other, and a tunnel goes under.
pub const KEPT_ROUND: f32 = 7.0;
pub const KEPT_DEEP: f32 = 4.0;
pub const KEPT_OVER: f32 = 8.0;

/// Whether a change reaching `reach` from `at` would touch the ground kept round the trader at `post`.
pub fn kept(post: [f32; 3], at: [f32; 3], reach: f32) -> bool {
    let flat = ((at[0] - post[0]).powi(2) + (at[1] - post[1]).powi(2)).sqrt();
    flat < KEPT_ROUND + reach && at[2] + reach > post[2] - KEPT_DEEP && at[2] - reach < post[2] + KEPT_OVER
}

pub const TRADES: [Trade; 10] = [
    Trade { name: "sell coal", takes: (COAL, 1.0), gives: (COIN, 1.0), what: "burns in every forge" },
    Trade { name: "sell bronze", takes: (BRONZE, 1.0), gives: (COIN, 3.0), what: "ore for tools" },
    Trade { name: "sell silver", takes: (SILVER, 1.0), gives: (COIN, 8.0), what: "worth carrying out of the hill" },
    Trade { name: "sell gold", takes: (GOLD, 1.0), gives: (COIN, 20.0), what: "what the deep seams are dug for" },
    Trade { name: "sell diamond", takes: (DIAMOND, 1.0), gives: (COIN, 60.0), what: "rarest of all" },
    Trade { name: "buy timber", takes: (COIN, 8.0), gives: (TIMBER, 6.0), what: "sawn and ready to lay" },
    Trade { name: "buy bricks", takes: (COIN, 6.0), gives: (BRICK, 4.0), what: "cut and ready to lay" },
    Trade { name: "buy coal", takes: (COIN, 3.0), gives: (COAL, 1.0), what: "to smelt with, if none is found" },
    Trade { name: "buy bronze", takes: (COIN, 8.0), gives: (BRONZE, 1.0), what: "dear: better dug" },
    Trade { name: "buy diamond", takes: (COIN, 150.0), gives: (DIAMOND, 1.0), what: "for who will not go under the mountains" },
];

/// Makes a trade out of a bag, if it holds what the trade takes.
pub fn trade(bag: &mut Bag, which: usize) -> Result<(), Why> {
    let t = TRADES.get(which).ok_or(Why::NoSuchThing)?;
    if bag[t.takes.0 as usize] < t.takes.1 {
        return Err(Why::Lacks(t.takes.0));
    }
    bag[t.takes.0 as usize] -= t.takes.1;
    bag[t.gives.0 as usize] = (bag[t.gives.0 as usize] + t.gives.1).min(60000.0);
    Ok(())
}

/// How a thing to wear is come by. A newcomer has plain clothes and dull dyes; the rest is one of these.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum How {
    /// Made out of the bag, by somebody who knows how.
    Made(&'static [(u8, f32)], u8),
    /// Bought of the trader, for so much coin.
    Bought(f32),
    /// Given for a thing done: carrying so much of a material at once,
    Carried(u8, f32),
    /// having ever made a recipe,
    EverMade(usize),
    /// or knowing everything there is to know.
    KnowsAll,
}

/// A thing to wear that is owned or not (`Kit::owns`). What each looks like is the game's affair
/// (`terrain_figure.gd` `OWNED`, in this order: add at the end only, there are 32 at most).
pub struct Wear {
    pub name: &'static str,
    pub how: How,
    /// How it is come by, said to whoever has not.
    pub told: &'static str,
}

pub const WEARS: [Wear; 25] = [
    Wear { name: "knitted top", how: How::Bought(12.0), told: "the trader sells it" },
    Wear { name: "jerkin", how: How::Bought(15.0), told: "the trader sells it" },
    Wear { name: "belted tunic", how: How::Bought(40.0), told: "the trader sells it" },
    Wear { name: "mail", how: How::Made(&[(BRONZE, 12.0), (COAL, 4.0)], BRONZEWORK), told: "made of bronze, by one who works it" },
    Wear { name: "habit", how: How::Carried(BRICK, 40.0), told: "carry 40 bricks at once: a builder's due" },
    Wear { name: "apron dress", how: How::Bought(40.0), told: "the trader sells it" },
    Wear { name: "corded dress", how: How::Carried(BRONZE, 5.0), told: "carry 5 of bronze out of the hill" },
    Wear { name: "hide trousers", how: How::Bought(20.0), told: "the trader sells them" },
    Wear { name: "boots", how: How::Bought(18.0), told: "the trader sells them" },
    Wear { name: "bound boots", how: How::EverMade(2), told: "make a stone axe" },
    Wear { name: "high boots", how: How::EverMade(3), told: "make a bronze pick" },
    Wear { name: "hose", how: How::Bought(8.0), told: "the trader sells them" },
    Wear { name: "cap", how: How::Bought(6.0), told: "the trader sells it" },
    Wear { name: "hood", how: How::KnowsAll, told: "know every craft there is" },
    Wear { name: "cloak", how: How::Bought(30.0), told: "the trader sells it" },
    Wear { name: "long cloak", how: How::Carried(GOLD, 10.0), told: "carry 10 of gold at once" },
    Wear { name: "gloves", how: How::Bought(10.0), told: "the trader sells them" },
    Wear { name: "eyepatch", how: How::Carried(DIAMOND, 1.0), told: "find a diamond" },
    Wear { name: "red dye", how: How::Bought(25.0), told: "the trader sells it" },
    Wear { name: "blue dye", how: How::Bought(25.0), told: "the trader sells it" },
    Wear { name: "yellow dye", how: How::Made(&[(SAND, 10.0), (COAL, 1.0)], STONECUT), told: "burnt out of sand, by one who cuts stone" },
    Wear { name: "green dye", how: How::Bought(25.0), told: "the trader sells it" },
    Wear { name: "purple dye", how: How::Bought(60.0), told: "the trader sells it, dear" },
    Wear { name: "black dye", how: How::Made(&[(COAL, 5.0)], WOODWORK), told: "ground out of coal, by one who works wood" },
    Wear { name: "white dye", how: How::Made(&[(ROCK, 10.0), (COAL, 2.0)], STONECUT), told: "lime burnt from rock, by one who cuts stone" },
];

/// What somebody has made, knows and owns.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Kit {
    pub made: [u16; THINGS],
    /// A bit for each thing known, and for each recipe ever made.
    pub known: u8,
    pub ever: u16,
    /// A bit for each thing to wear that is theirs (`WEARS`).
    pub owns: u32,
    /// How much has been done of each skill (`SKILLS`).
    pub skill: [u16; SKILLS],
}

/// Why a thing was not made.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Why {
    NoSuchThing,
    NotKnown,
    Lacks(u8),
    HasOne,
    /// A thing it is made with is not to hand.
    Wants(usize),
    /// It wants more of a skill: which, and the level.
    Skill(usize, u8),
    /// A thing to wear that is not made or bought but given for a deed, or bought and the trader not by.
    NotSo,
}

impl Kit {
    /// As anybody is who has just come, with what everybody begins carrying.
    pub fn newcomer() -> Kit {
        let mut kit = Kit::default();
        kit.discover(&crate::bag::starting());
        kit
    }

    pub fn knows(&self, what: u8) -> bool {
        self.known >> what & 1 == 1
    }

    pub fn level(&self, skill: usize) -> u8 {
        level_of(self.skill[skill])
    }

    /// So much more of a skill done: whether it is a level the better for it.
    pub fn gain(&mut self, skill: usize, much: u16) -> bool {
        let was = self.level(skill);
        self.skill[skill] = self.skill[skill].saturating_add(much).min(done_for(LEVEL_MOST));
        self.level(skill) > was
    }

    /// A block has been laid: the builder is the better for it. Whether the kit is changed by it.
    pub fn laid(&mut self) -> bool {
        let was = self.skill[BUILDING];
        self.gain(BUILDING, 1);
        self.skill[BUILDING] != was
    }

    /// The share of what a laid block took that a builder of this level gets back.
    pub fn spares(&self) -> f32 {
        0.02 * self.level(BUILDING) as f32
    }

    /// How much a recipe makes for somebody of this kit: more, the better they are at making.
    pub fn yields(&self, recipe: usize) -> f32 {
        match RECIPES.get(recipe).map(|r| r.makes) {
            Some(Makes::Stuff(_, n)) => (n * (1.0 + 0.05 * self.level(CRAFTING) as f32)).floor(),
            Some(Makes::Tool(_)) => 1.0,
            None => 0.0,
        }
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
        // Anybody with soil can press it into bricks, and so everybody from the first: building is not kept
        // behind anything. Who learns it has a mould with it, the first being nobody's to find a tree for.
        if has(SOIL) >= 1.0 {
            now |= 1 << EARTHWORK;
        }
        // (And everybody has a mould, always: one who learned brick making before there were moulds too.)
        if self.made[BRICK_MOULD] == 0 {
            self.made[BRICK_MOULD] = LASTS[BRICK_MOULD];
        }
        if ever(SAW_TIMBER) && ever(CUT_BRICKS) {
            now |= 1 << TOOLS;
        }
        if now >> TOOLS & 1 == 1 && has(BRONZE) >= 3.0 && has(COAL) >= 1.0 {
            now |= 1 << BRONZEWORK;
        }
        let new = now & !self.known;
        self.known = now;
        new
    }

    pub fn has(&self, wear: usize) -> bool {
        wear < WEARS.len() && self.owns >> wear & 1 == 1
    }

    /// What is given for what has been done: the bits newly theirs.
    pub fn earn(&mut self, bag: &Bag) -> u32 {
        let mut now = self.owns;
        for (k, w) in WEARS.iter().enumerate() {
            let done = match w.how {
                How::Carried(m, n) => bag[m as usize] >= n,
                How::EverMade(r) => self.ever >> r & 1 == 1,
                How::KnowsAll => self.known == (1 << KNOWN) - 1,
                How::Made(..) | How::Bought(_) => false,
            };
            if done {
                now |= 1 << k;
            }
        }
        let new = now & !self.owns;
        self.owns = now;
        new
    }

    /// Whether a thing to wear can be had now: made, or bought by somebody standing `by_trader`.
    pub fn can_have(&self, bag: &Bag, wear: usize, by_trader: bool) -> Result<(), Why> {
        let w = WEARS.get(wear).ok_or(Why::NoSuchThing)?;
        if self.has(wear) {
            return Err(Why::HasOne);
        }
        match w.how {
            How::Made(needs, knows) => {
                if !self.knows(knows) {
                    return Err(Why::NotKnown);
                }
                match needs.iter().find(|(m, n)| bag[*m as usize] < *n) {
                    Some((m, _)) => Err(Why::Lacks(*m)),
                    None => Ok(()),
                }
            }
            How::Bought(coin) if !by_trader || bag[COIN as usize] < coin => Err(if by_trader { Why::Lacks(COIN) } else { Why::NotSo }),
            How::Bought(_) => Ok(()),
            _ => Err(Why::NotSo),
        }
    }

    /// Makes or buys it, out of the bag.
    pub fn have(&mut self, bag: &mut Bag, wear: usize, by_trader: bool) -> Result<(), Why> {
        self.can_have(bag, wear, by_trader)?;
        match WEARS[wear].how {
            How::Made(needs, _) => needs.iter().for_each(|(m, n)| bag[*m as usize] -= n),
            How::Bought(coin) => bag[COIN as usize] -= coin,
            _ => {}
        }
        self.owns |= 1 << wear;
        Ok(())
    }

    /// Whether a recipe can be made now.
    pub fn can(&self, bag: &Bag, recipe: usize) -> Result<(), Why> {
        let r = RECIPES.get(recipe).ok_or(Why::NoSuchThing)?;
        if !self.knows(r.knows) {
            return Err(Why::NotKnown);
        }
        // One of a tool is enough, until it is three parts worn: then the next can be made ready.
        if matches!(r.makes, Makes::Tool(t) if self.made[t] > LASTS[t] / 4) {
            return Err(Why::HasOne);
        }
        if let Some(t) = r.with.filter(|t| self.made[*t] == 0) {
            return Err(Why::Wants(t));
        }
        if let Some((skill, level)) = r.skill.filter(|(skill, level)| self.level(*skill) < *level) {
            return Err(Why::Skill(skill, level));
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
        match r.makes {
            Makes::Stuff(m, _) => bag[m as usize] = (bag[m as usize] + self.yields(recipe)).min(60000.0),
            Makes::Tool(t) => self.made[t] = self.made[t].saturating_add(LASTS[t]),
        }
        // (The mould does not wear: building is not to stop for want of one.)
        if let Some(t) = r.with.filter(|t| *t != BRICK_MOULD) {
            self.wear(t);
        }
        self.ever |= 1 << recipe;
        self.gain(CRAFTING, if matches!(r.makes, Makes::Tool(_)) { 12 } else { 3 });
        Ok(())
    }

    /// Learns what it takes to make a recipe, from watching it made: whether that was news.
    pub fn taught(&mut self, recipe: usize) -> bool {
        let Some(r) = RECIPES.get(recipe) else { return false };
        let news = !self.knows(r.knows);
        self.known |= 1 << r.knows;
        news
    }

    /// A blow of the pick has been struck: the bronze one, if there is one, is the worse for it. Whether the
    /// kit is changed by it.
    pub fn struck(&mut self) -> bool {
        let was = self.skill[MINING];
        // (Three a blow: a blow brings out a good deal, and the first level comes in the first minute.)
        self.gain(MINING, 3);
        let worn = match self.best_pick() {
            Some(pick) => self.wear(pick),
            None => false,
        };
        worn || self.skill[MINING] != was
    }

    /// The best pick there is to hand, if any was made.
    fn best_pick(&self) -> Option<usize> {
        [DIAMOND_PICK, BRONZE_PICK, STONE_PICK].into_iter().find(|t| self.made[*t] > 0)
    }

    /// A blow at a tree: of the best axe there is.
    pub fn chopped(&mut self) -> bool {
        let was = self.skill[WOODCUTTING];
        self.gain(WOODCUTTING, 2);
        self.wear(if self.made[BRONZE_AXE] > 0 { BRONZE_AXE } else { STONE_AXE }) || self.skill[WOODCUTTING] != was
    }

    fn wear(&mut self, tool: usize) -> bool {
        let had = self.made[tool] > 0;
        self.made[tool] = self.made[tool].saturating_sub(1);
        had
    }

    /// How long a blow of the pick takes, against the pick everybody starts with.
    pub fn pick(&self) -> f32 {
        let pick = match self.best_pick() {
            Some(DIAMOND_PICK) => 0.33,
            Some(BRONZE_PICK) => 0.55,
            Some(_) => 0.8,
            None => 1.0,
        };
        pick * (1.0 - 0.025 * self.level(MINING) as f32)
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
        ((blows as f32 * share * (1.0 - 0.02 * self.level(WOODCUTTING) as f32)).ceil() as u32).max(2)
    }

    /// As it is kept and sent: what is left of each tool, what is known, what was ever made, what is owned, and
    /// how much of each skill is done.
    pub const BYTES: usize = THINGS * 2 + 1 + 2 + 4 + SKILLS * 2;
    pub fn bytes(&self) -> [u8; Kit::BYTES] {
        let mut b = [0u8; Kit::BYTES];
        for (k, n) in self.made.iter().enumerate() {
            b[k * 2..k * 2 + 2].copy_from_slice(&n.to_le_bytes());
        }
        let at = THINGS * 2;
        b[at] = self.known;
        b[at + 1..at + 3].copy_from_slice(&self.ever.to_le_bytes());
        b[at + 3..at + 7].copy_from_slice(&self.owns.to_le_bytes());
        for (k, n) in self.skill.iter().enumerate() {
            b[at + 7 + k * 2..at + 9 + k * 2].copy_from_slice(&n.to_le_bytes());
        }
        b
    }

    /// (Ones kept before there were skills are shorter, and told by their length: four things or three to make,
    /// one byte of what was ever made, and what is owned or, older still, not.)
    pub fn from_bytes(b: &[u8]) -> Option<Kit> {
        let known = |n: u8| n & ((1 << KNOWN) - 1);
        let owns = |b: &[u8]| u32::from_le_bytes(b.try_into().unwrap()) & ((1u32 << WEARS.len()) - 1);
        if b.len() == Kit::BYTES {
            let at = THINGS * 2;
            return Some(Kit {
                made: std::array::from_fn(|k| u16::from_le_bytes([b[k * 2], b[k * 2 + 1]])),
                known: known(b[at]),
                ever: u16::from_le_bytes([b[at + 1], b[at + 2]]) & ((1 << RECIPES.len()) - 1),
                owns: owns(&b[at + 3..at + 7]),
                skill: std::array::from_fn(|k| u16::from_le_bytes([b[at + 7 + k * 2], b[at + 8 + k * 2]]).min(done_for(LEVEL_MOST))),
            });
        }
        let (things, owned) = match b.len() {
            14 => (4, true),
            10 => (4, false),
            12 => (3, true),
            8 => (3, false),
            _ => return None,
        };
        let made = std::array::from_fn(|k| if k < things { u16::from_le_bytes([b[k * 2], b[k * 2 + 1]]) } else { 0 });
        let owns = if owned { owns(&b[things * 2 + 2..things * 2 + 6]) } else { 0 };
        Some(Kit { made, known: known(b[things * 2]), ever: (b[things * 2 + 1] & 0x7f) as u16, owns, skill: [0; SKILLS] })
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
        assert_eq!((bag[TIMBER as usize], bag[WOOD as usize]), (6.0, 7.0));
        assert_eq!(kit.make(&mut bag, 1), Err(Why::NotKnown));
        bag[ROCK as usize] = 21.0;
        assert_eq!(kit.discover(&bag), 1 << STONECUT);
        assert_eq!(kit.make(&mut bag, 2), Err(Why::NotKnown), "tools before bricks were ever cut");
        assert_eq!(kit.make(&mut bag, 1), Ok(()));
        // Having made both, tools follow; a tool is made once, and tells.
        assert_eq!(kit.discover(&bag), 1 << TOOLS);
        kit.skill = [0; SKILLS]; // (what making has taught is put by: the tools are looked at by themselves)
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
        // Tools wear: the bronze axe goes blow by blow, then the stone one, then it is the first pick again,
        // and another can be made once the one in hand is three parts gone.
        assert_eq!(kit.made, [LASTS[STONE_AXE], LASTS[BRONZE_PICK], LASTS[BRONZE_AXE], LASTS[BRICK_MOULD], 0, 0, 0]);
        kit.skill = [0; SKILLS];
        bag[WOOD as usize] = 9.0;
        bag[ROCK as usize] = 9.0;
        for _ in 0..LASTS[BRONZE_AXE] {
            kit.skill = [0; SKILLS];
            assert!(kit.blows(9) == 4 && kit.chopped());
        }
        kit.skill = [0; SKILLS];
        assert_eq!((kit.made[BRONZE_AXE], kit.blows(8)), (0, 6));
        for left in (1..=LASTS[STONE_AXE]).rev() {
            assert_eq!(kit.can(&bag, 2), if left > LASTS[STONE_AXE] / 4 { Err(Why::HasOne) } else { Ok(()) }, "{left} left");
            assert!(kit.chopped());
        }
        kit.skill = [done_for(LEVEL_MOST); SKILLS];
        assert!(!kit.chopped(), "nothing left to wear or to learn");
        kit.skill = [0; SKILLS];
        assert!(kit.blows(8) == 8, "an axe that is gone still cuts");
        assert_eq!(kit.make(&mut bag, 2), Ok(()));
        assert_eq!(kit.made[STONE_AXE], LASTS[STONE_AXE]);
        for _ in 0..LASTS[BRONZE_PICK] {
            assert!(kit.pick() < 0.6 && kit.struck());
        }
        // Nine hundred blows have made a miner: level 11, and the first pick is quicker in those hands.
        assert_eq!((kit.level(MINING), kit.pick()), (11, 0.725));
        kit.skill = [0; SKILLS];
        assert!(kit.pick() == 1.0);
        kit.made[BRONZE_AXE] = 7;
        // Ore is sold for coin and coin buys what is built with; nothing is had for nothing.
        let mut purse: Bag = [0.0; MATERIALS];
        assert_eq!(trade(&mut purse, 3), Err(Why::Lacks(GOLD)));
        purse[GOLD as usize] = 1.5;
        assert_eq!((trade(&mut purse, 3), trade(&mut purse, 3)), (Ok(()), Err(Why::Lacks(GOLD))));
        assert_eq!((trade(&mut purse, 5), trade(&mut purse, 6)), (Ok(()), Ok(())));
        assert_eq!((purse[COIN as usize], purse[TIMBER as usize], purse[BRICK as usize], purse[GOLD as usize]), (6.0, 6.0, 4.0, 0.5));
        assert_eq!(trade(&mut purse, 99), Err(Why::NoSuchThing));
        // Nothing sells for less than it is worth, and nothing bought sells back for more than it cost.
        for t in &TRADES {
            if t.gives.0 == COIN {
                assert_eq!(t.gives.1 / t.takes.1, crate::demo::WORTH[t.takes.0 as usize] as f32, "{}", t.name);
            } else {
                assert!(t.takes.1 / t.gives.1 >= crate::demo::WORTH[t.gives.0 as usize] as f32, "{}", t.name);
            }
        }
        // It comes back from its bytes as it was, and somebody who watched knows without having done.
        assert_eq!(Kit::from_bytes(&kit.bytes()), Some(kit));
        // Things to wear: given for what was done (a stone axe and a bronze pick were made, every craft is known),
        // The stall's ground is kept, the ground beside it and well under it is not.
        let post = [100.0, 100.0, 20.0];
        assert!(kept(post, [103.0, 100.0, 20.0], 1.0) && kept(post, [100.0, 100.0, 17.5], 1.0));
        assert!(!kept(post, [100.0, 100.0, 14.0], 1.5) && !kept(post, [109.0, 100.0, 20.0], 1.5));
        // made by who knows how, bought only by the trader, and never twice.
        let mut bag: Bag = [0.0; MATERIALS];
        // Brick making comes of carrying soil, and a mould with it: so anybody can press bricks from the first.
        bag[SOIL as usize] = 60.0;
        assert_eq!(kit.discover(&bag), 1 << EARTHWORK);
        assert_eq!(kit.made[BRICK_MOULD], LASTS[BRICK_MOULD]);
        assert_eq!(kit.make(&mut bag, 5), Ok(()));
        // Without a mould there is no pressing; but nobody is long without one.
        kit.made[BRICK_MOULD] = 0;
        assert_eq!(kit.make(&mut bag, 5), Err(Why::Wants(BRICK_MOULD)));
        assert_eq!(kit.discover(&bag), 0);
        assert_eq!(kit.made[BRICK_MOULD], LASTS[BRICK_MOULD]);
        let newcomer = Kit::newcomer();
        assert!(newcomer.knows(EARTHWORK) && newcomer.can(&crate::bag::starting(), 5).is_ok());
        assert_eq!((bag[SOIL as usize], bag[BRICK as usize], kit.made[BRICK_MOULD]), (56.0, 8.0, LASTS[BRICK_MOULD]));
        // One kept when there were three things to make is read as it was.
        let old = Kit::from_bytes(&[5, 0, 0, 0, 7, 0, 3, 1, 2, 0, 0, 0]).unwrap();
        assert_eq!((old.made, old.known, old.ever, old.owns, old.skill), ([5, 0, 7, 0, 0, 0, 0], 3, 1, 2, [0; SKILLS]));
        // And one kept when there were four and no skills.
        let old = Kit::from_bytes(&[5, 0, 0, 0, 7, 0, 40, 0, 19, 0x61, 2, 0, 0, 0]).unwrap();
        assert_eq!((old.made, old.known, old.ever, old.owns), ([5, 0, 7, 40, 0, 0, 0], 19, 0x61, 2));
        kit.made[BRICK_MOULD] = 0;
        bag = [0.0; MATERIALS];
        let got = kit.earn(&bag);
        assert_eq!(got, 1 << 9 | 1 << 10 | 1 << 13, "{got:b}");
        assert_eq!(kit.earn(&bag), 0);
        bag[DIAMOND as usize] = 1.0;
        assert_eq!(kit.earn(&bag), 1 << 17);
        assert_eq!(kit.have(&mut bag, 3, false), Err(Why::Lacks(BRONZE)));
        bag[BRONZE as usize] = 12.0;
        bag[COAL as usize] = 4.5;
        assert_eq!((kit.have(&mut bag, 3, false), kit.have(&mut bag, 3, false)), (Ok(()), Err(Why::HasOne)));
        assert_eq!((bag[BRONZE as usize], bag[COAL as usize]), (0.0, 0.5));
        bag[COIN as usize] = 20.0;
        assert_eq!(kit.have(&mut bag, 0, false), Err(Why::NotSo), "bought with no trader by");
        assert_eq!((kit.have(&mut bag, 0, true), kit.have(&mut bag, 1, true)), (Ok(()), Err(Why::Lacks(COIN))));
        assert_eq!(kit.have(&mut bag, 4, true), Err(Why::NotSo), "a deed's due is not for sale");
        assert!(kit.has(0) && kit.has(3) && !kit.has(1) && !kit.has(99) && bag[COIN as usize] == 8.0);
        assert_eq!(Kit::from_bytes(&kit.bytes()), Some(kit));
        assert_eq!(Kit::from_bytes(&kit.bytes()[..Kit::BYTES - 1]), None);
        assert!(Kit::default().earn(&[0.0; MATERIALS]) == 0);
        let mut other = Kit::default();
        assert!(other.taught(3) && !other.taught(3) && other.knows(BRONZEWORK) && !other.knows(TOOLS));
    }

    #[test]
    fn skills_come_by_doing_and_make_the_work_lighter() {
        assert_eq!((level_of(0), level_of(39), level_of(40), level_of(119), level_of(120), level_of(u16::MAX)), (0, 0, 1, 1, 2, LEVEL_MOST));
        let mut kit = Kit::newcomer();
        let mut bag = crate::bag::starting();
        assert_eq!([kit.level(MINING), kit.level(WOODCUTTING), kit.level(BUILDING), kit.level(CRAFTING)], [0; 4]);
        // Digging makes a miner, and a miner digs quicker with the same pick.
        let slow = kit.pick();
        assert!((0..14).all(|_| kit.struck()));
        assert!(kit.level(MINING) == 1 && kit.pick() < slow);
        // Felling makes a woodcutter: fewer blows to the same tree.
        kit.skill[WOODCUTTING] = done_for(10);
        assert_eq!(kit.blows(10), 8);
        // Laying makes a builder, who wastes less of every block.
        assert_eq!(kit.spares(), 0.0);
        assert!((0..40).all(|_| kit.laid()) && kit.level(BUILDING) == 1 && kit.spares() == 0.02);
        // Making makes a maker, who gets more from the same soil; and some things want a practised hand.
        assert_eq!(kit.yields(5), 8.0);
        bag[SOIL as usize] = 400.0;
        while kit.level(CRAFTING) < 3 {
            assert_eq!(kit.make(&mut bag, 5), Ok(()));
        }
        assert_eq!(kit.yields(5), 9.0);
        bag[ROCK as usize] = 30.0;
        kit.discover(&bag);
        assert_eq!(kit.can(&bag, 10), Ok(()));
        kit.skill[CRAFTING] = 0;
        assert_eq!(kit.can(&bag, 10), Err(Why::Skill(CRAFTING, 3)));
        // The picks, least to best; a blow wears the best there is.
        kit.skill = [0; SKILLS];
        kit.made[STONE_PICK] = 5;
        assert_eq!(kit.pick(), 0.8);
        kit.made[DIAMOND_PICK] = 5;
        assert!(kit.pick() < 0.34 && kit.struck());
        assert_eq!((kit.made[DIAMOND_PICK], kit.made[STONE_PICK]), (4, 5));
        // A saw, and the trunk goes further; the saw is the worse for it.
        kit.made[SAW] = 2;
        kit.skill[WOODCUTTING] = done_for(2);
        bag[WOOD as usize] = 4.0;
        bag[TIMBER as usize] = 0.0;
        kit.discover(&bag);
        assert_eq!(kit.make(&mut bag, 9), Ok(()));
        assert_eq!((bag[TIMBER as usize], kit.made[SAW]), (14.0, 1));
        // Nothing is learned past the last level, and it all comes back from its bytes.
        kit.skill[MINING] = done_for(LEVEL_MOST);
        assert!(!kit.gain(MINING, 500) && kit.level(MINING) == LEVEL_MOST && kit.pick() == 0.33 * 0.5);
        assert_eq!(Kit::from_bytes(&kit.bytes()), Some(kit));
    }
}

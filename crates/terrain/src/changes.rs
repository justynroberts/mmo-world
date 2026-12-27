//! What has been done to a world since it was made, small enough to send to somebody who has only the ground as it
//! was made: for each chunk that differs, the samples that differ.
//!
//! A chunk is its key (three i32), how many runs follow (u32), and for each run how many samples to skip (varint),
//! how many differ (varint), and those samples (distance i16, material u8), little endian.

use crate::chunk::{Chunk, Key, VOLUME};
use crate::world::World;
use std::collections::BTreeSet;

fn put(out: &mut Vec<u8>, mut v: usize) {
    while v >= 0x80 {
        out.push(v as u8 | 0x80);
        v >>= 7;
    }
    out.push(v as u8);
}

struct Bytes<'a>(&'a [u8]);

impl Bytes<'_> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let v = self.0.get(..N)?.try_into().ok()?;
        self.0 = &self.0[N..];
        Some(v)
    }
    fn varint(&mut self) -> Option<usize> {
        let mut v = 0;
        for shift in [0, 7, 14] {
            let [b] = self.take::<1>()?;
            v |= ((b & 0x7f) as usize) << shift;
            if b & 0x80 == 0 {
                return Some(v);
            }
        }
        None
    }
}

/// No world is this many chunks across: a key further out is damage, not ground.
const FAR: i32 = 1 << 20;

impl World {
    /// Which of `keys` differ from `base`, and how.
    pub fn changes_from(&self, base: &World, keys: impl IntoIterator<Item = Key>) -> Vec<u8> {
        let mut out = Vec::new();
        for key in keys {
            let (now, was) = (self.held(key), base.held(key));
            if now == was {
                continue;
            }
            let (mut runs, mut body) = (0u32, Vec::new());
            let (mut i, mut from) = (0, 0);
            while i < VOLUME {
                if now.get(i) == was.get(i) {
                    i += 1;
                    continue;
                }
                let start = i;
                while i < VOLUME && now.get(i) != was.get(i) {
                    i += 1;
                }
                put(&mut body, start - from);
                put(&mut body, i - start);
                for k in start..i {
                    let (d, m) = now.get(k);
                    body.extend_from_slice(&d.to_le_bytes());
                    body.push(m);
                }
                from = i;
                runs += 1;
            }
            if runs > 0 {
                for k in [key.0, key.1, key.2] {
                    out.extend_from_slice(&k.to_le_bytes());
                }
                out.extend_from_slice(&runs.to_le_bytes());
                out.extend_from_slice(&body);
            }
        }
        out
    }

    /// Makes those changes to the ground as it was made. Returns the chunks to mesh again, or `None` for bytes that
    /// are not changes, when the world may have been changed in part and is not to be used.
    pub fn take_changes(&mut self, bytes: &[u8]) -> Option<Vec<Key>> {
        let mut b = Bytes(bytes);
        let mut dirty = BTreeSet::new();
        while !b.0.is_empty() {
            let mut key = [0i32; 3];
            for k in &mut key {
                *k = i32::from_le_bytes(b.take()?);
                if k.abs() > FAR {
                    return None;
                }
            }
            let runs = u32::from_le_bytes(b.take()?);
            let chunk: &mut Chunk = self.chunk_mut((key[0], key[1], key[2]));
            let (dist, mat) = chunk.dense_mut();
            let mut at = 0;
            for _ in 0..runs {
                at += b.varint()?;
                let many = b.varint()?;
                if many == 0 || at + many > VOLUME {
                    return None;
                }
                for k in at..at + many {
                    dist[k] = i16::from_le_bytes(b.take()?);
                    mat[k] = b.take::<1>()?[0];
                }
                at += many;
            }
            chunk.compact();
            for dx in -1..=1 {
                for dy in -1..=1 {
                    for dz in -1..=1 {
                        dirty.insert((key[0] + dx, key[1] + dy, key[2] + dz));
                    }
                }
            }
        }
        Some(dirty.into_iter().collect())
    }
}

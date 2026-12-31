//! `InventoryMending`: what `ExperienceOrb.repairPlayerItems` does, for all a player carries.
use horizon_core::nbt::JavaString;
use mod_api::{
    Compound, EnchantmentEffect, Flow, ItemResource, ItemStack, PickupXpEvent, PlayerItemMendEvent, PlayerXpChangeEvent, ServerHost,
    Tag,
};
use std::{
    collections::{BTreeMap, HashMap},
    sync::Mutex,
};

/// Boxes in boxes are looked into this deep.
const DEPTH: usize = 8;
const CONTAINER: &str = "minecraft:container";
const DAMAGE: &str = "minecraft:damage";
const ENCHANTMENTS: &str = "minecraft:enchantments";

/// A damaged Mending item: its inventory slot and, in a box, the entries that lead to it.
struct Target {
    slot: u32,
    path: Vec<usize>,
    damage: u32,
    was: u32,
    /// Durability for one point of experience.
    per: u32,
}

#[derive(Default)]
pub struct State {
    /// Whose turn it is at the player's next orb.
    turns: Mutex<HashMap<u128, usize>>,
    /// The player who is taking an orb and how much of it is left after the repairs. The orb itself must
    /// stay as it is: the game writes a changed value back into it, and a merged orb is taken many times.
    /// So the rest is set where the points arrive: at vanilla's Mending or at the player, right after.
    rest: Mutex<Option<(u128, u32)>>,
}
impl State {
    pub fn pickup(&self, host: &mut dyn ServerHost, event: &PickupXpEvent<'_>) {
        *self.rest.lock().unwrap() = None;
        let uuid = event.player;
        let Ok(points) = u32::try_from(event.value) else {
            return;
        };
        let Some(player) = host.player(uuid) else {
            return;
        };
        let Some(slots) = player.inventory_slots(host) else {
            return;
        };
        let mut search = Search::default();
        for (slot, stack) in &slots {
            search.stack(host, *slot, stack);
        }
        let targets = search.targets;
        let mut turns = self.turns.lock().unwrap();
        if points == 0 || targets.is_empty() {
            turns.remove(&uuid);
            return;
        }
        let turn = turns.get(&uuid).copied().unwrap_or(0) % targets.len();
        let (left, turn, repaired) = share_out(points, targets, turn);
        match turn {
            Some(turn) => turns.insert(uuid, turn),
            None => turns.remove(&uuid),
        };
        drop(turns);
        let mut by_slot = BTreeMap::<u32, Vec<Target>>::new();
        for target in repaired.into_iter().filter(|t| t.damage != t.was) {
            by_slot.entry(target.slot).or_default().push(target);
        }
        for (slot, mut stack) in slots {
            let Some(targets) = by_slot.get(&slot) else {
                continue;
            };
            write(&mut stack, targets);
            let _ = player.update_inventory_slot(host, slot, stack);
        }
        *self.rest.lock().unwrap() = Some((uuid, left));
    }

    /// Vanilla is about to repair a worn item. One is still damaged only when nothing is left of the orb.
    pub fn vanilla_repair(&self, event: &mut PlayerItemMendEvent<'_>) {
        if self.take_rest(event.player).is_some() {
            event.repair = 0;
            event.experience = 0;
        }
    }

    /// The player is about to get the orb's points: only the rest of them.
    pub fn given(&self, event: &mut PlayerXpChangeEvent<'_>) -> Flow {
        match self.take_rest(event.player) {
            Some(0) => return Flow::Cancel,
            Some(rest) => event.amount = rest as i32,
            None => {}
        }
        Flow::Continue
    }

    fn take_rest(&self, player: u128) -> Option<u32> {
        let mut rest = self.rest.lock().unwrap();
        rest.take_if(|(who, _)| *who == player).map(|(_, rest)| rest)
    }
}
/// One point at a time, in turn from `turn`: what is left, whose turn is next, and the items as they are now.
fn share_out(
    mut points: u32,
    mut waiting: Vec<Target>,
    mut turn: usize,
) -> (u32, Option<usize>, Vec<Target>) {
    let mut whole = Vec::new();
    while points > 0 && !waiting.is_empty() {
        turn = if turn < waiting.len() { turn } else { 0 };
        let target = &mut waiting[turn];
        let repair = target.per.min(target.damage);
        target.damage -= repair;
        // The last bit of a repair that is less than a point's worth is free.
        points -= repair / target.per;
        if target.damage > 0 {
            turn += 1;
        } else {
            whole.push(waiting.remove(turn));
        }
    }
    let next = (!waiting.is_empty()).then(|| turn % waiting.len());
    whole.append(&mut waiting);
    (points, next, whole)
}

/// Looks for damaged Mending items. The game stops a mod whose call takes over 100 ms, and a bag of full
/// boxes holds 729 items: what is in a box is read where it lies, and the game is asked once for each set
/// of enchantments instead of for each item.
#[derive(Default)]
struct Search {
    targets: Vec<Target>,
    /// Durability for one point by an item's enchantments, 0 without Mending.
    known: Vec<(Tag, u32)>,
}

impl Search {
    fn stack(&mut self, host: &mut dyn ServerHost, slot: u32, stack: &ItemStack) {
        let Some(patch) = stack.components().map(|patch| patch.as_nbt()) else {
            return;
        };
        if stack.is_damaged() {
            let per = self.per(host, patch, |_| Some(stack.clone()));
            self.found(slot, &[], stack.damage(), per);
        }
        self.contents(host, slot, &mut Vec::new(), patch);
    }

    fn contents(
        &mut self,
        host: &mut dyn ServerHost,
        slot: u32,
        path: &mut Vec<usize>,
        patch: &Compound,
    ) {
        if path.len() >= DEPTH {
            return;
        }
        let Some(Tag::List(entries)) = patch.get(&JavaString::from(CONTAINER)) else {
            return;
        };
        let [item, components, damage] = ["item", "components", DAMAGE].map(JavaString::from);
        for (i, entry) in entries.iter().enumerate() {
            if let Tag::Compound(entry) = entry
                && let Some(Tag::Compound(item)) = entry.get(&item)
                && let Some(Tag::Compound(patch)) = item.get(&components)
            {
                path.push(i);
                if let Some(Tag::Int(damage @ 1..)) = patch.get(&damage) {
                    let per = self.per(host, patch, |host| ItemStack::from_nbt(host, item));
                    self.found(slot, path, *damage as u32, per);
                }
                self.contents(host, slot, path, patch);
                path.pop();
            }
        }
    }

    fn found(&mut self, slot: u32, path: &[usize], damage: u32, per: u32) {
        if per > 0 {
            self.targets.push(Target {
                slot,
                path: path.to_vec(),
                damage,
                was: damage,
                per,
            });
        }
    }

    /// Durability for one point for the item with this patch; `stack` makes it for the game to look at.
    fn per(
        &mut self,
        host: &mut dyn ServerHost,
        patch: &Compound,
        stack: impl FnOnce(&dyn ServerHost) -> Option<ItemStack>,
    ) -> u32 {
        let Some(enchantments) = patch.get(&JavaString::from(ENCHANTMENTS)) else {
            return 0;
        };
        if let Some((_, per)) = self.known.iter().find(|(known, _)| known == enchantments) {
            return *per;
        }
        let item = stack(host).map(|stack| ItemResource::of(&stack));
        let effect = EnchantmentEffect::new("minecraft:repair_with_xp");
        let per = match (item, effect) {
            (Some(item), Some(effect)) if item.has_enchantment_effect(host, effect) => {
                item.durability_to_repair_from_xp(host, 1)
            }
            _ => 0,
        };
        self.known.push((enchantments.clone(), per));
        per
    }
}

/// Writes the new damages into one inventory slot: the item's own, or those of items in the box.
fn write(stack: &mut ItemStack, targets: &[Target]) {
    let key = JavaString::from(CONTAINER);
    let mut contents = None;
    for target in targets {
        if target.path.is_empty() {
            stack.set_damage(target.damage);
            continue;
        }
        if contents.is_none() {
            contents = stack
                .components()
                .and_then(|patch| patch.as_nbt().get(&key).cloned());
        }
        if let Some(contents) = &mut contents {
            write_inside(contents, &target.path, target.damage);
        }
    }
    if let Some(contents) = contents {
        let mut patch = Compound::new();
        patch.insert(key, contents);
        let _ = stack.apply_components(&patch);
    }
}
/// Sets the damage of the item `path` leads to; everything else in the box stays as it is written.
fn write_inside(contents: &mut Tag, path: &[usize], damage: u32) -> Option<()> {
    let Tag::List(entries) = contents else {
        return None;
    };
    let Tag::Compound(entry) = entries.get_mut(path[0])? else {
        return None;
    };
    let Tag::Compound(item) = entry.get_mut(&JavaString::from("item"))? else {
        return None;
    };
    let Tag::Compound(patch) = item.get_mut(&JavaString::from("components"))? else {
        return None;
    };
    if path.len() > 1 {
        return write_inside(patch.get_mut(&JavaString::from(CONTAINER))?, &path[1..], damage);
    }
    let key = JavaString::from(DAMAGE);
    if damage == 0 {
        patch.remove(&key);
    } else {
        patch.insert(key, Tag::Int(damage as i32));
    }
    Some(())
}
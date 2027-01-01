//! Jade on a Java server (PCL Trio). Added to the Horizon port of Jade, under the same CC-BY-NC-SA-4.0.
//!
//! The port talks to its own server half in plain tags. Java's Jade lays its packets out as `StreamCodec`s and packs
//! each answer into a byte array; here the requests are written that way and the answers turned into the port's tags.
//! Derived from `snownee.jade.network` and the providers of Jade 26.3.5.
use crate::accessor::*;
use crate::json::J;
use crate::names::custom_data;
use crate::{cx, harvest, net, overlay, state};
use mod_api::*;
use std::cell::RefCell;

#[derive(Clone, Copy)]
pub enum Kind {
    Block,
    Effect,
    Fluid,
}

/// What only the game can do (`src/game/tick.rs`). `version` counts the releases it can read, the one this
/// connection speaks first.
pub trait Link {
    fn versions(&self) -> usize;
    /// The game's own id of a server's registry id.
    fn id(&self, version: usize, kind: Kind, id: i32) -> Option<i32>;
    /// `ItemStack.OPTIONAL_STREAM_CODEC`: the stack and how many bytes it took.
    fn stack(&self, version: usize, bytes: &[u8]) -> Option<(Option<ItemStack>, usize)>;
    fn send(&self, channel: &str, data: Vec<u8>);
}

#[derive(Default)]
struct Session {
    /// The release whose ids the server uses. A proxy or ViaVersion may let the connection speak another one.
    version: usize,
    /// The server's data providers by number, as its handshake lists them.
    blocks: Vec<String>,
    entities: Vec<String>,
    incoming: Vec<(String, Vec<u8>)>,
    outgoing: Vec<(&'static str, Vec<u8>)>,
}

thread_local! {
    static SESSION: RefCell<Option<Session>> = const { RefCell::new(None) };
}

/// Joined a server that has not agreed on the port's own channels: say Java's hello. A server without Jade ignores it.
pub fn begin() {
    overlay::with(|o| o.server_connected = false);
    let mut hello = Vec::new();
    string(&mut hello, net::PROTOCOL);
    SESSION.set(Some(Session { outgoing: vec![(net::HELLO, hello)], ..Session::default() }));
}

pub fn end() {
    SESSION.set(None);
}

/// A packet on one of Jade's channels; `false` when it is not from a Java server.
pub fn receive(channel: &str, data: &[u8]) -> bool {
    SESSION.with_borrow_mut(|s| match s {
        Some(s) if channel == net::WELCOME || channel == net::DATA => {
            s.incoming.push((channel.to_owned(), data.to_vec()));
            true
        }
        _ => false,
    })
}

/// A registry's entry by the game's own number.
fn name(host: &dyn Host, registry: &str, id: i32) -> Option<String> {
    let entries = host.registry_entries(registry)?;
    let registry = Identifier::parse(registry).ok()?;
    let found = entries.iter().find(|e| host.registry_protocol_id(&registry, e) == Some(id))?;
    Some(found.to_string())
}

/// What Java's client knows of an entity by itself, in the place of the saved data a Horizon server sends along.
pub fn view(host: &dyn ClientHost, native: &dyn Native, e: &EntityAcc) -> Option<Tag> {
    if !SESSION.with_borrow(Option::is_some) {
        return None;
    }
    let item = |s: Option<ItemStack>| Some(Tag::compound([("Item", Tag::Compound(s?.to_saved_nbt(host)?))]));
    match e.path() {
        "item" => item(host.client_item_entity_stack(e.entity)),
        "item_frame" | "glow_item_frame" => item(native.known(e.entity.id()).item),
        "painting" => Some(Tag::compound([("variant", Tag::String(native.known(e.entity.id()).painting?.as_str().into()))])),
        "villager" | "zombie_villager" => {
            let [kind, profession, level] = crate::seen::villager_of(e.entity.id() as i32)?;
            let text = |registry: &str, id: i32| Some(Tag::String(name(host, registry, id)?.as_str().into()));
            let data = Tag::compound([
                ("type", text("minecraft:villager_type", kind)?),
                ("profession", text("minecraft:villager_profession", profession)?),
                ("level", Tag::Int(level)),
            ]);
            Some(Tag::compound([("VillagerData", data)]))
        }
        _ => None,
    }
}

/// Only what the server has a data provider for is asked and waited for.
pub fn known(block: bool, wanted: Vec<&'static str>) -> Vec<&'static str> {
    SESSION.with_borrow(|s| match s {
        Some(s) => {
            let all = if block { &s.blocks } else { &s.entities };
            wanted.into_iter().filter(|w| all.iter().any(|a| a == w)).collect()
        }
        None => wanted,
    })
}

/// `RequestBlockPacket` and `RequestEntityPacket`; `false` on a Horizon server.
pub fn request(a: &Accessor, wanted: &[&str], sort: bool) -> bool {
    SESSION.with_borrow_mut(|s| {
        let Some(s) = s else { return false };
        let numbers = |all: &[String]| wanted.iter().filter_map(|w| all.iter().position(|a| a == w)).collect::<Vec<_>>();
        let packet = match &a.what {
            What::Block(b) => {
                let hit = &b.at.hit;
                (net::REQUEST_BLOCK, block_request(a.details, b.at.pos, hit.face, hit.point, sort, &numbers(&s.blocks)))
            }
            What::Entity(e) => {
                let id = e.entity.id() as i32;
                (net::REQUEST_ENTITY, entity_request(a.details, id, e.point, sort, &numbers(&s.entities)))
            }
            What::Empty => return true,
        };
        s.outgoing.push(packet);
        true
    })
}

/// Called by the game around Jade's tick.
pub fn exchange(host: &dyn ClientHost, link: &dyn Link) {
    let Some((incoming, outgoing)) =
        SESSION.with_borrow_mut(|s| s.as_mut().map(|s| (std::mem::take(&mut s.incoming), std::mem::take(&mut s.outgoing))))
    else {
        return;
    };
    for (channel, data) in outgoing {
        link.send(channel, data);
    }
    for (channel, data) in incoming {
        if channel == net::WELCOME {
            welcome(host, link, &data);
        } else if let Some(c) = net::read(&data) {
            let version = SESSION.with_borrow(|s| s.as_ref().map_or(0, |s| s.version));
            let c = answer(host, link, version, c);
            cx::scope(host, || overlay::with(|o| o.set_data(c)));
        }
    }
}

fn welcome(host: &dyn ClientHost, link: &dyn Link, data: &[u8]) {
    let Some(hello) = handshake(data) else {
        log::warn!("The server's handshake cannot be read ({} bytes)", data.len());
        return;
    };
    // The numbers are the server's own, whatever a ViaVersion in between makes of the game's packets. Jade's list of
    // shearable blocks ends with the tripwire, which tells the release; a Fabric server sends it empty, and then the
    // release the connection speaks is the best there is.
    let names: Vec<String> = host.block_keys().iter().map(|k| k.id(host)).collect();
    let name = |version: usize, id: i32| {
        let id = link.id(version, Kind::Block, id)?;
        names.get(usize::try_from(id).ok()?).cloned()
    };
    let version = match hello.shearable.last() {
        None => 0,
        Some(last) => {
            let found = (0..link.versions()).find(|v| name(*v, *last).as_deref() == Some("minecraft:tripwire"));
            if found.is_none() {
                log::warn!("The server's Jade numbers its blocks in a way this game does not know; its items may be wrong");
            }
            found.unwrap_or(0)
        }
    };
    let shearable: Vec<String> = hello.shearable.iter().filter_map(|id| name(version, *id)).collect();
    log::info!(
        "Connected to Jade on a Java server: {} block and {} entity providers, id table {version}",
        hello.blocks.len(),
        hello.entities.len()
    );
    SESSION.with_borrow_mut(|s| {
        if let Some(s) = s {
            (s.version, s.blocks, s.entities) = (version, hello.blocks, hello.entities);
        }
    });
    cx::scope(host, || {
        overlay::with(|o| o.server_connected = true);
        harvest::set_shearable(shearable);
        state::set_server_config(&hello.config);
    });
}

// ---- writing ---------------------------------------------------------------

fn varint(out: &mut Vec<u8>, v: i32) {
    let mut v = v as u32;
    while v > 0x7f {
        out.push(v as u8 | 0x80);
        v >>= 7;
    }
    out.push(v as u8);
}

fn string(out: &mut Vec<u8>, s: &str) {
    varint(out, s.len() as i32);
    out.extend(s.as_bytes());
}

fn tail(out: &mut Vec<u8>, sort: bool, providers: &[usize]) {
    let mut data = Compound::new();
    if sort {
        put(&mut data, "SortItems", Tag::Byte(1));
    }
    out.extend(net::write(data));
    varint(out, providers.len() as i32);
    providers.iter().for_each(|p| varint(out, *p as i32));
}

fn block_request(details: bool, pos: [i32; 3], face: [i32; 3], point: [f64; 3], sort: bool, providers: &[usize]) -> Vec<u8> {
    let mut out = vec![u8::from(details)];
    let [x, y, z] = pos.map(i64::from);
    let packed = (x & 0x3ff_ffff) << 38 | (z & 0x3ff_ffff) << 12 | y & 0xfff;
    out.extend(packed.to_be_bytes());
    varint(&mut out, match face {
        [0, -1, 0] => 0,
        [0, 1, 0] => 1,
        [0, 0, -1] => 2,
        [0, 0, 1] => 3,
        [-1, 0, 0] => 4,
        _ => 5,
    });
    for i in 0..3 {
        out.extend(((point[i] - f64::from(pos[i])) as f32).to_be_bytes());
    }
    // Not inside the block, not the world's border, and no stack in place of the block.
    out.extend([0, 0, 0]);
    tail(&mut out, sort, providers);
    out
}

fn entity_request(details: bool, id: i32, point: [f64; 3], sort: bool, providers: &[usize]) -> Vec<u8> {
    let mut out = vec![u8::from(details)];
    varint(&mut out, id);
    // Not a part of a dragon.
    varint(&mut out, -1);
    point.iter().for_each(|v| out.extend((*v as f32).to_be_bytes()));
    tail(&mut out, sort, providers);
    out
}

// ---- reading ---------------------------------------------------------------

struct Bytes<'a>(&'a [u8]);

impl<'a> Bytes<'a> {
    fn take(&mut self, n: usize) -> Option<&'a [u8]> {
        let (a, rest) = self.0.split_at_checked(n)?;
        self.0 = rest;
        Some(a)
    }
    fn array<const N: usize>(&mut self) -> Option<[u8; N]> {
        self.take(N)?.try_into().ok()
    }
    fn byte(&mut self) -> Option<u8> {
        self.take(1).map(|b| b[0])
    }
    fn long(&mut self) -> Option<i64> {
        self.array().map(i64::from_be_bytes)
    }
    fn varint(&mut self) -> Option<i32> {
        let mut out = 0u32;
        for shift in (0..35).step_by(7) {
            let b = self.byte()?;
            out |= u32::from(b & 0x7f) << shift;
            if b & 0x80 == 0 {
                return Some(out as i32);
            }
        }
        None
    }
    fn string(&mut self) -> Option<String> {
        let n = usize::try_from(self.varint()?).ok()?;
        String::from_utf8(self.take(n)?.to_vec()).ok()
    }
    /// Every entry takes at least a byte, so a count over what is left is not one.
    fn list<T>(&mut self, mut one: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let n = usize::try_from(self.varint()?).ok().filter(|n| *n <= self.0.len())?;
        (0..n).map(|_| one(self)).collect()
    }
    fn optional<T>(&mut self, one: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.byte()? == 0 { Some(None) } else { one(self).map(Some) }
    }
    fn tag(&mut self) -> Option<Tag> {
        let (t, n) = net::read_any(self.0)?;
        self.take(n)?;
        Some(t)
    }
}

struct Handshake {
    config: J,
    shearable: Vec<i32>,
    blocks: Vec<String>,
    entities: Vec<String>,
}

/// `ServerHandshakePacket`.
fn handshake(data: &[u8]) -> Option<Handshake> {
    let mut r = Bytes(data);
    let config = r.list(|r| {
        let id = r.string()?;
        // `JadeCodecs.PRIMITIVE_STREAM_CODEC`.
        let value = match r.byte()? {
            0 => J::Bool(false),
            1 => J::Bool(true),
            2 => J::Num(r.varint()?.to_string()),
            3 => J::Num(f32::from_be_bytes(r.array()?).to_string()),
            4 => J::Str(r.string()?),
            n @ 20..=127 => J::Num((n - 20).to_string()),
            _ => return None,
        };
        Some((id, value))
    })?;
    // The port's config is by namespace, then path.
    let mut by: Vec<(String, J)> = Vec::new();
    for (id, value) in config {
        let (ns, path) = id.split_once(':').unwrap_or(("minecraft", &id));
        let at = by.iter().position(|e| e.0 == ns).unwrap_or_else(|| {
            by.push((ns.to_owned(), J::Obj(Vec::new())));
            by.len() - 1
        });
        if let J::Obj(m) = &mut by[at].1 {
            m.push((path.to_owned(), value));
        }
    }
    let shearable = r.list(Bytes::varint)?;
    let blocks = r.list(Bytes::string)?;
    let entities = r.list(Bytes::string)?;
    Some(Handshake { config: J::Obj(by), shearable, blocks, entities })
}

/// The answer as the port's own server half would have written it.
fn answer(host: &dyn Host, link: &dyn Link, version: usize, c: Compound) -> Compound {
    let entity = field(&c, "EntityId").is_some();
    let mut out = Compound::new();
    for (key, value) in c {
        let Tag::ByteArray(bytes) = &value else {
            out.insert(key, value);
            continue;
        };
        let uid = key.to_string_lossy();
        let mut read = Read { host, link, version, r: Bytes(bytes) };
        match read.value(&uid, entity) {
            Some(v) => drop(out.insert(key, v)),
            None => log::warn!("The server's {uid} cannot be read ({} bytes)", bytes.len()),
        }
    }
    out
}

struct Read<'a> {
    host: &'a dyn Host,
    link: &'a dyn Link,
    version: usize,
    r: Bytes<'a>,
}

impl Read<'_> {
    fn value(&mut self, uid: &str, entity: bool) -> Option<Tag> {
        Some(match uid {
            "jade:object_name" | "minecraft:animal_owner" => self.r.tag()?,
            "jade:loot_table" => {
                let id = Tag::String(self.r.string()?.as_str().into());
                if entity { Tag::compound([("id", id)]) } else { Tag::compound([("id", id), ("seed", Tag::Long(self.r.long()?))]) }
            }
            "minecraft:item_storage" => self.groups(Self::item_view)?,
            "minecraft:fluid_storage" => self.groups(Self::fluid_view)?,
            "minecraft:brewing_stand" => self.pair("fuel", "time")?,
            "minecraft:villager_restock" => self.pair("today", "ticks")?,
            "minecraft:beehive" => Tag::Int(i32::from(self.r.byte()? as i8)),
            "minecraft:command_block" => Tag::String(self.r.string()?.as_str().into()),
            "minecraft:entity_health" => Tag::Float(u32::from_be_bytes(self.r.array()?)),
            "minecraft:hopper_lock" => Tag::Byte(self.r.byte()? as i8),
            "minecraft:waxed" => Tag::Byte(1),
            "minecraft:furnace" => {
                let (progress, total) = (self.r.varint()?, self.r.varint()?);
                let n = self.r.varint()?;
                let items = (0..n).map(|_| self.item()).collect::<Option<_>>()?;
                Tag::compound([("progress", Tag::Int(progress)), ("total", Tag::Int(total)), ("items", Tag::List(items))])
            }
            "minecraft:jukebox" | "minecraft:lectern" | "minecraft:shelf" | "minecraft:pet_armor" => self.item()?,
            "minecraft:mob_breeding" | "minecraft:mob_growth" | "minecraft:mob_spawner.cooldown" | "minecraft:redstone"
            | "minecraft:zombie_villager" => Tag::Int(self.r.varint()?),
            "minecraft:potion_effects" => self.effects()?,
            _ => return None,
        })
    }

    fn pair(&mut self, a: &str, b: &str) -> Option<Tag> {
        Some(Tag::compound([(a, Tag::Int(self.r.varint()?)), (b, Tag::Int(self.r.varint()?))]))
    }

    fn stack(&mut self) -> Option<Option<ItemStack>> {
        let (s, n) = self.link.stack(self.version, self.r.0)?;
        self.r.take(n)?;
        Some(s)
    }

    fn item(&mut self) -> Option<Tag> {
        let s = self.stack()?;
        Some(put_item(self.host, s.as_ref(), s.as_ref().map_or(0, |s| s.count().into())))
    }

    /// `ItemStorageProvider.STREAM_CODEC`: a count over 99 is in the stack's custom data, as is a campfire's time.
    fn item_view(&mut self) -> Option<Tag> {
        let Some(mut s) = self.stack()? else { return Some(Tag::Compound(Compound::new())) };
        let note = |key: &str| custom_data(&s).and_then(|d| d.get(key)).and_then(int);
        let count = i64::from(s.count());
        let count = if count < 99 { count } else { note("__JadeCount").unwrap_or(count) };
        let cooking = note("jade:cooking");
        let _ = s.set_count(1);
        let mut t = put_item(self.host, Some(&s), count);
        if let (Tag::Compound(c), Some(left)) = (&mut t, cooking) {
            put(c, "cooking", Tag::Int(left as i32));
        }
        Some(t)
    }

    /// `FluidView.Data` with its first fluid: the game's own tanks have one.
    fn fluid_view(&mut self) -> Option<Tag> {
        let fluids = (0..self.r.varint()?)
            .map(|_| {
                let id = self.link.id(self.version, Kind::Fluid, self.r.varint()?)?;
                let amount = self.r.long()?;
                // A fluid of a mod with components of its own.
                (self.r.varint()? == 0 && self.r.varint()? == 0).then_some((id, amount))
            })
            .collect::<Option<Vec<_>>>()?;
        let capacity = self.r.long()?;
        let (id, amount) = fluids.first().copied().unwrap_or((0, 0));
        let fluid = name(self.host, "minecraft:fluid", id)?;
        Some(Tag::compound([
            ("fluid", Tag::String(fluid.as_str().into())),
            ("amount", Tag::Long(amount)),
            ("capacity", Tag::Long(capacity)),
        ]))
    }

    /// `ViewGroup.listCodec`.
    fn groups(&mut self, view: fn(&mut Self) -> Option<Tag>) -> Option<Tag> {
        let id = Tag::String(self.r.string()?.as_str().into());
        let n = self.r.varint()?;
        let groups = (0..n).map(|_| {
            let views = self.r.varint()?;
            let views = (0..views).map(|_| view(self)).collect::<Option<Vec<_>>>()?;
            self.r.optional(Bytes::string)?;
            let mut g = Compound::new();
            put(&mut g, "views", Tag::List(views));
            if let Some(extra) = self.r.optional(Bytes::tag)? {
                put(&mut g, "extra", extra);
            }
            Some(Tag::Compound(g))
        });
        let groups = groups.collect::<Option<Vec<_>>>()?;
        Some(Tag::compound([("id", id), ("groups", Tag::List(groups))]))
    }

    /// `StatusEffectsProvider.Effect`.
    fn effects(&mut self) -> Option<Tag> {
        let n = self.r.varint()?;
        let mut out = Vec::new();
        for _ in 0..n {
            let id = self.link.id(self.version, Kind::Effect, self.r.varint()?);
            let (amplifier, duration, ambient) = self.effect_details(0)?;
            let (update, add) = (self.r.long()?, self.r.long()?);
            let Some(name) = id.and_then(|id| name(self.host, "minecraft:mob_effect", id)) else { continue };
            out.push(Tag::compound([
                ("id", Tag::String(name.as_str().into())),
                ("duration", Tag::Int(duration)),
                ("amplifier", Tag::Int(amplifier)),
                ("ambient", Tag::Byte(ambient as i8)),
                ("update", Tag::Long(update)),
                ("add", Tag::Long(add)),
            ]));
        }
        Some(Tag::List(out))
    }

    /// `MobEffectInstance.Details`: amplifier, duration, ambient; the particles, the icon and a weaker effect below
    /// are not shown.
    fn effect_details(&mut self, depth: u32) -> Option<(i32, i32, u8)> {
        let out = (self.r.varint()?, self.r.varint()?, self.r.byte()?);
        self.r.take(2)?;
        if self.r.byte()? != 0 {
            (depth < 64).then(|| self.effect_details(depth + 1))??;
        }
        Some(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_handshake_is_read() {
        let mut b = Vec::new();
        varint(&mut b, 3);
        string(&mut b, "jade:coordinates");
        b.push(0);
        string(&mut b, "minecraft:item_storage.normal_amount");
        b.push(29);
        string(&mut b, "minecraft:harvest_tool.creative");
        b.push(1);
        varint(&mut b, 2);
        varint(&mut b, 300);
        varint(&mut b, 7);
        varint(&mut b, 1);
        string(&mut b, "minecraft:furnace");
        varint(&mut b, 0);
        let h = handshake(&b).unwrap();
        assert_eq!(h.shearable, [300, 7]);
        assert_eq!(h.blocks, ["minecraft:furnace"]);
        assert!(h.entities.is_empty());
        let mc = h.config.get("minecraft").unwrap();
        assert_eq!(mc.get("item_storage.normal_amount").and_then(J::i32), Some(9));
        assert_eq!(mc.get("harvest_tool.creative").and_then(J::bool), Some(true));
        assert!(handshake(&b[..b.len() - 3]).is_none());
    }

    /// As Jade 26.3.5 on a Fabric 26.3 server sent it.
    #[test]
    fn a_real_servers_handshake_is_read() {
        let h = handshake(include_bytes!("java_handshake.bin")).unwrap();
        assert!(h.shearable.is_empty());
        assert_eq!((h.blocks.len(), h.entities.len()), (16, 15));
        assert_eq!(h.blocks[0], "minecraft:item_storage");
    }

    #[test]
    fn requests_are_laid_out_as_java_reads_them() {
        let b = block_request(true, [-1, 64, 2], [0, 1, 0], [-0.5, 65.0, 2.25], true, &[3, 130]);
        let mut r = Bytes(&b);
        assert_eq!(r.byte(), Some(1));
        let p = r.long().unwrap();
        assert_eq!([p >> 38, p << 52 >> 52, p << 26 >> 38], [-1, 64, 2]);
        assert_eq!(r.varint(), Some(1));
        assert_eq!([0; 3].map(|_| f32::from_be_bytes(r.array().unwrap())), [0.5, 1.0, 0.25]);
        assert_eq!(r.take(3), Some(&[0, 0, 0][..]));
        assert_eq!(r.tag(), Some(Tag::compound([("SortItems", Tag::Byte(1))])));
        assert_eq!(r.list(Bytes::varint), Some(vec![3, 130]));
        assert!(r.0.is_empty());

        let b = entity_request(false, 1234, [1.0, 2.0, 3.0], false, &[0]);
        let mut r = Bytes(&b);
        assert_eq!((r.byte(), r.varint(), r.varint()), (Some(0), Some(1234), Some(-1)));
        assert_eq!([0; 3].map(|_| f32::from_be_bytes(r.array().unwrap())), [1.0, 2.0, 3.0]);
        assert_eq!(r.tag(), Some(Tag::Compound(Compound::new())));
        assert_eq!(r.list(Bytes::varint), Some(vec![0]));
        assert!(r.0.is_empty());
    }

    #[test]
    fn a_name_can_be_any_tag() {
        let mut b = vec![8, 0, 2, b'h', b'i', 99];
        assert_eq!(net::read_any(&b), Some((Tag::String("hi".into()), 5)));
        b.truncate(3);
        assert!(net::read_any(&b).is_none());
    }
}
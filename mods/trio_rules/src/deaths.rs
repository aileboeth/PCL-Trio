//! `headHunter` and `sendPlayerDeathLocation`.
use crate::{colored, copy_button};
use horizon_core::nbt::JavaString;
use mod_api::{Compound, Identifier, ItemStack, PlayerRef, ServerHost, Tag, Text};

/// Vanilla's delay for what a dying player drops.
const PICKUP_DELAY: u32 = 40;

/// The head carries the whole profile, so it keeps the skin the player died with.
pub fn drop_head(host: &mut dyn ServerHost, player: PlayerRef) {
    let (Some(profile), Some([x, y, z]), Some(level)) =
        (player.profile(host), player.entity().position(host), player.level(host))
    else {
        return;
    };
    let Some(mut head) = Identifier::parse("minecraft:player_head")
        .ok()
        .and_then(|id| host.item_key(&id))
        .and_then(|key| ItemStack::new(key, 1))
    else {
        return;
    };
    let text = |value: &str| Tag::String(value.into());
    let id = [96, 64, 32, 0].map(|shift| (profile.uuid >> shift) as u32 as i32);
    let mut owner = Compound::from([
        (JavaString::from("name"), text(&profile.name)),
        (JavaString::from("id"), Tag::IntArray(id.to_vec())),
    ]);
    if !profile.properties.is_empty() {
        let properties = profile.properties.iter().map(|property| {
            let mut entry = Compound::from([
                (JavaString::from("name"), text(&property.name)),
                (JavaString::from("value"), text(&property.value)),
            ]);
            if let Some(signature) = &property.signature {
                entry.insert(JavaString::from("signature"), text(signature));
            }
            Tag::Compound(entry)
        });
        owner.insert(
            JavaString::from("properties"),
            Tag::List(properties.collect()),
        );
    }
    let patch = Compound::from([(JavaString::from("minecraft:profile"), Tag::Compound(owner))]);
    if head.apply_components(&patch).is_ok() {
        let _ = level.spawn_item(host, x, y + 0.5, z, head, PICKUP_DELAY);
    }
}

/// `Steve 死亡位置 @ 主世界 -> [ 1, 64, 2 ] [C]`, to everyone.
pub fn tell_location(host: &mut dyn ServerHost, player: PlayerRef) {
    let (Some(name), Some(at), Some(dimension)) = (
        player.name(host),
        player.entity().position(host),
        player.dimension(host),
    ) else {
        return;
    };
    let [x, y, z] = at.map(|v| v.floor() as i64);
    let dimension = dimension.to_string();
    let (place, color) = match dimension.as_str() {
        "minecraft:overworld" => ("主世界", "dark_green"),
        "minecraft:the_nether" => ("下界", "red"),
        "minecraft:the_end" => ("末地", "light_purple"),
        other => (other, "aqua"),
    };
    let line = Text::literal("")
        .append(colored(format!("{name} 死亡位置"), "red"))
        .append(Text::literal(" @ "))
        .append(colored(place, color))
        .append(Text::literal(" -> "))
        .append(colored(format!("[ {x}, {y}, {z} ]"), "yellow"))
        .append(copy_button(format!("{x} {y} {z}")));
    let _ = host.messages().broadcast(line);
}
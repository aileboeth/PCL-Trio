//! `ExperienceBottleConversion`: `/xpbottle`.
use crate::is_bot;
use mod_api::{
    CommandArgumentValue, CommandInvocation, Identifier, ItemStack, PlayerRef, ServerHost, Text,
};

/// What a thrown bottle gives on average.
const PER_BOTTLE: i64 = 7;
const STACK: u32 = 64;

pub fn run(host: &mut dyn ServerHost, command: &CommandInvocation) {
    match convert(host, command) {
        Ok(line) => {
            let _ = host.commands().feedback(Text::literal(line));
        }
        Err(line) => {
            let _ = host.commands().failure(Text::literal(line));
        }
    }
}

fn convert(host: &mut dyn ServerHost, command: &CommandInvocation) -> Result<String, String> {
    let to = command.player().ok_or("只有玩家能用这个命令。")?;
    let Some(CommandArgumentValue::Integer(points)) = command.argument("experience") else {
        return Err("缺少经验点数。".into());
    };
    let points = *points;
    if points < 1 {
        return Err("经验点数至少是 1。".into());
    }
    let bot = match command.argument("fakePlayer") {
        Some(CommandArgumentValue::Player(bot)) => Some(*bot),
        _ => None,
    };
    let (from, rate) = match bot {
        Some(bot) => (bot, 90),
        None => (to, 95),
    };
    let name = from.name(host).unwrap_or_default();
    if bot.is_some() && !is_bot(host, from) {
        return Err(format!("{name} 不是在线的假人。"));
    }
    let has = from.experience(host).map_or(0, |xp| xp.total);
    if has < points {
        return Err(format!(
            "当前只有 {has} 点经验，无法转换指定的 {points} 点经验。"
        ));
    }
    let bottles = i64::from(points) * rate / (100 * PER_BOTTLE);
    if bottles < 1 {
        return Err(format!(
            "{points} 点经验按 {rate}% 换算后不足 1 瓶附魔之瓶（按每瓶平均 {PER_BOTTLE} 点经验计算）。"
        ));
    }
    let bottle = Identifier::parse("minecraft:experience_bottle")
        .ok()
        .and_then(|id| host.item_key(&id))
        .and_then(|key| ItemStack::new(key, 1))
        .ok_or("这个世界没有附魔之瓶。")?;
    let room = room(host, to, &bottle);
    if bottles > i64::from(room) {
        return Err(format!(
            "本次转换会产生 {bottles} 瓶附魔之瓶，但你的背包只能再容纳 {room} 瓶。"
        ));
    }
    crate::xp::add_points(host, from, -i64::from(points))?;
    let mut left = bottles as u32;
    while left > 0 {
        let count = left.min(STACK);
        left -= count;
        let mut stack = bottle.clone();
        if stack.set_count(count).is_ok() {
            let _ = to.give_stack(host, stack);
        }
    }
    Ok(match bot {
        Some(_) => format!(
            "已将假人 {name} 的 {points} 点经验按 {rate}% 换算为 {bottles} 瓶附魔之瓶，并放入你的背包。"
        ),
        None => format!("已将你的 {points} 点经验按 {rate}% 换算为 {bottles} 瓶附魔之瓶。"),
    })
}

/// How many bottles the bag and the hotbar still take.
fn room(host: &dyn ServerHost, player: PlayerRef, bottle: &ItemStack) -> u32 {
    let mut room = 36 * STACK;
    for (slot, stack) in player.inventory_slots(host).unwrap_or_default() {
        if slot < 36 {
            room -= if stack.is_stackable_with(bottle) {
                stack.count().min(STACK)
            } else {
                STACK
            };
        }
    }
    room
}

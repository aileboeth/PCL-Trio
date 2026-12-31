//! `commandXpTransfer`: `/xpTransfer FROM TO all|half|points|level|upgrade|upgradeto [NUMBER]`, for one's
//! own experience or a bot's.
use crate::is_bot;
use mod_api::{CommandArgumentValue, CommandInvocation, PlayerRef, ServerHost, Text};

pub const MODES: [&str; 6] = ["all", "half", "points", "level", "upgrade", "upgradeto"];

/// `Player.getXpNeededForNextLevel`.
fn needed(level: i64) -> i64 {
    match level {
        30.. => 112 + (level - 30) * 9,
        15.. => 37 + (level - 15) * 5,
        _ => 7 + level * 2,
    }
}

/// The points from level `from` to level `to`.
fn between(from: i64, to: i64) -> i64 {
    (from..to).map(needed).sum()
}

/// What a player has by level and bar; the running total also counts what was spent on enchanting.
fn has(host: &dyn ServerHost, player: PlayerRef) -> i64 {
    player.experience(host).map_or(0, |xp| {
        let level = i64::from(xp.level);
        between(0, level) + (f64::from(xp.progress) * needed(level) as f64).round() as i64
    })
}

fn level(host: &dyn ServerHost, player: PlayerRef) -> i64 {
    player.experience(host).map_or(0, |xp| i64::from(xp.level))
}

/// `ServerPlayer.giveExperiencePoints`, also with a negative amount. The command takes no UUID (vanilla:
/// "only players may be affected").
pub fn add_points(host: &mut dyn ServerHost, player: PlayerRef, points: i64) -> Result<(), String> {
    let name = player.name(host).unwrap_or_default();
    if name.is_empty() || name.contains(['"', '\\']) {
        return Err(format!("{name} 这个名字没法处理。"));
    }
    let line = format!("experience add @a[name=\"{name}\"] {points} points");
    let done = host.commands().run_command_with_output(&line);
    if done.success {
        Ok(())
    } else {
        Err(format!("没能改动经验：{}", done.feedback.join(" ")))
    }
}

pub fn run(host: &mut dyn ServerHost, command: &CommandInvocation) {
    match transfer(host, command) {
        Ok(line) => {
            let _ = host.commands().feedback(Text::literal(line));
        }
        Err(line) => {
            let _ = host.commands().failure(Text::literal(line));
        }
    }
}

fn transfer(host: &mut dyn ServerHost, command: &CommandInvocation) -> Result<String, String> {
    let player = |name| match command.argument(name) {
        Some(CommandArgumentValue::Player(player)) => Ok(*player),
        _ => Err("缺少玩家。".to_owned()),
    };
    let (from, to) = (player("from")?, player("to")?);
    let me = command.player().ok_or("只有玩家能用这个命令。")?;
    if from != me && !is_bot(host, from) {
        return Err("只能转移自己或假人的经验。".into());
    }
    if from == to {
        return Err("不能转移给同一个玩家。".into());
    }
    let mode = match command.argument("mode") {
        Some(CommandArgumentValue::Custom { value, .. }) => value.as_str(),
        _ => "",
    };
    let number = match command.argument("number") {
        Some(CommandArgumentValue::Integer(n)) => Some(i64::from(*n)),
        _ => None,
    };
    let (had, was, target) = (has(host, from), level(host, from), level(host, to));
    let points = match (mode, number) {
        ("all", None) => had,
        ("half", None) => had / 2,
        ("all" | "half", Some(_)) => return Err(format!("{mode} 后面不用写数字。")),
        (_, None) => return Err(format!("{mode} 后面要写数字。")),
        (_, Some(n)) if n < 0 => return Err("数字不能是负数。".into()),
        // Beyond this no level's points fit the game's own numbers.
        (_, Some(n)) if mode != "points" && n + target > 21_863 => {
            return Err("无法计算升级所需的经验。".into());
        }
        ("points", Some(n)) => n,
        ("level", Some(n)) => between(0, n),
        ("upgrade", Some(n)) => between(target, target + n),
        ("upgradeto", Some(n)) if n < target => return Err("升级所需经验为负数。".into()),
        (_, Some(n)) => between(target, n),
    };
    let (giver, taker) = (
        from.name(host).unwrap_or_default(),
        to.name(host).unwrap_or_default(),
    );
    if points > had {
        return Err(format!("{giver}没有这么多经验（{points} > {had}）"));
    }
    if points == 0 {
        return Err("没有经验可以转移。".into());
    }
    if points > i64::from(i32::MAX) {
        return Err("一次转移不了这么多经验。".into());
    }
    add_points(host, from, -points)?;
    if let Err(why) = add_points(host, to, points) {
        // Nothing may be lost on the way.
        let _ = add_points(host, from, points);
        return Err(why);
    }
    let (left, got) = (level(host, from), level(host, to));
    let line = match mode {
        "all" => format!("将{giver}所有的经验共{points}转移给{taker}"),
        "half" => format!("将{giver}一半的经验共{points}转移给{taker}"),
        _ => format!("将{giver}的{points}点经验转移给{taker}"),
    };
    let line = format!("{line}：{giver} [{was}->{left}]，{taker} [{target}->{got}]");
    if to != me && !is_bot(host, to) {
        let _ = to.tell(host, Text::literal(line.clone()));
    }
    Ok(line)
}
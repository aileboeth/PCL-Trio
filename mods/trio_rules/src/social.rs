//! What players type and see: `welcomePlayer`, `fastPingFriend`, `commandTransfer`, `commandWlist` and
//! `stopCommandDoubleConfirmation`.
use crate::{colored, is_bot};
use mod_api::{
    CommandArgumentValue, CommandInvocation, ConfigPath, ConsoleLevel, Flow, PlayerCommandEvent,
    PlayerRef, ProfileResolution, ServerChatEvent, ServerHost, SoundSource, Text,
    text::{TextHover, TextStyle},
};
use std::{collections::HashMap, sync::Mutex};

const WELCOME: &str = "trio_rules-welcome.txt";
const WELCOME_TEXT: &str = "{player}, welcome!\n";
const WLIST: &str = "trio_rules-wlist.txt";
/// A minute to type `/stop` again.
const STOP_TICKS: u64 = 1200;

/// What waits for the end of the tick: inside the chat and command hooks other players cannot be reached.
enum Later {
    Ping {
        from: String,
        to: String,
        urgent: bool,
    },
    Transfer {
        who: String,
        to: String,
    },
}

#[derive(Default)]
pub struct Social {
    later: Mutex<Vec<Later>>,
    /// Names being looked up with Mojang for the whitelist, and who asked.
    lookups: Mutex<Vec<(String, Option<u128>)>>,
    /// Until which tick a second `/stop` counts, by player.
    stops: Mutex<HashMap<u128, u64>>,
}

/// A name that is safe inside a console command.
fn plain_name(name: &str) -> bool {
    (1..=16).contains(&name.len()) && name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
}

impl Social {
    /// `@NAME` or, louder, `@@NAME` at the start of a chat line. The line itself is sent as ever.
    pub fn chat(&self, event: &ServerChatEvent<'_>) {
        let Some(rest) = event.raw_text.strip_prefix('@') else {
            return;
        };
        let (urgent, rest) = match rest.strip_prefix('@') {
            Some(rest) => (true, rest),
            None => (false, rest),
        };
        if let Some(to) = rest.split_whitespace().next()
            && !rest.starts_with(char::is_whitespace)
        {
            self.later.lock().unwrap().push(Later::Ping {
                from: event.username.to_owned(),
                to: to.to_owned(),
                urgent,
            });
        }
    }

    pub fn stop(&self, host: &dyn ServerHost, event: &mut PlayerCommandEvent<'_>, now: u64) -> Flow {
        if event.command.trim().trim_start_matches('/') != "stop" {
            return Flow::Continue;
        }
        // Who may not stop the server gets the game's own answer.
        let level = host
            .player(event.player)
            .and_then(|player| player.permission_level(host));
        if level.is_some_and(|level| level < 4) {
            return Flow::Continue;
        }
        let mut stops = self.stops.lock().unwrap();
        if stops.remove(&event.player).is_some_and(|until| now <= until) {
            return Flow::Continue;
        }
        stops.insert(event.player, now + STOP_TICKS);
        let mut style = TextStyle::default();
        style.color = Some("red".into());
        style.hover = Some(TextHover::Text(Box::new(Text::literal(
            "由规则stopCommandDoubleConfirmation提供的两步确认防误触功能",
        ))));
        event
            .replies
            .push(Text::literal("再次执行此条指令以确认关闭服务器操作").with_style(style));
        Flow::Cancel
    }

    /// `/transfer HOST [PORT]` for oneself; everything else is the game's own command.
    pub fn transfer(&self, host: &dyn ServerHost, event: &mut PlayerCommandEvent<'_>) -> Flow {
        let mut words = event.command.trim_start_matches('/').split_whitespace();
        if words.next() != Some("transfer") {
            return Flow::Continue;
        }
        let level = host
            .player(event.player)
            .and_then(|player| player.permission_level(host));
        if level.is_some_and(|level| level >= 3) {
            return Flow::Continue;
        }
        let (Some(to), port, None) = (words.next(), words.next(), words.next()) else {
            return Flow::Continue;
        };
        // They go into a console command: nothing but an address may pass.
        let address = (1..=253).contains(&to.len())
            && to
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'));
        let port = port.unwrap_or("25565").parse::<u16>().unwrap_or(0);
        if !address || port == 0 || !plain_name(event.name) {
            event
                .replies
                .push(colored("用法：/transfer 地址 [端口]", "red"));
        } else {
            self.later.lock().unwrap().push(Later::Transfer {
                who: event.name.to_owned(),
                to: format!("{to} {port}"),
            });
        }
        Flow::Cancel
    }

    pub fn tick(&self, host: &mut dyn ServerHost, tick: u64) {
        if tick.is_multiple_of(5) {
            self.look_up(host);
        }
        let later = std::mem::take(&mut *self.later.lock().unwrap());
        for task in later {
            match task {
                Later::Ping { from, to, urgent } => {
                    let Some(player) = host.players().player_by_name(&to) else {
                        continue;
                    };
                    let _ = player.tell(host, colored(format!("{from} @ 了你"), "aqua"));
                    let sound = if urgent {
                        "minecraft:block.bell.use"
                    } else {
                        "minecraft:entity.arrow.hit_player"
                    };
                    player.play_sound(host, sound, SoundSource::Players, 1.0, 1.0);
                }
                Later::Transfer { who, to } => {
                    host.commands().run_command(&format!("transfer {to} {who}"));
                }
            }
        }
    }
}

impl Social {
    /// Asks for the answers still open. `/whitelist add` would wait for Mojang with the whole server, and
    /// longer than a mod's call may take.
    fn look_up(&self, host: &mut dyn ServerHost) {
        let open = std::mem::take(&mut *self.lookups.lock().unwrap());
        for (name, asker) in open {
            let line = match host.profiles().resolve_name(&name) {
                ProfileResolution::Done(Some(profile)) => {
                    if host.whitelist_add(profile.uuid, &profile.name) {
                        format!("已将 {} 加入白名单", profile.name)
                    } else {
                        format!("{} 已经在白名单里", profile.name)
                    }
                }
                ProfileResolution::Done(None) => format!("没有查到正版玩家 {name}，白名单没有变化"),
                _ => {
                    self.lookups.lock().unwrap().push((name, asker));
                    continue;
                }
            };
            match asker.map(|uuid| host.player(uuid)) {
                Some(Some(player)) => {
                    let _ = player.tell(host, Text::literal(line));
                }
                _ => {
                    let _ = host
                        .messages()
                        .console_log("trio_rules", ConsoleLevel::Info, &line);
                }
            }
        }
    }
}

/// The lines of `config/trio_rules-welcome.txt`, with `{player}`, `{online}` and `{days}` filled in.
pub fn welcome(host: &mut dyn ServerHost, player: PlayerRef) {
    let Ok(path) = ConfigPath::new(WELCOME) else {
        return;
    };
    let text = match host.config_files().read(&path) {
        Ok(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
        Err(_) => {
            let _ = host.config_files().write(&path, WELCOME_TEXT.as_bytes());
            WELCOME_TEXT.to_owned()
        }
    };
    let name = player.name(host).unwrap_or_default();
    let online = host.players().server_players().len();
    let days = host
        .levels()
        .list_levels()
        .first()
        .and_then(|level| level.game_time(host))
        .unwrap_or(0)
        / 24_000;
    for line in text.trim_start_matches('\u{feff}').lines() {
        if line.trim().is_empty() {
            continue;
        }
        let line = line
            .replace("{online}", &online.to_string())
            .replace("{days}", &days.to_string())
            .replace("{player}", &name);
        let _ = player.tell(host, Text::literal(line));
    }
}

/// Who may use `/wlist` without being an operator: `UUID NAME` lines.
fn trusted(host: &dyn ServerHost) -> Vec<(u128, String)> {
    let Ok(path) = ConfigPath::new(WLIST) else {
        return Vec::new();
    };
    let bytes = host.config_files().read(&path).unwrap_or_default();
    String::from_utf8_lossy(&bytes)
        .lines()
        .filter_map(|line| {
            let (uuid, name) = line.split_once(' ')?;
            Some((u128::from_str_radix(uuid, 16).ok()?, name.trim().to_owned()))
        })
        .collect()
}

fn keep_trusted(host: &dyn ServerHost, list: &[(u128, String)]) -> bool {
    let text: String = list
        .iter()
        .map(|(uuid, name)| format!("{uuid:032x} {name}\n"))
        .collect();
    ConfigPath::new(WLIST)
        .and_then(|path| host.config_files().write(&path, text.as_bytes()))
        .is_ok()
}

pub fn wlist(host: &mut dyn ServerHost, command: &CommandInvocation, social: &Social) {
    match wlist_answer(host, command, social) {
        Ok(line) => {
            let _ = host.commands().feedback_broadcast(Text::literal(line));
        }
        Err(why) => {
            let _ = host.commands().failure(Text::literal(why));
        }
    }
}

fn wlist_answer(
    host: &mut dyn ServerHost,
    command: &CommandInvocation,
    social: &Social,
) -> Result<String, String> {
    if let Some(player) = command.player()
        && player.permission_level(host).unwrap_or(0) < 2
        && !trusted(host).iter().any(|(uuid, _)| *uuid == player.uuid())
    {
        return Err("你没有操作白名单的权限。".into());
    }
    let words: Vec<_> = command.literals.iter().skip(1).map(String::as_str).collect();
    if words.is_empty() {
        let names: Vec<_> = host.server_whitelist().into_iter().map(|p| p.name).collect();
        return Ok(if names.is_empty() {
            "白名单里没有玩家".into()
        } else {
            format!("白名单共有 {} 名玩家：{}", names.len(), names.join(", "))
        });
    }
    let Some(CommandArgumentValue::String(name)) = command.argument("player") else {
        return Err("缺少玩家。".into());
    };
    if !plain_name(name) {
        return Err(format!("{name} 不是有效的玩家名。"));
    }
    match words[..] {
        ["add"] if host.server_online_mode() == Some(true) => {
            let listed = host.server_whitelist();
            if listed.iter().any(|p| p.name.eq_ignore_ascii_case(name)) {
                return Err(format!("{name} 已经在白名单里"));
            }
            let asker = command.player().map(|player| player.uuid());
            social.lookups.lock().unwrap().push((name.clone(), asker));
            Ok(format!("正在查询 {name}……"))
        }
        ["add"] => {            let done = host
                .commands()
                .run_command_with_output(&format!("whitelist add {name}"));
            if done.success {
                Ok(format!("已将 {name} 加入白名单"))
            } else {
                Err(format!("没能将 {name} 加入白名单：{}", done.feedback.join(" ")))
            }
        }
        ["remove"] => {
            let listed = host
                .server_whitelist()
                .into_iter()
                .find(|p| p.name.eq_ignore_ascii_case(name));
            match listed {
                Some(profile) if host.whitelist_remove(profile.uuid) => {
                    Ok(format!("已将 {} 移出白名单", profile.name))
                }
                _ => Err(format!("{name} 不在白名单里")),
            }
        }
        ["permission", what] => {
            let mut list = trusted(host);
            let before = list.len();
            let done = if what == "add" {
                let profile = host
                    .profile_by_name(name)
                    .ok_or_else(|| format!("没有找到玩家 {name}"))?;
                if list.iter().all(|(uuid, _)| *uuid != profile.uuid) {
                    list.push((profile.uuid, profile.name));
                }
                format!("已允许 {name} 操作白名单")
            } else {
                list.retain(|(_, known)| !known.eq_ignore_ascii_case(name));
                format!("已取消 {name} 操作白名单的权限")
            };
            if list.len() == before {
                return Err("没有变化。".into());
            }
            if keep_trusted(host, &list) {
                Ok(done)
            } else {
                Err("没能保存。".into())
            }
        }
        _ => Err("未知的用法。".into()),
    }
}

/// Bots read no greetings.
pub fn greets(host: &dyn ServerHost, player: PlayerRef) -> bool {
    !is_bot(host, player)
}
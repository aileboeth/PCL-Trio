//! Small server rules of the CC9e, each switched with `/trio RULE VALUE` and kept in
//! `config/trio_rules.conf`. All are off until switched on. Written from the documented behaviour of the
//! Carpet additions named here:
//! - `InventoryMending` (Muyno, the owner's own): an orb repairs everything damaged with Mending the
//!   player carries, shulker boxes included, one point at a time and in turn; the rest is experience.
//! - `ExperienceBottleConversion` (Muyno): `/xpbottle POINTS` turns one's own points into bottles at 95 %,
//!   `/xpbottle BOT POINTS` (operators) a bot's at 90 %.
//! - `EndermanOnlyCarryMelonAndPumpkin` (Muyno): endermen leave every other block where it is.
//! - `headHunter` (AMS): a player who dies drops their own head.
//! - `sendPlayerDeathLocation` (AMS): everyone is told where a player died.
//! - `commandGetHeldItemID` (AMS): `/getHeldItemID`.
//! - `commandKillItem` (Ayaka): `/killitem` clears dropped items after a warning.
//! - `commandXpTransfer`, `commandMail` (Org): `/xpTransfer` and `/mail`.
//! - `commandTransfer`, `commandWlist`, `welcomePlayer`, `fastPingFriend` (Gugle): `/transfer` for
//!   everyone, `/wlist`, a greeting and `@NAME` in the chat.
//! - `stopCommandDoubleConfirmation` (TIS): `/stop` twice within a minute.
//! - `defaultLoggers tps` (Carpet): TPS and MSPT below the player list.
//! - `tpsKeeper...` (TPS Keeper): see `keeper.rs`.
//!
//! The recipe of the enchanted golden apple (`data/`) is there whenever the mod is.
mod bottles;
mod deaths;
mod items;
mod keeper;
mod mail;
mod mending;
mod social;
mod tps;
mod xp;

use mod_api::{
    ChoiceArgument, Command, ConfigPath, Flow, Hooks, LivingDeathPostEvent, LivingDestroyBlockEvent, PickupXpEvent,
    PlayerCommandEvent, PlayerItemMendEvent, PlayerLoggedInEvent, PlayerRef, PlayerXpChangeEvent,
    RegisterCommandsEvent, Registrar, RegistrationContext, RunModCommandEvent, ScheduledTaskEvent,
    ServerChatEvent, ServerHost, ServerTickEvent, ServerTickPhase, Text,
    text::{TextClick, TextHover, TextStyle},
};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};

const FILE: &str = "trio_rules.conf";
const SWITCH: &[&str] = &["false", "true"];
const MENDING: usize = 0;
const BOTTLES: usize = 1;
const HEAD: usize = 2;
const DEATH: usize = 3;
const HELD: usize = 4;
const KILL: usize = 5;
const XP: usize = 6;
const MAIL: usize = 7;
const TRANSFER: usize = 8;
const WLIST: usize = 9;
const WELCOME: usize = 10;
const PING: usize = 11;
const STOP: usize = 12;
const LOGGER: usize = 13;
const SKULLS: usize = 14;
const HOSTILE: usize = 15;
const PORTAL: usize = 16;
const ENDERMAN: usize = 17;
/// The rules and their values; the first one is off.
const RULES: [(&str, &[&str]); 18] = [
    ("InventoryMending", SWITCH),
    ("ExperienceBottleConversion", SWITCH),
    ("headHunter", SWITCH),
    (
        "sendPlayerDeathLocation",
        &["false", "all", "realPlayerOnly", "fakePlayerOnly"],
    ),
    ("commandGetHeldItemID", SWITCH),
    ("commandKillItem", SWITCH),
    ("commandXpTransfer", SWITCH),
    ("commandMail", SWITCH),
    ("commandTransfer", SWITCH),
    ("commandWlist", SWITCH),
    ("welcomePlayer", SWITCH),
    ("fastPingFriend", SWITCH),
    ("stopCommandDoubleConfirmation", SWITCH),
    ("defaultLoggers", &["false", "tps"]),
    ("tpsKeeperWitherSkulls", SWITCH),
    ("tpsKeeperHostileMobs", SWITCH),
    ("tpsKeeperStuckPortalMobs", SWITCH),
    ("EndermanOnlyCarryMelonAndPumpkin", SWITCH),
];

#[derive(Default)]
pub struct Mod {
    values: [AtomicUsize; RULES.len()],
    mending: mending::State,
    clearing: items::Clearing,
    mail: mail::Mail,
    social: social::Social,
    tps: tps::Tps,
    /// Server ticks since the start.
    ticks: AtomicU64,
}

impl Mod {
    fn value(&self, rule: usize) -> &'static str {
        RULES[rule].1[self.values[rule].load(Ordering::Relaxed)]
    }
    fn on(&self, rule: usize) -> bool {
        self.values[rule].load(Ordering::Relaxed) != 0
    }
    /// Whether there is such a rule and value; it is set then.
    fn set(&self, name: &str, value: &str) -> Option<usize> {
        let rule = RULES.iter().position(|(rule, _)| *rule == name)?;
        let value = RULES[rule].1.iter().position(|v| *v == value)?;
        self.values[rule].store(value, Ordering::Relaxed);
        Some(rule)
    }
    fn load(&self, host: &dyn ServerHost) {
        let Ok(path) = ConfigPath::new(FILE) else {
            return;
        };
        let Ok(bytes) = host.config_files().read(&path) else {
            return;
        };
        for line in String::from_utf8_lossy(&bytes).lines() {
            if let Some((name, value)) = line.split_once(' ') {
                self.set(name, value.trim());
            }
        }
    }
    fn apply_keeper(&self, host: &mut dyn ServerHost) {
        keeper::apply(host, self.on(SKULLS), self.on(HOSTILE), self.on(PORTAL));
    }
    fn save(&self, host: &dyn ServerHost) -> bool {
        let text: String = (0..RULES.len())
            .map(|rule| format!("{} {}\n", RULES[rule].0, self.value(rule)))
            .collect();
        ConfigPath::new(FILE)
            .and_then(|path| host.config_files().write(&path, text.as_bytes()))
            .is_ok()
    }
}

/// Text that runs `command` when clicked.
fn button(text: &str, command: String) -> Text {
    let mut style = TextStyle::default();
    style.color = Some("green".into());
    style.hover = Some(TextHover::Text(Box::new(Text::literal(command.clone()))));
    style.click = Some(TextClick::RunCommand(command));
    Text::literal(text).with_style(style)
}

/// PCL Trio's bots connect inside the server's process: from this machine, with no address dialled. A
/// real client's handshake always names one.
fn is_bot(host: &dyn ServerHost, player: PlayerRef) -> bool {
    player.address(host).as_deref() == Some("127.0.0.1") && player.connect_address(host).is_none()
}

fn colored(text: impl Into<String>, color: &str) -> Text {
    let mut style = TextStyle::default();
    style.color = Some(color.to_owned());
    Text::literal(text).with_style(style)
}

/// ` [C]`, which copies `what` when clicked.
fn copy_button(what: String) -> Text {
    let mut style = TextStyle::default();
    style.color = Some("green".into());
    style.click = Some(TextClick::CopyToClipboard(what));
    style.hover = Some(TextHover::Text(Box::new(Text::literal("复制到剪切板"))));
    Text::literal(" [C]").with_style(style)
}

#[mod_api::horizon_mod]
impl Hooks for Mod {
    fn register(&self, r: &mut dyn Registrar, _: &RegistrationContext) {
        r.register_command_argument("xp_mode", ChoiceArgument::new(xp::MODES));
    }

    fn register_commands(&self, host: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        self.load(host);
        let commands = &mut event.commands;
        commands.push(Command::op("trio", 2));
        for (rule, values) in RULES {
            for value in values {
                commands.push(Command::op(&format!("trio {rule} {value}"), 2));
            }
        }
        if self.on(BOTTLES) {
            commands.push(Command::new("xpbottle <experience:integer>"));
            commands.push(Command::op(
                "xpbottle <fakePlayer:player> <experience:integer>",
                2,
            ));
        }
        if self.on(HELD) {
            commands.push(Command::new("getHeldItemID"));
        }
        if self.on(KILL) {
            commands.push(Command::new("killitem"));
            commands.push(Command::new("killitem cancel"));
        }
        if self.on(XP) {
            commands.push(Command::new(
                "xpTransfer <from:player> <to:player> <mode:trio_rules:xp_mode> [number:integer]",
            ));
        }
        if self.on(MAIL) {
            commands.push(Command::new("mail send <player:word>"));
            commands.push(Command::new("mail collect [id:integer]"));
            commands.push(Command::new("mail recall [id:integer]"));
            commands.push(Command::op("mail intercept <id:integer>", 2));
            commands.push(Command::new("mail list"));
        }
        if self.on(WLIST) {
            commands.push(Command::new("wlist"));
            commands.push(Command::new("wlist add <player:word>"));
            commands.push(Command::new("wlist remove <player:word>"));
            commands.push(Command::op("wlist permission add <player:word>", 2));
            commands.push(Command::op("wlist permission remove <player:word>", 2));
        }
        if self.on(LOGGER) {
            commands.push(Command::new("log tps"));
        }    }

    fn run_mod_command(
        &self,
        host: &mut dyn ServerHost,
        event: &mut RunModCommandEvent<'_>,
    ) -> Flow {
        let command = event.command;
        let word = |i: usize| command.literals.get(i).map_or("", String::as_str);
        match word(0) {
            "trio" => {}
            "xpbottle" if self.on(BOTTLES) => {
                bottles::run(host, command);
                return Flow::Cancel;
            }
            "getHeldItemID" if self.on(HELD) => {
                items::held_id(host, command);
                return Flow::Cancel;
            }
            "killitem" if self.on(KILL) => {
                if word(1) == "cancel" {
                    self.clearing.cancel(host);
                } else {
                    self.clearing.start(host);
                }
                return Flow::Cancel;
            }
            "xpTransfer" if self.on(XP) => {
                xp::run(host, command);
                return Flow::Cancel;
            }
            "mail" if self.on(MAIL) => {
                self.mail.run(host, command);
                return Flow::Cancel;
            }
            "wlist" if self.on(WLIST) => {
                social::wlist(host, command, &self.social);
                return Flow::Cancel;
            }
            "log" if self.on(LOGGER) => {
                if let Some(player) = command.player() {
                    self.tps.toggle(host, player);
                }
                return Flow::Cancel;
            }
            _ => return Flow::Continue,
        }
        if let Some(rule) = self.set(word(1), word(2)) {
            if rule == KILL && !self.on(KILL) {
                self.clearing.withdraw(host);
            }
            if rule == LOGGER && !self.on(LOGGER) {
                tps::clear_all(host);
            }
            if matches!(rule, SKULLS | HOSTILE | PORTAL) {
                self.apply_keeper(host);
            }            let kept = if self.save(host) {
                ""
            } else {
                "（没能保存，重启后失效）"
            };
            let line = Text::literal(format!("{} = {}{kept}", RULES[rule].0, self.value(rule)));
            let _ = host.commands().feedback_broadcast(line);
            host.commands().refresh_commands();
        } else {
            for rule in 0..RULES.len() {
                let line = Text::literal(format!("{} = {}", RULES[rule].0, self.value(rule)));
                let _ = host.commands().feedback(line);
            }
        }
        Flow::Cancel
    }

    fn pickup_xp(&self, host: &mut dyn ServerHost, event: &mut PickupXpEvent<'_>) -> Flow {
        if self.on(MENDING) && !event.cancelled {
            self.mending.pickup(host, event);
        }
        Flow::Continue
    }

    fn player_item_mend(&self, _: &mut dyn ServerHost, event: &mut PlayerItemMendEvent<'_>) {
        self.mending.vanilla_repair(event);
    }

    fn player_xp_change(
        &self,
        _: &mut dyn ServerHost,
        event: &mut PlayerXpChangeEvent<'_>,
    ) -> Flow {
        self.mending.given(event)
    }

    fn living_destroy_block(
        &self,
        host: &mut dyn ServerHost,
        event: &mut LivingDestroyBlockEvent<'_>,
    ) -> Flow {
        if !self.on(ENDERMAN) || event.kind != "minecraft:enderman" {
            return Flow::Continue;
        }
        let may = ["minecraft:melon", "minecraft:pumpkin"]
            .into_iter()
            .any(|block| host.block_state_id(block) == Some(event.state));
        if may { Flow::Continue } else { Flow::Cancel }
    }

    fn living_death_post(&self, host: &mut dyn ServerHost, event: &mut LivingDeathPostEvent<'_>) {
        if !self.on(HEAD) && !self.on(DEATH) {
            return;
        }
        // Mobs die far more often than players: only the list of players is asked.
        let dead = host
            .players()
            .server_players()
            .into_iter()
            .find(|player| player.entity().id() == event.entity);
        let Some(dead) = dead else {
            return;
        };
        if self.on(HEAD) {
            deaths::drop_head(host, dead);
        }
        let tell = match self.value(DEATH) {
            "all" => true,
            "realPlayerOnly" => !is_bot(host, dead),
            "fakePlayerOnly" => is_bot(host, dead),
            _ => false,
        };
        if tell {
            deaths::tell_location(host, dead);
        }
    }

    fn player_logged_in(&self, host: &mut dyn ServerHost, event: &mut PlayerLoggedInEvent<'_>) {
        if !self.on(WELCOME) && !self.on(MAIL) {
            return;
        }
        let Some(player) = host.player(event.player) else {
            return;
        };
        if !social::greets(host, player) {
            return;
        }
        if self.on(WELCOME) {
            social::welcome(host, player);
        }
        if self.on(MAIL) {
            self.mail.greet(host, player);
        }
    }

    fn server_chat(&self, _: &mut dyn ServerHost, event: &mut ServerChatEvent<'_>) -> Flow {
        if self.on(PING) {
            self.social.chat(event);
        }
        Flow::Continue
    }

    fn player_command(&self, host: &mut dyn ServerHost, event: &mut PlayerCommandEvent<'_>) -> Flow {
        if self.on(STOP)
            && let Flow::Cancel =
                self.social
                    .stop(host, event, self.ticks.load(Ordering::Relaxed))
        {
            return Flow::Cancel;
        }
        if self.on(TRANSFER) {
            return self.social.transfer(host, event);
        }
        Flow::Continue
    }

    fn server_tick(&self, host: &mut dyn ServerHost, event: &mut ServerTickEvent<'_>) {
        if !matches!(event.phase, ServerTickPhase::ServerTickEnd { .. }) {
            return;
        }
        let tick = self.ticks.fetch_add(1, Ordering::Relaxed);
        // Not as the server starts: the world's command storage is read only after that.
        if tick == 0 && (self.on(SKULLS) || self.on(HOSTILE) || self.on(PORTAL)) {
            self.apply_keeper(host);
        }
        self.social.tick(host, tick);
        if tick % 20 == 0 && self.on(LOGGER) {
            self.tps.show(host);
        }
    }

    fn scheduled_task(&self, host: &mut dyn ServerHost, event: &mut ScheduledTaskEvent<'_>) {
        self.clearing.due(host, event.id, event.token);
    }
}
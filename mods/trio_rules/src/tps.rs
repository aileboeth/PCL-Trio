//! `defaultLoggers tps`: the server's TPS and MSPT below the player list, once a second. `/log tps` turns
//! it off and on for oneself.
use crate::{colored, is_bot};
use mod_api::{PlayerRef, ServerHost, Text};
use std::{collections::HashSet, sync::Mutex};

#[derive(Default)]
pub struct Tps {
    /// Who does not want it.
    off: Mutex<HashSet<u128>>,
}

impl Tps {
    pub fn toggle(&self, host: &mut dyn ServerHost, player: PlayerRef) {
        let shown = {
            let mut off = self.off.lock().unwrap();
            let shown = off.remove(&player.uuid());
            if !shown {
                off.insert(player.uuid());
            }
            shown
        };
        if !shown {
            clear(host, player);
        }
        let line = if shown { "已显示 TPS" } else { "已隐藏 TPS" };
        let _ = host.commands().feedback(Text::literal(line));
    }

    pub fn show(&self, host: &mut dyn ServerHost) {
        let times: Vec<u64> = host.tick_times().into_iter().filter(|t| *t > 0).collect();
        if times.is_empty() {
            return;
        }
        let mspt = times.iter().sum::<u64>() as f64 / times.len() as f64 / 1e6;
        let tps = (1000.0 / mspt.max(50.0)).min(20.0);
        // Carpet's scale: half the time of a tick is fine, all of it is the limit.
        let color = match mspt {
            50.0.. => "red",
            40.0.. => "gold",
            25.0.. => "yellow",
            _ => "dark_green",
        };
        let footer = Text::literal("")
            .append(colored("TPS: ", "gray"))
            .append(colored(format!("{tps:.1}"), color))
            .append(colored(" MSPT: ", "gray"))
            .append(colored(format!("{mspt:.1}"), color));
        for player in host.players().server_players() {
            if !self.off.lock().unwrap().contains(&player.uuid()) && !is_bot(host, player) {
                let _ = player.tab_list(host, &Text::literal(""), &footer);
            }
        }
    }
}

fn clear(host: &mut dyn ServerHost, player: PlayerRef) {
    let _ = player.tab_list(host, &Text::literal(""), &Text::literal(""));
}

pub fn clear_all(host: &mut dyn ServerHost) {
    for player in host.players().server_players() {
        clear(host, player);
    }
}
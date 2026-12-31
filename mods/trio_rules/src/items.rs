//! `/getHeldItemID` and `/killitem`.
use crate::{colored, copy_button};
use mod_api::{
    CommandInvocation, ServerHost, TaskId, Text,
    text::{TextClick, TextStyle},
};
use std::sync::Mutex;

/// Ayaka's `killItemAwaitSeconds` as it comes.
const SECONDS: u32 = 5;
/// What a task is for (its token): this one begins the clearing, the higher ones are looks for its result.
const BEGIN: u64 = 0;
const LOOKS: u64 = 100;
/// Where the function (`data/trio_rules/function/killitem.mcfunction`) leaves its count.
const COUNT: &str = "storage trio_rules:killitem count";
pub fn held_id(host: &mut dyn ServerHost, command: &CommandInvocation) {
    let Some(player) = command.player() else {
        let _ = host.commands().failure(Text::literal("只有玩家能用这个命令。"));
        return;
    };
    let slot = player.selected_slot(host).unwrap_or_default();
    let id = player
        .inventory_slots(host)
        .unwrap_or_default()
        .into_iter()
        .find(|(i, _)| *i as usize == slot)
        .map_or_else(
            || "minecraft:air".to_owned(),
            |(_, stack)| stack.item().id(host).to_string(),
        );
    let line = Text::literal("")
        .append(colored(id.clone(), "aqua"))
        .append(copy_button(id));
    let _ = host.commands().feedback(line);
}

/// The announced clearings still waiting.
#[derive(Default)]
pub struct Clearing(Mutex<Vec<TaskId>>);

impl Clearing {
    pub fn start(&self, host: &mut dyn ServerHost) {
        let Ok(task) = host.schedule_task(SECONDS * 20, BEGIN) else {
            let _ = host.commands().failure(Text::literal("没能安排清除。"));
            return;
        };
        self.0.lock().unwrap().push(task);
        let mut cancel = TextStyle::default();
        cancel.color = Some("green".into());
        cancel.click = Some(TextClick::RunCommand("/killitem cancel".into()));
        let line = Text::literal("")
            .append(colored(
                format!("警告：掉落物将在{SECONDS}秒后清除"),
                "gold",
            ))
            .append(Text::literal(" [取消]").with_style(cancel));
        let _ = host.messages().broadcast(line);
    }

    /// Takes back every clearing still waiting; how many there were.
    pub fn withdraw(&self, host: &mut dyn ServerHost) -> usize {
        let tasks = std::mem::take(&mut *self.0.lock().unwrap());
        tasks
            .into_iter()
            .filter(|task| host.cancel_task(*task))
            .count()
    }

    pub fn cancel(&self, host: &mut dyn ServerHost) {
        let line = match self.withdraw(host) {
            0 => "没有任务被取消".to_owned(),
            1 => "取消了一个任务".to_owned(),
            n => format!("取消了{n}个任务"),
        };
        let _ = host.messages().broadcast(Text::literal(line));
    }

    /// A task is due. The game stops a mod whose call takes over 100 ms, the game's own work in it included,
    /// and thousands of items take it longer than that. So the game's timer clears them in a function of its
    /// own, and the mod only fetches the number afterwards.
    pub fn due(&self, host: &mut dyn ServerHost, task: TaskId, token: u64) {
        if token == BEGIN {
            self.0.lock().unwrap().retain(|t| *t != task);
            let set = format!("data modify {COUNT} set value -1");
            let run = "schedule function trio_rules:killitem 1t";
            if !host.commands().run_command(&set) || !host.commands().run_command(run) {
                failed(host);
                return;
            }
        } else {
            let said = host
                .commands()
                .run_command_with_output(&format!("data get {COUNT}"));
            let count = said
                .feedback
                .iter()
                .find_map(|line| line.rsplit(' ').next()?.trim().parse::<i64>().ok());
            match count {
                // Not run yet.
                Some(..0) if token < LOOKS => {}
                Some(0) => {
                    let line = Text::literal("没有可清除的掉落物");
                    let _ = host.messages().broadcast(line);
                    return;
                }
                Some(n @ 1..) => {
                    let line = Text::literal(format!("清除了{n}个掉落物"));
                    let _ = host.messages().broadcast(line);
                    return;
                }
                _ => {
                    failed(host);
                    return;
                }
            }
        }
        if host.schedule_task(1, token + 1).is_err() {
            failed(host);
        }
    }
}

fn failed(host: &mut dyn ServerHost) {
    let _ = host
        .messages()
        .broadcast(Text::literal("没能清除掉落物"));
}
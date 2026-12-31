//! First port test for the CC9e server: Carpet's `explosionNoBlockDamage` rule, written from its
//! documented behaviour ("explosions won't destroy blocks"), with a command to switch it.
use mod_api::{
    Command, CommandArgumentValue, ExplosionDetonateEvent, Flow, Hooks, RegisterCommandsEvent,
    RunModCommandEvent, ServerHost, Text,
};
use std::sync::atomic::{AtomicBool, Ordering};

#[derive(Default)]
pub struct Mod {
    explosion_no_block_damage: AtomicBool,
}

#[mod_api::horizon_mod]
impl Hooks for Mod {
    fn register_commands(&self, _: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        event
            .commands
            .push(Command::op("trio explosionNoBlockDamage <on:boolean>", 2));
    }

    fn run_mod_command(&self, host: &mut dyn ServerHost, event: &mut RunModCommandEvent<'_>) -> Flow {
        if event.command.literals.first().map(String::as_str) != Some("trio") {
            return Flow::Continue;
        }
        if let Some(CommandArgumentValue::Boolean(on)) = event.command.argument("on") {
            self.explosion_no_block_damage.store(*on, Ordering::Relaxed);
            host.commands()
                .feedback(Text::literal(format!("explosionNoBlockDamage = {on}")));
        }
        Flow::Cancel
    }

    fn explosion_detonate(&self, _: &mut dyn ServerHost, event: &mut ExplosionDetonateEvent<'_>) {
        if self.explosion_no_block_damage.load(Ordering::Relaxed) {
            event.blocks.clear();
        }
    }
}
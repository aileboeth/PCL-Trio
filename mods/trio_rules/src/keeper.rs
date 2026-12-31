//! TPS Keeper's three switches that are on at the CC9e: too many wither skulls, too many hostile mobs in a
//! chunk and mobs stuck in a portal. The work is done by the functions in `data/trio_rules/function/keeper`,
//! run by the game's timer every second: looking at thousands of entities from here would take longer than
//! the 100 ms a mod's call may, just when it matters.
use mod_api::ServerHost;

/// Tells the functions what is on, and starts or stops their timer.
pub fn apply(host: &mut dyn ServerHost, skulls: bool, hostile: bool, portal: bool) {
    let mut run = |line: &str| host.commands().run_command(line);
    if !(skulls || hostile || portal) {
        run("schedule clear trio_rules:keeper");
        return;
    }
    run("scoreboard objectives add trio_keeper dummy");
    run(&format!(
        "data modify storage trio_rules:keeper on set value {{skulls:{skulls},hostile:{hostile},portal:{portal}}}"
    ));
    run("schedule function trio_rules:keeper 1t replace");
}
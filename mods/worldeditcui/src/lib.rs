//! WorldEditCUI (https://github.com/EngineHub/WorldEditCUI), ported to Horizon for PCL Trio.
//! Derived from WorldEditCUI, Copyright (c) 2011-2024 WorldEditCUI team and contributors, EPL-2.0.
//!
//! The `worldedit:cui` channel is read and written as plain packets: a payload registered with the mod API is for
//! Horizon servers only, and a Java server's message on it would end the connection.

mod rules;

use mod_api::{
    self, ClientHost, ClientLevelLoadEvent, ClientPacketEvent, ClientPlayerLoggingOutEvent, ClientTickPostEvent, Hooks, Identifier,
    KeyRegistration, Registrar, RegistrationContext, RenderLevelStage, RenderLevelStageEvent, ServerboundPlayPacket, SettingSpec,
    WorldDepth, WorldLine,
};
use rules::Selections;
use std::sync::Mutex;

const ID: &str = "worldeditcui";
const CHANNEL: &str = "worldedit:cui";
/// The protocol's version, `v|4`.
const HELLO: &str = "v|4";
/// `LineStyle.DEFAULT_WIDTH`.
const WIDTH: f32 = 3.0;
/// The view takes lines in batches; one that doesn't fit is left out whole.
const BATCH: usize = 512;
/// `DELAYED_HELO_TICKS`: the hello is said on entering a world and once more after this.
const DELAYED_HELLO: u32 = 10;

#[derive(Default)]
struct State {
    selections: Selections,
    hidden: bool,
    hello: u32,
}

static STATE: Mutex<Option<State>> = Mutex::new(None);

fn with<T>(f: impl FnOnce(&mut State) -> T) -> T {
    f(STATE.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_with(State::default))
}

fn hello(host: &mut dyn ClientHost) {
    let Ok(id) = Identifier::parse("minecraft:custom_payload") else { return };
    // The channel's name with its length in front, then the text as it is. Both are short: one byte of length.
    let mut body = vec![CHANNEL.len() as u8];
    body.extend_from_slice(CHANNEL.as_bytes());
    body.extend_from_slice(HELLO.as_bytes());
    let _ = host.send_packet(ServerboundPlayPacket::new(id, body));
}

#[derive(Default)]
struct WorldEditCui;

#[mod_api::horizon_mod]
impl Hooks for WorldEditCui {
    fn register(&self, r: &mut dyn Registrar, _cx: &RegistrationContext) {
        for key in ["toggle", "clear"] {
            r.register_key_mapping(
                KeyRegistration::new(key, "key.keyboard.unknown").label(&format!("key.worldeditcui.{key}")).category("key.category.worldeditcui.general"),
            );
        }
        let _ = r.register_setting(SettingSpec::toggle("hide_obstructed_lines", "worldeditcui.options.hideObstructedLines", false));
    }

    fn client_level_load(&self, _host: &mut dyn ClientHost, _event: &mut ClientLevelLoadEvent<'_>) {
        with(|s| {
            s.selections.clear();
            s.hello = DELAYED_HELLO + 1;
        });
    }

    fn client_player_logging_out(&self, _host: &mut dyn ClientHost, _event: &mut ClientPlayerLoggingOutEvent) {
        with(|s| *s = State::default());
    }

    fn client_packet(&self, _host: &mut dyn ClientHost, event: &mut ClientPacketEvent<'_>) {
        if let Some(payload) = event.packet.custom_payload.as_ref().filter(|p| p.channel == CHANNEL)
            && let Ok(text) = std::str::from_utf8(&payload.data)
        {
            with(|s| s.selections.message(text));
        }
    }

    fn client_tick_post(&self, host: &mut dyn ClientHost, _event: &mut ClientTickPostEvent) {
        if host.consume_click(ID, "toggle") {
            with(|s| s.hidden = !s.hidden);
        }
        if host.consume_click(ID, "clear") {
            let _ = host.send_chat("//sel");
        }
        let in_game = host.local_player().is_some();
        let now = with(|s| {
            let due = in_game && (s.hello == DELAYED_HELLO + 1 || s.hello == 1);
            if in_game {
                s.hello = s.hello.saturating_sub(1);
            }
            due
        });
        if now {
            hello(host);
        }
    }

    fn render_level_stage(&self, host: &dyn ClientHost, event: &mut RenderLevelStageEvent<'_>) {
        if event.stage != RenderLevelStage::AfterLevel {
            return;
        }
        let camera = event.view.camera;
        let lines = with(|s| if s.hidden || s.selections.is_empty() { Vec::new() } else { s.selections.lines(camera) });
        if lines.is_empty() {
            return;
        }
        let through = host.setting(ID, "hide_obstructed_lines").as_deref() != Some("true");
        for batch in lines.chunks(BATCH) {
            for (depth, wanted) in [(WorldDepth::ThroughWalls, through), (WorldDepth::Tested, true)] {
                if wanted {
                    let drawn: Vec<WorldLine> = batch
                        .iter()
                        .map(|l| {
                            let (front, behind) = rules::shades(l.colour);
                            WorldLine::new(l.from, l.to, if depth == WorldDepth::Tested { front } else { behind }, WIDTH, depth)
                        })
                        .collect();
                    let _ = event.draw.lines(&drawn);
                }
            }
        }
    }
}
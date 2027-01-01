//! Pickup Notifications by Roundaround (https://github.com/Roundaround/mc-fabric-pickup-notifications, MIT),
//! ported to Horizon for PCL Trio. The Java mod needs its own part on the server, which reports each pickup; this
//! port listens to vanilla's pickup packet instead, so it works on every server.

mod rules;
mod settings;

use mod_api::client::hud_layout::{Blend, GuiDraw, PoseOp};
use mod_api::text::TextStyle;
use mod_api::{
    self, ClientHost, ClientPlayerLoggingOutEvent, ClientTakeItemEntityEvent, ClientTickPostEvent, DrawContext, GuiLayer,
    GuiLayerDrawEvent, GuiLayerPlacement, Hooks, ItemRarity, ItemResource, ItemStack, RegisterGuiLayersEvent, Registrar,
    RegistrationContext, SettingChangedEvent, Text,
};
use rules::{Config, Hud, LEFT_PADDING, LINE_HEIGHT, Pickup};
use std::borrow::Cow;
use std::sync::{Mutex, MutexGuard};

pub const ID: &str = "pickupnotifications";
const LAYER: &str = "pickupnotifications:notifications";
/// How long after an orb was taken a gain of experience belongs to it.
const ORB_TICKS: u32 = 10;

enum What {
    Item { stack: ItemStack, icon: ItemStack, name: String, rarity: ItemRarity, named: bool },
    Experience(i32),
}

impl Pickup for What {
    fn can_add(&self, other: &Self) -> bool {
        match (self, other) {
            (What::Item { stack: a, .. }, What::Item { stack: b, .. }) => a.same_item(b) && a.components() == b.components(),
            (What::Experience(_), What::Experience(_)) => true,
            _ => false,
        }
    }

    fn add(&mut self, other: &Self) {
        match (self, other) {
            (What::Item { stack, .. }, What::Item { stack: more, .. }) => {
                let _ = stack.set_count(stack.count().saturating_add(more.count()));
            }
            (What::Experience(amount), What::Experience(more)) => *amount = amount.saturating_add(*more),
            _ => {}
        }
    }
}

#[derive(Default)]
struct State {
    config: Option<Config>,
    hud: Hud<What>,
    /// The share of the tick gone by since the last one.
    partial: f32,
    experience: Option<i32>,
    orb: u32,
    orb_name: String,
}

static STATE: Mutex<Option<State>> = Mutex::new(None);

fn with<T>(f: impl FnOnce(&mut State) -> T) -> T {
    let mut state: MutexGuard<'_, Option<State>> = STATE.lock().unwrap_or_else(|e| e.into_inner());
    f(state.get_or_insert_with(State::default))
}

fn item(host: &dyn ClientHost, mut stack: ItemStack, amount: i32, unique: bool) -> Option<What> {
    let count = u32::try_from(amount).ok().filter(|&n| n > 0)?;
    if !unique {
        stack = ItemStack::new(stack.item(), count)?;
    }
    stack.set_count(count).ok()?;
    let named = stack.components().is_some_and(|c| c.as_nbt().iter().any(|(key, _)| key.to_string_lossy() == "minecraft:custom_name"));
    let mut icon = stack.clone();
    // The Java mod draws the item without its durability bar.
    icon.set_damage(0);
    Some(What::Item { name: host.hover_name(&stack), rarity: ItemResource::of(&stack).rarity(host), named, icon, stack })
}

fn style(color: Option<&str>, italic: bool) -> TextStyle {
    let mut style = TextStyle::default();
    style.color = color.map(str::to_string);
    style.italic = italic.then_some(true);
    style
}

/// `getFormattedDisplayString`.
fn label(what: &What, orb_name: &str, unique: bool) -> (String, Text) {
    match what {
        What::Experience(amount) => {
            let text = format!("{amount}x {orb_name}");
            (text.clone(), Text::literal(text))
        }
        What::Item { stack, name, rarity, named, .. } => {
            let color = match rarity {
                _ if !unique => None,
                ItemRarity::Uncommon => Some("yellow"),
                ItemRarity::Rare => Some("aqua"),
                ItemRarity::Epic => Some("light_purple"),
                _ => None,
            };
            let count = format!("{}x ", stack.count());
            (format!("{count}{name}"), Text::literal(count).append(Text::literal(name.clone()).with_style(style(color, unique && *named))))
        }
    }
}

fn alpha(share: f32) -> u32 {
    ((share.clamp(0.0, 1.0) * 255.0) as u32) << 24
}

fn paint(draw: &mut dyn DrawContext, state: &State, config: &Config) {
    let screen = draw.size();
    let height = LINE_HEIGHT + 1;
    let right = config.icon_right();
    let mut ops = Vec::new();
    let mut icons = Vec::new();
    for (index, row) in state.hud.shown.iter().enumerate() {
        let (plain, text) = label(&row.what, &state.orb_name, config.unique_info);
        let width = 3 * LEFT_PADDING + draw.text_width(&plain).ceil() as i32 + height;
        let [x, y] = rules::place(config, screen, index, width, row.out(state.partial));
        ops.push(GuiDraw::Push(vec![PoseOp::Translate(x, y), PoseOp::Scale(config.scale, config.scale)]));
        if config.background {
            ops.push(GuiDraw::Fill { x0: -1, y0: -1, x1: width, y1: height, color: alpha(config.opacity) });
        }
        let text_x = if right { LEFT_PADDING } else { 2 * LEFT_PADDING + height };
        ops.push(GuiDraw::Text { text, x: text_x, y: 1, color: 0xFFFF_FFFF, shadow: config.shadow });
        let icon_x = if right { (width - LEFT_PADDING - height) as f32 + 0.25 } else { LEFT_PADDING as f32 - 0.5 };
        let pop = row.pop_scale(state.partial);
        let size = height as f32 / 16.0;
        match &row.what {
            What::Experience(amount) => {
                let frame = rules::orb_icon(*amount);
                let t = (row.age as f32 + state.partial) / 2.0;
                let red = ((t.sin() + 1.0) * 0.5 * 255.0) as u32;
                let blue = (((t + std::f32::consts::PI * 4.0 / 3.0).sin() + 1.0) * 0.1 * 255.0) as u32;
                ops.push(GuiDraw::Push(vec![
                    PoseOp::Translate(icon_x, -0.5),
                    PoseOp::Scale(size, size),
                    PoseOp::Translate(8.0, 12.0),
                    PoseOp::Scale(1.0 / pop, (1.0 + pop) / 2.0),
                    PoseOp::Translate(-8.0, -12.0),
                ]));
                ops.push(GuiDraw::Blit {
                    texture: Cow::Borrowed("entity/experience/experience_orb"),
                    blend: Blend::Textured,
                    x: 0,
                    y: 0,
                    w: 16,
                    h: 16,
                    uv: [(frame % 4 * 16) as f32, (frame / 4 * 16) as f32],
                    src: [16, 16],
                    tex: [64, 64],
                    color: 0xFF00_FF00 | red << 16 | blue,
                });
                ops.push(GuiDraw::Pop);
            }
            What::Item { icon, .. } => {
                // Items can only be drawn square here: they grow where the Java mod stretches them.
                let grown = height as f32 * config.scale * (1.0 + (pop - 1.0) * 0.25);
                let half = height as f32 * config.scale / 2.0;
                let centre = [x + icon_x * config.scale + half, y - 0.5 * config.scale + half];
                icons.push((icon, [centre[0] - grown / 2.0, centre[1] - grown / 2.0], grown));
            }
        }
        ops.push(GuiDraw::Pop);
    }
    let _ = draw.gui_paint(&ops);
    for (icon, at, size) in icons {
        draw.item_stack(icon, at, size);
    }
}

#[derive(Default)]
struct PickupNotifications;

#[mod_api::horizon_mod]
impl Hooks for PickupNotifications {
    fn register(&self, r: &mut dyn Registrar, _cx: &RegistrationContext) {
        for spec in settings::specs() {
            let _ = r.register_setting(spec);
        }
    }

    fn register_gui_layers(&self, _context: &RegistrationContext, event: &mut RegisterGuiLayersEvent<'_>) {
        event.layers.push(GuiLayer { id: LAYER.into(), placement: GuiLayerPlacement::Above("minecraft:effects".into()) });
    }

    fn gui_layer_draw(&self, _host: &dyn ClientHost, event: &mut GuiLayerDrawEvent<'_>) {
        if event.layer != LAYER {
            return;
        }
        let draw: &mut dyn DrawContext = &mut *event.draw;
        with(|state| {
            state.partial = (state.partial + draw.game_time_delta_ticks()).min(1.0);
            if let Some(config) = state.config.clone().filter(|c| c.enabled && !state.hud.shown.is_empty()) {
                paint(draw, state, &config);
            }
        });
    }

    fn client_tick_post(&self, host: &mut dyn ClientHost, _event: &mut ClientTickPostEvent) {
        with(|state| {
            state.partial = 0.0;
            if state.config.is_none() {
                state.config = Some(settings::load(host));
            }
            let Some(config) = state.config.clone() else { return };
            let total = host.local_player().and_then(|p| p.experience(host)).map(|x| x.total);
            let gained = total.zip(state.experience).map_or(0, |(now, before)| now - before);
            state.experience = total;
            state.orb = state.orb.saturating_sub(1);
            if !config.enabled {
                return;
            }
            if gained > 0 && state.orb > 0 && config.track_experience {
                state.orb_name = host.translate("subtitles.entity.experience_orb.pickup").unwrap_or_else(|| "Experience gained".into());
                state.hud.add(What::Experience(gained), config.max);
            }
            if !host.is_paused() {
                state.hud.tick(config.max);
            }
        });
    }

    fn client_take_item_entity(&self, host: &mut dyn ClientHost, event: &mut ClientTakeItemEntityEvent) {
        let me = host.local_player().map(|p| p.entity());
        if me.is_none() || event.collector != me {
            return;
        }
        let stack = host.client_item_entity_stack(event.collected);
        let orb = stack.is_none() && event.collected.kind(host).is_some_and(|k| k.id(host) == "minecraft:experience_orb");
        with(|state| {
            let Some(config) = state.config.clone().filter(|c| c.enabled) else { return };
            if orb {
                state.orb = ORB_TICKS;
            } else if let Some(what) = stack.and_then(|stack| item(host, stack, event.amount, config.unique_info)) {
                state.hud.add(what, config.max);
            }
        });
    }

    fn client_player_logging_out(&self, _host: &mut dyn ClientHost, _event: &mut ClientPlayerLoggingOutEvent) {
        with(|state| {
            state.hud.clear();
            state.experience = None;
            state.orb = 0;
        });
    }

    fn setting_changed(&self, host: &mut dyn ClientHost, event: &mut SettingChangedEvent<'_>) {
        if event.mod_id == ID {
            let config = settings::read(host);
            settings::write_file(host, &config);
            with(|state| state.config = Some(config));
        }
    }
}
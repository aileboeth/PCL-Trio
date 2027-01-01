//! The settings page, kept in step with the Java mod's own file, `config/pickupnotifications.toml`.

use crate::ID;
use crate::rules::{Config, IconAlignment, java_value};
use mod_api::{ClientHost, ConfigPath, SettingSpec, SettingValue};

const FILE: &str = "pickupnotifications.toml";
const CORNERS: [&str; 4] = ["top_left", "top_right", "bottom_left", "bottom_right"];
const ICONS: [&str; 4] = ["outside", "inside", "left", "right"];

pub fn specs() -> Vec<SettingSpec> {
    let label = |key: &str| format!("pickupnotifications.{key}.label");
    vec![
        SettingSpec::toggle("mod_enabled", label("modEnabled"), true),
        SettingSpec::toggle("track_experience", label("trackExperience"), true),
        SettingSpec::choice("gui_alignment", label("guiAlignment"), CORNERS.map(|c| format!("pickupnotifications.corner.{c}")), 0),
        SettingSpec::range("gui_offset_x", label("guiOffsetX"), -200.0, 400.0, 1.0, 4.0),
        SettingSpec::range("gui_offset_y", label("guiOffsetY"), -200.0, 400.0, 1.0, 4.0),
        SettingSpec::range("gui_scale", label("guiScale"), 0.1, 3.0, 0.1, 1.0),
        SettingSpec::range("max_notifications", label("maxNotifications"), 1.0, 30.0, 1.0, 4.0),
        SettingSpec::choice("icon_alignment", label("iconAlignment"), ICONS.map(|i| format!("pickupnotifications.iconAlignment.{i}")), 0),
        SettingSpec::toggle("show_unique_info", label("showUniqueInfo"), true),
        SettingSpec::toggle("render_background", label("renderBackground"), true),
        SettingSpec::range("background_opacity", label("backgroundOpacity"), 0.0, 1.0, 0.05, 0.5),
        SettingSpec::toggle("render_shadow", label("renderShadow"), false),
    ]
}

fn value(host: &dyn ClientHost, key: &str) -> SettingValue {
    let spec = specs().into_iter().find(|s| s.key == key).expect("a setting of this mod");
    spec.read(host.setting(ID, key).as_deref())
}

pub fn read(host: &dyn ClientHost) -> Config {
    let on = |key| matches!(value(host, key), SettingValue::Toggle(true));
    let number = |key| if let SettingValue::Range(v) = value(host, key) { v } else { 0.0 };
    let pick = |key| if let SettingValue::Choice(i) = value(host, key) { i } else { 0 };
    let corner = pick("gui_alignment");
    Config {
        enabled: on("mod_enabled"),
        track_experience: on("track_experience"),
        right: corner % 2 == 1,
        bottom: corner >= 2,
        offset: [number("gui_offset_x").round() as i32, number("gui_offset_y").round() as i32],
        scale: number("gui_scale") as f32,
        max: number("max_notifications") as usize,
        icon: [IconAlignment::Outside, IconAlignment::Inside, IconAlignment::Left, IconAlignment::Right][pick("icon_alignment")],
        unique_info: on("show_unique_info"),
        background: on("render_background"),
        opacity: number("background_opacity") as f32,
        shadow: on("render_shadow"),
    }
}

/// The file's values, as far as they are valid, go to the settings page first.
pub fn load(host: &dyn ClientHost) -> Config {
    let text = ConfigPath::new(FILE).ok().and_then(|path| host.config_files().read(&path).ok());
    if let Some(text) = text.map(|bytes| String::from_utf8_lossy(&bytes).into_owned()) {
        let keep = |key: &str, stored: Option<String>| {
            if let Some(stored) = stored
                && let Some(spec) = specs().into_iter().find(|s| s.key == key)
                && let Some(valid) = spec.store(spec.read(Some(&stored)))
            {
                host.set_setting(ID, key, &valid);
            }
        };
        let get = |key| java_value(&text, key).map(str::to_string);
        let index = |key, names: [&str; 4]| java_value(&text, key).and_then(|v| names.iter().position(|n| *n == v)).map(|i| i.to_string());
        for (key, java) in [
            ("mod_enabled", "modEnabled"),
            ("track_experience", "trackExperience"),
            ("gui_scale", "guiScale"),
            ("max_notifications", "maxNotifications"),
            ("show_unique_info", "showUniqueInfo"),
            ("render_background", "renderBackground"),
            ("background_opacity", "backgroundOpacity"),
            ("render_shadow", "renderShadow"),
        ] {
            keep(key, get(java));
        }
        keep("gui_alignment", index("guiAlignment", CORNERS));
        keep("icon_alignment", index("iconAlignment", ICONS));
        if let Some((x, y)) = java_value(&text, "guiOffset").and_then(|v| v.trim_matches(['[', ']']).split_once(',')) {
            keep("gui_offset_x", Some(x.trim().to_string()));
            keep("gui_offset_y", Some(y.trim().to_string()));
        }
    }
    read(host)
}

/// The same file the Java mod writes, so that both can share it.
pub fn write_file(host: &dyn ClientHost, c: &Config) {
    let corner = CORNERS[usize::from(c.right) + 2 * usize::from(c.bottom)];
    let icon = ICONS[match c.icon {
        IconAlignment::Outside => 0,
        IconAlignment::Inside => 1,
        IconAlignment::Left => 2,
        IconAlignment::Right => 3,
    }];
    let text = format!(
        "# Config version is auto-generated\n# DO NOT CHANGE\nconfigVersion = 2\nmodEnabled = {}\ntrackExperience = {}\nguiAlignment = \"{corner}\"\nguiOffset = [{}, {}]\nguiScale = {:?}\nmaxNotifications = {}\niconAlignment = \"{icon}\"\nshowUniqueInfo = {}\nrenderBackground = {}\nbackgroundOpacity = {:?}\nrenderShadow = {}\n",
        c.enabled, c.track_experience, c.offset[0], c.offset[1], c.scale, c.max, c.unique_info, c.background, c.opacity, c.shadow
    );
    if let Ok(path) = ConfigPath::new(FILE) {
        let _ = host.config_files().write(&path, text.as_bytes());
    }
}
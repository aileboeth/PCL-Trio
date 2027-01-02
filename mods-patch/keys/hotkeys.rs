
/// The Horizon input name of a MaLiLib key: `key_name` the other way round.
pub fn input_name(key: &str) -> String {
    if let Some(button) = key.strip_prefix("MOUSE_") {
        let button = match button {
            "BACK" => "4".into(),
            "FORWARD" => "5".into(),
            b => match b.strip_prefix("EXTRA_").and_then(|n| n.parse::<u8>().ok()) {
                Some(n) => (n + 3).to_string(),
                None => b.to_lowercase(),
            },
        };
        return format!("key.mouse.{button}");
    }
    let key = match key {
        "RETURN" => "ENTER",
        "EQUALS" => "EQUAL",
        "GRAVE" => "GRAVE_ACCENT",
        "LEFT_GUI" => "LEFT_WIN",
        "RIGHT_GUI" => "RIGHT_WIN",
        "KP_PLUS" => "KP_ADD",
        "KP_MINUS" => "KP_SUBTRACT",
        "KP_EQUALS" => "KP_EQUAL",
        other => other,
    };
    let key = key.strip_prefix("KP_").map_or_else(|| key.to_string(), |k| format!("KEYPAD_{k}"));
    format!("key.keyboard.{}", key.to_lowercase().replace('_', "."))
}
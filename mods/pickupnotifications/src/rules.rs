//! The rules of `PickupNotificationsHud` and `PickupNotification`, without the game.

pub const SHOW_DURATION: i32 = 120;
pub const DURATION_INCREASE_ON_ADD: i32 = 60;
pub const POP_DURATION: i32 = 5;
pub const ANIM_DURATION: i32 = 6;
pub const ANIM_IN_FINISH_TIME: i32 = SHOW_DURATION - ANIM_DURATION;
pub const LEFT_PADDING: i32 = 1;
/// `Font.lineHeight`.
pub const LINE_HEIGHT: i32 = 9;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum IconAlignment {
    Outside,
    Inside,
    Left,
    Right,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Config {
    pub enabled: bool,
    pub track_experience: bool,
    pub right: bool,
    pub bottom: bool,
    pub offset: [i32; 2],
    pub scale: f32,
    pub max: usize,
    pub icon: IconAlignment,
    pub unique_info: bool,
    pub background: bool,
    pub opacity: f32,
    pub shadow: bool,
}

impl Config {
    /// `isRightAligned`: whether the icon stands right of the text.
    pub fn icon_right(&self) -> bool {
        match self.icon {
            IconAlignment::Right => true,
            IconAlignment::Left => false,
            IconAlignment::Inside => !self.right,
            IconAlignment::Outside => self.right,
        }
    }
}

/// What was picked up; two of the same kind share a row.
pub trait Pickup {
    fn can_add(&self, other: &Self) -> bool;
    fn add(&mut self, other: &Self);
}

pub struct Notification<T> {
    pub what: T,
    pub original_time: i32,
    pub time: i32,
    pub pop: i32,
    pub age: i32,
}

impl<T: Pickup> Notification<T> {
    fn new(what: T) -> Self {
        Self { what, original_time: SHOW_DURATION, time: SHOW_DURATION, pop: 0, age: 0 }
    }

    pub fn expired(&self) -> bool {
        self.time <= 0
    }

    fn attempt_add(&mut self, other: &T) -> bool {
        let fits = !self.expired() && self.what.can_add(other);
        if fits {
            self.what.add(other);
        }
        fits
    }

    /// `getXOffsetPercent`: how far the row is out of the screen, `partial` being the share of the tick gone by.
    pub fn out(&self, partial: f32) -> f32 {
        let time = self.time as f32 - partial;
        let share = |t: f32| (t / ANIM_DURATION as f32).clamp(0.0, 1.0);
        if self.original_time > ANIM_IN_FINISH_TIME {
            share(time.max(0.0) - ANIM_IN_FINISH_TIME as f32).powi(2)
        } else if time < ANIM_DURATION as f32 {
            1.0 - share(time.max(0.0)).powi(2)
        } else {
            0.0
        }
    }

    /// The icon's squeeze: 2 when it was just added to, 1 at rest.
    pub fn pop_scale(&self, partial: f32) -> f32 {
        1.0 + (self.pop as f32 - partial).clamp(0.0, POP_DURATION as f32) / POP_DURATION as f32
    }
}

pub struct Hud<T> {
    pub shown: Vec<Notification<T>>,
    queue: std::collections::VecDeque<Notification<T>>,
}

impl<T> Default for Hud<T> {
    fn default() -> Self {
        Self { shown: Vec::new(), queue: Default::default() }
    }
}

impl<T: Pickup> Hud<T> {
    pub fn clear(&mut self) {
        self.shown.clear();
        self.queue.clear();
    }

    pub fn tick(&mut self, max: usize) {
        for row in &mut self.shown {
            row.time -= 1;
            row.original_time -= 1;
            row.pop -= 1;
            row.age += 1;
        }
        self.shown.retain(|row| !row.expired());
        while self.shown.len() < max
            && let Some(mut row) = self.queue.pop_front()
        {
            row.pop = POP_DURATION;
            self.shown.push(row);
        }
    }

    pub fn add(&mut self, what: T, max: usize) {
        for row in &mut self.shown {
            if row.attempt_add(&what) {
                row.time = (row.time + DURATION_INCREASE_ON_ADD).min(SHOW_DURATION);
                row.pop = POP_DURATION;
                return;
            }
        }
        if self.queue.iter_mut().any(|row| row.attempt_add(&what)) {
            return;
        }
        let mut row = Notification::new(what);
        if self.queue.is_empty() && self.shown.len() < max {
            row.pop = POP_DURATION;
            self.shown.push(row);
        } else {
            self.queue.push_back(row);
        }
    }
}

/// Where a row's top left corner is, for a row `width` wide before scaling.
pub fn place(config: &Config, screen: [f32; 2], index: usize, width: i32, out: f32) -> [f32; 2] {
    let (toward_x, toward_y) = (if config.right { -1.0 } else { 1.0 }, if config.bottom { -1.0 } else { 1.0 });
    let edge = [if config.right { screen[0] } else { 0.0 }, if config.bottom { screen[1] } else { 0.0 }];
    let mut shift = [if config.right { -width as f32 } else { 0.0 }, if config.bottom { -(LINE_HEIGHT + 2) as f32 } else { 0.0 }];
    shift[0] -= width as f32 * out * toward_x;
    shift[1] += (index as i32 * (LINE_HEIGHT + 2)) as f32 * toward_y;
    [
        edge[0] + config.offset[0] as f32 * toward_x + shift[0] * config.scale,
        edge[1] + config.offset[1] as f32 * toward_y + shift[1] * config.scale,
    ]
}

/// `ExperienceOrb.getIcon`.
pub fn orb_icon(amount: i32) -> i32 {
    [3, 7, 17, 37, 73, 149, 307, 617, 1237, 2477].iter().filter(|&&step| amount >= step).count() as i32
}

/// The player's own file of the Java mod, `config/pickupnotifications.toml`: `key = value` lines.
pub fn java_value<'a>(file: &'a str, key: &str) -> Option<&'a str> {
    file.lines().filter_map(|line| line.split_once('=')).find(|(k, _)| k.trim() == key).map(|(_, v)| v.trim().trim_matches('"'))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Debug, PartialEq)]
    struct Item(&'static str, i32);
    impl Pickup for Item {
        fn can_add(&self, other: &Self) -> bool {
            self.0 == other.0
        }
        fn add(&mut self, other: &Self) {
            self.1 += other.1;
        }
    }

    fn config() -> Config {
        Config { enabled: true, track_experience: true, right: false, bottom: false, offset: [4, 4], scale: 1.0, max: 4, icon: IconAlignment::Outside, unique_info: true, background: true, opacity: 0.5, shadow: false }
    }

    #[test]
    fn the_same_item_joins_its_row_and_keeps_it_longer() {
        let mut hud = Hud::default();
        hud.add(Item("dirt", 3), 4);
        for _ in 0..100 {
            hud.tick(4);
        }
        assert_eq!(hud.shown[0].time, 20);
        hud.add(Item("dirt", 5), 4);
        assert_eq!((hud.shown.len(), hud.shown[0].what.1, hud.shown[0].time, hud.shown[0].pop), (1, 8, 80, POP_DURATION));
        hud.add(Item("dirt", 1), 4);
        assert_eq!(hud.shown[0].time, SHOW_DURATION);
    }

    #[test]
    fn more_rows_than_fit_wait_their_turn_and_are_added_to_while_waiting() {
        let mut hud = Hud::default();
        for name in ["a", "b", "c"] {
            hud.add(Item(name, 1), 2);
        }
        hud.add(Item("c", 4), 2);
        assert_eq!(hud.shown.len(), 2);
        for _ in 0..SHOW_DURATION {
            hud.tick(2);
        }
        assert_eq!(hud.shown.iter().map(|r| &r.what).collect::<Vec<_>>(), [&Item("c", 5)]);
        assert_eq!(hud.shown[0].time, SHOW_DURATION);
    }

    #[test]
    fn rows_slide_in_rest_and_slide_out() {
        let mut row = Notification::new(Item("a", 1));
        assert_eq!(row.out(0.0), 1.0);
        row.original_time = ANIM_IN_FINISH_TIME;
        row.time = ANIM_IN_FINISH_TIME;
        assert_eq!(row.out(0.5), 0.0);
        row.time = 0;
        assert_eq!(row.out(0.0), 1.0);
        row.pop = POP_DURATION;
        assert_eq!((row.pop_scale(0.0), row.pop_scale(5.0)), (2.0, 1.0));
    }

    #[test]
    fn corners_and_icons() {
        let mut c = config();
        assert_eq!(place(&c, [400.0, 200.0], 1, 50, 0.0), [4.0, 15.0]);
        assert!(!c.icon_right());
        (c.right, c.bottom) = (true, true);
        assert_eq!(place(&c, [400.0, 200.0], 1, 50, 0.0), [346.0, 174.0]);
        assert!(c.icon_right());
        assert_eq!(place(&c, [400.0, 200.0], 0, 50, 1.0), [396.0, 185.0]);
        assert_eq!((orb_icon(1), orb_icon(3), orb_icon(2477)), (0, 1, 10));
    }

    #[test]
    fn reads_the_java_file() {
        let file = "# Where\nguiAlignment = \"top_right\"\nguiOffset = [4, 4]\nguiScale = 1.0\n";
        assert_eq!(java_value(file, "guiAlignment"), Some("top_right"));
        assert_eq!(java_value(file, "guiScale"), Some("1.0"));
        assert_eq!(java_value(file, "guiOffset"), Some("[4, 4]"));
    }
}
//! `commandMail`: `/mail` sends the held stack to another player, also one who is offline. The parcels lie
//! in the world's own mod data and are written after every change.
use crate::{button, colored, is_bot};
use horizon_core::nbt::{self, JavaString};
use mod_api::{
    CommandArgumentValue, CommandInvocation, Compound, ConfigPath, ItemStack, PlayerRef, ServerHost,
    Tag, Text,
};
use std::sync::Mutex;

const FILE: &str = "mail.nbt";

#[derive(Clone)]
struct Parcel {
    id: i32,
    from: (u128, String),
    to: (u128, String),
    /// The stack as the game would save it, whole: also an item this game does not know stays as it is.
    item: Compound,
}

#[derive(Default)]
struct Box_ {
    loaded: bool,
    /// A file that could not be read is left alone: nothing is sent or written then.
    broken: bool,
    last: i32,
    parcels: Vec<Parcel>,
}

#[derive(Default)]
pub struct Mail(Mutex<Box_>);

fn key(name: &str) -> JavaString {
    JavaString::from(name)
}

fn uuid_tag(uuid: u128) -> Tag {
    Tag::IntArray([96, 64, 32, 0].map(|s| (uuid >> s) as u32 as i32).to_vec())
}

fn read_uuid(tag: Option<&Tag>) -> Option<u128> {
    let Tag::IntArray(ints) = tag? else {
        return None;
    };
    let [a, b, c, d] = ints[..] else {
        return None;
    };
    Some([a, b, c, d].iter().fold(0, |id, n| id << 32 | u128::from(*n as u32)))
}

fn read_text(tag: Option<&Tag>) -> Option<String> {
    let Tag::String(text) = tag? else {
        return None;
    };
    Some(text.to_string_lossy())
}

impl Parcel {
    fn write(&self) -> Tag {
        Tag::Compound(Compound::from([
            (key("id"), Tag::Int(self.id)),
            (key("from"), uuid_tag(self.from.0)),
            (key("from_name"), Tag::String(key(&self.from.1))),
            (key("to"), uuid_tag(self.to.0)),
            (key("to_name"), Tag::String(key(&self.to.1))),
            (key("item"), Tag::Compound(self.item.clone())),
        ]))
    }
    fn read(tag: &Tag) -> Option<Self> {
        let Tag::Compound(c) = tag else {
            return None;
        };
        let (Some(Tag::Int(id)), Some(Tag::Compound(item))) = (c.get(&key("id")), c.get(&key("item")))
        else {
            return None;
        };
        Some(Self {
            id: *id,
            from: (read_uuid(c.get(&key("from")))?, read_text(c.get(&key("from_name")))?),
            to: (read_uuid(c.get(&key("to")))?, read_text(c.get(&key("to_name")))?),
            item: item.clone(),
        })
    }
}

impl Box_ {
    fn load(&mut self, host: &dyn ServerHost) {
        if self.loaded {
            return;
        }
        self.loaded = true;
        let Ok(path) = ConfigPath::new(FILE) else {
            return;
        };
        let files = host.world_data_files();
        if !matches!(files.stat(&path), Ok(Some(_))) {
            return;
        }
        let read = files.read(&path).ok().and_then(|bytes| {
            let (Tag::Compound(root), _) = nbt::read_network(&bytes, nbt::Limits::default()).ok()?
            else {
                return None;
            };
            let Some(Tag::Int(last)) = root.get(&key("last")) else {
                return None;
            };
            let Some(Tag::List(list)) = root.get(&key("parcels")) else {
                return None;
            };
            let parcels = list.iter().map(Parcel::read).collect::<Option<Vec<_>>>()?;
            Some((*last, parcels))
        });
        match read {
            Some((last, parcels)) => (self.last, self.parcels) = (last, parcels),
            None => self.broken = true,
        }
    }
    fn save(&self, host: &dyn ServerHost) -> bool {
        let root = Tag::Compound(Compound::from([
            (key("last"), Tag::Int(self.last)),
            (
                key("parcels"),
                Tag::List(self.parcels.iter().map(Parcel::write).collect()),
            ),
        ]));
        let Ok(bytes) = nbt::write_network(&root, nbt::Limits::default()) else {
            return false;
        };
        ConfigPath::new(FILE)
            .and_then(|path| host.world_data_files().write(&path, &bytes))
            .is_ok()
    }
}

/// `3个[Stone]`, the item with its hover text.
fn item_text(host: &dyn ServerHost, item: &Compound) -> Text {
    let Some(stack) = ItemStack::from_saved_nbt(host, item) else {
        return Text::literal("1个未知物品");
    };
    let name = stack
        .display_name(host)
        .unwrap_or_else(|| Text::literal(stack.item().id(host)));
    Text::literal(format!("{}个", stack.count())).append(name)
}

fn line(parts: impl IntoIterator<Item = Text>) -> Text {
    parts.into_iter().fold(Text::literal(""), Text::append)
}

/// How many of `stack` still fit the bag and the hotbar.
pub fn room(host: &dyn ServerHost, player: PlayerRef, stack: &ItemStack) -> u32 {
    let own = stack
        .components()
        .and_then(|patch| patch.as_nbt().get(&key("minecraft:max_stack_size")).cloned());
    let max = match own {
        Some(Tag::Int(n)) => n.max(1) as u32,
        _ => host.max_stack_size(stack.item()).unwrap_or(64),
    };
    let mut room = 36 * max;
    for (slot, held) in player.inventory_slots(host).unwrap_or_default() {
        if slot < 36 {
            room -= if held.is_stackable_with(stack) {
                held.count().min(max)
            } else {
                max
            };
        }
    }
    room
}

impl Mail {
    pub fn run(&self, host: &mut dyn ServerHost, command: &CommandInvocation) {
        let done = match command.player() {
            Some(me) => self.act(host, command, me),
            None => Err("只有玩家能用这个命令。".into()),
        };
        match done {
            Ok(Some(line)) => {
                let _ = host.commands().feedback(line);
            }
            Ok(None) => {}
            Err(why) => {
                let _ = host.commands().failure(Text::literal(why));
            }
        }
    }

    fn act(
        &self,
        host: &mut dyn ServerHost,
        command: &CommandInvocation,
        me: PlayerRef,
    ) -> Result<Option<Text>, String> {
        let mut mail = self.0.lock().unwrap();
        mail.load(host);
        if mail.broken {
            return Err("快递数据读不出来，先不动它。请看世界文件夹里的 horizon-mod-data/trio_rules/mail.nbt。".into());
        }
        let id = match command.argument("id") {
            Some(CommandArgumentValue::Integer(id)) => Some(*id),
            _ => None,
        };
        match command.literals.get(1).map(String::as_str) {
            Some("send") => send(host, &mut mail, command, me).map(Some),
            Some("collect") => take(host, &mut mail, me, id, Way::Collect).map(Some),
            Some("recall") => take(host, &mut mail, me, id, Way::Recall).map(Some),
            Some("intercept") => take(host, &mut mail, me, id, Way::Intercept).map(Some),
            _ => {
                list(host, &mail, me);
                Ok(None)
            }
        }
    }

    /// What waits for a player who just joined.
    pub fn greet(&self, host: &mut dyn ServerHost, player: PlayerRef) {
        let mut mail = self.0.lock().unwrap();
        mail.load(host);
        let mine: Vec<_> = mail
            .parcels
            .iter()
            .filter(|p| p.to.0 == player.uuid())
            .cloned()
            .collect();
        for parcel in mine.iter().take(5) {
            let text = line([
                Text::literal("你有一件包含"),
                item_text(host, &parcel.item),
                Text::literal("的快递尚未接收，点击"),
                button("[这里]", format!("/mail collect {}", parcel.id)),
                Text::literal("接收"),
            ]);
            let _ = player.tell(host, text);
        }
        if mine.len() > 5 {
            let text = line([
                Text::literal(format!("还有{}件快递，点击", mine.len() - 5)),
                button("[这里]", "/mail list".into()),
                Text::literal("查看"),
            ]);
            let _ = player.tell(host, text);
        }
    }
}

fn send(
    host: &mut dyn ServerHost,
    mail: &mut Box_,
    command: &CommandInvocation,
    me: PlayerRef,
) -> Result<Text, String> {
    let Some(CommandArgumentValue::String(name)) = command.argument("player") else {
        return Err("缺少玩家。".into());
    };
    let to = host
        .profile_by_name(name)
        .ok_or_else(|| format!("没有找到玩家 {name}，对方要先进过一次服务器。"))?;
    let online = host.players().player_by_name(name);
    if to.uuid == me.uuid() || online.is_some_and(|player| is_bot(host, player)) {
        return Err("不能将快递发送给自己和假玩家".into());
    }
    let slot = me.selected_slot(host).unwrap_or_default() as u32;
    let held = me
        .inventory_slots(host)
        .unwrap_or_default()
        .into_iter()
        .find(|(i, _)| *i == slot)
        .map(|(_, stack)| stack)
        .ok_or("发送快递前请将要发送的物品放在手上")?;
    let item = held.to_saved_nbt(host).ok_or("这个物品没法寄送。")?;
    let from = me.name(host).unwrap_or_default();
    me.set_inventory_slot(host, slot, None)
        .map_err(|_| "没能取出手上的物品。".to_owned())?;
    mail.last += 1;
    let id = mail.last;
    mail.parcels.push(Parcel {
        id,
        from: (me.uuid(), from.clone()),
        to: (to.uuid, to.name.clone()),
        item: item.clone(),
    });
    if !mail.save(host) {
        mail.parcels.pop();
        let _ = me.set_inventory_slot(host, slot, Some(held));
        return Err("没能保存快递，物品已放回手上。".into());
    }
    if let Some(player) = online {
        let text = line([
            Text::literal(format!("{from}向你发送了")),
            item_text(host, &item),
            Text::literal("，点击"),
            button("[这里]", format!("/mail collect {id}")),
            Text::literal("接收"),
        ]);
        let _ = player.tell(host, text);
    }
    let mut parts = vec![
        Text::literal(format!("向{}发送了", to.name)),
        item_text(host, &item),
        Text::literal("，点击"),
        button("[这里]", format!("/mail recall {id}")),
        Text::literal("撤回"),
    ];
    if online.is_none() {
        parts.push(colored("（对方不在线，上线后会收到提醒）", "gray"));
    }
    Ok(line(parts))
}

#[derive(Clone, Copy, PartialEq)]
enum Way {
    Collect,
    Recall,
    Intercept,
}

impl Way {
    fn word(self) -> &'static str {
        match self {
            Self::Collect => "接收",
            Self::Recall => "撤回",
            Self::Intercept => "拦截",
        }
    }
    fn may(self, parcel: &Parcel, me: u128) -> bool {
        match self {
            Self::Collect => parcel.to.0 == me,
            Self::Recall => parcel.from.0 == me,
            Self::Intercept => true,
        }
    }
}

/// Gives one parcel, or all of one's own without an id. What does not fit stays in the parcel.
fn take(
    host: &mut dyn ServerHost,
    mail: &mut Box_,
    me: PlayerRef,
    id: Option<i32>,
    way: Way,
) -> Result<Text, String> {
    let word = way.word();
    if let Some(id) = id {
        let parcel = mail
            .parcels
            .iter()
            .find(|p| p.id == id)
            .ok_or_else(|| format!("不存在单号为{id}的快递"))?;
        if !way.may(parcel, me.uuid()) {
            return Err(match way {
                Way::Collect => "你只能接收发送给自己的快递".into(),
                _ => "你只能撤回自己发送的快递".into(),
            });
        }
    }
    let ids: Vec<i32> = mail
        .parcels
        .iter()
        .filter(|p| id.map_or(way.may(p, me.uuid()), |id| p.id == id))
        .map(|p| p.id)
        .collect();
    if ids.is_empty() {
        return Err(format!("没有快递可以{word}"));
    }
    let (mut got, mut stayed) = (0, 0);
    let mut done = Vec::new();
    for id in ids {
        let Some(at) = mail.parcels.iter().position(|p| p.id == id) else {
            continue;
        };
        let Some(stack) = ItemStack::from_saved_nbt(host, &mail.parcels[at].item) else {
            stayed += 1;
            continue;
        };
        let fits = room(host, me, &stack).min(stack.count());
        stayed += stack.count() - fits;
        if fits == 0 {
            continue;
        }
        let mut part = stack.clone();
        if part.set_count(fits).is_err() || me.give_stack(host, part).is_err() {
            stayed += fits;
            continue;
        }
        got += fits;
        if fits == stack.count() {
            done.push(mail.parcels.remove(at));
        } else if let Some(rest) = stack
            .clone()
            .shrink(fits)
            .and_then(|rest| rest.to_saved_nbt(host))
        {
            mail.parcels[at].item = rest;
        }
    }
    if got > 0 && !mail.save(host) {
        let _ = host
            .commands()
            .failure(Text::literal("警告：没能保存快递数据。"));
    }
    let name = me.name(host).unwrap_or_default();
    for parcel in &done {
        let (from, to) = (&parcel.from, &parcel.to);
        let tell = match way {
            Way::Collect => vec![(from.0, format!("{name}接收了一件你发送的快递"))],
            Way::Recall => vec![(to.0, format!("{name}撤回了一件发送给你的快递"))],
            Way::Intercept => vec![
                (from.0, format!("{name}拦截了一件你发送给{}的快递", to.1)),
                (to.0, format!("{name}拦截了一件{}发送给你的快递", from.1)),
            ],
        };
        for (uuid, text) in tell {
            if uuid != me.uuid()
                && let Some(player) = host.player(uuid)
            {
                let _ = player.tell(host, Text::literal(text));
            }
        }
    }
    match (got, stayed) {
        (0, _) => Err(format!("快递未能成功{word}，请检查物品栏是否有充足容量")),
        (_, 0) => Ok(Text::literal(format!("成功{word}了{got}个物品"))),
        _ => Ok(Text::literal(format!(
            "{word}了{got}个物品，但仍有{stayed}个物品未能{word}，请检查物品栏是否有充足容量"
        ))),
    }
}

fn list(host: &mut dyn ServerHost, mail: &Box_, me: PlayerRef) {
    let op = me.permission_level(host).unwrap_or(0) >= 2;
    let shown: Vec<_> = mail
        .parcels
        .iter()
        .filter(|p| op || p.from.0 == me.uuid() || p.to.0 == me.uuid())
        .collect();
    if shown.is_empty() {
        let _ = host.commands().feedback(Text::literal("没有快递被列出"));
        return;
    }
    let head = format!("当前共有{}件快递等待处理：", shown.len());
    let _ = host.commands().feedback(Text::literal(head));
    for p in shown.iter().take(50) {
        let way = if p.to.0 == me.uuid() {
            button("[接收]", format!("/mail collect {}", p.id))
        } else if p.from.0 == me.uuid() {
            button("[撤回]", format!("/mail recall {}", p.id))
        } else {
            button("[拦截]", format!("/mail intercept {}", p.id))
        };
        let text = line([
            Text::literal(format!("单号{} - ", p.id)),
            item_text(host, &p.item),
            Text::literal(format!("（{} -> {}） ", p.from.1, p.to.1)),
            way,
        ]);
        let _ = host.commands().feedback(text);
    }
}
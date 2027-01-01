
/// The connection for `src/java.rs`: the releases it can read, this server's own first.
struct Line<'a, 'g>(&'a Game<'g>);

impl Line<'_, '_> {
    fn ids(&self, version: usize) -> Option<&'static horizon_protocol::adapter::ids::Ids> {
        use horizon_protocol::adapter::ServerVersion;
        match version.checked_sub(1) {
            None => self.0.remote.as_ref()?.session.server_version().ids(),
            Some(i) => ServerVersion::ALL.get(i)?.ids(),
        }
    }
}

impl mod_jade_port::java::Link for Line<'_, '_> {
    fn versions(&self) -> usize {
        horizon_protocol::adapter::ServerVersion::ALL.len() + 1
    }
    fn id(&self, version: usize, kind: mod_jade_port::java::Kind, id: i32) -> Option<i32> {
        use mod_jade_port::java::Kind;
        let Some(ids) = self.ids(version) else { return Some(id) };
        match kind {
            Kind::Block => ids.block,
            Kind::Effect => ids.mob_effect,
            Kind::Fluid => ids.fluid,
        }
        .up(id)
    }
    fn stack(&self, version: usize, bytes: &[u8]) -> Option<(Option<mod_api::ItemStack>, usize)> {
        use horizon_protocol::adapter::ids::{Way, pinned, renumbering};
        use horizon_protocol::buf::{Codec, Reader};
        let mut reader = Reader::new(bytes);
        let stack = {
            let _numbers = match self.ids(version) {
                Some(ids) => renumbering(ids, Way::Up),
                None => pinned(),
            };
            horizon_protocol::item::Slot::read(&mut reader).ok()?
        };
        let stack = self.0.to_stack(&stack).and_then(|s| s.try_into_api().ok());
        Some((stack, reader.position()))
    }
    fn send(&self, channel: &str, data: Vec<u8>) {
        use horizon_protocol::packets::{configuration::CustomPayload, play::Serverbound};
        if let Some(remote) = &self.0.remote {
            remote.session.send(Serverbound::CustomPayload(CustomPayload { channel: channel.to_owned(), data }));
        }
    }
}
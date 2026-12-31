//! The game gives a frame up where the graphics card has no memory left, but the culling buffers
//! that failed to grow in it stay, invalid, and the next frame that uses them crashes the game.
//! `mixin/render.rs` makes them again before the next frame.
use mod_api::Hooks;

#[derive(Default)]
pub struct VideoMemory;

#[mod_api::horizon_mod]
impl Hooks for VideoMemory {}

// The last frame ran out of video memory: its culling buffers may be invalid, so they start small again.
fn trio_reset_culling(game: &mut Game<'_>) {
    if let Some(renderer) = &mut game.renderer
        && renderer.not_drawn().is_some_and(|why| why.as_str() == "given_up")
        && let Some(cull) = &mut renderer.cull
    {
        cull.release(&renderer.device);
    }
}

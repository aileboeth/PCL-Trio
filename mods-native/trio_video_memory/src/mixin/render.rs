/// The last frame ran out of video memory: its culling buffers may be invalid, so they start small again.
fn trio_reset_culling(renderer: &mut Renderer) {
    if renderer.not_drawn == Some(NotDrawn::GivenUp)
        && let Some(cull) = &mut renderer.cull
    {
        cull.release(&renderer.device);
    }
}

use super::*;
use std::sync::OnceLock;

// The two atlas halves face the transcript in RTL and LTR. Keep the texture
// resident so a change of pose is just a change of the clipped rectangle.
pub const WIDTH: f32 = 80.;
pub const LAST_POSE: u8 = 15;

fn atlas(cache: &OnceLock<Arc<RenderImage>>, bytes: &[u8], cx: &App) -> Arc<RenderImage> {
    cache
        .get_or_init(|| {
            Image::from_bytes(ImageFormat::Png, bytes.to_vec())
                .to_image_data(cx.svg_renderer())
                .expect("bundled Pip poses")
        })
        .clone()
}

fn pose(texture: Arc<RenderImage>, frame: u8, width: f32, height: f32) -> Div {
    let col = frame % 4;
    let row = frame / 4 + if i18n::english() { 4 } else { 0 };
    div()
        .relative()
        .flex_none()
        .w(px(width))
        .h(px(height))
        .overflow_hidden()
        .child(
            img(texture)
                .absolute()
                .w(px(width * 4.))
                .h(px(height * 8.))
                .left(px(-width * col as f32))
                .top(px(-height * row as f32)),
        )
}

pub fn portrait(frame: u8, cx: &App) -> Div {
    static PORTRAIT: OnceLock<Arc<RenderImage>> = OnceLock::new();
    let texture = atlas(&PORTRAIT, include_bytes!("../pip/dictation.png"), cx);
    pose(texture, frame, 90., 72.).top(px(3.))
}

// Both sources report RMS scaled by twelve. Ignore room noise and give
// conversational speech most of the available range.
pub fn extension(level: f32) -> f32 {
    ((level - 0.065) / 0.76).clamp(0., 1.).sqrt()
}

pub fn recording(level: f32, cx: &App) -> impl IntoElement {
    static FULL: OnceLock<Arc<RenderImage>> = OnceLock::new();
    let texture = atlas(&FULL, include_bytes!("../pip/recording.png"), cx);
    let target = if cx.reduce_motion() {
        0.
    } else {
        extension(level) * LAST_POSE as f32
    };
    div().flex_none().with_spring(
        "recording-pip",
        SpringAnimation::new(SpringConfig::new(1150., 62., 1.))
            .to(target)
            .with_epsilon(0.35),
        move |d, frame| {
            d.child(pose(
                texture,
                frame.round().clamp(0., LAST_POSE as f32) as u8,
                WIDTH,
                120.,
            ))
        },
    )
}

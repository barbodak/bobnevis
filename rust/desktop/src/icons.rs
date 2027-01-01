use gpui::{Styled, Svg, px, svg};
pub fn icon(key: &str) -> Svg {
    let path = match key {
        "sidebar" => "M5 4H19Q21 4 21 6V18Q21 20 19 20H5Q3 20 3 18V6Q3 4 5 4Z M15 4V20",
        "search" => "M16 16l5 5 M17 10a7 7 0 1 1-14 0a7 7 0 1 1 14 0",
        "close" => "M6 6l12 12 M18 6L6 18",
        "prev" => "M15 5l-7 7 7 7",
        "next" => "M9 5l7 7-7 7",
        "check" => "M4 12l5 5L20 6",
        "trash" => "M3 6h18 M9 6V3h6v3 M5 6l1 15h12l1-15 M10 10v7 M14 10v7",
        "pin" => "M9 3h6l-1 7 4 4v1H6v-1l4-4z M12 15v7",
        "captions" => "M3 5h18v13H3z M6 11h5m2 0h5 M6 14h2m2 0h8",
        "spark" => "M10 4l2 6 6 2-6 2-2 6-2-6-6-2 6-2z M19 2v6 M16 5h6",
        "more" => "M4 12h.6 M12 12h.6 M20 12h.6",
        "plus" => "M5 12h14 M12 5v14",
        "shield" => "M12 2l8 3v6q0 7-8 11Q4 18 4 11V5z M8 11l3 3 5-6",
        "info" => "M12 3a9 9 0 1 1 0 18a9 9 0 1 1 0-18 M12 11v5 M12 7.5v.5",
        "history" => "M12 3a9 9 0 1 1-9 9 9 9 0 0 1 9-9 M12 7v5l3 2",
        "recover" => "M3 9A9 9 0 1 1 4 17 M3 4v5h5 M12 8v4l3 2",
        "mic" => "M9 5a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0Z M5 11v1a7 7 0 0 0 14 0v-1 M12 19v3 M9 22h6",
        "clip" => "M20 11 11 20a6 6 0 0 1-8-8l9-9a4 4 0 1 1 6 6L9 18a2 2 0 0 1-3-3l9-9",
        "speaker" => "M3 9h4l5-5v16l-5-5H3z M16 9q3 3 0 6 M19 6q6 6 0 12",
        "jump" => "M12 4v16 M5 13l7 7 7-7",
        "down" => "M6 9l6 6 6-6",
        "folder" => "M3 6q0-2 2-2h5l3 3h6q2 0 2 2v9q0 2-2 2H5q-2 0-2-2z M4 10h16",
        "voices" => "M11 9a3 3 0 1 1-6 0 3 3 0 0 1 6 0 M2 20q0-5 6-5t6 5H2 M16 12a2.5 2.5 0 1 1 0-5 M17 15q5 0 5 5h-5 M19 6q2 2 0 4 M21 3q4 5 0 10",
        "people" => {
            "M13 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0 M2 20q0-5 7-5t7 5 M17 5q5 3 0 6 M18 15q4 1 4 5"
        }
        "tag" => "M3 3h9l10 10-9 9L3 12Z M8 8h.1",
        "edit" => "M4 16 17 3l4 4L8 20l-5 1Z M14 6l4 4",
        "settings" => {
            "M3 6h4m4 0h10M3 12h10m4 0h4M3 18h4m4 0h10 M11 6a2 2 0 1 1-4 0 2 2 0 0 1 4 0 M17 12a2 2 0 1 1-4 0 2 2 0 0 1 4 0 M11 18a2 2 0 1 1-4 0 2 2 0 0 1 4 0"
        }
        "share" => "M12 15V2 M7 7l5-5 5 5 M7 10H4v11h16V10h-3",
        "export" => "M12 3v12 M6 10l6 6 6-6 M3 16v5h18v-5",
        "copy" => "M9 9h12v12H9z M5 15H3V3h12v2",
        "play" => "M6 4v16l14-8Z",
        "pause" => "M8 5v14 M16 5v14",
        "stop" => "M5 5h14v14H5Z",
        "disk" => "M3 14h18v6H3z M3 14l3-10h12l3 10 M16 17h1",
        _ => "M3 11v3 M7 6v12 M12 2v20 M17 6v12 M21 10v4",
    };
    svg().text_color(gpui::rgb(crate::palette().muted)).size(px(17.)).flex_none().data(format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="{path}" stroke="black" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" fill="none"/></svg>"#).as_bytes())
}

pub fn penguin(size: f32) -> gpui::Img {
    use gpui::{Image, ImageFormat, img};
    use std::sync::{Arc, OnceLock};
    static MASCOT: OnceLock<Arc<Image>> = OnceLock::new();
    img(MASCOT
        .get_or_init(|| {
            Arc::new(Image::from_bytes(
                ImageFormat::Png,
                include_bytes!("../pip/full.png").to_vec(),
            ))
        })
        .clone())
    .size(px(size))
    .flex_none()
}

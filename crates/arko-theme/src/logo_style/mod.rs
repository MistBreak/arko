mod presets;

use crate::winter_icon::{BACK_PATH, FRONT_PATH, SQUIRCLE_PATH, WinterMarkLayer};
use presets::CLASSIC_ALT_STYLES;
pub use presets::CURATED_AND_LIGHT_STYLES;

pub const MAIN_SAIL_PATH: &str =
    "M416 156C640 252 768 436 760 628C632 596 512 596 432 620C448 468 440 300 416 156Z";

pub const JIB_SAIL_PATH: &str =
    "M376 284C264 388 208 516 200 628C264 612 328 604 384 612C368 500 368 388 376 284Z";

const MARK_VIEWBOX: &str = "92.00 104.00 840.00 840.00";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum LogoGroup {
    Curated,
    Light,
    ClassicGlass,
    ClassicPainted,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LogoStyleSpec {
    pub id: &'static str,
    pub name: &'static str,
    pub group: LogoGroup,
    pub plate: [&'static str; 3],
    pub glow_color: &'static str,
    pub glow_opacity: f32,
    pub glow_cx: &'static str,
    pub glow_cy: &'static str,
    pub main_sail: [&'static str; 4],
    pub jib_sail: [&'static str; 4],
    pub back_wave: [&'static str; 3],
    pub front_wave: [&'static str; 3],
    pub sail_stroke: Option<(&'static str, f32, f32)>,
    pub rim_color: &'static str,
    pub rim_opacity: f32,
    pub outer_border_opacity: f32,
    pub shadow_opacity: f32,
    pub grain_opacity: f32,
}

pub fn group_of(id: &str, flat: bool) -> LogoGroup {
    if let Some(found) = CURATED_AND_LIGHT_STYLES.iter().find(|s| s.id == id) {
        return found.group;
    }
    if flat {
        LogoGroup::ClassicPainted
    } else {
        LogoGroup::ClassicGlass
    }
}

pub fn custom_by_id(id: &str) -> Option<LogoStyleSpec> {
    if id.is_empty() || id == "default" {
        return None;
    }
    if let Some(found) = CURATED_AND_LIGHT_STYLES.iter().find(|s| s.id == id) {
        return Some(*found);
    }
    if id == "default-flat" {
        return Some(CLASSIC_ALT_STYLES[0]);
    }
    let (base, painted) = match id.strip_suffix("-flat") {
        Some(stem) => (stem, true),
        None => (id, false),
    };
    let mut spec = *CLASSIC_ALT_STYLES.iter().find(|s| s.id == base)?;
    if painted {
        spec.group = LogoGroup::ClassicPainted;
        spec.grain_opacity = 0.22;
    }
    Some(spec)
}

impl LogoStyleSpec {
    pub fn render_squircle_svg(&self, size: u32) -> String {
        self.render_tile_svg(size, true)
    }

    pub fn render_full_bleed_svg(&self, size: u32) -> String {
        self.render_tile_svg(size, false)
    }

    fn grain_filter_def(&self) -> String {
        if self.grain_opacity <= 0.001 {
            return String::new();
        }
        format!(
            concat!(
                r##"<filter id="ls-grain" x="-4%" y="-4%" width="108%" height="108%" color-interpolation-filters="sRGB">"##,
                r##"<feTurbulence type="fractalNoise" baseFrequency="0.78" numOctaves="3" seed="17" result="n"/>"##,
                r##"<feColorMatrix type="saturate" values="0" in="n" result="m"/>"##,
                r##"<feComponentTransfer in="m" result="g">"##,
                r##"<feFuncR type="linear" slope="0.55" intercept="0.22"/>"##,
                r##"<feFuncG type="linear" slope="0.53" intercept="0.22"/>"##,
                r##"<feFuncB type="linear" slope="0.50" intercept="0.22"/>"##,
                r##"<feFuncA type="linear" slope="{alpha:.3}" intercept="0"/>"##,
                r##"</feComponentTransfer>"##,
                r##"<feBlend mode="soft-light" in="g" in2="SourceGraphic" result="b"/>"##,
                r##"<feComposite in="b" in2="SourceAlpha" operator="in"/>"##,
                r##"</filter>"##,
            ),
            alpha = self.grain_opacity,
        )
    }

    fn sail_stroke_attr(&self) -> String {
        match self.sail_stroke {
            Some((hex, width, opacity)) => {
                format!(r##" stroke="{hex}" stroke-width="{width}" stroke-opacity="{opacity:.3}""##)
            }
            None => String::new(),
        }
    }

    fn mark_gradient_defs(&self) -> String {
        let [m0, m1, m2, m3] = self.main_sail;
        let [j0, j1, j2, j3] = self.jib_sail;
        let [b0, b1, b2] = self.back_wave;
        let [f0, f1, f2] = self.front_wave;
        format!(
            concat!(
                r##"<linearGradient id="ls-main" x1="560" y1="156" x2="420" y2="628" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{m0}"/><stop offset="38%" stop-color="{m1}"/>"##,
                r##"<stop offset="76%" stop-color="{m2}"/><stop offset="100%" stop-color="{m3}"/>"##,
                r##"</linearGradient>"##,
                r##"<linearGradient id="ls-jib" x1="376" y1="284" x2="208" y2="628" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{j0}"/><stop offset="42%" stop-color="{j1}"/>"##,
                r##"<stop offset="80%" stop-color="{j2}"/><stop offset="100%" stop-color="{j3}"/>"##,
                r##"</linearGradient>"##,
                r##"<linearGradient id="ls-back" x1="210" y1="646" x2="520" y2="804" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{b0}"/><stop offset="54%" stop-color="{b1}"/><stop offset="100%" stop-color="{b2}"/>"##,
                r##"</linearGradient>"##,
                r##"<linearGradient id="ls-front" x1="820" y1="636" x2="280" y2="804" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{f0}"/><stop offset="50%" stop-color="{f1}"/><stop offset="100%" stop-color="{f2}"/>"##,
                r##"</linearGradient>"##,
            ),
            m0 = m0,
            m1 = m1,
            m2 = m2,
            m3 = m3,
            j0 = j0,
            j1 = j1,
            j2 = j2,
            j3 = j3,
            b0 = b0,
            b1 = b1,
            b2 = b2,
            f0 = f0,
            f1 = f1,
            f2 = f2,
        )
    }

    fn render_tile_svg(&self, size: u32, squircle: bool) -> String {
        let [p0, p1, p2] = self.plate;
        let grain_def = self.grain_filter_def();
        let grain_open = if self.grain_opacity > 0.001 {
            r##"<g filter="url(#ls-grain)">"##
        } else {
            "<g>"
        };
        let stroke = self.sail_stroke_attr();
        let (clip_def, group_open, rim_body) = if squircle {
            let outer = if self.outer_border_opacity > 0.001 {
                format!(
                    r##"<path d="{sq}" stroke="#0F172A" stroke-opacity="{op:.3}" stroke-width="4" fill="none"/>"##,
                    sq = SQUIRCLE_PATH,
                    op = self.outer_border_opacity,
                )
            } else {
                String::new()
            };
            (
                format!(
                    r##"<clipPath id="ls-clip"><path d="{sq}"/></clipPath>"##,
                    sq = SQUIRCLE_PATH
                ),
                r##"<g clip-path="url(#ls-clip)">"##,
                format!(
                    r##"<path d="{sq}" stroke="{rim}" stroke-opacity="{rop:.3}" stroke-width="12" fill="none"/>{outer}"##,
                    sq = SQUIRCLE_PATH,
                    rim = self.rim_color,
                    rop = self.rim_opacity,
                    outer = outer,
                ),
            )
        } else {
            (String::new(), "<g>", String::new())
        };

        format!(
            concat!(
                r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="{size}" height="{size}" fill="none">"##,
                r##"<defs>{clip_def}"##,
                r##"<linearGradient id="ls-plate" x1="512" y1="0" x2="512" y2="1024" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{p0}"/><stop offset="56%" stop-color="{p1}"/><stop offset="100%" stop-color="{p2}"/>"##,
                r##"</linearGradient>"##,
                r##"<radialGradient id="ls-glow" cx="{gcx}" cy="{gcy}" r="58%">"##,
                r##"<stop offset="0%" stop-color="{gc}" stop-opacity="{gop:.3}"/>"##,
                r##"<stop offset="100%" stop-color="{p1}" stop-opacity="0"/>"##,
                r##"</radialGradient>"##,
                r##"{mark_defs}"##,
                r##"<filter id="ls-sh" x="-14%" y="-14%" width="128%" height="132%">"##,
                r##"<feDropShadow dx="0" dy="11" stdDeviation="13" flood-color="#0B1522" flood-opacity="{sop:.3}"/>"##,
                r##"</filter>"##,
                r##"{grain_def}</defs>"##,
                r##"{group_open}"##,
                r##"<rect width="1024" height="1024" fill="url(#ls-plate)"/>"##,
                r##"<rect width="1024" height="1024" fill="url(#ls-glow)"/>"##,
                r##"<g filter="url(#ls-sh)">{grain_open}"##,
                r##"<path d="{jib}" fill="url(#ls-jib)"{stroke}/>"##,
                r##"<path d="{main}" fill="url(#ls-main)"{stroke}/>"##,
                r##"<path d="{back}" fill="url(#ls-back)"/>"##,
                r##"<path d="{front}" fill="url(#ls-front)"/>"##,
                r##"</g></g>{rim_body}</g></svg>"##,
            ),
            size = size,
            clip_def = clip_def,
            p0 = p0,
            p1 = p1,
            p2 = p2,
            gcx = self.glow_cx,
            gcy = self.glow_cy,
            gc = self.glow_color,
            gop = self.glow_opacity,
            mark_defs = self.mark_gradient_defs(),
            sop = self.shadow_opacity,
            grain_def = grain_def,
            group_open = group_open,
            grain_open = grain_open,
            jib = JIB_SAIL_PATH,
            main = MAIN_SAIL_PATH,
            back = BACK_PATH,
            front = FRONT_PATH,
            stroke = stroke,
            rim_body = rim_body,
        )
    }

    pub fn render_mark_layer_svg(&self, layer: WinterMarkLayer) -> String {
        let grain_def = self.grain_filter_def();
        let grain_open = if self.grain_opacity > 0.001 {
            r##"<g filter="url(#ls-grain)">"##
        } else {
            "<g>"
        };
        let stroke = self.sail_stroke_attr();
        let body = match layer {
            WinterMarkLayer::Sun => format!(
                r##"<path d="{jib}" fill="url(#ls-jib)"{stroke}/><path d="{main}" fill="url(#ls-main)"{stroke}/>"##,
                jib = JIB_SAIL_PATH,
                main = MAIN_SAIL_PATH,
                stroke = stroke,
            ),
            WinterMarkLayer::Back => {
                format!(
                    r##"<path d="{back}" fill="url(#ls-back)"/>"##,
                    back = BACK_PATH
                )
            }
            WinterMarkLayer::Front => format!(
                r##"<path d="{front}" fill="url(#ls-front)"/>"##,
                front = FRONT_PATH
            ),
        };
        format!(
            concat!(
                r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vb}" width="256" height="256" fill="none">"##,
                r##"<defs>{mark_defs}"##,
                r##"<filter id="ls-sh" x="-14%" y="-14%" width="128%" height="132%">"##,
                r##"<feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#0B1522" flood-opacity="{sop:.3}"/>"##,
                r##"</filter>{grain_def}</defs>"##,
                r##"<g filter="url(#ls-sh)">{grain_open}{body}</g></g></svg>"##,
            ),
            vb = MARK_VIEWBOX,
            mark_defs = self.mark_gradient_defs(),
            sop = self.shadow_opacity,
            grain_def = grain_def,
            grain_open = grain_open,
            body = body,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_curated_and_light_style_renders_squircle_and_mark_layers() {
        assert_eq!(
            CURATED_AND_LIGHT_STYLES
                .iter()
                .filter(|s| s.group == LogoGroup::Curated)
                .count(),
            5
        );
        assert_eq!(
            CURATED_AND_LIGHT_STYLES
                .iter()
                .filter(|s| s.group == LogoGroup::Light)
                .count(),
            5
        );
        for spec in &CURATED_AND_LIGHT_STYLES {
            let found = custom_by_id(spec.id).expect("known id");
            assert_eq!(found.name, spec.name);
            let tile = spec.render_squircle_svg(256);
            assert!(tile.starts_with("<svg ") && tile.ends_with("</svg>"));
            for layer in [
                WinterMarkLayer::Sun,
                WinterMarkLayer::Back,
                WinterMarkLayer::Front,
            ] {
                let svg = spec.render_mark_layer_svg(layer);
                assert!(svg.starts_with("<svg ") && svg.ends_with("</svg>"));
            }
        }
        assert!(custom_by_id("default").is_none());
        assert_eq!(
            custom_by_id("midnight-flat").map(|s| s.group),
            Some(LogoGroup::ClassicPainted)
        );
    }
}

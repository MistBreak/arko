use crate::color::{Hsl, RgbaColor};
use crate::profile_theme::ProfileLook;

pub const SQUIRCLE_PATH: &str = "M 395.4 0 L 628.6 0 C 695.1 0 769.5 0 821.3 10.6 C 916.4 28.3 995.7 107.6 1013.4 202.7 C 1024 254.5 1024 328.9 1024 395.4 L 1024 628.6 C 1024 695.1 1024 769.5 1013.4 821.3 C 995.7 916.4 916.4 995.7 821.3 1013.4 C 769.5 1024 695.1 1024 628.6 1024 L 395.4 1024 C 328.9 1024 254.5 1024 202.7 1013.4 C 107.6 995.7 28.3 916.4 10.6 821.3 C 0 769.5 0 695.1 0 628.6 L 0 395.4 C 0 328.9 0 254.5 10.6 202.7 C 28.3 107.6 107.6 28.3 202.7 10.6 C 254.5 0 328.9 0 395.4 0 Z";

pub const BACK_PATH: &str =
    "M144 708C224 636 392 636 560 692L560 804L192 804C160 804 144 780 144 748Z";

pub const FRONT_PATH: &str =
    "M224 804C400 732 624 628 800 636C856 640 880 676 880 740C880 780 856 804 816 804Z";

pub const SUN_PATH: &str = "M416 156C640 252 768 436 760 628C632 596 512 596 432 620C448 468 440 300 416 156ZM376 284C264 388 208 516 200 628C264 612 328 604 384 612C368 500 368 388 376 284Z";

const MARK_VIEWBOX: &str = "92.00 104.00 840.00 840.00";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum WinterMarkLayer {
    Sun,
    Back,
    Front,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct WinterIconThemeKey {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub dark: bool,
}

impl WinterIconThemeKey {
    pub fn from_rgba(color: RgbaColor, dark: bool) -> Self {
        let [r, g, b, _] = color.to_u8();
        Self { r, g, b, dark }
    }

    pub fn accent(self) -> RgbaColor {
        RgbaColor::rgb8(self.r, self.g, self.b)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WinterIconPalette {
    pub dark: bool,
    pub neutral: bool,
    pub plate: [String; 3],
    pub plate_hi: String,
    pub plate_lo: String,
    pub back: [String; 3],
    pub back_mid_rim: String,
    pub front: [String; 4],
    pub front_deep: String,
    pub front_rim_hi: String,
    pub front_rim_mid: String,
    pub back_shadow: String,
    pub front_shadow: String,
    pub sun: [String; 3],
    pub sun_mid_rim: String,
    pub sun_shadow: String,
}

fn wrap_hue(hue: f32) -> f32 {
    hue.rem_euclid(1.0)
}

fn hsl_hex(hue: f32, saturation: f32, lightness: f32) -> String {
    RgbaColor::from_hsl(
        Hsl {
            h: wrap_hue(hue),
            s: saturation.clamp(0.0, 1.0),
            l: lightness.clamp(0.0, 1.0),
        },
        1.0,
    )
    .to_hex_rgb()
}

pub fn theme_seed(look: &ProfileLook<'_>, dark: bool) -> Option<(RgbaColor, bool)> {
    if let Some(theme) = look.theme {
        return Some((theme.resolved(dark).accent(), dark));
    }
    if look.color.spec().is_neutral() {
        return None;
    }
    Some((look.color.spec().swatch, dark))
}

#[derive(Clone, Copy)]
struct TileParts {
    squircle: bool,
    plate: bool,
    marks: bool,
}

impl TileParts {
    const SQUIRCLE: Self = Self {
        squircle: true,
        plate: true,
        marks: true,
    };
    const FULL_BLEED: Self = Self {
        squircle: false,
        plate: true,
        marks: true,
    };
    const PLATE: Self = Self {
        squircle: false,
        plate: true,
        marks: false,
    };
    const MARKS: Self = Self {
        squircle: false,
        plate: false,
        marks: true,
    };
}

impl WinterIconPalette {
    pub fn from_theme(accent: RgbaColor, dark: bool) -> Self {
        let hsl = accent.to_hsl();
        let neutral = hsl.s < 0.06;
        let hue = hsl.h;
        let front_hue = wrap_hue(hue + 0.022);
        let deep_hue = wrap_hue(hue + 0.036);
        let sat = if neutral {
            0.0
        } else {
            hsl.s.clamp(0.20, 0.46)
        };
        let s_plate = if neutral { 0.0 } else { (sat * 0.62).min(0.28) };
        let s_front = if neutral { 0.0 } else { (sat * 0.92).min(0.42) };
        let s_dark_plate = if neutral { 0.0 } else { (sat * 0.68).min(0.32) };
        let s_dark_back = if neutral { 0.0 } else { (sat * 0.58).min(0.30) };
        let s_dark_front = if neutral { 0.0 } else { (sat * 0.84).min(0.40) };

        let (sun, sun_mid_rim, sun_shadow) = match (neutral, dark) {
            (false, false) => (
                [
                    "#F7EBCF".to_owned(),
                    "#E8AE7B".to_owned(),
                    "#B96A54".to_owned(),
                ],
                "#7D3F3D".to_owned(),
                "#4B2428".to_owned(),
            ),
            (false, true) => (
                [
                    "#FCF3DF".to_owned(),
                    "#EDBA87".to_owned(),
                    "#C27358".to_owned(),
                ],
                "#7C3F41".to_owned(),
                "#2B1419".to_owned(),
            ),
            (true, false) => (
                [
                    "#FFFFFF".to_owned(),
                    "#E2E6EC".to_owned(),
                    "#AEB7C2".to_owned(),
                ],
                "#727B86".to_owned(),
                "#424A54".to_owned(),
            ),
            (true, true) => (
                [
                    "#F5F6F8".to_owned(),
                    "#CBD2DC".to_owned(),
                    "#8D97A5".to_owned(),
                ],
                "#5D6570".to_owned(),
                "#1C2026".to_owned(),
            ),
        };

        if dark {
            Self {
                dark: true,
                neutral,
                plate: [
                    hsl_hex(hue, s_dark_plate, 0.14),
                    hsl_hex(hue, s_dark_plate, 0.10),
                    hsl_hex(hue, s_dark_plate, 0.06),
                ],
                plate_hi: hsl_hex(hue, s_dark_plate * 0.55, 0.28),
                plate_lo: hsl_hex(hue, s_dark_plate, 0.04),
                back: [
                    hsl_hex(hue, s_dark_back * 0.62, 0.74),
                    hsl_hex(hue, s_dark_back * 0.84, 0.49),
                    hsl_hex(hue, s_dark_back, 0.26),
                ],
                back_mid_rim: hsl_hex(hue, s_dark_back * 0.75, 0.44),
                front: [
                    hsl_hex(front_hue, s_dark_front * 0.85, 0.54),
                    hsl_hex(front_hue, s_dark_front, 0.36),
                    hsl_hex(deep_hue, s_dark_front * 0.92, 0.23),
                    hsl_hex(deep_hue, s_dark_plate * 0.88, 0.15),
                ],
                front_deep: hsl_hex(deep_hue, (s_dark_front * 1.02).min(0.46), 0.11),
                front_rim_hi: hsl_hex(hue, s_dark_back * 0.50, 0.80),
                front_rim_mid: hsl_hex(hue, s_dark_back * 0.78, 0.50),
                back_shadow: hsl_hex(hue, s_dark_plate, 0.03),
                front_shadow: hsl_hex(hue, s_dark_plate, 0.02),
                sun,
                sun_mid_rim,
                sun_shadow,
            }
        } else {
            Self {
                dark: false,
                neutral,
                plate: [
                    hsl_hex(hue, s_plate * 0.65, 0.90),
                    hsl_hex(hue, s_plate * 0.78, 0.83),
                    hsl_hex(hue, s_plate * 0.88, 0.76),
                ],
                plate_hi: hsl_hex(hue, s_plate * 0.45, 0.97),
                plate_lo: hsl_hex(hue, s_plate, 0.52),
                back: [
                    hsl_hex(hue, s_plate * 0.65, 0.78),
                    hsl_hex(hue, s_plate * 0.88, 0.56),
                    hsl_hex(hue, s_plate, 0.36),
                ],
                back_mid_rim: hsl_hex(hue, s_plate * 0.94, 0.46),
                front: [
                    hsl_hex(front_hue, s_front * 0.82, 0.52),
                    hsl_hex(front_hue, s_front, 0.35),
                    hsl_hex(deep_hue, s_front * 0.96, 0.24),
                    hsl_hex(deep_hue, s_front * 0.92, 0.17),
                ],
                front_deep: hsl_hex(deep_hue, (s_front * 1.04).min(0.48), 0.13),
                front_rim_hi: hsl_hex(hue, s_plate * 0.60, 0.88),
                front_rim_mid: hsl_hex(hue, s_plate * 0.82, 0.58),
                back_shadow: hsl_hex(hue, s_plate * 0.95, 0.24),
                front_shadow: hsl_hex(deep_hue, (s_front * 0.82).min(0.40), 0.15),
                sun,
                sun_mid_rim,
                sun_shadow,
            }
        }
    }

    pub fn render_svg(&self) -> String {
        self.render_svg_with_size(1024)
    }

    pub fn render_svg_with_size(&self, size: u32) -> String {
        self.render_tile(size, TileParts::SQUIRCLE)
    }

    pub fn render_full_bleed_svg(&self, size: u32) -> String {
        self.render_tile(size, TileParts::FULL_BLEED)
    }

    pub fn render_plate_svg(&self, size: u32) -> String {
        self.render_tile(size, TileParts::PLATE)
    }

    pub fn render_marks_svg(&self, size: u32) -> String {
        self.render_tile(size, TileParts::MARKS)
    }

    fn render_tile(&self, size: u32, parts: TileParts) -> String {
        let [p0, p1, p2] = &self.plate;
        let plate_hi = &self.plate_hi;
        let plate_lo = &self.plate_lo;

        let (
            glow_top,
            glow_mid,
            glow_bot,
            rim_top,
            rim_hi,
            rim_mid,
            rim_lo,
            rim_bot,
            bevel_top,
            bevel_bot,
        ) = if self.dark {
            (0.18, 0.04, 0.24, 0.32, 0.16, 0.12, 0.12, 0.24, 0.16, 0.12)
        } else {
            (0.28, 0.06, 0.14, 0.72, 0.38, 0.16, 0.30, 0.58, 0.32, 0.24)
        };

        let back_defs = self.back_defs();
        let front_defs = self.front_defs();
        let sun_defs = self.sun_defs();
        let filter_defs = self.filter_defs(true);
        let plate_body = if parts.plate {
            r##"<rect width="1024" height="1024" fill="url(#plate-bg)"/><rect width="1024" height="1024" fill="url(#plate-glow)"/>"##
        } else {
            ""
        };
        let marks_body = if parts.marks {
            [
                self.sun_elements(),
                self.back_elements(),
                self.front_elements(),
            ]
            .concat()
        } else {
            String::new()
        };
        let (group_open, rim_body) = if parts.squircle {
            (
                r##"<g clip-path="url(#tile-clip)">"##,
                format!(
                    concat!(
                        r##"<path d="{squircle}" stroke="url(#tile-inner-bevel)" stroke-width="18" filter="url(#rim-glow)"/>"##,
                        r##"<path d="{squircle}" stroke="url(#tile-rim-top)" stroke-width="6"/>"##,
                    ),
                    squircle = SQUIRCLE_PATH,
                ),
            )
        } else {
            ("<g>", String::new())
        };

        format!(
            concat!(
                r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="{size}" height="{size}" fill="none">"##,
                r##"<defs>"##,
                r##"<clipPath id="tile-clip"><path d="{squircle}"/></clipPath>"##,
                r##"<linearGradient id="plate-bg" x1="512" y1="0" x2="512" y2="1024" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{p0}"/>"##,
                r##"<stop offset="52%" stop-color="{p1}"/>"##,
                r##"<stop offset="100%" stop-color="{p2}"/>"##,
                r##"</linearGradient>"##,
                r##"<radialGradient id="plate-glow" cx="50%" cy="18%" r="74%">"##,
                r##"<stop offset="0%" stop-color="{plate_hi}" stop-opacity="{glow_top}"/>"##,
                r##"<stop offset="55%" stop-color="{plate_hi}" stop-opacity="{glow_mid}"/>"##,
                r##"<stop offset="100%" stop-color="{plate_lo}" stop-opacity="{glow_bot}"/>"##,
                r##"</radialGradient>"##,
                r##"<linearGradient id="tile-rim-top" x1="220" y1="0" x2="800" y2="1024" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="#FFFFFF" stop-opacity="{rim_top}"/>"##,
                r##"<stop offset="22%" stop-color="#FFFFFF" stop-opacity="{rim_hi}"/>"##,
                r##"<stop offset="52%" stop-color="{plate_lo}" stop-opacity="{rim_mid}"/>"##,
                r##"<stop offset="82%" stop-color="#FFFFFF" stop-opacity="{rim_lo}"/>"##,
                r##"<stop offset="100%" stop-color="#FFFFFF" stop-opacity="{rim_bot}"/>"##,
                r##"</linearGradient>"##,
                r##"<linearGradient id="tile-inner-bevel" x1="512" y1="0" x2="512" y2="1024" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="#FFFFFF" stop-opacity="{bevel_top}"/>"##,
                r##"<stop offset="14%" stop-color="#FFFFFF" stop-opacity="0"/>"##,
                r##"<stop offset="86%" stop-color="{plate_lo}" stop-opacity="0"/>"##,
                r##"<stop offset="100%" stop-color="#FFFFFF" stop-opacity="{bevel_bot}"/>"##,
                r##"</linearGradient>"##,
                r##"{back_defs}{front_defs}{sun_defs}{filter_defs}"##,
                r##"</defs>"##,
                r##"{group_open}{plate_body}{marks_body}{rim_body}"##,
                r##"</g>"##,
                r##"</svg>"##,
            ),
            size = size,
            squircle = SQUIRCLE_PATH,
            p0 = p0,
            p1 = p1,
            p2 = p2,
            plate_hi = plate_hi,
            plate_lo = plate_lo,
            glow_top = glow_top,
            glow_mid = glow_mid,
            glow_bot = glow_bot,
            rim_top = rim_top,
            rim_hi = rim_hi,
            rim_mid = rim_mid,
            rim_lo = rim_lo,
            rim_bot = rim_bot,
            bevel_top = bevel_top,
            bevel_bot = bevel_bot,
            back_defs = back_defs,
            front_defs = front_defs,
            sun_defs = sun_defs,
            filter_defs = filter_defs,
            group_open = group_open,
            plate_body = plate_body,
            marks_body = marks_body,
            rim_body = rim_body,
        )
    }

    pub fn render_mark_layer_svg(&self, layer: WinterMarkLayer) -> String {
        let (layer_defs, layer_body) = match layer {
            WinterMarkLayer::Sun => (self.sun_defs(), self.sun_elements()),
            WinterMarkLayer::Back => (self.back_defs(), self.back_elements()),
            WinterMarkLayer::Front => (self.front_defs(), self.front_elements()),
        };
        let filter_defs = self.filter_defs(false);
        format!(
            concat!(
                r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="{viewbox}" width="256" height="256" fill="none">"##,
                r##"<defs>{layer_defs}{filter_defs}</defs>"##,
                r##"{layer_body}"##,
                r##"</svg>"##,
            ),
            viewbox = MARK_VIEWBOX,
            layer_defs = layer_defs,
            filter_defs = filter_defs,
            layer_body = layer_body,
        )
    }

    fn filter_defs(&self, with_rim_glow: bool) -> String {
        let (back_op, front_op, sun_op) = if self.dark {
            (0.24, 0.32, 0.24)
        } else {
            (0.16, 0.22, 0.18)
        };
        let rim = if with_rim_glow {
            r##"<filter id="rim-glow" x="-6%" y="-6%" width="112%" height="112%"><feGaussianBlur stdDeviation="4"/></filter>"##
        } else {
            ""
        };
        format!(
            concat!(
                r##"<filter id="pastel-grain" x="-4%" y="-4%" width="108%" height="108%" color-interpolation-filters="sRGB">"##,
                r##"<feTurbulence type="fractalNoise" baseFrequency="0.82" numOctaves="3" seed="14" result="noise"/>"##,
                r##"<feColorMatrix type="saturate" values="0" in="noise" result="mono"/>"##,
                r##"<feComponentTransfer in="mono" result="grain">"##,
                r##"<feFuncR type="linear" slope="0.58" intercept="0.21"/>"##,
                r##"<feFuncG type="linear" slope="0.55" intercept="0.21"/>"##,
                r##"<feFuncB type="linear" slope="0.52" intercept="0.21"/>"##,
                r##"<feFuncA type="linear" slope="0.22" intercept="0"/>"##,
                r##"</feComponentTransfer>"##,
                r##"<feBlend mode="soft-light" in="grain" in2="SourceGraphic" result="textured"/>"##,
                r##"<feComposite in="textured" in2="SourceAlpha" operator="in"/>"##,
                r##"</filter>"##,
                r##"<filter id="back-shadow" x="-12%" y="-12%" width="124%" height="132%"><feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="{back_sh}" flood-opacity="{back_op}"/></filter>"##,
                r##"<filter id="front-shadow" x="-12%" y="-12%" width="124%" height="132%"><feDropShadow dx="0" dy="12" stdDeviation="14" flood-color="{front_sh}" flood-opacity="{front_op}"/></filter>"##,
                r##"<filter id="sun-shadow" x="-14%" y="-14%" width="128%" height="134%"><feDropShadow dx="0" dy="10" stdDeviation="13" flood-color="{sun_sh}" flood-opacity="{sun_op}"/></filter>"##,
                r##"{rim}"##,
            ),
            back_sh = self.back_shadow,
            front_sh = self.front_shadow,
            sun_sh = self.sun_shadow,
            back_op = back_op,
            front_op = front_op,
            sun_op = sun_op,
            rim = rim,
        )
    }

    fn back_defs(&self) -> String {
        let [b0, b1, b2] = &self.back;
        format!(
            concat!(
                r##"<linearGradient id="back-glass" x1="176" y1="636" x2="512" y2="808" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{b0}"/>"##,
                r##"<stop offset="52%" stop-color="{b1}"/>"##,
                r##"<stop offset="100%" stop-color="{b2}"/>"##,
                r##"</linearGradient>"##,
            ),
            b0 = b0,
            b1 = b1,
            b2 = b2,
        )
    }

    fn back_elements(&self) -> String {
        format!(
            r##"<g filter="url(#back-shadow)"><g filter="url(#pastel-grain)"><path d="{back}" fill="url(#back-glass)"/></g></g>"##,
            back = BACK_PATH,
        )
    }

    fn front_defs(&self) -> String {
        let [f0, f1, f2, f3] = &self.front;
        let deep = &self.front_deep;
        format!(
            concat!(
                r##"<clipPath id="front-clip"><path d="{front}"/></clipPath>"##,
                r##"<linearGradient id="front-glass" x1="848" y1="632" x2="272" y2="812" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{f0}"/>"##,
                r##"<stop offset="44%" stop-color="{f1}"/>"##,
                r##"<stop offset="78%" stop-color="{f2}"/>"##,
                r##"<stop offset="100%" stop-color="{f3}"/>"##,
                r##"</linearGradient>"##,
                r##"<radialGradient id="front-depth" cx="32%" cy="94%" r="64%">"##,
                r##"<stop offset="0%" stop-color="{deep}" stop-opacity="0.58"/>"##,
                r##"<stop offset="60%" stop-color="{f2}" stop-opacity="0.18"/>"##,
                r##"<stop offset="100%" stop-color="{f3}" stop-opacity="0"/>"##,
                r##"</radialGradient>"##,
            ),
            front = FRONT_PATH,
            f0 = f0,
            f1 = f1,
            f2 = f2,
            f3 = f3,
            deep = deep,
        )
    }

    fn front_elements(&self) -> String {
        format!(
            concat!(
                r##"<g filter="url(#front-shadow)"><g filter="url(#pastel-grain)">"##,
                r##"<path d="{front}" fill="url(#front-glass)"/>"##,
                r##"<g clip-path="url(#front-clip)"><path d="{front}" fill="url(#front-depth)"/></g>"##,
                r##"</g></g>"##,
            ),
            front = FRONT_PATH,
        )
    }

    fn sun_defs(&self) -> String {
        let [s0, s1, s2] = &self.sun;
        let mid = &self.sun_mid_rim;
        format!(
            concat!(
                r##"<clipPath id="sun-clip"><path d="{sun}"/></clipPath>"##,
                r##"<linearGradient id="sun-glass" x1="536" y1="162" x2="252" y2="628" gradientUnits="userSpaceOnUse">"##,
                r##"<stop offset="0%" stop-color="{s0}"/>"##,
                r##"<stop offset="38%" stop-color="{s1}"/>"##,
                r##"<stop offset="76%" stop-color="{s2}"/>"##,
                r##"<stop offset="100%" stop-color="{mid}"/>"##,
                r##"</linearGradient>"##,
                r##"<radialGradient id="sun-bloom" cx="62%" cy="24%" r="58%">"##,
                r##"<stop offset="0%" stop-color="{s0}" stop-opacity="0.72"/>"##,
                r##"<stop offset="56%" stop-color="{s1}" stop-opacity="0.18"/>"##,
                r##"<stop offset="100%" stop-color="{s2}" stop-opacity="0"/>"##,
                r##"</radialGradient>"##,
            ),
            sun = SUN_PATH,
            s0 = s0,
            s1 = s1,
            s2 = s2,
            mid = mid,
        )
    }

    fn sun_elements(&self) -> String {
        format!(
            concat!(
                r##"<g filter="url(#sun-shadow)"><g filter="url(#pastel-grain)">"##,
                r##"<path d="{sun}" fill="url(#sun-glass)"/>"##,
                r##"<g clip-path="url(#sun-clip)"><path d="{sun}" fill="url(#sun-bloom)"/></g>"##,
                r##"</g></g>"##,
            ),
            sun = SUN_PATH,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ProfileColor, ProfileTheme};

    #[test]
    fn chromatic_and_neutral_themes_produce_distinct_palettes_and_valid_svg() {
        let green = WinterIconPalette::from_theme(ProfileColor::Green.spec().swatch, false);
        let plum = WinterIconPalette::from_theme(ProfileColor::Plum.spec().swatch, false);
        let neutral = WinterIconPalette::from_theme(ProfileColor::Neutral.spec().swatch, false);
        let dark = WinterIconPalette::from_theme(ProfileColor::Green.spec().swatch, true);

        assert!(!green.neutral);
        assert!(!plum.neutral);
        assert!(neutral.neutral);
        assert_ne!(green.plate, plum.plate);
        assert_ne!(green.front, plum.front);
        assert_eq!(green.sun[0], "#F7EBCF");
        assert_eq!(neutral.sun[0], "#FFFFFF");

        let light_plate = RgbaColor::parse(&green.plate[1]).unwrap().luminance();
        let dark_plate = RgbaColor::parse(&dark.plate[1]).unwrap().luminance();
        assert!(dark_plate < light_plate);

        let svg = green.render_svg();
        assert!(svg.starts_with("<svg "));
        assert!(svg.ends_with("</svg>"));
        assert!(svg.contains(SQUIRCLE_PATH));
        assert!(svg.contains(BACK_PATH));
        assert!(svg.contains(FRONT_PATH));
        assert!(svg.contains(SUN_PATH));
        assert!(svg.contains("back-glass"));
        assert!(svg.contains("front-glass"));
        assert!(svg.contains("sun-glass"));
        assert!(!svg.contains("ridge-caustic"));
        assert!(!svg.contains("sun-plate-caustic"));
    }

    #[test]
    fn mark_layer_svgs_align_to_ntp_bounds_for_all_three_layers() {
        let palette = WinterIconPalette::from_theme(ProfileColor::Blue.spec().swatch, false);
        let sun = palette.render_mark_layer_svg(WinterMarkLayer::Sun);
        let back = palette.render_mark_layer_svg(WinterMarkLayer::Back);
        let front = palette.render_mark_layer_svg(WinterMarkLayer::Front);

        for svg in [&sun, &back, &front] {
            assert!(svg.starts_with("<svg "));
            assert!(svg.ends_with("</svg>"));
            assert!(svg.contains(MARK_VIEWBOX));
            assert!(!svg.contains("tile-clip"));
        }
        assert!(sun.contains(SUN_PATH) && !sun.contains(FRONT_PATH));
        assert!(back.contains(BACK_PATH) && !back.contains(SUN_PATH));
        assert!(front.contains(FRONT_PATH) && !front.contains(SUN_PATH));
    }

    #[test]
    fn profile_look_seed_respects_neutral_preset_and_custom_themes() {
        let neutral_look = ProfileLook {
            color: ProfileColor::Neutral,
            theme: None,
        };
        assert_eq!(theme_seed(&neutral_look, false), None);

        let green_look = ProfileLook {
            color: ProfileColor::Green,
            theme: None,
        };
        assert_eq!(
            theme_seed(&green_look, false),
            Some((ProfileColor::Green.spec().swatch, false))
        );

        let custom = ProfileTheme::starting(ProfileColor::Orange.spec().swatch);
        let custom_look = ProfileLook {
            color: ProfileColor::Neutral,
            theme: Some(&custom),
        };
        assert_eq!(
            theme_seed(&custom_look, true),
            Some((custom.resolved(true).accent(), true))
        );
    }

    #[test]
    fn resvg_rasterizes_pastel_sail_and_waves_tile_and_layers() {
        let palette = WinterIconPalette::from_theme(ProfileColor::Green.spec().swatch, false);
        let svg = palette.render_svg();
        let tree = usvg::Tree::from_str(&svg, &usvg::Options::default()).unwrap();
        let mut pixmap = resvg::tiny_skia::Pixmap::new(128, 128).unwrap();
        let scale = 128.0 / tree.size().width();
        resvg::render(
            &tree,
            resvg::tiny_skia::Transform::from_scale(scale, scale),
            &mut pixmap.as_mut(),
        );
        let raw = pixmap.data();
        let px = |x: usize, y: usize| -> [u8; 4] {
            let idx = (y * 128 + x) * 4;
            [raw[idx], raw[idx + 1], raw[idx + 2], raw[idx + 3]]
        };
        assert_eq!(px(0, 0)[3], 0);
        assert_eq!(px(127, 0)[3], 0);
        assert_eq!(px(0, 127)[3], 0);
        assert_eq!(px(127, 127)[3], 0);
        assert!(px(64, 64)[3] > 240);

        let top_plate = px(24, 24);
        let front_body = px(92, 92);
        let sun_center = px(64, 31);
        assert_ne!(top_plate, front_body);
        assert_ne!(sun_center, top_plate);
        assert!(sun_center[0] > sun_center[2]);

        for layer in [
            WinterMarkLayer::Sun,
            WinterMarkLayer::Back,
            WinterMarkLayer::Front,
        ] {
            let layer_svg = palette.render_mark_layer_svg(layer);
            let ltree = usvg::Tree::from_str(&layer_svg, &usvg::Options::default()).unwrap();
            let mut lpix = resvg::tiny_skia::Pixmap::new(128, 128).unwrap();
            let lscale = 128.0 / ltree.size().width();
            resvg::render(
                &ltree,
                resvg::tiny_skia::Transform::from_scale(lscale, lscale),
                &mut lpix.as_mut(),
            );
            let opaque = lpix
                .data()
                .as_chunks::<4>()
                .0
                .iter()
                .filter(|p| p[3] > 200)
                .count();
            let soft = lpix
                .data()
                .as_chunks::<4>()
                .0
                .iter()
                .filter(|p| (4..120).contains(&p[3]))
                .count();
            assert!(opaque > 500);
            assert!(soft > 50);
        }
    }
}

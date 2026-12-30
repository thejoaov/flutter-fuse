//! dart:ui text over SkParagraph, the layout engine Flutter itself uses.
//! Follows engine lib/ui/text and txt/src/skia so that metrics are identical.
use crate::{
    dart::*,
    paint::paint,
};
use skia_safe::{
    Canvas, Color, Color4f, FontArguments, FontMgr, FontStyle, FourByteTag, Paint, Point, TileMode,
    font_arguments::{VariationPosition, variation_position::Coordinate},
    font_style::{Slant, Weight, Width},
    textlayout::{self as sk, FontCollection, TypefaceFontProvider},
};
use std::collections::{BTreeMap, HashSet};

/// Like flutter_tester --use-test-fonts: a family nobody loaded is FlutterTest.
struct Fonts {
    collection: FontCollection,
    manager: FontMgr,
    loaded: TypefaceFontProvider,
    names: HashSet<String>,
}
static mut FONTS: Option<Fonts> = None;

fn fonts() -> &'static mut Fonts {
    unsafe { (*&raw mut FONTS).get_or_insert_with(Fonts::new) }
}
impl Fonts {
    fn new() -> Self {
        unicode();
        // The rasterizer Flutter uses on each system.
        #[cfg(not(any(target_os = "macos", windows)))]
        let manager = FontMgr::custom_empty().expect("font manager");
        #[cfg(any(target_os = "macos", windows))]
        let manager = FontMgr::new(); // Core Text, DirectWrite
        let mut test = TypefaceFontProvider::new();
        for (name, bytes) in [
            ("FlutterTest", &include_bytes!("../fonts/FlutterTest.ttf")[..]),
            ("Ahem", include_bytes!("../fonts/Ahem.ttf")),
            ("Cough", include_bytes!("../fonts/Cough.ttf")),
        ] {
            test.register_typeface(manager.new_from_bytes(bytes, None).unwrap(), Some(name));
        }
        let loaded = TypefaceFontProvider::new();
        let mut collection = FontCollection::new();
        collection.set_test_font_manager(Some(test.into()));
        collection.set_dynamic_font_manager(Some(loaded.clone().into()));
        collection.disable_font_fallback();
        Self { collection, manager, loaded, names: HashSet::new() }
    }
    fn families(&self, wanted: &[String]) -> Vec<String> {
        let one = |f: &String| {
            let key = f.to_lowercase();
            if self.names.contains(&key) {
                key
            } else if f == "Ahem" || f == "Cough" {
                f.clone()
            } else {
                "FlutterTest".into()
            }
        };
        if wanted.is_empty() { vec!["FlutterTest".into()] } else { wanted.iter().map(one).collect() }
    }
}
#[unsafe(export_name = "FontCollection::LoadFontFromList")]
extern "C" fn load_font(list: H, callback: H, family: H) {
    let bytes: Vec<u8> = data(list).unwrap_or_default();
    let f = fonts();
    if let Some(face) = f.manager.new_from_bytes(&bytes, None) {
        let family = string(family);
        let name = if family.is_empty() { face.family_name() } else { family }.to_lowercase();
        f.loaded.register_typeface(face, Some(name.as_str()));
        f.names.insert(name);
    }
    f.collection.clear_caches();
    check(call(callback, &[unsafe { Dart_NewInteger(0) }]));
}

/// Word and line breaks come from Unicode data. Uses the SDK's own file, when
/// the runner names it, in place of the one built into Skia.
fn unicode() {
    unsafe extern "C" {
        // Only there does ICU add its version, which comes with this Skia.
        #[cfg_attr(windows, link_name = "udata_setCommonData_78")]
        fn udata_setCommonData(data: *const u8, status: *mut i32);
    }
    let Some(path) = std::env::var_os("FUSE_ICU") else { return };
    // ICU keeps the pointer and expects aligned data.
    let bytes = std::fs::read(&path).expect("FUSE_ICU");
    let words = vec![0u128; bytes.len().div_ceil(16)].leak();
    let mut status = 0;
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), words.as_mut_ptr().cast(), bytes.len());
        udata_setCommonData(words.as_mut_ptr().cast(), &mut status);
    }
    // A warning (negative) means that ICU kept other data it already had.
    if status != 0 {
        eprintln!("FUSE_UI_ERROR ICU data rejected: {status}");
        std::process::exit(75);
    }
}

fn style(weight: i32, italic: bool) -> FontStyle {
    let slant = if italic { Slant::Italic } else { Slant::Upright };
    FontStyle::new(Weight::from(weight), Width::NORMAL, slant)
}
fn tag(t: &[u8; 4]) -> FourByteTag {
    FourByteTag::from_chars(t[0] as char, t[1] as char, t[2] as char, t[3] as char)
}

#[derive(Clone)]
struct Style {
    color: u32,
    decoration: i32,
    decoration_color: u32,
    decoration_style: i32,
    thickness: f64,
    weight: i32,
    italic: bool,
    half_leading: bool,
    families: Vec<String>,
    size: f64,
    letter: f64,
    word: f64,
    height: f64,
    height_override: bool,
    locale: String,
    background: Option<Paint>,
    foreground: Option<Paint>,
    shadows: Vec<sk::TextShadow>,
    features: BTreeMap<[u8; 4], i32>,
    variations: BTreeMap<[u8; 4], f32>,
}
impl Style {
    fn skia(&self) -> sk::TextStyle {
        let mut t = sk::TextStyle::new();
        t.set_color(Color::new(self.color));
        t.set_decoration_type(sk::TextDecoration::from_bits_truncate(self.decoration as _));
        t.set_decoration_color(Color::new(self.decoration_color));
        use sk::TextDecorationStyle::*;
        t.set_decoration_style([Solid, Double, Dotted, Dashed, Wavy][self.decoration_style as usize]);
        t.set_decoration_thickness_multiplier(self.thickness as f32);
        t.set_font_style(style(self.weight, self.italic));
        t.set_text_baseline(sk::TextBaseline::Alphabetic);
        t.set_font_families(&fonts().families(&self.families));
        t.set_font_size(self.size as f32);
        t.set_letter_spacing(self.letter as f32);
        t.set_word_spacing(self.word as f32);
        t.set_height(self.height as f32);
        t.set_height_override(self.height_override);
        t.set_half_leading(self.half_leading);
        t.set_locale(&self.locale);
        if let Some(p) = &self.background {
            t.set_background_paint(p);
        }
        let plain = Paint::new(Color4f::from(Color::new(self.color)), None);
        t.set_foreground_paint(self.foreground.as_ref().unwrap_or(&plain));
        t.reset_font_features();
        for (k, v) in &self.features {
            t.add_font_feature(String::from_utf8_lossy(k), *v);
        }
        let mut axes: Vec<_> =
            self.variations.iter().map(|(k, v)| Coordinate { axis: tag(k), value: *v }).collect();
        if !self.variations.contains_key(b"wght") {
            axes.push(Coordinate { axis: tag(b"wght"), value: self.weight as f32 });
        }
        t.set_font_arguments(&arguments(&axes));
        t.reset_shadows();
        for s in &self.shadows {
            t.add_shadow(*s);
        }
        t
    }
}
fn arguments(axes: &[Coordinate]) -> FontArguments<'_, '_> {
    FontArguments::new().set_variation_design_position(VariationPosition { coordinates: axes })
}

struct Builder {
    skia: Option<sk::ParagraphBuilder>,
    base: Style,
    stack: Vec<Style>,
}

fn strut(h: H, families: &[String]) -> Option<sk::StrutStyle> {
    let d: Vec<u32> = data(h)?;
    let mask = *d.first()?;
    let mut rest = d[1..].iter().copied();
    let mut next = |bit: u32| (mask & 1 << bit != 0).then(|| rest.next().unwrap());
    let (weight, italic) = (next(0).unwrap_or(400), next(1).unwrap_or(0));
    let (size, height, leading) = (next(4), next(5), next(6));
    let f = |v: Option<u32>, default| v.map_or(default, f32::from_bits);
    let mut s = sk::StrutStyle::new();
    s.set_font_style(style(weight as i32, italic != 0));
    s.set_font_size(f(size, 14.0));
    s.set_height(f(height, 1.0));
    s.set_height_override(height.is_some());
    s.set_half_leading(mask & 1 << 3 != 0);
    let families = if mask & 1 << 2 != 0 { families } else { &[String::new()] };
    s.set_font_families(&fonts().families(families));
    s.set_leading(f(leading, -1.0));
    s.set_force_strut_height(mask & 1 << 7 != 0);
    s.set_strut_enabled(true);
    Some(s)
}

#[unsafe(export_name = "ParagraphBuilder::Create")]
#[allow(clippy::too_many_arguments)]
extern "C" fn builder(w: H, encoded: H, strut_data: H, family: H, strut_families: H, size: f64, height: f64, ellipsis: H, locale: H) {
    let e: Vec<i32> = data(encoded).unwrap();
    let on = |bit: i32| e[0] & 1 << bit != 0;
    let base = Style {
        color: 0xFFFF_FFFF,
        decoration: 0,
        decoration_color: 0,
        decoration_style: 0,
        thickness: 1.0,
        weight: if on(3) { e[3] } else { 400 },
        italic: on(4) && e[4] != 0,
        half_leading: false,
        families: vec![if on(7) { string(family) } else { String::new() }],
        size: if on(8) { size } else { 14.0 },
        letter: 0.0,
        word: 0.0,
        height: if on(9) { height } else { 1.0 },
        height_override: on(9),
        locale: if on(12) { string(locale) } else { String::new() },
        background: None,
        foreground: None,
        shadows: vec![],
        features: BTreeMap::new(),
        variations: BTreeMap::new(),
    };
    let mut t = sk::TextStyle::new();
    t.set_foreground_paint(&Paint::new(Color4f::from(t.color()), None));
    t.set_font_style(style(base.weight, base.italic));
    t.set_font_size(base.size as f32);
    t.set_height(base.height as f32);
    t.set_height_override(base.height_override);
    t.set_font_families(&fonts().families(&base.families));
    t.set_locale(&base.locale);
    t.set_font_arguments(&arguments(&[Coordinate { axis: tag(b"wght"), value: base.weight as f32 }]));

    let mut p = sk::ParagraphStyle::new();
    p.set_text_style(&t);
    if on(10) {
        let families: Vec<String> = items(strut_families).into_iter().map(string).collect();
        if let Some(s) = strut(strut_data, &families) {
            p.set_strut_style(s);
        }
    }
    use sk::TextAlign::*;
    p.set_text_align(if on(1) { [Left, Right, Center, Justify, Start, End][e[1] as usize] } else { Start });
    p.set_text_direction(if on(2) && e[2] == 0 { sk::TextDirection::RTL } else { sk::TextDirection::LTR });
    p.set_max_lines(on(5).then(|| e[5] as usize));
    if on(11) {
        p.set_ellipsis(utf16(ellipsis).unwrap_or_default());
    }
    use sk::TextHeightBehavior as B;
    let behavior = if on(6) { e[6] } else { 0 };
    p.set_text_height_behavior([B::All, B::DisableFirstAscent, B::DisableLastDescent, B::DisableAll][behavior as usize]);
    p.turn_hinting_off();
    p.set_replace_tab_characters(true);
    p.set_apply_rounding_hack(false);
    p.set_render_soft_hyphens(!on(13) || e[7] == 0);
    let skia = sk::ParagraphBuilder::new(&p, fonts().collection.clone());
    // Flutter keeps negative sizes out of the inherited style only.
    let base = Style { size: if base.size >= 0.0 { base.size } else { 14.0 }, ..base };
    attach(w, Builder { skia: Some(skia), base, stack: vec![] });
}

#[unsafe(export_name = "ParagraphBuilder::pushStyle")]
#[allow(clippy::too_many_arguments)]
extern "C" fn push(b: &mut Builder, encoded: H, families: H, size: f64, letter: f64, word: f64, height: f64, thickness: f64, locale: H, bg_objects: H, bg: H, fg_objects: H, fg: H, shadows: H, features: H, variations: H) {
    let e: Vec<i32> = data(encoded).unwrap();
    let on = |bit: i32| e[0] & 1 << bit != 0;
    let mut s = b.stack.last().unwrap_or(&b.base).clone();
    s.half_leading = on(0);
    let set = |slot: &mut i32, bit: usize| if on(bit as i32) { *slot = e[bit] };
    if on(1) {
        s.color = e[1] as u32;
    }
    set(&mut s.decoration, 2);
    if on(3) {
        s.decoration_color = e[3] as u32;
    }
    set(&mut s.decoration_style, 4);
    set(&mut s.weight, 5);
    if on(6) {
        s.italic = e[6] != 0;
    }
    for (bit, slot, value) in [(8, &mut s.thickness, thickness), (10, &mut s.size, size), (11, &mut s.letter, letter), (12, &mut s.word, word)] {
        if on(bit) {
            *slot = value;
        }
    }
    if on(13) {
        s.height = height;
        s.height_override = height != 0.0;
    }
    if on(14) {
        s.locale = string(locale);
    }
    if on(15) {
        s.background = paint(bg_objects, bg, TileMode::Decal).or(s.background);
    }
    if on(16) {
        s.foreground = paint(fg_objects, fg, TileMode::Decal).or(s.foreground);
    }
    if on(17) {
        let d: Vec<u32> = data(shadows).unwrap_or_default();
        let f = f32::from_bits;
        s.shadows = d
            .chunks_exact(4)
            .map(|c| sk::TextShadow::new(Color::new(c[0] ^ 0xFF00_0000), (f(c[1]), f(c[2])), f(c[3]) as f64))
            .collect();
    }
    if on(9) {
        s.families = items(families).into_iter().map(string).collect();
    }
    let pairs = |h| data::<[[u8; 4]; 2]>(h).unwrap_or_default();
    if on(18) {
        s.features.extend(pairs(features).into_iter().map(|[t, v]| (t, i32::from_ne_bytes(v))));
    }
    if on(19) {
        s.variations.extend(pairs(variations).into_iter().map(|[t, v]| (t, f32::from_ne_bytes(v))));
    }
    b.skia.as_mut().unwrap().push_style(&s.skia());
    b.stack.push(s);
}
#[unsafe(export_name = "ParagraphBuilder::pop")]
extern "C" fn pop(b: &mut Builder) {
    b.skia.as_mut().unwrap().pop();
    b.stack.pop();
}
#[unsafe(export_name = "ParagraphBuilder::addText")]
extern "C" fn add_text(b: &mut Builder, text: H) -> H {
    match utf16(text) {
        Some(t) => {
            if !t.is_empty() {
                b.skia.as_mut().unwrap().add_text(t);
            }
            null()
        }
        None => str("string is not well-formed UTF-16"),
    }
}
#[unsafe(export_name = "ParagraphBuilder::addPlaceholder")]
extern "C" fn add_placeholder(b: &mut Builder, w: f64, h: f64, alignment: u32, offset: f64, baseline: u32) {
    use sk::PlaceholderAlignment::*;
    let alignment = [Baseline, AboveBaseline, BelowBaseline, Top, Bottom, Middle][alignment as usize];
    let baseline = [sk::TextBaseline::Alphabetic, sk::TextBaseline::Ideographic][baseline as usize];
    b.skia.as_mut().unwrap().add_placeholder(&sk::PlaceholderStyle::new(w as f32, h as f32, alignment, baseline, offset as f32));
}
#[unsafe(export_name = "ParagraphBuilder::build")]
extern "C" fn build(b: &mut Builder, out: H) {
    let p = b.skia.take().unwrap().build();
    attach(out, Text(Some(p)));
    b.stack.clear();
}

struct Text(Option<sk::Paragraph>);
impl Text {
    fn get(&mut self) -> &mut sk::Paragraph {
        self.0.as_mut().expect("paragraph used after dispose")
    }
}
macro_rules! metric {
    ($($name:literal $f:ident $m:ident;)*) => {$(
        #[unsafe(export_name = $name)]
        extern "C" fn $f(p: &mut Text) -> f64 { p.get().$m() as f64 }
    )*};
}
metric! {
    "Paragraph::width" width max_width;
    "Paragraph::height" height height;
    "Paragraph::longestLine" longest longest_line;
    "Paragraph::minIntrinsicWidth" min_width min_intrinsic_width;
    "Paragraph::maxIntrinsicWidth" max_width max_intrinsic_width;
    "Paragraph::alphabeticBaseline" alphabetic alphabetic_baseline;
    "Paragraph::ideographicBaseline" ideographic ideographic_baseline;
}
#[unsafe(export_name = "Paragraph::didExceedMaxLines")]
extern "C" fn exceeded(p: &mut Text) -> bool {
    p.get().did_exceed_max_lines()
}
#[unsafe(export_name = "Paragraph::layout")]
extern "C" fn layout(p: &mut Text, width: f64) {
    p.get().layout(width as f32);
}
#[unsafe(export_name = "Paragraph::paint")]
extern "C" fn draw(p: &mut Text, canvas: &mut crate::picture::Recording, x: f64, y: f64) {
    if let (Some(p), Some(c)) = (&p.0, canvas.canvas()) {
        let c: &Canvas = c;
        p.paint(c, Point::new(x as f32, y as f32));
    }
}
#[unsafe(export_name = "Paragraph::dispose")]
extern "C" fn dispose(p: &mut Text) {
    p.0 = None;
}
fn direction(d: sk::TextDirection) -> bool {
    d == sk::TextDirection::LTR
}
fn boxes(v: Vec<sk::TextBox>) -> H {
    let f: Vec<f32> = v
        .iter()
        .flat_map(|b| [b.rect.left, b.rect.top, b.rect.right, b.rect.bottom, direction(b.direct) as u8 as f32])
        .collect();
    typed(FLOAT32, &f)
}
#[unsafe(export_name = "Paragraph::getRectsForRange")]
extern "C" fn rects(p: &mut Text, start: u32, end: u32, height: u32, width: u32) -> H {
    use sk::RectHeightStyle as V;
    let v = [V::Tight, V::Max, V::IncludeLineSpacingMiddle, V::IncludeLineSpacingTop, V::IncludeLineSpacingBottom, V::Strut];
    let h = [sk::RectWidthStyle::Tight, sk::RectWidthStyle::Max];
    boxes(p.get().get_rects_for_range(start as usize..end as usize, v[height as usize], h[width as usize]))
}
#[unsafe(export_name = "Paragraph::getRectsForPlaceholders")]
extern "C" fn placeholders(p: &mut Text) -> H {
    boxes(p.get().get_rects_for_placeholders())
}
#[unsafe(export_name = "Paragraph::getPositionForOffset")]
extern "C" fn position(p: &mut Text, x: f64, y: f64) -> H {
    let r = p.get().get_glyph_position_at_coordinate((x as f32, y as f32));
    typed(INT64, &[r.position as i64, r.affinity as i64])
}
fn glyph(g: Option<sk::paragraph::GlyphInfo>, make: H) -> H {
    let Some(g) = g else { return null() };
    let b = g.grapheme_layout_bounds;
    let d = |v: f32| unsafe { Dart_NewDouble(v as f64) };
    let r = g.grapheme_cluster_text_range;
    let i = |v: usize| unsafe { Dart_NewInteger(v as i64) };
    call(make, &[d(b.left), d(b.top), d(b.right), d(b.bottom), i(r.start), i(r.end), unsafe {
        Dart_NewBoolean(direction(g.text_direction))
    }])
}
#[unsafe(export_name = "Paragraph::getGlyphInfoAt")]
extern "C" fn glyph_at(p: &mut Text, offset: u32, make: H) -> H {
    glyph(p.get().get_glyph_info_at_utf16_offset(offset as usize), make)
}
#[unsafe(export_name = "Paragraph::getClosestGlyphInfo")]
extern "C" fn glyph_near(p: &mut Text, x: f64, y: f64, make: H) -> H {
    glyph(p.get().get_closest_utf16_glyph_info_at((x as f32, y as f32)), make)
}
#[unsafe(export_name = "Paragraph::getWordBoundary")]
extern "C" fn word(p: &mut Text, offset: u32) -> H {
    let r = p.get().get_word_boundary(offset);
    typed(INT64, &[r.start as i64, r.end as i64])
}
#[unsafe(export_name = "Paragraph::getLineBoundary")]
extern "C" fn line_boundary(p: &mut Text, offset: u32) -> H {
    let o = offset as usize;
    let lines = p.get().get_line_metrics();
    let r = lines.iter().find(|l| (l.start_index..=l.end_index).contains(&o));
    typed(INT64, &r.map_or([-1, -1], |l| [l.start_index as i64, l.end_index as i64]))
}
fn line(l: &sk::LineMetrics) -> [f64; 9] {
    [l.hard_break as u8 as f64, l.ascent, l.descent, l.unscaled_ascent, (l.ascent + l.descent).round(), l.width, l.left, l.baseline, l.line_number as f64]
}
#[unsafe(export_name = "Paragraph::computeLineMetrics")]
extern "C" fn lines(p: &mut Text) -> H {
    let v: Vec<f64> = p.get().get_line_metrics().iter().flat_map(line).collect();
    typed(FLOAT64, &v)
}
#[unsafe(export_name = "Paragraph::getLineMetricsAt")]
extern "C" fn line_at(p: &mut Text, number: u32, make: H) -> H {
    let Some(l) = p.get().get_line_metrics_at(number as usize) else { return null() };
    let v = line(&l);
    let mut args = vec![unsafe { Dart_NewBoolean(l.hard_break) }];
    args.extend(v[1..8].iter().map(|v| unsafe { Dart_NewDouble(*v) }));
    args.push(unsafe { Dart_NewInteger(l.line_number as i64) });
    call(make, &args)
}
#[unsafe(export_name = "Paragraph::getNumberOfLines")]
extern "C" fn count(p: &mut Text) -> u32 {
    p.get().line_number() as u32
}
#[unsafe(export_name = "Paragraph::getLineNumberAt")]
extern "C" fn line_number(p: &mut Text, offset: u32) -> i32 {
    p.get().get_line_number_at_utf16_offset(offset as usize).map_or(-1, |l| l as i32)
}

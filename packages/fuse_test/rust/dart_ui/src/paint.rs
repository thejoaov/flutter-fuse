//! Decodes dart:ui Paint, shaders and filters into Skia.
use crate::dart::*;
use skia_safe::{
    BlendMode, BlurStyle, Color, Color4f, ColorFilter, CubicResampler, Data, FilterMode, ImageFilter, M44,
    MaskFilter, Matrix, MipmapMode, Paint, PaintCap, PaintJoin, PaintStyle, Point, Rect,
    RuntimeEffect, SamplingOptions, Shader, TileMode, color_filters,
    gradient::{self, Colors, Gradient, Interpolation},
    image_filters,
    runtime_effect::ChildPtr,
};

/// Flutter's SafeNarrow: finite doubles stay finite.
pub fn n(v: f64) -> f32 {
    if v.is_finite() { v.clamp(f32::MIN as f64, f32::MAX as f64) as f32 } else { v as f32 }
}
pub fn rect(l: f64, t: f64, r: f64, b: f64) -> Rect {
    Rect::new(n(l), n(t), n(r), n(b))
}
pub fn blend(v: i32) -> BlendMode {
    // Same order in dart:ui and Skia.
    assert!((0..29).contains(&v), "blend mode {v}");
    unsafe { std::mem::transmute::<i32, BlendMode>(v) }
}
pub fn tile(v: i32) -> TileMode {
    [TileMode::Clamp, TileMode::Repeat, TileMode::Mirror, TileMode::Decal][v as usize]
}
pub fn sampling(quality: i32) -> SamplingOptions {
    match quality {
        ..=0 => FilterMode::Nearest.into(),
        1 => FilterMode::Linear.into(),
        2 => SamplingOptions::new(FilterMode::Linear, MipmapMode::Linear),
        _ => CubicResampler { b: 1.0 / 3.0, c: 1.0 / 3.0 }.into(),
    }
}
pub fn m44(m: &[f64]) -> M44 {
    let a: [f32; 16] = std::array::from_fn(|i| n(m[i]));
    M44::col_major(&a)
}
pub fn matrix(m: &[f64]) -> Matrix {
    let v = |i: usize| n(m[i]);
    Matrix::new_all(v(0), v(4), v(12), v(1), v(5), v(13), v(3), v(7), v(15))
}

/// Peer of every dart:ui Shader subclass.
#[derive(Default)]
pub enum ShaderPeer {
    #[default]
    Empty,
    Fixed(Shader),
    Image(skia_safe::Image, TileMode, TileMode, i32, Matrix),
    Fragment { effect: RuntimeEffect, floats: *const [f32], count: usize, samplers: Vec<Option<Shader>> },
}
impl ShaderPeer {
    pub fn shader(&self, quality: i32) -> Option<Shader> {
        match self {
            Self::Empty => None,
            Self::Fixed(s) => Some(s.clone()),
            Self::Image(i, x, y, own, m) => {
                let q = if *own < 0 { quality } else { *own };
                i.to_shader((*x, *y), sampling(q), m)
            }
            Self::Fragment { effect, floats, samplers, .. } => {
                let children: Option<Vec<ChildPtr>> =
                    samplers.iter().map(|s| s.clone().map(ChildPtr::from)).collect();
                let floats = unsafe { &**floats };
                let bytes = unsafe { std::slice::from_raw_parts(floats.as_ptr().cast(), effect.uniform_size()) };
                effect.make_shader(Data::new_copy(bytes), &children?, None)
            }
        }
    }
}
#[derive(Default)]
pub struct Filter {
    pub filter: Option<ImageFilter>,
    /// A blur whose tile mode depends on where it is used.
    blur: Option<(f32, f32)>,
}
impl Filter {
    pub fn with(&self, mode: TileMode) -> Option<ImageFilter> {
        match self.blur {
            Some(s) => image_filters::blur(s, mode, None, None),
            None => self.filter.clone(),
        }
    }
}
pub type Colour = Option<ColorFilter>;

/// `None` when Dart passed no paint.
pub fn paint(objects: H, bytes: H, mode: TileMode) -> Option<Paint> {
    let u: Vec<u32> = data(bytes)?;
    let f = |i: usize| f32::from_bits(u[i]);
    let mut p = Paint::new(Color4f::new(f(1), f(2), f(3), 1.0 - f(4)), None);
    p.set_anti_alias(u[0] == 0);
    p.set_blend_mode(blend((u[6] ^ BlendMode::SrcOver as u32) as i32));
    p.set_style(if u[7] == 0 { PaintStyle::Fill } else { PaintStyle::Stroke });
    p.set_stroke_width(f(8));
    p.set_stroke_cap([PaintCap::Butt, PaintCap::Round, PaintCap::Square][u[9] as usize]);
    p.set_stroke_join([PaintJoin::Miter, PaintJoin::Round, PaintJoin::Bevel][u[10] as usize]);
    p.set_stroke_miter(f(11) + 4.0);
    if u[13] == 1 {
        let style = [BlurStyle::Normal, BlurStyle::Solid, BlurStyle::Outer, BlurStyle::Inner][u[14] as usize];
        p.set_mask_filter(MaskFilter::blur(style, f(15), true));
    }
    let o = items(objects);
    if let [shader, colour, image] = o[..] {
        let shader = peer::<ShaderPeer>(shader);
        // The engine always dithers gradients.
        p.set_dither(matches!(shader, Some(ShaderPeer::Fixed(_))));
        p.set_shader(shader.and_then(|s| s.shader(u[12] as i32)));
        p.set_color_filter(peer::<Colour>(colour).and_then(|c| c.clone()));
        p.set_image_filter(peer::<Filter>(image).and_then(|i| i.with(mode)));
    }
    if u[16] != 0 {
        #[rustfmt::skip]
        let invert = color_filters::matrix_row_major(&[
            -1., 0., 0., 1., 0.,  0., -1., 0., 1., 0.,  0., 0., -1., 1., 0.,  1., 1., 1., 1., 0.,
        ], None);
        let inner = p.color_filter();
        p.set_color_filter(match inner {
            Some(c) => color_filters::compose(invert, c),
            None => Some(invert),
        });
    }
    Some(p)
}

#[unsafe(export_name = "Gradient::Create")]
extern "C" fn gradient_create(w: H) {
    attach(w, ShaderPeer::Empty);
}
fn ramp(colors: H, stops: H, mode: i32, build: impl FnOnce(&Gradient) -> Option<Shader>) -> ShaderPeer {
    let c: Vec<f32> = data(colors).unwrap_or_default();
    let c: Vec<Color4f> = c.chunks_exact(4).map(|c| Color4f::new(c[1], c[2], c[3], c[0])).collect();
    let stops: Option<Vec<f32>> = data(stops);
    let g = Gradient::new(Colors::new(&c, stops.as_deref(), tile(mode), None), Interpolation::default());
    build(&g).map_or(ShaderPeer::Empty, ShaderPeer::Fixed)
}
fn local(m: H) -> Option<Matrix> {
    data::<f64>(m).map(|m| matrix(&m))
}
#[unsafe(export_name = "Gradient::initLinear")]
extern "C" fn linear(s: &mut ShaderPeer, ends: H, colors: H, stops: H, mode: i32, m: H) {
    let e: Vec<f32> = data(ends).unwrap();
    *s = ramp(colors, stops, mode, |g| gradient::shaders::linear_gradient(((e[0], e[1]), (e[2], e[3])), g, local(m).as_ref()));
}
#[unsafe(export_name = "Gradient::initRadial")]
extern "C" fn radial(s: &mut ShaderPeer, x: f64, y: f64, r: f64, colors: H, stops: H, mode: i32, m: H) {
    *s = ramp(colors, stops, mode, |g| gradient::shaders::radial_gradient(((n(x), n(y)), n(r)), g, local(m).as_ref()));
}
#[unsafe(export_name = "Gradient::initSweep")]
extern "C" fn sweep(s: &mut ShaderPeer, x: f64, y: f64, colors: H, stops: H, mode: i32, a: f64, b: f64, m: H) {
    let deg = |v: f64| n(v) * 180.0 / std::f32::consts::PI;
    *s = ramp(colors, stops, mode, |g| gradient::shaders::sweep_gradient((n(x), n(y)), (deg(a), deg(b)), g, local(m).as_ref()));
}
#[unsafe(export_name = "Gradient::initTwoPointConical")]
#[allow(clippy::too_many_arguments)]
extern "C" fn conical(s: &mut ShaderPeer, x0: f64, y0: f64, r0: f64, x1: f64, y1: f64, r1: f64, colors: H, stops: H, mode: i32, m: H) {
    *s = ramp(colors, stops, mode, |g| {
        gradient::shaders::two_point_conical_gradient(((n(x0), n(y0)), n(r0)), ((n(x1), n(y1)), n(r1)), g, local(m).as_ref())
    });
}

#[unsafe(export_name = "ColorFilter::Create")]
extern "C" fn colour_create(w: H) {
    attach::<Colour>(w, None);
}
#[unsafe(export_name = "ColorFilter::initMode")]
extern "C" fn colour_mode(c: &mut Colour, color: i32, mode: i32) {
    *c = color_filters::blend(Color::new(color as u32), blend(mode));
}
#[unsafe(export_name = "ColorFilter::initMatrix")]
extern "C" fn colour_matrix(c: &mut Colour, m: H) {
    let mut m: Vec<f32> = data(m).unwrap();
    for i in [4, 9, 14, 19] {
        m[i] /= 255.0;
    }
    *c = Some(color_filters::matrix_row_major(m[..].try_into().unwrap(), None));
}
#[unsafe(export_name = "ColorFilter::initLinearToSrgbGamma")]
extern "C" fn colour_to_srgb(c: &mut Colour) {
    *c = Some(color_filters::linear_to_srgb_gamma());
}
#[unsafe(export_name = "ColorFilter::initSrgbToLinearGamma")]
extern "C" fn colour_to_linear(c: &mut Colour) {
    *c = Some(color_filters::srgb_to_linear_gamma());
}

#[unsafe(export_name = "ImageFilter::Create")]
extern "C" fn filter_create(w: H) {
    attach(w, Filter::default());
}
#[unsafe(export_name = "ImageFilter::initBlur")]
#[allow(clippy::too_many_arguments)]
extern "C" fn filter_blur(f: &mut Filter, x: f64, y: f64, mode: i32, bounded: bool, l: f64, t: f64, r: f64, b: f64) {
    let s = (n(x), n(y));
    f.blur = (mode < 0).then_some(s);
    let crop = bounded.then(|| rect(l, t, r, b));
    f.filter = image_filters::blur(s, tile(mode.max(0)), None, crop.map(image_filters::CropRect::from));
}
#[unsafe(export_name = "ImageFilter::initDilate")]
extern "C" fn filter_dilate(f: &mut Filter, x: f64, y: f64) {
    *f = Filter { filter: image_filters::dilate((n(x), n(y)), None, None), blur: None };
}
#[unsafe(export_name = "ImageFilter::initErode")]
extern "C" fn filter_erode(f: &mut Filter, x: f64, y: f64) {
    *f = Filter { filter: image_filters::erode((n(x), n(y)), None, None), blur: None };
}
#[unsafe(export_name = "ImageFilter::initMatrix")]
extern "C" fn filter_matrix(f: &mut Filter, m: H, quality: i32) {
    let m = matrix(&data::<f64>(m).unwrap());
    *f = Filter { filter: image_filters::matrix_transform(&m, sampling(quality), None), blur: None };
}
#[unsafe(export_name = "ImageFilter::initColorFilter")]
extern "C" fn filter_colour(f: &mut Filter, c: &Colour) {
    *f = Filter { filter: c.clone().and_then(|c| image_filters::color_filter(c, None, None)), blur: None };
}
#[unsafe(export_name = "ImageFilter::initComposeFilter")]
extern "C" fn filter_compose(f: &mut Filter, outer: &Filter, inner: &Filter) {
    let (o, i) = (outer.with(TileMode::Clamp), inner.with(TileMode::Clamp));
    *f = Filter { filter: o.zip(i).and_then(|(o, i)| image_filters::compose(o, i)), blur: None };
}
pub fn point(x: f64, y: f64) -> Point {
    Point::new(n(x), n(y))
}

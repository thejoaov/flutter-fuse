//! Canvas, Path, Picture, Scene and Image. Everything is recorded for real;
//! pixels are produced only when a test asks for an image.
use crate::{dart::*, paint::*};
use skia_safe::{
    self as sk, AlphaType, Canvas, ClipOp, Color, ColorSpace, ColorType, ContourMeasure,
    ContourMeasureIter, IRect, ISize, Image, ImageFilter, ImageInfo, M44, Paint, Path, PathBuilder,
    PathDirection, PathFillType, PathOp, Picture, PictureRecorder, Point, RRect, Rect, Shader,
    TileMode, canvas::SaveLayerRec, canvas::SrcRectConstraint, images, path::AddPathMode, surfaces, utils::shadow_utils::{self, ShadowFlags},
};
use std::{cell::RefCell, rc::Rc};

/// Shared by a PictureRecorder and its Canvas; recording ends for both.
#[derive(Clone)]
pub struct Recording(Rc<RefCell<Option<PictureRecorder>>>);
impl Recording {
    pub fn canvas(&self) -> Option<&Canvas> {
        // The recorder owns the canvas and nothing ends it during a native call.
        unsafe { (*self.0.as_ptr()).as_mut()?.recording_canvas() }
    }
}
#[unsafe(export_name = "PictureRecorder::Create")]
extern "C" fn recorder(w: H) {
    attach(w, Recording(Rc::new(RefCell::new(None))));
}
#[unsafe(export_name = "Canvas::Create")]
extern "C" fn canvas(w: H, r: &mut Recording, l: f64, t: f64, right: f64, b: f64) {
    let mut p = PictureRecorder::new();
    p.begin_recording(rect(l, t, right, b), false);
    *r.0.borrow_mut() = Some(p);
    attach(w, r.clone());
}
#[unsafe(export_name = "PictureRecorder::endRecording")]
extern "C" fn end(r: &mut Recording, out: H) {
    let p = r.0.borrow_mut().take().and_then(|mut p| p.finish_recording_as_picture(None));
    attach(out, p);
}
type Pic = Option<Picture>;

macro_rules! canvas {
    ($($name:literal $f:ident ($($a:ident: $t:ty),*) |$c:ident| $body:expr;)*) => {$(
        #[unsafe(export_name = $name)]
        #[allow(clippy::too_many_arguments)]
        extern "C" fn $f(r: &mut Recording, $($a: $t),*) {
            if let Some($c) = r.canvas() { let _ = $body; }
        }
    )*};
}
const DECAL: TileMode = TileMode::Decal;
fn stroke(o: H, d: H) -> Paint {
    paint(o, d, DECAL).unwrap_or_default()
}
fn deg(v: f64) -> f32 {
    n(v) * 180.0 / std::f32::consts::PI
}
fn rrect(h: H) -> RRect {
    let b: Vec<f32> = data(h).unwrap();
    let r = Rect::new(b[0].min(b[2]), b[1].min(b[3]), b[0].max(b[2]), b[1].max(b[3]));
    RRect::new_rect_radii(r, &[4, 6, 8, 10].map(|i| Point::new(b[i], b[i + 1])))
}
canvas! {
    "Canvas::save" save() |c| c.save();
    "Canvas::restore" restore() |c| if c.save_count() > 1 { c.restore(); };
    "Canvas::restoreToCount" restore_to(count: i32) |c| if count < c.save_count() as i32 { c.restore_to_count(count.max(1) as usize); };
    "Canvas::saveLayerWithoutBounds" save_layer_all(o: H, d: H) |c| layer(c, None, paint(o, d, DECAL).as_ref(), None);
    "Canvas::saveLayer" save_layer(l: f64, t: f64, r1: f64, b: f64, o: H, d: H) |c| layer(c, Some(rect(l, t, r1, b)), paint(o, d, DECAL).as_ref(), None);
    "Canvas::translate" translate(x: f64, y: f64) |c| c.translate((n(x), n(y)));
    "Canvas::scale" scale(x: f64, y: f64) |c| c.scale((n(x), n(y)));
    "Canvas::rotate" rotate(a: f64) |c| c.rotate(deg(a), None);
    "Canvas::skew" skew(x: f64, y: f64) |c| c.skew((n(x), n(y)));
    "Canvas::transform" transform(m: H) |c| c.concat_44(&m44(&data::<f64>(m).unwrap()));
    "Canvas::clipRect" clip_rect(l: f64, t: f64, r1: f64, b: f64, op: i32, aa: bool) |c| c.clip_rect(rect(l, t, r1, b), if op == 0 { ClipOp::Difference } else { ClipOp::Intersect }, aa);
    "Canvas::clipRRect" clip_rrect(v: H, aa: bool) |c| c.clip_rrect(rrect(v), ClipOp::Intersect, aa);
    "Canvas::clipRSuperellipse" clip_rse(v: &RRect, aa: bool) |c| c.clip_rrect(v, ClipOp::Intersect, aa);
    "Canvas::clipPath" clip_path(p: &PathBuilder, aa: bool) |c| c.clip_path(&p.snapshot(), ClipOp::Intersect, aa);
    "Canvas::drawColor" draw_color(color: u32, mode: i32) |c| c.draw_color(Color::new(color), blend(mode));
    "Canvas::drawLine" draw_line(x0: f64, y0: f64, x1: f64, y1: f64, o: H, d: H) |c| c.draw_line(point(x0, y0), point(x1, y1), &stroke(o, d));
    "Canvas::drawPaint" draw_paint(o: H, d: H) |c| c.draw_paint(&paint(o, d, TileMode::Clamp).unwrap_or_default());
    "Canvas::drawRect" draw_rect(l: f64, t: f64, r1: f64, b: f64, o: H, d: H) |c| c.draw_rect(rect(l, t, r1, b), &stroke(o, d));
    "Canvas::drawRRect" draw_rrect(v: H, o: H, d: H) |c| c.draw_rrect(rrect(v), &stroke(o, d));
    "Canvas::drawDRRect" draw_drrect(a: H, b: H, o: H, d: H) |c| c.draw_drrect(rrect(a), rrect(b), &stroke(o, d));
    "Canvas::drawRSuperellipse" draw_rse(v: &RRect, o: H, d: H) |c| { c.draw_rrect(v, &stroke(o, d)) };
    "Canvas::drawOval" draw_oval(l: f64, t: f64, r1: f64, b: f64, o: H, d: H) |c| c.draw_oval(rect(l, t, r1, b), &stroke(o, d));
    "Canvas::drawCircle" draw_circle(x: f64, y: f64, radius: f64, o: H, d: H) |c| c.draw_circle(point(x, y), n(radius), &stroke(o, d));
    "Canvas::drawArc" draw_arc(l: f64, t: f64, r1: f64, b: f64, a: f64, s: f64, center: bool, o: H, d: H) |c| c.draw_arc(rect(l, t, r1, b), deg(a), deg(s), center, &stroke(o, d));
    "Canvas::drawPath" draw_path(p: &PathBuilder, o: H, d: H) |c| c.draw_path(&p.snapshot(), &stroke(o, d));
    "Canvas::drawPicture" draw_picture(p: &Pic) |c| if let Some(p) = p { c.draw_picture(p, None, None); };
    "Canvas::drawPoints" draw_points(o: H, d: H, mode: i32, v: H) |c| {
        use sk::canvas::PointMode::*;
        c.draw_points([Points, Lines, Polygon][mode as usize], &points(v), &stroke(o, d))
    };
    "Canvas::drawShadow" draw_shadow(p: &PathBuilder, color: u32, elevation: f64, transparent: bool) |c| {
        // The constants of the engine's DisplayList backend for Skia.
        let color = Color::new(color);
        let alpha = |k: f32| color.with_a((k * color.a() as f32) as u8);
        let (ambient, spot) = shadow_utils::compute_tonal_colors(alpha(0.039), alpha(0.25));
        let mut flags = ShadowFlags::DIRECTIONAL_LIGHT;
        flags.set(ShadowFlags::TRANSPARENT_OCCLUDER, transparent);
        let height = crate::platform::PIXEL_RATIO as f32 * n(elevation);
        shadow_utils::draw_shadow(c, &p.snapshot(), (0.0, 0.0, height), (0.0, -1.0, 1.0), 800.0 / 600.0, ambient, spot, flags);
    };
}
fn points(h: H) -> Vec<Point> {
    let v: Vec<f32> = data(h).unwrap_or_default();
    v.chunks_exact(2).map(|p| Point::new(p[0], p[1])).collect()
}
fn layer(c: &Canvas, bounds: Option<Rect>, paint: Option<&Paint>, backdrop: Option<&ImageFilter>) -> usize {
    let mut rec = SaveLayerRec::default();
    if let Some(b) = &bounds {
        rec = rec.bounds(b);
    }
    if let Some(p) = paint {
        rec = rec.paint(p);
    }
    if let Some(f) = backdrop {
        rec = rec.backdrop(f);
    }
    c.save_layer(&rec)
}
#[unsafe(export_name = "Canvas::getSaveCount")]
extern "C" fn save_count(r: &mut Recording) -> i32 {
    r.canvas().map_or(0, |c| c.save_count() as i32)
}
#[unsafe(export_name = "Canvas::getTransform")]
extern "C" fn get_transform(r: &mut Recording, out: H) {
    if let Some(c) = r.canvas() {
        let mut m = [0f32; 16];
        c.local_to_device().get_col_major(&mut m);
        fill(out, &m.map(|v| v as f64));
    }
}
#[unsafe(export_name = "Canvas::getLocalClipBounds")]
extern "C" fn local_clip(r: &mut Recording, out: H) {
    if let Some(b) = r.canvas().and_then(|c| c.local_clip_bounds()) {
        fill(out, &[b.left, b.top, b.right, b.bottom].map(|v| v as f64));
    }
}
#[unsafe(export_name = "Canvas::getDestinationClipBounds")]
extern "C" fn device_clip(r: &mut Recording, out: H) {
    if let Some(b) = r.canvas().and_then(|c| c.device_clip_bounds()) {
        fill(out, &[b.left, b.top, b.right, b.bottom].map(|v| v as f64));
    }
}
#[unsafe(export_name = "Canvas::drawImage")]
extern "C" fn draw_image(r: &mut Recording, i: &Img, x: f64, y: f64, o: H, d: H, q: i32) -> H {
    if let (Some(c), Some(i)) = (r.canvas(), &i.0) {
        c.draw_image_with_sampling_options(i, point(x, y), sampling(q), paint(o, d, TileMode::Clamp).as_ref());
    }
    null()
}
#[unsafe(export_name = "Canvas::drawImageRect")]
#[allow(clippy::too_many_arguments)]
extern "C" fn draw_image_rect(r: &mut Recording, i: &Img, sl: f64, st: f64, sr: f64, sb: f64, l: f64, t: f64, rr: f64, b: f64, o: H, d: H, q: i32) -> H {
    if let (Some(c), Some(i)) = (r.canvas(), &i.0) {
        let src = rect(sl, st, sr, sb);
        let p = paint(o, d, TileMode::Clamp).unwrap_or_default();
        c.draw_image_rect_with_sampling_options(i, Some((&src, SrcRectConstraint::Fast)), rect(l, t, rr, b), sampling(q), &p);
    }
    null()
}
#[unsafe(export_name = "Canvas::drawImageNine")]
#[allow(clippy::too_many_arguments)]
extern "C" fn draw_image_nine(r: &mut Recording, i: &Img, cl: f64, ct: f64, cr: f64, cb: f64, l: f64, t: f64, rr: f64, b: f64, o: H, d: H, q: i32) -> H {
    if let (Some(c), Some(i)) = (r.canvas(), &i.0) {
        let center: IRect = rect(cl, ct, cr, cb).round();
        let mode = if q <= 0 { sk::FilterMode::Nearest } else { sk::FilterMode::Linear };
        c.draw_image_nine(i, center, rect(l, t, rr, b), mode, paint(o, d, TileMode::Clamp).as_ref());
    }
    null()
}

// ---- Path ----
#[unsafe(export_name = "Path::Create")]
extern "C" fn path_create(w: H) {
    attach(w, PathBuilder::new());
}
macro_rules! path {
    ($($name:literal $f:ident ($($a:ident: $t:ty),*) |$p:ident| $body:expr;)*) => {$(
        #[unsafe(export_name = $name)]
        #[allow(clippy::too_many_arguments)]
        extern "C" fn $f($p: &mut PathBuilder, $($a: $t),*) { $body; }
    )*};
}
fn arc(large: bool, cw: bool) -> (sk::path_builder::ArcSize, PathDirection) {
    use sk::path_builder::ArcSize as A;
    (if large { A::Large } else { A::Small }, if cw { PathDirection::CW } else { PathDirection::CCW })
}
fn moved(m: H, dx: f64, dy: f64) -> sk::Matrix {
    let mut m = matrix(&data::<f64>(m).unwrap());
    let (x, y) = (m.translate_x() + n(dx), m.translate_y() + n(dy));
    m.set_translate_x(x).set_translate_y(y);
    m
}
path! {
    "Path::setFillType" set_fill(t: i32) |p| p.set_fill_type(if t == 0 { PathFillType::Winding } else { PathFillType::EvenOdd });
    "Path::moveTo" move_to(x: f64, y: f64) |p| p.move_to(point(x, y));
    "Path::relativeMoveTo" r_move_to(x: f64, y: f64) |p| p.r_move_to(point(x, y));
    "Path::lineTo" line_to(x: f64, y: f64) |p| p.line_to(point(x, y));
    "Path::relativeLineTo" r_line_to(x: f64, y: f64) |p| p.r_line_to(point(x, y));
    "Path::quadraticBezierTo" quad_to(x1: f64, y1: f64, x2: f64, y2: f64) |p| p.quad_to(point(x1, y1), point(x2, y2));
    "Path::relativeQuadraticBezierTo" r_quad_to(x1: f64, y1: f64, x2: f64, y2: f64) |p| p.r_quad_to(point(x1, y1), point(x2, y2));
    "Path::cubicTo" cubic_to(x1: f64, y1: f64, x2: f64, y2: f64, x3: f64, y3: f64) |p| p.cubic_to(point(x1, y1), point(x2, y2), point(x3, y3));
    "Path::relativeCubicTo" r_cubic_to(x1: f64, y1: f64, x2: f64, y2: f64, x3: f64, y3: f64) |p| p.r_cubic_to(point(x1, y1), point(x2, y2), point(x3, y3));
    "Path::conicTo" conic_to(x1: f64, y1: f64, x2: f64, y2: f64, w: f64) |p| p.conic_to(point(x1, y1), point(x2, y2), n(w));
    "Path::relativeConicTo" r_conic_to(x1: f64, y1: f64, x2: f64, y2: f64, w: f64) |p| p.r_conic_to(point(x1, y1), point(x2, y2), n(w));
    "Path::arcTo" arc_to(l: f64, t: f64, r: f64, b: f64, a: f64, s: f64, force: bool) |p| p.arc_to(rect(l, t, r, b), deg(a), deg(s), force);
    "Path::arcToPoint" arc_to_point(x: f64, y: f64, rx: f64, ry: f64, rot: f64, large: bool, cw: bool) |p| {
        let (size, dir) = arc(large, cw);
        p.arc_to_radius(point(rx, ry), n(rot), size, dir, point(x, y))
    };
    "Path::relativeArcToPoint" r_arc_to_point(x: f64, y: f64, rx: f64, ry: f64, rot: f64, large: bool, cw: bool) |p| {
        let (size, dir) = arc(large, cw);
        p.r_arc_to(point(rx, ry), n(rot), size, dir, point(x, y))
    };
    "Path::addRect" add_rect(l: f64, t: f64, r: f64, b: f64) |p| p.add_rect(rect(l, t, r, b), None, None);
    "Path::addOval" add_oval(l: f64, t: f64, r: f64, b: f64) |p| p.add_oval(rect(l, t, r, b), None, None);
    "Path::addArc" add_arc(l: f64, t: f64, r: f64, b: f64, a: f64, s: f64) |p| p.add_arc(rect(l, t, r, b), deg(a), deg(s));
    "Path::addPolygon" add_polygon(v: H, close: bool) |p| p.add_polygon(&points(v), close);
    "Path::addRRect" add_rrect(v: H) |p| p.add_rrect(rrect(v), None, None);
    "Path::addRSuperellipse" add_rse(v: &RRect) |p| { approximate(); p.add_rrect(v, None, None) };
    "Path::addPath" add_path(o: &PathBuilder, x: f64, y: f64) |p| p.add_path_with_offset(&o.snapshot(), point(x, y), AddPathMode::Append);
    "Path::extendWithPath" extend(o: &PathBuilder, x: f64, y: f64) |p| p.add_path_with_offset(&o.snapshot(), point(x, y), AddPathMode::Extend);
    "Path::addPathWithMatrix" add_path_m(o: &PathBuilder, x: f64, y: f64, m: H) |p| p.add_path_with_transform(&o.snapshot(), &moved(m, x, y), AddPathMode::Append);
    "Path::extendWithPathAndMatrix" extend_m(o: &PathBuilder, x: f64, y: f64, m: H) |p| p.add_path_with_transform(&o.snapshot(), &moved(m, x, y), AddPathMode::Extend);
    "Path::close" close() |p| p.close();
    "Path::reset" reset() |p| p.reset();
    "Path::clone" clone(out: H) |p| attach(out, p.clone());
    "Path::shift" shift(out: H, x: f64, y: f64) |p| { let mut q = p.clone(); q.offset(point(x, y)); attach(out, q) };
    "Path::transform" path_transform(out: H, m: H) |p| { let mut q = p.clone(); q.transform(&matrix(&data::<f64>(m).unwrap())); attach(out, q) };
}
#[unsafe(export_name = "Path::getFillType")]
extern "C" fn fill_type(p: &mut PathBuilder) -> i32 {
    (p.fill_type() == PathFillType::EvenOdd) as i32
}
#[unsafe(export_name = "Path::contains")]
extern "C" fn contains(p: &mut PathBuilder, x: f64, y: f64) -> bool {
    p.contains(point(x, y))
}
#[unsafe(export_name = "Path::getBounds")]
extern "C" fn bounds(p: &mut PathBuilder) -> H {
    let b = p.compute_finite_bounds().unwrap_or_default();
    typed(FLOAT32, &[b.left, b.top, b.right, b.bottom])
}
#[unsafe(export_name = "Path::op")]
extern "C" fn path_op(out: &mut PathBuilder, a: &PathBuilder, b: &PathBuilder, op: i32) -> bool {
    let op = [PathOp::Difference, PathOp::Intersect, PathOp::Union, PathOp::XOR, PathOp::ReverseDifference][op as usize];
    match a.snapshot().op(&b.snapshot(), op) {
        Some(p) => {
            *out = PathBuilder::new_path(&p);
            true
        }
        None => false,
    }
}

struct Measure(ContourMeasureIter, Vec<ContourMeasure>);
#[unsafe(export_name = "PathMeasure::Create")]
extern "C" fn measure(w: H, p: Option<&PathBuilder>, closed: bool) {
    let path = p.map_or_else(Path::default, |p| p.snapshot());
    attach(w, Measure(ContourMeasureIter::new(&path, closed, None), vec![]));
}
#[unsafe(export_name = "PathMeasure::setPath")]
extern "C" fn measure_set(m: &mut Measure, p: &PathBuilder, closed: bool) {
    m.0.reset(&p.snapshot(), closed, None);
}
#[unsafe(export_name = "PathMeasure::nextContour")]
extern "C" fn measure_next(m: &mut Measure) -> bool {
    let next = m.0.next();
    let found = next.is_some();
    m.1.extend(next);
    found
}
#[unsafe(export_name = "PathMeasure::getLength")]
extern "C" fn measure_length(m: &mut Measure, i: i32) -> f64 {
    m.1.get(i as usize).map_or(-1.0, |c| c.length() as f64)
}
#[unsafe(export_name = "PathMeasure::isClosed")]
extern "C" fn measure_closed(m: &mut Measure, i: i32) -> bool {
    m.1.get(i as usize).is_some_and(|c| c.is_closed())
}
#[unsafe(export_name = "PathMeasure::getPosTan")]
extern "C" fn measure_tangent(m: &mut Measure, i: i32, at: f64) -> H {
    let r = m.1.get(i as usize).and_then(|c| c.pos_tan(n(at)));
    typed(FLOAT32, &r.map_or([0.0; 5], |(p, t)| [1.0, p.x, p.y, t.x, t.y]))
}
#[unsafe(export_name = "PathMeasure::getSegment")]
extern "C" fn measure_segment(m: &mut Measure, out: H, i: i32, a: f64, b: f64, start: bool) {
    let mut p = PathBuilder::new();
    if let Some(c) = m.1.get(i as usize)
        && !c.get_segment(n(a), n(b), &mut p, start)
    {
        p = PathBuilder::new();
    }
    attach(out, p);
}
#[unsafe(export_name = "RSuperellipse::Create")]
#[allow(clippy::too_many_arguments)]
extern "C" fn rse(w: H, l: f64, t: f64, r: f64, b: f64, tlx: f64, tly: f64, trx: f64, try_: f64, brx: f64, bry: f64, blx: f64, bly: f64) {
    let radii = [point(tlx, tly), point(trx, try_), point(brx, bry), point(blx, bly)];
    attach(w, RRect::new_rect_radii(rect(l, t, r, b), &radii));
}

// ---- Scene ----
enum Kind {
    Root,
    Matrix(M44),
    ClipRect(Rect, i32),
    ClipRRect(RRect, i32),
    ClipPath(Path, i32),
    Opacity(i32, Point),
    Colour(Option<sk::ColorFilter>),
    Filter(Option<ImageFilter>, Point),
    Backdrop(Option<ImageFilter>, i32),
    Mask(Option<Shader>, Rect, i32),
    Picture(Picture, Point),
}
struct Node(Kind, RefCell<Vec<Rc<Node>>>);
type Tree = Rc<Node>;
struct Builder(Vec<Tree>);

impl Node {
    fn draw(&self, c: &Canvas) {
        let start = c.save();
        let clip = |mode: i32| {
            if mode == 3 {
                c.save_layer(&SaveLayerRec::default());
            }
        };
        match &self.0 {
            Kind::Root => {}
            Kind::Matrix(m) => {
                c.concat_44(m);
            }
            Kind::ClipRect(r, m) => {
                c.clip_rect(r, ClipOp::Intersect, *m != 1);
                clip(*m);
            }
            Kind::ClipRRect(r, m) => {
                c.clip_rrect(r, ClipOp::Intersect, *m != 1);
                clip(*m);
            }
            Kind::ClipPath(p, m) => {
                c.clip_path(p, ClipOp::Intersect, *m != 1);
                clip(*m);
            }
            Kind::Opacity(a, at) => {
                c.translate(*at);
                let mut p = Paint::default();
                p.set_alpha(*a as u8);
                layer(c, None, Some(&p), None);
            }
            Kind::Colour(f) => {
                let mut p = Paint::default();
                p.set_color_filter(f.clone());
                layer(c, None, Some(&p), None);
            }
            Kind::Filter(f, at) => {
                c.translate(*at);
                let mut p = Paint::default();
                p.set_image_filter(f.clone());
                layer(c, None, Some(&p), None);
            }
            Kind::Backdrop(f, mode) => {
                let mut p = Paint::default();
                p.set_blend_mode(blend(*mode));
                layer(c, None, Some(&p), f.as_ref());
            }
            Kind::Mask(..) => {
                layer(c, None, None, None);
            }
            Kind::Picture(p, at) => {
                c.translate(*at);
                c.draw_picture(p, None, None);
            }
        }
        for child in self.1.borrow().iter() {
            child.draw(c);
        }
        if let Kind::Mask(s, r, mode) = &self.0 {
            let mut p = Paint::default();
            p.set_shader(s.clone()).set_blend_mode(blend(*mode));
            c.translate((r.left, r.top));
            c.draw_rect(Rect::from_wh(r.width(), r.height()), &p);
        }
        c.restore_to_count(start);
    }
}
fn node(k: Kind) -> Tree {
    Rc::new(Node(k, RefCell::default()))
}
#[unsafe(export_name = "SceneBuilder::Create")]
extern "C" fn scene_builder(w: H) {
    attach(w, Builder(vec![node(Kind::Root)]));
}
fn add(b: &Builder, t: Tree) {
    if let Some(top) = b.0.last() {
        top.1.borrow_mut().push(t);
    }
}
fn push(b: &mut Builder, out: H, k: Kind) {
    let t = node(k);
    add(b, t.clone());
    b.0.push(t.clone());
    attach(out, Some(t));
}
macro_rules! layers {
    ($($name:literal $f:ident ($($a:ident: $t:ty),*) $kind:expr;)*) => {$(
        #[unsafe(export_name = $name)]
        #[allow(clippy::too_many_arguments)]
        extern "C" fn $f(b: &mut Builder, out: H, $($a: $t),*) { push(b, out, $kind); }
    )*};
}
layers! {
    "SceneBuilder::pushTransformHandle" push_transform(m: H) Kind::Matrix(m44(&data::<f64>(m).unwrap()));
    "SceneBuilder::pushOffset" push_offset(x: f64, y: f64) Kind::Matrix(M44::translate(n(x), n(y), 0.0));
    "SceneBuilder::pushClipRect" push_clip_rect(l: f64, r: f64, t: f64, bottom: f64, m: i32) Kind::ClipRect(rect(l, t, r, bottom), m);
    "SceneBuilder::pushClipRRect" push_clip_rrect(v: H, m: i32) Kind::ClipRRect(rrect(v), m);
    "SceneBuilder::pushClipRSuperellipse" push_clip_rse(v: &RRect, m: i32) Kind::ClipRRect(*v, m);
    "SceneBuilder::pushClipPath" push_clip_path(p: &PathBuilder, m: i32) Kind::ClipPath(p.snapshot(), m);
    "SceneBuilder::pushOpacity" push_opacity(a: i32, x: f64, y: f64) Kind::Opacity(a, point(x, y));
    "SceneBuilder::pushColorFilter" push_colour(f: &Colour) Kind::Colour(f.clone());
    "SceneBuilder::pushImageFilter" push_filter(f: &Filter, x: f64, y: f64) Kind::Filter(f.with(DECAL), point(x, y));
    "SceneBuilder::pushBackdropFilter" push_backdrop(f: &Filter, mode: i32) Kind::Backdrop(f.with(TileMode::Mirror), mode);
    "SceneBuilder::pushShaderMask" push_mask(s: &ShaderPeer, l: f64, r: f64, t: f64, bottom: f64, mode: i32, q: i32) Kind::Mask(s.shader(q), rect(l, t, r, bottom), mode);
}
#[unsafe(export_name = "SceneBuilder::pop")]
extern "C" fn scene_pop(b: &mut Builder) {
    if b.0.len() > 1 {
        b.0.pop();
    }
}
#[unsafe(export_name = "SceneBuilder::addPicture")]
extern "C" fn add_picture(b: &mut Builder, x: f64, y: f64, p: &Pic, _hints: i32) {
    if let Some(p) = p {
        add(b, node(Kind::Picture(p.clone(), point(x, y))));
    }
}
#[unsafe(export_name = "SceneBuilder::addRetained")]
extern "C" fn add_retained(b: &mut Builder, l: H) {
    if let Some(Some(t)) = peer::<Option<Tree>>(l) {
        add(b, t.clone());
    }
}
#[unsafe(export_name = "SceneBuilder::addTexture")]
extern "C" fn add_texture() {
    approximate();
}
#[unsafe(export_name = "SceneBuilder::addPlatformView")]
extern "C" fn add_platform_view() {}
#[unsafe(export_name = "SceneBuilder::addPerformanceOverlay")]
extern "C" fn add_overlay() {}
#[unsafe(export_name = "SceneBuilder::build")]
extern "C" fn scene_build(b: &mut Builder, out: H) {
    attach(out, b.0.drain(..).next());
}
#[unsafe(export_name = "EngineLayer::dispose")]
extern "C" fn layer_dispose(l: &mut Option<Tree>) {
    *l = None;
}
#[unsafe(export_name = "Scene::dispose")]
extern "C" fn scene_dispose(l: &mut Option<Tree>) {
    *l = None;
}

// ---- Image ----
pub struct Img(pub Option<Image>);
static mut APPROXIMATE: bool = false;
/// Marks pixels as possibly different from Flutter's.
pub fn approximate() {
    unsafe { APPROXIMATE = true }
}
fn render(w: u32, h: u32, draw: impl FnOnce(&Canvas)) -> Option<Image> {
    let mut s = surfaces::raster(&ImageInfo::new_n32_premul((w as i32, h as i32), ColorSpace::new_srgb()), None, None)?;
    draw(s.canvas());
    Some(s.image_snapshot())
}
fn deliver(callback: H, w: u32, h: u32, image: impl FnOnce() -> Option<Image>) -> H {
    if !unsafe { Dart_IsClosure(callback) } {
        return str("Image callback was invalid");
    }
    if w == 0 || h == 0 {
        return str("Image dimensions for scene were invalid.");
    }
    let (f, image) = (Kept::new(callback), image());
    post(move || f.call(&[image.map_or_else(null, |i| wrap("_Image", Img(Some(i))))]));
    null()
}
#[unsafe(export_name = "Picture::toImage")]
extern "C" fn picture_image(p: &Pic, w: u32, h: u32, callback: H) -> H {
    let Some(p) = p else { return str("Picture is null") };
    deliver(callback, w, h, || render(w, h, |c| { c.draw_picture(p, None, None); }))
}
#[unsafe(export_name = "Picture::toImageSync")]
extern "C" fn picture_image_sync(p: &Pic, w: u32, h: u32, _format: i32, out: H) {
    attach(out, Img(p.as_ref().and_then(|p| render(w, h, |c| { c.draw_picture(p, None, None); }))));
}
#[unsafe(export_name = "Picture::dispose")]
extern "C" fn picture_dispose(p: &mut Pic) {
    *p = None;
}
#[unsafe(export_name = "Picture::GetAllocationSize")]
extern "C" fn picture_size(p: &Pic) -> u64 {
    p.as_ref().map_or(0, |p| p.approximate_bytes_used() as u64)
}
#[unsafe(export_name = "Scene::toImage")]
extern "C" fn scene_image(t: &Option<Tree>, w: u32, h: u32, callback: H) -> H {
    let Some(t) = t else { return str("Scene does not contain a layer tree.") };
    deliver(callback, w, h, || render(w, h, |c| t.draw(c)))
}
#[unsafe(export_name = "Scene::toImageSync")]
extern "C" fn scene_image_sync(t: &Option<Tree>, w: u32, h: u32, out: H) -> H {
    let Some(t) = t else { return str("Scene does not contain a layer tree.") };
    attach(out, Img(render(w, h, |c| t.draw(c))));
    null()
}
#[unsafe(export_name = "Image::width")]
extern "C" fn image_width(i: &Img) -> i32 {
    i.0.as_ref().map_or(0, |i| i.width())
}
#[unsafe(export_name = "Image::height")]
extern "C" fn image_height(i: &Img) -> i32 {
    i.0.as_ref().map_or(0, |i| i.height())
}
#[unsafe(export_name = "Image::colorSpace")]
extern "C" fn image_space(_: &Img) -> i32 {
    0
}
#[unsafe(export_name = "Image::dispose")]
extern "C" fn image_dispose(i: &mut Img) {
    i.0 = None;
}
fn bytes(i: &Image, format: i32) -> Option<Vec<u8>> {
    let (color, alpha) = match format {
        0 => (ColorType::RGBA8888, AlphaType::Premul),
        1 => (ColorType::RGBA8888, AlphaType::Unpremul),
        2 => (i.color_type(), i.alpha_type()),
        3 => (ColorType::RGBAF32, AlphaType::Unpremul),
        _ => return Some(sk::png_encoder::encode_image(None, i, &Default::default())?.as_bytes().to_vec()),
    };
    let info = ImageInfo::new(i.dimensions(), color, alpha, None);
    let row = info.min_row_bytes();
    let mut v = vec![0; row * i.height() as usize];
    i.read_pixels(&info, &mut v, row, (0, 0), sk::image::CachingHint::Allow).then_some(v)
}
#[unsafe(export_name = "Image::toByteData")]
extern "C" fn image_bytes(i: &Img, format: i32, callback: H) -> H {
    if !unsafe { Dart_IsClosure(callback) } {
        return str("Callback must be a function.");
    }
    if unsafe { APPROXIMATE } {
        eprintln!("FUSE_UI_APPROXIMATE pixels were read");
    }
    let (f, v) = (Kept::new(callback), i.0.as_ref().and_then(|i| bytes(i, format)));
    post(move || match v {
        Some(v) => f.call(&[typed(UINT8, &v), null()]),
        None => f.call(&[null(), str("Could not copy pixels from the raster image.")]),
    });
    null()
}

type Buffer = Option<Vec<u8>>;
#[unsafe(export_name = "ImmutableBuffer::init")]
extern "C" fn buffer(w: H, list: H, callback: H) -> H {
    if !unsafe { Dart_IsClosure(callback) } {
        return str("Callback must be a function");
    }
    attach::<Buffer>(w, Some(data(list).unwrap_or_default()));
    call(callback, &[unsafe { Dart_TypeVoid() }]);
    null()
}
fn load_buffer(w: H, path: String, callback: H) -> H {
    let (w, f, v) = (Kept::new(w), Kept::new(callback), std::fs::read(path).ok());
    post(move || {
        let n = v.as_ref().map_or(-1, |v| v.len() as i64);
        if v.is_some() {
            attach::<Buffer>(w.take(), v);
        }
        f.call(&[unsafe { Dart_NewInteger(n) }])
    });
    null()
}
#[unsafe(export_name = "ImmutableBuffer::initFromAsset")]
extern "C" fn buffer_asset(w: H, name: H, callback: H) -> H {
    load_buffer(w, crate::shader::asset(&string(name)), callback)
}
#[unsafe(export_name = "ImmutableBuffer::initFromFile")]
extern "C" fn buffer_file(w: H, name: H, callback: H) -> H {
    load_buffer(w, string(name), callback)
}
#[unsafe(export_name = "ImmutableBuffer::dispose")]
extern "C" fn buffer_dispose(b: &mut Buffer) {
    *b = None;
}

#[derive(Clone)]
enum Source {
    Encoded(Rc<Vec<u8>>, ISize, usize),
    Raw(Image),
}
struct Descriptor(Option<Source>, i32);
fn frames(bytes: &[u8]) -> usize {
    sk::codec::Codec::from_data(sk::Data::new_copy(bytes)).map_or(1, |mut c| c.get_frame_count().max(1))
}
#[unsafe(export_name = "ImageDescriptor::initEncoded")]
extern "C" fn descriptor(w: H, b: &Buffer, callback: H) -> H {
    if !unsafe { Dart_IsClosure(callback) } {
        return str("Callback must be a function");
    }
    let bytes = b.clone().unwrap_or_default();
    let Some(i) = Image::from_encoded(sk::Data::new_copy(&bytes)) else { return str("Invalid image data") };
    let count = frames(&bytes);
    attach(w, Descriptor(Some(Source::Encoded(Rc::new(bytes), i.dimensions(), count)), 4));
    call(callback, &[unsafe { Dart_TypeVoid() }]);
    null()
}
#[unsafe(export_name = "ImageDescriptor::initRaw")]
extern "C" fn descriptor_raw(w: H, b: H, width: i32, height: i32, row: i32, format: i32) {
    let (color, alpha, bpp) = match format {
        0 => (ColorType::RGBA8888, AlphaType::Premul, 4),
        1 => (ColorType::BGRA8888, AlphaType::Premul, 4),
        2 => (ColorType::RGBAF32, AlphaType::Unpremul, 16),
        _ => (ColorType::Unknown, AlphaType::Premul, 4),
    };
    let info = ImageInfo::new((width, height), color, alpha, ColorSpace::new_srgb());
    let row = if row < 0 { width * bpp } else { row } as usize;
    let bytes = sk::Data::new_copy(peer::<Buffer>(b).and_then(|b| b.as_deref()).unwrap_or_default());
    attach(w, Descriptor(images::raster_from_data(&info, bytes, row).map(Source::Raw), bpp));
}
fn size(d: &Descriptor) -> ISize {
    match &d.0 {
        Some(Source::Encoded(_, s, _)) => *s,
        Some(Source::Raw(i)) => i.dimensions(),
        None => ISize::default(),
    }
}
#[unsafe(export_name = "ImageDescriptor::width")]
extern "C" fn descriptor_width(d: &Descriptor) -> i32 {
    size(d).width
}
#[unsafe(export_name = "ImageDescriptor::height")]
extern "C" fn descriptor_height(d: &Descriptor) -> i32 {
    size(d).height
}
#[unsafe(export_name = "ImageDescriptor::bytesPerPixel")]
extern "C" fn descriptor_bpp(d: &Descriptor) -> i32 {
    d.1
}
#[unsafe(export_name = "ImageDescriptor::dispose")]
extern "C" fn descriptor_dispose(_: &mut Descriptor) {}

struct Codec {
    source: Option<Source>,
    target: (i32, i32),
    next: usize,
    /// A still image is decoded once and then handed out synchronously.
    still: Option<Image>,
}
#[unsafe(export_name = "ImageDescriptor::instantiateCodec")]
extern "C" fn codec(d: &Descriptor, out: H, w: i32, h: i32, _format: i32) {
    attach(out, Codec { source: d.0.clone(), target: (w, h), next: 0, still: None });
}
impl Codec {
    fn count(&self) -> usize {
        if let Some(Source::Encoded(_, _, n)) = &self.source { *n } else { 1 }
    }
    fn frame(&mut self) -> Option<(Image, i32)> {
        let full = match self.source.as_ref()? {
            Source::Raw(i) => i.clone(),
            Source::Encoded(b, _, 1) => Image::from_encoded(sk::Data::new_copy(b))?.make_raster_image(None, None)?,
            Source::Encoded(b, _, n) => {
                let mut c = sk::codec::Codec::from_data(sk::Data::new_copy(b))?;
                let options = sk::codec::Options { frame_index: self.next, ..Default::default() };
                let info = c.info().with_color_type(ColorType::N32).with_alpha_type(AlphaType::Premul);
                let i = c.get_image(info, &options).ok()?;
                let ms = c.get_frame_info(self.next).map_or(0, |f| f.duration);
                self.next = (self.next + 1) % n;
                return Some((i, ms));
            }
        };
        let (w, h) = self.target;
        if w <= 0 || h <= 0 || (w, h) == (full.width(), full.height()) {
            return Some((full, 0));
        }
        let info = full.image_info().with_dimensions((w, h)); // As ImageDecoderSkia.
        full.make_scaled(&info, sampling(1)).map(|i| (i, 0))
    }
}
#[unsafe(export_name = "Codec::frameCount")]
extern "C" fn codec_count(c: &Codec) -> i32 {
    c.count() as i32
}
#[unsafe(export_name = "Codec::repetitionCount")]
extern "C" fn codec_repeats(c: &Codec) -> i32 {
    match &c.source {
        Some(Source::Encoded(b, _, n)) if *n > 1 => sk::codec::Codec::from_data(sk::Data::new_copy(b))
            .and_then(|mut c| c.get_repetition_count())
            .map_or(-1, |n| n as i32),
        _ => 0,
    }
}
#[unsafe(export_name = "Codec::getNextFrame")]
extern "C" fn codec_next(c: &mut Codec, callback: H) -> H {
    if !unsafe { Dart_IsClosure(callback) } {
        return str("Callback must be a function");
    }
    let args = |i: Image, ms: i32| [wrap("_Image", Img(Some(i))), unsafe { Dart_NewInteger(ms as i64) }, str("")];
    if let Some(i) = &c.still {
        call(callback, &args(i.clone(), 0));
        return null();
    }
    let frame = c.frame();
    if c.count() == 1 {
        c.still = frame.as_ref().map(|f| f.0.clone());
    }
    let f = Kept::new(callback);
    post(move || match frame {
        Some((i, ms)) => f.call(&args(i, ms)),
        None => f.call(&[null(), unsafe { Dart_NewInteger(0) }, str("Codec failed to produce an image, possibly due to invalid image data.")]),
    });
    null()
}
#[unsafe(export_name = "Codec::dispose")]
extern "C" fn codec_dispose(_: &mut Codec) {}

#[unsafe(export_name = "ImageShader::Create")]
extern "C" fn image_shader(w: H) {
    attach(w, ShaderPeer::Empty);
}
#[unsafe(export_name = "ImageShader::initWithImage")]
extern "C" fn image_shader_init(s: &mut ShaderPeer, i: &Img, x: i32, y: i32, quality: i32, m: H) -> H {
    if let Some(i) = &i.0 {
        *s = ShaderPeer::Image(i.clone(), tile(x), tile(y), quality, matrix(&data::<f64>(m).unwrap()));
    }
    null()
}
#[unsafe(export_name = "ImageShader::dispose")]
extern "C" fn image_shader_dispose(s: &mut ShaderPeer) {
    *s = ShaderPeer::Empty;
}

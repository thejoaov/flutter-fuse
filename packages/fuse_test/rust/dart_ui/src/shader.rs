//! Fragment programs. The software backend of flutter_tester runs the SkSL
//! stored in the compiled asset, and so does this.
use crate::{dart::*, paint::*, picture::Img};
use skia_safe::{RuntimeEffect, TileMode};

pub fn asset(name: &str) -> String {
    format!("{}/{name}", std::env::var("UNIT_TEST_ASSETS").unwrap_or_default())
}

/// Minimal FlatBuffers reader for impeller/runtime_stage/*.fbs.
#[derive(Clone, Copy)]
struct Table<'a>(&'a [u8], usize);
fn u32_at(b: &[u8], i: usize) -> usize {
    u32::from_le_bytes(b[i..i + 4].try_into().unwrap()) as usize
}
impl<'a> Table<'a> {
    fn root(b: &'a [u8]) -> Self {
        Self(b, u32_at(b, 0))
    }
    fn field(&self, index: usize) -> Option<usize> {
        let b = self.0;
        let v = (self.1 as i64 - u32_at(b, self.1) as i32 as i64) as usize;
        let u16_at = |i: usize| u16::from_le_bytes(b[i..i + 2].try_into().unwrap()) as usize;
        let slot = 4 + index * 2;
        if slot >= u16_at(v) {
            return None;
        }
        Some(u16_at(v + slot)).filter(|o| *o != 0).map(|o| self.1 + o)
    }
    fn table(&self, i: usize) -> Option<Self> {
        self.field(i).map(|p| Self(self.0, p + u32_at(self.0, p)))
    }
    fn bytes(&self, i: usize) -> &'a [u8] {
        self.field(i).map_or(&[], |p| {
            let v = p + u32_at(self.0, p);
            &self.0[v + 4..v + 4 + u32_at(self.0, v)]
        })
    }
    fn number(&self, i: usize, width: usize) -> usize {
        self.field(i).map_or(0, |p| {
            let mut b = [0; 8];
            b[..width].copy_from_slice(&self.0[p..p + width]);
            u64::from_le_bytes(b) as usize
        })
    }
    fn tables(&self, i: usize) -> Vec<Self> {
        self.field(i).map_or(vec![], |p| {
            let v = p + u32_at(self.0, p);
            (0..u32_at(self.0, v)).map(|k| v + 4 + k * 4).map(|e| Self(self.0, e + u32_at(self.0, e))).collect()
        })
    }
}

struct Program(Option<RuntimeEffect>, H);
#[unsafe(export_name = "FragmentProgram::Create")]
extern "C" fn program(w: H) {
    // Kept so that the asset loader can set the wrapper's Dart fields.
    attach(w, Program(None, persist(w)));
}
fn uniform(u: &Table, version: usize) -> (bool, usize, H) {
    let padding = u.bytes(8);
    let mut size = match padding {
        [] => u.number(5, 8) * u.number(6, 8) * u.number(4, 8) / 8,
        p => p.iter().filter(|p| **p == 1).count() * 4,
    };
    size *= u.number(7, 8).max(1);
    let kind = u.number(3, 4);
    let name = |t: &Table| str(&String::from_utf8_lossy(t.bytes(0)));
    let int = |v: usize| unsafe { Dart_NewInteger(v as i64) };
    let fields = if version == 1 { vec![] } else { u.tables(9) };
    let info = map(&[
        ("name", name(u)),
        ("type", str(["Float", "SampledImage", "Struct"][kind])),
        ("size", int(size)),
        ("struct_field_names", list(&fields.iter().map(name).collect::<Vec<_>>())),
        ("struct_field_bytes", list(&fields.iter().map(|f| int(f.number(1, 8))).collect::<Vec<_>>())),
    ]);
    (kind == 1, size, info)
}
#[unsafe(export_name = "FragmentProgram::initFromAsset")]
extern "C" fn load(p: &mut Program, name: H) -> H {
    let name = string(name);
    let Ok(bytes) = std::fs::read(asset(&name)) else { return str(&format!("Asset '{name}' not found")) };
    // Up to Flutter 3.38 version 1 had no number.
    let version = if bytes.get(4..8) == Some(b"IPLR") { Table::root(&bytes).number(5, 4).max(1) } else { 0 };
    if !(1..=2).contains(&version) {
        return str(&format!("Asset '{name}' manifest could not be decoded"));
    }
    let Some(stage) = Table::root(&bytes).table(0) else {
        return str(&format!("Asset '{name}' does not contain appropriate runtime stage data for current backend (SkSL)."));
    };
    let uniforms = stage.tables(3);
    // Up to Flutter 3.41 structs have another layout, which SkSL never contains.
    if version == 1 && uniforms.iter().any(|u| u.number(3, 4) > 1) {
        return str(&format!("Asset '{name}': unsupported uniform struct"));
    }
    let uniforms: Vec<_> = uniforms.iter().map(|u| uniform(u, version)).collect();
    let code = String::from_utf8_lossy(stage.bytes(4));
    match RuntimeEffect::make_for_shader(code.trim_end_matches('\0'), None) {
        Ok(e) => p.0 = Some(e),
        Err(e) => return str(&format!("Invalid SkSL:\n{code}\nSkSL Error:\n{e}")),
    }
    let me = unsafe { Dart_HandleFromPersistent(p.1) };
    let int = |v: usize| unsafe { Dart_NewInteger(v as i64) };
    set_field(me, "_samplerCount", int(uniforms.iter().filter(|u| u.0).count()));
    let floats: usize = uniforms.iter().filter(|u| !u.0).map(|u| u.1).sum();
    set_field(me, "_uniformFloatCount", int(floats.div_ceil(4)));
    let info = list(&uniforms.iter().map(|u| u.2).collect::<Vec<_>>());
    if !has_field(me, "_uniformInfo", info) && version > 1 {
        return str("Failed to set uniform info for fragment program."); // Absent up to 3.38.
    }
    str("")
}

#[unsafe(export_name = "ReusableFragmentShader::Create")]
extern "C" fn create(w: H, program: H, floats: H, samplers: H) -> H {
    let (count, samplers) = (int(floats) as usize, int(samplers) as usize);
    let effect = peer::<Program>(program).and_then(|p| p.0.clone()).expect("fragment program");
    let size = (count + 2 * samplers).max(effect.uniform_size().div_ceil(4));
    let data: &'static mut [f32] = Vec::leak(vec![0.0; size]);
    let floats: *const [f32] = data;
    attach(w, ShaderPeer::Fragment { effect, floats, count, samplers: vec![None; samplers] });
    shared_floats(&mut data[..count])
}
#[unsafe(export_name = "ReusableFragmentShader::ValidateSamplers")]
extern "C" fn validate(s: &ShaderPeer) -> bool {
    !matches!(s, ShaderPeer::Fragment { samplers, .. } if samplers.iter().any(Option::is_none))
}
#[unsafe(export_name = "ReusableFragmentShader::SetImageSampler")]
extern "C" fn sampler(s: &mut ShaderPeer, index: H, image: H, quality: i32) {
    let (index, image) = (int(index) as usize, peer::<Img>(image).and_then(|i| i.0.clone()));
    let ShaderPeer::Fragment { floats, count, samplers, .. } = s else { return };
    if let (Some(slot), Some(i)) = (samplers.get_mut(index), image) {
        *slot = i.to_shader((TileMode::Clamp, TileMode::Clamp), sampling(quality), None);
        let f = unsafe { &mut *floats.cast_mut() };
        f[*count + 2 * index] = i.width() as f32;
        f[*count + 2 * index + 1] = i.height() as f32;
    }
}
#[unsafe(export_name = "ReusableFragmentShader::Dispose")]
extern "C" fn dispose(s: &mut ShaderPeer) {
    *s = ShaderPeer::Empty;
}

//! What flutter_tester reports about its platform: one 800x600 view at 3x.
use crate::dart::*;

/// The view of `flutter_test` in the official tester.
pub const PIXEL_RATIO: f64 = 3.0;

#[unsafe(export_name = "Fuse::Init")]
extern "C" fn init(port: i64) -> H {
    connect();
    set_port(port);
    let d = |v| unsafe { Dart_NewDouble(v) };
    let i = |v| unsafe { Dart_NewInteger(v) };
    let (w, h) = (2400.0, 1800.0);
    set_field(ui(), "_implicitViewId", i(0));
    let mut view = vec![i(0), d(PIXEL_RATIO), d(w), d(h)];
    view.extend((0..12).map(|_| d(0.0))); // padding, insets, gestures
    view.push(d(-1.0)); // touch slop
    view.extend([typed::<f64>(FLOAT64, &[]), typed::<i64>(INT64, &[]), typed::<i64>(INT64, &[])]);
    view.push(i(0)); // display
    view.extend([d(w), d(w), d(h), d(h)]);
    view.extend((0..4).map(|_| d(-1.0))); // corner radii
    // Flutter 3.44 appended the radii, and 3.38 the four limits before them.
    let known = [view.len(), view.len() - 4].into_iter().find(|&n| responds("_addView", &view[..n]));
    if known.is_none() {
        invoke("_addView", &view[..view.len() - 8]);
    }
    invoke("_updateLocales", &[strings(&["en", "US", "", "", "zh", "CN", "", ""])]);
    invoke("_updateSemanticsEnabled", &[unsafe { Dart_NewBoolean(false) }]);
    invoke("_updateAccessibilityFeatures", &[i(0)]);
    invoke("_updateUserSettingsData", &[str("{}")]);
    invoke("_updateInitialLifecycleState", &[str("")]);
    let one = |v: f64| typed(FLOAT64, &[v]);
    invoke("_updateDisplays", &[typed(INT64, &[0i64]), one(w), one(h), one(PIXEL_RATIO), one(60.0)]);
    null()
}

macro_rules! ignore {
    ($($name:literal $f:ident;)*) => {$(
        #[unsafe(export_name = $name)]
        extern "C" fn $f() {}
    )*};
}
// Tests drive frames themselves; no one consumes these.
ignore! {
    "PlatformConfigurationNativeApi::Render" render;
    "PlatformConfigurationNativeApi::ScheduleFrame" schedule_frame;
    "PlatformConfigurationNativeApi::EndWarmUpFrame" end_warm_up;
    "PlatformConfigurationNativeApi::SetNeedsReportTimings" report_timings;
    "PlatformConfigurationNativeApi::ResetInternalState" reset_state;
    "PlatformConfigurationNativeApi::RequestViewFocusChange" view_focus;
    "PlatformConfigurationNativeApi::SendChannelUpdate" channel_update;
    "PlatformConfigurationNativeApi::UpdateSemantics" update_semantics;
    "PlatformConfigurationNativeApi::SetApplicationLocale" application_locale;
    "PlatformConfigurationNativeApi::SetSemanticsTreeEnabled" semantics_tree;
    "PlatformConfigurationNativeApi::RespondToPlatformMessage" respond;
    "PlatformConfigurationNativeApi::SetIsolateDebugName" debug_name;
    // Release engines print nothing here.
    "DartRuntimeHooks::Logger_PrintDebugString" print_debug;
    "SemanticsUpdateBuilder::updateNode" update_node;
    "SemanticsUpdateBuilder::updateCustomAction" update_action;
    "SemanticsUpdate::dispose" dispose_update;
}

#[unsafe(export_name = "PlatformConfigurationNativeApi::GetRootIsolateToken")]
extern "C" fn root_token() -> i64 {
    1
}
#[unsafe(export_name = "PlatformConfigurationNativeApi::DefaultRouteName")]
extern "C" fn route() -> H {
    str("/")
}
static mut MODE: i32 = 0;
#[unsafe(export_name = "PlatformConfigurationNativeApi::RequestDartPerformanceMode")]
extern "C" fn performance(mode: i32) -> i32 {
    unsafe {
        MODE = mode;
        Dart_SetPerformanceMode(mode)
    }
}
#[unsafe(export_name = "PlatformConfigurationNativeApi::GetDartPerformanceMode")]
extern "C" fn current_performance() -> i32 {
    unsafe { MODE }
}
/// No plugin exists in a test process: the answer is always empty.
#[unsafe(export_name = "PlatformConfigurationNativeApi::SendPlatformMessage")]
extern "C" fn send(_name: H, callback: H, _data: H) -> H {
    if !unsafe { Dart_IsNull(callback) } {
        let f = Kept::new(callback);
        post(move || f.call(&[null()]));
    }
    null()
}

macro_rules! token {
    ($($name:literal $f:ident;)*) => {$(
        #[unsafe(export_name = $name)]
        extern "C" fn $f(wrapper: H) { attach(wrapper, 1u8); }
    )*};
}
token! {
    "SemanticsUpdateBuilder::Create" semantics_builder;
    "NativeSemanticsFlags::initSemanticsFlags" semantics_flags;
    "NativeStringAttribute::initSpellOutStringAttribute" spell_out;
    "NativeStringAttribute::initLocaleStringAttribute" locale_attribute;
}
#[unsafe(export_name = "SemanticsUpdateBuilder::build")]
extern "C" fn semantics_build(_: *mut u8, out: H) {
    attach(out, 1u8);
}
#[unsafe(export_name = "DartRuntimeHooks::Logger_PrintString")]
extern "C" fn print(message: H) {
    println!("{}", string(message));
}

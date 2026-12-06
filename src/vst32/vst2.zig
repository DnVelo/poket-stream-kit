//! VST2 の最小の定義（ホスト側から呼ぶのに要る分だけ）。32bit の補助プログラム（psk-vst32）で使う。
//! 構造体の並びと関数の呼び方（cdecl）は VST 2.4 の ABI に従う。
const std = @import("std");

pub const magic: i32 = 0x56737450; // 'VstP'

pub const DispatcherFn = *const fn (*AEffect, i32, i32, isize, ?*anyopaque, f32) callconv(.c) isize;
pub const ProcessFn = *const fn (*AEffect, [*]const [*]f32, [*]const [*]f32, i32) callconv(.c) void;
pub const SetParameterFn = *const fn (*AEffect, i32, f32) callconv(.c) void;
pub const GetParameterFn = *const fn (*AEffect, i32) callconv(.c) f32;
pub const HostCallback = *const fn (?*AEffect, i32, i32, isize, ?*anyopaque, f32) callconv(.c) isize;
pub const MainEntry = *const fn (HostCallback) callconv(.c) ?*AEffect;

pub const AEffect = extern struct {
    magic: i32,
    dispatcher: DispatcherFn,
    process_deprecated: ?*const anyopaque,
    set_parameter: SetParameterFn,
    get_parameter: GetParameterFn,
    num_programs: i32,
    num_params: i32,
    num_inputs: i32,
    num_outputs: i32,
    flags: i32,
    resvd1: isize,
    resvd2: isize,
    initial_delay: i32,
    real_qualities: i32,
    off_qualities: i32,
    io_ratio: f32,
    object: ?*anyopaque,
    user: ?*anyopaque,
    unique_id: i32,
    version: i32,
    process_replacing: ?ProcessFn,
    process_double_replacing: ?*const anyopaque,
    future: [56]u8,
};

pub const flags_has_editor: i32 = 1 << 0;
pub const flags_can_replacing: i32 = 1 << 4;
pub const flags_program_chunks: i32 = 1 << 5;

// dispatcher の opcode
pub const eff_open = 0;
pub const eff_close = 1;
pub const eff_get_param_label = 6;
pub const eff_get_param_display = 7;
pub const eff_get_param_name = 8;
pub const eff_set_sample_rate = 10;
pub const eff_set_block_size = 11;
pub const eff_mains_changed = 12;
pub const eff_edit_get_rect = 13;
pub const eff_edit_open = 14;
pub const eff_edit_close = 15;
pub const eff_edit_idle = 19;
pub const eff_get_chunk = 23;
pub const eff_set_chunk = 24;
pub const eff_get_effect_name = 45;
pub const eff_get_vendor_string = 47;
pub const eff_start_process = 71;
pub const eff_stop_process = 72;

// ホストへの問い合わせ（audioMaster）の opcode
pub const am_automate = 0;
pub const am_version = 1;
pub const am_current_id = 2;
pub const am_idle = 3;
pub const am_get_time = 7;
pub const am_get_sample_rate = 16;
pub const am_get_block_size = 17;
pub const am_get_current_process_level = 23;
pub const am_get_vendor_string = 32;
pub const am_get_product_string = 33;
pub const am_get_vendor_version = 34;
pub const am_can_do = 37;

pub const ERect = extern struct { top: i16, left: i16, bottom: i16, right: i16 };

comptime {
    // 32bit のプロセスでしか読まない（rovee・T-De-Esser は 32bit の DLL）。
    if (@sizeOf(usize) == 4) std.debug.assert(@offsetOf(AEffect, "process_replacing") == 80);
}

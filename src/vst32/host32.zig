//! psk-vst32 — 32bit の VST2 プラグイン（rovee・T-De-Esser）を読む補助プログラム（PSK_ENGINE §5.1・32bit の橋渡し）。
//! 64bit の本体からは 32bit の DLL を読めないので、別プロセスで読み、共有メモリで音をやり取りする（受け渡しの約束は shm.zig）。
//!
//!   psk-vst32 info <dll>                                 つまみの一覧などを表示する（確認用）
//!   psk-vst32 serve <共有メモリ名> <イベント名> <本体の pid>   本体から起動される
//!
//! プラグインの状態（つまみ・チャンク）は exe の隣の `psk-vst32-<DLL 名>.state` に保存し、次の起動で戻す
//! （設定は exe と同じフォルダ・PSK_ENGINE §7）。
const std = @import("std");
const windows = std.os.windows;
const vst2 = @import("vst2.zig");
const shm = @import("shm.zig");

const WINAPI: std.builtin.CallingConvention = .winapi;
const HANDLE = windows.HANDLE;
const HWND = windows.HWND;
const HINSTANCE = windows.HINSTANCE;
const LRESULT = windows.LRESULT;
const WPARAM = windows.WPARAM;
const LPARAM = windows.LPARAM;
const UINT = windows.UINT;
const DWORD = windows.DWORD;
const BOOL = windows.BOOL;

const WNDCLASSEXW = extern struct {
    cbSize: UINT,
    style: UINT,
    lpfnWndProc: *const fn (HWND, UINT, WPARAM, LPARAM) callconv(WINAPI) LRESULT,
    cbClsExtra: i32,
    cbWndExtra: i32,
    hInstance: ?HINSTANCE,
    hIcon: ?*anyopaque,
    hCursor: ?*anyopaque,
    hbrBackground: ?*anyopaque,
    lpszMenuName: ?[*:0]const u16,
    lpszClassName: [*:0]const u16,
    hIconSm: ?*anyopaque,
};
const POINT = extern struct { x: i32, y: i32 };
const RECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const MSG = extern struct { hwnd: ?HWND, message: UINT, wParam: WPARAM, lParam: LPARAM, time: DWORD, pt: POINT };

extern "kernel32" fn LoadLibraryW([*:0]const u16) callconv(WINAPI) ?HINSTANCE;
extern "kernel32" fn GetProcAddress(HINSTANCE, [*:0]const u8) callconv(WINAPI) ?*const anyopaque;
extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(WINAPI) ?HINSTANCE;
extern "kernel32" fn OpenFileMappingW(DWORD, BOOL, [*:0]const u16) callconv(WINAPI) ?HANDLE;
extern "kernel32" fn MapViewOfFile(HANDLE, DWORD, DWORD, DWORD, usize) callconv(WINAPI) ?*anyopaque;
extern "kernel32" fn OpenEventW(DWORD, BOOL, [*:0]const u16) callconv(WINAPI) ?HANDLE;
extern "kernel32" fn OpenProcess(DWORD, BOOL, DWORD) callconv(WINAPI) ?HANDLE;
extern "kernel32" fn WaitForSingleObject(HANDLE, DWORD) callconv(WINAPI) DWORD;
extern "kernel32" fn CreateThread(?*anyopaque, usize, *const fn (?*anyopaque) callconv(WINAPI) DWORD, ?*anyopaque, DWORD, ?*DWORD) callconv(WINAPI) ?HANDLE;
extern "kernel32" fn SetThreadPriority(HANDLE, i32) callconv(WINAPI) BOOL;
extern "kernel32" fn GetCurrentThread() callconv(WINAPI) HANDLE;
extern "kernel32" fn QueryPerformanceCounter(*i64) callconv(WINAPI) BOOL;
extern "kernel32" fn QueryPerformanceFrequency(*i64) callconv(WINAPI) BOOL;
extern "kernel32" fn GetModuleFileNameW(?HINSTANCE, [*]u16, DWORD) callconv(WINAPI) DWORD;
extern "avrt" fn AvSetMmThreadCharacteristicsW([*:0]const u16, *DWORD) callconv(WINAPI) ?HANDLE;

extern "user32" fn RegisterClassExW(*const WNDCLASSEXW) callconv(WINAPI) u16;
extern "user32" fn CreateWindowExW(DWORD, ?[*:0]const u16, ?[*:0]const u16, DWORD, i32, i32, i32, i32, ?HWND, ?*anyopaque, ?HINSTANCE, ?*anyopaque) callconv(WINAPI) ?HWND;
extern "user32" fn DefWindowProcW(HWND, UINT, WPARAM, LPARAM) callconv(WINAPI) LRESULT;
extern "user32" fn GetMessageW(*MSG, ?HWND, UINT, UINT) callconv(WINAPI) i32;
extern "user32" fn TranslateMessage(*const MSG) callconv(WINAPI) BOOL;
extern "user32" fn DispatchMessageW(*const MSG) callconv(WINAPI) LRESULT;
extern "user32" fn SetTimer(?HWND, usize, UINT, ?*anyopaque) callconv(WINAPI) usize;
extern "user32" fn DestroyWindow(HWND) callconv(WINAPI) BOOL;
extern "user32" fn ShowWindow(HWND, i32) callconv(WINAPI) BOOL;
extern "user32" fn SetForegroundWindow(HWND) callconv(WINAPI) BOOL;
extern "user32" fn AdjustWindowRectEx(*RECT, DWORD, BOOL, DWORD) callconv(WINAPI) BOOL;
extern "user32" fn SetWindowPos(HWND, ?HWND, i32, i32, i32, i32, UINT) callconv(WINAPI) BOOL;
extern "user32" fn LoadCursorW(?HINSTANCE, usize) callconv(WINAPI) ?*anyopaque;

const WS_CAPTION: DWORD = 0x00C00000;
const WS_SYSMENU: DWORD = 0x00080000;
const WS_MINIMIZEBOX: DWORD = 0x00020000;
const WM_CLOSE: UINT = 0x0010;
const WM_TIMER: UINT = 0x0113;
const SW_SHOW: i32 = 5;
const SWP_NOMOVE: UINT = 0x0002;
const SWP_NOZORDER: UINT = 0x0004;
const FILE_MAP_ALL_ACCESS: DWORD = 0x000F001F;
const EVENT_ALL_ACCESS: DWORD = 0x001F0003;
const SYNCHRONIZE: DWORD = 0x00100000;
const WAIT_OBJECT_0: DWORD = 0;
const THREAD_PRIORITY_TIME_CRITICAL: i32 = 15;

const max_io = 8; // プラグインの入出力の最大チャンネル数（これより多い分は使わない）

const Plugin = struct {
    eff: *vst2.AEffect,
    name: [64]u8 = [_]u8{0} ** 64,
    dll_base: []const u8, // 状態ファイルの名前に使う
    editor: ?HWND = null,
    ins: [max_io][*]f32 = undefined,
    outs: [max_io][*]f32 = undefined,
};

var g_alloc: std.mem.Allocator = undefined;
var g_rate: f32 = 48000;
var g_block: i32 = shm.max_frames;
var g_plugins: [shm.max_plugins]Plugin = undefined;
var g_num: usize = 0;
var g_shared: ?*shm.Shared = null;
var g_event: ?HANDLE = null;
var g_quit = std.atomic.Value(bool).init(false);
// プラグインの入出力用の作業領域（チャンネルごとに max_frames）
var g_work: [shm.max_plugins][2][max_io][shm.max_frames]f32 = undefined;
var g_silence: [shm.max_frames]f32 = [_]f32{0} ** shm.max_frames;
var g_trash: [shm.max_frames]f32 = undefined;

fn hostCallback(eff: ?*vst2.AEffect, opcode: i32, index: i32, value: isize, ptr: ?*anyopaque, opt: f32) callconv(.c) isize {
    _ = eff;
    _ = index;
    _ = value;
    _ = opt;
    switch (opcode) {
        vst2.am_version => return 2400,
        vst2.am_get_sample_rate => return @intFromFloat(g_rate),
        vst2.am_get_block_size => return g_block,
        vst2.am_get_vendor_string, vst2.am_get_product_string => {
            if (ptr) |p| copyZ(@as([*]u8, @ptrCast(p))[0..64], "poket-stream-kit");
            return 1;
        },
        vst2.am_get_vendor_version => return 1,
        else => return 0,
    }
}

fn copyZ(dst: []u8, src: []const u8) void {
    const n = @min(dst.len - 1, src.len);
    @memcpy(dst[0..n], src[0..n]);
    dst[n] = 0;
}

fn zstr(buf: []const u8) []const u8 {
    return std.mem.sliceTo(buf, 0);
}

fn dispatch(eff: *vst2.AEffect, op: i32, index: i32, value: isize, ptr: ?*anyopaque, opt: f32) isize {
    return eff.dispatcher(eff, op, index, value, ptr, opt);
}

fn loadPlugin(path_w: [:0]const u16, dll_base: []const u8) !Plugin {
    const mod = LoadLibraryW(path_w.ptr) orelse return error.LoadLibraryFailed;
    const sym = GetProcAddress(mod, "VSTPluginMain") orelse GetProcAddress(mod, "main") orelse return error.NoEntry;
    const entry: vst2.MainEntry = @ptrCast(@alignCast(sym));
    const eff = entry(hostCallback) orelse return error.EntryReturnedNull;
    if (eff.magic != vst2.magic) return error.BadMagic;
    var p = Plugin{ .eff = eff, .dll_base = dll_base };
    _ = dispatch(eff, vst2.eff_open, 0, 0, null, 0);
    _ = dispatch(eff, vst2.eff_set_sample_rate, 0, 0, null, g_rate);
    _ = dispatch(eff, vst2.eff_set_block_size, 0, g_block, null, 0);
    _ = dispatch(eff, vst2.eff_get_effect_name, 0, 0, &p.name, 0);
    if (p.name[0] == 0) copyZ(&p.name, dll_base);
    return p;
}

fn resume_(p: *Plugin) void {
    _ = dispatch(p.eff, vst2.eff_mains_changed, 0, 1, null, 0);
    _ = dispatch(p.eff, vst2.eff_start_process, 0, 0, null, 0);
}

fn suspend_(p: *Plugin) void {
    _ = dispatch(p.eff, vst2.eff_stop_process, 0, 0, null, 0);
    _ = dispatch(p.eff, vst2.eff_mains_changed, 0, 0, null, 0);
}

// ---- 状態の保存と復元（exe の隣のファイル） ----

fn statePath(buf: []u8, dll_base: []const u8) ![]const u8 {
    var wbuf: [600]u16 = undefined;
    const n = GetModuleFileNameW(null, &wbuf, wbuf.len);
    if (n == 0 or n >= wbuf.len) return error.NoExePath;
    var exe_buf: [1200]u8 = undefined;
    const len = try std.unicode.utf16LeToUtf8(&exe_buf, wbuf[0..n]);
    const dir = std.fs.path.dirname(exe_buf[0..len]) orelse return error.NoExePath;
    return std.fmt.bufPrint(buf, "{s}\\psk-vst32-{s}.state", .{ dir, dll_base });
}

/// 形式: 先頭 1 バイトが 'C'（チャンク）または 'P'（つまみの値の並び・f32）。
fn saveState(p: *Plugin) void {
    var pbuf: [1400]u8 = undefined;
    const path = statePath(&pbuf, p.dll_base) catch return;
    const f = std.fs.createFileAbsolute(path, .{}) catch return;
    defer f.close();
    if (p.eff.flags & vst2.flags_program_chunks != 0) {
        var chunk: ?[*]u8 = null;
        const size = dispatch(p.eff, vst2.eff_get_chunk, 0, 0, @ptrCast(&chunk), 0);
        if (size > 0 and chunk != null) {
            f.writeAll("C") catch return;
            f.writeAll(chunk.?[0..@intCast(size)]) catch return;
            return;
        }
    }
    f.writeAll("P") catch return;
    var i: i32 = 0;
    while (i < p.eff.num_params) : (i += 1) {
        const v = p.eff.get_parameter(p.eff, i);
        f.writeAll(std.mem.asBytes(&v)) catch return;
    }
}

fn loadState(p: *Plugin) void {
    var pbuf: [1400]u8 = undefined;
    const path = statePath(&pbuf, p.dll_base) catch return;
    const data = std.fs.cwd().readFileAlloc(g_alloc, path, 16 << 20) catch return;
    defer g_alloc.free(data);
    if (data.len < 1) return;
    if (data[0] == 'C') {
        _ = dispatch(p.eff, vst2.eff_set_chunk, 0, @intCast(data.len - 1), @ptrCast(data[1..].ptr), 0);
    } else if (data[0] == 'P') {
        const n = @min((data.len - 1) / 4, @as(usize, @intCast(p.eff.num_params)));
        for (0..n) |i| {
            const v: f32 = @bitCast(std.mem.readInt(u32, data[1 + i * 4 ..][0..4], .little));
            p.eff.set_parameter(p.eff, @intCast(i), v);
        }
    }
}

// ---- info ----

fn cmdInfo(dll: []const u8) !void {
    const w = try std.unicode.utf8ToUtf16LeAllocZ(g_alloc, dll);
    var p = try loadPlugin(w, std.fs.path.stem(dll));
    const e = p.eff;
    var vendor: [64]u8 = [_]u8{0} ** 64;
    _ = dispatch(e, vst2.eff_get_vendor_string, 0, 0, &vendor, 0);
    std.debug.print("名前 {s} / 作者 {s} / ID 0x{x} / 版 {d}\n", .{ zstr(&p.name), zstr(&vendor), @as(u32, @bitCast(e.unique_id)), e.version });
    std.debug.print("入力 {d} / 出力 {d} / プログラム {d} / つまみ {d} / 遅延 {d} フレーム\n", .{ e.num_inputs, e.num_outputs, e.num_programs, e.num_params, e.initial_delay });
    std.debug.print("画面 {s} / processReplacing {s} / チャンク {s}\n", .{
        if (e.flags & vst2.flags_has_editor != 0) "あり" else "なし",
        if (e.process_replacing != null) "あり" else "なし",
        if (e.flags & vst2.flags_program_chunks != 0) "あり" else "なし",
    });
    var i: i32 = 0;
    while (i < e.num_params) : (i += 1) {
        var name: [64]u8 = [_]u8{0} ** 64;
        var disp: [64]u8 = [_]u8{0} ** 64;
        var label: [64]u8 = [_]u8{0} ** 64;
        _ = dispatch(e, vst2.eff_get_param_name, i, 0, &name, 0);
        _ = dispatch(e, vst2.eff_get_param_display, i, 0, &disp, 0);
        _ = dispatch(e, vst2.eff_get_param_label, i, 0, &label, 0);
        std.debug.print("  [{d}] {s:<10} 値 {d:.4}  表示 {s} {s}\n", .{ i, zstr(&name), e.get_parameter(e, i), zstr(&disp), zstr(&label) });
    }
    _ = dispatch(e, vst2.eff_close, 0, 0, null, 0);
}

// ---- serve: 音のスレッド ----

fn nowTicks() i64 {
    var t: i64 = 0;
    _ = QueryPerformanceCounter(&t);
    return t;
}

fn audioThread(_: ?*anyopaque) callconv(WINAPI) DWORD {
    var task: DWORD = 0;
    _ = AvSetMmThreadCharacteristicsW(std.unicode.utf8ToUtf16LeStringLiteral("Pro Audio"), &task);
    _ = SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
    var freq: i64 = 1;
    _ = QueryPerformanceFrequency(&freq);
    const s = g_shared.?;
    var last: u32 = shm.atomicLoad(&s.seq_out);
    while (!g_quit.load(.acquire)) {
        _ = WaitForSingleObject(g_event.?, 100);
        const seq = shm.atomicLoad(&s.seq_in);
        if (seq == last) continue;
        const t0 = nowTicks();
        const slot = seq & 1;
        const n: usize = @min(s.frames[slot], shm.max_frames);
        processChain(s, slot, n);
        last = seq;
        shm.atomicStore(&s.seq_out, seq);
        const us: u32 = @intCast(@divTrunc((nowTicks() - t0) * 1_000_000, freq));
        if (us > @atomicLoad(u32, &s.max_process_us, .monotonic)) @atomicStore(u32, &s.max_process_us, us, .monotonic);
        _ = @atomicRmw(u32, &s.helper_runs, .Add, 1, .monotonic);
    }
    return 0;
}

/// 入力（左右）をチェーンに通して out の slot に書く。モノラル入力のプラグインには左だけを渡す。
fn processChain(s: *shm.Shared, slot: u32, n: usize) void {
    var src_l: [*]f32 = &s.in[slot].l;
    var src_r: [*]f32 = &s.in[slot].r;
    for (g_plugins[0..g_num], 0..) |*p, pi| {
        const e = p.eff;
        const ni: usize = @intCast(@min(@max(e.num_inputs, 0), max_io));
        const no: usize = @intCast(@min(@max(e.num_outputs, 0), max_io));
        for (0..ni) |c| p.ins[c] = if (c == 0) src_l else if (c == 1) src_r else &g_silence;
        for (0..no) |c| p.outs[c] = &g_work[pi][1][c];
        if (e.process_replacing) |proc| {
            proc(e, &p.ins, &p.outs, @intCast(n));
        } else {
            for (0..no) |c| @memset(p.outs[c][0..n], 0);
        }
        if (no == 0) continue;
        src_l = p.outs[0];
        src_r = if (no >= 2) p.outs[1] else p.outs[0];
    }
    @memcpy(s.out[slot].l[0..n], src_l[0..n]);
    @memcpy(s.out[slot].r[0..n], src_r[0..n]);
}

// ---- serve: 画面のスレッド（頼みごと・プラグインの画面） ----

fn editorProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM) callconv(WINAPI) LRESULT {
    if (msg == WM_CLOSE) {
        for (g_plugins[0..g_num]) |*p| {
            if (p.editor == hwnd) {
                _ = dispatch(p.eff, vst2.eff_edit_close, 0, 0, null, 0);
                p.editor = null;
                saveState(p); // 画面を閉じた時点の設定を残す
            }
        }
        _ = DestroyWindow(hwnd);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

const editor_class = std.unicode.utf8ToUtf16LeStringLiteral("psk_vst32_editor");

fn openEditor(p: *Plugin) void {
    if (p.editor) |h| {
        _ = SetForegroundWindow(h);
        return;
    }
    if (p.eff.flags & vst2.flags_has_editor == 0) return;
    var title_buf: [80]u16 = undefined;
    const tlen = std.unicode.utf8ToUtf16Le(&title_buf, zstr(&p.name)) catch 0;
    title_buf[tlen] = 0;
    const style = WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    const hwnd = CreateWindowExW(0, editor_class, @ptrCast(&title_buf), style, 200, 200, 400, 300, null, null, GetModuleHandleW(null), null) orelse return;
    p.editor = hwnd;
    _ = dispatch(p.eff, vst2.eff_edit_open, 0, 0, hwnd, 0);
    var rect_ptr: ?*vst2.ERect = null;
    _ = dispatch(p.eff, vst2.eff_edit_get_rect, 0, 0, @ptrCast(&rect_ptr), 0);
    if (rect_ptr) |r| {
        var rc = RECT{ .left = 0, .top = 0, .right = r.right - r.left, .bottom = r.bottom - r.top };
        _ = AdjustWindowRectEx(&rc, style, 0, 0);
        _ = SetWindowPos(hwnd, null, 0, 0, rc.right - rc.left, rc.bottom - rc.top, SWP_NOMOVE | SWP_NOZORDER);
    }
    _ = ShowWindow(hwnd, SW_SHOW);
    _ = SetForegroundWindow(hwnd);
}

fn cmdServe(map_name: []const u8, event_name: []const u8, parent_pid: DWORD) !u8 {
    const mw = try std.unicode.utf8ToUtf16LeAllocZ(g_alloc, map_name);
    const ew = try std.unicode.utf8ToUtf16LeAllocZ(g_alloc, event_name);
    const map = OpenFileMappingW(FILE_MAP_ALL_ACCESS, 0, mw) orelse return 10;
    const view = MapViewOfFile(map, FILE_MAP_ALL_ACCESS, 0, 0, @sizeOf(shm.Shared)) orelse return 11;
    const s: *shm.Shared = @ptrCast(@alignCast(view));
    if (s.magic != shm.magic or s.version != shm.version) return 12;
    g_shared = s;
    g_event = OpenEventW(EVENT_ALL_ACCESS, 0, ew) orelse return 13;
    const parent = OpenProcess(SYNCHRONIZE, 0, parent_pid) orelse return 14;
    g_rate = @floatFromInt(s.sample_rate);
    g_block = @intCast(@min(s.max_block, shm.max_frames));

    const wc = WNDCLASSEXW{
        .cbSize = @sizeOf(WNDCLASSEXW), .style = 0, .lpfnWndProc = editorProc, .cbClsExtra = 0, .cbWndExtra = 0,
        .hInstance = GetModuleHandleW(null), .hIcon = null, .hCursor = LoadCursorW(null, 32512), .hbrBackground = null,
        .lpszMenuName = null, .lpszClassName = editor_class, .hIconSm = null,
    };
    _ = RegisterClassExW(&wc);

    // プラグインを読む（DLL の名前は状態ファイルの名前に使う）
    const count = @min(s.num_plugins, shm.max_plugins);
    var base_bufs: [shm.max_plugins][128]u8 = undefined;
    var total_latency: u32 = 0;
    for (0..count) |i| {
        const pw = std.mem.sliceTo(&s.plugin_path[i], 0);
        var u8buf: [1200]u8 = undefined;
        const ulen = std.unicode.utf16LeToUtf8(&u8buf, pw) catch 0;
        const stem = std.fs.path.stem(u8buf[0..ulen]);
        const bl = @min(stem.len, base_bufs[i].len);
        @memcpy(base_bufs[i][0..bl], stem[0..bl]);
        const pwz = try g_alloc.dupeZ(u16, pw);
        g_plugins[i] = loadPlugin(pwz, base_bufs[i][0..bl]) catch {
            s.error_plugin = @intCast(i);
            shm.atomicStore(&s.state, shm.state_failed);
            return 20;
        };
        loadState(&g_plugins[i]);
        resume_(&g_plugins[i]);
        copyZ(&s.plugin_name[i], zstr(&g_plugins[i].name));
        total_latency += @intCast(@max(g_plugins[i].eff.initial_delay, 0));
        g_num = i + 1;
    }
    s.total_latency = total_latency;

    const th = CreateThread(null, 0, audioThread, null, 0, null) orelse return 21;
    shm.atomicStore(&s.state, shm.state_ready);

    _ = SetTimer(null, 0, 20, null);
    var msg: MSG = undefined;
    var cmd_done = shm.atomicLoad(&s.cmd_done);
    while (GetMessageW(&msg, null, 0, 0) > 0) {
        if (msg.message == WM_TIMER and msg.hwnd == null) {
            if (WaitForSingleObject(parent, 0) == WAIT_OBJECT_0) break; // 本体が終わった
            const seq = shm.atomicLoad(&s.cmd_seq);
            if (seq != cmd_done) {
                const arg = s.cmd_arg;
                switch (s.cmd) {
                    shm.cmd_open_editor => if (arg < g_num) openEditor(&g_plugins[arg]),
                    shm.cmd_save_state => for (g_plugins[0..g_num]) |*p| saveState(p),
                    shm.cmd_quit => break,
                    else => {},
                }
                cmd_done = seq;
                shm.atomicStore(&s.cmd_done, seq);
            }
            for (g_plugins[0..g_num]) |*p| {
                if (p.editor != null) _ = dispatch(p.eff, vst2.eff_edit_idle, 0, 0, null, 0);
            }
            continue;
        }
        _ = TranslateMessage(&msg);
        _ = DispatchMessageW(&msg);
    }

    g_quit.store(true, .release);
    _ = WaitForSingleObject(th, 2000);
    for (g_plugins[0..g_num]) |*p| {
        if (p.editor) |h| {
            _ = dispatch(p.eff, vst2.eff_edit_close, 0, 0, null, 0);
            _ = DestroyWindow(h);
            p.editor = null;
        }
        saveState(p);
        suspend_(p);
        _ = dispatch(p.eff, vst2.eff_close, 0, 0, null, 0);
    }
    return 0;
}

pub fn main() !u8 {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    g_alloc = gpa.allocator();
    const args = try std.process.argsAlloc(g_alloc);
    if (args.len >= 3 and std.mem.eql(u8, args[1], "info")) {
        try cmdInfo(args[2]);
        return 0;
    }
    if (args.len >= 5 and std.mem.eql(u8, args[1], "serve")) {
        const pid = try std.fmt.parseInt(DWORD, args[4], 10);
        return cmdServe(args[2], args[3], pid);
    }
    std.debug.print("使い方: psk-vst32 info <dll> ／ psk-vst32 serve <共有メモリ名> <イベント名> <本体の pid>\n", .{});
    return 1;
}

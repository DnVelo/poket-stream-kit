//! 32bit の橋渡しの本体側（PSK_ENGINE §5.1）。exe の隣の psk-vst32.exe を起動し、共有メモリで音をやり取りする。
//! 受け渡しの約束は src/vst32/shm.zig。process は ASIO のコールバックから呼ぶ（待たない・確保しない）。
const std = @import("std");
const windows = std.os.windows;
const shm = @import("../vst32/shm.zig");

const WINAPI: std.builtin.CallingConvention = .winapi;
const HANDLE = windows.HANDLE;
const DWORD = windows.DWORD;
const BOOL = windows.BOOL;

const STARTUPINFOW = extern struct {
    cb: DWORD,
    lpReserved: ?[*:0]u16 = null,
    lpDesktop: ?[*:0]u16 = null,
    lpTitle: ?[*:0]u16 = null,
    dwX: DWORD = 0,
    dwY: DWORD = 0,
    dwXSize: DWORD = 0,
    dwYSize: DWORD = 0,
    dwXCountChars: DWORD = 0,
    dwYCountChars: DWORD = 0,
    dwFillAttribute: DWORD = 0,
    dwFlags: DWORD = 0,
    wShowWindow: u16 = 0,
    cbReserved2: u16 = 0,
    lpReserved2: ?*u8 = null,
    hStdInput: ?HANDLE = null,
    hStdOutput: ?HANDLE = null,
    hStdError: ?HANDLE = null,
};
const PROCESS_INFORMATION = extern struct { hProcess: HANDLE, hThread: HANDLE, dwProcessId: DWORD, dwThreadId: DWORD };

extern "kernel32" fn CreateFileMappingW(HANDLE, ?*anyopaque, DWORD, DWORD, DWORD, [*:0]const u16) callconv(WINAPI) ?HANDLE;
extern "kernel32" fn MapViewOfFile(HANDLE, DWORD, DWORD, DWORD, usize) callconv(WINAPI) ?*anyopaque;
extern "kernel32" fn UnmapViewOfFile(*const anyopaque) callconv(WINAPI) BOOL;
extern "kernel32" fn CreateEventW(?*anyopaque, BOOL, BOOL, [*:0]const u16) callconv(WINAPI) ?HANDLE;
extern "kernel32" fn SetEvent(HANDLE) callconv(WINAPI) BOOL;
extern "kernel32" fn CloseHandle(HANDLE) callconv(WINAPI) BOOL;
extern "kernel32" fn CreateProcessW(?[*:0]const u16, [*:0]u16, ?*anyopaque, ?*anyopaque, BOOL, DWORD, ?*anyopaque, ?[*:0]const u16, *STARTUPINFOW, *PROCESS_INFORMATION) callconv(WINAPI) BOOL;
extern "kernel32" fn WaitForSingleObject(HANDLE, DWORD) callconv(WINAPI) DWORD;
extern "kernel32" fn TerminateProcess(HANDLE, c_uint) callconv(WINAPI) BOOL;
extern "kernel32" fn GetExitCodeProcess(HANDLE, *DWORD) callconv(WINAPI) BOOL;
extern "kernel32" fn GetCurrentProcessId() callconv(WINAPI) DWORD;
extern "kernel32" fn GetModuleFileNameW(?*anyopaque, [*]u16, DWORD) callconv(WINAPI) DWORD;
extern "kernel32" fn Sleep(DWORD) callconv(WINAPI) void;

const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(std.math.maxInt(usize));
const PAGE_READWRITE: DWORD = 0x04;
const FILE_MAP_ALL_ACCESS: DWORD = 0x000F001F;
const CREATE_NO_WINDOW: DWORD = 0x08000000;
const STILL_ACTIVE: DWORD = 259;

pub const Bridge = struct {
    map: HANDLE,
    shared: *shm.Shared,
    event: HANDLE,
    proc: HANDLE,
    // 音のスレッドだけが触る
    seq: u32 = 0,
    pending: bool = false,
    // どのスレッドからでも読める統計
    misses: std.atomic.Value(u32) = .init(0),
    blocks: std.atomic.Value(u32) = .init(0),

    /// 補助を起動して、プラグインを読み終えるまで待つ（最大 15 秒）。音のスレッドからは呼ばない。
    pub fn start(alloc: std.mem.Allocator, plugin_paths: []const []const u8, sample_rate: u32, err_msg: []u8) !*Bridge {
        if (plugin_paths.len == 0 or plugin_paths.len > shm.max_plugins) return error.BadPluginCount;
        const pid = GetCurrentProcessId();
        var name_buf: [96]u8 = undefined;
        const map_name = try std.fmt.bufPrint(&name_buf, "Local\\psk_vst32_map_{d}", .{pid});
        const map_w = try std.unicode.utf8ToUtf16LeAllocZ(alloc, map_name);
        defer alloc.free(map_w);
        var ev_buf: [96]u8 = undefined;
        const ev_name = try std.fmt.bufPrint(&ev_buf, "Local\\psk_vst32_ev_{d}", .{pid});
        const ev_w = try std.unicode.utf8ToUtf16LeAllocZ(alloc, ev_name);
        defer alloc.free(ev_w);

        const size: DWORD = @intCast(@sizeOf(shm.Shared));
        const map = CreateFileMappingW(INVALID_HANDLE_VALUE, null, PAGE_READWRITE, 0, size, map_w) orelse return error.CreateFileMappingFailed;
        errdefer _ = CloseHandle(map);
        const view = MapViewOfFile(map, FILE_MAP_ALL_ACCESS, 0, 0, size) orelse return error.MapViewFailed;
        errdefer _ = UnmapViewOfFile(view);
        const s: *shm.Shared = @ptrCast(@alignCast(view));
        @memset(std.mem.asBytes(s), 0);
        s.magic = shm.magic;
        s.version = shm.version;
        s.sample_rate = sample_rate;
        s.max_block = shm.max_frames;
        s.num_plugins = @intCast(plugin_paths.len);
        for (plugin_paths, 0..) |p, i| {
            const n = try std.unicode.utf8ToUtf16Le(s.plugin_path[i][0 .. shm.max_path - 1], p);
            s.plugin_path[i][n] = 0;
        }
        const event = CreateEventW(null, 0, 0, ev_w) orelse return error.CreateEventFailed;
        errdefer _ = CloseHandle(event);

        // exe の隣の psk-vst32.exe
        var exe_w: [600]u16 = undefined;
        const n = GetModuleFileNameW(null, &exe_w, exe_w.len);
        if (n == 0 or n >= exe_w.len) return error.NoExePath;
        var exe_u8: [1200]u8 = undefined;
        const exe_len = try std.unicode.utf16LeToUtf8(&exe_u8, exe_w[0..n]);
        const dir = std.fs.path.dirname(exe_u8[0..exe_len]) orelse return error.NoExePath;
        const cmd = try std.fmt.allocPrint(alloc, "\"{s}\\psk-vst32.exe\" serve {s} {s} {d}", .{ dir, map_name, ev_name, pid });
        defer alloc.free(cmd);
        const cmd_w = try std.unicode.utf8ToUtf16LeAllocZ(alloc, cmd);
        defer alloc.free(cmd_w);
        var si = STARTUPINFOW{ .cb = @sizeOf(STARTUPINFOW) };
        var pi: PROCESS_INFORMATION = undefined;
        if (CreateProcessW(null, cmd_w, null, null, 0, CREATE_NO_WINDOW, null, null, &si, &pi) == 0) {
            _ = std.fmt.bufPrint(err_msg, "psk-vst32.exe を起動できません（exe の隣にあるか）\x00", .{}) catch {};
            return error.CreateProcessFailed;
        }
        _ = CloseHandle(pi.hThread);
        errdefer {
            _ = TerminateProcess(pi.hProcess, 1);
            _ = CloseHandle(pi.hProcess);
        }

        var waited: u32 = 0;
        while (waited < 15000) : (waited += 20) {
            const st = shm.atomicLoad(&s.state);
            if (st == shm.state_ready) break;
            if (st == shm.state_failed) {
                _ = std.fmt.bufPrint(err_msg, "プラグイン {d}（{s}）を読めません\x00", .{ s.error_plugin + 1, plugin_paths[s.error_plugin] }) catch {};
                return error.PluginLoadFailed;
            }
            var code: DWORD = 0;
            if (GetExitCodeProcess(pi.hProcess, &code) != 0 and code != STILL_ACTIVE) {
                _ = std.fmt.bufPrint(err_msg, "psk-vst32.exe が終了しました（終了コード {d}）\x00", .{code}) catch {};
                return error.HelperExited;
            }
            Sleep(20);
        } else {
            _ = std.fmt.bufPrint(err_msg, "psk-vst32.exe の準備が 15 秒で終わりません\x00", .{}) catch {};
            return error.HelperTimeout;
        }

        const self = try alloc.create(Bridge);
        self.* = .{ .map = map, .shared = s, .event = event, .proc = pi.hProcess };
        return self;
    }

    /// 終了を頼み、最大 3 秒待って片付ける（補助は状態を保存してから終わる）。
    pub fn stop(self: *Bridge, alloc: std.mem.Allocator) void {
        self.command(shm.cmd_quit, 0);
        if (WaitForSingleObject(self.proc, 3000) != 0) _ = TerminateProcess(self.proc, 1);
        _ = CloseHandle(self.proc);
        _ = CloseHandle(self.event);
        _ = UnmapViewOfFile(self.shared);
        _ = CloseHandle(self.map);
        alloc.destroy(self);
    }

    pub fn command(self: *Bridge, cmd: u32, arg: u32) void {
        const s = self.shared;
        s.cmd = cmd;
        s.cmd_arg = arg;
        shm.atomicStore(&s.cmd_seq, shm.atomicLoad(&s.cmd_seq) +% 1);
    }

    pub fn pluginName(self: *const Bridge, i: usize) []const u8 {
        return std.mem.sliceTo(&self.shared.plugin_name[i], 0);
    }

    pub fn totalLatency(self: *const Bridge) u32 {
        return self.shared.total_latency;
    }

    /// 音のスレッド: 前のブロックの結果を out へ返し、今のブロックを補助へ渡す（1ブロック遅れ）。
    /// 前の結果が間に合っていなければ無音を返して数える（処理前の声は漏らさない）。
    pub fn process(self: *Bridge, in_l: []const f32, in_r: []const f32, out_l: []f32, out_r: []f32) void {
        const s = self.shared;
        const n = @min(in_l.len, shm.max_frames);
        if (self.pending and shm.atomicLoad(&s.seq_out) == self.seq) {
            const slot = self.seq & 1;
            @memcpy(out_l[0..n], s.out[slot].l[0..n]);
            @memcpy(out_r[0..n], s.out[slot].r[0..n]);
        } else {
            @memset(out_l[0..n], 0);
            @memset(out_r[0..n], 0);
            if (self.pending) _ = self.misses.fetchAdd(1, .monotonic);
        }
        self.seq +%= 1;
        const slot = self.seq & 1;
        @memcpy(s.in[slot].l[0..n], in_l[0..n]);
        @memcpy(s.in[slot].r[0..n], in_r[0..n]);
        s.frames[slot] = @intCast(n);
        shm.atomicStore(&s.seq_in, self.seq);
        _ = SetEvent(self.event);
        self.pending = true;
        _ = self.blocks.fetchAdd(1, .monotonic);
    }

    /// 補助の1回の処理の最大（µs）を読み、0 に戻す。
    pub fn takeMaxProcessUs(self: *Bridge) u32 {
        return @atomicRmw(u32, &self.shared.max_process_us, .Xchg, 0, .monotonic);
    }
};

//! 64bit の本体と 32bit の補助プログラム（psk-vst32）が共有するメモリの配置（PSK_ENGINE §5.1・32bit の橋渡し）。
//! 両方のプロセスで同じ配置になるよう、ポインタを含めず固定の大きさの型だけで組む。
//!
//! 受け渡しの約束（音のスレッドは待たない・PSK_ENGINE §4）:
//!   本体は ASIO の1ブロックごとに、入力を slot[seq & 1] に書いて seq_in = seq にし、イベントを立てる。
//!   補助は起きたら seq_in の最新を処理して out の同じ slot に書き、seq_out = seq にする。
//!   本体は次のブロックで seq_out が前回の seq に追いついていれば、その出力を使う（1ブロック遅れ）。
//!   追いついていなければ無音にして数える（処理前の声を漏らさない）。
const std = @import("std");

pub const magic: u32 = 0x3233_5650; // 'PV32'
pub const version: u32 = 1;
pub const max_frames = 4096;
pub const max_plugins = 4;
pub const max_path = 520; // UTF-16 の文字数

pub const state_starting: u32 = 0;
pub const state_ready: u32 = 1;
pub const state_failed: u32 = 2;

// 本体 → 補助の頼みごと（音のスレッドとは別。補助の画面のスレッドが拾う）
pub const cmd_none: u32 = 0;
pub const cmd_open_editor: u32 = 1; // arg = プラグインの番号
pub const cmd_save_state: u32 = 2; // 各プラグインの状態を補助がファイルへ保存する
pub const cmd_quit: u32 = 3; // 状態を保存して終わる

pub const Slot = extern struct {
    l: [max_frames]f32,
    r: [max_frames]f32,
};

pub const Shared = extern struct {
    magic: u32,
    version: u32,
    sample_rate: u32,
    max_block: u32,
    num_plugins: u32,
    state: u32, // state_*（補助が書く）
    error_plugin: u32, // 失敗したプラグインの番号（state_failed のとき）
    total_latency: u32, // プラグインが申告した遅延の合計（フレーム・補助が書く）

    frames: [2]u32, // slot ごとのフレーム数
    seq_in: u32, // 本体が最後に書いた番号
    seq_out: u32, // 補助が最後に処理し終えた番号
    helper_runs: u32, // 補助が処理した回数（統計）
    max_process_us: u32, // 補助の1回の処理の最大（統計・本体が 0 に戻す）

    cmd: u32,
    cmd_arg: u32,
    cmd_seq: u32, // 本体が頼むたびに増やす
    cmd_done: u32, // 補助が処理し終えた cmd_seq

    plugin_path: [max_plugins][max_path]u16, // 0 終端
    plugin_name: [max_plugins][64]u8, // 補助が書く（0 終端）

    in: [2]Slot,
    out: [2]Slot,
};

pub fn atomicLoad(p: *const u32) u32 {
    return @atomicLoad(u32, p, .acquire);
}

pub fn atomicStore(p: *u32, v: u32) void {
    @atomicStore(u32, p, v, .release);
}

comptime {
    // 32bit と 64bit で配置が変わらないこと（u32・u16・u8・f32 だけで組んでいる）
    std.debug.assert(@alignOf(Shared) == 4);
}

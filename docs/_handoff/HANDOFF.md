# 引き継ぎ（1枚だけ・書き直して使う）

- 向き: **WIN4 → 次のセッション（WIN4 か X390）**（2026-12-06）
- ブランチ: `ccr-6b121841-2ht3dr`

## 今回の依頼
「**SSL 12 と GPD WIN4 で動くようにしたい**」（2026-12-06 ユーザー）。**本番も X390＋Play! 3 と WIN4＋SSL 12 の両方が対象**。

## WIN4 でやったこと
- `zig build`・`zig build test` が通った。ASIO（SSL ASIO Driver 1）は最小の 16 フレームで音切れなし。
- 橋渡しの毎秒10回の音切れを直した（`PSK_REVIEW_P1_WIN4_SSL12 §4`）。Output 7/8・5/6 で音切れ 0 回・水位は目標どおり。
- 門番フックの呼び出しを、途中でフォルダを移ったセッションでも動くようにした（`PSK_IMPLEMENTATION_STATUS §3`）。

- rovee を 32bit の橋渡し（`psk-vst32.exe`）でマイクの経路に通した（`PSK_ENGINE §5.3`）。ASIO は 64 フレーム以上で使う。

## 残り（次の一手）
0. テスト配信の続き（`PSK_IMPLEMENTATION_STATUS §1.5b`）: OBS の同期オフセットを決める → T-De-Esser（FL Studio での設定が要る）→ ミキサー画面。ノイズ除去は当面 OBS の RNNoise（RX 8 のホストは後回し）。
1. 配信（OBS の録画）で映像と音が同期するか。本ツール側は約 91ms、OBS の音モニター経由は約 482ms と実測済み（`PSK_REVIEW_P1_WIN4_SSL12 §1.1`）。ずれは OBS の同期オフセットで合わせられるか。
2. X390＋Play! 3 での確認（`PSK_IMPLEMENTATION_STATUS §1.6`）。
- ⚠ WIN4 は再起動で画面が出ないことがある＝再起動を挟む作業は避ける（記憶 `win4-reboot-graphics-risk`）。
- ⚠ SSL の ASIO は FL Studio・SSL 360° が開いていると掴まれて開けない（記憶 `audio-asio-lowlatency`）。

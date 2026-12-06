# 引き継ぎ（1枚だけ・書き直して使う）

- 向き: **クラウド → WIN4**（2026-12-06）
- ブランチ: `ccr-6b121841-2ht3dr`（`git fetch` してこのブランチを取り込む）

## WIN4 の Claude Code に最初に貼る一言
```
poket-stream-kit の続きを、この GPD WIN4 でやります。
リポジトリは https://github.com/DnVelo/poket-stream-kit です（D:\GAMES\poket-stream-kit に無ければ clone してください。git は D:\tools\git\bin\git.exe、Zig は C:\Zig\zig.exe）。
git fetch してブランチ ccr-6b121841-2ht3dr を取り込み、CLAUDE.md → PSK_README.md → docs/_handoff/HANDOFF.md の順に読んで、HANDOFF の「WIN4 でやること」から進めてください。
SSL 12 を挿してあり、FL Studio と SSL 360° は閉じてあります。返答は日本語でお願いします。
```

## 今回の依頼
「**SSL 12 と GPD WIN4 で動くようにしたい**」（2026-12-06 ユーザー）。**本番も X390＋Play! 3 と WIN4＋SSL 12 の両方が対象**（同日の回答）。まず P1（`psk-p1` / `psk-p1-gui`）を WIN4＋SSL 12 で動かす。

## クラウド側でやったこと
- **出力チャンネルの組を選べるようにした**（コマンド版 `--out-ch <左のch>`・画面版「出力チャンネル」）。SSL 12 は 1-2 がモニターで、ヘッドホン A／B に何が届くかは SSL 360° 側で決まる。ドライバが返す出力名を並べる。
- ビルドの CPU 指定を **`x86_64_v3`**（AVX2 世代）に。X390（i5-10210U）と WIN4（Ryzen）の両方で動く共通の水準。
- 偽 ASIO ドライバを 4入力・6出力にした（出力の組の選択を試すため）。
- `zig build test` は通過・Windows 向けのクロスビルドは通過。
- 🔴 **Wine での通しは未確認**（新しいクラウド環境で Wine が起動直後に落ち、直す前に WIN4 へ移ることになった）。

## WIN4 でやること（次の一手）
1. `git fetch` → `ccr-6b121841-2ht3dr` を取り込む。
2. `zig build`（WIN4 では素のビルドでよい＝その機械の CPU 向けになる）→ `zig-out/bin/psk-p1-gui.exe`。
3. **FL Studio と SSL 360° を閉じてから**起動する（開いていると SSL の ASIO を掴まれて開けない＝Gear-vk の記憶 `audio-asio-lowlatency`）。
4. ドライバ「SSL 12 ASIO」→ 出力チャンネルでヘッドホンに届く組を選ぶ → 開始。声がヘッドホンへ返るか・CABLE Output に入るか・バッファを詰めたときの音切れ・共有テスト（SSL 12 の Windows 側スピーカー）を見る。
5. 結果（`psk-p1.log`）を `docs/4_reviews/` に記録し、`PSK_IMPLEMENTATION_STATUS §2` を更新する。
- ⚠ WIN4 は再起動で画面が出ないことがある＝再起動を挟む作業は避ける（記憶 `win4-reboot-graphics-risk`）。

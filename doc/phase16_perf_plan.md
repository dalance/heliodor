# Phase 16 性能向上計画

## 1. 目的

Phase 15 で作った新コア (W2 既定、W4) の IPC を、同じクラスの公開コアの水準に近づける。Phase 15 は構造と検証を優先し、性能は旧コア比で問わなかった。その結果、分岐予測は bimodal のまま、予測器の強化 (大域履歴、TAGE、間接分岐予測) は M3 で計画だけ立てて残っている。

Phase 15 の原則 (パラメータ化、1 概念 1 モジュール、DEAD scaffolding を持たない、RAM の分類規則) はそのまま守る。性能のための機構も、構成値と導出値で表し、観測用のイベントと検査器を持つ。

## 2. 現状 (2026-11-24、master `478ef00d`)

CoreMark は `-O2 -march=rv64imafdc` (B 拡張なし)。1 iteration と 10 iteration の差から 1 iteration 分の定常状態を出した。

| 構成 | cycle / iteration | 命令 / iteration | IPC | CoreMark/MHz |
|---|---|---|---|---|
| W2 | 319,188 | 329,214 | 1.03 | 3.13 |
| W4 | 261,449 | 329,214 | 1.26 | 3.82 |

W2 の CoreMark (1 iteration) の性能イベント:

- 1 命令も retire しない cycle が全体の 43 % (165,227 / 384,010)。
- 分岐予測の外れ (`cm.mispred`) が 8,696 回で 23.2 MPKI。外れ 1 回あたり retire 0 の cycle は最大で約 19。
- dcache の miss は 16 回で、CoreMark ではメモリ系はほとんど効かない。
- walk による rename の回復 (`rob.walk`) が 4,732 cycle。

公開されている値 (CoreMark/MHz、ビルド条件はそろっていない): Rocket 2.2、BOOMv2 (gshare) 3.2、Cortex-A9 3.6、Cortex-A15 4.7、SweRV EH2 4.9、SiFive U74 5.1、Graviton (A72 相当) 5.8、SonicBOOM (TAGE) 6.2、XuanTie C910 7.1、Skylake 7.5。BOOMv2 から SonicBOOM で SPEC06 の IPC は 0.42 から 0.86 になり、主な寄与は TAGE と L0 BTB である。

## 3. 目標

【決定】(2026-11-24、ユーザ) 2 段階の目標とする。値は今の CoreMark のバイナリ (1 iteration 329k 命令) での IPC と、その換算の CoreMark/MHz。

| 構成 | 現状 | 第 1 目標 | 第 2 目標 |
|---|---|---|---|
| W2 | IPC 1.03 (3.1) | IPC 1.35 (約 4.1) | IPC 1.6 (約 5、U74 や A15 の水準) |
| W4 | IPC 1.26 (3.8) | IPC 1.7 (約 5.2) | IPC 2.0 (約 6、SonicBOOM の水準) |

第 1 目標は方向予測の強化と予測外れの回復の短縮で届く範囲、第 2 目標はそれに front end の帯域と back end の改善を足して届く範囲と見積もる。目標は P0 の測定で確かめ直す。

## 4. 評価の方法

- 主な指標は CoreMark の定常状態の IPC (W2、W4)。Dhrystone、fpmm、spmv を補助に使う。
- 公開値と比べるための別ビルド (`-O3` と B 拡張を使う、公開値に近い条件) を用意する。命令数が変わるので、IPC と CoreMark/MHz を両方記録する。
- Linux の boot の cycle 数は指標にしない。timer の tick に量子化され、一定の変更でも数十万 cycle 動く。回帰の検出だけに使う。
- 各機構は、建てる前に天井を測る。理想化した機構 (例: 完全な方向予測) に置き換えて IPC がどれだけ伸びるかを測り、それに見合う機構だけを建てる。

## 5. 手順

| # | 手順 | 内容 |
|---|---|---|
| P0 | 計測の土台 | CoreMark の複数 iteration の bench を足す。公開値と比べる条件のビルドを足す。retire 0 の cycle を原因別 (front end が空、予測外れの回復中、ROB の先頭が実行待ち、load 待ち、資源の満杯) に数える CPI スタックのイベントと集計を足す。分岐の種類別の外れの数 (条件分岐、間接、return、BTB に無い) を数える。完全な方向予測、完全な BTB、0 cycle の redirect などの天井の測定の口を足す (観測用なので `HELIODOR_OBS` の下)。 |
| P1 | 方向予測 | 大域履歴 (`bp_hist`) と TAGE 系の方向予測 (`bp_dir`、base は bimodal か gshare)。設計書 §F の M3 の計画 (meta と checkpoint の形、学習は meta から行う) に従う。履歴の定義 (block 単位で bubble を許すか、1 block 遅れの履歴か) は P0 の測定で決める。 |
| P2 | 予測外れの代金 | redirect から fetch の再開までの段数、分岐の解決の早さ、rename の checkpoint の数 (walk での回復を減らす)。 |
| P3 | 間接分岐と return | ITTAGE 系の間接分岐予測 (`bp_ind`)。保留していた RAS の改善 (Phase 15 の J と M)。 |
| P4 | front end の帯域 | taken 分岐の 1 cycle の泡を L0 BTB か next-line 予測で消す。W4 で 1 cycle に 2 block を取る。 |
| P5 | back end | issue port の構成、load-use のレイテンシ、IQ の分け方。P0 の CPI スタックで効くと分かったものだけ。 |
| P6 | メモリ系 | L1D の prefetch、MSHR の数、L2 の miss と uncached の経路を tag の結果の前に出す案 (Phase 15 の MS で後に回したもの)。spmv と boot で効く。 |

P1 と P2 を先に入れ、P3 と P4 を続ける。P5 と P6 は P0 の内訳で効くと分かった分だけ入れる。

## 6. ゲート

- 予測器と front end の変更は retire の流れを変えないので、GL-B の record 列と hash は一致したままでなければならない。cycle 数は変わる。
- 各手順で G0、cbench (W2、W4)、GL-B、N=1 と N=2 の boot、hvlinux を回す。メモリ系に触れる P6 では N=4 の boot も回す。
- 新しい機構は観測用のイベントを持ち、発火の行列 (`test/gates/fire_matrix.txt`) に行を足す。
- 合成で規模を確かめる (Vivado、`synth/vivado/`)。予測器の表は RAM の分類規則に従う。

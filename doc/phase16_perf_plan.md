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
| P1.5 | straddle | block の末尾をまたぐ 32-bit の制御 op を、次の block の入口 (carry) で予測できるようにする。P0 で追加 (§7.6)。 |
| P2 | 予測外れの代金 | redirect から fetch の再開までの段数、分岐の解決の早さ、rename の checkpoint の数 (walk での回復を減らす)。 |
| P3 | 間接分岐と return | ITTAGE 系の間接分岐予測 (`bp_ind`)。保留していた RAS の改善 (Phase 15 の J と M)。 |
| P4 | front end の帯域 | taken 分岐の 1 cycle の泡を L0 BTB か next-line 予測で消す。W4 で 1 cycle に 2 block を取る。 |
| P5 | back end | issue port の構成、load-use のレイテンシ、IQ の分け方。P0 の CPI スタックで効くと分かったものだけ。 |
| P6 | メモリ系 | L1D の prefetch、MSHR の数、L2 の miss と uncached の経路を tag の結果の前に出す案 (Phase 15 の MS で後に回したもの)。spmv と boot で効く。 |

P1、P1.5、P2 を先に入れ、P3 と P4 を続ける。P5 に入る前に、load-use のレイテンシを 1 サイクル縮める oracle で天井を測る。P5 と P6 は P0 の内訳で効くと分かった分だけ入れる。

## 6. ゲート

- 予測器と front end の変更は retire の流れを変えないので、GL-B の record 列と hash は一致したままでなければならない。cycle 数は変わる。
- 各手順で G0、cbench (W2、W4)、GL-B、N=1 と N=2 の boot、hvlinux を回す。メモリ系に触れる P6 では N=4 の boot も回す。
- 新しい機構は観測用のイベントを持ち、発火の行列 (`test/gates/fire_matrix.txt`) に行を足す。
- 合成で規模を確かめる (Vivado、`synth/vivado/`)。予測器の表は RAM の分類規則に従う。

## 7. P0 の結果 (2026-11-26、branch `phase16/perf`)

### 7.1 計測の土台

- CoreMark のイメージを GCC 16 (固定した toolchain) で 4 つ作り直した: `coremark` (-O2、`rv64imafdc`、1 iteration)、`coremark10` (同じビルドで 10 iteration)、`coremark_o3` と `coremark_o3_10` (-O3、`rv64gc_zba_zbb_zbs`)。後者は公開値に近い条件として -O3 と B 拡張 (Zba、Zbb、Zbs) だけを足した。`-funroll-all-loops` などの追加の flag は、典型と言える出典を確かめられないので入れていない。bench は `test_cbench_{w2,w4}_{coremark10,coremark_o3,coremark_o3_10}`。
- 1 iteration のイメージが変わったので、1 iteration の値が変わった: W2 341,194 サイクル / 343,861 命令 (IPC 1.008)、W4 281,741 サイクル (IPC 1.220)。旧イメージは 384,011 / 374,358。定常状態 (10 と 1 の差 / 9) は §2 の手測りと一致した (W2 319,188 サイクル / 329,214 命令)。
- CPI スタック: `cpi_obs` (`CorePerf.cpi`)。毎サイクルを 1 つの class に入れる (分類は設計書 §C.10)。分岐の種類別の外れ: `CmPerf.mis_br/mis_jal/mis_jalr/mis_ret` と `BtbPerf.cold`。集計は `test/gates/perf_report.py` (`--pair` で定常状態)。
- 予測の天井: `bp_oracle` (trace 駆動、`HELIODOR_OBS` の下で `BP_ORACLE` が 0 でないときだけ実体化)。trace は `test_orc_trace_<prog>` の retire trace から `test/gates/bp_trace.py` で作る。mode は dir (BTB が slot を持つ条件分岐の方向)、cond (すべての条件分岐、target 込み)、all (すべての制御 op)。bench は `tb/test_core_oracle.veryl`。0 サイクルの redirect の天井は作っていない (設計書 §C.10 の理由)。

### 7.2 定常状態の性能

| 構成 | ビルド | cycle / iteration | 命令 / iteration | IPC | CoreMark/MHz |
|---|---|---|---|---|---|
| W2 | -O2 (基準) | 319,188 | 329,214 | 1.031 | 3.13 |
| W4 | -O2 (基準) | 261,449 | 329,214 | 1.259 | 3.82 |
| W2 | -O3 + B | 398,409 | 304,628 | 0.765 | 2.51 |
| W4 | -O3 + B | 326,160 | 304,628 | 0.934 | 3.07 |

-O3 + B は命令が 7.5 % 減るのに 25 % 遅い。原因は分岐で、block 境界をまたぐ 32-bit の制御 op (straddle) が 28.6 MPKI の PdRedirect (V4) を起こし、外れが 36 MPKI に倍増している (下表)。公開値との比較に使う前に、straddle の扱いを直す必要がある。

### 7.3 CPI スタック (サイクルに占める %)

CM は CoreMark -O2。「定常」は 10 と 1 iteration の差、CM1 は 1 iteration 全体。

| class | W2 CM 定常 | W2 CM1 | W2 O3 定常 | W2 dhry | W2 fpmm | W2 spmv | W4 CM 定常 | W4 CM1 | W4 O3 定常 | W4 dhry | W4 fpmm | W4 spmv |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| IPC | 1.031 | 1.008 | 0.765 | 0.977 | 1.447 | 0.902 | 1.259 | 1.220 | 0.934 | 1.278 | 1.752 | 1.151 |
| base | 59.5 | 58.2 | 45.7 | 57.2 | 80.0 | 47.5 | 48.2 | 46.8 | 38.7 | 48.9 | 57.1 | 34.2 |
| fe_mis | 10.2 | 10.3 | 14.7 | 12.1 | 1.1 | 0.4 | 10.9 | 10.9 | 13.9 | 4.9 | 1.2 | 0.4 |
| fe_pdr | 0.0 | 0.0 | 1.7 | 0.4 | 0.0 | 0.0 | 0.0 | 0.1 | 2.0 | 0.0 | 0.0 | 0.0 |
| fe_flush | 0.0 | 0.0 | 0.2 | 1.5 | 0.0 | 0.0 | 0.1 | 0.1 | 0.3 | 3.9 | 0.0 | 0.0 |
| fe_ic | 0.0 | 0.4 | 0.0 | 0.1 | 0.0 | 0.4 | 0.0 | 0.5 | 0.0 | 0.2 | 0.0 | 0.5 |
| fe_other | 0.0 | 0.1 | 0.1 | 0.8 | 0.0 | 0.1 | 0.0 | 0.1 | 0.0 | 0.0 | 0.0 | 0.1 |
| ld_mem | 0.0 | 0.2 | 0.0 | 0.1 | 11.4 | 42.8 | 0.0 | 0.2 | 0.0 | 0.1 | 24.9 | 54.9 |
| ld_other | 21.1 | 20.8 | 27.4 | 8.4 | 6.1 | 5.6 | 29.4 | 28.7 | 32.3 | 10.0 | 10.5 | 2.8 |
| st | 5.2 | 5.7 | 6.5 | 7.7 | 0.3 | 2.0 | 6.1 | 7.1 | 8.4 | 19.3 | 1.2 | 4.5 |
| long | 0.0 | 0.0 | 0.0 | 6.3 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 8.5 | 0.0 | 0.0 |
| exec | 4.1 | 4.2 | 3.6 | 5.2 | 1.0 | 1.1 | 5.3 | 5.5 | 4.2 | 3.2 | 5.1 | 2.6 |
| cm_other | 0.0 | 0.0 | 0.1 | 0.4 | 0.0 | 0.0 | 0.0 | 0.0 | 0.1 | 1.0 | 0.0 | 0.0 |

(`fe_tlb` と `cm_st` はどれも 0.0)

### 7.4 予測外れの内訳 (MPKI)

| 種類 | W2 CM 定常 | W2 CM1 | W2 O3 定常 | W2 dhry | W2 fpmm | W2 spmv | W4 CM 定常 | W4 CM1 | W4 O3 定常 | W4 dhry | W4 fpmm | W4 spmv |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| retire した外れの全体 | 17.32 | 18.75 | 36.31 | 22.85 | 2.96 | 22.28 | 16.83 | 18.48 | 30.06 | 11.49 | 2.98 | 22.07 |
| 条件分岐 | 17.01 | 18.33 | 29.52 | 9.49 | 2.96 | 22.17 | 16.53 | 18.06 | 26.61 | 5.73 | 2.98 | 21.96 |
| うち BTB に slot が無い (cold) | 0.00 | 0.70 | 0.00 | 0.05 | 0.17 | 1.94 | 0.00 | 0.80 | 0.00 | 0.05 | 0.19 | 2.04 |
| JAL (straddle) | 0.09 | 0.09 | 3.38 | 5.70 | 0.00 | 0.00 | 0.09 | 0.09 | 1.69 | 1.90 | 0.00 | 0.00 |
| 間接 JALR | 0.01 | 0.02 | 0.00 | 0.00 | 0.00 | 0.00 | 0.01 | 0.03 | 0.00 | 0.00 | 0.00 | 0.00 |
| return | 0.21 | 0.30 | 3.42 | 7.66 | 0.00 | 0.11 | 0.21 | 0.31 | 1.75 | 3.86 | 0.00 | 0.11 |
| PdRedirect: BTB に無い JAL (V5) | 0.16 | 1.72 | 0.02 | 8.27 | 0.01 | 1.41 | 0.60 | 2.42 | 0.22 | 2.66 | 0.02 | 2.47 |
| PdRedirect: straddle の exit (V4) | 5.48 | 5.21 | 28.62 | 11.31 | 0.00 | 0.00 | 4.44 | 4.23 | 17.86 | 1.88 | 0.00 | 0.00 |

(PdRedirect の V1、V2、V3 はどれも 0)

### 7.5 予測の天井 (CoreMark -O2、定常状態)

| 構成 | 予測器 | cycle / iteration | IPC | CoreMark/MHz | 外れ MPKI | fe_mis (%) |
|---|---|---|---|---|---|---|
| W2 | 現状 (bimodal) | 319,188 | 1.031 | 3.13 | 17.32 | 10.2 |
| W2 | dir | 247,753 | 1.329 | 4.04 | 4.75 | 3.4 |
| W2 | cond | 247,751 | 1.329 | 4.04 | 4.75 | 3.4 |
| W2 | all | 244,843 | 1.345 | 4.08 | 4.54 | 3.1 |
| W4 | 現状 (bimodal) | 261,449 | 1.259 | 3.82 | 16.83 | 10.9 |
| W4 | dir | 191,431 | 1.720 | 5.22 | 3.71 | 4.0 |
| W4 | cond | 191,425 | 1.720 | 5.22 | 3.71 | 4.0 |
| W4 | all | 189,323 | 1.739 | 5.28 | 3.50 | 3.9 |

- 天井でも条件分岐の外れが W2 4.45、W4 3.41 MPKI 残る。oracle は straddle の op を exit にできない (extract が V4 で落とす) ので、残りは taken の straddle 条件分岐である。現状の条件分岐の外れのうち約 26 % (W2 1,464 / 5,602 回 / iteration) は、方向予測器では直せない。
- dir と cond はほぼ同じで、定常状態では BTB に無い条件分岐 (cold) は効かない。all との差も小さい (return と間接分岐は CoreMark ではほぼ外れない)。
- 方向予測を完全にすると、fe_mis の減少 (W2 10.2 → 3.4 %) に加え、ld_other と st も減る (W2 ld_other 67k → 44k サイクル)。間違った path の load と store が資源を占めなくなるためと読む。

### 7.6 読みと目標の見直し

- 最大の項目は方向予測 (P1)。完全な方向予測の天井は W2 IPC 1.33、W4 1.72 で、第 1 目標 (1.35 / 1.7) とほぼ同じ高さにある。実際の TAGE は天井の一部しか取れないので、P1 だけでは第 1 目標に届かない。straddle 以外の条件分岐の外れ (W2 で約 12.5 MPKI) の 6-8 割を直せると仮定した見込み (推定) は、W2 IPC 1.20-1.28、W4 1.50-1.62。
- straddle の扱いが第 2 の項目として現れた。block の末尾をまたぐ 32-bit の制御 op は予測できず (V4)、taken なら必ず外れる。CoreMark -O2 で 5.5 MPKI の V4、条件分岐の外れの約 1/4。-O3 + B と Dhrystone では支配的で (V4 28.6 / 11.3 MPKI、straddle の JAL が call の RAS の push を落とし return の外れ 3.4 / 7.7 MPKI も生む)、公開値に近い条件の比較はこれを直さないと意味が無い。P1 の前か同時に、straddle の op を次の block の入口 (carry) で予測できるようにする手順を足すことを提案する (P1.5、front end)。
- P2 (回復) で取れるのは fe_mis の残りで、天井の状態で W2 3.4 %、W4 4.0 %。現状のまま P2 だけを入れても fe_mis 10 % の一部 (外れ 1 回あたり約 5.7 サイクルが隠れずに見えている) で、段を 2-3 減らして fe_mis が 3 割ほど減ると見て W2 で約 3 %。P1 の後では効きが小さくなる。
- 予測と無関係に大きいのは `ld_other` (W2 21 %、W4 29 %): ROB の先頭が load で、dcache は idle。load-to-use のレイテンシか、load の issue が遅いことを示す。完全な予測の下でも 18 % (W2) / 28 % (W4) 残り、W4 では最大の項目になる。第 2 目標には P5 (load-use のレイテンシ) が要る。
- 目標の見直しの提案: 第 1 目標 (W2 1.35、W4 1.7) は「P1 + straddle + P2」で届く範囲とし、P1 単独の目標とはしない。第 2 目標 (1.6 / 2.0) は予測の天井 (1.33 / 1.72) を超えるので、P5 の load 経路 (ld_other) と P4 の帯域が必須で、P0 の時点ではその上限は測れていない。P5 に入る前に、load-use レイテンシを 1 サイクル減らす oracle で天井を測る。

【決定】(2026-11-26、ユーザ) 上の提案を採る。P1.5 を手順に足し、第 1 目標は P1 + P1.5 + P2 で届く範囲として扱う。

## 8. P1 の結果 (2026-11-26、branch `phase16/perf`)

### 8.1 履歴の定義を trace モデルで決めた

P0 の oracle の trace (`test/hex/orc/coremark{,10}.orc.hex`) を Python の TAGE モデル (`test/gates/bp_model.py`) に流し、定常状態 (10 と 1 iteration の差) の条件分岐の外れを比べた。block 境界をまたぐ 32-bit の分岐 (straddle) は方向予測では直らないので、taken なら外れとして別に数えた。commit での更新の遅れ (16 分岐) を入れても値はほとんど変わらない (下は遅れ 16)。

| 予測器 | 外れ MPKI | うち straddle | straddle 以外 |
|---|---|---|---|
| bimodal | 16.04 | 4.45 | 11.59 |
| TAGE 4 表、cond の outcome を 1 bit ずつ入れる大域履歴、長さ 8/16/32/64 | 5.57 | 4.45 | 1.12 |
| TAGE 4 表、taken の exit だけで更新する path history (1 bit shift)、長さ 8/16/32/64 | 5.46 | 4.45 | 1.01 |
| 同、2 bit shift、長さ 16/32/64/128 | 5.44 | 4.45 | 1.00 |
| 同、2 bit shift、6 表 8..128 | 5.40 | 4.45 | 0.95 |

モデルの bimodal (16.0) は実機 (17.0) に、straddle の 4.45 は P0 の oracle の残り (4.45) に合っている。taken だけで更新する path history は、古典的な大域履歴と同じ精度が出る。この定義では not-taken の block が履歴を変えず、taken の block の後には元から 1 サイクルの bubble がある。そのため、計画で比べるつもりだった「block ごとに bubble を払う」と「1 block 遅れの履歴」のどちらも要らない (設計書 §F.4 の【決定】)。表を増やしても 0.05 MPKI しか減らないので、4 表、1 bit shift、64 bit の履歴を採った。

### 8.2 建てたもの

- `bp_dir` (新規): TAGE。4 表 × 1024 行、tag 9 bit、3-bit counter、1-bit useful。行は bp_btb の slot ごとの sub-entry を持ち、1 回の読みで block 全体を覆う。sub-entry の tag には slot の offset を XOR し、slot が別の分岐に移っても前の予測を引き継がない。base は bp_btb の slot の 2-bit counter。新しく割り当てた弱い provider は alt に従う。外れたら provider より長い表の空き 1 つに割り当て、空きが無ければ長い表の useful を落とす。学習は meta と ckpt の履歴から行い、表を読み直さない。リセット後 1024 サイクルで valid を掃く。
- `bpu`: path history のレジスタ `hist_q` (64 bit) と recover での復元。`PredMeta` = `{DirMeta, BtbMeta}`、`PredCkpt` = `{hist, RasCkpt}` (W2 41 / 132 bit、W4 63 / 133 bit)。
- `bp_btb`: slot の方向を `bp_dir` から受ける (`i_s_tk`)。
- イベント `front.dir.{prov,mis,alloc,afail}` (`DirPerf`) を発火の行列と `perf_report.py` に足した。

### 8.3 性能

CoreMark の定常状態 (§7.2 と同じ測り方):

| 構成 | ビルド | P0 IPC | P1 IPC | 天井 (dir) | CoreMark/MHz | 条件分岐の外れ MPKI (P0 → P1) |
|---|---|---|---|---|---|---|
| W2 | -O2 | 1.031 | 1.298 | 1.329 | 3.94 | 17.01 → 5.58 |
| W4 | -O2 | 1.259 | 1.668 | 1.720 | 5.07 | 16.53 → 4.62 |
| W2 | -O3 + B | 0.765 | 0.888 | | 2.91 | 29.52 → 18.50 |
| W4 | -O3 + B | 0.934 | 1.157 | | 3.80 | 26.61 → 13.92 |

- 天井までの伸びしろのうち W2 で 90 %、W4 で 89 % を取った。残る条件分岐の外れの大半は straddle (V4、W2 4.94 / W4 3.24 MPKI) で、TAGE の方向の外れは W2 1.13、W4 1.21 MPKI。
- fe_mis は W2 10.2 → 3.9 %、W4 10.9 → 4.5 %。CPI スタックの最大項目は ld_other (W2 18.4 %、W4 28.2 %) になった。

他の bench (1 回の実行全体の IPC、P0 → P1): dhrystone W2 0.977 → 1.102、W4 1.278 → 1.452。fpmm W2 1.447 → 1.482、W4 1.752 → 1.807。spmv W2 0.902 → 0.910、W4 1.151 → 1.160。悪化したものは無い。

### 8.4 ゲート

すべて pass、`fell_back` 0。boot のサイクル数は CLAUDE.md 記載値 (P1 以前) との比。

| ゲート | 結果 | サイクル |
|---|---|---|
| G0 (`veryl test`) | 874 pass / 0 fail | |
| GL-B (`test_w2_linux_boot_lockstep`) | pass、mismatch 0 (retire stream は不変) | 14,619,969 → 13,039,687 (−10.8 %) |
| N=1 boot (`test_soc_linux_boot`) | pass | 14,695,563 → 13,070,000 (−11.1 %) |
| hvlinux (`test_soc_hvlinux`) | pass | 18,792,075 → 17,284,911 (−8.0 %) |
| N=2 SMP boot (`test_soc_smp_linux_boot_2hart`) | pass | 19,446,659 → 17,705,739 (−9.0 %) |
| W4 N=2 SMP boot (`test_w4_smp_linux_boot_2hart`) | pass | 15,235,699 (W4 は予測器の slot が 3 本で W2 と形が違うので足した) |

`fire_check.py` (G0 + boot 3 本) は全行 ok。`front.dir.*` は G0 で prov 2,106,079、mis 60,659、alloc 35,462、afail 940。

### 8.5 規模 (Vivado、`core_w2`、`fae0861b` との比)

| 項目 | P0 | P1 | 差 |
|---|---|---|---|
| LUT | 306,295 | 308,997 | +2,702 (+0.9 %) |
| FF | 95,261 | 98,213 | +2,952 (+3.1 %) |
| Block RAM tile | 25.5 | 29.5 | +4 |

`bp_dir` 自体は LUT 1,034 (うち LUTRAM 768)、FF 81、RAMB 8。`bpu` の残り (履歴の hash) が LUT +252。残りの差は PRED_META と PRED_CKPT を広げたことで、それを持つ FTQ と分岐の checkpoint の側に出る。

## 9. P1.5 の結果 (2026-11-26、branch `phase16/perf`)

### 9.1 建てたもの

straddle する taken exit を予測できるようにした。op の持ち主は下半分の block のまま変えず、bpu がその block の次に carry block を enqueue する。carry block は次の整列 block を fetch するだけで自分の op を持たず、同じ target へ exit する (設計書 §F.7 の【決定】(Phase 16 P1.5))。

- BTB の cond slot に `s_rvc` を足し、`exit_foff = NH-1` の exit が 16-bit か 32-bit かを区別する。tail slot は既存の `t_rvc` を使う。
- `BlockPred` に `str` (exit が straddle し carry block が続く) と `carry` (carry block)、`PdInfo` に `str` (位置 NH-1 で 32-bit の op が始まる) を足した。
- bpu は straddle の taken exit を出したら、taken の bubble のサイクルに carry block を enqueue する。bubble は増えない。
- extract は `pred.str` のある straddle の exit を認め、carry block で carry の op に `pred_taken` を付けて出す。種別は下半分から決め (`pd.cfi[NH-1]` は direct の CFI か NONE)、target は BRU が照合する。JALR の straddle は今までどおり予測しない (V4)。
- ftq は carry block の update を出さない。
- 副次の修正: 以前は straddle する op の `pd.cfi` が NONE だったので、BTB の slot が学習のたびに消え、straddle する JAL_CALL の recover で RAS の push が落ちていた (§7.6 の return の外れの元)。下半分から種別を決めるようにしたので、これも直った。
- event `front.carry` (carry block が straddle の op を完成させた) と `front.carry_nop` (carry block に完成させる op が無かった) を足した。

### 9.2 性能

CoreMark の定常状態:

| 構成 | ビルド | P1 IPC | P1.5 IPC | CoreMark/MHz | 条件分岐の外れ MPKI (P1 → P1.5) | 予測した straddle の exit (/kI) |
|---|---|---|---|---|---|---|
| W2 | -O2 | 1.298 | 1.438 | 4.37 | 5.58 → 1.19 | 4.56 |
| W4 | -O2 | 1.668 | 1.845 | 5.60 | 4.62 → 1.26 | 3.54 |
| W2 | -O3 + B | 0.888 | 1.410 | 4.63 | 18.50 → 1.45 | 20.95 |
| W4 | -O3 + B | 1.157 | 1.746 | 5.73 | 13.92 → 1.39 | 15.49 |

- 第 1 目標 (W2 1.35、W4 1.7) を -O2 と -O3 + B の両方で超えた。P0 で測った完全な方向予測の天井 (W2 1.33 / W4 1.72) は straddle を含んでいたので、それも超える。
- 外れはほぼ TAGE の方向の外れだけになった (W2 1.18 MPKI)。straddle の JAL と return の外れは 0、V4 も 0、`carry_nop` も 0。
- fe_mis は W2 0.66 %、W4 0.68 % で、P2 (回復の短縮) で取れる量はもう小さい。CPI スタックの最大項目は ld_other (W2 17.4 %、W4 28.8 %)。

他の bench (1 回の実行全体の IPC、P1 → P1.5): dhrystone W2 1.102 → 1.430、W4 1.452 → 1.661。fpmm (W2 1.482、W4 1.807) と spmv (W2 0.910、W4 1.160) はサイクルまで同じ。

### 9.3 ゲート

すべて pass、`fell_back` 0。boot のサイクル数は P1 (§8.4) との比。

| ゲート | 結果 | サイクル |
|---|---|---|
| G0 (`veryl test`) | 874 pass / 0 fail | |
| GL-B (`test_w2_linux_boot_lockstep`) | pass、mismatch 0 (retire stream は不変) | 13,039,687 → 11,551,191 (−11.4 %) |
| N=1 boot (`test_soc_linux_boot`) | pass | 13,070,000 → 11,563,365 (−11.5 %) |
| hvlinux (`test_soc_hvlinux`) | pass | 17,284,911 → 15,410,225 (−10.8 %) |
| N=2 SMP boot (`test_soc_smp_linux_boot_2hart`) | pass | 17,705,739 → 15,559,344 (−12.1 %) |
| W4 N=2 SMP boot (`test_w4_smp_linux_boot_2hart`) | pass | 15,235,699 → 14,539,539 (−4.6 %) |

`fire_check.py` (G0 + boot 3 本) は全行 ok。新しい行 `front.carry` は G0 で 126。

### 9.4 規模 (Vivado、`core_w2`、P1 `057210a7` との比)

| 項目 | P1 | P1.5 | 差 |
|---|---|---|---|
| LUT | 308,997 | 308,025 | −972 (−0.3 %) |
| FF | 98,213 | 98,488 | +275 |
| Block RAM tile | 29.5 | 29.5 | 0 |

## 10. load-use の天井と ld_other の内訳 (2026-11-26)

P2 は fe_mis が 0.7 % まで下がったので後回しにし (ユーザ決定)、P5 の前の oracle と内訳を先に取った。

### 10.1 oracle: m1 段を畳む

memory pipe の m1 (TLB、PMP/PMA) のレジスタを素通しにし、`LD_LAT` と `NP_RESP_LAT` を 1 減らし、`mem_port_arb` の NP token を 1 段短くした (commit しない実験パッチ)。load の select から consumer の select までが 5 → 4 サイクルになる。W2 の arch (229 本) と bench 14 本は pass。

| 構成 | ビルド | P1.5 IPC | oracle IPC | CoreMark/MHz | ld_other |
|---|---|---|---|---|---|
| W2 | -O2 | 1.438 | 1.516 (+5.4 %) | 4.37 → 4.60 | 17.4 → 12.7 % |
| W4 | -O2 | 1.845 | 1.999 (+8.4 %) | 5.60 → 6.07 | 28.8 → 22.9 % |
| W2 | -O3 + B | 1.410 | 1.495 | 4.63 → 4.91 | 15.3 → 12.2 % |
| W4 | -O3 + B | 1.746 | 1.911 | 5.73 → 6.27 | 26.2 → 21.4 % |

他の bench は +0.3 〜 2 %。

### 10.2 ld_other の内訳 (`LdWhy`)

`cpi_obs` に、ld_other のサイクルで ROB 先頭の load がどこにいるかを数える `o_ldw` を足した (観測専用。memory IQ の最古の待ちエントリと LQ の先頭を見る)。CoreMark 定常、全サイクルに対する割合:

| 区分 | W2 -O2 | W4 -O2 | W2 -O3 + B | W4 -O3 + B |
|---|---|---|---|---|
| pipe (memory pipe の中) | 10.3 % | 20.2 % | 9.7 % | 18.4 % |
| done (LQ は完了、ROB の完了は次のサイクル) | 7.1 % | 8.4 % | 5.5 % | 7.5 % |
| iq_sel (IQ で未選択) | 0.03 % | 0.17 % | 0.10 % | 0.26 % |
| ready、park、fence | 0 | 0 | 0 | 0 |

- ld_other はほぼすべて「発行済みで結果を待つ先頭の load」で、発行口の競合、再実行、park は効いていない。先頭の load の発行が遅いのは、そのアドレスが先行する load の値に依存するためと読む。
- 効くのは load のレイテンシだけで、1 サイクルあたり W2 約 +5 %、W4 約 +8 %。W2 の第 2 目標 1.6 には約 2 サイクルが要る。
- dcache は 16 KiB 4-way で 1 way が 4 KiB (INDEX_W 6 + line 64 B) なので、index がページ内 offset に収まり、VA で dcache を引き始めて TLB と並べる VIPT 化に alias の問題が無い。10.1 の oracle はこの形に当たる。

### 10.3 P5 の順序 (提案)

1. VIPT 化で m1 段を消す (−1 サイクル)。
2. 2 サイクル目の候補 (投機 wakeup、load の ROB 完了を 1 サイクル早める) を oracle で値付けしてから選ぶ。

## 11. P5a VIPT の結果 (2026-11-27、branch `phase16/perf`)

### 11.1 建てたもの

dcache の index (INDEX_W 6 + line 64 B) がページ内 offset に収まるので、dcache を VA で引き始め、TLB と PMP/PMA の判定を同じサイクルに並べた (設計書 §L.2 の【決定】(Phase 16 P5))。

- `mem_pipe` の `u_m2` を素通しにし、m1 と m2 を 1 段にした。load の select から consumer の select までが 5 → 4 サイクル。
- `LD_LAT` と `NP_RESP_LAT` を `2 + RESP_LAT` にし、`mem_port_arb` の NP token を 2 段にした (slot は grant の 2 サイクル後)。

### 11.2 露見した潜在バグとその修正

タイミングが 1 サイクル縮んだことで、G0 の 4 本 (`test_w2_smp_ad_2hart`、`test_w4_smp_ad_2hart`、`test_axi_ad_reorder`、`test_lsu`) が落ちた。1 と 2 は VIPT 以前からある RTL の穴、3 は harness の前提で、VIPT 自体の誤りではない。

1. 同じ hart の AMO と投機 walk の A bit 更新が同じ PTE の dword で交差する。atomic の watch と PTW の clean はどちらも line の離脱 (inv、evict、probe) しか見ておらず、同じ hart の別クライアントの排他書き込みを見ていなかった。walker が読み、AMO が書き、walker が古い値で上書きして AMO の結果が消える。修正: dcache が STORE_EXCL の通ったクライアント (one-hot) と line を `o_xw_np` / `o_xw_line` で出し、atomic の watch と 2 本の walker の clean が自分以外の書き込みを見る。
2. PTW の REQ 状態で `w_wr_q && !clean` が `mem_acc` より優先していた。grant を受けたサイクルに clean が落ちると WAIT へ進まずに読み直しへ戻り、要求が二重になって応答の id がずれる (`chk_ptw` bit 3)。修正: `mem_acc` を先に見て必ず WAIT へ進める。取り下げは slot 側が既に扱っている。
3. `test_lsu` の harness が atomic の slot を grant の 3 サイクル後と決め打ちしていた。遅延の段を `at_g_q` にし、probe を入れる位相を 0 〜 3 で振る。atomic の稀な事象 (fail、watch、backoff) は刺激を変えるたびに構成ごとに出たり消えたりしたので、読みと書きの間の窓を狙う低頻度の probe を足し、各構成 4 seed (`h6` 〜 `h9` を追加) にした。

### 11.3 性能

CoreMark の定常状態は §10.1 の oracle と同値 (W2 -O2 1.438 → 1.516、W4 -O2 1.845 → 1.999)。CoreMark/MHz は W2 4.60、W4 6.07。修正 (§11.2) の前後で boot のサイクル数は同じ。

### 11.4 ゲート

すべて pass、`fell_back` 0。サイクルは P1.5 (§9.3) との比。

| ゲート | 結果 | サイクル |
|---|---|---|
| G0 (`veryl test`) | 874 pass / 0 fail | |
| GL-B (`test_w2_linux_boot_lockstep`) | pass、mismatch 0、hash `60e504ab77211f61` (不変) | 11,551,191 → 11,065,191 (−4.2 %) |
| N=1 boot (`test_soc_linux_boot`) | pass | 11,563,365 → 11,057,220 (−4.4 %) |
| hvlinux (`test_soc_hvlinux`) | pass | 15,410,225 → 14,999,441 (−2.7 %) |
| N=2 SMP boot (`test_soc_smp_linux_boot_2hart`) | pass | 15,559,344 → 14,900,664 (−4.2 %) |
| W4 N=2 SMP boot (`test_w4_smp_linux_boot_2hart`) | pass | 14,539,539 → 13,873,539 (−4.6 %) |

`fire_check.py` (G0 + boot 3 本) は `dc.ev_skid` の 1 行だけ 0。done の event が同じサイクルの fill の event の後ろで skid に待たされる偶然の一致で、P1.5 の G0 でも 1 回しか出ていなかった。skid の論理は変えていない。matrix のもう一方の gate `act:w2` は ACT の image が揃っていないので回していない。

### 11.5 規模とタイミング (Vivado、`core_w2`、`5811edf4` との比)

| 項目 | 基準 | VIPT | 差 |
|---|---|---|---|
| LUT | 308,759 | 308,416 | −343 |
| FF | 98,440 | 97,897 | −543 |
| Block RAM tile | 29.5 | 29.5 | 0 |

10 ns の制約で見た最悪経路は両方とも同じ VU → VRF の経路 (slack −12.497 ns) で、VIPT は CP を動かさない。LSU 側では、dcache data の write enable に入る最悪経路が 6.41 → 9.10 ns (24 → 34 段)、LQ が 7.67 → 8.23 ns に伸びた。どちらも CP の経路より短い。

## 12. load レイテンシの 2 サイクル目の oracle (2026-11-27)

VIPT の後、load の select から consumer の select までは 4 サイクル。2 サイクル目の候補を 2 つの oracle で値付けした (どちらも commit しない実験パッチ)。

- O1 (ROB の完了を早める): mem pipe が R で例外の無い load の完了を ROB に直接渡し、ROB の done を W ではなく R の edge で立てる。§10.2 の done (LQ は完了、ROB の完了は次のサイクル) の区分を消す形。
- O2 (m0 も畳む): `u_m1` も素通しにし、AGU、翻訳、dcache の要求を 1 サイクルにする。`LD_LAT` と `NP_RESP_LAT` は `1 + RESP_LAT`、NP の slot は grant の次のサイクル。load-use は 3 サイクルになり、ROB の完了も同じだけ早まる。

CoreMark の定常状態 (IPC):

| 構成 | ビルド | VIPT | O1 | O2 |
|---|---|---|---|---|
| W2 | -O2 | 1.516 | 1.516 (+0.0 %) | 1.583 (+4.4 %) |
| W4 | -O2 | 1.999 | 1.999 (+0.0 %) | 2.152 (+7.6 %) |
| W2 | -O3 + B | 1.495 | 1.496 | 1.572 (+5.1 %) |
| W4 | -O3 + B | 1.911 | 1.912 | 2.080 (+8.8 %) |

- O1 は効かない。先頭の load が早く retire しても、後続の consumer は値を待つので、待ちのサイクルが次の op に移るだけになる。§10.2 の done の区分は帰属の付け替えで、レバーではない。
- 2 サイクル目の価値はすべて consumer への値の到着にある。実装は 2 通り。
  - 投機 wakeup: hit の判定の前に起こし、R の応答を consumer へ bypass する。miss のときは取り消しと再発行が要る。
  - O2 をそのまま実装する: 実装は小さく、gate は bench 14 本と spmv の lockstep を通った。
- O2 の Vivado (`core_w2`、VIPT との比): LUT 308,416 → 309,130 (+714)、FF 97,897 → 97,418 (−479)、BRAM は同じ。最悪経路は VU → VRF (−12.497 ns) のままで変わらない。LSU では、BRU の kill から dcache data の write enable までの経路が 9.10 → 11.51 ns に、LQ への経路が 8.23 → 10.56 ns に伸び、10 ns を超える。
- W2 の第 2 目標 1.6 には O2 でも届かない (1.583)。残りは別のレバーが要る。

## 13. P5b (m0 を畳む) を保留し、周波数へ切り替える (2026-11-27)

### 13.1 P5b の実装と結果

§12 の O2 をそのまま実装した (`/tmp/p16_p5b_m0fold.patch`、commit しない)。`u_m1` を外して m0、m1、m2 を 1 サイクルにし、NP の token を 1 段にした。`test_lsu` の probe の位相は grant のサイクルを 0 にし、読みと書きの間の probe を 1/4 に上げた。

- G0 874 pass、GL-B pass (mismatch 0、hash `60e504ab77211f61`)、N=1 boot、hvlinux、N=2 SMP boot は pass。W4 N=2 と bench は、保留を決めた時点で止めた。
- boot のサイクル (VIPT との比): GL-B 11,065,191 → 10,652,390 (−3.7 %)、N=1 11,057,220 → 10,651,387 (−3.7 %)、hvlinux 14,999,441 → 14,708,909 (−1.9 %)、N=2 14,900,664 → 14,255,564 (−4.3 %)。
- CoreMark は §12 の O2 と同じ (W2 1.583、W4 2.152)。

### 13.2 周波数で見た比較

Vivado (`core_w2`、10 ns の制約、合成後) で、終点のユニットごとの最悪の経路を比べた (終点ごとに 1 本、30,000 本)。

| 終点 | P5b (ns) | VIPT (ns) | 始点 |
|---|---|---|---|
| VRF | 22.50 | 22.50 | VU |
| VU の中 (FP の累算) | 18.91 | 18.91 | VU |
| 実行ポートの FMISC | 16.23 | 16.23 | io の WB から bypass |
| sb | 13.44 | 11.03 | P5b は BRU の WB の bypass、VIPT は `debug_mode` |
| atomic | 12.52 | 10.14 | 同上 |
| dcache | 11.73 | 9.32 | 同上 |
| walker 2 本 | 11.39 | 8.95 以下 | 同上 |
| mem pipe、RS、IQ、VU adapter | 11.6 〜 12.1 | 11.0 〜 12.1 | VU の命令 FIFO |
| 上以外 | 11.35 以下 | 8.95 以下 | |

- VIPT では、VU、FMISC、sb、atomic を切れば残りは 9 ns 以下で、10 ns (100 MHz) が届く距離にある。
- P5b は LSU の 1 段を 11.7 〜 13.4 ns にし、周期の床を約 11 ns から 13.4 ns に上げる。W2 で時間あたりの性能を比べると、VU と FMISC を切った後で P5b は 1.583 / 13.4 ns、VIPT は 1.516 / 11.0 ns で、VIPT が約 17 % 上回る。
- 決定 (ユーザ承認): P5b は採らずに VIPT で止め、先に周期を詰める。順序は VU と VRF、FMISC、sb と atomic (`debug_mode` からの経路)、その後に 10 ns を確かめ、load-use の 1 サイクルは投機 wakeup で取り戻す。

## 14. 周期の短縮 (2026-11-27、branch `phase16/perf`)

### 14.1 方針

目的は 10 ns に収めることではなく、一般的な構成と比べて不自然に長い経路を削り、妥当な構成に近づけることにした (ユーザ方針)。IQ の wakeup、LSU の m0、RS のように一般的な構成どおりの経路は、10 ns を少し超えても対象にしない。

### 14.2 変更

| 対象 | 変更 | レイテンシ |
|---|---|---|
| VU viota | 直列の累算を並列の popcount に | 不変 |
| VU の FP の取り込み | 結果を登録してから取り込む段を追加。FETCH で取った要素値で推定、変換、merge、整数リダクションを計算 | VU の FP 要素ごとに +1 |
| FMISC | `fp_misc` と `fp_cvt` を 2 段に | `LAT_FMISC` 1 → 2 |
| FP の加算、乗算、FMA | 正規化と丸めの間にレジスタ (NORM) | `LAT_FMA` 2 → 3 (全演算が 3 段目で丸める)。VU では FADD/FMUL/FMA を 1 サイクル余分に保持 |
| fround | 加算 2 回の技法をやめ、小数部をマスクして整数部を増やす専用の経路に | `LAT_FDIV` (最小) 6 → 4 |
| VU のスカラ値 | PRF の読み値を登録する (ヘッドが前のサイクルから同じで準備済みのときだけ有効) | .vx などでヘッドに来てから +1 |
| VALU | 拡幅と縮小も FETCH 段に入れ、積和の vd も FETCH で取る。乗算は MUL 段で各レーンの符号なし積を登録し、次のサイクルで符号補正、丸め、飽和、加減算 | 拡幅と縮小のステップごとに +1、乗算系のグループごとに +1 |
| fpu_wrap | `HAS_FROUND` を追加し、FROUND を発行しない VU で fround の経路を畳む | 不変 |

### 14.3 結果

Vivado (`core_w2`、10 ns の制約、合成後)、終点のユニットごとの最悪の経路。

| 終点 | VIPT (ns) | 後 (ns) | 後の始点 |
|---|---|---|---|
| VRF | 22.50 | 8.18 | VU のヘッド命令 |
| VU の中 | 18.91 | 9.41 | FETCH で取った要素値 |
| 実行ポート | 16.23 | 10.14 | io の WB から FMA の第 1 段への bypass |
| mem pipe | 12.07 | 9.87 | `pmpaddr` |
| RS | 11.63 | 9.43 | `pmpaddr` |
| vua | 11.61 | 8.09 | VU のヘッド命令 |
| sb | 11.03 | 8.97 | `debug_mode` |
| IQ | 10.99 | 9.55 | flush の kill |
| atomic | 10.14 | 8.44 | `debug_mode` |
| 上以外 | 9.32 以下 | 8.85 以下 | |

- 最悪は 10.14 ns (bypass から FMA の第 1 段) で、一般的な構成どおりの経路なので対象外とした。それ以外は 9.9 ns 以下。
- LUT 308.4k → 294.8k (−4.4 %)、FF 97.9k → 99.5k (+1.6 %)、DSP 349 → 124、BRAM 29.5 で不変。DSP が減ったのは、VALU の各関数が別々に持っていた乗算器が SEW ごとに 1 組にまとまったため。

### 14.4 IPC

- CoreMark (W2、W4、-O3+B を含む) と Dhrystone のサイクルは VIPT と完全に一致した。
- fpmm は W2 +2.2 %、W4 +1.5 %、spmv は W2 +0.7 % (サイクル)。FMA 3 段と FMISC 2 段の分で、一般的な段数にした代価である。
- ベンチはベクタ命令を使わないので、VU の段の追加はここに現れない。

### 14.5 Veryl のバグ

ジェネリックモジュールの中で、ジェネリック関数が別のジェネリック関数を呼ぶと、呼ばれた側の実体が SV に出力されなかった (ネイティブのシミュレータは正しく動くので G0 は通り、Vivado だけが失敗した)。veryl の clone の branch `fix/nested-generic-function-affiliation` で修正した (analyzer が内側の実体を外側の関数の実体に所属させていた)。

## 15. BTB と TAGE の SRAM 化 (2026-11-27)

- SRAM にする配列は L2 のデータとタグ、icache のデータ、dcache のデータ、BTB、TAGE とした (ユーザ決定)。dcache と icache のタグは SRAM にしない。前の 4 つはすでに専用のモジュールで、ロジックと混在していたのは BTB と TAGE だけだった。
- 汎用の `sram_1r1w` (DEPTH、WIDTH、登録読み、書き 1 本、リセットなし、同じ行の読み書きは旧値) を追加した。ASIC の流れではこのモジュールだけを同じ名前とポートのマクロ用ラッパーに差し替える。
- 形は論理的に自然な深さと幅にする方針だが、1 行 = 1 エントリでフィールドをビットマスクで書く形は、Vivado がビット単位のマスクを推論できず (8 か 9 ビット単位のバイト書き込みだけ)、4096 行 × 92 ビットで URAM 92 個になった。そこで、別々に書くフィールドの組ごとに 1 つの `sram_1r1w` とした (ユーザ決定)。BTB は valid とタグ、末尾スロットの valid、末尾スロットの残り、スロットごとの 4 組。TAGE はテーブルとスロットごとに valid とタグ、カウンタ、useful。
- 結果: G0 874 pass、cbench のサイクルは全ベンチで不変、BRAM 29.5 と URAM 1 で不変、LUT +24。
- VALU の乗算段と合わせたゲート: G0 874 pass、N=1 lockstep (hash `60e504ab77211f61` で不変)、N=1 11,060,000、hvlinux 14,999,441、N=2 14,680,064、W4 N=2 13,631,488 で、どれも前と同じサイクル。

## 16. 投機 wakeup (2026-11-28、branch `phase16/perf`)

### 16.1 仕組み

- load は m2 (VIPT で m1 と m2 を畳んだ段) で、hit が確定する前に consumer を wake する。V で hit とデータの可否 (`e_ok`) を決め、外れたら R で cancel を出す。
- 投機の出所はビットマスク `SpecMask` で表す。ビットは mem pipe ごとに 2 本 (`2*M + ph`、`ph` はコアのサイクル偶奇)。cancel は `SpecRes {res, cancel}` で全体に配り、`res` は今のサイクルで結果が決まるビット、`cancel` はそのうち外れたもの。
- マスクは ready ビットと一緒に運ぶ。busy_table、dispatch、IQ のソース、IQ の grant、実行ポートの select 時の wake、mem pipe の m0 がマスクを持ち、`res` で決まったビットは各段で落とす。
- cancel を受けたら、IQ と busy_table は ready ビットを落とし、ISSUED のエントリは WAIT に戻る。実行ポートと mem pipe の m0 は該当する op を捨てる (解放しない)。
- hole fill の wake (np) は投機 wake より優先する。値はあるが確定した wake を出していない op (`r_nowk`) は READY に戻して再発行する。
- WB のパケットは R で組合せで出す (`LD_LAT` を 2+`RESP_LAT` から 1+`RESP_LAT` に)。

### 16.2 FP の load

- FP の load は `late` wake とし、consumer は 1 サイクル後に PRF から読む。FP のソースは mem pipe の WB から bypass しない。
- 理由: mem pipe の WB から FMA の第 1 段への経路が 11.04 ns になったため。動的なクラス判定ではマルチプレクサが残るので、FMA と FDIV には mem pipe を含まない `bypass_fp` を使う。

### 16.3 結果

CoreMark の定常 IPC (10 回と 1 回の差)。

| | VIPT 後 (f14) | 投機 wakeup | m0 畳み込み oracle (§12) |
|---|---|---|---|
| W2 | 1.516 | 1.582 | 1.583 |
| W4 | 1.999 | 2.145 | 2.152 |

- サイクル: CoreMark -O3+B は W2 −4.9 %、W4 −7.4 %。Dhrystone は W2 −0.6 %、W4 −6.6 %。spmv −0.7 %。fpmm は f14 とほぼ同じ (FP の load は late wake のため)。命令数はすべて一致。
- Vivado (`core_w2`): LUT 294.8k → 297.4k (+0.9 %)、FF 99.5k → 100.0k、BRAM 29.5 で不変。
- 終点ごとの最悪は IQ の 10.05 ns (flush の kill → RS → IQ の select → grant → select 時の wake → srdy) で、wakeup と select のループに投機マスクの判定が加わった分。一般的な構成どおりの経路なので対象外とした。実行ポートは 10.14 → 9.72 ns、それ以外は 9.87 ns 以下。
- G0 874 pass。
- ゲート (サイクル、前 → 後): N=1 lockstep 11,065,191 → 10,787,976 (hash `60e504ab77211f61` で不変)、N=1 11,060,000 → 10,790,000、hvlinux 14,999,441 → 14,812,929、N=2 14,900,664 → 14,358,303、W4 N=2 13,873,539 → 13,193,709、litmus N=4 4,410,400、N=4 19,545,803。すべて pass。

## 17. SRAM モジュールの統一 (2026-11-29)

- 書き込みマスク付きの `sram_1r1w_wm` (DEPTH、WIDTH、マスク単位 UNIT、ほかは `sram_1r1w` と同じ) を追加し、SRAM にする配列はすべて `sram_1r1w` か `sram_1r1w_wm` を通るようにした。テクノロジーの流れではこの 2 つだけをマクロのラッパーに差し替える。
- L2 のタグは `sram_1r1w`、L2 のデータ (UNIT 8)、icache のデータ (UNIT 64)、dcache のデータ (UNIT 8) は `sram_1r1w_wm`。L2 のタグと dcache のデータの同じ行の読み書きの転送は、SRAM の外 (`l2_tag_bank`、`dcache_bank`) に残した。
- dcache のデータは、転送のマルチプレクサが配列の読みとレジスタの間にあったため、これまで Vivado では LUTRAM になっていた。転送を外に出したので SDP の BRAM になった (`core_w2` で BRAM 29.5 → 61.5、LUT 297.4k → 292.4k、FF +266、タイミングは不変)。64 行と浅いので FPGA では BRAM を余らせるが、SRAM としての形はこれが正しい。
- `soc_w2_l2` では上の配列と BTB、TAGE がすべて SDP として推論された (LUT 303.0k、FF 108.0k、BRAM 95.5、URAM 1、DSP 124)。book の soc-integration を更新した。
- G0 全 pass、cbench と全ゲート (N=1 lockstep、N=1、hvlinux、N=2、W4 N=2、litmus N=4、N=4) のサイクルは §16 と完全に一致した。

## 18. dcache データ配列の回転配置 (2026-11-29)

- 配置配線の側から、dcache のデータ配列 (W2 は 64 行 × 1024 ビット × 2、W4 は 64 行 × 512 ビット × 4) は幅が広く浅いので SRAM マクロに向かないと指摘があった。1 行に 1 つの set の全 way を持たせていたのは、way を V で選ぶためと、書き戻しの取り込みで 1 サイクルにライン全体を読むためだった。
- 各バンクを 64 ビット幅の `dcache_bank` 4 つに分け、バンク内の位置 k の way w を、サブバンク (k + w) % 4 の行 {set, k} に置いた。読みは 4 つのサブバンクの同じ行 {set, k} で全 way を得て、way は今までどおり V で選ぶ。取り込みはサブバンク j の行 {set, (j - w) % 4} を読み、1 サイクルでライン全体を得る。書き込み (フィル、マージ、ドレイン) もサブバンクごとに 1 行なので 1 サイクルのまま。形は W2 が 256 行 × 64 ビット × 8、W4 が 128 行 × 64 ビット × 16。
- 2 つのポートが 1 回の読みを共有できるのは、同じ set から、同じ set かつ同じ位置 k に狭まった。W2 はポートが 1 本なので cbench のサイクルは全部完全に一致した。W4 は CoreMark が ±0.1 % 以内、Dhrystone が +6.0 % (148,413 → 157,372)。
- W4 の Dhrystone の内訳: 共有 4,520 → 1,521、バンク負け 1,505 → 5,511 に加え、`lq.poison_sta` による REPLAY が 503 → 1,000。`DC_NB = 8` (位置がバンクに 1 つ、バンク負け 0) でも REPLAY は 1,000 で +5.3 % だった。load が早く出るほど、アドレス未確定の古い store を追い越す違反が増える。以前の W4 はバンクの取り合いで load が遅れ、違反を免れていた。メモリ依存予測の弱点として残す。
- W4 も同じ配置で `DC_NB = 4` とした (ユーザ決定)。退行の確認として、W4 Dhrystone の retire 記録は、サイクルカウンタの読みを除いて変更前と一致した。
- ゲート: 既定の `veryl test` 874/0、litmus N=4 4,410,400、N=1 lockstep 10,787,976 (hash 60e504ab77211f61)、N=1 boot 10,790,000、N=2 14,358,303、hvlinux 14,812,929、N=4 19,545,803 で、W2 は §16 と全部一致。W4 N=2 は 13,193,709 → 13,193,304。

## 19. L2 より先のミス処理 (2026-11-30)

### 19.1 動機

SPEC CPU2006 の日常セット (110 区間、W2、master `4c422f34`) で IPC の geomean は 0.692。CPI スタックでは bwaves と mcf の 83〜85 % が先頭ロードのメモリ待ち (`cpi.ld_mem`)、L2 MPKI は 203 と 95。ミス 1 回あたり約 50 サイクルで、ミスが完全に直列になっている。CoreMark はワーキングセットが L1 に収まるので、ここは見えていなかった。

テストベンチの DRAM を 17 サイクルから 1 サイクルにしたオラクルでは geomean +17.1 % にとどまり、bwaves はまだ CPI 6.5 (ミス 1 回あたり約 32 サイクル) だった。残りは DRAM 以外の直列分で、ラインを全部受けてから次へ渡す段が 2 回ある。

- dcache: `MSHR_N = 2` だが `N_FILL = 1`。埋め戻し中の entry があると次の launch が出ない。
- `mem_ctrl`: hart あたり D slot 1 本。1 本の slot が LOOKUP → AR → GATHER (8 ビートを `buf_q` に貯める) → INSTALL (L2 へ IN op) → STREAM (8 ビートを L1 へ) を終えるまで IDLE に戻らない。
- L2 自体は止まらない (タグポートはパイプライン化され、待っている slot は L2 の資源を持たない)。AXI の ID は slot 番号なので、slot が増えても外向きの仕様は変わらない。

### 19.2 方針

どちらも標準的な方式なので、厳密なオラクルは取らず、日常セットの前後比較で効果を確かめる (ユーザ合意)。メモリ系なので、取り込み前に N=4 boot を含むゲート一式を通す。

- B (先に入れる): fill forwarding。GATHER 中に届いたビートを、そのまま L1 へ流す。INSTALL は STREAM と並行して進め、slot は両方が終わってから IDLE に戻る。
- A (後で入れる): hart あたり D slot を複数にし、dcache の `N_FILL` と `MSHR_N` を増やす。L1 への返答は要求から切り離し、どの MSHR 宛てかを付けて返す。

### 19.3 B の作り

- 今は IN op でディレクトリに要求元が載ってから L1 へ流すので、L1 がラインを持つ時点ではディレクトリが知っている。forwarding でもこの順を崩さないため、最後のビートだけは INSTALL が終わるまで渡さない。dcache はタグを最後のビートで登録するので、それまで L1 にラインは無く、先に使えるのは critical dword を待つロードへの先渡し (`cdat_q`) だけになる。E/S の決め方は今のまま。
- 先渡しの後でそのラインへの書き込みが来ると、古い値を読んだロードが書き込みより後に並ぶ。共有者と同じく、書き込みと同時に要求元へ invalidate を送る (`fwd_inv`)。dcache は FILL 中の entry を abort し、`cdat_q` の先渡しも止まる。L2 にないラインへの書き込みは、他の hart や自分のライン丸ごとの直書き (`dwt`) と SBA。writeback は、要求元がまだラインを持てないので来ない。
- DRAM からのビートは line base からの INCR で 0〜7 の順に来る。L1 は critical dword から読むので、そのビートが届くまで grant を待たせる (`av_q`)。
- 対象は D slot のライン読み (RFO を含む)。I-read、uncached、SBA は今のまま。

### 19.4 B の結果

- 日常セット (110 区間): IPC の geomean は CINT 0.773 → 0.813 (+5.2 %)、CFP 0.640 → 0.688 (+7.5 %)、全体 0.692 → 0.737 (+6.5 %)。29 本すべてが伸び、下がったものはない。大きいのは libquantum +18.9 %、bwaves +16.8 %、dealII +15.0 %、GemsFDTD +14.2 %、milc +12.8 %、sphinx3 +12.1 %、lbm +11.8 %、soplex +11.6 %、mcf +11.0 %。bwaves はまだ CPI 8.5、mcf は 5.4 で、ミスの直列は A で崩す。
- ゲート: 既定の `veryl test` 874/0、litmus N=4 4,410,400 → 4,401,749、N=1 lockstep 10,787,976 → 10,677,565 (hash 60e504ab77211f61 は不変)、N=1 boot 10,790,000 → 10,676,192、N=2 14,358,303 → 14,200,590、hvlinux 14,812,929 → 14,692,847、W4 N=2 13,193,304 → 13,022,045。N=4 boot は A の後にまとめて回す (ユーザ合意)。

### 19.5 A の作り

B の後も bwaves/mcf はミスが 1 本ずつ直列になる。hart の D 側の読みが 1 本しか同時に出ないためで、A ではこれを `MSHR_N` 本まで重ねる。

- `mem_ctrl`: hart あたり D slot を `D_SPH` 本にする (`SPH = D_SPH + 1`)。番号は slot-major で、[0, D_SPH·N) が D、その次の N 本が I、最後が SBA。D かどうかの判定 (`h <: N_HARTS`) は `h <: D_SPH·N` になる。MMIO、uncached、CMO_HOME は各 hart の最初の D slot だけが使う。
- D slot の STREAM と forwarding はフロー制御付きにする。今の STREAM は L1 が受け取るかに関係なく毎サイクル進む (L1 は必ず受け取るので問題にならなかった)。A では L1 が同時に 1 本しか受け取れないので、D slot は `i_hreq` が立つサイクルだけ grant してビートを進める。slot ごとに「今 grant できる」を `o_hrdy` で返す (`i_hreq` に依存しない)。
- dcache: 読みポートを `MSHR_N` 本にし、MSHR entry e が slot e を使う。launch (victim を選んで落とす) は entry ごとに並行してよい (entry は set ごとに 1 本なので、victim も install も別の set)。受け付けられた entry はすべて FILL 状態になり、毎サイクル `o_hrdy` の立っている FILL entry のうち最も古いものを 1 本選んで `i_hreq` を立て、そのビートを受け取る。配列への書き込み口は 1 本のままで、ビートの順番は entry ごとに crit から数える今のまま。
- 受け取る順を固定しない理由: L2 は 4-way で、slot が持つラインは L2 の victim から外れる。受け付け順に固定すると、hart A が待つ古い slot の install が hart B の STREAM 中のラインで塞がり、B も A の STREAM 中のラインで塞がる、という hart をまたぐ循環がありうる。ready な slot から受け取れば、STREAM の slot は必ず掃けるので循環しない。
- イベント: FILL_CRIT と FILL_DONE/ABORT が同じサイクルに複数の entry から出うるので、1 本ずつ出す。DONE の entry は自分のイベントを出すまで FREE に戻らない。FILL_START は checker しか使わないので、受け付けのサイクルに出せないときは出さない。
- コヒーレンス: 今も IN op から STREAM の終わりまでは、ディレクトリには載っているが L1 はまだラインを持たない。受け付け後の entry はすべて FILL なので、invalidate と probe による abort は今の FILL と同じ扱いになる。
- uncached と CMO_HOME は slot 0 を使い、今と同じく MSHR が読みポートを使っていないときだけ始める。
- 配線: dcache → core → SoC の読みポートを配列にする。dcache を直接つなぐ `test_lsu` のメモリモデルも合わせる。
- `MSHR_N` は今 2 (W2/W4 とも)。まず 2 のまま通し、4 と日常セットで比べて決める。slot 1 本につき `buf_q` 512 ビットの FF が増える。

### 19.6 A の結果

日常セット 110 区間、W2、IPC の幾何平均 (SimPoint による推定値)。

| | B | A, `MSHR_N=2` | A, `MSHR_N=4` |
|---|---|---|---|
| CINT | 0.813 | 0.893 (+9.9 %) | 0.910 (+1.8 %) |
| CFP | 0.688 | 0.789 (+14.8 %) | 0.826 (+4.6 %) |
| 全体 | 0.737 | 0.831 (+12.7 %) | 0.860 (+3.5 %) |

括弧内は左の列との比。`MSHR_N=2` で 29 本すべてプラス、大きいのは dealII +51 %、mcf +47 %、bwaves +37 %、milc +25 %。`MSHR_N=4` で更に伸びるのは dealII +43 %、milc +13 %、mcf +10 %、soplex +7 %。bwaves は 2→4 でほぼ動かず CPI 6.1 のまま。帯域の限界ではない (§20.1): slot は足りているが、コアが同時に出せるミスが平均 0.4 本しかない。

検証で見つかったバグ (どちらも slot が hart あたり 1 本なら表に出ない):

- L2 install のディレクトリ登録が slot 番号をそのまま hart 番号として渡していた。hart 1 の 2 本目の D slot で埋めたラインが hart 3 の所有として載り、SBA の読みが recall せず DRAM の古い値を返した (`sba_coh_2hart`、`cbo_vis_2hart`)。I slot の install が sharer を足さないのも番号が範囲外になることに頼っていたので、`o_inst_shr` で明示した。
- forwarding 中のラインへの書き込みによる invalidate (`fwd_inv`) が各 hart の最初の D slot しか見ていなかった。

`test_lsu` の W4 構成 1 つは seed を替えた。予約喪失による SC 失敗はもともと稀なカバレッジ (W2 でも 4 構成中 1 つ) で、A のタイミング変化で W4 の 4 構成すべてから消えたため。

ゲート (`MSHR_N=2`、N=4 boot と W4 N=2 は一連の最後に回す): default 874/0、litmus N=4 4,401,749 → 4,345,743、N=1 lockstep 10,677,565 → 10,534,050 (hash 60e504ab77211f61 不変)、N=1 boot 10,676,192 → 10,533,779、N=2 14,200,590 → 14,025,203、hvlinux 14,692,847 → 14,512,749。

`MSHR_N=4` を既定にした (W2、W4 とも)。代金は hart あたり受け取りバッファ 2 本分 (1,024 ビット) の FF と MSHR 2 エントリ。ゲート (`MSHR_N=2` → `4`): default 874/0、litmus N=4 4,345,743 → 4,345,736、N=1 lockstep 10,534,050 → 10,464,541 (hash 不変)、N=1 boot 10,533,779 → 10,463,084、N=2 14,025,203 → 13,965,941、hvlinux 14,512,749 → 14,453,594。

一連の最後のゲート (`MSHR_N=4`、master `4c422f34` 比): N=4 boot 19,545,803 → 19,521,956、W4 N=2 13,193,304 → 12,754,872。

## 20. プリフェッチャの前提

### 20.1 A の後の内訳

日常セット `MSHR_N=4` W2 の性能カウンタから。MLP は D slot の読みが飛んでいるサイクル数の和 ÷ サイクル数、R 使用率は R ビート数 ÷ サイクル数 (どちらもウォームアップ込み)。lat は読み 1 本の AR から最後の R までの平均。

| ベンチ | CPI | ld_mem | L2 MPKI | MLP | R 使用率 | lat |
|---|---|---|---|---|---|---|
| bwaves | 6.14 | 75 % | 205 | 0.39 | 11 % | 28 |
| mcf | 3.32 | 75 % | 95 | 0.36 | 10 % | 28 |
| gemsfdtd | 1.11 | 48 % | 24 | 0.27 | 8 % | 28 |
| omnetpp | 1.71 | 45 % | 28 | 0.30 | 8 % | 29 |
| leslie3d | 1.68 | 40 % | 19 | 0.22 | 6 % | 28 |
| xalancbmk | 1.27 | 36 % | 14 | 0.17 | 5 % | 27 |
| soplex | 1.22 | 31 % | 30 | 0.36 | 10 % | 29 |
| sphinx3 | 0.78 | 31 % | 12 | 0.23 | 6 % | 28 |
| milc | 0.85 | 24 % | 28 | 0.54 | 14 % | 30 |
| dealII | 0.70 | 22 % | 32 | 0.63 | 18 % | 28 |

- DRAM の R チャネルは最大でも 18 % しか使っていない。読み 1 本の時間は 28 サイクル前後でどのベンチも同じで、待ち行列による伸びは無い。帯域ではなく、ミスがコアの窓からしか出てこないことが限界。
- 3 本目以降の D slot はほとんど使われない (bwaves で 3 本目 1.9 %、4 本目 0.3 % のサイクル)。
- ハーネスの DRAM は固定 17 サイクル (`axi4_tb_pkg::FIXED`)。実機の DRAM より大幅に短いので、プリフェッチの効果は小さめに出る。

### 20.2 第 1 段の設計 (L1D の stride プリフェッチャ)

範囲は L1D だけ。L2 のストリーム検出器 (第 2 段)、ストア向けの排他プリフェッチ、ページをまたぐ先読み、命令側は入れない。`mem_ctrl` と L2 は変えない。

構成 (2026-12-01 ユーザ承認):

- decode で PC のハッシュ `pc_h` (`PCH_W` = 10 ビット、PC[1+:20] の XOR 畳み込み) を作り、rename → `IqCold` → `mem_pipe` → `MemReq.pc_h` と運ぶ。FTQ の読みポートは増やさない。
- `mem_pipe` は `MemReq.pf_ok` を付ける: 4 KiB ページ全体が同じ PMA のキャッシュ可能 DRAM で、PMP がこの特権でページ全体に R を許す。各 PMP エントリについて 4 KiB 粒度で「ページと重なる」「ページを含む」を求め、重なる最優先エントリがページを含んで R を許すときだけ 1。プリフェッチにしか使わないので 1 サイクル遅らせてよい。PMA 領域が 4 KiB 以上で整列していることは `pma_table_err` 側で保証されているか確認し、無ければ足す。
- 新規 `dcache_pf` (`src/core/mem/`) が学習テーブル、候補生成、要求キュー、抑制を持つ。`dcache` が実体化する。
- `dcache` は、ポートが空いているサイクル A (`i_req_valid` も非パイプ要求も無い) にキュー先頭を差し込む。W2 は唯一のポート 0、W4 は最後のポート。プリフェッチは `MemCls` を増やさず (3 ビットを使い切っている)、dcache 内部のフラグで A から V へ運ぶ。応答も `o_resp` も出さない。空きポートは十分ある (bwaves でも `dc.accept` は全サイクルの 15 %)。
- `dcache_tags` の valid/owned/dirty と並べて、セットとウェイごとに FF の `pf` ビット (64 × 4 = 256 ビット) を持つ。プリフェッチで確保したエントリの install で 1、デマンドの最初のヒットか追い出しで 0。
- `dcache_mshr` はエントリごとに `pf` ビットを持つ。プリフェッチが新しいエントリを確保できるのは空きが 2 以上のときだけ (デマンド用に 1 本残す)。デマンドが `pf` 付きのエントリに相乗りしたら `pf` を落として「遅すぎた」と数え、そのラインは `pf` = 0 で install する。

学習テーブル (`PF_TBL_N` = 32、`pc_h` の下位 5 ビットで直接引き、上位 5 ビットをタグにする):

| フィールド | 幅 | 内容 |
|---|---|---|
| v, tag | 1 + 5 | |
| last | `LINE_W` | 最後に学習したライン (物理) |
| stride | 7 | ライン単位、符号付き (ページ内なので ±63) |
| conf | 2 | 飽和カウンタ |
| ahead | 7 | 最後に出した候補の last からの距離 (ライン単位) |

- 学習は V で決まったデマンドの LOAD だけ (PTW、ストア、AMO は除く)。成績が MISS (新規または相乗り) か、`pf` = 1 のラインへのヒットのとき。前回と同じラインなら何もしない。
- 差 = line − last がページ内で stride と同じなら conf を 1 上げる。違えば conf を 1 下げ、0 になったら stride を差で置き換える。last は常に line にする。
- conf ≥ 2 のとき候補を作る: 距離 D (ライン数、stride 単位) まで、前回出した続きから 1 回の学習につき最大 2 本。ページの外に出る候補は捨てる。stride が ±1 のエントリ (stream) は D を 2 倍にする。
- 要求キュー (`PF_Q_N` = 4、FIFO): 中にある同じラインは足さない。満杯なら新しい候補を捨てる。候補の物理アドレスは学習したアクセスのページ番号とページ内オフセットからそのまま作るので、TLB は引かない。`pf_ok` = 0 のアクセスからは候補を作らない。

差し込んだプリフェッチの判定 (V):

| 条件 | 動作 |
|---|---|
| その周期にラインの invalidate か departure | 捨てる |
| ヒット | 捨てる |
| MSHR が同じラインを持つ | 捨てる |
| セットに別ラインのエントリ、CMO 中、空き < 2 | 捨てる |
| それ以外 | shared の読みで MSHR を確保 (`pf` = 1) |

プリフェッチのエントリも FILL_CRIT/FILL_DONE を出す。待っている LQ エントリが無い fill id の事象が無害であることを実装時に確認する。

抑制 (FDP 型): プリフェッチの確保 256 回ごとに区間を切る。精度 = 有用 ÷ 確保、遅れ率 = 遅すぎた ÷ 有用。D ∈ {1, 2, 4, 8} (`PF_DMAX` = 8)。精度 < 25 % なら D を 1 段下げ、D = 1 でも 10 % 未満なら次の区間は 1/8 にだけ発行する。精度 ≥ 75 % かつ遅れ率 ≥ 25 % なら 1 段上げる。

設定値 (`cfg_w2` / `cfg_w4`): `PF_EN`、`PCH_W`、`PF_TBL_N`、`PF_Q_N`、`PF_DMAX`。

性能カウンタ: `pf.cand` (キューに入った)、`pf.inject`、`pf.drop_hit`、`pf.drop_busy`、`pf.alloc`、`pf.useful` (`pf` ラインへの最初のヒット + 相乗り)、`pf.late`、`pf.unused` (`pf` = 1 のまま追い出し)、D ごとのサイクル数。

`chk_dcache` に足す不変条件: プリフェッチは応答を出さない。プリフェッチの確保の後にも空きエントリが残る。プリフェッチのラインは学習したアクセスと同じ 4 KiB ページにあり、`pf_ok` = 1 のアクセスから生まれた。

手順:

1. `pc_h` と `pf_ok` を運ぶだけ (振る舞いは不変): default、N=1 lockstep で hash 不変を確認。
2. `dcache_pf`、差し込み、`pf` ビット、カウンタ (抑制なし、D 固定 4)。`PF_EN` = 1 で default、軽いゲート。日常セットで `lite_A4` と比較。
3. 抑制を入れて日常セットと CoreMark (退行が無いこと)。参考に DRAM r_lat を 100 にした日常セットを 1 回。
4. 系列の最後に N=4 boot と W4 N=2。

### 20.3 第 2 段の結果 (2026-12-01)

抑制なし、D = 4 固定 (stream は 8)。軽いゲートは全て通過。N=1 lockstep の hash は `60e504ab77` のまま。

| ゲート | 第 1 段 | 第 2 段 |
|---|---|---|
| litmus N=4 | 4,345,736 | 4,358,131 |
| N=1 lockstep | 10,464,541 | 10,403,802 |
| N=1 boot | 10,463,084 | 10,401,409 |
| N=2 boot | 13,965,941 | 14,269,287 (+2.2 %) |
| hvlinux | 14,453,594 | 14,424,230 |

N=2 boot だけが遅くなった。原因は未調査で、第 3 段の抑制の後にもう一度見る。

`test_lsu` の h8 (W2) の seed を 0x211 に変えた。プリフェッチでタイミングが変わり、W2 の構成で atomic の監視と backoff のカバレッジが出なくなったため。

日常セット (W2、SimPoint による推定値、`lite_A4` 比): IPC の幾何平均は 0.860 → 0.888 (+3.3 %)、CINT +1.8 %、CFP +4.3 %。伸びたのは sphinx3 +27 %、GemsFDTD +21 %、libquantum +12 %、soplex +11 %、h264ref +7 %、tonto +6 %。最も下がったのは astar −1.1 %、povray −1.0 %。

| ベンチ | 確保/kI | 精度 | 遅れ | カバー率 | 捨て(空き不足)/kI |
|---|---|---|---|---|---|
| bwaves | 37.8 | 37 % | 6 % | 6 % | 59.9 |
| milc | 16.4 | 51 % | 15 % | 30 % | 40.8 |
| GemsFDTD | 10.0 | 89 % | 1 % | 30 % | 20.6 |
| libquantum | 20.0 | 100 % | 12 % | 88 % | 5.6 |
| sphinx3 | 9.4 | 93 % | 0 % | 69 % | 3.2 |
| astar | 10.4 | 13 % | 2 % | 7 % | 10.9 |
| cactusADM | 0.3 | 14 % | 0 % | 0 % | 9.2 |
| lbm | 2.7 | 100 % | 0 % | 4 % | 10.2 |
| mcf | 1.5 | 59 % | 0 % | 1 % | 2.1 |

精度 = 有用 ÷ 確保。カバー率 = 有用 ÷ (有用 + デマンドの L1D ミス)。

- 精度が低いのは bwaves、astar、cactusADM。これらは第 3 段の抑制の対象になる。
- bwaves と milc は MSHR の空き不足でプリフェッチを多く捨てている。
- lbm は精度 100 % だがカバー率は 4 %。ミスの大半がストアで、学習対象の外にある。
- mcf はポインタを辿るアクセスで、stride では取れない。

### 20.4 第 3 段の結果 (2026-12-01)

抑制 (FDP 型) を入れた。`PF_DIST` を `PF_DMAX` = 8 に替え、距離は 4 から始める。

- 区間は確保 256 回。精度 < 25 % なら距離を半分にし、精度 ≥ 75 % かつ遅れ率 ≥ 25 % なら倍にする。
- 距離 1 で精度 < 10 % なら、次の区間は学習 8 回に 1 回だけ候補を出す。
- カウンタ `pf_dlo`、`pf_dhi`、`pf_slow` を足した。

軽いゲートと default (874/0) を全て通過。cycle 数は第 2 段とほぼ同じ (N=1 boot 10,401,898、lockstep 10,403,861 で hash 不変、litmus N=4、N=2、hvlinux は同値)。

日常セットは第 2 段比 +0.03 %、`lite_A4` 比 +3.3 %。DRAM 17 cy では抑制がほぼ動かない。

- astar は全区間で距離が下がっていたが、IPC は +0.7 % にとどまった。
- bwaves は精度 37 % で、距離 4 のまま。
- libquantum は遅れ率 12 % で、距離が上がらない。

抑制は悪い場合への保険として残す。DRAM の応答を 100 cy にした参考の日常セットで、距離の動きを確かめる。

100 cy の参考計測は取りやめた。17 cy (10 ns 周期で約 170 ns) で既に現実的な値なので、得るものが少ない。

### 20.5 W2 の物理レジスタ配分 (2026-12-01)

プリフェッチャ後の dispatch 停止の最大は `cut_fp` (FP の空きレジスタ切れ) だった: bwaves 49 %、zeusmp 54 %、lbm 56 %、leslie3d と GemsFDTD 42 %。W2 は int 96 / FP 64 (rename 用 64 / 32) で、FP 側が足りない。

- FP 96 (int 96): 日常セット +1.09 % (gromacs +7 %、GemsFDTD +7 %、sphinx3 +4.4 %)。
- int 80 / FP 80 (rename 用 48 / 48): FP 96 比 −0.10 % (CINT −0.22 %)。レジスタ総数は元と同じ 160 本。

int 80 / FP 80 を採用した (`4ee4d828`)。XiangShan や BOOM と同じ対称配分。テストは期待値と参照モデルを直し、test_rename に LQ を使わない FP 演算を足して FP の空き切れを再び起こすようにした。

### 20.6 同じセットへの複数ミス (2026-12-01)

FP を増やすと `cut_rob` が残る (bwaves 62 %)。bwaves の主区間では FILL_BUSY の再試行 760,510 回のうち 759,200 回が「1 セットにミス 1 本」の制約によるものだった。

この制約をやめ、発行済み (WAIT_GRANT / FILL) のエントリが書く way を同じセットの victim 選択から外すようにした (`c4a4382e`)。MSHR が 4 本以下なら、同じセットの他エントリが押さえる way は高々 3 つなので、victim は必ず残る。CHK は「同じラインの生きたエントリが 2 つ」と「同じセットの発行済みエントリが同じ way」を検出する。

日常セットは int 80 / FP 80 比 +1.69 % (CINT +0.34 %、CFP +2.66 %、geomean 0.912)。bwaves +30.8 % (CPI 5.99 → 4.57)、GemsFDTD +13.5 %、leslie3d +2.9 %。bwaves の主区間は launch 30.2 万回 → 45.4 万回、`cut_rob` 62 % → 31 %。FILL_BUSY は 52 万回残り、これは MSHR 4 本が全て埋まっていることによる。

軽いゲートと default (874/0) を全て通過。N=1 boot 10,402,641、lockstep 10,403,624 (instret と hash は 20.5 前と同じ)、litmus N=4 4,358,130、N=2 13,867,040 (第 3 段の 14,269,287 から −2.8 %)、hvlinux 14,459,984。

### 20.7 MSHR 6 本 (2026-12-02)

`MSHR_N` を 6 にすると、日常セットの 6 区間 (bwaves、leslie3d、GemsFDTD、astar) が止まった。1 セットに 5 本のラインのミスが同時に入ると、1 本の受け取りが終わって way の予約が外れた直後に、待っていた 5 本目がその way へ発行される。受け取ったばかりのラインは、それを待つロードが読む前に追い出され、取り直しが続く。4 本以下ではセットに 5 本目が入らないので起きない。

1 セットの生きたエントリを way 数 (4) までにした。5 本目は FILL_BUSY で再試行する。これで発行時の victim は必ず残る。

日常セット (`lite_mset` 比): 6 本 +0.77 % (GemsFDTD +9.9 %、soplex +4.1 %、sphinx3 +3.2 %、libquantum +2.6 %、leslie3d −1.9 %)、8 本 +0.73 % (GemsFDTD +15.7 %、bwaves −5.0 %、leslie3d −3.2 %)。6 本を採用した。bwaves は 1 セットに 5 本以上集まる形で、L1 の連想度が上限になる。W4 は 4 本のまま。

test_lsu は W2 の EXCL_FAIL のカバレッジが落ちたので h0 の seed を変えた。軽いゲートと default (874/0) を全て通過: N=1 boot 10,392,723、lockstep 10,392,809 (hash 不変)、litmus N=4 4,358,132、N=2 13,851,426、hvlinux 14,416,023。

### 20.8 FDIV/FSQRT を 1 サイクル 4 ビットに (2026-12-02)

zeusmp と gromacs は ROB 先頭の DIV/FDIV 待ち (cpi.long) が 26-31 % を占める。FP の除算と平方根の葉 (`fp_divider`、`fp_divider_s`、`fp_sqrt`、`fp_sqrt_s`) は 1 サイクルに radix-4 の段を 1 つ (2 ビット) まわしていた。これを 2 段 (4 ビット) にした。段の数が奇数のときは最後のサイクルで 1 段だけ使う。遅延は倍精度の除算が 29 → 16 cy、平方根が 30 → 16 cy、単精度はどちらも 15 → 9 cy。計算は同じ restoring の段を並べただけなので結果はビット単位で変わらない。

synth (sky130): `fp_divider` の面積 84,823 → 96,883 µm² (+14 %)。最長経路は fflags 側の 6.88 ns のままで、2 段直列の反復段はそれより短い。周期の床 `fp_adder` (14.17 ns) の半分以下なので、SRT やキャリーセーブ剰余は要らない。

日常セット (`lite_m6` 比): 全体 +1.69 % (CFP +2.9 %、CINT ±0)。zeusmp +19.4 %、gromacs +12.8 %、leslie3d +5.4 %、soplex +4.5 %、bwaves +3.9 %、povray +2.1 %。

軽いゲートと default (874/0) を全て通過し、サイクル数は全て前と同じ (boot では FDIV/FSQRT がほとんど走らない): N=1 boot 10,392,723、lockstep 10,392,809 (hash 不変)、litmus N=4 4,358,132、N=2 13,851,426、hvlinux 14,416,023。

### 20.9 SB からのストア RFO プリフェッチ (2026-12-02)

lbm (cm_st 58 %)、bzip2 (19 %)、cactusADM (22 %) は、完了したストアが SB の空き待ちで ROB 先頭に詰まっている。SB はドレインを先頭からしか進めないので、ライン未所有のストアは 1 本ずつ RFO を出して待つ。そのためストアミスが直列になっていた (bzip2 はドレイン 1 回あたり約 28 cy)。

そこで、先頭より後ろの SB エントリが順にラインを 1 回だけ申告するポートを足した。dcache はこれをプリフェッチポートに、stride プリフェッチより優先して入れ、RFO で割り当てる。LR/AMO のピンを伴う LOAD_EXCL は使わない。stride の精度フィードバックと tc_pf からは外した。

最初の版は gcc を −1.9 % 下げた (区間によっては −18.5 %)。gcc のストアの多くは 64 B 全体を書くエントリで、これまでは所有権を取らずに write-through でドレインしていた。そこにも RFO を出したため、不要な割り当てが 83k 本出て、追い出しとバンク競合が増えた。これを受けて 2 点を直した。全体を書くエントリは申告せずに飛ばす。最も若いエントリはまだマージされうるので、後ろに次のエントリができてから申告する。

日常セット (`lite_div` 比): 全体 +2.25 % (CFP +3.11 %、CINT +1.04 %)。lbm +45.3 %、bzip2 +12.8 %、cactusADM +9.0 %、leslie3d +4.2 %、soplex +1.4 %。最も下がったのは omnetpp の −0.23 %。

あわせて、dispatch の打ち切り理由に `cut_iq_mem` (メモリ IQ が満杯) を足した。test_lsu の W2 スロット h0 は、排他書き込み失敗の被覆ビットを立てる種 (0x1) に変えた。

軽いゲートと default (874/0) を全て通過した: N=1 boot 10,359,197、lockstep 10,359,874 (hash 不変)、litmus N=4 4,340,781、N=2 13,829,128、hvlinux 14,331,390。N=4 boot と W4 N=2 は系列の最後に回す。

追記 (同日): lbm では SB が出した RFO の約 26 % が、dcache で MSHR に空きがないか、同じサイクルに通常のミスと競合して割り当てられずに捨てられていた。そこで dcache は、取った RFO が所有済みでもなく割り当てもされなかったとき、次のサイクルに `o_rfo_nack` を返すようにした。SB は nack を受けるとそのエントリまで巻き戻して出し直す。巻き戻しを単純にするため、同時に処理中の RFO は 1 本までにした。日常セット (`lite_strfo2` 比): 全体 +0.53 % (CFP +0.90 %、CINT ±0)、lbm +10.6 %、cactusADM +4.6 %、最も下がったのは gobmk の −0.18 %。軽いゲートと default (874/0) を全て通過した: N=1 boot 10,359,298、lockstep 10,359,732 (hash 不変)、litmus N=4 4,340,781、N=2 13,830,548、hvlinux 14,318,902。test_lsu の排他書き込み失敗の被覆はタイミングに敏感で、この変更で再び立たなくなった。暫定的に種を変えた (h0 0xc、h7 0x6)。

test_lsu の排他書き込み失敗 (cov2 ビット 4) は、書き込みを出したサイクルにラインを失う 1 サイクル幅の競合でしか起きない。そのため確率で出すプローブでは種に強く依存した (種を試すと 2-3 割)。プローブを確率でなく毎回出す案は、ラインが書き込みより前に出ていき書き込み自体が出なくなるので、0/27 と逆効果だった。採用したのは、ビット 4 が未達の間、atomic が STORE_EXCL を出したのと同じサイクルに同じラインのプローブを組み合わせ回路で出す方法。種は元に戻した (h0 0x113、h7 0x31d)。1 スロットあたりの命中は W2 8/15、W4 10/12 で、4 スロットの OR で見れば外れる確率は W2 約 5 %、W4 は 0.1 % 未満になる。

### 20.10 ロードの順序を守る毒しを、他 hart の書き込みを隠す離脱に絞る (2026-12-03)

bwaves と leslie3d では、実行済みで未リタイアのロードが読んだラインが L1 から出ていき、そのロードが毒されて全 flush で再実行される (`flush.full_kind.REPLAY`) ことが支配的だった。bwaves_0_14219 では 6.7 万回起き、`cpi.fe_flush` が 54 万 cy あった。オラクル (区間単位) で見ると、L1 自身の追い出し (ev1) を毒しから外すだけで bwaves_0_14219 は 2.77 倍、leslie3d は +31 % と +60 % になった。毒しを全部外しても leslie3d は同じで、bwaves は 3.67 倍だった。

L1 は汚れていないラインを黙って捨て、L2 のディレクトリにはこの hart が残る。だから別の hart の書き込みは、後で必ず無効化かプローブとして届く。ロードを毒す必要があるのは、この先その書き込みが届かなくなる離脱だけである。具体的には、汚れた追い出し (書き戻しで hart がディレクトリから外れる)、write-through のヒット、そして処理したすべてのプローブ。最後のプローブは、L1 にラインがなくても含める。以前は、L1 にないラインへのプローブはロードを毒さなかった (黙って捨てた E のラインへのプローブを見落としうる)。これも同時に塞がる。dcache に `o_lev1_v`/`o_lev2_v` を足し、LQ だけがそれを見る。atomic_unit と PTW の見るイベントは変えていない。

日常セット (`lite_strfo3` 比): 全体 +2.21 % (CFP +3.75 %、CINT +0.08 %)。leslie3d +38.2 %、bwaves +33.2 %、GemsFDTD +2.3 %。最も下がったのは gamess の −0.44 %。

軽いゲートと default (874/0) を全て通過し、サイクル数は前と同じだった: N=1 boot 10,359,298、lockstep 10,359,732 (hash 不変)、litmus N=4 4,340,781、N=2 13,830,457、hvlinux 14,318,902。メモリ順序に関わる変更なので、系列の最後の N=4 boot と W4 N=2 が必須である。

### 20.11 自分の行読みが起こした呼び戻しでは、L1 にないラインのロードを毒さない (2026-12-03)

1 hart では L2 が読みをすべて E で渡すので、L1 が黙って捨てたラインを読み直すと、L2 はその hart 自身への呼び戻しを出す。§20.10 は L1 にないラインへのプローブも毒すので、この呼び戻しが同じラインを読んだ実行済みのロードを再実行させていた。この呼び戻しは L1 自身の行読み (I-cache の読み、uncached の読み、CMO を除く) の lookup が起こしたもので、clean ack の EC op がその lookup を運ぶので、hart はディレクトリに載ったままになる。だから他 hart の書き込みは後で必ず届き、毒す必要はない。mem_ctrl に `o_probe_keep` を足し、dcache はこれが立っていて L1 にラインがないときだけ `o_lev2_v` を出さない。

オラクルで見た残り: L2 の追い出しによる呼び戻し (包含の犠牲) は hart をディレクトリから外すので毒しは正当で、bwaves_0_14219 の再実行の大半はこれである。減らすには L2 の置き換えか包含の方式を変える必要がある (構造変更、未着手)。「より古いロードがすべて値を得ていれば毒さない」オラクルは bwaves_0_14219 +13.2 %、leslie3d +0.8 % / +4.3 % で、ベクトルロードの扱いなど正しさの論証が重いので採らなかった。SB_N=16 のオラクルは lbm +6.1 % / +4.5 %、cactusADM +20.4 % / +0.4 % で、lbm はメモリ帯域で頭打ちだった。

日常セット (`lite_lev` 比): 全体 +0.59 % (CFP +1.00 %、CINT +0.01 %)。leslie3d +11.05 %、bwaves +4.69 %、GemsFDTD +1.33 %。最も下がったのは mcf の −0.03 %。

軽いゲートと default (874/0) を全て通過し、サイクル数は前と同じだった: N=1 boot 10,359,298、lockstep 10,359,732 (hash 不変)、litmus N=4 4,340,781、N=2 13,830,457、hvlinux 14,318,902。系列の最後の N=4 boot と W4 N=2 が必須である。

### 20.12 同じ set の MSHR を 3 本までにし、直前に埋めたウェイを追い出さない (2026-12-03)

L2 を 512 KB にしたオラクルで leslie3d_0_176903 が約 22 万サイクルから retire しなくなった。L1 の set 0x13 に 5 本のラインが集まり、ロード 3 本とストアの RFO 1 本が MSHR を持ち、5 本目が回り続けていた。set あたり 4 本まで許していたので、1 本の fill が終わった直後に 5 本目が割り当たり、予約されていない唯一のウェイ、つまり埋めたばかりのラインを追い出して launch する。待っていたロードが再実行する前にラインが消え、5 本が互いを追い出し続ける。W4 も同じ上限なので同じく起こりうる。128 KB L2 では起きていなかったが、L2 の遅延次第で出る潜在的なライブロックである。

修正: set あたりの生きた MSHR を 3 本までにする (`o_lk_full` を `sn >= 3`)。これで launch には自分以外に高々 2 本しかウェイを持たないので、犠牲の選び直しで PLRU の MRU ウェイ (直前に埋めたウェイ) を避けられる。dcache の犠牲選択は、PLRU のウェイが予約済みのとき、予約されておらず MRU でもないウェイを選ぶ。

上限 3 だけでも 512 KB の該当点は 852,865 サイクルで通り、MRU 回避を足して 842,656 サイクルになった。

日常セット (`lite_keep` 比): 全体 +0.21 % (CFP +0.35 %、CINT +0.00 %)。bwaves +3.48 %、leslie3d +2.40 %。最も下がったのは omnetpp の −0.24 %。

軽いゲートと default (874/0) を全て通過した: N=1 boot 10.36M (量子化後は不変)、lockstep 10,359,810 (hash 60e504ab77 不変)、litmus N=4 4,340,781、N=2 13,828,327、hvlinux 14,318,504。系列の最後の N=4 boot と W4 N=2 が必須である。

### 20.13 L2 を 512 KB に (2026-12-03)

bwaves の遅さは L2 128 KB の容量不足だった (bwaves_0_14219 は L1 MPKI 364、ロードの 35 % がミス、2 MB にしても 512 KB と変わらない)。一般的なコアの L2 は 1 コアあたり 256 KB から 1 MB で、複数 hart で共有する 128 KB は小さい。l2cache に `IDX_W` (set 数の log2) を足し、SoC パラメータ `L2_IDX_W` で渡す。既定は 11 (2048 set、512 KB、ユーザ決定)。tag は PA[PA_W-1:IDX_W+6]。L2 の SRAM はデータで 4 倍になり、tag は 2 ビット狭くなる。

日常セット (`lite_set3` 比): 全体 +5.01 % (CFP +7.35 %、CINT +1.77 %)。bwaves +136 %、zeusmp +11 %、mcf +9.0 %、dealII +8.2 %、astar +3.7 %。下がったベンチはない。

軽いゲートと default (874/0) を全て通過した: N=1 boot 10.31M、lockstep 10,304,441 (hash 60e504ab77 不変)、litmus N=4 4,340,781、N=2 13,816,097、hvlinux 14,275,012。系列の最後の N=4 boot と W4 N=2 が必須である。

## 21. 一般的なコアとの差と TLB (2026-12-04)

### 21.1 上限の測定

一般的な OoO コアと比べて足りない機構を並べ、日常セット (`lite_l2512` 比、SimPoint に基づく推定) で上限を測ってから順序を決めた。

| 実験 | 全体 | 主なベンチ |
|---|---|---|
| RAS 8→32 段 × FETCH_W | −0.17 % | 採らない |
| DRAM の r_lat 17→1 (オラクル) | +2.85 % | milc +12.8、omnetpp +8.5、gcc +7.5。mcf・bwaves はほぼ 0 |
| DTLB=ITLB=512 全連想 | +7.49 % | cactusADM +45、omnetpp +29、xalancbmk +27、gamess +26、mcf +15、povray +14、perlbench +9.8 |
| DTLB だけ 512 | +6.58 % | I 側の上乗せは約 0.9 % |
| DTLB 64 / ITLB 32 | +4.23 % | cactusADM と gamess はここで上限、mcf +1.8 |

フロントエンドの内訳: I キャッシュ待ちは小さい (gobmk 6.4 %、perlbench 2.7 %)。間接分岐の外れは perlbench 5.54 MPKI、sjeng 3.89、povray 2.69。リターンの外れは omnetpp 2.7、povray 2.15、xalancbmk 1.98。条件分岐は astar 21.9、gobmk 15.5、hmmer 12.2、sjeng 10.6 MPKI。

順序: STLB → (L2 ストリーマ、上限は小さい) → ITTAGE → TAGE の容量 → move 除去・融合 → FDIP。

### 21.2 STLB

walker ごとに 4 KiB の葉 PTE (V=0) を持つ set 連想のキャッシュ `stlb` (512 エントリ 4-way、`STLB_D_N`/`STLB_I_N`)。walk の開始で 1 サイクル (`LOOK`) 引き、当たれば葉を読んだのと同じ状態 (`w_pte_q`、`w_lvl_q=0`) から完了するので、完了時の検査はすべてそのまま効く。A=1 で、ストア・AMO なら D=1 のときだけ近道する。超ページと NAPOT は入れないので、アドレス付きの SFENCE.VMA はその set だけを消せばよい。それ以外の無効化は全部消す。ゲストの変換 (two-stage) は入れない。

日常セット: 全体 +5.88 % (CINT +7.66 %、CFP +4.64 %)。xalancbmk +22.2、omnetpp +21.8、gamess +25.3、mcf +14.2、povray +12.4、zeusmp +11.8、cactusADM +13.0。上限との差はほぼ cactusADM で、L1 の容量で決まっている。

軽いゲートと default (874/0) を全て通過した: N=1 boot 10,306,524、lockstep 10,309,271 (hash 60e504ab77 不変)、litmus N=4 4,340,781、hvlinux 14,275,012 (ゲストは V=1 なので不変)。

### 21.3 DTLB を 64 に

STLB に加えて DTLB を 32→64 (W2・W4 とも)。日常セット: 全体 +7.19 % (CINT +8.29 %、CFP +6.42 %)、上限 +7.49 % にほぼ届く。cactusADM +44.9、omnetpp +24.3、xalancbmk +23.5。

軽いゲートと default (874/0) を全て通過した: N=1 boot 10,301,299、lockstep 10,301,551 (hash 60e504ab77 不変)、litmus N=4 4,340,781、hvlinux 14,265,973。W4 の構成も変わるので、系列の最後の N=4 boot と W4 N=2 が必須である。

### 21.4 TAGE の容量 (上限)

`DIR_ROWS` 1024→4096 で全体 +0.30 % (CINT +0.68 %、gobmk +4.2、sjeng +2.4)、16384 で +0.44 % (gobmk +5.8、sjeng +3.1、astar +2.3)。基準は §21.3。1M 命令の区間では大きな表は温まりきらないので低めに出るが、採らない。

### 21.5 §21.3 の後の内訳

ld_mem が大きいのは mcf 71 %、omnetpp 42 %、bwaves 39 %、xalancbmk 31 %、milc 28 %、zeusmp 25 %。DRAM 遅延のオラクルが +2.85 % だったので、大半は L2 ヒット (読み 1 本 11〜14 サイクル) と L1 ミスの数である。L1D は 16 KiB 4-way で、一般的なコア (32〜64 KiB) より小さい。VIPT を保つには set 数 64 のままウェイを増やす必要があり、dcache のウェイ数は 4 で固定されている。long (FP の長いレイテンシ) は gromacs 26 %、zeusmp 21 %、bwaves 17 %、lbm 15 %。cm_st は lbm 27 %、cactusADM 15 %。

## 22. L1D を 32 KiB 8-way に (2026-12-05)

§21.5 の ld_mem を減らすため、L1D を一般的なコアの大きさにする。VIPT を保つため set 数は 64 のままとし、ウェイ数を構成定数 `DC_WAYS` (4、8、16) にした。タグ配列 (`dcache_tagbank`)、データ配列の回転配置 (`dcache_data`、位置 k のウェイ w はサブバンク (k+w) mod `DC_WAYS`)、MSHR のウェイ、ウェイのマスクと PLRU がウェイ数に合わせて広がる。PLRU は任意の 2 のべき乗に対応したヒープ型の木 (節 n の子は 2n と 2n+1、ビット `WAYS-1-n`) で、4-way では従来の 3 ビットとビット単位で一致する。同じ set の MSHR 上限 3 本はそのまま。

4-way のパラメータ化は前後でサイクル一致を確かめた: default 874/0、N=1 boot 10,301,299、lockstep 10,301,551 (hash 60e504ab77)。

8-way で `test_lsu` の W2 の victim 書き戻し (`vic_wb`) が発火しなくなった。テストのキャッシュ可能領域が 8 ページで、1 set に 8 ラインしか来ないためである。領域を `2 * DC_WAYS` ページにした (4-way では従来どおり 8 ページ、出力は一致)。

日常セット (`lite_stlb_d64` 比、SimPoint に基づく推定): 全体 +3.26 % (CINT +1.97 %、CFP +4.18 %)。bwaves +39.0、leslie3d +17.4、povray +6.3、mcf +4.9、namd +4.6、omnetpp +4.3、xalancbmk +3.7。下がったベンチはない。L1D の SRAM は 2 倍になる。

軽いゲートと default (874/0) を全て通過した: N=1 boot 10,244,783 (−0.55 %)、lockstep 10,244,837 (hash 60e504ab77 不変)、litmus N=4 4,340,781、hvlinux 14,186,311。W4 も 8-way になるので、系列の最後の N=4 boot と W4 N=2 が必須である。ORFS の配置 (`synth/orfs/macro_place.tcl`、dcache は右辺の 1 列) と book の合成結果の表は 4-way のときのもので、取り直しが要る。

L1D をさらに 64 KiB 16-way にする案は採らない (ユーザ判断)。64 set のままウェイを増やすので、タグの比較とウェイ選択が倍になり、複製したタグのフロップは 8-way の 2 倍 (W2 で約 172 kbit) になる。一般的なコアも、同じ方式では 48 KiB 12-way で止めている。

## 23. 資源量の上限 (参考、2026-12-05)

§22 の後、日常セット (`lite_dc8` 比、SimPoint に基づく推定) で測った。

| 実験 | 全体 | 主なベンチ |
|---|---|---|
| FDIV を 2 本 (W2 のポート 0 にも置く) | +0.22 % | gromacs +2.9、leslie3d +1.4。ポートあたりのブロッキング FU を 1 つとする制約 (CFG_ERR bit 18) に反する構成で、8 区間が止まった |
| SB_N 8→16 | +0.65 % | cactusADM +13.6、lbm +4.2、ほかは 0 |
| W2 の窓を W4 並み (ROB 128、LQ 64、SQ 32、PRF 160/96) | +1.97 % | milc +8.9、bwaves +7.5、GemsFDTD +7.3、leslie3d +6.2、omnetpp +4.4 |

long の大半は FDIV のレイテンシ (倍精度 16、単精度 9 サイクル) の連鎖で、一般的なコアと同等なので手を入れない。資源量は構成の選択であって構造の欠けではないので、IPC のための調整はしない (ユーザ判断)。以後は一般的なコアにあって Heliodor に無い機構を対象にする。

## 24. 分岐予測ミスからの回復と系列の締め (2026-12-05)

`cpi_obs` に回復の計数器 (`rcv.br`、`rcv.br_cm`、`rcv.win`、`rcv.win_cm`) を足した。kill から次に ROB へ割り付けるまでのサイクル数を数える。日常セット (`lite_dc8`、SimPoint に基づく推定) では、実行時の kill 1 回あたり平均 8.6 サイクル、commit 時の kill で 8.4 サイクルだった。BTB 1 サイクル、ftq、ifu 3 段、FBQ、extract、decode、rename、dispatch の段数どおりで、余分な待ちはない。ミスの多いベンチ (astar、gobmk、sjeng、hmmer) でも fe_mis は CPI の 10〜13 % で、1 サイクル縮めて得られるのは全体で約 0.3 % である。段の削減は周期の目標とぶつかるので行わない。

系列 (STLB、DTLB 64、L1D 8-way、回復の計数器、`f79e650a`) の重いゲートを全て通過した (`fell_back: 0`)。

| ゲート | サイクル | 前回 |
|---|---|---|
| N=2 boot (W2) | 13,793,079 | 13,816,097 |
| N=4 boot (W2) | 18,883,732 | 19,332,976 |
| W4 N=2 boot | 12,171,147 | 12,229,964 |
| W4 litmus N=4 | 4,299,521 | |
| W4 hvlinux | 12,167,835 | |

## 25. Phase 16 の締め (2026-12-06)

【決定】(2026-12-05、ユーザ) ドキュメントの数字の更新 (`17ed1682`) とこの節をもって Phase 16 を完了とする。8-way 化後の合成と ORFS の配置はユーザが別に行う。

### 25.1 到達点

CoreMark の定常 IPC (10 回と 1 回の差、`-O2`):

| 構成 | 開始時 (§2) | 完了時 | 第 1 目標 | 第 2 目標 |
|---|---|---|---|---|
| W2 | 1.03 (CoreMark/MHz 3.13) | 1.58 (4.81) | 1.35 | 1.6 |
| W4 | 1.26 (3.82) | 2.14 (6.51) | 1.7 | 2.0 |

第 1 目標は両方、第 2 目標は W4 で達した。W2 は第 2 目標にわずかに届かない。

SPEC CPU2006 の日常セット (110 区間、W2、SimPoint に基づく推定) の IPC の geomean は、§19 の開始時の 0.692 から 1.150 になった (CINT 1.059、CFP 1.219)。CoreMark はワーキングセットが L1 に収まるので、§19 以降のメモリ系の改善は CoreMark には現れない。

主な寄与 (時系列): TAGE (§8)、straddle の予測 (§9)、VIPT (§11)、投機 wakeup (§16)、L2 より先のミス処理と L1D の stride プリフェッチャ (§19、§20)、MSHR 6 本と FDIV/FSQRT の高速化 (§20.7、§20.8)、ストア RFO プリフェッチ (§20.9)、毒しの絞り込み (§20.10、§20.11)、L2 512 KiB (§20.13)、STLB と DTLB 64 (§21)、L1D 32 KiB 8-way (§22)。

### 25.2 採らなかったものと繰り延べ

| 項目 | 扱い | 理由 |
|---|---|---|
| m0 の畳み込み (P5b) | 保留 (§13) | LSU の CP 床を 11.0 → 13.4 ns に上げる |
| TAGE の容量を増やす | 採らない (§21.4) | 全体 +0.3〜0.4 % |
| L1D 64 KiB 16-way | 採らない (§22) | タグの比較と複製の倍増、一般的なコアも 48 KiB 12-way まで |
| 資源量 (ROB、LQ、SQ、SB、PRF、ユニットの数) | IPC のために調整しない (§23) | 構成の選択であって構造の欠けではない |
| 予測ミスからの回復の短縮 | 行わない (§24) | 段数どおりで、1 サイクルで全体 約 0.3 % |
| L2 の置き換えと包含の方式 | 未着手 (§20.11) | 包含の犠牲による毒しの再実行。構造変更 |
| 8-way 化後の合成と配置 | ユーザが別に行う | book の合成結果の表と `synth/orfs/macro_place.tcl` は 4-way のときのもの |

### 25.3 完了時の基準

サイクル数は book (`performance.md`、`verification.md`) と CLAUDE.md に反映した。W2: N=1 10,244,783、lockstep 10,244,837 (hash `60e504ab77` 不変)、N=2 13,793,079、N=4 18,883,732、hvlinux 14,186,311、litmus N=4 4,340,781。W4: N=1 8,742,097、N=2 12,171,147、N=4 16,862,517、hvlinux 12,167,835、litmus N=4 4,299,521。

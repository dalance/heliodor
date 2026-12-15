# Phase 19 計画: 電力管理

## 1. 目的

hart の電力を、使っていない間に止められるようにする (2026-12-08、ユーザ決定)。範囲は次の 2 項目だけである。

1. WFI でのクロック停止。WFI の間もスヌープ (mem_ctrl からの probe と invalidate) には応える。あわせて、SRAM ラッパーと同じく差し替えられる ICG ラッパーで粗いクロックゲーティングを入れる。
2. hart の電源遮断。ハードウェアによる L1D の全面フラッシュ、コヒーレンス (ディレクトリ) からの離脱、電源制御器とのハンドシェイク、分離 (isolation) しやすいポート、ウォームリスタート、簡単な SoC の電源制御器、OpenSBI のフックと DT の idle state。

範囲外: DVFS (コアと uncore の間に CDC を入れない)、retention 付きの suspend、UPF (どちらもベンダーのフローで扱う)。カーネルは 7.1 のままとする (2026-12-14、ユーザ)。

Phase 15 の原則 (パラメータ化、1 概念 1 モジュール、DEAD scaffolding を持たない、RAM の分類規則) はそのまま守る。新しい機構は構成定数で切り替え、既定の扱いは各段階の終わりに決める (Phase 17 と同じ)。

## 2. 現状 (2026-12-14、master `9361bddd`)

- WFI は no-op である (`rename/decode.veryl`、fu NONE で即完了)。WRS.STO と、タイムアウト規則に当たらない WRS.NTO も no-op。アイドルの hart は WFI のループを回り続け、クロックは常に動いている。
- クロックは `clk` の 1 本で、ゲーティングは無い。SRAM は全て `sram_1r1w` と `sram_1r1w_wm` を通り、技術フローはこの 2 つを同名のマクロラッパーに差し替える。ICG も同じ方式にできる。
- Veryl のシミュレータは派生クロック (`let gclk: clock = clk & en`) を扱える (`veryl/crates/simulator/src/ir/derived_clock.rs`)。マスタクロックから組み合わせで作ったクロックは、マスタのエッジと同時に発火する (ICG の意味)。heliodor ではまだ使っていないので、速度と正しさを P0 で確かめる。
- リセットは `sys_rst` (ndmreset) と hart ごとの `core_rst` (Debug Module の hartreset) の 2 系統。`heliodor_core` は `rst` (コア領域) と `i_dc_rst` (dcache) を分けて受け、hartreset は dcache を残す。静止の判定 `o_dm_quiet` (op が無い、SB が空、dcache と I の読みスロットと両ウォーカーが空) がある。電源遮断の静止条件はこれを土台にできる。
- ディレクトリは L2 にあり (`l2cache`、ラインごとに sharer マスクと owner)、sharer は過大評価してよい (クリーンなラインを黙って捨てた L1 は載ったまま)。I-cache はディレクトリに載らない (`mem_ctrl` を通る数えない読み、整合は FENCE.I)。
- IMSIC の割込みファイルは `heliodor_core` の中にある (`u_file: imsic_file`)。Sstc の `stimecmp` もコアの CSR にある。電源を落とした hart への MSI とタイマーをどこで受けるかが、電源遮断の設計の要になる (§4.4)。
- OpenSBI は v1.9 の generic プラットフォーム (`fw_dynamic`)。HSM の hart stop は WFI で待つ既定の実装で、hart の電源は落ちない。Linux は `CONFIG_HOTPLUG_CPU=y`、`CONFIG_CPU_IDLE` は無効。

## 3. 段階と完了条件

### P0 測定の土台

- ICG ラッパー `clk_gate` (イネーブルのラッチと AND、シミュレーションと FPGA のモデル) を 1 つのユニットに入れ、Veryl の cc バックエンドとの組み合わせで既存の結果が変わらないこと、速度が落ちないこと (N=2 boot の短窓 cy/s) を確かめる。Verilator でも同じ周期数になること。
- 観測: hart ごと、領域ごとに「クロックが止まっていた周期」を数える性能配線を足す (`HELIODOR_OBS` の下)。電力の効果は、まずこの割合で見る。
- Linux ブートで各 hart が WFI にいる周期の割合を測り、効果の上限を知る (例えば N=4 では起動の後半に副 hart の多くが idle のはず)。

### P0 の結果 (2026-12-14)

- `clk_gate` (`src/core/common/clk_gate.veryl`): 立ち下がりの FF でイネーブルを取り、`clk & en_lat` を出す。FF はセルの low で透過するラッチの代わりで、エッジの直後にイネーブルが上がっても短いパルスを作らない。Veryl のシミュレータはこの形を ICG として試験している。クロックが 2 本になるモジュールでは、クロックの宣言に `'_` (暗黙の同じ領域) を付け、`always_ff` はクロックを明示する。
- 単体の試験 `test_clk_gate` (`tb/test_clk_gate.veryl`): エッジの直後に変わる乱数のイネーブルで、ゲートされた領域のエッジの数と取り込んだ値が、ゲートしないクロック側の shadow と一致する (2,000 周期のうち 1,551 エッジ)。出力された SV を Verilator で回しても同じ 1,551。
- 速度: VU と VRF のクロックを、リセット後は常に 1 のイネーブルの `clk_gate` に通した仮の版 (commit しない) で `test_w2_linux_n2` を走らせた。2^20 周期ごとの退役数は基準と全て一致した。2M→3M 周期の区間は基準 214.4 秒、仮の版 214.3 秒 (約 4,900 cy/s) で、差は無い。
- 観測の性能配線と WFI の割合の測定は、WFI が本当に待つようになる P1 で入れる。no-op の WFI ではアイドルのループと区別できず、P1 の後なら眠っている周期をそのまま数えられるからである。

### P1 WFI で本当に待つ

- WFI を no-op から「完了して静止し、起床条件まで次を取り出さない」に変える。起床条件は `(mip & mie) != 0` (グローバルな割込み許可によらない、特権仕様どおり)、デバッグの halt 要求、RNMI。
- WRS.NTO は予約セットの無効化 (probe か invalidate) でも起きる。WRS.STO は短いタイムアウトで起きる。WFI と同じ待ちの機構に載せる。
- まだクロックは止めない。機能だけを入れ、ゲート (step 1、litmus、cosim N1、N2、hvlinux) を通す。spike との co-simulation は退役の列だけを比べるので、待つ周期が増えても比較は崩れないはずだが、割込みを取る位置の扱いは確かめる。

### P1 の設計 (2026-12-14、`69775502`)

- 退役の仕方: FlushKind に `WFI` と `WRS` を足した (2 ビットから 3 ビット)。トラップしない WFI と WRS (WRS.STO と、`mstatus.TW` と `hstatus.VTW` の規則に当たらない WRS.NTO) は fu NONE、alone で、退役すると後続を全て消して次の PC へ redirect する (NEXT_PC と同じ SERIAL の redirect)。commit はそのサイクルに `o_wfi_ret` と `o_wrs_ret` を出す。
- 待ち: `wait_ctrl` (`src/core/commit/wait_ctrl.veryl`) が眠りの状態 `hold_q` を持つ。退役の辺で立ち、起床条件の次の辺で落ちる。`hold_q` の間は BPU から FTQ への積み込みを止める。退役で後続は全て消えているので、眠っている間は WFI より若い命令を 1 つも取り出さない。積み込みは全てのフェッチが通る 1 か所なので、ここで止めれば足りる。
- 起床条件: CSR の `o_wfi_wake` (M、HS、VS のいずれかの水準で pending かつ局所的に有効な割込み、または RNMI の要求。グローバルな許可は見ない)、デバッガの halt 要求と hartreset 要求。WRS は加えて LR の予約が消えたとき (probe による無効化を含む) と、`WRS_WAIT` (256) 周期待ったとき。起床が早すぎるのは仕様上かまわないが、遅れてはいけないので、条件は広めに取る。割込みと halt はグループの先頭で取るので、起床でフェッチを再開し、次の命令が先頭に来たところで取る (mepc は WFI の次)。
- Debug Mode の中と `dcsr.step` が立っている間は待たない。
- 構成定数 `WFI_WAIT` (`soc_pkg`、`heliodor_soc_smp`、`heliodor_core`): 0 なら WFI と WRS は今までどおり即座に完了する。既定は 1 (ゲート緑の後)。
- 観測: `perf.wt.wfi` と `perf.wt.wrs` (眠っている周期)。
- 試験 `p19_wait` (`test/directed/p19_wait.S`、W2 と W4): Sstc のタイマーを起床要因にして、(1) MIE が 0 の WFI が `time >= stimecmp` まで戻らない、(2) 既に pending なら即座に戻る、(3) MIE が 1 なら WFI の次の命令で割込みを取る、(4)(5) 予約を持った WRS.NTO と WRS.STO が有限の待ちの後に戻り、即座には戻らない、(6) 予約が無い WRS.NTO は即座に戻る。no-op の WFI では (1) で落ちる。

### P1 の結果 (2026-12-14、`69775502`、試験の修正 `453e14fc`、`29411872`)

| ゲート | 結果 | 周期 (基準) |
|---|---|---|
| 既定スイート (`test_w2_`、`test_w4_`、残りを分けて) | 936 件中 933 件が通過。3 件は試験側の修正で通過 (下記) | |
| `test_w2_litmus_n4` | 通過 | 4,393,917 (同じ) |
| `test_cosim_w2_linux_n1` | 通過、不一致 0 | 24,611,564 (同じ) |
| `test_w2_linux_n2` | 通過 | 30,915,488 (33,628,872、−8.1 %) |
| `test_w2_hvlinux_n1` | 通過 | 15,464,605 (同じ) |

- 落ちた 3 件は、WFI が即座に完了することを前提にした試験だった。`privd/priv` (W2、W4) は割込みを 1 つも有効にせずに S モードで WFI を実行していた。起床要因の無い WFI はいつまでも眠ってよいので、委譲して `mie` で有効にした SSIP を、`sstatus.SIE` を 0 にしたまま pending にして起きられるようにした。`test_decode` は WFI の期待値を FlushKind `WFI`、alone にした。
- N=1 のブートと hvlinux は眠る場面が無く、周期は変わらない。N=2 は副 hart が眠るようになり、共有の資源の取り合いが減って 8.1 % 短くなった。
- 眠っている周期 (`perf.wt`、`test_w2_linux_n2`、全 30,915,488 周期): hart 0 は WFI 4,535,680 (15 %)、WRS 2,208、hart 1 は WFI 27,638,170 (89 %)、WRS 15,811。P2 でクロックを止めたときの効果の上限はこの割合になる。
- 基準値 (CLAUDE.md、book) の更新は P7 の節目でまとめて行う。

### P2 WFI のクロック停止と粗いゲーティング

- コアを「WFI で止める領域」と「動き続ける領域」に分ける。止める領域はフロントエンド、rename、スケジューラ、実行ユニット、FPU、VU、ROB と commit。動き続ける領域は割込みの pending の計算 (CSR の一部と IMSIC)、デバッグの要求、dcache のスヌープ口。
- dcache は WFI の間もスヌープに応える。dcache のクロックは「probe か invalidate が来たら開ける」形にするか、dcache は常に動かすかを P2 の設計で決める (前者が電力では有利、後者が単純)。
- 粗いゲーティング: WFI に加えて、使っていない間の VU と FPU のクロックも止める (§5 の 2)。VU は命令キューが空で処理中の命令が無い間、FPU は発行キューにも実行中にも FP の op が無い間を候補とし、条件は P2 の設計で決める。
- 完了条件: ゲート緑、P0 の観測で WFI の周期がほぼ全てクロック停止になっている、Verilator で同じ周期数。

### P2 の設計 (2026-12-14)

- 止める領域: dcache、IMSIC の割込みファイル、`wait_ctrl` 以外のコア全体を `gclk` に載せる。CSR も止める側に入れる (止まった commit が動いている CSR を駆動しないため)。起床条件 `o_wfi_wake` は組み合わせなので、CSR が止まっていても読める。dcache は常に動かす (単純な方、probe と invalidate はそのまま受ける)。
- 止める条件 (`wait_ctrl`、`WFI_CG`): WFI の待ち (`hold`) で、commit が「静止」(`o_quiet`: ordering が空、dcache、islot、両方の PTW が idle) で、起床条件が無いとき、次のエッジから止める。起床で `hold` と一緒に解く。WRS の待ちでは止めない (予約の喪失を見るのに LSU を動かしておく必要がある)。止める瞬間に LR の予約を消す (`o_rsv_clr`)。
- 粗いゲーティング (`idle_gate`、`IDLE_CG`): 入力のイベントか進めるべき状態がある間 (`i_busy`) と、その後の HOLD 周期だけクロックを通す。FMA (HOLD = LAT_FMA+1)、FMISC (LAT_FMISC+1)、FDIV (計算中、hole-fill 要求、WB の間 + 2)、VU+VRF (命令 FIFO が空でない間 + 4) に付けた。`idle_gate` は 2 段目の ICG で、親は `gclk`。
- 止めることは電力のためだけで、クロックを止めなくても正しい (CG を 0 にした構成がその試験)。
- 検査: 止まっている間に、止めた側から動いている側への valid (dcache 要求、kill、drain、RFO、割込みファイルの書き込み、imem 要求) と retire record が出たら `o_chk.gate`。`idle_gate` は止まっている間に出力のイベントが出たら `o_chk.cg`。性能の配線は、止まっている間は `wt` 以外を 0 にする。
- 合成: ORFS は `synth/orfs/rtl/clk_gate.sv` で `sg13g2_lgcp_1` に差し替える (プラットフォームが `OPENROAD_CLKGATE` に使うのと同じセル)。Vivado は `synth/vivado/clk_gate.sv` でクロックをそのまま通す (構造を見る目的なので。BUFGCE は N=4 でグローバルクロックが足りなくなりうる)。

### P2 の結果 (2026-12-14)

| ゲート | 周期 | 基準 / P1 |
|---|---|---|
| suite | 936/936 | |
| `test_w2_litmus_n4` | 4,393,917 | 同じ |
| `test_cosim_w2_linux_n1` | 24,611,564 | 同じ、不一致 0 |
| `test_w2_linux_n2` | 30,915,490 | P1 30,915,488 |
| `test_w2_hvlinux_n1` | 15,464,605 | 同じ |
| `test_w4_litmus_n4` | 4,312,710 | 同じ |
| `test_w4_linux_n1` | 20,889,355 | 同じ |
| `test_w4_linux_n2` | 25,994,814 | P1 と同じ (基準 28,789,733 から −9.7 %) |
| Verilator `tb_w2_linux_n2` | 30,915,490 | Veryl と同じ、ハッシュも一致 |

- P1 の cosim W2 N=2 (`69775502`) は 30,915,488 で不一致 0。
- W2 N=2 の停止の割合: hart0 は WFI の 4,535,680 周期のうち 4,535,182 周期、hart1 は 27,638,170 周期のうち 27,637,610 周期でクロックが止まっている。動いている間も FP と VU はほぼ常に止まっている (hart0 は動いている 26.38M 周期のうち FP 26.38M、VU 26.35M)。
- Vivado `core_w2`: 299,162 LUT、108,283 FF (クロックをそのまま通す `clk_gate`、従来とほぼ同じ)。
- シミュレーション速度 (同じ負荷ではない参考値): W2 N=2 は P1 4,948 秒 → P2a 4,109 秒 → P2b 3,907 秒、W4 N=2 は P1 10,401 秒 → P2b 7,061 秒。止まった領域の評価が省かれる分速い。

### P3 IMSIC を常時電源側へ

- §5 の 1 により、電源を落とした hart への MSI を失わず、起床の要因にするため、IMSIC の割込みファイルをコアの外 (SoC の hart ごとの常時電源の塊) へ出す。CSR からの間接アクセス (`*iselect` と `*ireg`、`*topei`) はポート越しになる。

### P3 の設計 (2026-12-14)

- 新しいモジュール `hart_aon` (hart の常時電源の塊) を SoC の hart ごとに置き、M、S、ゲストの割込みファイルをコアから移す。P4 と P5 で、電源断の hart への probe の応答と電源制御の状態もここに入る。
- コアとの境界は 2 本の構造体 `soc_pkg::ImsicReq` (コアから: `miselect`、`siselect`、`vsiselect`、`hstatus.VGEIN`、M と S の書き込みと claim、ゲストの書き込みと claim、書き込みの値と命令が読んだ値) と `ImsicRsp` (コアへ: M と S の読み出しと topei と割込み、VGEIN が選ぶゲストの読み出しと vstopei、`hgeip`)。読み出しは今と同じく組み合わせで、選択の値は CSR のレジスタなので、境界をまたぐループにはならない。書き込みと claim は全て valid が 0 なら無意味な形なので、P5 の分離 (0 へのクランプ) でそのまま安全になる。
- MSI の入力 (`i_msi_*`) はコアのポートから `hart_aon` へ移る。コアの `IMSIC_IDS` は無くなる。
- リセット: 割込みファイルは `sys_rst` でリセットする (今はコアのリセットで、DM の hartreset でも消える)。hart のリセットや電源断で MSI を失わないのが目的なので、これは仕様の変更として受け入れる。
- 構成定数は足さない: 置き場所が変わるだけで、コアの中に残す版は死んだ腕になる。
- 合成: `syn_core` (コア単体) から割込みファイルの面積が抜ける。
- 完了条件: モジュールの切り出しだけなので suite で足りる。長いゲートは P7 の節目で回す。

### P3 の結果 (2026-12-14)

- suite 936/936 (W2 419、W4 413、その他 104)。AIA、IMSIC、APLIC、H、デバッグの試験を含む。

### P4 L1D の全面フラッシュとコヒーレンスからの離脱

- dcache に全面フラッシュのエンジンを入れる: 全ての set と way を舐め、dirty なラインを書き戻し、全て無効にする。cbo.flush と同じ書き戻しの経路 (書き込みバッファから AXI の応答まで) を使う。
- 離脱: ディレクトリの sharer は過大評価なので、フラッシュの後もその hart のビットは残る。電源を落とした hart への probe と invalidate は、SoC の hart ごとの常時電源の塊が即座に応える (§5 の 3)。ディレクトリの掃除はしない。
- I-cache と TLB は電源投入時のリセットで空になるので、フラッシュは要らない。

### P4 の設計 (2026-12-14)

- 起動はハードウェアから: コアに `i_flush_req` と `o_flush_done` のポートを足し、P5 の電源制御器 (P4 の間は tb) が駆動する。ISA に全面フラッシュの命令は無く、cbo.flush で全ラインを舐めるのは VA が要るうえに遅いので、電源を落とす手順の一部としてハードウェアで行う。要求を受けるのは、コアが WFI の待ちに入り、静止している (`o_quiet`: ストアバッファと MSHR が空) ときに限る。待っている間、`wait_ctrl` はクロックを止めない (フラッシュはコアのクロックで動く)。
- エンジン: dcache の中に set の番号を数える小さな状態機械を置く。1 set ごとに、使われていない tag の読みチャネル `TC_V` (静止中は MSHR の launch が無い) でその set の valid な way を読み、最初の 1 つのラインを、cbo.clean と同じ自己 probe の経路 (`clean_sel` と同じく `pr_line` と `pr_self` を差し替える) に流す。自己 probe は dirty なら書き戻してから、clean ならそのまま無効にし、ディレクトリへの離脱 (`o_lev2_v`) も出す。set に valid な way が無くなったら次の set へ進み、全 set を終えたら `o_flush_done` を上げる。
- 他の hart からの probe と invalidate は、今の `clean_sel` と同じく優先され、フラッシュはその間待つ。フラッシュ中に失ったラインを再び取りに行く要求は、静止中なので出ない。
- 期間の目安: 64 set × 8 way = 512 ラインで、1 ラインに数サイクルと書き戻しの時間。
- 離脱の残り: 黙って追い出した clean なラインはディレクトリに残るので、電源断の後の probe と invalidate には P5 で `hart_aon` が応える (§5 の 3)。
- 構成定数 `DC_FLUSH` (soc_pkg、既定 0) でエンジンを入れる。0 ではポートを 0 に畳み、エンジンは消える。
- 試験: 素の試験で dirty なラインを書いてから WFI に入り、tb が `i_flush_req` を上げ、`o_flush_done` の後に AXI 側の DRAM の値 (cbo_vis の試験と同じ見方) と、dcache の valid なラインが 0 であることを確かめる。他の hart が同じラインに書いている最中のフラッシュも N=2 で試す。
- 完了条件: 新しい試験と suite が通る。`DC_FLUSH=1` を既定にするのは、P5 で電源断の経路と一緒に。

### P5 電源制御器と電源遮断

- SoC に簡単な電源制御器 (MMIO) を入れる。hart ごとの状態: ON → 停止要求 → 静止とフラッシュ → 分離 → クロック停止 → 電源断 (リセットを保持) → OFF → 起床 (起床要因か HSM の start) → 電源投入 → リセット解除 → ウォームリスタートの番地から実行。
- 起床要因: その hart の IMSIC の pending、CLINT の mtimecmp、APLIC の直接配送、HSM の start の書き込み、デバッガの halt 要求。
- 分離しやすいポート: 電源を落とす領域 (コア、L1I、L1D、FPU、VU) から常時電源側へ出る信号を一覧にし、全て「valid が 0 なら意味が無い」形にそろえ、クランプ値 (0) で安全になるようにする。ラッパーで isolation セルを差し込める場所を 1 か所にまとめる。
- シミュレーションでの電源断のモデル: リセットの保持とクロック停止に加えて、領域内の SRAM の中身を壊す (`sram_1r1w` にシミュレーション用の消去を足す)。そうしないと、SRAM の中身が電源断を越えて残ることに頼るバグが隠れる。
- Debug Module: 電源断の hart を `dmstatus` の unavail として見せる。

### P4 の結果 (2026-12-14、`19b58f53`)

- 新しい試験 `test_{w2,w4}_dc_flush_n2` が通る。フラッシュは 1,053 サイクル (要求から完了まで、hart 1 の dirty なライン 140 本と FLAG の行)。フラッシュを待たずに dcache を消す対照では失敗する (取りこぼしを検出できる)。
- `DC_FLUSH=0` が既定で、エンジンは畳まれる。suite: W2 の arch 試験 420/420。それ以外のバッチは worktree で回す (下の運用の変更)。
- 運用の変更 (2026-12-14、ユーザ): suite は worktree で回し、本体では次の実装を続ける。段階ごとは関係する試験と W2 の arch 試験、W4 の arch 試験は幅に依存する変更のときだけ、全 suite は区切りと節目で回す。

### P5 の設計 (2026-12-14)

- 電源制御器 `pwr_ctrl`: SoC の MMIO (`0x0305_0000`、4 KiB、RERI の次) に置く。hart ごとに 3 つのレジスタを持つ。
  - `CTRL`: bit 0 を立てると、次の WFI で電源を落とす要求になる。bit 1 から上は起床要因の許可 (start、IMSIC の M、IMSIC の S とゲスト、CLINT の MTIP と MSIP、デバッガ)。hotplug の停止は start だけを許し、cpuidle の非保持の suspend は割込みも許す。
  - `START`: 書くと、その hart の start の起床要因になる (HSM の hart_start)。
  - `STATUS`: 状態 (ON、FLUSH、OFF、UP) と、最後の停止要求が電源断まで進んだかどうか。
- hart ごとの状態機械は `hart_aon` に置く。`hart_aon` は AIA でなくても置き、IMSIC の部分だけを AIA で入れる。
  - ON: 要求があり、コアが WFI で静止したら (コアの新しい出力 `o_sleep`) FLUSH へ進む。
  - FLUSH: dcache のフラッシュ (P4)。終わったときに許可された起床要因があれば、電源を落とさずに ON へ戻り、要求を下ろす (WFI はそのまま起きる)。無ければ OFF へ進む。
  - OFF: コアの領域 (L1D を含む) のクロックを止め、リセットを保持する。probe には `hart_aon` が即座に ack を返し、invalidate は捨てる (コアは何も持っていない)。許可された起床要因で UP へ進む。
  - UP: 数サイクルのリセットの後、ON へ進む。コアはリセットの番地 (OpenSBI の入口) から実行し、OpenSBI がウォームブートとして扱う。
- 分離: コアの出力は全て「valid が 0 なら意味が無い」形で、OFF と UP の間はリセットを保持するので全て 0 になる。実際の分離セルは UPF で入れ、RTL には置かない。リセットが出力を 0 に保つので、別の検査器は置かない。
- クロック: hart の領域全体 (コアと L1D) にもう 1 段の `clk_gate` を置き、`hart_aon` が OFF の間止める。WFI の `gclk` はその内側に残る。
- シミュレーションでの電源断: リセットの保持とクロック停止に加え、OFF に入るときに領域内の SRAM の中身を壊す (`sram_1r1w` 等にシミュレーション用の消去の入力を足し、固定の模様で埋める)。リセットで消えない配列 (TLB の中身、BTB、TAGE など) も含まれる。
- Debug Module: OFF の hart は `dmstatus` の `anyunavail`/`allunavail` に出す。halt 要求は起床要因の 1 つ (許可されているとき)。
- co-simulation: 電源断から戻った hart はリセットの番地から退役を始める。spike 側でその hart をリセットし直すフックが要るかを実装中に確かめる。
- P4 の仮のポート (`i_dc_flush`、`o_dc_flushed`、`i_dc_off`) は外し、`hart_aon` が駆動する。
- 構成定数 `PWR_EN` (soc_pkg、既定 0): 0 では `pwr_ctrl` が無く、`hart_aon` の状態機械は ON のまま畳まれる。
- 試験: 素の試験で、1 hart を停止要求と WFI で落とし、他の hart が `START` で起こす。落ちている間に、他の hart が落ちた hart の持っていたラインに書く (probe の代理応答)。戻った hart がリセットの番地から走り、前のデータを読めることを確かめる。suspend の形 (MSI で起こす) と、起床要因がフラッシュ中に来て電源断を取りやめる形も試す。
- 完了条件: 新しい試験と suite が通る。`DC_FLUSH`、`PWR_EN` を既定で有効にするのは P6 で Linux が使う形になってから (P7)。

### P5 の結果 (2026-12-14)

- 実装: `pwr_ctrl` (`src/peripheral/pwr_ctrl.veryl`)、`hart_aon` の状態機械 (AIA でなくても置く)、core wrapper の中の hart の領域のクロックゲート、SRAM の `i_erase` (ORFS の置き換え部品は使わない口を足しただけ)、Debug Module の `i_off`。P4 の仮のポートは外し、`DC_FLUSH` は SoC では `PWR_EN` から決まる。
- 試験 `test_{w2,w4}_pwr_down_n2` (約 10,000 サイクル): hart 1 が dirty なライン 140 本を持ったまま自分で電源断を要求し、hart 0 がフラッシュ中と電源断後にそのラインへ書いてから読み戻し、`START` で hart 1 を起こす。hart 1 はリセットの番地から走り、消去されたキャッシュの状態から同じラインを読み戻す。フラッシュを待たずに電源を落とす対照では失敗する。
- 試験 `test_{w2,w4}_pwr_wake_n2` (約 900 サイクル): MTIP が出ている状態での電源断の要求がフラッシュの後に取りやめになり (REQ と DOWN が 0)、その後の電源断が MSIP で起きる。
- MSI での起床は、P6 の Linux の cpuidle で確かめる (素の試験には AIA の構成が要るため)。

### P6 ファームウェアと Linux

- OpenSBI: 電源制御器の fdt_hsm ドライバ (`patches/opensbi-*.patch`) を足し、hart_stop と hart_start を本物の電源断にする。非保持の suspend (`SBI_HSM_SUSPEND_NON_RET_DEFAULT`) も同じ経路に載せる。M モードの CSR はウォームブートでの再初期化に任せ、S モードの文脈は Linux が保存する。
- DT: 電源制御器のノードと、`cpu-idle-states` (保持 = WFI、非保持 = 電源断) を足す。Linux は `CONFIG_CPU_IDLE` と `cpuidle-riscv-sbi` を有効にする。
- Sstc の `stimecmp` は電源断で失われる。非保持の suspend の間のタイマー起床は、ファームウェアが `stimecmp` を退避して `mtimecmp` に移す形を候補とする (P6 の設計で決める)。
- `/init` の検査: CPU hotplug で hart の電源が実際に落ちて戻ること、cpuidle の非保持の状態に入った回数が 0 でないこと。

### P6 の設計 (2026-12-14)

- 起床後の経路: 戻った hart はリセットの番地の ROM の前段から OpenSBI の `_start` に入る。OpenSBI はコールドブートのくじが済んでいるので、hart 0 でもウォームブートに進む (`_wait_for_boot_hart` から `_start_warm`)。HSM の状態 (START_PENDING または SUSPENDED) に従って Linux へ戻る。前段とくじの扱いは変えない。
- OpenSBI のドライバ `heliodor,pwr-ctrl` (fdt_hsm、`patches/opensbi-*.patch` に足す):
  - `hart_start`: その hart の `START` に書く。
  - `hart_stop`: `CTRL` = REQ と start の起床を書き、WFI。戻ってきたら (取りやめ) OpenSBI の既定の待ちに任せる。
  - `hart_suspend` (非保持の既定 `0x80000000`): `stimecmp` を退避して同じ値を CLINT の `mtimecmp` に書き、`CTRL` = REQ と、IMSIC の M と S、MTIP、MSIP、外部線の起床を書いて WFI。取りやめで戻ったら `CTRL` を下ろし、`mtimecmp` を戻して保持の suspend と同じに扱う。
  - `hart_resume` (ウォームブートの後): `stimecmp` を戻し、`mtimecmp` を遠くへ戻す。
  - 保持の suspend は今の WFI (P2 のクロック停止) のまま。
- Sstc の `stimecmp` の扱いは上のとおり、ファームウェアが `mtimecmp` へ移す。Linux には、タイマーが起床できる (`local-timer-stop` を付けない) と見せる。
- DT (`test/linux/dts/*.dts`): `pwr-controller@3050000` のノードと、`idle-states` に非保持の状態 (`riscv,idle-state`、`riscv,sbi-suspend-param = <0x80000000>`、短めの滞在時間) を足し、各 cpu に `cpu-idle-states` を付ける。boot の harness の PMA の表に、そのページを IO として足す。
- Linux: `CONFIG_CPU_IDLE` と `CONFIG_RISCV_SBI_CPUIDLE` を `kernel.frag` に足す。
- `/init` の検査: CPU hotplug (今もある) で hart の電源が実際に落ちて戻ることと、非保持の状態の使用回数 (`/sys/devices/system/cpu/cpu*/cpuidle/state*/usage`) が 0 でないこと。harness は hart ごとの電源断の回数を数えて表示し、`PWR_EN` では 1 回以上を合格の条件にする。
- co-simulation: spike は電源断を知らない。SoC が hart の領域のリセットの解除 (UP から ON) を観測の出力に出し、cosim はその hart の spike の processor をリセットして、リセットの番地から比べ直す。`pwr_ctrl` の読み出しは他の MMIO と同じく DUT の値を渡す。
- 構成: `PWR_EN=1` で Linux のゲート (N=1、N=2、hvlinux、I/O) を回す。基準のサイクル数は変わる (アイドルの hart が電源を落とすため)。既定の切り替えと基準の更新は P7 で行う。
- 完了条件: `PWR_EN=1` で cosim N=1、N=2 の boot が 0 mismatch で通り、`/init` の検査が通る。

### P6 の結果 (2026-12-15、`bbddbcc4`)

- OpenSBI のドライバ `heliodor,pwr-ctrl` (`test/linux/patches/opensbi-heliodor-hsm.patch`、`CONFIG_FDT_HSM_HELIODOR`)。`hart_stop` は電源断の後 `SBI_ENOTSUPP` を返し、OpenSBI の既定のウォームブートの待ちに入る。Smepmp の下では M モードも電源制御器のページに触れないため、probe でルートドメインにそのページを足す。
- `stimecmp` は `hart_suspend` で退避し、OpenSBI のタイマー (`mtimecmp`) で起床を予約し、`hart_resume` で戻す。
- `hart_aon` の変更: フラッシュの終わりに起床の要因が出ていても電源断を取りやめない。コアが WFI に留まっていれば OFF へ進み、すぐ UP に戻る。取りやめはコアが WFI を出たときだけ。Linux の hart は自分のものでない割込み (例えば mie にない MTIP) を待つことがあり、取りやめにすると REQ が下りないまま WFI で止まり続けるため。`pwr_wake` の試験はこの形に書き換えた。
- Linux: 周期ティック (`HZ_PERIODIC`) では ladder governor が短いブートの中で深い状態に入らないため、`NO_HZ_IDLE` と menu governor にした。`/init` は 5 ms の nanosleep を最大 10 回挟み、非保持の状態の使用回数が 0 でないことを確かめる。
- co-simulation: SoC に hart ごとの `o_pwr_off` を出し、cosim はその立ち上がりで spike の hart をリセットする (`hc_reset`)。電源断で失われた x レジスタは、書かれるまで DUT の値を取る。spike はリセットで PMP の entry 0 を全許可にするが、heliodor はリセットで PMP を全て無効にするので、spike 側を消す (コールドブートの比較もこれに揃った)。
- 電源断の回数は boot の harness が表示する (合格の条件にはしていない。cpuidle は `/init` が検査する)。
- 結果 (`PWR_EN=1`、全て pass):

| ブート | サイクル | 電源断 |
|---|---|---|
| cosim W2 N=1 | 26,789,335 (0 mismatch) | 2 |
| cosim W2 N=2 | 33,317,676 (0 mismatch) | 72 |
| cosim W4 N=1 | 22,999,583 (0 mismatch) | 2 |
| cosim W4 N=2 | 29,175,620 (0 mismatch) | 75 |
| W2 I/O N=1 | 31,984,721 | 0 |
| W2 I/O N=2 | 32,531,549 | 54 |

- N=1 の増分 (+2.2M) は主に `/init` の nanosleep による。I/O の `/init` (`init_io.c`) は眠らないので N=1 では電源断が起きない。
- suite: `test_w2_` 421/421、残りのバッチ (test_a〜test_v、`test_w4_pwr`) 全 pass。hvlinux、litmus N=4、N=4 boot、ioload は P7 で回す。

### P7 節目

- 全ゲート、新しい試験 (下記)、文書 (book の SoC integration に電源の章、CLAUDE.md の基準値)。
- リポジトリ全体に `veryl fmt` を通す (今のバイナリでは既存の約 270 ファイルに差分が出る)。整形だけの 1 コミットにし、その後 `veryl check` と suite で中身が変わらないことを確かめる。フェーズの途中では既存ファイルに整形を当てない。

### P7 の結果 (2026-12-15)

- 既定の切り替え `2287f190`: `PWR_EN` を 1 にした。
- スイッチの削除 `e90c59f4`: SoC の `WFI_WAIT`、`WFI_CG`、`IDLE_CG`、`PWR_EN` を消して常に有効にした (ユーザ決定、`PWR_EN=0` の試験は作らない)。コアの中の `exec_port` の CG、`wait_ctrl` の EN/CG、`idle_gate` の EN はモジュールの引数として残す (単体試験が CG=0 で使う)。
- 整形 `f6e451ee`: リポジトリ全体に `veryl fmt` を当てた (220 ファイル)。整形の前後で `veryl build` の出力 334 ファイルを空白を除いて比べ、差分 0。`veryl check` は警告 0。今の veryl の fmt は、折り返しや長い項目を含む整列の組で 2 つの幅を往復するため、3 ファイル (`heliodor_soc_smp.veryl`、`sq.veryl`、`test_arch_common.veryl`) は `veryl fmt --check` が通らない。狭い方の形でコミットし、veryl 側で直す。
- 全ゲート (全て pass):

| ゲート | サイクル | 旧基準 | 電源断 |
|---|---|---|---|
| suite (整形後のツリー) | test_w2_ 421、test_w4_ 415、残り全 pass | | |
| litmus N=4 W2 / W4 | 4,393,918 / 4,312,711 | 4,393,917 / 4,312,710 | |
| cosim N=1 W2 / W4 | 26,789,335 / 22,999,583 | 24,611,564 / 20,889,355 | 2 / 2 |
| cosim N=2 W2 / W4 | 33,317,676 / 29,175,620 | 33,628,872 / 28,789,733 | 72 / 75 |
| N=4 | 42,086,521 | 39,035,437 | 143 |
| hvlinux W2 / W4 | 15,464,547 / 13,969,124 | 15,464,605 / 13,964,422 | |
| AXI N=1 | 28,657,249 | 25,954,189 | |
| U-Boot N=1 | 31,525,563 | 31,538,057 | 0 |
| I/O N=1 W2 / W4 | 31,984,721 / 25,461,642 | 31,274,955 / 24,645,922 | 0 / 0 |
| I/O N=2 W2 / W4 | 32,531,549 / 26,458,682 | 29,315,487 / 24,378,396 | 54 / 56 |
| litmus ioload N=4 | 4,472,645 | 4,467,868 | |
| Linux ioload N=4 | 41,803,214 | 39,469,837 | 151 |

- N=1 と N=4 の増分は主に `/init` の nanosleep (cpuidle の検査) による。W4 N=4 のブートはゲート外で回していない (book の表は空欄にした)。
- 文書: book の SoC integration に電源管理の節 (電源断の手順、ファームウェアと Linux)、メモリマップとファームウェアの要件、Running Linux と Verification の記述、CLAUDE.md と book の基準値、README。

## 4. 設計の論点

### 4.1 クロック領域の境界

止める領域から動き続ける領域へ渡る信号は、止まっている間も値が保たれる (FF の出力なので) が、動き続ける側がその値で動作を続けてよいかを境界ごとに確かめる。境界の一覧を P2 の設計で作る。

### 4.2 WFI と割込みの順序

WFI が完了してから眠るので、WFI の後の命令は起床まで取り出さない。起床後に割込みを取るのは今と同じ ROB の先頭である。WFI の直前に pending になった割込みで眠らないことを確かめる試験を作る。

### 4.3 電源断と co-simulation

spike は電源断を知らない。電源制御器は MMIO のデバイスなので、co-simulation では他の MMIO と同じく DUT の値を spike に渡す。電源断から戻った hart はウォームリスタートの番地から退役を始め、spike 側ではその hart をリセットし直す必要がある。cosim のフックの追加が要るかを P5 で確かめる。

### 4.4 IMSIC の置き場所

非保持の suspend (cpuidle) では、Linux は割込みをその hart に向けたまま眠る。その間に来た MSI を受け、起床の要因にするには IMSIC が常時電源側に要る。コアの中に置いたまま領域だけを分ける (UPF で階層の一部を常時電源にする) 方法もあるが、リセットも分かれるので、モジュールとしてコアの外へ出すほうが境界がはっきりする。

## 5. 決めたこと (2026-12-14、ユーザ)

1. IMSIC の割込みファイルはコアの外 (SoC の hart ごとの常時電源の塊) へ出す。cpuidle の非保持の suspend まで対応する (P3)。
2. 粗いゲーティングは、WFI の停止に加えて、使っていない間の VU と FPU も止める (P2)。
3. 電源を落とした hart への probe と invalidate には、SoC の hart ごとの常時電源の塊が即座に応える。mem_ctrl は電源の状態を知らない (P4)。
4. 新しい機構は構成定数で入れ、各段階の完成とゲート緑の後に既定を有効へ切り替える (Phase 17 と同じ)。

## 6. 試験

- 素の試験 (bare-metal、`test/` 配下): WFI での待ちと起床 (各起床要因)、WFI の間の probe、WFI の直前の割込み、WRS.NTO の予約無効化での起床、1 hart の電源断と復帰、他の hart がそのラインに書いている最中の電源断、電源断の hart への MSI と起床。
- litmus: N=4 の battery を、hart の電源断と復帰を混ぜて回す変種。
- Linux: 既存の boot に加えて、CPU hotplug と cpuidle を `/init` で検査する。
- ゲートは CLAUDE.md の手順に従う。P2 以降はクロックの領域を変えるので、Verilator の N=2 も手順ごとに回す。

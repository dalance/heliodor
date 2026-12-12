# Phase 18 計画: 周波数

## 1. 目的

コア全体の段数を組み直し、周波数を上げる (2026-12-08、ユーザ決定)。

- 細かい経路の短縮はしない。1 サイクルに詰め込まれた仕事を単位ごとに見直し、VU、LSU と D-cache、その他を一緒に組み直す。レイテンシが伸びることは受け入れる。
- 目標の周期は ns ではなく FO4 で決める。プロセスや配置の条件が変わっても目標の意味が変わらないようにするためである。
- 数字合わせの段切りはしない。一般的な構成と比べて不自然に長い経路を削り、自然な段の構成に近づける (Phase 16 §14.1 の方針)。一般的な構成どおりの経路 (wakeup と select、rename のグループ内の依存、load-use など) は、目標を少し超えても対象にしない。
- DVFS は対応しない (Phase 19 の範囲外)。コアと uncore の間に CDC は入れない。

Phase 15 の原則 (パラメータ化、1 概念 1 モジュール、DEAD scaffolding を持たない、RAM の分類規則) はそのまま守る。

## 2. 担当の分担

- ASIC の合成と配置配線 (ORFS、IHP SG13G2) は heliodor2 セッションが担当する。測定の依頼と結果の受け取りはそちらを通す。
- このセッションは RTL の組み直し、Vivado での短い確認、IPC の評価、ゲートを受け持つ。
- 各手順の測定は master か作業 branch の commit を指定して依頼し、結果は commit と一緒にこの文書に記録する。

## 3. 現状 (2026-12-12、master `98e2b608`)

### 3.1 ORFS の既存の結果 (heliodor2、orfs7)

- 元の commit は master `de2e9560` (2026-12-06、Phase 16 完了の後、Phase 17 M1 の前)。W2、VLEN 128、L1D 8-way 32 KiB、STLB 2 個。top は L2 を含まない `syn_core`。
- 配線後 (`6_finish`)、制約 30 ns、corner は typ (1.20 V、25 °C、マクロも typ)。クロックは propagated で latency 約 4.6 ns、setup skew 2.30 ns。
- WNS −3.14 ns (最小周期 33.14 ns)、TNS −2453.82 ns。最悪の −3.14 ns は合成が作った `vexec` → `vrf_wd` の経路 (§3.3)。
- 経路はどれも論理 70〜120 段に buffer 50〜130 段が加わった形で、遅延の 4〜5 割が buffer である。原因は fanout の大きい信号と、11 mm 角のダイを渡る中継。VU の中には、約 50 µm の範囲で fanout 1〜2 の buffer が 52 段連なって 3.4 ns を占める箇所がある。

ユニット別の最悪 (30 ns の制約。heliodor2 の集計は `vexec` を通る経路を除いている):

| 終点 | slack (ns) | 始点と中身 |
|---|---|---|
| VRF の書き込み (`u_vrf/vrf`) | −1.77 | `u_vu/h_instr`。論理 99 段 15.6 ns、buffer 131 段 16.0 ns、配線 1 ns 未満 |
| D-cache のデータバンク (`wb_d`) | −1.77 | `u_csr/o_debug_mode`。dvirt → DTLB → AMO とストアのパイプ → D-cache の受け付け (`a_v`) → RFO の判定 → 書き込み |
| D-cache の `pwa`、`fwd_d`、`fwd_q` | −1.21、−0.85、−0.09 | 同じ経路 |
| `u_vum` のアドレス (`exc_tval`、`va_q`) | −0.23、−0.16 | VU |
| `u_sb` → `o_probe_ack` (出力) | +0.08 | |
| D-cache のマクロの制御入力 | +0.45 | |
| SB の `e_data`、`e_line`、`e_strb`、`e_wrap` | +0.56 〜 +1.31 | |

負の終点の数:

| 条件 | slack < 0 | < +1 ns | < +2 ns |
|---|---|---|---|
| `vexec` を除く | 745 | 2,174 | 9,407 |
| VRF の書き込みも除く | 31 | 605 | 5,938 |

### 3.2 ライブラリの値

FO4 (`sg13g2_inv_1` で 4 個の `inv_1` を駆動、配線なし): typ 約 69 ps、slow (1.08 V、125 °C) 約 106 ps。以下は typ で換算する。

| SRAM マクロ (2 ポート) | clk → Q typ | FO4 | clk → Q slow |
|---|---|---|---|
| 256x32 | 3.07 ns | 44 | 5.30 ns |
| 512x32 | 3.93 ns | 57 | 6.61 ns |
| 1024x32 | 4.45 ns | 64 | 7.45 ns |

setup は MEN、WEN が 0.47 ns、REN 0.27 ns、ADDR、DIN、BM は負 (typ)。

- 最悪の VRF の経路は論理だけで約 225 FO4、buffer を含めて約 460 FO4。一般的な OoO コアの 1 段 (15〜40 FO4) とは桁が違う。
- 一方、この PDK の SRAM マクロは読むだけで 44〜64 FO4 かかる。SRAM を読む段の自然な下限はここで決まり、目標の FO4 (P1) はこの値を基準に選ぶ。

### 3.3 false path と確認済みのこと

- `vexec` → VRF: 合成が作った経路である (2026-12-12、STA の再実行で確かめた)。RTL では `o_vd_data` は `i_exec` に依存せず、`i_exec` が VRF に届くのは書き込みの有効信号 (`at_head` → `va_run` → `va_step` → `o_vd_wen`) だけである。その経路 (`-through vrf_we`) は slack +10.28 ns (論理 35 段、buffer 34 段) で短い。最悪の −3.14 ns は `vexec` → `vrf_wd` → VRF の D で、合成が有効信号の選択をデータ側に畳み込んだために現れた (論理 118 段、buffer 149 段)。ネットリスト上は本物なので STA から除かないが、RTL の構造としての VU の最悪は `h_instr` を始点とする −1.77 ns である。VRF の書き込みを組み直せば両方が消える。なお `vexec` 自体は VU のヘッド (`vh`) から `u_vua` の `grp_ok` を通って VU に戻る信号で、1 サイクルの中で VU と adapter を往復している。
- D-cache の経路が通る `hpm_ev[4]`: 偽の依存ではない。`hpm_ev[4]` は `perf.dc.accept` (`heliodor_core.veryl`) で、D-cache の各ポートの受け付け `a_v` の OR である (`dcache.veryl` の `o_perf.accept`)。`a_v` は RFO の判定とストアの経路でも使われ、合成で共有された OR のノードにこの名前が付いただけである。カウンタ側は csr で登録してから数えるので、そちらへの経路は無い。

### 3.4 経路の分類 (P0、orfs7 の集計)

slack < +2 ns (データ経路が約 28 ns 超) の終点は、2 つの円錐にまとまる。他のユニットはここに入らない。

**VU の円錐** (始点は全て `u_vu/h_instr`、VU のヘッド命令):

| 終点 | 本数 | 最悪 slack | 論理 / buffer |
|---|---|---|---|
| `u_vrf/vrf` | 3,469 | −1.77 | 98 段 15.3 ns / 131 段 16.0 ns |
| `u_vum/o_exc_tval`、`va_q` | 47 | −0.23 | 123 段 17.9 ns / 75 段 11.9 ns |
| `u_vu/va_mu_q` | 1 | +1.88 | |

1 サイクルの仕事は、ヘッド命令のデコード → 要素の演算と 11 段の `o_vd_data` の mux → VRF の書き込み (または `u_vum` のアドレスと例外値) である。ネットリストでは、ヘッドから `u_vua` を往復する `vexec` がデータ側に畳み込まれ、−3.14 ns になっている (§3.3)。VRF の経路には、配置の修正で入った fanout 1〜2 の buffer が約 50 µm の範囲に 52 段 (3.55 ns) 連続して入っている。配線の距離では説明できないので、ツールの挙動として別に見る。

**LSU の円錐** (始点はほぼ全て `u_csr` の `debug_mode` の FF):

経由は `u_csr` → `xlate_ctx` 相当の結線 → `mem_pipe` → DTLB → `mem_pipe` → PMP → D-cache の受け付け (`a_v`) → タグ比較 → `u_dc/u_data` のバンク。SB や atomic へは、タグ比較の後で分かれる。

| 終点 | 本数 | 最悪 slack |
|---|---|---|
| D-cache のバンク (`wb_d` 164、`pwa` 57、`fwd_d` 69、`fwd_q` 110、`wb_m` 277、他) | 684 | −1.77 |
| SB (`e_data` 4,096、`e_line` 272、`e_strb` 512、`e_wrap` 8、`tail_q`) | 4,889 | +0.56 |
| atomic (`bo_cnt_q`、`bo_exp_q`、`o_wdata`、`res_q`、`out_q`、`ph_q`) | 249 | +1.41 |
| 2 本の walker (`w_wr_q`、`w_clean_q`) | 3 | +1.55 |
| 出力 `o_probe_ack` (始点 `u_sb/e_line`)、`o_dmem_wstrb` (始点 MSHR) | 65 | +0.08 |

論理は 54〜83 段 (14〜18 ns)、buffer は 49〜60 段 (11〜16 ns)。1 サイクルの仕事は、特権と仮想化の状態から有効な翻訳の文脈を作り、DTLB を引き、PMP と PMA を検査し、D-cache が受け付け、タグを比較し、RFO を判定して、データバンクへ書く (または SB のエントリを更新する) ところまでである。`mem_pipe` の m1 (翻訳) と m2 (要求) が同じサイクルにあること (Phase 16 P5a の VIPT) と、ストアの書き込みの判定がタグ比較と同じサイクルにあることの 2 つが重なっている。

### 3.5 コア全体の分布 (orfs7 の `6_final.odb` に STA をかけ直した、ECO 後、`6_final.spef`、typ、false path なし)

終点は 231,476 本。必要な周期 (30 − slack、クロックの latency と skew を含む) で見ると、データ経路が 20 ns を超える終点が 28,879 本、15 ns を超えるものが 57,052 本、10 ns を超えるものが 150,121 本 (65 %) ある。

ユニットごとの最悪 (必要な周期の長い順。論理と buffer は最悪経路の段数):

| ユニット | 必要な周期 (ns) | 論理段 / 遅延 | buffer 段 / 遅延 | 最悪の始点 |
|---|---|---|---|---|
| `u_vrf` | 33.1 | 118 / 17.2 | 149 / 15.5 | `u_vu/h_instr` (`vexec` 経由、§3.3) |
| `u_dc/u_data` | 31.8 | 67 / 17.6 | 54 / 14.3 | `u_csr/o_debug_mode` |
| `u_vum` | 31.6 | 144 / 19.5 | 95 / 11.6 | `u_csr/vt_q` (`vexec` 経由) |
| `u_sb` | 29.4 | 82 / 17.1 | 60 / 11.8 | `o_debug_mode` |
| `u_at`、`u_dptw`、`u_iptw` | 28.1〜28.6 | 73〜75 / 15.2〜15.7 | 51〜52 / 12.4〜12.5 | `o_debug_mode` |
| `u_vu`、`u_vua` | 27.6〜28.1 | 118〜119 / 16.1〜16.4 | 91〜92 / 11.4 | `u_vu/h_instr` |
| `g_ep` (実行ポート) | 27.2 | 70 / 23.2 | 10 / 2.9 | `u_fdiv` の WB |
| `g_mp` (mem pipe) | 26.7 | 64 / 19.3 | 22 / 6.6 | `u_csr/pmpaddr` |
| `u_dc/u_tags`、`u_dc/g_pf`、D-cache の他 | 24.9〜26.0 | 63〜67 / 14.7〜16.0 | 38〜48 / 8.4〜10.7 | `o_debug_mode` |
| `g_rs`、`g_iq` | 24.3〜24.8 | 64〜67 / 19.8〜19.9 | 13 / 3.8〜4.1 | `u_csr/pmpaddr` |
| `u_lq` | 24.4 | 32 / 13.1 | 19 / 10.4 | MSHR の `st_q` |
| `u_csr`、`u_flush` | 21.5〜23.0 | 20〜29 / 13.0〜15.2 | 16〜19 / 7.4〜8.0 | `u_rob/o_head` |
| `u_dc/u_mshr` | 22.3 | 38 / 15.7 | 12 / 5.9 | `u_sb/e_line` |
| `u_bt`、`u_dtlb`、`u_rob`、`u_ifu`、`u_sq` | 20.7〜21.4 | 22〜51 / 10.3〜14.9 | 16〜25 / 6.2〜9.3 | `u_rob/o_head` ほか |
| `u_itlb`、`u_ic`、`u_ftq`、`u_trig`、`u_bpu` | 18.2〜19.4 | 16〜28 / 7.1〜12.1 | 17〜26 / 6.9〜10.4 | `u_rob/o_head`、BTB の SRAM (clk → Q 3.96 ns を別に含む) |
| `u_commit` | 17.2 | 35 / 11.7 | 20 / 4.9 | `o_debug_mode` |
| `u_ren`、`u_fl_*`、`u_prf_*`、`u_ext` | 15.3〜16.0 | 15〜31 / 7.1〜11.1 | 12〜19 / 3.5〜8.4 | `u_rob/o_head`、D-cache の応答 |
| `u_arb`、`u_io`、`u_rq`、`u_dp`、`u_islot` | 4.8〜14.2 | | | |

読み取れること:

- 必要な周期は 3 つの層に分かれる。VU と LSU の円錐が 28〜33 ns、実行ポート、mem pipe、IQ、RS、D-cache のタグ、LQ が 24〜27 ns、それ以外 (フロントエンド、rename、ROB、commit、TLB、CSR) が 15〜23 ns である。
- 論理段で見ると、rename、PRF、I-cache、ROB、TLB は 15〜23 段で、一般的な構成に近い。円錐の 64〜144 段とは別の層である。
- 遅延のうち buffer の割合は、円錐で 4〜5 割、それ以外でも 3〜5 割ある。11 mm 角のダイと配置の固定 (§7) により、段を切っても各段に buffer の遅延が残る。
- 静的な CSR が始点の経路が多い: `debug_mode` (LSU の円錐の全体と `u_commit`)、`pmpaddr` (mem pipe、IQ、RS、`u_arb`、`u_io`)、`vt_q` (`u_vum`)。また ROB のヘッド (`u_rob/o_head`) が CSR、flush、TLB、I-cache、rename、free list に 20 ns 前後で届いている。

### 3.6 元の commit からの差分

`de2e9560` から master までのコアの変更は Phase 17 の M1〜M5 である。P0 の手順 3 で、分類した経路に触れるかを確かめる。

- 1 サイクルの経路に入りうるもの: ALU の Zbkb、Zbkx、Zknh (`d7f8aa34`)、`pmp_check` の Smepmp (`f2016cc0`、D-cache の背骨の PMP)、L1D の SECDED と毒 (`1c2757b0`、`ECC_EN` 0 では畳まれる)、AIA の CSR と IMSIC のファイル、Smrnmi、Smdbltrp (trap と CSR)、ライン補充のバスエラー (`146eeb61`)。
- コアの外 (今回の範囲外): AIA、I/O 経路、IOMMU、RERI、L2 の ECC。

### 3.7 その他

- 段ごとのレイテンシ自体は普通か浅い (ALU 1、MUL 2、FMA 3、LD_LAT 3、I-cache 1)。長いのは段の数ではなく、1 サイクルに入っている仕事である。
- Vivado (`core_w2`、10 ns の制約、合成後) では Phase 16 §14 の後の最悪が 10.14 ns (bypass → FMA の第 1 段)。FPGA の LUT の段数と配線は ASIC の FO4 と比べられないので、Vivado は回帰の早い確認にだけ使う。
- ASAP7 (FakeRAM2.0 のマクロ、時間は推定) の実行が heliodor2 で進行中。最悪は同じく `u_vu` → `u_vrf` の書き込みで、配置後の論理が約 6.4 ns。

## 4. 評価の方法

- 周期: ORFS の結果を FO4 に直した値。FO4 は ORFS と同じ typ の corner の値 (§3.2、69 ps) を使う。経路は論理 (セルの段数) と配線 (buffer と配線の遅延) に分けて記録する。
- SRAM マクロのアクセス時間 (clk → Q と setup) は段の下限として別に記録する。SRAM を読む段は、アクセス時間に少しの論理を足したものを目標とする。
- 時間あたりの性能: IPC × 周波数。IPC は CoreMark と Dhrystone (`test_cbench_*`) と SPEC の quick set (SimPoint による推定) で測る。CoreMark に特化はしない。
- 規模: ORFS のセル面積と Vivado の LUT/FF。段の追加による FF の増加を記録する。

## 5. 手順

### P0 測定の土台

配置後まで流すと 1 日以上かかり、その間は進めない。そこで heliodor2 が持っている既存の ORFS の結果 (master `de2e9560`、Phase 17 M1 の前) から始める (2026-12-12、ユーザ)。その後の変更は主に Phase 17 の周辺機構 (AIA、I/O、RAS) で、コアのパイプラインの段の構成はほぼ変わっていない。そのため、どこを組み直すかを決めるにはこの結果で足りる。

1. heliodor2 から既存の結果を受け取る (§3.1〜§3.5、受け取り済み)。
2. 負の終点を、始点と終点のユニット、1 サイクルに入っている仕事 (例: 「デコード + mux 11 段 + VRF 書き込み」)、論理の FO4、配線の FO4 で分類する。
3. 結果の commit と現行 master の差分のうち、分類した経路に触れるもの (Phase 17 の CSR、PMP、Smepmp、RAS の検査など) を確認し、新しく長くなった経路が無いか RTL と Vivado で見る。
4. false path と見える経路は、RTL の依存 (データと有効信号の両方) と FF 挿入テストで確かめ、本物と分ける。

このセッションは並行して、各ユニットの段の構成 (段ごとの仕事とレイテンシ) を一覧にし、P0 の分類と突き合わせる。

新しい ORFS の測定は、A を終えた後の配置後の STA と完了時の配線後だけ heliodor2 に依頼する。

### P1 目標の決定 (ユーザ判断)

§3.5 の分布から、目標の候補は 3 つある。必要な周期は配置を固定した orfs7 の値で、buffer を含む。

| 候補 | 1 段の論理 | 周期の見込み | 組み直す範囲 |
|---|---|---|---|
| A | 約 30 段 (約 60 FO4、SRAM マクロ 1 回の読みと同じ程度) | 20〜23 ns (今の 1.45〜1.6 倍) | VU、LSU の円錐 (D-cache、SB、atomic、walker)、実行ポート、mem pipe、IQ と RS、D-cache のタグとプリフェッチ、LQ、静的な CSR の fan-out |
| B | 約 20 段 | 約 15 ns (2.2 倍) | A に加えて、ROB のヘッドからの broadcast (CSR、flush、TLB、I-cache、rename)、フロントエンド (ITLB、I-cache、FTQ、BPU)、commit。rename と PRF が境界 |
| C | 約 10〜15 段 | 約 10 ns (3.3 倍) | 終点の 65 % が超える。rename、PRF、I-cache も分ける必要がある。SRAM の段は clk → Q 4.45 ns と skew 2.3 ns で論理の余地が約 3 ns しか残らない |

提案は A。理由:

- A は「一般的な構成と比べて不自然に長い経路を削る」(§1) にそのまま当たる。rename、PRF、I-cache、ROB、TLB は今 15〜23 段で一般的な構成に近く、A はそれ以外の 64〜144 段の円錐を同じ層まで下ろす。
- 1 段の論理を SRAM マクロ 1 回の読み (44〜64 FO4) に揃えるので、SRAM の段と論理の段の釣り合いが取れる。
- B と C は、一般的な深さの論理を、配置で決まる buffer の遅延のために切ることになる。配置を固定したまま (§7) では、組み直しより配置の問題が大きい。A を終えた後に、配置の見直しと合わせて判断する。

A を終えたら、配置後の STA (heliodor2) で、全ユニットが同じ層 (20〜23 ns) に揃ったことを確かめる。

【決定】(2026-12-12、ユーザ) 目標は A。IHP 130 nm に最適化する必要はないので、A まで進めた後、ASAP7 の結果も見てその先 (B 以降) を判断する。

### P2 以降 組み直し (目標 A)

順序 (提案):

| 手順 | 対象 | 内容 |
|---|---|---|
| P2 | 静的な CSR の fan-out | `debug_mode`、`pmpaddr`、`vt_q` など、CSR の書き込みと trap でしか変わらない値から作る翻訳と保護の文脈 (有効な特権、dvirt、PMP の範囲) を登録する。LSU の円錐の始点、mem pipe、IQ、RS、`u_arb`、`u_io`、`u_commit` に効く。CSR の書き込みは直列化されるので、1 サイクル遅れても見える挙動は変わらないはず (確かめる) |
| P3 | LSU と D-cache | 翻訳 (DTLB、PMP、PMA) とタグ比較と書き込みの判定 (RFO、SB の更新、データバンク) を別の段に分ける。Phase 16 P5a の VIPT で 1 サイクルにまとめた m1 と m2 の扱いを見直す。atomic と walker、LQ (MSHR の `st_q` から) もここで |
| P4 | VU | ヘッド命令のデコードを前の段へ、`o_vd_data` の mux と VRF の書き込みを分ける、`u_vua` との往復 (`grp_ok` → `vexec`) を登録する、`u_vum` のアドレス |
| P5 | 実行ポート、IQ、RS | FDIV の WB → bypass (70 段)、P2 の後に残る IQ と RS の経路 |

### P2 の結果 (2026-12-12、commit しない)

データ側 (mem pipe、data 側の walker、io_unit、`vu_mem_adapter`) が読む翻訳と保護の文脈 (`d_on`、`d_ctx`、`d_pmm`、`h_pmm`、PMP の entry、`pmp_sec`、`debug_mode`、トリガの設定) を 1 段のレジスタから読むようにした。フェッチ側は、リダイレクトの次のサイクルに新しい文脈が要るので生の値のまま。文脈は flushing retire でしか変わらないという前提を、HELIODOR_CHK のチェッカ (値が食い違うサイクルの同じか 1 つ前に kill がある) で確かめた。

Vivado (`core_w2`、10 ns、合成後):

| | 前 | P2 |
|---|---|---|
| LSU の円錐の最悪 (D-cache のプリフェッチャ) | 12.02 ns、48 段、始点 `mstatus[12]` | 11.68 ns、48 段、始点 DTLB の entry |
| D-cache のバンク、atomic、SB | 10.18、9.91、9.58 ns | 9.84、9.57、9.24 ns |
| FF | 104,861 | 106,467 |

CSR から文脈を作る部分は円錐の頭の数段で、約 0.3 ns しかなかった。本体は DTLB → PMP → D-cache の受け付け → タグ比較 → 書き込みで、P3 の範囲である。P2 は単独では入れず、P3 で翻訳の段を分けるときに一緒に判断する (2026-12-12、ユーザ)。変更は patch として保存した。

### P3 の設計

最悪の経路の中身 (RTL):

- mem pipe の m1 (翻訳) と m2 (要求) は同じサイクル A にある。要求の valid (`m2_go`) は TLB のミス、例外 (トリガ、PMP、ページフォールト)、PMA の cacheable で決まり、PA は TLB の出力である。
- D-cache は A で、PA の行番号でタグ (FF) を比べ (`tc_ln` → `a_hit`)、同じサイクルに排他ストア (`STORE_EXCL`) の可否と、そのバンクへのマージ、SB のドレインの衝突 (`d_conf`) と ack、プリフェッチと RFO の調停 (`pf_free` が `i_req_valid` を見る) を決める。
- そのため、DTLB の出力からタグ比較、ドレインの ack、データバンクの書き込み、SB の更新までが 1 サイクルにつながっている。

方針: VIPT を本来の形にする。`mem_pipe` の注釈は「PA を待つのはタグ比較だけ」としているが、実際にはタグ比較が A にあり、PA が A の判定全体に入っている。

- A は VA のページ内の bit (set と dword) だけでバンクを読み、ポートの占有は翻訳の前に決まる valid (m1 にロードがあること) で決める。プリフェッチと RFO の調停はこの早い valid を見る。
- PA は V へレジスタで渡し、タグ比較、MSHR の行の照合、coherence の競合の検査は V で行う。A の事象 (invalidate、departure) はレジスタに取り、V で行と比べる。
- 翻訳の結果 (ミス、例外、uncached) は V で要求を取り消す。A でポートを使ったが要らなかった要求は、プリフェッチに 1 サイクル譲らなかっただけになる。
- `STORE_EXCL` の判定とマージを V に移す。SC と AMO のコミットが 1 サイクル遅れる。ドレインの衝突は V の判定 (レジスタの入力) を見る。
- ロードの hit は今も V で決まり A + 2 で答えるので、load-use のレイテンシは変わらない。

確かめること:

- タグを V で読むと、A で起きた fill の launch (victim を落とす) の後のタグを見る。「launch で victim を落とすので、fill 中の set の他の way は hit してよい」という不変条件が V の比較で保たれるか。
- MSHR の照合と allocation (A で行う第 6 項) を V に移したときの、同じサイクルの allocation への attach。
- PA の上位がページ内の bit と食い違う場合 (起きない、VIPT の前提) のチェッカ。

代案は m1 と m2 の間にレジスタを置くこと (Phase 16 P5b の逆)。D-cache の契約は変わらないが、load-use が 1 サイクル伸び、boot で約 4 % 遅くなる (Phase 16 §13.1 の測定)。上の方針で収まらない場合に使う。

各手順の確認は Vivado (`core_w2`、合成後の論理段数) で行う。配置後の STA は A を終えた後 (P5 の後) に 1 回だけ heliodor2 に依頼する。途中で測っても、組み直していないユニットが周期を決めたまま残るので全体の周期は変わらず、配置の遅延 (buffer) は最後にまとめて見れば足りる (2026-12-12、ユーザ)。

- 1 段増やすたびに IPC を測り、§4 の時間あたりの性能で判断する。load-use が伸びる場合は投機 wakeup の扱いを合わせて見直す。
- 段を足したら側帯の信号を行単位で棚卸しする (1 サイクルずれる信号が残りやすい)。
- 繰延の項目 (`ECC_EN` の既定、Phase 17 から): SRAM の読み経路に検査が入るので、D-cache と L2 の組み直しと一緒に決める。

### 完了

- 全ユニットの経路が目標の FO4 以下 (§1 の対象外の経路を除く) を、ORFS の配線後で確かめる。
- §6 のゲートを全て通し、サイクル数の基準、book (Synthesis、Performance、Architecture の段の記述)、README を取り直す。

## 6. ゲート

CLAUDE.md の回帰の手順に従う。手順ごとに step 1、`test_w2_litmus_n4`、`test_cosim_w2_linux_n1`、`test_w2_linux_n2`、`test_w2_hvlinux_n1`。段の変更は W2 と W4 で異なりうるので W4 の対応も回す。`mem_ctrl` や I/O 経路に触れたら step 6 も。段を足すとサイクル数が変わるので、基準は手順ごとに取り直して記録する。

## 7. 決めること

【決定】(2026-12-12、ユーザ) 範囲はひとまずコア (`syn_core`) だけ。配置の条件 (利用率 45 %、マクロの配置) は Phase 18 の間は固定する。作業 branch は `phase18/freq`。

1. heliodor2 の結果の commit が古すぎる場合 (段の構成が今と違う場合) に、配置後の STA を 1 回回すか。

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
- WNS −3.14 ns (最小周期 33.14 ns)、TNS −2453.82 ns。最悪の −3.14 ns は `vexec` → VRF の経路 (§3.3)。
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

- `vexec` → VRF: 本物の経路として扱う (2026-12-12 に判定を改めた)。`o_vd_data` は `i_exec` に依存しないが、終点の `u_vrf/vrf` には書き込みの有効信号から届き、それは `i_exec` に依存する (`at_head` → `va_run` → `va_step` → `o_vd_wen` → VRF の書き込み)。`vexec` 自体は VU のヘッド (`vh`) から `u_vua` の `grp_ok` を通って VU に戻る信号で、1 サイクルの中で VU と adapter を往復している。ネットリストで `vrf_wd` の名前を通るのは、有効信号の mux がデータ側に畳まれたためと考える。したがって最悪は −3.14 ns (33.14 ns) である。
- D-cache の経路が通る `hpm_ev[4]`: 偽の依存ではない。`hpm_ev[4]` は `perf.dc.accept` (`heliodor_core.veryl`) で、D-cache の各ポートの受け付け `a_v` の OR である (`dcache.veryl` の `o_perf.accept`)。`a_v` は RFO の判定とストアの経路でも使われ、合成で共有された OR のノードにこの名前が付いただけである。カウンタ側は csr で登録してから数えるので、そちらへの経路は無い。

### 3.4 経路の分類 (P0、orfs7 の集計)

slack < +2 ns (データ経路が約 28 ns 超) の終点は、2 つの円錐にまとまる。他のユニットはここに入らない。

**VU の円錐** (始点は全て `u_vu/h_instr`、VU のヘッド命令):

| 終点 | 本数 | 最悪 slack | 論理 / buffer |
|---|---|---|---|
| `u_vrf/vrf` | 3,469 | −1.77 | 98 段 15.3 ns / 131 段 16.0 ns |
| `u_vum/o_exc_tval`、`va_q` | 47 | −0.23 | 123 段 17.9 ns / 75 段 11.9 ns |
| `u_vu/va_mu_q` | 1 | +1.88 | |

1 サイクルの仕事は、ヘッド命令のデコード → 要素の演算と 11 段の `o_vd_data` の mux → VRF の書き込み (または `u_vum` のアドレスと例外値) である。これと並んで、ヘッドから `u_vua` を往復して実行の可否を決め、書き込みの有効信号を作る経路 (`vexec`、−3.14 ns) がある。VRF の経路には、配置の修正で入った fanout 1〜2 の buffer が約 50 µm の範囲に 52 段 (3.55 ns) 連続して入っている。配線の距離では説明できないので、ツールの挙動として別に見る。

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

この 2 つの円錐の外の分布 (データ経路が 10〜25 ns の終点) は heliodor2 に集計を依頼している。P1 の目標を選ぶにはそれが要る。

### 3.5 元の commit からの差分

`de2e9560` から master までのコアの変更は Phase 17 の M1〜M5 である。P0 の手順 3 で、分類した経路に触れるかを確かめる。

- 1 サイクルの経路に入りうるもの: ALU の Zbkb、Zbkx、Zknh (`d7f8aa34`)、`pmp_check` の Smepmp (`f2016cc0`、D-cache の背骨の PMP)、L1D の SECDED と毒 (`1c2757b0`、`ECC_EN` 0 では畳まれる)、AIA の CSR と IMSIC のファイル、Smrnmi、Smdbltrp (trap と CSR)、ライン補充のバスエラー (`146eeb61`)。
- コアの外 (今回の範囲外): AIA、I/O 経路、IOMMU、RERI、L2 の ECC。

### 3.6 その他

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

1. heliodor2 から既存の結果を受け取る (§3.1〜§3.4 は受け取り済み)。残りは、2 つの円錐の外の終点の分布 (データ経路が 10〜25 ns のもの)。
2. 負の終点を、始点と終点のユニット、1 サイクルに入っている仕事 (例: 「デコード + mux 11 段 + VRF 書き込み」)、論理の FO4、配線の FO4 で分類する。
3. 結果の commit と現行 master の差分のうち、分類した経路に触れるもの (Phase 17 の CSR、PMP、Smepmp、RAS の検査など) を確認し、新しく長くなった経路が無いか RTL と Vivado で見る。
4. false path と見える経路は、RTL の依存 (データと有効信号の両方) と FF 挿入テストで確かめ、本物と分ける。

このセッションは並行して、各ユニットの段の構成 (段ごとの仕事とレイテンシ) を一覧にし、P0 の分類と突き合わせる。

新しい ORFS の測定は、組み直しの節目 (配置後の STA) と完了時 (配線後) だけ heliodor2 に依頼し、待っている間も次の単位の組み直しを進める。

### P1 目標の決定 (ユーザ判断)

P0 の分布を見て、1 段あたりの目標 FO4 を決める。候補を幾つか、それぞれに必要な組み直しの範囲と予想される IPC の損失を添えて示す。

### P2 以降 組み直し

P0 の分類に沿って、仕事の単位ごとに組み直す。今わかっている候補 (P0 で順序と範囲を確定する):

| 単位 | 内容の見込み |
|---|---|
| VU と VRF | ヘッド命令のデコードを前の段へ、`o_vd_data` の mux を 2 段に、VRF の書き込みを独立した段に。`u_vum` のアドレスも |
| LSU と D-cache | dvirt を登録、DTLB と PMA/PMP の後で段を切る、SB の RFO とタグ比較とデータバンクの書き込みを分ける。`pf_free`/`rfo_go` の判定を前の段で |
| 静的な CSR の fan-out | `debug_mode`、`pmpaddr`、dvirt など、ほぼ変わらない CSR の値を使う場所の近くで登録する |
| flush と kill の broadcast | ダイを横切る配線が主なら、受け手の側で 1 段登録する |
| フロントエンド | BPU (TAGE) の予測ループ、I-cache → extract。予測は 1 ブロック/サイクルを守り、必要なら上書き型の 2 段予測に |
| rename と dispatch、IQ、commit | P0 で目標を超えたものだけ。wakeup と select の 1 サイクルのループは保つ |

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

1. P1 の目標 FO4 (P0 の後)。
2. heliodor2 の結果の commit が古すぎる場合 (段の構成が今と違う場合) に、配置後の STA を 1 回回すか。

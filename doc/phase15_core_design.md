# Phase 15 新コア設計書

【状態】(2026-11-24、ユーザ) Phase 15 は完了した。M0-M6、MM、MD、MI、MV、MS、MDOC のすべてのマイルストーンを終えた。riscv-formal を RVFI につなぐ作業 (V6) は Phase 15 では行わず、後に回す。

## 目次

- 第 0 部: 位置づけ・目標・構成・横断契約
- 1. 文書の位置づけ
- 2. 目標・非目標・成功基準
- 3. 支援構成とパラメータ軸
- 4. 全体構造
- 5. 横断契約
- §F フロントエンド
- §R decode・rename・dispatch
- §X スケジューラと実行
- §C ROB・commit・トラップ・CSR
- §L LSU・LSQ・アトミック・I/O
- §M dcache/MMU の CPU 側・TLB・PTW・PMP/PMA
- §S SoC とプラットフォーム
- §V ベクトルユニットの統合
- §D デバッグ (Debug Specification 1.0)
- §MM 外部メモリインタフェース (AXI4)
- リスクと未決事項
- マイルストーン計画
- 付録: 旧コアの経緯と防ぐバグ類

---

## 第 0 部: 位置づけ・目標・構成・横断契約

本書は `doc/phase15_core_design.md` の第 0 部であり、他のすべての章が従う契約を定める。他章は本書に反する設計を書いてはならない。反する必要が生じた場合は、先に本書を改訂する。旧コアの行番号はすべて凍結コミット `b0f4668` のものである。

---

## 1. 文書の位置づけ

### 1.1 目的と読者

- 目的: Phase 15 で新しく設計するコアパイプライン (front end, rename, scheduler, ROB, LSQ, 実行部の配線) と、再構築する dcache/MMU の CPU 側ポート構造について、全章に共通する型・識別子・プロトコル・規約を一か所で確定させる。
- 読者: プロセッサアーキテクトで、heliodor の経緯を知らない人を想定する。OoO の一般論は書かない。書くのは、この設計に固有の選択とその理由だけである。
- 旧コアへの参照 (`file:line`, commit) は根拠として使う。ただし本書は旧コアを読まなくても理解できるように書く。

### 1.2 マークの読み方

| マーク | 意味 |
|---|---|
| 【決定】 | 決定済み。理由を 1 行で添える。 |
| 【M<n> で決定】 | マイルストーン M<n> で決める。何を測って決めるかを明記する。それまでの暫定値がある場合は併記する。デバッグのマイルストーン MD (D9) では【MD で決定】と書く。 |
| 【要判断】 | ユーザの判断が必要。選択肢と推奨を併記する。本書では極力使わない。 |
| 【計画】 | 期限のマイルストーンで建てず、期限を決めずに計画に残した大きい設計変更。測った上限か推定を併記する (M3 から)。 |
| 無印 | 契約 (レビューで検査できる不変条件) または事実。 |

契約は「X は Y の前に必ず Z」の形で書き、その契約を守る責任を負うモジュール (所有者) を明記する。

### 1.3 関連文書と章ラベル

| 文書 | 内容 |
|---|---|
| `doc/phase15_core_design.md` | 設計本文。本書はその第 0 部。 |
| `doc/phase15_verification_plan.md` | golden モデル (D1)、割込み replay (D2)、ハーネスの載せ替え (D3)、trace diff と allow-list (D4)、ゲート表。 |
| `doc/phase15_old_core_inventory.md` | 旧コアの概念インベントリ (行範囲付き)。移植元を探すときの索引。 |

【決定】本文の章ラベルを次のように固定し、所有者の表示に使う。理由: 他章の起草者が相互参照に使う安定した名前が必要なため。

| ラベル | 範囲 |
|---|---|
| §0 | 本書 (横断契約) |
| §F | フロントエンド (BPU, FTQ, fetch, extract, icache CPU 側) |
| §R | decode, rename, dispatch |
| §X | スケジューラ (IQ, busy table, WB 予約) と実行部 (FU, PRF, bypass) |
| §L | LSU と LSQ (memory pipe, LQ, SQ, SB, atomic_unit, io_unit, ポート調停) |
| §M | dcache/MMU の CPU 側、TLB, PTW, PMP, PMA |
| §C | ROB, commit, trap, flush 制御, CSR 接続 |
| §V | ベクトルユニットの統合 (M5) |
| §S | SoC とプラットフォーム (CLINT, PLIC, UART, L2, mem_ctrl) |
| §D | デバッグ (Debug Specification 1.0 の Sdext、Sdtrig、Debug Module、SBA。MD) |

### 1.4 ユーザ決定 (M0 の 2026-10-11 と 10-12、以後の追加を含む。拘束力あり)

| ID | 決定内容 |
|---|---|
| D1 | golden モデル = `b0f4668` + 観測専用パッチ。パッチの中身は、lane ごとの RVFI 風 retire adapter、CLINT の `i_tick` 入力、割込みスケジュールの printer。パッチは専用ブランチに置き、veryl を `fbd14729` に固定した別 worktree でビルドする。受入条件: 既定パラメータで dhrystone/coremark の cycles と instret が、パッチ前の `b0f4668` とビット一致すること。パッチを変更したら、golden 成果物をすべて再生成する。 |
| D2 | 割込みの lockstep は schedule replay で行う。golden は自由走行し、割込みごとに (retire 順位, cause) を出力する。新コアはデバッグ入力 (retire limit, irq allow/mask) でそのスケジュールを再生し、その cause が自コアでも実際に pending であることを assert する。新コア自身は flush-at-head で割込みを受け付け、pending は 1 サイクル登録してから使う。WFI は両コアとも NOP (lockstep モード)。 |
| D3 | bare flat-memory ハーネス (arch suite, ACT4, bench: 約 936 テスト) を、パラメータ化した 1 つの SoC に載せ替える。`heliodor_soc` を `heliodor_soc_smp` に統合し、`N_HARTS>=1`、tb DRAM、PMA map をパラメータとする。pass は retire port (tohost への store、x3 への書き込み) から検出し、早期終了する。まず約 20 テストで時間を測り、遅すぎれば mem_ctrl の accept + 8-beat プロトコルを話す flat-memory slot adapter に切り替える。新コアの外部メモリプロトコルは 1 つだけとし、ID_SPLIT/COHERENT_IFETCH/PMA_FAULT のような knob も、tohost の write-through 窓も持たない。 |
| D4 | 旧コアの仕様逸脱について: 新コアはアーキテクチャ的に正しく作る。既知の差異は trace diff の allow-list (MASK/allowlist タグ) で吸収する。lockstep の対象は 5.15 N=1 boot (ADUE off) とし、7.1+ADUE と SMP は pass/fail のみで判定する。推定段階の旧コアバグは、M2 の前に golden 上の directed test で確認する。 |
| D5 | LSQ は新規設計とし、旧コアのアルゴリズムを移植する。新しいパラメータ化モジュールとして LQ/SQ/SB を作り、PA 完全一致比較、CoRR の line scan、SB の line write-combining、drain shadow、ordering-empty と resource-empty の区別を移植する。store は execute で翻訳し、forwarding 網は PA キーの 1 つだけとする。順序違反の回復はまず commit 時 replay で行い、依存予測器は持たない。atomics は M4 まで既存方式のまま、独立した `atomic_unit` に置く。 |
| D6 | M6 まで master 上で旧コアと共存させる。旧コアの private モジュールは今すぐ機械的に改名し (prefix `v14_`)、新コアは最終名を使う。SoC には `CORE` パラメータを設け、generate-if で切り替える。M6 で行うのは旧コアの削除だけ。 |
| D7 | 支援構成は 2-2-2-1-2 と 4-4-6-2-4 (fetch/decode - rename/dispatch - issue - memory ports - commit)。N=4 で生じる per-hart シミュレーション速度の約 8 倍の崖 (N=4 boot 4408 s) は M3 までに原因を特定し、その結果を見て N=4 boot ゲートを両構成で回すかを決める。 |
| D8 (2026-10-12) | AMO/SC は §L L.11 の方式 B とする。op は最古のまま LOAD_EXCL → 演算 → STORE_EXCL を連続して行い、rd は PASS の後にだけ書く。FAIL または watch の hit は `atomic_unit` の内部で、hart id 全体を seed にした backoff 付きで再試行する。SC の rd は PASS で 0、FAIL で 1。dcache 契約と D5 の待ち行列方式は変えない。帰結: REPLAY の発生源は `lq` だけになる (§5.12 C7)。 |
| D9 (2026-10-22) | デバッグは RISC-V Debug Specification 1.0 (Sdext + Sdtrig) に従い、OpenOCD/GDB から操作できるようにする。設計は JTAG を持たない: Debug Module は全 hart を受け持つので SoC top (`heliodor_soc_smp`) に置き、DMI のレジスタ空間を APB の slave ポートで出す。JTAG DTM が要るなら SoC を使う側が外に足す。シミュレーションで OpenOCD/GDB を試すための JTAG DTM (Verilator ラッパの DPI による remote_bitbang over TCP) は tb 専用の検証基盤とし、設計には含めない。範囲: (1) core の Debug Mode (haltreq、dcsr.ebreakm/s/u の ebreak、dcsr.step、trigger による入場。dcsr、dpc、dscratch0/1、dret、stepie、stopcount、stoptime)、(2) Debug Module (dmcontrol、dmstatus、hartinfo、abstractcs、command、data、progbuf、hart の選択、halt/resume/ndmreset/hartreset、Access Register (GPR/FPR/CSR)、program buffer の実行)、(3) Sdtrig (mcontrol6 の execute/load/store の address 照合と icount、trigger 数は構成ごとのパラメータで 2-4。M2 の「0 を読む trigger CSR」を置き換える)、(4) System Bus Access、(5) SMP (halt group、hasel/hawindow、haltsum)。新しいマイルストーン MD を M4 と M5 の間に置き、core 側の入場の設計は M4 の中で確定し、H との相互作用 (dcsr.v、prv) は M5 で扱う。範囲外: trace (E-trace/N-trace) と debug の認証。旧コア (V14) はデバッグを持たないまま残す。設計は §D。 |
| D10 (2026-10-22) | ユーザ向けドキュメントは mdBook で作り、日本語版は mdbook-i18n-helpers (gettext) で出す。英語を原本、日本語を `po/ja.po` の翻訳とする。Veryl の playground との連携は要らない。新しいマイルストーン MDOC を M6 の後に置く (内部の日本語設計書はユーザ向けドキュメントではない)。公開の場はユーザが決める。 |
| D11 (2026-10-23) | SoC top (`heliodor_soc_smp`) の DRAM 側は、固定遅延を仮定する今の素のポート (`o_dmem_*`、write は応答なし) をやめ、遅延に耐える標準のメモリポート AXI4 にする。FPGA で実物の DRAM controller をつなぎやすくするためで、メモリ側のタイミングはコアの性質ではなく、つないだ slave の性質にする。新しいマイルストーン MM を M4 と MD の間に置く (順序は M4 → MM → MD → M5 → M6)。理由: M4 の手順 4 が mem_ctrl の outstanding (`MSHR_N`、`SPH`) を決め、MD の SBA は mem_ctrl に乗るので、先に遅延耐性のあるインタフェースを作ればやり直しが無い。旧コア (V14) は凍結で、V14 の枝の経路と数値は動かさない。設計は §MM。 |
| D12 (2026-11-07) | 合成可能性のマイルストーン MS を M6 と MDOC の間に置く。発端: N=1 W2 の SoC を Vivado で合成すると、L2 のデータ配列 (512×512 bit × 4、組合せ読み 3 と書き込み 3、`L2_READ_1R1W = 0`) が RAM に推論できずに止まり、小さい配列 13 個が FF に展開され、elaboration に約 70 分かかった。多ポートの組合せ読みの SRAM は FPGA だけでなく ASIC でも実在しない。M6 の後に置く理由: L2、mem_ctrl と SoC は M6 までは V14 と共有で、V14 のビット一致の制約が外れてから作り直せる。設計は §MS。 |
| D13 (2026-11-07、ユーザ) | M6 は旧コア (V14) を使わなくするが、`.veryl` のファイルは消さない。理由: リポジトリの veryl ファイル数をしばらく保つため。SoC の `CORE` の選択肢と既定値、harness の V14 の枝、V14 のゲートからは外す。`src/v14/` (凍結コピーを含む) と V14 用の tb は残し、`Veryl.toml` の `sources` にも残すので、`veryl check` と `veryl build` は解析し続ける。V14 専用の `#[test]` は `#[ignore]` にする。帰結: 共有のパッケージやモジュールのインタフェースを変えるとき (MS の L2 など) は、残った V14 のファイルも `veryl check` を通るように直す。V14 の挙動とビット一致は M6 の後は検査しない。D6 と本書の「M6 で消える」「`src/v14/` の削除」は、D13 により「使われなくなる (ファイルは残る)」と読む。 |
| D14 (2026-11-08、ユーザ) | 検証環境を拡充するマイルストーン MV を M6 と MS の間に置く (順序は M6 → MV → MS → MDOC)。範囲は標準 RVFI ポート、spike とのオンライン co-simulation、乱数命令列、カバレッジ、RISC-V の公式 litmus テスト群。riscv-formal による形式検証は yosys に SoC を通す必要があるので MS の後に回す。co-simulation は Veryl の verification component (Rust で書き dynamic library として読み込む、`always_ff` と同じ NBA の意味で clock ごとに駆動される) で spike の libriscv を包み、native シミュレータの上でオンラインに比べる。component の crate は heliodor の中に置き、spike は Sail と同じく `toolchain/` の pin 付きの取得物にする。参照の ISS は spike とし、Sail は ACT4 の参照のまま残す。発端: golden は旧コアなので M5 と MI で足した H/V、RVA23.1、Zvbb、Sdtrig を命令単位で照合できず、GX は W2 と W4 で RTL を共有するので共通のバグが見えない (MI の出口の VSTIP/vsie の仕様違反は ACT の最後の signature で初めて見つかった)。MS の前に置く理由: MS の L2 と mem_ctrl の作り直しを、golden が照合できない範囲も含めて co-simulation で守る。設計は §MV。 |

D3 の補足: D3 の載せ替えは新コアに適用する。新コアのハーネスの arm は統合 SoC の上に載せ替える。V14 の arm は M6 まで旧来の bare ハーネス本体をそのまま保つ。理由: D6 の共存と、`v14_` 改名のビット一致受入 (§4.4) に必要なため。

運用 (採用済み): 2 つの構成は、別々の git worktree で並行に回す (worktree ごとに `.build` を持つ。veryl は 1 つの木で同時に 1 起動しか許さないため)。

注 (D7): 崖の倍率そのものが測定ごとに食い違っている。約 8 倍という値は、N=4 boot の 4408 s (2026-08-05 の実測) を、測定日のない N=2 の壁時間と比べたものである。`.build/test_timings` の値 (N=4 3793.2 s、検証計画 §6.1) を hart-cycle あたりに直すと約 2.7 倍であり、2026-06-11 に同じ木で直列に測った値 (251k/118k/50.6k cy/s) はほぼ線形だった。したがって M3 の最初の作業は、同一の木・同一のマシンで `VERYL_AOT_C_ASYNC=0` として N=1/2/4 を直列に matched 測定することである。原因の特定はその後に行う。

注 (D7、M3 手順 1 の結果、2026-10-16): V14 の matched 測定 (CPU 時間で割った cy/s) は N=1 約 84k、N=2 40.1k、N=4 6.92k である。hart-cycle あたりでは N=1 から N=2 は平らで、N=4 で約 2.9 倍の段差がある。原因はホストの L2 (1 コアあたり 2 MB) に生成コードが収まらないことで、hart の instance ごとにコードの複製を持つためである。veryl のバグではない (instance 間のコード共有は veryl のロードマップ項目で、N=4 で約 3 倍の見込み)。Verilator の N=4 は 4.66k cy/s で、native より遅い。この結果から U1 と U2 を決めた (未決事項の一覧、検証計画 §6.3)。

### 1.5 既に承認済みの原則

| 区分 | 内容 |
|---|---|
| 目標 1 (同格) | パラメータ化: fetch/decode 幅、rename/dispatch 幅、issue 幅と FU/IQ トポロジ、メモリポート数、commit 幅を最初からパラメータにする。サイズの参照は所有モジュール内に閉じ、外に漏れるのはタグ幅だけ (1 つのパッケージと 1 つの wrap/age helper 経由)。段の追加は局所変更で済むこと。 |
| 目標 2 (同格) | モジュラリティ: 1 概念 = 1 モジュール。top は配線のみ。予測器と FU は契約の背後で差し替え可能にする。 |
| 目標 3 (同格) | 第三者のアーキテクトが読める: 標準用語を使う。OoO の解説は書かない。コメントは設計固有の理由だけ。bit knob を持たない (実験はブランチで行う)。lane は一様な for-generate で書き、slot ごとの特例を作らない。各モジュールの先頭にポートのタイミング契約を書く。命名規約 (段 prefix, `_q`, valid/ready) に従う。 |
| 非目標 | 旧コアとの性能パリティ。代わりに構造的な伸びしろを求める: 天井はすべてパラメータであり、幅・ポート数・窓の sweep で IPC が期待どおりの方向に動くこと。 |
| 深さ規則 1 | FU はレイテンシをパラメータとして公表し、スケジューラはそれだけを見る。 |
| 深さ規則 2 | 各 writeback ポートを予約制にするか調停制にするかは設計時に決める。 |
| 深さ規則 3 | op の識別子は op と一緒に運ぶ。ROB head のような生きた状態から読まない。 |
| マイルストーン | M0 設計文書 → M1 walking skeleton (最終構造 + 最も単純な policy, rv64ui の trace 一致。M0 のレビューで M1a 基盤と M1b 歩く骨格に分けた、§2.5) → M2 スカラ ISA 全体 (arch suite, ACT4, 1-hart Linux lockstep) → M3 幅とポート (2-2-2-1-2 → 4-4-6-2-4, dcache/MMU 2 ポート, sweep) → M4 SMP → MM 外部メモリインタフェース (D11 で追加) → MD デバッグ (D9 で追加) → M5 H/V → M6 既定コアの切替 → MV 検証環境の拡充 (D14 で追加) → MS 合成可能性 (D12 で追加) → MDOC ユーザ向けドキュメント (D10 で追加)。 |
| 再利用 | dcache/MMU は内部ロジックを再利用し、CPU 側を N ポートで作り直す (インタフェースは最初から N ポート、実装は M1-M2 で 1 ポート、M3 で 2 ポート)。ロジックとして再利用するもの: L2/coherence/mem_ctrl/bus, CSR, FPU, VU, decoder, 周辺, パッケージ, 検証資産。 |
| golden | `b0f4668`。mtime を retire 命令数で進めるモードと、RVFI 寄せの retire ポートを使う (具体化は D1/D2)。 |

### 1.6 用語集

本書に固有の語だけを挙げる。標準語彙 (§2.3 R1) は挙げない。

| 語 | 意味 | 定義箇所 |
|---|---|---|
| lane、group (rename group、commit group) | 1 サイクルに並んで処理される op の位置と、その並び。lane 0 から連続して有効である。 | §5.3 R3、§5.12 |
| take | dispatch が 1 サイクルに受理する lane 数。lane `0..take-1` を受け取り、残りは入口のキューに残る。 | §5.3 R4、§R.5.2 |
| oldest token | ROB が出す `{valid, tag}`。最古の未 retire op のタグで、割込み pending などのときは valid=0。取り消せない操作を始めてよいという許可であり、識別子ではない。 | §5.12、§5.13 I5 |
| started latch、`head_started_q` | 取り消せない操作を始めた unit が立てる実行許可の latch と、その OR を commit が登録したもの。立っている間は割込みを受け付けない。 | §5.13.1 |
| nonspec、alone、drain、`ld_barrier` | OpClass の直列化属性: token を要する、commit group に単独で入る、`ordering_empty` を待って retire する、より若い load を止める。 | §5.5 |
| 部分 kill (partial)、full kill | keep より若い op だけを殺す kill / すべての in-flight op を殺す kill。 | §5.4 |
| keep | 部分 kill で生き残る最も若い op (分岐自身)。 | §5.4 |
| dispatch snapshot | 部分 kill の巻き戻し先として、op を割り当てた直後のリングの位置を `rob` が ROB index ごとに保持したもの。 | §5.4 T6、§C.1.6 |
| walk | 部分 kill の後、殺された op の `old_pdst` を若い順に投機 RAT へ書き戻して写像を戻す手順。 | §R.3.4、§C.1.5 |
| resolve record、`recovered` | control op の WB が ROB に書く `{mispred, taken, next_pc}` / その分岐で部分 kill を採用済みである印。 | §5.4 T8、§C.1.4 |
| commit backstop | commit 時に `mispred && !recovered` の control op を retire させて full kill をかける検査 (T8)。早期 kill を捨てても正しさを保つ。 | §5.4 T8 |
| `BR` / `BR_CM` | BRU の resolve による部分 kill / commit 時の検査 (T8) による full kill。 | §5.4、§C.4 |
| outcome、RETIRE_FLUSH | commit の group 関数が lane ごとに出す判定 `{WAIT, RETIRE, RETIRE_FLUSH, TRAP, REPLAY}` / retire したうえで若い op を full kill する outcome。 | §5.12、§C.2.2 |
| commit 窓 | `lq`/`sq` が最古のエントリについて登録済みで出す窓。commit の lane は自分のタグとの等値比較でエントリを選ぶ。 | §C.1.1 |
| RESERVED、HOLE_FILL | WB 枠を issue 時に予約する方式 / 結果を保持して予約表の空きに入れる方式。 | §5.7 |
| `wb<p>`、`wbm<p>` | 実行ポート p の WB ポート / memory pipe p の WB ポート。 | §5.7 |
| slot token | `mem_port_arb` が非 pipe の要求者に与えた m0 の slot の権利。m0 から m2 へ流れ、m2 に達したサイクルに勝者が要求を出す。 | §5.9 MP3、§L.14 |
| 要求者クラス | `mem_port_arb` が slot を割り当てる単位 (NEW、LQ、SQ、HEAD、PTW、AD、ASQ)。HEAD は oldest token か started latch を持つ op の要求。 | §L.14 |
| `ordering_empty`、`resource_empty` | 順序を待つ側が読む述語 (commit 済み store がすべて可視で atomic の待ち行列も空) / drain の要否だけを表す述語。 | §5.9 MP7、§L.8 |
| Stage A、Stage B | 再利用 dcache の受理サイクル (登録読みの提示) と、その次の判定サイクル。 | §M.2.1 |
| fold 群、nf 群 | 再利用 dcache の Stage-A 折り返し読みに乗る要求 (LOAD、PTW_READ) / 乗れない要求 (排他、write-through、uncached)。 | §M.2.1 |
| A 位置、B 位置 (slot A/B) | adapter の物理経路の 2 つの位置。A は受理サイクルの Stage-A 提示、B は主ポートを駆動している保持 slot。 | §M.2.1 |
| HOLD | adapter が slot を保持したまま MISS を返し、fill の開始か hit を待つ状態。 | §M.2.4 |
| attach | 進行中の同じ line の fill に要求を相乗りさせ、その fill の `fill_id` で MISS を返すこと。 | §M.2.3 |
| `fill_id`、`gen_q` | fill の帰属を決める ID と、adapter がそれを採番する世代カウンタ。 | §5.9 MP2、§M.2.5 |
| 空の世代 | HOLD した slot が fill を伴わずに hit で終わったとき、adapter が進める `gen_q` の世代。その世代の `FILL_ABORT` で park した要求者を再 issue させる。 | §M.2.4 |
| D read slot、I read slot | mem_ctrl が hart ごとに持つ D 側と I 側の読み出し slot (accept + 8-beat STREAM、非 DRAM は single-beat)。 | §4.5、§S.3 |
| epoch | full kill と sfence で進む `ptw` の世代。一致しない walk は TLB に install しない。 | §5.10 X2 |
| STA、STD | store のアドレス部 (PA、mask、属性、例外) と、データ部の SQ への書き込み。 | §L.4 |
| `seen`、poison | load が forward の snapshot を取った印 / 順序違反で commit 時 REPLAY が要る印。 | §L.6 |
| store-resolve scan、CoRR line scan | STA を書いた次のサイクルに、その store と重なる snapshot 済みの若い load を poison する走査 / inv、inv2、evict の line と一致する snapshot 済みの load を poison する走査。 | §L.6 |
| PARK(理由)、再 issue | LQ/SQ のエントリが event を待つ状態 (理由は FILL、BUSY、XLATE、SQ、AQ、HEAD、DBIT) / 待ちが解けたエントリを m0 から入れ直すこと。 | §L.7 |
| drain shadow | drain の ack の後 `SHADOW_LEN` サイクルの間、pop したエントリを forward 網に見せ続ける仕組み。 | §5.9 MP7、§L.8 |
| watch、pin | `atomic_unit` が読み出しから書き込みまで対象 line の inv/evict を監視すること / 所有権付きの読み出しの後、dcache が remote の probe を最大 64 サイクル延期すること。 | §L.11 |
| queued atomic (ASQ) | rd=x0 の RMW を retire 後に深さ 1 の待ち行列で実行する方式。採否は M4 で決める。 | §L.11 |
| fetch block、`foff` | FTQ の 1 エントリが表す、`start_pc` から始まり予測 exit か整列境界で終わる命令列 / block 内の halfword offset。op は PC の代わりに `(ftq, foff)` を運ぶ。 | §F.3 |
| carry、straddle | fetch block の末尾をまたぐ 32 bit 命令と、その下半分を次の block まで持ち越す extract の状態。 | §F.7 |
| deliver, don't follow | producer (bpu) は予測を配るだけで、consumer (extract) が実際の命令境界と照合する方針。 | §F.1 F-P2 |
| exec 境界 | VU が実行を始めてよい境界。M5 では oldest token に等しい。 | §V.3 VA2 |
| knob | 挙動を切り替える `bit` の `const`/`param`。新コアは持たない。 | §2.1 P4 |
| DEAD scaffolding | const で守られた arm、値を読まれない計測用カウンタ、使われない予約状態。新コアは持たない。 | §5.15 |
| cold-reader gate | プロジェクトに関わっていないレビュアが、ヘッダと本書だけでモジュールを説明できるかを確かめるゲート。 | §5.15 |
| whole-comb fallback | Veryl の cc backend が組合せ論理を一括で評価できず、遅い評価経路に落ちること。`VERYL_AOT_C_DIAG=1` で数える。 | §3.7、§5.15 |
| sweep、census | 1 軸だけを変えて IPC を測ること / 機構ごとに事象の母集団と内訳を数える計測。 | §2.5、§L.17 |
| golden、V14、W2/W4 (`cfg_w2`/`cfg_w4`) | 観測パッチを当てた `b0f4668` / master 上の改名済み旧コア / 新コアの 2 構成。 | §1.4 D1、§3.2、検証計画の用語 |
| lockstep、trace diff、allow-list | retire record の列を golden と比べる検証と、その比較で吸収する既知の差異の表。 | §1.4 D2/D4、検証計画 |
| Debug Mode、DM、DMI | Debug Spec 1.0 の hart の停止状態 / 全 hart を受け持つ Debug Module (SoC に 1 つ) / DM のレジスタ空間 (本設計では APB の slave ポートで出す)。Debug Spec の信号は `dm_` prefix で呼び、§5.13 の lockstep 用の `i_dbg_*` とは別物である。 | §D.2、§D.3 |
| debug memory、ROM、ABS、progbuf | hart が Debug Mode で実行する DM の領域 (`DM_BASE`) / その中の固定の命令列 / DM が abstract command から生成する命令語 / デバッガが書く program buffer。 | §D.7 |
| `dm_take`、`dm_req`、outcome DEBUG | 非同期の Debug Mode 入場 (haltreq、step、icount) の受付 / その要求 / 同期の入場 (ebreak、trigger) を lane 0 で起こす commit の outcome。 | §D.4 |
| 照合と発火 (trigger) | trigger の一致を fetch と m1 で投機的に記録すること / その記録を持つ op が lane 0 に来て効果 (hit、入場、trap) を起こすこと。 | §D.6 |
| ゲートの梯子、ゲート ID (G0、GA、GL-A..GL-C、GB1/GB2/GB4、GT4、GH、GX、GV、GS、GF、GD、GG) | マイルストーンごとに通すテスト群の列と、その個々の名前。V14 の梯子 1-5 は CLAUDE.md の回帰の手順。 | 検証計画 §1 |
| N2.2a | 旧コアで grant の前に MSHR エントリを確保した実験 (MSHR ALLOC)。N=1 のビット一致を保ったまま N=4 boot を livelock させ、撤回した。原因は M3 で特定した (fill の帰属の誤り、§M.6.4)。 | §M.6.1、§M.6.4、付録 |
| LSR | 旧コアで dcache の主ポートを占有して load を 1 本保持していたレジスタ。旧コアとの比較にだけ現れる。 | 付録 |

---

## 2. 目標・非目標・成功基準

### 2.1 パラメータ化 (検査項目)

- P1. 5 軸と構造サイズの出所は config パッケージ (§3.6) ただ 1 つ。【決定】理由: 旧コアは ROB_DEPTH が `pipeline_pkg.veryl:29` と `decode_pkg.veryl:32` に重複し (その幅 `ROB_IDX_W` も `:30` と `:33` に手書きで重複)、さらにモジュール既定値とインスタンス側のリテラルにも散っていた。
- P2. サイズ定数 (例: `ROB_N`) を参照してよいのは、所有モジュールと `core_types` だけ。他のモジュールはタグ型 (`RobTag` など) と `tag_pkg` の helper だけを使う。レビューでは grep で検査する。
- P3. 段の追加は局所変更である。段境界はすべて `lane_queue` か `stage_reg` (§5.3) で作る。段を 1 つ追加して変わるのは、両隣のモジュールと、その経路のレイテンシを公表する定数 1 つだけ。
- P4. 新コアには挙動を切り替える `const`/`param ...: bit` が 1 つも無い。【決定】理由: 旧コアには bit knob が 62 個あり (`heliodor_core.veryl` の `const/param X: bit` 宣言を grep した数)、使わない側の arm が腐り、knob の組が二重化して同期が外れた。実験はブランチで行う。FU レイテンシのように値を取るパラメータは knob ではなく、`fu_pkg` に 1 か所だけ置く。モジュール境界を越えて公表するレイテンシ (FU、`RESP_LAT`、`IC_RESP_LAT`、`ITLB_LAT`、`LD_LAT`、`FWD_SKEW` など) はすべて `fu_pkg` にあり、他の場所には置かない。bpu 内部の部品レイテンシは bpu の外から見えないので `bpu_pkg` に置く (§3.6)。
- P5. P4 と cold-reader gate (§5.15) が適用されるのは新規モジュールである。再利用モジュール (例: `vector_unit` 内部の bit パラメータ) は、ゲートの対象に取り込まれるまで免除する。新コアは、それらのパラメータを instantiate 時に固定値で束縛する (例: `MEM_PIPE=0`)。
- P5a. CPU 側を作り直す再利用モジュール (M1b の `icache`、M3 の `dcache`) では、作り直した CPU 側を新規モジュールとして書き、再利用する内部 (fill FSM、tag/data 配列、coherence) はその子として instantiate する。【決定】CPU 側の wrapper には新規モジュールの規則 (knob 0 個、§5.15 のヘッダ、600 行の目安、cold-reader gate) をすべて適用し、子の内部は P5 で免除する。理由: 免除の境界がモジュール境界と一致し、レビューで機械的に判定できる。内部に残る bit const (例: `icache.veryl:732` の `ICACHE_SYNC_READ`) は、子の instantiate 時に固定値で束縛する。

### 2.2 モジュラリティ (検査項目)

- M1. 1 概念 = 1 モジュール。正となる一覧は §4.2。
- M2. core top (`heliodor_core`) は配線だけで作る。中身は `inst` と接続、struct フィールドの詰め替え、lane 配列の連結に限り、`always_comb`、`always_ff`、算術・論理演算を含めない。【決定】理由: synth は 64K cell を超えるモジュールでは depth の再構成を止める。その結果、top に置いた論理だけが ripple のまま残る。
- M3. 予測器は predict/update/recover 契約 (§F) の背後に、FU は §5.6 の契約の背後に置く。差し替えても他のモジュールは変更しない。
- M4. モジュールの行数は、ヘッダコメントを除いて 600 行以下を目安とする。【決定】超える場合は、分割できない理由をレビュアが確認してから受け入れる。理由: 旧コアは 13,315 行の 1 モジュールに概念が混在しており、それが読めなさの主因だった。

### 2.3 可読性 (検査項目)

- R1. 用語は標準語彙 (ROB, IQ, LQ, SQ, SB, FTQ, PRF, RAT, MSHR, TLB, PTW, wakeup, select, retire, commit, flush, kill) を使う。独自語は §5 で定義したものに限る。
- R2. すべてのモジュールの先頭に、ポートのタイミング契約 (§5.15 の書式) を書く。
- R3. コメントは英語で書き、設計固有の理由と非自明な制約だけを書く。経緯、計画書・issue・commit への参照、陳腐化する数値は書かない。
- R4. lane やポートを添字とする論理は、1 つの for-generate 本体で書く。lane 番号による特例 (`if l == 0` など) は書かない。差異が必要なら capability 定数配列で表す。commit の「group 先頭」規則 (§5.12) は lane 番号ではなく順序上の性質として定義するので、この規則の例外にはあたらない。
- R5. 命名は §5.15 に従う。
- R6. 新規モジュールは cold-reader gate (§5.15) を通る (再利用モジュールの扱いは P5)。

### 2.4 構造的伸びしろ

- 天井はすべて、パラメータであるか、§3.4 の「宣言された上限」表に載っているかのどちらかでなければならない。表に無い隠れた天井はバグとして扱う。
- 【決定】機構を選ぶときは、測定済みの天井で判断する。理由: 旧コアで実測された利得の大半は構造から来ていた (幅と L1I 容量で boot -7 %、load pipe の解放で -6 %、I/D チャネルの分離)。一方、依存予測 (天井 0.13 %) と MLP (天井 1.26 %) は小さかった。したがって依存予測器は作らず (D5)、dcache の fill 文脈は M4 で新コアの N=4 boot ができるまで 1 つのまま、宣言された上限とする (§2.5)。

### 2.5 成功基準

| マイルストーン | 機能ゲート | 構造ゲート |
|---|---|---|
| M1a 基盤 | V14 が統合 SoC (`N_HARTS=1`) と改名の後も梯子 1-5 を通り、dhrystone/coremark がビット一致する。golden の受入と最初の成果物 (検証計画 §3.4、§3.5)。 | §3.7 の spike を通過している (SoC 統合より前)。retire_pkg と tracer が master にある。20 テストの時間測定 (D3) を済ませている。 |
| M1b 歩く骨格 | rv64ui が golden の trace と一致する (cfg_w2)。cfg_w4 は elaborate でき、rv64ui のサブセットが通る。 | M1b で取り込んだ新規モジュールが cold-reader gate を通過している (P5)。knob が 0 個。`VERYL_AOT_C_DIAG=1` で whole-comb fallback が 0。kill/WB の invariant checker がすべてのテストで 0。 |
| M2 | arch suite、ACT4、5.15 N=1 boot の lockstep (cfg_w2)。 | 推定段階の旧コアバグを directed test で確認済み (D4)。 |
| M3 | 両構成で N=1 のゲートの梯子を通る (新コアの SMP は M4 から存在する)。N=4 boot ゲートの扱い (D7) をここで決め、M4 から適用する。 | 各軸の sweep で IPC が期待方向に動く。動かない場合は、その原因を §3.4 に天井として登録する。dcache の CPU 側は 2 ポート (bank 化、ポートごとの tag lookup、`fill_id = {index, 世代}` を持つ MSHR file の構造) で、DTLB は lookup 2 ポート。いずれも N=1 のゲートで検査する。支援する `MSHR_N`/`N_FILL` は 1 のまま。cy/s を記録している。 |
| M4 | litmus N=2/N=4、N=2/N=4 boot。 | メモリ系を変更した場合は N=4 boot を必須とする。`MSHR_N`/`N_FILL` を 1 より大きくするのは、新コアの N=4 boot ができた後に限り、そのコミットはすべて N=4 boot をゲートとする。【M4 で決定】`MSHR_N = 2` (W2/W4、§M.6.4)。`N_FILL` は 1 のまま。 |
| MM | 新コアの SoC の DRAM 側が AXI4 の master になり、固定遅延の設定と、遅延と backpressure を乱数で振った設定の両方で、GL-B の record 列と最終 hash が一致する。G0、GT2/GT4、GB2、GB4 (W2) が乱数遅延で通る。AXI の protocol checker の違反が 0。V14 の dhrystone/coremark がビット一致する。 | `mem_ctrl` に固定サイクルの仮定が残らない (slave を差し替えても機能が変わらない)。新しいモジュールが cold-reader gate を通過。knob 0 個。メモリ系の変更なので全コミットが GB4 (W2) を通る。 |
| MD | DMI を駆動する directed test (N=1、N=4、GD)、OpenOCD+GDB による riscv-tests の debug suite (GG、spike と同じ範囲)。DMI が idle のとき M4 までのゲートの結果が MD の前とビット一致する。 | §D の新規モジュールが cold-reader gate を通過。knob 0 個。`chk_debug` と `chk_dm` がすべてのテストで 0。§D.15 の事象が GF で 0 より大きい。 |
| M5 | hvlinux、vector のテスト群。 | VU の上限を修正するか宣言する (§3.4)。 |
| M6 | 既定コアを切り替える。旧コアを SoC と harness とゲートから外す (ファイルは残す、D13)。 | M6 での変更は、V14 を外すことと既定値の変更だけ。`veryl check` が残した V14 のファイルを含めて通る。 |
| MV | GC (spike との co-simulation) が arch、ACT4 の全 suite、directed、N=1 の Linux boot (5.15、6.6、7.1、7.1v)、hvlinux で不一致 0 で通る。GR (乱数命令列) の固定 seed の集合が GC 付きで通る。GLT (公式 litmus) で禁止された結果が 0。M6 のゲートの結果が MV の前と一致する (GL-B は record 列と hash まで)。 | RVFI ポートが riscv-formal の信号の定義に合う。新しいモジュールと component が cold-reader gate を通る。GCV (カバレッジ) を記録し、穴を directed で埋めるか理由付きで宣言する。 |
| MS | M6 の全ゲートを両構成で通り、GL-B の record 列と hash が MS の前と一致する。 | 配列の棚卸しの全行が分類の規則に合う。Vivado の合成が N=1 W2 の SoC で完走し、規則の閾値を超える配列が FF に展開されず、SRAM に分類した配列がすべて RAM に推論される。 |
| MDOC | 英語版と日本語版の book が警告なしで build でき、book の中のコマンドが実際に動く。 | ja の翻訳に fuzzy と未翻訳が無い。ゲートの結果には触れない (コードを変えない)。 |

【決定】M1 を M1a (基盤: 旧コア側の前提作業、SoC 統合、golden、spike) と M1b (歩く骨格: rv64ui に要るものだけ) に分ける。理由: 1 つのマイルストーンで前提作業と全モジュールの最終形を同時に求めると、ゲート (rv64ui) が確かめない構造まで cold-reader に掛けることになり、また SoC 統合が使う構文の検証 (spike) が統合より後に来ていた。FP FU、`tlb`/`ptw`、`atomic_unit`、`io_unit`、rv64ui が要らない CSR と割込みは M2 に移す (マイルストーン計画)。

sweep の判定: 1 軸だけを増やし、他の軸を固定する。coremark/dhrystone (cycles と instret は正確) と N=1 boot (cy は 10,000 刻みに量子化) で IPC が下がらないこと。加えて、その軸が律速となる負荷で IPC が上がること。

### 2.6 非目標

- 旧コアとの性能パリティ、および旧コアのバグとの互換。
- 周波数目標。CP の数値は「直列リデュースが無いこと」と「段の追加が局所的であること」を確かめるためだけに使い、目標値にはしない。
- non-coherent な bare 構成 (メモリを直結したコア単体ハーネス) への対応 (D3)。
- 実体のある WFI (D2 により NOP)。
- M4 で新コアの N=4 boot ができるまでの、1 hart あたり複数 line fill (MLP) (§3.4 で上限として宣言)。
- RVA23 のうち旧コアが持たない拡張の追加。これは M5 の後に、ユーザの判断で行う。例外として、デバッグ (Debug Spec 1.0 の Sdext、Sdtrig、Debug Module) は D9 により MD で入れる (§D)。
- デバッグのうち、trace (E-trace、N-trace)、debug の認証、設計内の JTAG DTM (D9、§D.1)。旧コア (V14) のデバッグ。

---

## 3. 支援構成とパラメータ軸

### 3.1 5 軸の定義

| 軸 | 定数 | 定義 |
|---|---|---|
| fetch/decode | `FETCH_W` | extract が 1 サイクルに出せる命令数の上限。decode lane 数と同じ。 |
| rename/dispatch | `RENAME_W` | 1 サイクルに rename して dispatch する op 数の上限。 |
| issue | `ISSUE_W` | メモリ以外の実行 issue ポートの数。各ポートは 1 サイクルに 1 op を select し、固有の FU 集合と WB ポートを持つ。 |
| memory | `MEM_W` | memory pipe の数。これは dcache の CPU 要求ポート数、DTLB の lookup ポート数、load WB ポート数と等しい。 |
| commit | `COMMIT_W` | 1 サイクルに retire できる op 数の上限。retire record の lane 数と等しい。 |

【決定】`ISSUE_W` には memory pipe を含めない。理由: 含めると 2-2-2-1-2 では実行ポートが 1 本になり、2-wide rename に対して旧コア (整数 2 lane + FP 1 lane) より狭くなってしまう。この定義では 4-4-6-2-4 の select は 1 サイクルに 6+2=8 本になる。

### 3.2 支援構成と導出値

| 値 | 式 | `cfg_w2` (2-2-2-1-2) | `cfg_w4` (4-4-6-2-4) | 状態 |
|---|---|---|---|---|
| FETCH_W / RENAME_W / ISSUE_W / MEM_W / COMMIT_W | 軸 | 2 / 2 / 2 / 1 / 2 | 4 / 4 / 6 / 2 / 4 | 【決定】D7 |
| `FETCH_BYTES` (fetch block) | 8×FETCH_W | 16 | 32 | 【決定】非圧縮命令 FETCH_W 個分 (4×FETCH_W B) の 2 倍。block 内で開始位置がずれていても FETCH_W 命令を供給できる。icache の CPU ポートもこの幅に広げる (§F)。 |
| WB ポート総数 | ISSUE_W+MEM_W | 3 | 8 | 【決定】§5.7 |
| retire 数の幅 `RETIRE_CNT_W` | idx_w(COMMIT_W+1) | 2 | 3 | 【決定】 |
| 1 サイクルに retire できる store 数 `ST_RET_N` | MEM_W | 1 | 2 | 【決定】`core_types` の導出定数 `ST_RET_N` として出す (M1b)。store は execute で 1 サイクルに最大 MEM_W 個しか生成されないため、それ以上 retire させても定常状態では得にならない。 |
| SB の push ポート数 `PUSH_W` (line 単位) | max(MEM_W, 2) | 2 | 2 | 【決定】line をまたぐ store は、retire のサイクルに 2 つの line を push する (§L)。 |
| FTQ の PC 読出ポート数 | BRU ポート数 | 1 | 2 | 【決定】PC を FTQ から読むのは BRU ポートだけ (§F.3)。commit は PC を導出する (§C.2.3)。 |
| commit-alone op | 1/cycle | 1 | 1 | 【決定】§5.12 |
| kill | 1/cycle | 1 | 1 | 【決定】§5.4 |
| BRU ポート数 (1 サイクルの resolve 数) | トポロジ | 1 | 2 | 【決定】(W4 は M3、U18) p0/p1 の 2 本。BRU を p0 だけにした W4 の 5.15 boot は 12,688,563 サイクルで、2 本 (12,654,345) が 0.27 % 速い。2 本目の利得がこの大きさなので 3 本目は測らない |
| walk 幅 `WALK_W` | RENAME_W | 2 | 4 | 【決定】walk は rename の RAT 書込ポートを使う。 |
| rename group あたりの vector op 数 | VU の alloc ポート数 | 1 | 1 | 【決定】宣言された上限 (§3.4) |
| D-PTW / I-PTW | | 1 / 1 | 1 / 1 | 【決定】 |
| dcache fill 文脈 `N_FILL` | | 1 | 1 | 【決定】宣言された上限。M3 は MSHR file の構造だけを作り、値は 1 のまま。増やせるのは M4 で新コアの N=4 boot ができた後 (§2.5)。 |
| dcache data bank 数 `DC_NB` | ∈ {2, 4, 8} | 2 | 4 | 【決定】(M3、U19) M1-M2 の adapter は 1。W4 は §M.6.3 の sweep の膝で 4。W2 は物理ポートが 1 本なので最小の 2。 |
| PRF 書込ポート数 int / fp | WB 表 (§5.7) | 3 / 2 | 7 / 4 | 【決定】W4 は M3、U20 (§X.2 の `PORT_FU` からの導出) |
| PRF 読出ポート数 int / fp | トポロジ | 6 / 4 | 13 / 8 | 【決定】W4 は M3、U20。`PORT_FU` を §X.2 の表のまま確定したので、その導出値 (§X.2) になる。M5 から VU が int 2 / fp 1 を追加する (§V)。 |
| `PREG_W` | idx_w(max(PRF_INT_N, PRF_FP_N)) | 7 | 8 | 【決定】int と fp で共通の幅にする。再利用する VU と CdbBus が `PRF_INT_W == PRF_FP_W` を前提にしているため。 |

【決定】M1-M2 のゲートは `cfg_w2` で回す。`cfg_w4` は M1b から elaborate でき、rv64ui のサブセットが通る状態を保つ。理由: lane 数が 2 を超える経路を M3 まで放置すると腐る。M1-M2 の dcache adapter は物理経路が 1 本なので、MEM_W=2 で 2 本の論理ポートが同時に要求したら、負けた方が `RETRY(BANK_CONFLICT)` を受け取る。負けるのは port 0 でもありうる (§M.2.6)。これで W4 も機能的には走る (§5.9)。

### 3.3 構造サイズ

サイズは所有モジュールだけが参照する (P2)。M1 の skeleton は初期値で始め、M3 の手順 7 で 1 軸ずつ sweep して IPC 曲線の膝の位置で最終値を決めた (U21)。下表の値は M3 末のもので、初期値から変えたのは `SB_N`、`FTQ_N` (W2)、`DTLB_N` だけである。

sweep の測り方 (M3 の手順 7): 1 軸だけを両側に動かし、他の軸を M3 の手順 6 の値に固定する。指標は 5.15 N=1 boot (pass/fail、正確なサイクル数) と、新コアの bench 4 本 (dhrystone、coremark、fpmm、spmv。`tohost` までのサイクル数、検証計画 §1.5) である。基準 (手順 6 の値) は W2 が boot 15,666,863、dhrystone 272,321、coremark 395,868、fpmm 1,175,729、spmv 45,936、W4 が 12,475,459、212,453、327,210、982,010、36,114 サイクル。下表の百分率はこの基準に対するサイクル数の増減で、負が速い。どの run も checker は 0。

| 定数 | 所有者 | cfg_w2 | cfg_w4 | 根拠 |
|---|---|---|---|---|
| `ROB_N` | `rob` | 64 | 128 | 2 の冪 (§3.4 の VU 制約)。この理由が拘束するのは、M5 で VU を修正するまで。【決定】(M3、U21) 据え置き。W2 の 32 / 128 は boot +0.50 % / −0.01 %、spmv +13.8 % / −1.0 %。W4 の 64 / 256 は spmv +14.1 % / −1.7 % で、他の bench は 0。ROB 満杯で dispatch を切ったサイクル (`cut_rob`) は boot で W2 6k、W4 49k しか無い (§3.4 の front end の行)。 |
| `LQ_N` / `SQ_N` | `lq` / `sq` | 32 / 16 | 64 / 32 | 新しい LQ/SQ は credit による背圧を持つので、どのサイズでも正しく動く。旧コアの LQ high-water は 16/32。【決定】(M3、U21) 両方とも据え置き。sweep の値は §L.17。 |
| `SB_N` (64 B line) | `sb` | 8 | 16 | 旧コアは 4。初期値は 4 / 8。【決定】(M3、U21) W2 の 2 / 4 / 8 は boot +10.2 % / 0 / −1.80 % で、`sb.full` が 435k から 42k に減る。W4 の 8 / 16 は boot 0 / −0.77 % で、`sb.full` が 116k から 22k に減る。N=4 での確認は M4 (§L.17)。 |
| `FTQ_N` | `ftq` | 32 | 32 | ROB とは独立に決める。初期値は 16 / 32。【決定】(M3、U21) W2 は 32、W4 は据え置きの 32。W2 の 8 / 16 / 32 / 64 は boot +8.5 % / 0 / −0.98 % / −0.97 %、fpmm +38 % / 0 / −4.4 % / −4.4 %、coremark +6.2 % / 0 / +1.07 % / +1.07 %。W4 の 16 / 64 は fpmm +6.9 % / −2.3 %、coremark −1.35 % / 0、boot (64) −0.04 %。深い FTQ で coremark が悪化する原因は §3.4 と §F.3。 |
| `PRF_INT_N` | `prf` (int) | 96 | 160 | 32 + ROB_N。free list が ROB より先に詰まらない大きさ。`free_list` と `busy_table` も PRF のサイズを要するが、直接は参照せず、`core_types` が出す導出定数 `FREE_INT_N`/`FREE_FP_N` を使う (P2 を保つ)。【決定】(M3、U21) 32 + ROB_N の規則のまま据え置き。W2 の 64 / 128 は boot +0.07 % / 0、W4 の 128 / 224 は bench がすべて 0 で、free list の枯渇で dispatch を切ったサイクル (`cut_int`) はほぼ 0。 |
| `PRF_FP_N` | `prf` (fp) | 64 | 96 | 32 + ROB_N/2。【決定】(M3、U21) 据え置き (膝)。W2 の 48 / 96 は fpmm +20.3 % / −3.0 %、W4 の 64 / 128 は fpmm +5.4 % / −0.86 %。 |
| `NUM_CKPT` | `rename` | 4 | 8 | 【決定】(M3、U22) M1-M2 は 0 (walk だけで回復する、§5.4)。5.15 N=1 boot (pass/fail) のサイクル数: W2 は 0 / 2 / 4 / 8 で 15,781,365 / 15,694,363 / 15,666,863 / 15,638,359 (4 で −0.73 %)、W4 は 0 / 4 / 8 で 12,654,345 / 12,548,716 / 12,475,459 (8 で −1.41 %)。W4 の 16 は 7.0M サイクルで打ち切り、同じサイクルの instret が 8 より 0.02 % 多いだけで頭打ちだった。W2 は膝の 4 を採り、枯渇から walk に落ちる経路 (`ren.ck_none`) が boot で定常的に発火する (393,441 サイクル) ので、上の条件を W2 が満たす。W4 は ROB 128 で 4→8 がまだ −0.6 % 効くので 8 (`ck_none` は 95,340 サイクルで、fallback は生きている)。0 も合法な値として残る (§R.3.5)。 |
| IQ のエントリ数 | `iq` | §X | §X | §X.2 で決めた (M3、U21。すべて据え置き)。 |
| `DTLB_N` / `ITLB_N` | `tlb` (D / I の instance) | 32 / 16 | 32 / 16 | `tlb` は新規モジュールで、M2 から `ENTRIES` パラメータを持つ (初期値 16 は旧 mmu のリテラル)。core top が instantiate 時に束縛する。【決定】(M3、U21) `DTLB_N` は両構成で 32。W2 の 8 / 16 / 32 / 64 は boot +2.24 % / 0 / −1.69 % / −1.80 % (D 側の walk は 16 から 64 で 34k、21k、19k と減る)、W4 の 32 は boot −2.09 %。`ITLB_N` は sweep せず 16 のまま。 |
| `PTW_D_QN` / `PTW_I_QN` | `ptw` | 4 / 1 | 4 / 1 | 要求キューの深さ (§M.8.1)。M2 から。【決定】(M3、U21) 据え置き。N=1 では律速せず、SMP で見直す (§M.8.1)。 |
| `REISSUE_W` | `lq` | 1 | 1 | 1 サイクルに再 issue する数 (§L.7)。上限は MEM_W。【決定】(M3、U21) 1。N=1 では律速しない (§L.7)。 |
| `DC_NB` | `dcache` (M3 の CPU 側) | 2 | 4 | data の bank 数 (§M.6.3)。M1-M2 の adapter は 1 で固定だった。【決定】(M3、U19) §M.6.3 の sweep で決めた。 |
| `MSHR_N` | `dcache` (M3 の CPU 側) | 2 | 2 | §M.6.4。【M4 で決定】(`6eb785a`) 2。M3 では 1 に限っていた (§2.5)。 |
| `TRIG_N` | `trig_unit` (MD) | 2 | 4 | Sdtrig の trigger 数 (§D.6)。照合器は execute が block あたり、load/store が memory pipe あたり trigger 1 つにつき 1 組なので、面積と照合の CP は `TRIG_N × (1 + MEM_W)` に比例する。W2 の 2 は GDB の hardware breakpoint 2 本 (gdbserver の `Hwbp2`) か breakpoint 1 本と watchpoint 1 本を同時に置ける最小。【MD で決定】(U34) gdbserver suite の結果と照合器の synth で確かめる。 |

### 3.4 宣言された上限 (再利用モジュールと本設計の構造に由来するもの)

| 上限 | 出所 | 許される値 | 処置と期限 |
|---|---|---|---|
| 単一の PREG 幅 | VU と `pipeline_pkg::CdbBus` | PREG_W 共通 | 【決定】§3.2 |
| dcache data は 1 read/cycle | `o_hit2` は `S3_SLOT1=1` によって 0 に固定 (`dcache.veryl:877,3112`) | M1-M2 では物理アクセス 1 本 | M3: data を bank 化し、tag を複製する。M3 の手順 4 で済み (§M.6.2、§M.6.3)。新コアの dcache には残らず、`v14_dcache` だけの上限。 |
| D-line fill は 1 hart に 1 本 | mem_ctrl の SPH=2 (`MSHR_N` は M4 で 2 になったが、mem_ctrl への fill は `N_FILL=1` のままで 1 本) | N_FILL=1 | 宣言された上限。M3 は MSHR file の構造 (`fill_id = {index, 世代}`) を作り、M4 で `MSHR_N=2` にした (§M.6.4)。`N_FILL` を増やす条件は §2.5 の M4 行。 |
| icache の fill は 1 本で、I read slot を icache の uncached 読みと共有する | 再利用 `icache` の単一 fill、外部 slot は I 側に 1 本 | - | 宣言された上限として残す。I read slot の調停は `islot_arb` (§M) が行う。I-PTW の PTE 読みは M2 から memory port 0 を使う (§M.5) |
| `o_inst_hart = h as 3` | `mem_ctrl.veryl:1067` | SPH=2 | SPH>2 にする前に `h % N_HARTS` に修正する。 |
| hart 数 ≤ 8 | fabric の `logic<3>`、CLINT のデコードが 3 bit | N_HARTS ∈ {1,2,4,8} | 宣言された上限として残す。 |
| TLB サイズがリテラル | `mmu.veryl:220-237` | 16 / 32 | `tlb`/`ptw` は `mmu.veryl` のロジックを移植した新規モジュールで、`tlb` は M2 から `ENTRIES` を持つ。`mmu.veryl` は変更しないので、MMU には v14 の凍結コピーが要らない。 |
| minstret の増分が 1 bit | `csr.veryl:170` | - | M1a: `csr` に `i_instret_cnt` の幅パラメータを設ける (既定値 1。旧コアは既定値のまま instantiate するので変わらない)。 |
| CLINT に tick 入力が無い | `clint.veryl:51-68` | - | M1a: 追加の入力 2 本 `i_tick_sel` と `i_tick` を設ける (prescaler は残し、`i_tick_sel=0` で従来どおり)。 |
| fetch 幅 ≤ 4 | `FETCH_BYTES = 8×FETCH_W` ≤ 32 B (icache の内部 block 幅、§F.6 IC2)。ITLB の lookup が block あたり 1 回で足りるのもこの制約による | FETCH_W ∈ {1, 2, 4} | 宣言された上限として残す。広げるには icache の内部 block と ITLB の lookup を作り直す。 |
| fetch block は 1 サイクルに 1 本 | bpu の enqueue、extract の取り出し、ftq から bpu への update がどれも 1 block/cycle (§F.3、§F.4、§F.7) | - | 宣言された上限。taken branch が密で COMMIT_W=4 のとき、update が FTQ の解放を律速しうる。【M3 で決定】`ftq_full` の発火と update 待ちのサイクルを測り、律速なら update を 2 本にする。 |
| store の drain ポートは 1 本 | `sb` の head だけが駆動する line 幅の書込ポート (§5.9 MP7、§M.6.6) | - | 宣言された上限。PUSH_W と MEM_W を上げても drain の帯域は増えない。 |
| port 0 専用の client クラス | HEAD、PTW、AD、ASQ と VU (§5.9 の能力表、§L.14) | - | 宣言された上限。MEM_W を上げてもこれらの帯域は増えない。 |
| wbm0 だけに付く HOLE_FILL の client | `io_unit`、`atomic_unit`、VU の scalar 結果 (§5.7) | - | 宣言された上限。どれも head でしか動かないので同時に 1 つ。 |
| `MemEvent` は 1 サイクルに 1 個 | adapter と M3 の dcache の event ポート (§M.2.5) | - | `MSHR_N > 1` (M4) にするときに再検討する。【M4 で確認】`MSHR_N = 2` では `MemEvent` の形を変えていない。 |
| kill 1/cycle、commit-alone 1/cycle、D-PTW と I-PTW 各 1 本、rename group あたり VEC 1 個 | §3.2 の固定値 | - | 宣言された上限として残す。 |
| (MD) trigger は 4 個まで | `ExcRec.trig_hit` が `logic<4>` (§5.8、§D.6) | 1 ≤ `TRIG_N` ≤ 4 | 宣言された上限。増やすには `ExcRec` の幅を変える。 |
| (MD) Debug Mode の命令は 1 beat ずつ fetch し、retire は lane 0 だけ (step と icount の間) | DM の領域は uncached (§D.7)、step と icount の retire 制限 (§D.5) | - | 宣言された上限。デバッグ中だけの性能で、ゲートは時間でなく機能で判定する。 |
| (MD) DM の progbuf 8 語、data 2 語、halt group 数 = `N_HARTS` | DM の固定値 (§D.7、§D.12) | - | 宣言された上限。 |
| (M3 の sweep) ROB、PRF int、LQ、IQ int/mem、`PTW_D_QN`、`REISSUE_W` を増やしても boot が速くならない | front end の供給。M1b の予測器 (`bp_btb` の 2-bit ctr だけで global history が無い、§F.4) | - | 5.15 boot で dispatch が空のサイクルは W2 6.0M / 15.7M (38 %)、W4 5.4M / 12.5M (43 %)。redirect は W2 453k / W4 424k 回で、そのうち commit 時の mispredict が 297k / 239k (10.4M 命令で 28 / 23 MPKI)。redirect から rename まで約 8 サイクル (§F.9) なので、3.4-3.6M サイクルが refetch に消える。`cut_rob` は 6k / 49k、`cut_int` は 0、`cut_lq` は約 100 で、どの資源も満杯にならない。予測器 (§F.4) は計画に残す (M3 の進捗)。 |
| (M3 の sweep) `SQ_N` を増やしても速くならない (W2 32: −0.26 %、W4 64: +0.10 %) | store の drain ポートは 1 本 (上の行) | - | store の burst は drain 1 本で律速する。SQ を増やすと `cut_sq` は減るが、その分が IQ (`cut_iq`) と commit の `cut_store` に移る。効くのは SB の増加で、W2 の 8 で `sb.full` が 435k から 42k、boot −1.80 % (§3.3)。 |
| (M3 の sweep) `FTQ_N` を増やすと coremark が悪化する (W2 は 16→32 で +1.07 %、W4 は 32→16 で −1.35 %) | 予測器は commit で更新する (§F.3 FQ4) | - | FTQ が深いほど mispredict が増える (coremark で W2 8,307 → 8,653 回、W4 8,332 → 8,742 回)。run-ahead が深いと、同じ branch を更新前の古い counter で予測する回数が増える。boot、fpmm、spmv では FTQ 満杯の解消が勝つので 32 を採る (§3.3、§F.3)。 |
| (M3 の sweep) IQ int/mem を増やすと coremark がわずかに悪化する (W4 の int 48 +0.34 %、mem 32 +0.51 %。W2 は ±0.2 %) | 原因は未確定 | - | 候補は dispatch 時の最小占有による静的ポート割り当て (§X.3): 深い IQ では若い op が先に忙しいポートへ束縛される。確かめるには「ポートに束縛された ready な op が、他の空きポートを見送ったサイクル」の event が要る。割り当て方針は最小占有のまま (§X.3)。 |

VU に由来する行 (ROB ≤ 256 と 2 の冪、CDB の 2 lane snoop、alloc 1/cycle) は M5 で整理した: 解消した 2 つは消し、alloc を含む残す上限は §V.10 に宣言した。

### 3.5 構成値の三段階と非支援値の拒否

| 段階 | 意味 | 扱い |
|---|---|---|
| 支援構成 | `cfg_w2` と `cfg_w4` だけ | ゲートの梯子をすべて通す。 |
| sweep 点 | 構造制約を満たす他の値 | elaborate でき、bench が走る。ゲートでの保証は無い。config パッケージは `tb/` に置く。 |
| 拒否 | 構造制約に反する値 | `test_cfg_constraints` を落とす (下記)。 |

【決定】(U6、§3.7.1) 構造制約は `core_types` の 1 つの bitmask 定数 `CFG_ERR` (制約 1 つに 1 bit、合法な構成では 0) にまとめ、`#[test] test_cfg_constraints` が全構成について `CFG_ERR == 0` を検査する。理由: 未定義モジュールの instantiate は generate 条件に関係なく常にエラーになり、elaborate 時の拒否が書けないため。各 bit が実際に立ちうることは、わざと違反させた構成 `cfg_bad_a`/`cfg_bad_b` (`tb/cfg_bad.veryl`) が期待どおりの bit を立てることで示す (2 つの和で全 bit を覆う)。制約を所有モジュールの側へ移すのは、その方がきれいになった場合に限る。M2 時点の bit (bit 0-17 は M1b の cold-reader gate の後の番号で、M1b の build が持たない FU と VU に由来する制約を外して詰め直したもの。bit 18 は M2 の FP の FU と同時に足した。bit 6 と bit 15 は M3 で意味を改めた):

| bit | 制約 | 理由 |
|---|---|---|
| 0 | `FETCH_W` ∈ {1, 2, 4} | icache の block と block あたり 1 回の ITLB lookup で fetch は 32 B が上限 (§3.4) |
| 1 | `FETCH_BYTES == 8×FETCH_W` | §3.2 |
| 2 | `RENAME_W`、`ISSUE_W`、`MEM_W`、`COMMIT_W` ≥ 1 | |
| 3 | `ROB_N ≥ RENAME_W` | dispatch は 1 group を丸ごと割り当てる |
| 4 | `PRF_INT_N`、`PRF_FP_N` > 32 | free list が空にならない |
| 5 | 1 ≤ `REISSUE_W` ≤ `MEM_W` | §3.3 |
| 6 | `MSHR_N >= 1` かつ `DC_NB` ∈ {2, 4, 8} | 【決定】(M3) dword を 2、4、8 bank に interleave する (§M.6.3)。M2 までは adapter の 1 bank (`DC_NB == 1`) だった。【M4 で決定】(`90f6f8e`) `MSHR_N` の制約は 0 だけを拒否する形に緩めた。M3 は dcache が grant の前に MSHR エントリを確保することから 1 エントリに限っていたが (§2.5、§M.6.1)、MSHR file の module はもともと `MSHR_N` について generic で、RTL の変更は無い。`MSHR_N = 1` の bench は M3 の末とビット一致 |
| 7 | `DQ_N ≥ FETCH_W`、`RQ_N ≥ FETCH_W`、`RQ_N ≥ RENAME_W` | `lane_queue` は少なくとも 1 group を保持する |
| 8 | `MEM_IQ < N_IQ` | §X.2 |
| 9 | 各 IQ に issue ポートが 1 本以上 (`MEM_IQ` は memory pipe を数える)、`IQ_N[q] ≥ RENAME_W`、1 ≤ `IQ_NSRC[q]` ≤ 3 | |
| 10 | `PORT_IQ[p] < N_IQ` かつ `PORT_IQ[p] != MEM_IQ` | `PORT_IQ` は exec ポートだけを表す (§X.2) |
| 11 | `PORT_FU[p]` に NONE、LOAD、STORE、ATOMIC を載せない | memory 系の種別は memory pipe が、NONE は dispatch が完了させるので exec ポートに行き先を持たない (§X.2)。【決定】(M2 統合) M1b の「⊆ {ALU, BRU, SYS, MUL, DIV}」から意味を変えた。理由: FP の FU が入り、exec ポートが作る FU 種別の列挙より「載せてはならない種別」の方が短く、FU を足しても変わらない |
| 12 | 同じ FuKind を持つポートは同じ IQ に属する | op の行き先 IQ が種別だけで決まる (§R.5.1) |
| 13 | SYS を持つポートはちょうど 1 本 | §X.8.3 |
| 14 | ALU、BRU、MUL、DIV、FMA、FMISC、FDIV がそれぞれ 1 本以上のポートに載る | decode が通す exec 種別はどれも行き先を持つ。FMA、FMISC、FDIV は M2 で足した |
| 15 | `NUM_CKPT` > `ROB_N` | 【決定】(M3) checkpoint は ROB にいる op が 1 つずつ持つ (§R.3.5)。M2 までは `NUM_CKPT != 0` を拒否していた。0 は walk だけの合法な値で、`cfg_bad_b` は `NUM_CKPT = 65` で bit を立てる |
| 16 | `IQ_N[q]` < 512 | IQ の credit は固定幅 `IQ_CNT_W = 9` で dispatch に渡す (§R.5.1) |
| 17 | `IC_RESP_LAT == 1` かつ `SHADOW_LEN == 0` | `ifu` は fetch の段ごとにレジスタを 1 つしか持たず、`sb` は drain の ack の edge で line を手放す (§5.9 MP7)。RTL がこの値で作られている |
| 18 | 1 つのポートに DIV と FDIV を同時に載せない | HOLE_FILL の FU はポートに高々 1 つ (wb_resv の HOLE_FILL 要求者が 1 つで済む、§X.2) |
| 19 (MD) | 1 ≤ `TRIG_N` ≤ 4 | `ExcRec.trig_hit` の幅と tselect の WARL 範囲 (§3.4、§D.6)。`cfg_bad_*` のどちらかに `TRIG_N = 5` を足して bit を立てる |

- 【決定】(M1b) `ROB_N` ≤ 256 と 2 の冪 (VU の 8 bit owner と `idx - head`、§3.4) は M1b の build では検査しない。M5 で VU を入れるときに bit 3 へ戻す。理由: M1b の build には VU が無く、この制約が守る対象が無い。§3.4 の宣言された上限としては残す。

### 3.6 構成の運び手 (Veryl)

【決定】proto パッケージ + 構成ごとのパッケージ + generic な型パッケージ + 構成ごとの非 generic wrapper top、という構造にする。理由: 2 つの構成が 1 回のビルドに共存でき、struct のフィールド幅を構成に追従させられ、std の `axi4_pkg`/`axi4_if` と同じ型で書けるため。

```veryl
pub proto package core_cfg {
    const FETCH_W    : u32;
    const RENAME_W   : u32;
    const ISSUE_W    : u32;
    const MEM_W      : u32;
    const COMMIT_W   : u32;
    const FETCH_BYTES: u32;
    const ROB_N      : u32; // read only by rob and core_types
    const LQ_N       : u32;
    const SQ_N       : u32;
    const SB_N       : u32;
    const FTQ_N      : u32;
    const PRF_INT_N  : u32;
    const PRF_FP_N   : u32;
    const NUM_CKPT   : u32;
    const FBQ_N      : u32; // fetch buffer queue (ifu -> extract)
    const DQ_N       : u32; // decode queue, owned by extract
    const RQ_N       : u32; // rename input queue (decode -> rename)
    const PRED_META_W: u32; // width of the opaque predictor metadata type
    const PRED_CKPT_W: u32; // width of the opaque predictor checkpoint type
    const DTLB_N     : u32; // tlb entries, bound per instance by the core top (from M2)
    const ITLB_N     : u32;
    const PTW_D_QN   : u32; // ptw request queue depth (from M2)
    const PTW_I_QN   : u32;
    const REISSUE_W  : u32; // LQ re-issues per cycle, <= MEM_W
    const DC_NB      : u32; // dcache data banks (rebuilt CPU side, M3)
    const MSHR_N     : u32; // dcache MSHR entries (M3 structure, > 1 only from M4)
    const TRIG_N     : u32; // Sdtrig triggers, 1..4 (MD, section D.6)
    // FU topology (see sections 5.7 and X)
    const PORT_FU    : FuSet [ISSUE_W]; // FU set per exec issue port
    const PORT_IQ    : u32 [ISSUE_W];   // IQ feeding each exec issue port
    const N_IQ       : u32;             // includes the memory IQ
    const MEM_IQ     : u32;             // IQ feeding every memory pipe
    const IQ_N       : u32 [N_IQ];      // entries per IQ
    const IQ_NSRC    : u32 [N_IQ];      // source operands per IQ entry
}

pub package cfg_w2 for core_cfg { const FETCH_W: u32 = 2; /* ... */ }
pub package cfg_w4 for core_cfg { const FETCH_W: u32 = 4; /* ... */ }

pub package core_types::<CFG: core_cfg> {
    const ROB_IDX_W: u32 = tag_pkg::idx_w(CFG::ROB_N);
    // RobTag, LqTag, SqTag, FtqTag, PReg, OpTag, Kill, ... (section 5.1, 5.2)
}

pub module heliodor_core::<CFG: core_cfg> ( /* section 4.5 */ ) { /* wiring only */ }
pub module heliodor_core_w2 ( /* same ports, concrete widths */ ) {
    inst u_core: heliodor_core::<cfg_w2> ( /* ... */ );
}
```

- `core_cfg` に置く予測器の定数は、不透明な予測器型 (`PredMeta`, `PredCkpt`) の幅だけである。BTB のエントリ数、block あたりの slot 数、RAS の深さ、各部品のレイテンシなど予測器内部のサイズは `bpu_pkg::<CFG>` に置き、`bpu` だけが読む (§F)。
- FU トポロジ表 (`PORT_FU`, `PORT_IQ`, `N_IQ`, `MEM_IQ`, `IQ_N[]`, `IQ_NSRC[]`) の意味と cfg_w2/cfg_w4 の値は §X が定める。構成によって変わるのはこの表だけである (§5.7)。
- モジュール本体は、構成を先頭の `import core_types::<CFG>::*;` だけで受け取る。本体の中で `CFG::` を修飾して書くのは、子モジュールの instantiate (`inst u: rob::<CFG>`) とサイズの所有箇所だけ。この規則にしておけば、§3.7 の fallback への移行が機械的な書き換えで済む。
- 構成に依存しない helper (`tag_pkg`, `tree_pkg`, `exc_pkg`, `pma_pkg`, `retire_pkg`, `fu_pkg`) は、通常の非 generic パッケージに置く。幅が必要なものは generic 関数 (`older::<W>`) にする。前例として `fpu_pkg::clz::<W>` が production で動いている。
- 構成ごとの wrapper top (`heliodor_core_w2`, `heliodor_core_w4`) は、`veryl synth --top`、Verilator の SV wrapper、tb ハーネスに安定した名前を与える。generic モジュールは mangle された名前で emit されるので、外から直接名指ししない。
- SoC は非 generic のまま `CORE` パラメータ (enum: `V14`, `W2`, `W4`) を持ち、generate-if で wrapper top を選ぶ (D6)。

### 3.7 M1a ツールチェーン spike (§3.6 の採否を決めるゲート)

spike では、2 つの構成で skeleton (rename + ROB + FU 1 個 + struct 配列ポートを持つ `lane_queue`) を作り、次をすべて通す。

1. cc backend での `veryl check/build/test`。`VERYL_AOT_C_ASYNC=0` で測り、`VERYL_AOT_C_DIAG=1` で whole-comb fallback が 0 であること。
2. Verilator wrapper での実行。
3. 非 generic wrapper に対する `veryl synth --top`。
4. veryl clone 側に、新しく依存する構文ごとの simulator unit test を追加する。対象は、proto パッケージ上の generic モジュール、generic な型パッケージと generic モジュール内でのその import、struct 配列ポート (generate-for 内の部分 index 接続と slice 接続を含む)、const struct 配列パラメータ (PMA 表と FU トポロジ表)、ポート集合の異なる 2 本の generate-if 枝 (SoC の `CORE`)。
5. 同じ関数を入れ子で呼ぶと recursion と誤判定される問題 (`veryl/crates/simulator/src/ir/statement.rs:4535`) を、clone 側で修正する。【決定】プロジェクト規則に従い、heliodor 側では回避しない。修正が入るまでの間も、tree は段ごとに配列を持つ generate で書く (§5.15)。この書き方は修正後もそのまま正しい。
6. §3.5 の拒否の仕組みを確認する。

#### 3.7.1 spike の結果 (2026-10-14、ブランチ `phase15/spike`)

【決定】§3.6 の (A) を採る。fallback は使わない。spike (`src/spike/`、`tb/test_spk_*.veryl`) は、proto パッケージ `spk_cfg` と 2 つの構成パッケージ、generic な型パッケージ `spk_types::<CFG>`、generic モジュール `spk_rob::<CFG>`、非 generic wrapper `spk_core_w2/w4`、`type` パラメータと struct 配列ポートを持つ `spk_lane_queue`、const struct 配列パラメータ (PMA 表) を受ける `spk_pma_user`、ポート集合の異なる 2 本の generate-if 枝を持つ `spk_soc` から成る。

| 項目 | 結果 |
|---|---|
| 1. cc backend | `check/build/test` 通過。`VERYL_AOT_C_DIAG=1` で whole-comb fallback は 0 (旧コアを含む既定スイート全体でも 0)。 |
| 2. Verilator | `spk_soc` の 2 構成が cc と同じ値を出す。 |
| 3. synth | `veryl synth --top` が `spk_core_w2`、`spk_core_w4`、`spk_soc` で通る。 |
| 4. clone の単体テスト | spike が見つけた veryl のバグ 3 件を clone で直し、それぞれに回帰テストを足した (下記)。構文ごとの網羅的な単体テストは、M1b で各構文を最初に使うモジュールと一緒に足す。 |
| 5. 入れ子呼び出し | パッケージの generic 関数では再現しない。モジュール内の関数では再現したので clone で直した (下記 D)。 |
| 6. 拒否 (U6) | 未定義モジュールの instantiate は条件に関係なく常にエラーになり、幅 0 の型は確実に落ちない。【決定】`#[test] test_cfg_constraints` で全構成の制約定数を検査する。 |
| cranelift (U10) | spike は `--backend cranelift` でも通る。skeleton 規模での到達範囲は M1b で測る。 |

見つけて直した veryl のバグ (clone の修正ブランチ。統合ブランチ `local/heliodor-fixes` からビルドしたバイナリで heliodor を回す。upstream への PR はユーザが行う):

| ID | 症状 | 原因 | ブランチ |
|---|---|---|---|
| A | 前のパラメータで大きさを決めたパッケージ struct の配列パラメータのメンバを参照すると「定義前の参照」になる | 配列で初期化した const のメンバパスが登録されず、外部参照として型を評価し直していた | `fix/param-array-member-ref` |
| C | パッケージ内の `#[ifdef]` に `--define` が効かない (simulator だけ。SV 出力は正しい) | 名前解決が define を知らず、排他な変種のうち最後の宣言を選んでいた | `fix/sim-ifdef-package-items` |
| D | 同じモジュール内関数の入れ子呼び出しが recursion と判定される | 引数を変換する前に展開中の印を付けていた | `fix/sim-nested-same-function-call` |

仕様上の制約 (バグではない): パッケージの generic 関数に、モジュールのパラメータを generic 引数として渡せない (`p::f::<N>()` は循環依存として拒否される。インスタンスがパッケージ内に生成され、モジュールの `N` が見えないため)。【決定】そのような helper (`pma_check` など) はパッケージ外のグローバル generic 関数にする。グローバル関数は呼び出し元のモジュール内に生成される。

その他の決定:

- U7: 【決定】checker (`chk_*`) は `#[ifdef(HELIODOR_CHK)]` で囲み、`[test].defines` にだけ `HELIODOR_CHK` を入れる。`veryl synth` は define を渡さないので、synth からは自動的に外れる。Verilator でも `+define+HELIODOR_CHK` で有効にする。
- `CORE` の既定値の切替 (検証計画 §2.5): バグ C の修正により、パッケージ const の `#[ifdef]` で切り替えられる。
- U4: 【決定】新コアは `local/heliodor-fixes` の veryl を使う。旧コアはこのバイナリでも dhrystone/coremark がビット一致し、既定スイートも全通過した。
- 【決定】(M1b 先行、veryl を origin/master `6a671a6b` + 修正 5 本に更新した後) helper の形: `src/core/common/tag_pkg.veryl` は `pub package tag_pkg { idx_w }` と、ファイルレベルのグローバル generic 関数 `tag_older::<W>`、`tag_older_eq::<W>`、`tag_next::<W, N>` を持つ。`src/core/common/tree_pkg.veryl` はパッケージを持たず、グローバル generic 関数 `tree_prefix_or/and`、`tree_first`、`tree_prefix_count` (配列の output 引数)、`tree_popcount`、`tree_onehot_enc/mux`、`tree_oldest` (one-hot、同じ tag なら小さい index) を持つ。`core_types::killed()` は `tag_older` を呼ぶ (age の式は 1 か所だけ)。理由: パッケージの generic 関数を呼び出し側の定数 (モジュールのパラメータや `core_types` の定数) でインスタンス化すると、インスタンスがパッケージ内に生成されるため、生成される SV で本当の相互依存になる (veryl の仕様)。グローバル関数のインスタンスは呼び出し側に生成される。`tb/cfg_bad.veryl` を別ファイルにするのは、構成パッケージとそれを `core_types::<cfg>` で使う側を同じファイルに置くとファイル間の循環になるため。§5.2 と §5.15 の `tag_pkg::older` などの表記は、この名前 (`tag_older` など) に読み替える。
- (M1b 統合) helper と型の置き場所を 1 つずつに決めた (正本は §4.2 の【決定】と §5.1 の表): FU ごとの op 符号の enum (`BruOp`、`SysOp`/`SysUop`、`LdUop`、`StUop`、`AmoUop`、`UOP_W`) は `opclass_pkg`、`fu_pkg` はレイテンシとそれから導く WB 枠の helper だけ、BRU で添字づけする配列の順序は `core_types::bru_port(b)`。`fu_pkg` の memory 側の値は `RESP_LAT = 2` (U8 は決定済み)、`SNAP_OFS = 0`、`FWD_SKEW = SHADOW_LEN = 0`、`LD_LAT = 3 + RESP_LAT`。

【決定】fallback: spike で (A) が成立しなかった場合は、`#[ifdef]` で選ぶ素のパッケージ `core_cfg` (1 回の veryl 起動で 1 構成、もう 1 構成は別の worktree/.build で回す) に切り替える。§3.6 の import 規則により、モジュール本体は変わらない。`#(param)` を全モジュールに通す方式 (旧コア流) は採らない。理由: struct のフィールド幅をパラメータに追従させられず、モジュール間でタグ幅の食い違いを許してしまうため。

---

## 4. 全体構造

### 4.1 ブロック図

```
                 +----------------------- Redirect / Kill (flush_ctrl, registered) -----------------------+
                 |                                                                                         |
   +-----+   +-------+   +-------+   +---------+   +--------+   +-----------------------+                 |
   | bpu |-->|  ftq  |-->|  ifu  |-->| extract |DQ>| decode |rq>| rename + dispatch rn_ |--+              |
   +-----+   +-------+   +---+---+   +---------+   +--------+   +---+-------------+-----+  |              |
      ^          ^           |  icache, tlb(I), ptw(I)            ^             |  | | |   |              |
      | update   | commit    v                                    | walk        |  | | +-> rob <---------+
      |          |      [I read slot]                             |             |  | |      ^  |  oldest token
      |          |                                                |             v  v v      |  v
      |          |                                     +---------------------------------+  |  commit --> retire port
      |          |                                     | iq + busy_table + wb_resv       |  |    |  ^       (RVFI lanes,
      |          |                                     +--------+-----------+------------+  |    v  |        irq event)
      |          |                                              |           |               | trap_unit -- csr
      |          |                           exec_port[ISSUE_W] |           | mem_pipe[MEM_W]
      |          |                    +-------------------------+           +----------------+
      |          |                    | RR / bypass / FU set     |           | AGU, tlb(D),   |
      |          |                    | (alu, bru, mul, div,     |           | PMP+PMA, fwd,  |
      |          |                    |  fma, fmisc, fdiv, sys)  |           | load format    |
      |          |                    +------------+------------+            +---+------+-----+
      |          |                                 | WB packets (ISSUE_W+MEM_W)  |      |  lq / sq / sb
      +----------+---------- resolve/commit -------+-----> prf(int,fp), rob      |      |  atomic_unit, io_unit
                                                                                 v      v
                                                               mem_port_arb[MEM_W] + sb drain
                                                                         |
                                                          dcache CPU side (M1-M2: dcache_port_adapter)
                                                          dcache (reused), ptw(D) client on port 0
                                                                         |
                                                [D read slot] [write channel] [coherence in]
```

`DQ` は `extract` が所有する decode queue (extract → decode)、`rq` は decode → rename の入力キューであり、どちらも `lane_queue` である (§F、§R)。rename と dispatch は 1 つの段 `rn_` を成す (§R)。モジュールとしては `rename` と `dispatch` に分かれる。

外部ポート群は §4.5 で定める。dcache より下 (L2, mem_ctrl, bus) は再利用ロジックであり、§S が扱う。

### 4.2 モジュール一覧 (1 概念 = 1 モジュール)

| モジュール | 責務 | 章 | 由来 |
|---|---|---|---|
| `heliodor_core::<CFG>` | core top。配線のみ。 | §0 | 新規 (旧 top は `v14_heliodor_core`) |
| `heliodor_core_w2`, `heliodor_core_w4` | 構成ごとの非 generic wrapper | §0 | 新規 |
| `bpu` | 予測器群の top (predict/update/recover 契約)。中の部品は差し替え可能。 | §F | 新規 (旧予測器のロジックを移植) |
| `ftq` | fetch target queue。block 記述子、予測メタデータ、history/RAS の snapshot。 | §F | 新規 |
| `ifu` | fetch: ITLB lookup、icache への req/resp、fetch buffer | §F | 新規 |
| `extract` | 命令境界、RVC 展開 (`c_expander` を lane ごとに)、predecode による自己検証 | §F | 新規 |
| `icache` | 内部は再利用し、CPU ポートを req/resp に作り直す。旧コア用には `v14_icache` として凍結コピーする (M1b、§4.4)。 | §F | 再利用 + CPU ポートの作り直し |
| `decode` | lane ごとに: `decoder` + OpClass + 合法性判定 (§5.5) | §R | 新規 (`decoder` は再利用) |
| `rename` | 投機 RAT と arch RAT、group 内の依存解決、walk/restore、checkpoint pool | §R | 新規 |
| `free_list` | レジスタクラスごとの free list | §R | 新規 |
| `dispatch` | 資源予算、部分受理、ROB/LQ/SQ/IQ の割り当て、dispatch 時完了 | §R | 新規 |
| `iq` | 汎用 issue queue (wakeup、木による select) | §X | 新規 |
| `busy_table` | `prf_ready` (`prf_done` は M5 で最初の消費者と同時に加える、§5.7) | §X | 新規 |
| `wb_resv` | WB ポートごとの予約表 | §X | 新規 |
| `prf` | 汎用の多ポートレジスタファイル (int/fp で instantiate) | §X | 新規 |
| `exec_port` | issue ポート 1 本分: RR、bypass の選択、FU 集合、WB packet | §X | 新規 |
| `fu_alu`, `fu_bru`, `fu_mul`, `fu_div`, `fu_fma`, `fu_fmisc`, `fu_fdiv`, `fu_sys` | FU 契約 (§5.6) に従う各 FU | §X | 新規 (`int_divider`、fp_* の各 leaf は再利用) |
| `fu_blocking_shell` | blocking FU の共通 shell (占有状態、タグの latch、kill による abort、`i_wb_grant` までの保持)。`fu_div` と `fu_fdiv` が共有する。 | §X | 新規 |
| `fp_misc`, `fp_cvt`, `fp_round_pack` | スカラ FP の 1 サイクル演算の leaf (`fp_misc`)、その中の全 FCVT (`fp_cvt`)、形式ごとの丸めと詰め直し (`fp_round_pack`)。`fpu_wrap` から切り出し、`fpu_wrap` 自体は変更しない (§X.8) | §X | 新規 (leaf のロジックを移植し、変換の誤りは直す) |
| `mem_pipe` | memory pipe 1 本分: AGU、DTLB、PMP/PMA、dcache 要求、forwarding、load 整形 | §L | 新規 |
| `lq`, `sq`, `sb` | load queue、store queue (commit 前)、committed store buffer | §L | 新規 (D5) |
| `atomic_unit` | AMO/LR/SC、reservation、watch | §L | 新規 (旧方式を移植、D5) |
| `io_unit` | IO アクセスを exactly-once で実行する (§5.14) | §L | 新規 |
| `mem_port_arb` | メモリポートごとの要求者調停 | §L | 新規 |
| `islot_arb` | I read slot の調停 (icache の fill と uncached 読み) | §M | 新規 |
| `dcache_port_adapter` | M1-M2: N 本の論理ポートを再利用 dcache に載せる | §M | 新規 (M3 で置換) |
| `dcache` | 内部は再利用。CPU 側は M3 で bank 化して作り直す。 | §M | 再利用 |
| `tlb` | 汎用 TLB (ENTRIES, LOOKUP_PORTS)。I と D で instantiate。 | §M | 新規 (mmu の照合ロジックを移植) |
| `ptw` | page table walker (I と D で 1 個ずつ) | §M | 新規 (`mmu.veryl` のロジックを移植。`mmu.veryl` は変更しない) |
| `pmp_check` | PMP | §M | 再利用 (そのまま) |
| `rob` | エントリ、完了ポート、walk 読出ポート、oldest token、dispatch snapshot | §C | 新規 |
| `commit` | commit group 関数、retire record、副作用の enable、order カウンタ | §C | 新規 |
| `trap_unit` | cause の優先順位、委譲、tval、epc、割込みの受付 | §C | 新規 |
| `flush_ctrl` | kill の生成 (resolve の選択と登録)、front end への redirect | §C | 新規 |
| `csr` | CSR ファイル (`i_instret_cnt` に幅パラメータを追加、既定値 1) | §C | 再利用 (追加のみ。最初の非追加の修正で `v14_csr` を凍結、§4.4) |
| `vector_unit`, `vu_adapter`, `vu_mem_adapter` | VU と、そのタグ・kill・メモリ接続 | §V | 再利用と新規 (M5) |
| `vrf` | ベクトルレジスタファイル | §V | 再利用 (M5) |
| `lane_queue`, `stage_reg` | 段境界の汎用部品 (§5.3) | §0 | 新規 |
| `chk_*` | 観測専用の invariant checker (§5.15) | §0 | 新規 |
| `heliodor_soc_smp` | 統合した SoC (`CORE`, `N_HARTS>=1`, PMA 表) | §S | 再利用 + 変更 |
| `trig_unit` (MD) | Sdtrig の trigger の CSR と、照合に使う登録済みの構成。hit bit と icount の更新 | §D | 新規 |
| `dmi_apb`、`dm`、`dm_mem`、`dm_sba` (MD) | SoC の Debug Module: APB の DMI ポート、DM のレジスタと hart の制御と abstract command、debug memory (ROM、progbuf、data、flag)、System Bus Access | §D | 新規 |

パッケージ: `core_cfg` (proto), `cfg_w2`, `cfg_w4`, `core_types::<CFG>`, `bpu_pkg::<CFG>` (予測器内部のサイズとレイテンシ、`bpu` だけが読む), `tag_pkg`, `tree_pkg`, `opclass_pkg` (FU 種別、OpClass と、FU ごとの op 符号 `BruOp`/`SysOp`/`SysUop`/`LdUop`/`StUop`/`AmoUop` と `UOP_W`、`op_class()`), `exc_pkg`, `fu_pkg` (モジュール境界を越えて公表するレイテンシのすべて: FU、`RESP_LAT`、`SNAP_OFS`、`LD_LAT`、`FWD_SKEW`、`SHADOW_LEN`、`IC_RESP_LAT`、`ITLB_LAT`、§2.1 P4。ほかはそれから導く WB 枠の helper `is_blocking`/`lat`/`claim_off` と `WbSlot` だけ), `pma_pkg`, `xlate_pkg` (I/D の翻訳で共有する権限判定関数), `retire_pkg`, `csr_pkg` (既存。CSR 属性表を追加のみで拡張する)。

【決定】(M1b) op 符号の enum は `opclass_pkg` に、レイテンシは `fu_pkg` に置き、`fu_pkg` は op 符号を持たない。理由: M1b の stage c/d/e がそれぞれ `fu_pkg` と op 符号を作って衝突したので、統合時に置き場所を 1 つずつに決めた。op 符号は decode (`op_class` と同じ場所) が作り FU が読む型であり、レイテンシは scheduler が読む値である。BRU で添字づけする配列 (resolve の候補、ftq の BRU 読出ポート) の順序は `core_types::bru_port(b)` (BRU を持つ exec ポートを番号順に数えた b 番目) が定める。

### 4.3 core top の中身

- `heliodor_core::<CFG>` に置くのは、§4.2 の §F/§R/§X/§L/§M/§C のモジュールの instance と、それらの接続だけ。lane 配列やポート配列は generate-for で instance を並べる。
- event wire の束ね (§4.5 の `o_perf`) と checker への配線も、接続だけで書く。
- top には reset 値も状態も持たない。

### 4.4 命名とファイル配置 (D6 の具体化)

- 【決定】旧コアの private モジュール 20 個を、今すぐ `v14_` prefix 付きで `src/v14/` に機械的に移す。対象: `heliodor_core`, `alu_wrap`, `alu`, `lsu`, `bht`, `blkpred`, `btb`, `ibtb`, `ras`, `tage`, `decode`, `free_list`, `iq_fp`, `iq_int`, `load_queue`, `prf_fp`, `prf_int`, `rat`, `rat_fp`, `rob`。理由: これで新コアが最終名を使え、M6 の作業は `src/v14/` の削除だけになる。改名は機能を変えない。受入条件は、dhrystone/coremark の cycles と instret がビット一致すること。
- 共有モジュール (`decoder`, `c_expander`, `imm_gen`, `csr`, `fpu_wrap` と fp_* leaf, `int_divider`, `vector_unit`, `vrf`, `dcache`, `dcache_tagbank`, `l2cache`, `mem_ctrl`, `memory_bus`, `mmu`, `imem_mmu`, `dmem_mmu`, `pmp_check`, `clint`, `plic`, `uart`, 既存パッケージ) はそのまま置いておく。
- 【決定】共有モジュールへの変更は、M2 まで「追加のみ」(新しい出力の追加、または旧コア側では従来の値に固定される新しい入力の追加) とする。追加では済まない変更が初めて必要になった時点で、変更前の版を `src/v14/v14_<name>` として凍結コピーし、旧コアはそちらを使う。理由: M6 まで、旧コアは master 上で既定コアとしてゲートを通り続けなければならない (D6)。golden は別 worktree に置くので (D1)、master 上の旧コアが golden と一致し続ける必要は無い。
- 見込まれる凍結コピーとその時期:

| 凍結コピー | 時期 | 契機 | 章 |
|---|---|---|---|
| `v14_icache` | M1b | CPU ポートを req/resp に作り直す | §F |
| `v14_csr` | 最初の非追加の修正が入るとき | 追加のみで済まない `csr` の修正 | §C |
| `v14_dcache` | M3 | CPU 側の bank 化と 2 ポート化 | §M |
| `v14_vector_unit` | M5 | owner 幅と age 計算の修正 (§3.4) | §V |

- MMU には凍結コピーを作らない。`tlb`/`ptw` は `mmu.veryl` のロジックを移植した新規モジュールであり、`mmu.veryl` そのものは変更しないため。
- 新コアのファイルは `src/core/` の下に、章ごとのサブディレクトリ (`common/`, `front/`, `rename/`, `sched/`, `exec/`, `lsu/`, `mem/`, `commit/`) を切って置く。Veryl のモジュール名前空間はプロジェクト全体で 1 つなので、ディレクトリは読み手のための区分にすぎない。MD で足す core 側の `trig_unit` は `src/core/debug/`、SoC 側の DM (`dmi_apb`、`dm`、`dm_mem`、`dm_sba`) は `src/peripheral/dm/` に置く (§D.2)。

### 4.5 コアの外部ポート群

| 群 | ポート | 契約 |
|---|---|---|
| clock/reset | `clk`, `rst` (async_low) | 有効ビットはすべて reset する。 |
| 静的な設定 | `i_hart_id`, `i_reset_pc` | 【決定】パラメータではなく入力にする。理由: 全 hart が同一の component になり、synth の CHILD_CACHE と Cranelift の chunk 共有が効く。cc backend はどのみち hart ごとに展開する。 |
| PMA | パラメータ `PMA_REGIONS` (§5.11) | SoC から与える。全 hart で同一。 |
| D read slot | mem_ctrl の slot プロトコル (accept + 8-beat STREAM、非 DRAM は legacy) | dcache のみが駆動する。 |
| I read slot | 同じプロトコル | icache だけが使い (I-PTW は memory port 0、§M.5)、`islot_arb` (§M) が調停する。非 cacheable な fetch (ROM) も single-beat 要求としてこの slot を通す。【決定】旧コアの `o_imem` パススルーは廃止する。理由: 外部メモリプロトコルを 1 つにする (D3)。 |
| write channel | writeback、write-through、IO store | 1 つの packet にアドレス・データ・strobe を収める。misaligned の hi 側を別線で送ることはしない (§5.9)。 |
| coherence 入力 | probe, inv, inv2, probe ack | 再利用 dcache の既存仕様に従う。 |
| 割込み | `i_irq_timer_m`, `i_irq_sw_m`, `i_irq_ext_m`, `i_irq_ext_s` (ゲスト外部割込みのピンは持たない。【M5 で決定、ユーザ承認】GEILEN = 0、§S.5) | csr で pending を作り、1 サイクル登録してから使う (§5.13)。 |
| 時刻 | `i_mtime` | lockstep 時の tick は SoC 側で作る (§5.13)。 |
| retire ポート | `o_retire[COMMIT_W]: RetireRec`、`o_irq_evt: IrqEvent` | §5.12。新コアの観測契約はこれだけ。`o_dbg_*` の群は持たない。 |
| デバッグ入力 | `i_dbg_retire_limit_en`, `i_dbg_retire_limit`, `i_dbg_irq_mask`, `i_dbg_irq_allow` | §5.13。通常使用ではすべて 0 に固定する。lockstep 用の検証入力で、Debug Spec の Debug Mode とは無関係 (下の行)。 |
| Debug Module (MD) | `i_dm_haltreq`, `i_dm_hartreset`, `o_dm_quiet`, `o_dm_stoptime`, 静的な `i_dm_halt_pc`/`i_dm_exc_pc`, 観測の `o_retire_dm` | §D.7。halt と resume の handshake は debug memory の flag で行うので、これ以外の配線は無い。`i_dm_*` は DM が駆動しない限り 0 で、そのときの振る舞いは MD の前と同一 (§D.1)。 |
| 性能イベント | `o_perf` (登録済みの event wire の struct) | 機構ごとの発火 wire (§5.15)。HPM の 8 bit バス (csr 内部) はこの部分集合。 |
| checker | `o_chk` (sticky flag) | 観測専用 (§5.15)。 |

統合 SoC (`heliodor_soc_smp`、§S.1、§S.5) は、検証のために次のパラメータとポートを追加する: パラメータ `MTIME_SRC`/`MTIME_DIV` (mtime を時間で進めるか、retire 数の tick で進めるか、とその分周)、`i_mtime_tick`、`i_ext_irq_src` (外部割込みの注入元)、hart ごとの `i_dbg_*`、hart ごとに帰属を付けた IO アクセスの観測出力 `o_chk_io`。詳細は検証計画 §2.1 に従う。MD からは、DM のドメインの reset `i_dm_rst`、APB4 の slave ポート `i_dm_psel/penable/pwrite/paddr/pwdata/pstrb/pprot` と `o_dm_pready/prdata/pslverr`、パラメータ `DM_BASE`、DM の観測出力 `o_dm_obs` も持つ (§D.3、検証計画 §2.1)。

---

## 5. 横断契約

### 5.1 型と幅のパッケージ

所有者: `core_types::<CFG>` (構成に依存する型) と `tag_pkg` (構成に依存しない helper)。

```veryl
// tag_pkg (plain package)
function idx_w (n: input u32) -> u32 { return if n >= 2 ? $clog2(n) : 1; }

// core_types::<CFG>
const ROB_IDX_W: u32 = tag_pkg::idx_w(CFG::ROB_N);
const LQ_IDX_W : u32 = tag_pkg::idx_w(CFG::LQ_N);
const SQ_IDX_W : u32 = tag_pkg::idx_w(CFG::SQ_N);
const FTQ_IDX_W: u32 = tag_pkg::idx_w(CFG::FTQ_N);
const PREG_W   : u32 = tag_pkg::idx_w(max(CFG::PRF_INT_N, CFG::PRF_FP_N));
const CKPT_W   : u32 = tag_pkg::idx_w(CFG::NUM_CKPT);   // >= 1 even when NUM_CKPT = 0
const FOFF_W   : u32 = tag_pkg::idx_w(CFG::FETCH_BYTES / 2);
const ROB_TAG_W: u32 = ROB_IDX_W + 1;                  // full tag widths (wrap + index), the W of the
const LQ_TAG_W : u32 = LQ_IDX_W + 1;                   // age helpers (section 5.2); likewise SQ_TAG_W, FTQ_TAG_W
const FREE_INT_N: u32 = CFG::PRF_INT_N - 32;           // free-list sizes (section R.4)
const FREE_FP_N : u32 = CFG::PRF_FP_N - 32;
const FL_IDX_W : u32 = tag_pkg::idx_w(max(FREE_INT_N, FREE_FP_N)); // one FlPtr type for both classes
const ST_RET_N : u32 = CFG::MEM_W;                      // stores retired per cycle (section 3.2)

struct RobTag { wrap: logic, idx: logic<ROB_IDX_W> }
struct LqTag  { wrap: logic, idx: logic<LQ_IDX_W>  }
struct SqTag  { wrap: logic, idx: logic<SQ_IDX_W>  }
struct FtqTag { wrap: logic, idx: logic<FTQ_IDX_W> }
enum   RegClass: logic { INT, FP }
struct PReg   { cls: RegClass, idx: logic<PREG_W> }
struct FlPtr  { wrap: logic, idx: logic<FL_IDX_W> }
// also defined here: FillId (section 5.9),
// MemTag (section 5.9), OpTag and Kill (sections 5.2, 5.4), ExTag and WbPacket (section 5.6)
```

不変条件:

- タグ・index・ポート番号の幅を、リテラルや手書きの `$clog2` で書いてよいのは `core_types` の中だけ。他の場所ではこれらの型を使う。所有者はレビュアで、grep で検査する。
- `idx_w` は 1 未満を返さない。1 エントリや 1 ポートの軸 (MEM_W=1, NUM_CKPT=0) でも `logic<0>` は生じない。
- 物理アドレスは 56 bit (`pma_pkg::Pa = logic<56>`)、仮想アドレスは 64 bit。PA の上位ビットを捨てるデコードは禁止する (§5.11)。
- 構成に依存しない record (`ExcRec`, `PmaAttr`, `RetireRec`, `IrqEvent`) は、それぞれ `exc_pkg`, `pma_pkg`, `retire_pkg` に置く。
本文の複数の章で使う型のうち、上の宣言に無いものの定義と置き場所:

| 型 | 中身 | 置き場所 |
|---|---|---|
| `FuKind`、`FuSet`、`fu_bit` | FU の種別 (§5.5) と、その bitset (`logic<FuKind の数>`、bit k が FuKind k)。`PORT_FU` の要素型。`fu_bit(k)` は k だけを立てた FuSet。 | `opclass_pkg` |
| `N_PORT` | 1 つの `iq` が受け持つ issue ポートの数。FU トポロジ表 (`PORT_IQ`) から導く。 | `core_types` |
| `BrResolve` | `{valid, mispred, taken, next_pc: logic<64>, ftq: FtqTag, foff: logic<FOFF_W>}`。BRU の WB packet が運び、`rob.res` と `flush_ctrl` が読む。 | `core_types` |
| `Effect` | retire 時の副作用の bitset `{FFLAGS, FS_DIRTY, VS_DIRTY, VXSAT, VCFG, VSTART}`。 | `opclass_pkg` |
| `Budget` | rename/dispatch の資源需要の bitset `{INT_RD, FP_RD, LQ, SQ, VQ, CKPT, PAIR_RD}` (§R.5.1)。 | `opclass_pkg` |
| `FlushKind` | `{NONE, NEXT_PC, XRET}` (§5.5)。 | `opclass_pkg` |
| `AccKind` | `{LOAD, STORE, AMO, FETCH, CBO}` (§5.10)。 | `xlate_pkg` |
| `MemCls`、`RespKind`、`RetryReason`、`EvKind`、`MemClient` | §5.9 のコメントに列挙した値をそのまま enum にしたもの。 | `core_types` |
| `PtwKey` | `{vpn: logic<27>, regime: {V0, V1, HLV}}` (§5.10、§M.8.1)。 | `xlate_pkg` |
| `TlbFill`、`TlbInv` | `ptw` から `tlb` への install と、retire 時の無効化 `{kind, va, asid, all_va, all_asid}` (§M.7、§C.2.5 の `XlateFlush` と同形)。 | `xlate_pkg` |
| `BarSeq` | `ld_barrier` op の通し番号 (`logic<ROB_IDX_W+2>`、巡回)。Kill と dispatch snapshot が運ぶ (§L.10)。 | `core_types` |
| `Target`、`AmoClass` | PMA 領域の種類 `{DRAM, ROM, IO}` と、許す atomic の範囲 `{NONE, LRSC, FULL}` (§5.11、§S.2)。 | `pma_pkg` |
| `FillId` | fill の帰属 ID。M1-M2 は adapter の世代 `gen_q` (§M.2.5)、M3 からは `{idx, gen}` (§M.6.4)。LQ 側から見た型は変わらない (§5.9)。幅は `FILL_ID_W = 4`。 | `core_types` |
| `UOP_W`、`BruOp`、`SysOp`、`SysUop`、`LdUop`、`StUop`、`AmoOp`/`AmoUop`、`sys_csr()`/`sys_uimm()` | FU 固有の op 符号 (`DecOp.uop`、7 bit)。ALU/MUL/DIV は `alu_pkg::AluOp` を `uop[5:0]` に、FP は `fpu_pkg::FpuOp` を、BRU は `BruOp` を `uop[3:0]` に、SYS は `SysUop {all_asid, all_va, pad, op: SysOp}` を入れる。LOAD/STORE/ATOMIC は `LdUop`/`StUop`/`AmoUop` (f3 は RISC-V の幅の欄)。SYS の即値は `{uimm, csr}` を `imm[16:12]`、`imm[11:0]` に詰め、`sys_csr`/`sys_uimm` で取り出す。 | `opclass_pkg` |
| `DecInfo`、`op_class()`、`fp_kind()`、`int_kind()` | `op_class` が読む decoder の事実と、FuKind の決定 (§5.5、§X.8.2) | `opclass_pkg` |
| `bru_port(b)` | b 番目の BRU を持つ exec ポート (= WB ポート) の番号。BRU で添字づけする配列 (`flush_ctrl` の resolve 候補、`ftq` の BRU 読出ポート) はこの順に並ぶ。`BRU_N = port_count(BRU)` | `core_types` |
| `MemOp`、`mem_op()` | LSU の内部で使う `{st, size, sgn, fp}`。`{fu, uop}` から `mem_op` で復号し、IQ や LQ/SQ の割り当てには載せない (§L.1) | `core_types` |

- 【決定】`FlPtr` は int と fp で 1 つの型とし、幅は `FL_IDX_W = idx_w(max(FREE_INT_N, FREE_FP_N))` とする。Kill と dispatch snapshot はクラスごとに別のフィールドで運ぶ (§5.4)。理由: リングの深さは 2 の冪でなくてよい (§5.2) ので、小さい側のリングは idx の上位が余るだけで済み、型を 1 つにできる。
- 【決定】`opclass_pkg` は M1b の時点では `FuKind`、`FuSet`、`fu_bit` だけを持ち、`src/core/common/` に置く。`Effect`、`Budget`、`FlushKind`、`op_class()` は decode と一緒に足す。理由: `core_cfg` の `PORT_FU` が `FuSet` を使うので、構成の運び手より先に存在しなければならないため。(M1b の結果: decode と一緒に `OpClass`、`Effect`、`Budget`、`FlushKind`、`op_class()` と、FU ごとの op 符号 (上の表) が入った。§4.2 の【決定】のとおり、op 符号の置き場所はここだけで、`fu_pkg` はレイテンシだけを持つ。)
- `XlateFlush`/`XfKind`/`SysPending` は M1b では `core_types` にある。`XlateFlush` は `TlbInv` (`xlate_pkg`) と同形なので、M2 で `tlb`/`ptw` を入れるときに `xlate_pkg` へ移してよい。

型の定義は、上の 2 つの表のほか、契約を定める節か所有モジュールの節にある。所在の索引:

| 型 | 定義する節 |
|---|---|
| `OpTag` | §5.2 |
| `Kill`、`Redirect` | §5.4 |
| `RedirKind` | §5.4 (定義は `core_types`、生成者 `flush_ctrl`、値の意味は §C.4) |
| `OpClass` | §5.5 |
| `ExTag`、`WbPacket` | §5.6 |
| `ExcRec` | §5.8 (`exc_pkg`) |
| `MemTag`、`MemReq`、`MemResp`、`MemEvent` | §5.9 |
| `XlateReq`、`XlateResp`、`PtwEvent` | §5.10 |
| `Pa`、`PmaAttr`、`PmaRegion` | §5.1、§5.11 (`pma_pkg`) |
| `RetireRec`、`IrqEvent` | §5.12 (`retire_pkg`) |
| `CfiKind`、`BlockPred`、`PdInfo`、`PredMeta`、`PredCkpt`、`FetchId`、`FetchBlk`、`XOp`、`PdRedirect` | §F.2 |
| `IcReq`、`IcKind`、`IcResp`、`IcEvKind`、`IcEvent` | §F.6 |
| `DecOp`、`ArchSrc`、`ArchDst` | §R.2 |
| `RenOut`、`RenCm`、`WalkLane` | §R.6、§R.3.4、§C.2.4 (定義は `core_types`) |
| `RobEnt`、`RobAlloc`、`DispSnap` | §C.1.1、§R.5.3 |
| `IqAlloc`、`IqGrant`、`IqRelease`、`LoadFence`、`Wake` | §R.5.3、§X.3、§L.10 (定義は `core_types`) |
| `FtqEnq`、`FtqFetch`、`FtqCommit`、`FtqRead`、`BpRecover`、`BpUpdate`、`PdWrite` | §F.2 (使い方は §F.3、§F.4) |
| `LqState`、`ParkWhy`、`FwdQuery`、`FwdPart`、`StaWrite`、`LqVerdict`、`MemReissue` | §L.1 |
| `LqCmWin`、`SqCmWin`、`MemObs` | §L.3 |
| `MshrEnt`、`MshrSt` | §M.6.4 |
| `TlbLookup`、`TlbEntry` | §M.7 |
| `XlateFlush`、`XfKind`、`SysPending` | §C.2.5 |
| `VuAlloc`、`VecSide`、`VuDone` | §V.3 |
| 既存パッケージの型 (`decoder` の `DecodedOp`、`alu_pkg::AluOp`、`fpu_pkg::FpuOp`、`vector_pkg::VecOp`、旧コアの `pipeline_pkg::CdbBus`) | 再利用モジュールの定義のまま |

### 5.2 op 識別子と単一の age helper

所有者: 型は `core_types`、helper は `tag_pkg`。識別子を割り当てるのは `dispatch`。

```veryl
struct OpTag {
    rob    : RobTag,                       // every op
    lq     : LqTag , lq_v: logic,          // loads
    sq     : SqTag , sq_v: logic,          // stores, store-class atomics
    ftq    : FtqTag, foff: logic<FOFF_W>,  // fetch block + halfword offset
    pdst   : PReg  , has_rd: logic,        // has_rd = 0 for x0 and no-dest ops
    ckpt   : logic<CKPT_W>, ckpt_v: logic, // checkpoint held by this op (M3)
}
// tag_pkg: W = 1 + index width, N = ring size
function older   ::<W: u32>       (a: input logic<W>, b: input logic<W>) -> logic; // a strictly older than b
function older_eq::<W: u32>       (a: input logic<W>, b: input logic<W>) -> logic;
function next    ::<W: u32, N: u32>(t: input logic<W>) -> logic<W>;            // wraps at N, toggles wrap bit
// older(a, b) = (a.wrap == b.wrap) ? (a.idx < b.idx) : (a.idx > b.idx)
```

不変条件:

- 年齢の比較はすべて `older`/`older_eq` で行う。`idx - head` を計算するコードを書かない。kill の消費者に ROB head を配らない。所有者はレビュアで、grep で検査する。
- `older` が正しいのは、2 つのタグがどちらも同じリングの窓の中で生きているときだけ。リングの深さは 2 の冪でなくてよい。`in_window` は assertion 専用とする。
- タグは一意ではない。部分 kill がリングの tail を巻き戻すと、次の割り当てでまったく同じ `{wrap, idx}` が得られる。pdst も同様に、free list の head が巻き戻ると直ちに再配布される。再利用を安全にするのは §5.4 の kill の完全性だけであり、wrap bit では staleness は防げない。
- op の識別子は op と一緒に運ぶ。生きた状態 (ROB head、IQ head、ポートを駆動している者) から読み直さない。例外は次の 2 群だけで、どちらも識別子ではなく許可であり、このほかに例外を足すときはここに登録する。
  - ROB が出す oldest token `{valid, tag: RobTag}` (§5.12)。消費者は自分が運んでいるタグとの等値比較にだけ使う。
  - 取り消せない操作の started latch と、それを立てるタグ無しの `o_started` パルス (`fu_sys`、`io_unit`、`atomic_unit`、`sq` の D ビット経路、M5 の `vu_adapter`、§5.13.1)。パルスはタグを運ばず「いま token を持つ op」に帰属する。これが正しいのは、パルスを出せるのが token と等しいタグを持つ op の受理 edge だけだからである。checker `chk_oldest` が、パルスのサイクルに token が有効でそのタグが発生源の op のタグと等しいことと、`commit.head_started_q` が各 unit の latch の OR に等しいことを検査する (M1b では `chk_commit` が「パルスのサイクルに token が有効」だけを検査する。`chk_oldest` は unit の started latch が揃う M2 で入れる、§C.10)。
- 木の中の比較は段ごとに配列を持つ generate で書き、`older(older(..), ..)` のような同一関数の入れ子呼び出しはしない (§3.7)。
- 【決定】`core_types` はタグ全体の幅 (wrap + index) を定数 `ROB_TAG_W`、`LQ_TAG_W`、`SQ_TAG_W`、`FTQ_TAG_W`、`FL_TAG_W` (= `*_IDX_W + 1`) として出し、age helper の `W` にはこれを渡す。理由: Veryl の generic 引数には単純な識別子かリテラルしか書けず、`ROB_IDX_W + 1` のような式を渡せないため。

### 5.3 段間ハンドシェイク規約

所有者: 各段境界の送り側と受け側。部品は `lane_queue` と `stage_reg`。

- R1. valid/ready で受け渡す。転送は `valid && ready` のサイクルに起こる。`valid` は `ready` に組合せで依存してはならない。受理されるまで、送り側は `valid` とデータを保持する。
- R2. `ready` は受け側の登録済み状態 (自分の占有数、credit) だけから作る。下流の `ready` からの組合せ経路は作らない。理由: 段の間に組合せの逆向き経路が無ければ、comb の settle が 1 パスで済む (simulator の速度)。また段の挿入がキューを挟むだけで済む。
- R3. group ハンドシェイク: 1 つの group の lane は lane 0 から連続して valid である (`valid[l]` ならば `valid[l-1]`)。受理されるときは、全 lane が一緒に転送される。
- R4. 部分受理を許すのは dispatch の入口だけ。dispatch は、登録済みの credit (ROB, IQ, LQ, SQ, pdst, VU) から受理数 `take` を計算し、lane `0..take-1` を受け取る。残りの lane は `lane_queue` に残る。
- R5. 汎用部品:

```veryl
module lane_queue #(param T: type, param W_IN: u32, param W_OUT: u32, param DEPTH: u32) (
    i_valid: input  logic [W_IN] , i_data: input T [W_IN],
    o_ready: output logic        ,              // registered: free >= W_IN
    o_valid: output logic [W_OUT], o_data: output T [W_OUT],
    i_take : input  logic<idx_w(W_OUT + 1)>,    // consumer takes lanes 0..i_take-1
    i_flush: input  logic        ,              // empties the queue; drops this cycle's input group and take
);
module stage_reg::<CFG: core_cfg> #(param T: type) ( // back-end pipeline register with built-in kill
    i_valid: input logic, i_data: input T, i_tag: input RobTag, i_kill: input Kill,
    o_valid: output logic, o_data: output T,
);  // o_valid_next = i_valid && !killed(i_kill, i_tag); data captured only when i_valid
```

- 【決定】`lane_queue` では flush がすべてに優先する。flush の edge では、そのサイクルの入力 group と take をどちらも捨てて空にする。理由: flush するのは kill を受けた段だけで、その入力と出力はどちらも kill 済みの op なので、受理や取り出しを数える必要が無い。
- 【決定】`lane_queue` の `DEPTH` は 2 の冪でなくてよい。リングの index は 1 回の減算で巻き戻す (1 サイクルに進む量は `DEPTH` を超えない)。理由: `RQ_N = 2×FETCH_W` のような深さを 2 の冪に丸めずに使えるようにするため。
- 【決定】`stage_reg` は op の `RobTag` を別ポート `i_tag` で受ける。理由: `T` は不透明な型パラメータで、`stage_reg` からはタグの位置が分からないため。
- 【決定】`stage_reg` は stall を持たず、毎サイクル進む。データは `i_valid` のサイクルにだけ捕捉する。理由: back-end の段は背圧を持たない (待たせる必要がある経路は `lane_queue` か WB 予約で表す)。無効なサイクルのデータは誰も読まないので、書き込みは有効な op に限ってよい。
- `stage_reg` が kill を確かめるのは捕捉の edge だけである。kill のサイクルに `o_data` に居る op は次段の入力であり、次段が同じ kill を捕捉時に適用する。

- R6. 段の挿入とは、`lane_queue` か `stage_reg` を 1 つ挟み、その経路のレイテンシ定数 (FU なら `fu_pkg`、memory pipe なら §5.9 の `RESP_LAT`) を 1 増やすことである。それ以外の変更が必要になったら、その設計は契約違反である。

### 5.4 kill/flush プロトコルと回復

所有者: kill を生成するのは `flush_ctrl`。回復の実体は `rename` (RAT) と各リングの所有者が持つ。

```veryl
struct Kill {                       // registered one-cycle pulse, at most one per cycle
    valid   : logic,
    full    : logic,                // 1: every in-flight op dies (keep ignored)
    keep    : RobTag,               // partial: youngest SURVIVING op
    lq_tail : LqTag, sq_tail: SqTag,// partial: rewind targets, from rob's dispatch snapshot of keep
    fl_int  : FlPtr,                // partial: free-list head of the INT class, same snapshot
    fl_fp   : FlPtr,                // partial: free-list head of the FP class, same snapshot
    bar_seq : BarSeq,               // partial: ld_barrier allocation count, same snapshot (section L.10)
    ftq_tail: FtqTag,               // partial: next of the branch's FtqTag (carried by BrResolve)
    ckpt_v  : logic, ckpt: logic<CKPT_W>,
}
struct Redirect {                   // to the front end
    valid: logic, pc: logic<64>, ftq_keep: FtqTag,
    foff : logic<FOFF_W>,           // halfword offset of the redirecting op in its block
    taken: logic,                   // resolved direction of that op (history/RAS repair, FTQ outcome)
    kind : RedirKind,               // produced by flush_ctrl, values in section C.4
}
enum RedirKind: logic<3> { BR, BR_CM, TRAP, IRQ, XRET, SERIAL, REPLAY }
function killed (k: input Kill, t: input RobTag) -> logic { return k.valid && (k.full || older(k.keep, t)); }
```

タイミング規則:

- T1. kill は 1 サイクルに最大 1 つ。full が partial に優先する。同じサイクルに resolve した BRU の中では、最古のものが勝つ (木で選ぶ)。採用されなかった resolve は捨ててよい。commit の backstop (T8) が拾うので安全である。別の kill の直後のサイクルには部分 kill を採用しない (`!kill_q.valid`)。そのサイクルの resolve は直前の kill で既に死んでいる可能性があり、捨てても T8 が拾う。
- 【決定】`Kill` は free list の head を、クラスごとの配列 `fl_head[2]` ではなく 2 つのフィールド `fl_int`/`fl_fp` で運ぶ。理由: Veryl は struct の中に unpacked 配列を置けないため。
- 【決定】`RedirKind` は `core_types` に `Redirect` と並べて定義し、生成するのは `flush_ctrl` である (値の意味は §C.4)。理由: `Redirect` のフィールドの型であり、モジュール間で共有する型は型パッケージに置くため。`RedirKind` は少なくとも `BR` (BRU の resolve による部分 kill)、`BR_CM` (commit 時の検査 T8 による full kill) と、その他の原因 (例外、割込み、xRET、replay、flush を伴う retire) を区別する。front end は `BR`/`BR_CM` と `foff`/`taken` を使って history、RAS、FTQ の outcome を正確に修復する (§F)。【決定】(MD、§D.4) `RedirKind` に Debug Mode への入場を表す `DEBUG` を足す (8 値で `logic<3>` に収まる)。dret は `XRET` を使う。front end から見ると TRAP と同じ「branch の結末を運ばない full kill」である。【M4 で決定】`DEBUG` は 8 番目の値で `logic<3>` が埋まる。`flush_ctrl` と front end (kind を見るのは `ftq` と `chk_ftq` の `BR_CM` の比較だけ) は変更なしで DEBUG を TRAP と同じに扱う (§D.4 の M4-2)。
- T2. kill のサイクルには、タグを持つどの構造にも割り当てを行わない (`dispatch` を抑止する)。
- T3. kill のサイクルにも issue、execute、完了は続いてよい。ただし、すべての段レジスタは、その edge で捕捉する op に `killed()` を適用する。kill のサイクルに完了した op は kill に負ける。
- T4. 部分 kill は commit と同じサイクルに共存できる (keep より古い op は影響を受けない)。full kill のサイクルには commit を抑止する。
- T5. リングはエントリごとの比較ではなく snapshot で巻き戻す。ROB の tail は `next(keep)`、LQ/SQ/FTQ の tail、free list の head、`lq` の barrier 割り当て数 `bar_seq` (§L.10) は Kill が運ぶ値にする。full kill では ROB/LQ/SQ を空にし、free list の head を全非アーキ pdst の解放位置に戻し、`RAT := arch RAT` とする。SQ には commit 前の store しか入らない (commit 済みの store は `sb` にある) ので、full kill で SQ は空になる。
- T6. dispatch snapshot `{lq_tail, sq_tail, fl_int, fl_fp, bar_seq}` は、`rob` が ROB index ごとの副配列として持つ。`dispatch` が割り当て時に書き込み、`flush_ctrl` が resolve のサイクルに keep の index で読む。【決定】理由: branch の payload を太らせずに済み、サイズ (`ROB_N`) を参照するのが `rob` だけで済む (P2)。
- T7. kill の完全性 (最重要の不変条件): kill の edge までに、すべての構造は `killed(k, tag)` が選ぶ op をすべて捨てている。その edge で捕捉中の op も含む。ROB の完了ポートはフィルタではない (エントリの valid は確認するが、世代は確認しない)。
- T8. commit の backstop: すべての control op の resolve 結果 (mispredict, resolved next PC) を ROB に記録する。commit 時に `mispredict && !recovered` であれば、その op を retire したうえで full kill をかける (§5.12 の RETIRE_FLUSH)。早期 kill は最適化にすぎず、正しさはそれに依存しない。部分 kill を発行したときは、keep に該当する ROB エントリの `recovered` を立てる。予測値の上書きはしない。
- T9. walk 中に届いた部分 kill と、別の kill の直後のサイクルの部分 kill は捨てる (T8 が拾う)。【決定】(M3、U23) walk の途中や kill の直後に、より古い kill を受け入れて終点を動かすことはしない。測定: 受け入れる実験パッチ (`rob` は walk 中の部分 kill で終点を keep まで延ばし、checkpoint の restore なら walk を打ち切る) の W2 の 5.15 boot (checkpoint を lane ごとに持つ M3 準備の pool で測った) は 15,652,015 サイクルで、捨てる形 (15,657,140) より 0.03 % 速いだけだった (受け入れ 1,059 回、1 回あたり約 5 サイクル、BR_CM は 1,002 回から 0 回)。checkpoint pool があると walk 中に捨てる resolve はほぼ消え (W2 318 回、W4 133 回)、残るのは kill の直後に捨てる分 (W2 811 回、W4 3,544 回) で、W4 でも上限の見積もりは約 18k サイクル (0.14 %) である。理由: 利得 0.03-0.14 % に対し、「walk 中と kill の直後には部分 kill が来ない」という前提を外すと、`rob` に walk の続行と打ち切りという新しい経路が要る。最初の実装でも、殺す数を古い tail から数えて RAT の重複を起こした (boot の 298,652 サイクル目に `chk_rename` bit 0)。

消費者 (網羅。新しく状態を持つモジュールを追加したときは、ここにも追加する):

| 消費者 | kill への応答 |
|---|---|
| `ftq`, `ifu`, `extract`, `decode`, rename 前の `lane_queue` | `kill.valid` で全 flush する (rename 前の op はすべて keep より若い)。`ftq` は、partial なら `ftq_tail` まで、full なら commit 済みの位置まで巻き戻す (詳細は §F)。`bpu` の history/RAS は生き残った FTQ エントリから復元する。 |
| `rename` | full なら arch RAT をコピー。partial なら、`ckpt_v` の場合は restore、そうでなければ ROB の `{rd_arch, cls, old_pdst}` を tail 側から keep の手前まで WALK_W 個ずつ戻す。walk 中は rename を止める。 |
| `free_list` | head を自分のクラスの `fl_int`/`fl_fp` に戻す。占有数は `tail - head` から求め、別のカウンタは持たない。 |
| `dispatch` | kill のサイクルには割り当てない。入口の `lane_queue` は flush する。 |
| `iq` と issue 段のレジスタ | `killed()` でエントリを落とす。ready/busy ビットは kill では触らない (rename 時の割り当てでクリアする)。 |
| すべての FU の段レジスタ、反復 FU の shell、WB 保持バッファ | `stage_reg` の規則に従う。反復 FU は、FSM を abort したうえで、同じサイクルの `o_valid` をマスクする (§5.6)。 |
| `wb_resv` | 消費者ではない。kill された op の予約枠は空のまま使われずに終わる。 |
| `lq`, `sq` | tail を巻き戻す。miss 待ちの load も一緒に消える。`lq` は barrier の割り当て数 `bar_seq` も巻き戻す (§L.10)。 |
| `mem_pipe` の各段、ポート要求 | `killed()` で落とす。応答が kill 済みのタグ宛てなら、要求者が捨てる。要求を保持するもの (adapter の slot、`ptw` の要求キュー、`io_unit`、`atomic_unit`) は、いずれも `MemTag.rob` に `killed()` を適用する (§5.9)。adapter の slot は fill の開始前に限り取り消せる。front end の client (IFU) は、どの kill でも flush する。 |
| `ptw` の要求キュー | owner の RobTag が `killed()` なら要求を落とす。walk 自体は続けてよい。TLB への install は epoch 規則 (§5.10) に従う。 |
| `rob` | tail を `next(keep)` にする (full なら空にする)。 |
| `rob.exc_q` (最古の例外 1 本、§5.8) | 記録した op が `killed()` なら消す。 |
| `commit` | `sys_pending`、`vec_pending`、`head_started_q` を、その op が `killed()` なら消す (`head_started_q` が消えるのは、その op 自身の trap か retire による full kill だけである、§5.13.1)。retire の条件にも `!killed(kill, tag[l])` を含める (§5.12 C1)。 |
| `flush_ctrl` の resolve フィルタ | 登録済みの resolve 候補のうち `killed()` のものを捨てる。 |
| `exec_port` の wake 遅延線 | `killed()` で落とす。 |
| `fu_blocking_shell` | latch したタグが `killed()` なら FSM を abort し、保持中の結果を捨てる (§5.6 F2)。 |
| `vector_unit` 内部の dispatch FIFO (M5、VM1 の後) | `killed()` で落とす。VU の実行部は head でしか動かないので、消費者ではない。 |
| checkpoint pool | keep より若い op の checkpoint と、restore に使った checkpoint を解放する。full kill ではすべて解放する (§R.3.5)。 |
| 非消費者 | arch RAT, `sb`, CSR, commit 済みの LR reservation, started latch を立てた操作 (`io_unit`/`atomic_unit`/`sq` の D ビット経路/VU。最古の op なので、自分の retire と trap 以外の kill には選ばれない、§5.13.1)。 |

回復インタフェースと M1 の範囲:

- `rename` は `restore(ckpt)` と `walk(to: keep)` を 1 つの kill 入力の背後に隠す。
- 【決定】M1 は部分 kill と walk だけで回復を出荷する (`NUM_CKPT=0`)。理由: kill を全面 flush だけにすると、部分 kill の消費経路 (再利用 index のバグ類の主戦場) が M3 まで一度も動かず、checker にも検査対象が無い。checkpoint pool は M3 で追加する (§3.3)。
- 【決定】タグの再利用の安全性は kill の完全性 (kill-before-reuse、T7) で保証する。完了時の世代照合 (tag-validated completion) は設計論理に入れない。理由: 世代ビットをすべての packet に載せる代わりに、kill の消費を `stage_reg` と `i_kill` ポートの lint (§5.15) で構造的に担保し、違反は観測専用の checker で検出する。
- 【決定】kill の判定は age 比較で行う。branch mask は使わない。理由: walk に fallback した branch や、full kill を起こす全原因 (例外、割込み、replay、直列化) には、どのみち age 比較が必要になる。旧コアの CP の壁はいずれも直列リデュースであり、kill の比較ではなかった。mask を再検討するのは、CP の分解で kill の比較が名指しされたときだけ。

### 5.5 OpClass レコード

所有者: `decode` (純関数 `opclass_pkg::op_class(DecodedOp, fetch_fault)`)。消費者: `dispatch`, `iq`, `lq`/`sq`, `commit` (1 つの commit group 関数, §5.12)。

```veryl
struct OpClass {
    fu        : FuKind,   // NONE, ALU, BRU, MUL, DIV, FMA, FMISC, FDIV, SYS, LOAD, STORE, ATOMIC, VEC
                          // FDIV also covers fround/froundnx (blocking shell)
    nonspec   : logic,    // issue only with the oldest token (section 5.12)
    drain     : logic,    // retire waits for sb.ordering_empty (includes the atomic_unit queue, MP7)
    flush     : FlushKind,// NONE, NEXT_PC, XRET: retire ends the group and full-kills younger ops
    alone     : logic,    // retires only as the sole member of its commit group
    ld_barrier: logic,    // loads younger than this op do not issue until it retires (section L.10)
    csr_wr    : logic,    // csr_op == RW || rs1/uimm != 0
    effect    : Effect,   // FFLAGS, FS_DIRTY, VS_DIRTY, VXSAT, VCFG, VSTART (bitset)
    reads_frm : logic,    // dynamic rounding mode read at execute
    budget    : Budget,   // INT_RD, FP_RD, LQ, SQ, VQ, CKPT, PAIR_RD (rename/dispatch resources)
}
```

`fu == NONE` の op は、dispatch で ROB エントリを完了済みとして割り当て、例外を持つ場合はその例外を載せる (dispatch 時完了)。IQ のエントリも FU も使わない。

| op の分類 | fu | nonspec | drain | flush | alone | 備考 |
|---|---|---|---|---|---|---|
| 整数/FP の演算 | ALU/BRU/MUL/DIV/FMA/FMISC/FDIV | 0 | 0 | NONE | 0 | FP は fflags を lane 間で OR し、FS を dirty にする。 |
| cacheable な load/store | LOAD/STORE | 0 | 0 | NONE | 0 | store は §3.2 の予算 (retire は MEM_W 個まで、line は PUSH_W 本まで) に従う。 |
| IO の load (翻訳後に付く遅延属性、`io_ordered=1`) | LOAD | 1 | 1 | NONE | 1 | §5.14。alone は commit が `alone_eff` として合成する (§C.2.2)。 |
| NC の load (翻訳後に付く遅延属性、`io_ordered=0`) | LOAD | 1 | 1 | NONE | 0 | M1-M2 は IO と同じく head でだけ発行する (§5.14)。`alone_eff` は `io_ordered` だけから作るので、group は切らない (§C.2.2)。 |
| IO store (遅延属性) | STORE | 1 | 1 | NONE | 1 | 書き込みの受理を待ってから retire する (§5.14)。 |
| AMO/LR/SC, amocas | ATOMIC | 1 | 0 | NONE | 1 | `ld_barrier` = aq ビット。drain=0 なのは、`atomic_unit` 自身が開始前に `ordering_empty` を待つため (§L)。実行は D8 の方式 B (§L L.11)。待ち行列方式は M4 まで既存のまま (D5)。【決定】(M2、U24) amocas.q は 1 つの op、1 つの ROB エントリ、1 つの retire record (rd と rd2) とする。宛先は rd だけを rename し、rd+1 は `atomic_unit` が commit 済みの物理レジスタに in place で書く (`WbPacket.pair`、§5.6)。`budget.PAIR_RD` は使わない。理由: crack は ROB エントリが 2 つになって golden の 1 record と合わず、commit に融合の特例が要る。rename した 2 宛先 (`PAIR_RD`) は RAT の書込ポートを 1 本足す。in place はどちらも要らず、ACT4 の Zacas 5 本が W2/W4 で hash 一致した。 |
| CSR (`csr_wr=1`) | SYS | 1 | 0 | NEXT_PC | 1 | 下の【決定】を参照。 |
| CSR の読み出しのみ (`csr_wr=0`) | SYS | 1 | 0 | NONE | 1 | CSR ファイルには書かない。 |
| SFENCE.VMA, SINVAL.VMA, HFENCE.*, HINVAL.* | SYS | 1 | 1 | NEXT_PC | 1 | オペランドは SYS FU が PRF から読む。 |
| SFENCE.W.INVAL, SFENCE.INVAL.IR | NONE | 0 | 1 | NEXT_PC | 1 | |
| FENCE, FENCE.TSO | NONE | 0 | 1 | NONE | 1 | `ld_barrier=1` |
| FENCE.I | NONE | 0 | 1 | NEXT_PC | 1 | retire 時に icache を invalidate する (§5.12 C3)。 |
| MRET/SRET | NONE | 0 | 0 | XRET | 1 | 飛び先は retire 時に CSR から読む。 |
| ECALL/EBREAK、decode 不正、fetch fault | NONE (例外付き) | - | - | (trap) | - | lane 0 でのみ trap する。 |
| WFI, PAUSE, Zawrs, rd=x0 の hint | NONE | 0 | 0 | NONE | 0 | WFI は合法なら NOP (D2)。U-mode と TW=1 の S-mode では decode で不正命令にする (§C.8)。【MI 手順 2 で改訂】M 未満で mstatus.TW = 1 か、V=1 で hstatus.VTW = 1 の WRS.NTO は SYS (nonspec、alone) にし、`fu_sys` が oldest で LR の reservation が有効なら待ちを即座に打ち切って不正命令 (TW) か仮想命令 (VTW) にする (`WbPacket.exc`、rob の例外の源に SYS の port を足した)。reservation が無ければ NOP で retire する。 |
| cbo.clean, cbo.flush, cbo.inval | STORE | 0 | 0 | NONE | 0 | mem_pipe で翻訳と権限検査 (Zicbom) を行い、fault しうる。プラットフォームは完全に coherent なので cache への要求は出さず (§M)、retire は no-op。所有者 §L。【MS で撤回 (2026-11-19、ユーザ決定): AXI の先に coherence の外の観測者 (DRAM を直接読むデバッガ) がいるので「完全に coherent」は成り立たない。実装の設計案は §MS】【MS で実装 (2026-11-20): cbo.clean/flush/inval は ROB の head で `io_unit` が実行し、どれも flush (すべての cache から line を消し、その line の書き込みが DRAM に届いてから完了) として retire する。§MS の CBO の節】uop は `uop[4]=1`、`uop[2]=0` (`core_types::mem_op` の `MemOp.cmo`)。 |
| cbo.zero | STORE | 0 | 0 | NONE | 0 | line 全体に 0 を書く store として `sb` を通る (常に allocate する)。所有者 §L。uop は `uop[4]=1`、`uop[2]=1` (`MemOp.zero`)。 |
| VEC (M5) | VEC | 1 | 0 | vector store の全形式で NEXT_PC | 1 | すべての VEC op が `effect` に VSTART を持つ (§V)。 |

決定事項:

- 【決定】CSR への書き込み (`csr_wr=1`) と xRET は、すべて retire 後に flush する。理由: これで、合法性や翻訳に影響するアーキ状態はすべて flush を伴う retire でしか変わらないことになる。frm/satp ごとの特例も、翻訳 barrier の CSR リストも不要になる (§5.10)。白リスト化による緩和は、M3 の sweep で CSR 書き込みの flush コストが 1 % を超えた場合に限って検討する。
- 【決定】特権・状態に依存する合法性検査 (TVM, TSR, FS/VS=Off, 仮想命令, HLV の特権, U-mode の SFENCE/SINVAL, MRET/SRET の特権, counteren, menvcfg/senvcfg の CBIE/CBCFE/CBZE による CBO の有効化 (§C.8), CSR の存在・特権・読み出し専用への書き込み) は、すべて decode で、commit 済みの CSR 状態に対して評価する。不正な op は `NONE` に例外を付けた op にする。理由: 上の flush 規則により、decode が見る状態はその op の commit 時の状態と常に等しい。その結果、commit 時の trap 述語 (旧コアでは head だけで評価していたため、slot 1 を通れば検査を逃れた) が構造的に不要になる。
- 【決定】fetch fault の op は、fetch から decode への境界で class ビットを捨て、`NONE` に例外を付けた op にする。理由: 旧コアでは、fault した op が古い命令ビットのまま VU や LSU に送られる経路が推定された。decode 不正 (不正な OP-V を含む) も `NONE` になるので、完了元を持たずに head で wedge する事態は構造的に起こらない。
- 【決定】`csr_wr` は decode で作り、op と一緒に運ぶ。CSR ファイルへの書き込み、satp/frm の副作用、counter の増分抑止は、すべて `retire && csr_wr` を条件とする。読み出しでも trap する検査 (TVM の satp アクセス、VS の H-CSR アクセス) は `csr_wr` に依存させない。
- 【決定】arch_regs の shadow は持たない。SFENCE/HFENCE のオペランドは SYS FU が通常の issue と同じく PRF から読む。amocas の追加オペランド (比較値の rd、amocas.q の rd+1 と rs2+1) は、`atomic_unit` が開始時に arch RAT と PRF から自分で読む (§L.11)。IQ の source 数は増やさない。boot の pass 判定 (x3) は retire ポートから再構成する。
- 不変条件: op ごとの直列化に関する規則を決めてよいのは、`op_class` (decode 時に決まる分) と、`lq`/`sq` が付ける遅延属性 (IO/NC) だけ。rename、dispatch、commit の中に別のリストを書かない。

### 5.6 FU 契約

所有者: 各 `fu_*`。レイテンシの唯一の出所は `fu_pkg`。

```veryl
struct ExTag { rob: RobTag, pdst: PReg, has_rd: logic }        // echoed unchanged
struct WbPacket {
    valid : logic, tag: ExTag, data: logic<64>,
    exc   : exc_pkg::ExcRec,                                     // section 5.8
    fflags: logic<5>,
    br    : BrResolve,                                           // BRU only: mispredict, taken, next_pc, ftq tag
    pair  : logic,                                               // amocas.q's rd+1 (atomic_unit only): writes the PRF and wakes, completes nothing
}
// FU ports (uniform):
//   i_valid, i_op (FU-specific enum), i_tag: ExTag, i_src [N_SRC], i_imm/i_pc/i_rm (only where needed)
//   i_kill : Kill
//   o_ready: registered state only; constant 1 when PIPELINED
//   o_wb   : WbPacket; i_wb_grant: {valid, off} (blocking FUs only: cycles until the granted WB slot)
```

レイテンシの定義: 受理サイクル A とは、`i_valid && o_ready` が成立するサイクルを言う。入力はサイクル A に提示される。`LATENCY = L` の FU は、サイクル A+L に登録済みの `o_wb` を出す。この結果に依存する op は、bypass を通して早ければサイクル A+L に FU に受理されうる (L=1 なら back-to-back)。

不変条件:

- F1. `PIPELINED=1` の FU は stall しない。`o_ready=1` は定数であり、`LATENCY` は正確な値である。各段は `stage_reg` で作り、kill を適用する。
- F2. `PIPELINED=0` (blocking) の FU は、受理時に `{tag, ...}` を自分で latch する。占有中と結果保持中は `o_ready=0` にする。`killed()` で FSM を abort し、同じサイクルの leaf の `o_valid` をマスクする。結果は、出力バッファで `i_wb_grant` が指す WB サイクルまで保持する。`i_wb_grant` はパルスではなく `{valid, off}` (WB slot までのサイクル数) である。blocking FU は `fu_blocking_shell` (§X) の中に leaf を置いて作り、`fu_div` と `fu_fdiv` (fdiv/fsqrt に加え fround/froundnx を含む、FuKind FDIV) がこれを共有する。完了は latch したタグに帰属させ、そのとき提示されている op とは比較しない。公表する `LATENCY` は最小値であり、スケジューラは WB の grant をもって wakeup する。再利用する反復 leaf (`int_divider`, `fp_divider*`, `fp_sqrt*`) の `o_busy` は、受理サイクルと `o_valid` サイクルに low になる。そのため shell は leaf の `o_busy` に頼らず、自分で占有状態 (受理から WB grant まで) を持つ。旧コアが別々に持っていた `started`/`done`/`owner` の 3 つのレジスタは、この占有状態 1 つに置き換わる。
- F3. `o_wb.tag` は `i_tag` をそのままコピーしたものである。FU は live な入力から tag を作らない。
- F4. IQ のエントリを解放するのは、FU が受理したときである。blocking FU には登録済みの `o_ready=1` を見てからしか issue しないので、issue すれば必ず受理される。
- F5. 例外と fflags は packet の中で運ぶ。packet の外に sideband は置かない。
- 【決定】(M2、U24) `pair=1` の packet は PRF に書き、wakeup と bypass に出るが、ROB エントリを完了させない。これを出すのは `atomic_unit` が amocas.q の rd+1 を書くときだけで、その op の完了は直後の rd の packet 1 つである (1 op に完了 packet は 1 つ)。理由: in place の rd+1 を、ROB の単一完了と `chk_rob` の二重完了検査を崩さずに通すため。
- F6. `fu_sys` が select されるのは oldest token を持つ op だけである (IQ の select 条件)。`fu_sys` 自身は受理を拒まない (`o_ready` は定数 1。select と受理の間に token を失った op も完了させる、§X.8.3)。CSR の読み出しは live な CSR ファイルから行う。これは「op が最古であり、CSR への書き込みはすべて retire と flush を伴う」ことによって正しい。新しい値、`csr_wr`、SFENCE のオペランドは `commit` が持つ 1 本の `sys_pending` レジスタに渡し、CSR ファイルへの書き込みは retire 時に行う。
- F7. FU が受理した op は必ず完了させる。FU が書いてよいのは packet のフィールドだけである。
- F8. FU 内部の段数と `fu_pkg` の定数が一致すること。【決定】(M1b) elaborate 時には検査せず、FU ごとの unit test が「受理 A から `o_wb` までちょうど `LAT_<FU>` サイクル」を検査する。理由: FU の段は `stage_reg` の列や再利用 leaf の内部にあり、段数を elaborate 時の定数として取り出せない。`IC_RESP_LAT` と `ITLB_LAT` (§F.2) も同じ扱いである。
- 【決定】スカラの FMA は、M2 では fp_fma の `STAGE3=0` で使う。理由: `STAGE3=1` は rm を 2 つのサイクルで読む (`fp_fma.veryl:211,321`) ので、tag の shift register だけでは毎サイクル投入できない。`STAGE3` を使うかどうかは M3 に送っていた (U25)。
- 【決定】(M3、U25) スカラの FMA は `STAGE3` を使わない (`STAGE3=0` のまま)。`fp_fma` 単体の synth で、`STAGE3=0` の最長経路は 9.59 ns (入力 FF → `s1_sum_mag_q`)、`STAGE3=1` は 9.43 ns (`s1_sum_mag_q` → 結果、正規化と丸め) だった。1 段目を切っても 2 段目が同じ長さで残り、利得は 0.16 ns しかない。core 全体の synth は dynamic range select に対応しておらず走らないので、この段が core の CP を律速するかは判定できていない。
- 【決定】`fpu_wrap` は VU 専用として凍結する。スカラの FP FU は leaf から組み立てる。

### 5.7 writeback、wakeup、bypass の方針

所有者: `wb_resv` (予約)、`exec_port`/`mem_pipe` (packet の生成)、`busy_table` (ready/done)。

【決定】深さ規則 2 の具体化として、次の混成方式を採る。

| WB の種別 | 対象 | 規則 |
|---|---|---|
| RESERVED | 各実行ポートの pipelined FU | スケジューラは issue 時に `LATENCY` から WB サイクルを予約する。構造上、1 ポート 1 サイクルに結果は 1 つしか出ず、調停は無い。 |
| HOLE_FILL | ポートに付く可変レイテンシの FU (DIV, FDIV)。memory port 0 の WB に付く `io_unit`, `atomic_unit`, VU の scalar 結果 | 保持中の結果は、登録済みの予約表の中で最も早い空きサイクルを予約する。スケジューラはそれを見て、衝突する issue を控える。grant を出すのは offset が `WAKE_LEAD` 以上のサイクルだけである (依存 op の wakeup を間に合わせるため、§X)。待ち時間の上限は `ISS_TO_ACC` + そのポートの最大 `LATENCY`。grant は登録済み状態から計算するので、同じサイクルの issue に組合せで戻る経路は無い。 |
| LOAD | memory pipe ごとの専用 WB | load hit と LQ からの再 issue は、pipe 自身の固定レイテンシで予約する。ALU とは競合しない。 |

- WB packet は宛先クラス (`pdst.cls`) を運ぶ。各 WB ポートは、そのクラスの PRF に書く。旧コアの `cdb_dest_is_fp` のような、優先順位をなぞる mux (`heliodor_core.veryl:5164`) は作らない。
- `busy_table` の `prf_ready` はスケジュール上の wakeup であり、IQ だけが使う。`prf_done` は値が PRF にあるか、bypass で確実に届くことを示すビットで、bypass の窓の外で値を読む消費者が見る。【決定】`prf_done` は最初の消費者 (M5 の VU の scalar オペランド) ができたときに作る。M1 の `busy_table` は `prf_ready` だけを持つ。理由: 読まれない状態は DEAD scaffolding である (§5.15)。
- memory port は、固定の wake lead と WB の claim offset を公表する。`iq` は `i_load_fence` (未 retire の ld_barrier op より若い load の発行を止める。より古い load は止めない、§L.10) と `i_port_hold[p]` (ポート p への select を止める、MP3 の予約など) を入力に持つ (§L、§X)。
- M1 では投機的な load-hit wakeup を行わない。load の結果に依存する op は、HIT 応答を受けたサイクルに起こす (応答の前に予定で起こすことはしない。§5.9、§L.2)。IQ エントリの解放条件は 1 本の信号 `iq_release` に集約し、M1 では FU 受理と同義とする。投機 wakeup を導入するときは、この信号の定義と cancel 入力の追加だけで済むよう、§X の IQ 設計で保証する。投機 wakeup を導入するかどうかは M3 に送っていた (U26)。
- 【決定】(M3、U26) 投機 wakeup は入れず、dcache の V 段の判定から 1 サイクル早い非投機の wake を出す (`087a7d1`)。memory pipe は、dcache が V で HIT と判定した load (`o_vhit[p]`、§M.6.2) と、全 byte を forward で覆った load の consumer を V = R − 1 で起こす。これは WB の WAKE_LEAD 前で、exec ポートの wake と同じタイミングなので、consumer は WB サイクルに受理されて bypass を読む。V の HIT は R にそのまま登録される判定なので、V で起こした load は必ず R で値を返し、cancel の経路は要らない (`iq_release` の定義も変わらない)。それ以外の load (V で決まらないもの、line 跨ぎの lo の pass、`has_rd=0`) は従来どおり R で起こす。R の pass の wake か hole-fill の wake がそのサイクルの wake lane を使うときは、V の wake が譲って R で起こす (段の詳細は §L.2)。理由: latency sweep で load-use の感度が大きかった。load の wake を R から 1 サイクル遅らせる実験 (`lat_p1`) と、この方式で V に早める実験 (`lat_m1`) で、5.15 boot は W2 +2.01 % / −3.21 %、W4 は早めて −2.88 %、coremark は W2 +4.2 % / −4.5 %、W4 +4.5 % / −3.5 % だった。投機 wakeup は cancel の経路と IQ への再挿入を要するが、この方式は cancel なしで同じ 1 サイクルを取る (実験パッチは 29 行)。採用後の 5.15 boot (GL-B) は W2 14,871,928 → 14,398,090 (−3.19 %)、W4 12,108,086 → 11,763,601 (−2.85 %)。V で起こした pass は event `MemPipePerf.ewake` (`mp.ewake`) で数え、5.15 boot で W2 1.77M (HIT 1.76M と全 forward 0.12M の合計の約 94 %)、W4 は mp0 1.12M、mp1 0.76M。
- bypass の深さは、公表された `LATENCY` と、PRF の書き込みから読み出しまでの距離から導く (§X)。

WB ポート表:

| ポート | cfg_w2 の生産者 | int 書込 | fp 書込 | cfg_w4 (【決定】M3、U20) |
|---|---|---|---|---|
| wb0 (実行ポート p0) | ALU, BRU, MUL, SYS; DIV (HOLE_FILL) | ✓ | | p0: ALU, BRU |
| wb1 (実行ポート p1) | ALU, FMA, FMISC; FDIV (HOLE_FILL) | ✓ | ✓ | p1: ALU, BRU |
| wb2..wb5 | (無し) | | | p2: ALU, MUL / p3: ALU, SYS; DIV (HOLE_FILL) / p4: FMA, FMISC (int と fp) / p5: FMA; FDIV (HOLE_FILL) (fp) |
| wbm0 (memory pipe 0) | load; io_unit, atomic_unit (HOLE_FILL) | ✓ | ✓ | 同じ |
| wbm1 (memory pipe 1) | (無し) | | | load |
| 合計 | 3 本 (int 3W, fp 2W) | | | 8 本 (int 7W, fp 4W) |

FU とポートの対応は config パッケージの FU トポロジ表 (`PORT_FU: FuSet [ISSUE_W]`、`PORT_IQ`、`N_IQ`、`MEM_IQ`、`IQ_N[]`、`IQ_NSRC[]`、§3.6) で表す。構成によって変わるのはこの表だけである。cfg_w4 は上の表のまま確定した (M3、U20。測定は §X.2)。

### 5.8 例外の報告経路

所有者: 例外を検出したモジュールが `ExcRec` を作る。trap を取るのは `trap_unit`。

```veryl
struct ExcRec { valid: logic, cause: logic<6>, tval: logic<64>, gpa: logic<62>, gva: logic, implicit: logic, ... } // gpa = GPA >> 2 (htval/mtval2)
// implicit: a guest-page fault of an implicit VS-stage PTE access (htinst/mtinst get the pseudoinstruction, M5)
```

- 例外 record は op と一緒に、その op の完了まで運ぶ。`rob` はエントリごとに ExcRec を持たず、最古の例外 1 つだけを 1 本のレジスタ `exc_q` に保持する (§C)。発生源は、fetch、decode (合法性)、memory pipe (翻訳、PMP、PMA、misaligned) の 3 つ。完了経路で例外を運ぶのは dispatch (fetch と decode の例外を持つ `NONE` op) と memory pipe の WB ポート (index ≥ ISSUE_W) だけで、exec ポートの packet の `exc` は常に 0 である (§X.8.2、§C.1.2)。
- 1 つの op に複数の cause が該当しうる場所 (fetch、memory pipe) では、`exc_pkg::exc_prio` という 1 つの関数で合流させる。この関数は特権仕様の同期例外の優先順位表 (guest page fault の位置を含む) を実装する。【決定】(M1b) fetch と decode の合流点では `exc_prio` を使わず、fetch fault を持つ op はその record をそのまま使い、decoder の出力を捨てる。理由: 命令の取得の fault は、その命令の decode で決まるどの例外 (不正命令、ECALL、EBREAK、仮想命令) よりも優先順位が高い。
- trap は lane 0 の op だけが起こす。lane i>0 の op が例外を持つ場合、その直前で group を切る。その op は次のサイクルに lane 0 になってから trap する。
- `trap_unit` が cause、tval、htval、GVA、委譲を計算するときは、運ばれてきたフィールドだけを使う。live な MMU 出力は読まない。
- 同期例外の epc はその op の pc とする。割込みの epc は、`commit` が保持する commit 済みの next PC (`arch_next_pc_q`) とする。fetch のポインタは使わない。
- trap した op はアーキ状態に書かない (RAT、PRF の対、CSR、store、reservation のいずれにも)。例外は 1 つだけ文書化しておく: ベクトルの precise fault は vstart と、部分的な VRF への書き込みを残す (M5)。
- 【決定】(MD、§D.4、§D.6) 同期の Debug Mode 入場 (ebreak と trigger) もこの経路で運ぶ。`ExcRec` に `dm` (trap ではなく Debug Mode に入る)、`trig` (発生源が trigger で、tval は運ばれた値を使う)、`trig_hit: logic<4>` (一致した trigger の mask) を足す。trigger の一致は `exc_prio` の中で特権仕様の位置 (execute は最上位、load/store は不正命令と同じ群) に入る。【M4 で決定】フィールドは `gva` の後ろに `dm`、`trig`、`trig_hit: logic<TRIG_MAX>` (`exc_pkg::TRIG_MAX = 4`) の順に置く (§D.4 の M4-4)。`exc_prio` は 1 つの関数としては実装されておらず、`ifu`、`decode`、`mem_pipe` の m1 の 3 本の固定の優先 chain (扱う cause は互いに素) がそれにあたる。trigger は `extract` (execute) と `mem_pipe` の m1 (load/store) の chain の最初の枝に入れる (§D.4 の M4-5)。

### 5.9 メモリポート契約

所有者: CPU 側の型と応答は `dcache_port_adapter` (M1-M2) と、M3 で再構築する dcache の CPU 側。要求者の調停は `mem_port_arb`。drain は `sb`。

```veryl
struct MemTag {
    client: MemClient,           // LQ, SQ, PTW_D, PTW_I, AD, ATOMIC, IO, IFU, VU
    id    : logic<MEMID_W>,      // e.g. LqTag, zero-extended; MEMID_W = max(LQ_TAG_W, SQ_TAG_W, FTQ_TAG_W)
    rob_v : logic,               // rob names the owner op (back-end clients)
    rob   : RobTag,              // owner op, valid when rob_v; every holder applies killed()
}
struct MemReq {
    tag  : MemTag, cls: MemCls, pa: Pa,
    mask : logic<16>,              // bytes within ONE line, up to 2 adjacent dwords
    wdata: logic<128>, attr: pma_pkg::PmaAttr,
}
// MemCls: LOAD, LOAD_EXCL (AMO/LR read with ownership), UNC_READ, PTW_READ, STORE_WT, STORE_EXCL, CMO
struct MemResp {                   // exactly RESP_LAT cycles after accept, one per accepted request
    valid: logic, tag: MemTag,
    kind : RespKind,               // HIT, MISS, RETRY, EXCL_PASS, EXCL_FAIL, PENDING
    data : logic<128>, fill_id: FillId, reason: RetryReason, // FILL_BUSY, INV_RACE, PREEMPTED, WB_BLOCKED, BANK_CONFLICT
}
struct MemEvent {                  // broadcast, all ports
    valid: logic, fill_id: FillId, line: logic<50>, crit: logic<3>,
    kind : EvKind,                 // FILL_START, FILL_CRIT, FILL_DONE, FILL_ABORT, UNC_DONE, WT_DONE
    data : logic<64>,
}
```

不変条件:

- MP1. 要求は valid/ready で 1 回だけ受理される。受理された要求には、ちょうど `RESP_LAT` サイクル後に、応答がちょうど 1 つ返る。`RESP_LAT` はポートが公表する定数であり、load-hit のレイテンシはここから導く。【決定】(M1b、U8) `RESP_LAT = 2`。理由: adapter は受理サイクル A に Stage-A の折り返し読み (`i_addr_r`) を出し、V = A+1 に `i_addr`/`i_ren_folded` で判定し、判定を登録して A+2 に応答を出す (§M.2.3)。応答は登録済みで、要求者へ戻る組合せ経路は無い。
- MP2. 応答の帰属はタグで決める。fill の帰属は `fill_id` と line で決め、そのとき誰がポートを駆動しているかでは決めない。MISS を受けた要求者は `fill_id` に park する。`FILL_CRIT` (要求した dword と一致する場合) か `FILL_DONE` を受けて再 issue し、`FILL_ABORT` を受けても再 issue する。UNC_READ と STORE_WT は `PENDING` を受け取る。その後の `UNC_DONE`/`WT_DONE` イベントとは、応答の `fill_id` で対応づける。同じサイクルの規則: 応答と同じサイクルに届いた MemEvent は、応答より後に来たものとして扱う (要求者は応答を処理した後の状態でそのイベントを評価する)。
- MP3. ポートの ready は登録済み状態から作る。port 0 を memory pipe 以外の要求者に渡すときは、`mem_port_arb` がサイクル t に登録済み状態から t+1 の m0 の slot を予約し、memory IQ はサイクル t に pipe 0 向けの select をしない (`i_port_hold[0]`)。予約した slot は token として m0 から m2 へ流れ、勝者は token が m2 に達したサイクル A に `MemReq` を出す。A が adapter の受理サイクルである。adapter には、A の 1 サイクル前 (A-1) に立つ登録済みの信号 `p0_resv_next` を与える。これは `mem_port_arb` の決定を token と一緒に m1 まで運んで作る信号で、`i_port_hold[0]` とは別物である。adapter は A-1 に fold 群 (Stage-A の折り返し読み、§M.2.1 と §1.6) をすべて RETRY させて B 位置を空け、A に nf 群 (fold できない要求) を受理する (§M.2.1)。memory pipe が段の途中で ready=0 に出会うことは無く、あるのは RETRY 応答だけである。
- MP4. `mem_port_arb` は飢餓を起こさない。要求者クラスごとの待ちの上限 B を、モジュールのヘッダに書く。
- MP5. misaligned の扱い: スカラの cacheable な load/store の misaligned は cause 4/6 を起こさず、ハードウェアが line 境界で分割する (line をまたぐ load は M1-M2 では oldest token を持つときだけ実行する。line をまたぐ store は SQ エントリの 2 つの半分として通常どおり実行する、§L.15)。misaligned の AMO/LR/SC はアクセス fault (cause 5/7)。vector の misaligned 要素は cause 4/6 (§V)。NC/IO の misaligned はアクセス fault (§5.14)。分割は LSU が line 境界で行う。1 要求の範囲は 1 line 内の、隣接する最大 2 dword までとする。2 つの半分は、どちらも翻訳と PMP/PMA 検査を済ませてからでないと、どちらも書き込まない。【決定】理由: 自然整列した 16 B 領域は 64 B line をまたがないので、Zama16b の原子性が保たれる。また hi dword を別線で送る仕組み (旧 `o_dmem_wdata_hi`、hi-strobe の漏れで 5f60630 を起こした) が不要になる。これに合わせて ACT4 の `MISALIGNED_MAX_ATOMICITY_GRANULE_SIZE` を 4096 から 64 に下げる (M2)。
- MP6. exclusive write (`STORE_EXCL`) は、試行したサイクルで PASS か FAIL に確定する。PASS は最終的なもの。owned な hit に余計なサイクルを足してはならない (競合する atomic の livelock を防ぐため)。
- MP7. store の drain は、専用の line 幅の書込ポート 1 本で行う。駆動するのは `sb` の head だけなので、構造上「駆動者 = 持ち主」が成り立つ。可視性の契約 (所有者 `sb`): drain が ack されたサイクル t の store は、t+1 より前に data array を snapshot したすべての load が forward の判定を終えるまで、forward 網から見え続ける。shadow の長さは、load pipe の snapshot から forward までの距離から導く。`sb` は `ordering_empty` と `resource_empty` を別々の出力として出す。待つ側 (FENCE, IO, atomic, VU) は `ordering_empty` を使い、これには `atomic_unit` の待ち行列も含める。M1b の段構成では forward の判定が配列の snapshot と同じサイクルにあるので `FWD_SKEW = SHADOW_LEN = 0` であり、shadow のハードウェアは無い (§L.5、§L.8)。【M4 で確認】RTL の `sb` は `o_ordering_empty = (cnt == 0)` の 1 本だけを出す。queued atomic が無く shadow も無い間は 2 つの述語が一致するので 1 本で正しい。ASQ を採るときに分ける (§5.13.1 の【M4 で確認】、U51)。
- MP8. 一貫性イベント (inv, inv2, evict) は、そのまま `lq` (CoRR) と `atomic_unit` (reservation と watch) に渡す。

能力表 (要求クラス × ポート):

| クラス | 要求者 | port 0 | port ≥1 | drain |
|---|---|---|---|---|
| LOAD (LQ からの再 issue を含む) | `mem_pipe` / `lq` | ✓ | ✓ | |
| UNC_READ | `io_unit` | ✓ | | |
| PTW_READ | D-`ptw`、I-`ptw` (I は M2 から、§M.5) | ✓ | | |
| LOAD_EXCL / STORE_EXCL | `atomic_unit` | ✓ | | |
| STORE_WT | `io_unit` (IO store) | ✓ | | |
| A/D 書き込み (AD) | I/D 両方の `ptw` の A/D 更新。M1-M3 は STORE_WT、M4 (済み) は owned RMW (LOAD_EXCL + STORE_EXCL) | ✓ | | |
| CMO | `io_unit` だけ: uncached な DRAM アクセスの前に、自 hart の line を clean する (§5.11 の M2 基本線) | ✓ | | |
| VU の要素アクセス (M5) | `vu_mem_adapter`。mem_pipe 0 の issue slot を使う client で、forwarding も load 整形も行わず、128 bit の生の応答を受ける | ✓ | | |
| vector store (M5) | `sb.i_vu_push` から `sb` に入る | | | ✓ |
| committed store の line | `sb` | | | ✓ |

- 【決定】D-PTW は port 0 のタグ付き client とする。理由: タグ付き応答によって、orphan walk 中に replay が i_addr を上書きし、load のデータが PTE として install された事故の類が構造的に消える。L2 直結にすると mem_ctrl に第 3 の slot クラスが要る。L2 直結への変更は、W4 の sweep で port 0 の占有率をクラス別に測り、PTW が上位 2 位以内に入った場合に限って評価すると決めていた (U27)。
- 【決定】(M3、U27) L2 直結は評価しない。W4 の 5.15 boot で port 0 を使ったのは、IQ からの発行 2.62M サイクル、再 issue 0.26M (LQ 208k、SQ 49k)、D-PTW の PTE 読み 105k の順で、PTW は 3 位だった。
- 【決定】A/D ビットの書き込みは AD クラスとして port 0 に出す。要求者は I/D 両方の walker。M1-M3 では STORE_WT、M4 からは owned RMW (LOAD_EXCL + STORE_EXCL) とする。7.1 は ADUE=1 で動くため、M4 で必要になる。M2 の実装: walker は自分の NP client の slot (`NP_PTW_D`/`NP_PTW_I`、§L.14) で、`MemTag.client = AD` の STORE_WT として書く。AD 専用の NP client は持たない。
- 【決定】(M4 手順 3、済み) A/D の更新は owned RMW にした。`ptw` は `ordering_empty` が成り立ってから leaf を `LOAD_EXCL` で読み (exclusive な read の MISS は `FILL_DONE` だけで起こす。`FILL_CRIT` は所有権ではない)、読んだ値を walk の値と A/D 以外のビットで比較して、一致すれば `STORE_EXCL` で PTE|A|D を書く。不一致か `EXCL_FAIL` なら walk を root からやり直す (`ad_redo`)。ただし stale な walk (epoch が進んだもの) はやり直さずに終える。`w_clean_q` は、読みから書き込みの slot まで `ordering_empty` が成り立ち、かつ PTE の line に対する coherence の inv と自 hart からの退出 (`i_coh_v`/`i_coh_line`) が無かったことを表し、落ちたら書き込みを出さない。slot での取り下げ: `ptw` は `i_mem_slot` を受け、窓が割れた STORE_EXCL を slot で取り下げて (`o_mem_av` を落とす。応答は来ない)、再び REQ に戻る。STORE_WT/WT_DONE の経路 (`WSt::WT`) は `ptw` から削除した。理由: STORE_WT の書き込みは、自 hart の SB の drain と他 hart の書き込みの間で古い PTE|A を上書きしうる。検証: directed test `test/coh/ad.S` (`test_*_smp_ad_2hart`、2 hart で同じ PTE の A/D を競合させる。変更前の RTL では失敗する)、`tb/test_ptw.veryl`。7.1 の boot は HW の A/D 更新を一度も通らない (Linux は A=D=1 の PTE を作る) ので、boot は検査にならず、この directed test が唯一の検査である。性能の持ち越し: exclusive な読みは dcache の line を最大 64 サイクル pin する (性能項目、M4 手順 4 以降で測る)。
- cbo.clean/flush/inval の命令はメモリ要求を出さない (§5.5。完全に coherent なプラットフォームでは no-op)。【MS で撤回 (2026-11-19、ユーザ決定): AXI の先に coherence の外の観測者 (DRAM を直接読むデバッガ) がいるので「完全に coherent」は成り立たない。実装の設計案は §MS】【MS で実装 (2026-11-20): cbo.clean/flush/inval は ROB の head で `io_unit` が実行し、どれも flush (すべての cache から line を消し、その line の書き込みが DRAM に届いてから完了) として retire する。§MS の CBO の節】cbo.zero は `sb` を通る store である。
- 【決定】M1-M2 では、再利用する単一 fill の dcache を `dcache_port_adapter` で包み、最終形の型を見せる。dcache を M1 から作り直す案は、M3 の 2 ポート化と同じ作業を 2 回することになるので採らない。adapter の規則 (保持 slot、判定表、HOLD と空の世代、`fill_id` の採番、kill による取り消し、論理ポートの調停) の正本は §M.2 である。要点: slot を取り消せるのは fill の開始前だけで、物理経路に入れなかった論理ポートは port 0 を含めて RETRY(BANK_CONFLICT) を受ける。勝者は予約が無い限り `MemTag.rob` の古い方なので、最古の load は衝突に負けない (§M.2.6)。
  - 保持 slot は 1 つで M1 の 1 エントリ MSHR を兼ねる。主ポートの駆動は要求の群で異なる (fold 群と nf 群、§M.2.1)。判定は `o_stall` だけからは作らず、E1 の latch 値と E3 の分解した項から作る (`o_miss_valid`/`o_miss_offset` は使わない)。判定表は §M.2.3、過渡的な stall での HOLD と空の世代は §M.2.4 にある。
- 【決定】dcache への変更は追加の出力だけとする (§4.4、export の一覧は §M.2.2)。
- 【決定】M3 の MSHR file は dcache の中に line 単位で置き、LQ は load ごとの待ち状態を `fill_id` をキーに持つ。M3 では fill_id が {MSHR index, 世代} に変わるが、LQ 側は変わらない。M3 が作るのは構造だけで、`MSHR_N` を 1 より大きくする条件は §2.5 の M4 行が定める。各イベントには、エントリ自身が latch した {line, dword} を載せ、ポート由来のフィールドは使わない。理由: live なポートの値を拾うと、イベントが別の要求の dword と組になる (§M.6.4)。

### 5.10 翻訳要求の契約

所有者: `tlb` (lookup)、`ptw` (walk と epoch)、`mem_pipe`/`ifu` (要求者)。

```veryl
struct XlateReq  { valid: logic, tag: MemTag, va: logic<64>, acc: AccKind, hlv: logic, hlvx: logic, // acc: LOAD, STORE, AMO, FETCH, CBO
                   nonspec: logic }   // D-bit update allowed: set only on an accept edge where the op holds the token (section 5.13.1)
struct XlateResp { valid: logic, tag: MemTag, hit: logic, pa: Pa, pma: pma_pkg::PmaAttr, exc: exc_pkg::ExcRec, // hit: resolved (always 1 from ptw)
                   need_d: logic }    // store/AMO hit a W=1, D=0 entry with ADUE=1: PA not final, retry with nonspec
struct PtwEvent  { valid: logic, key: PtwKey, fault: logic }  // key = {vpn, regime}; broadcast on every walk completion
```

- X1. 権限の文脈 (実効特権、SUM、MXR、MPRV、V、satp/vsatp/hgatp) は、lookup 時に CSR ファイルから読む。これが正しいのは、翻訳の文脈を変える操作がすべて flush を伴う retire であり (§5.5)、実行中の op はどれもその変更より若いからである。HLV/HLVX は op ごとの属性として運ぶ。
- X2. epoch: `ptw` は walk の開始時に文脈と epoch を latch する。epoch は full kill (と retire 時の TLB 無効化) のたびに増える。walk の完了時に epoch が一致していれば TLB に install する (実装は walk ごとの stale bit、§M.8.1) (fill は常に許す: kill された op のための翻訳であっても、正しい翻訳を cache することはアーキ上問題ない)。walk 要求は owner の RobTag を運ぶ (`MemTag.rob`)。walk の owner は、成功でも fault でも完全な XlateResp を受け取り、kill 済みのタグ宛てなら捨てる。fault を含むすべての walk の完了は `PtwEvent {valid, key (vpn, regime), fault}` を broadcast し、park している待ち手 (合流した要求者) は lookup をやり直す (§M)。同じサイクルの規則 (MP2 と同じ形): walk 要求が受理されたサイクル r から、その要求者が park を記録する edge までの間に届いた同じキーの `PtwEvent` は、park の後に来たものとして扱う。要求者 (`mem_pipe` の段レジスタ) は r 以降の event を自分のキーと比較して印を運び、印があれば park せずに READY として記録する。理由: m1 で合流した walk が m1 か m2 で完了すると、park の前に event が過ぎ去り、他に walk が無ければその load は永久に待つ。
- X3. TLB miss は非ブロッキングで扱う。miss した load は LQ で待つ。要求者が VA を再提示することに依存しない。
- X4. TLB の lookup は副作用を持たず、どのサイクルでも捨ててよい。walk を始める方法は、`ptw` の要求キューへの valid/ready 要求だけである。walk 要求を出せるのは、LQ/SQ に割り当て済みで (タグを持つ) まだ kill されていない op (LR も LQ に割り当てる、§L.3)、`ifu`、M5 からは VU の要素アクセス (`vu_mem_adapter`、VEC op の RobTag を owner とする、§V.4) だけである。要求者は、walk の間もポートや MMU の FSM 状態を保持しない。I 側では、walk を始めてよいのは最古の未 fetch block (f1 にあるもの) だけである。walk の重複排除 (同じ VPN と文脈への要求をまとめる) と要求キューの深さは §M で決める。
- X5. satp の shadow (旧コアの `satp_shadow` や偽の ifault 注入) は持たない。MMU は retire した瞬間の CSR 値を使う。
- 【決定】(M2 準備) `AccKind` に `CBO` を足す。cbo.clean/flush/inval は R または W の権限で翻訳し、D ビットを要求せず、fault は store 側 (cause 15/7) にする。理由: cbo.* の権限規則は load とも store とも違い (Zicbom)、`STORE` で翻訳すると R だけのページで誤って fault し、D=0 のページで不要な D の更新を起こす。
- 【決定】(M2 準備) `XlateResp.hit` は「翻訳が確定した」を意味し、`ptw` が返す応答では常に 1 である。fault も確定した翻訳であり、`exc` が運ぶ。理由: owner は walk の結果を必ず受け取るので (M.8.2)、miss を表す値を `ptw` の応答に持たせる必要が無く、要求者は TLB の lookup と同じ型で「確定したか」だけを見ればよい。

翻訳の文脈を変える CSR と命令の完全なリスト (どれも §5.5 の flush 規則で覆われる。白リスト化するときは、このリストが必要条件になる): `satp`, `vsatp`, `hgatp`, `mstatus` (MPRV, MPP, MPV, MXR, SUM, GVA), `sstatus` (SUM, MXR), `vsstatus` (SUM, MXR), `hstatus` (SPV, SPVP, HU, VTVM), `menvcfg`/`henvcfg`/`senvcfg` (PBMTE, ADUE, PMM), `mseccfg` (PMM), `pmpcfg0-15`, `pmpaddr0-63`。命令: SFENCE.VMA, SINVAL.VMA, SFENCE.W.INVAL, SFENCE.INVAL.IR, HFENCE.VVMA, HFENCE.GVMA, HINVAL.*, MRET, SRET、および trap の受付。

### 5.11 PMA とプラットフォームマップ

所有者: `pma_pkg` (型と関数)。領域表は SoC が持つ (`heliodor_soc_smp` のパラメータ)。

```veryl
struct PmaAttr {
    target: Target, backed: logic, cacheable: logic, coherent: logic, executable: logic,
    amo: AmoClass,          // NONE, LRSC, FULL
    idempotent: logic,      // speculative read allowed
    io_ordered: logic,      // strongly ordered, non-speculative
    misaligned_ok: logic, pte_ok: logic, cbo_ok: logic,
}
struct PmaRegion { base: Pa, mask: Pa, attr: PmaAttr }   // naturally aligned power-of-two regions
function pma_check (pa: input Pa, tbl: input PmaRegion [N]) -> PmaAttr; // mask compare per region, one-hot OR; no hit = hole
```

- PM1. 物理アドレスのデコードは、`pma_check` を通す 1 か所だけで行う。core の IFU/LSU/MMU も、SoC のデコードも同じ関数を使う。旧コアの 32 MiB 窓 (`PA[63:25]==39'h40`、10 か所)、tohost の窓 (7 か所)、PA[31] だけを見る SoC のデコード、MMU の PMA_FAULT による hole 判定は、すべてこれに置き換える。
- PM2. `pma_check` は、op ごと・ポートごとに翻訳の時点で 1 回だけ、`pmp_check` と並べて評価する。結果は LQ/SQ のエントリ (fetch の場合は fetch block) に格納し、消費者はすべてエントリのビットを読む (深さ規則 3)。
- PM3. Svpbmt との合成: NC は `cacheable=0, idempotent=1, io_ordered=0`、IO は `cacheable=0, idempotent=0, io_ordered=1` とする。PBMT は属性を厳しくする方向にしか変えられない。PTE の読み出しは PBMT を見ずに `pma_check(pte_pa)` で判定し、`pte_ok=0` ならアクセス fault とする。
- PM4. どの領域にも当たらない PA は hole であり、アクセス fault とする。PA は 56 bit 全体でデコードし、上位ビットを捨てたエイリアスを作らない。
- PM5. tohost は PMA にも core にも存在しない。検出は retire ポート (`mem_paddr == TOHOST_PA && wmask != 0`) で行う (D3)。
- PM6. DTS と ACT4 の `sail.json` の領域定義は、同じ表と照合するスクリプトでゲート上で検査する (§S.2 と検証計画 §2.2)。同じスクリプトが、表の全領域で `pte_ok` ならば `cacheable && coherent` であることも検査する (PTE は coherent な cache 経由でしか読み書きしないため)。
- PM7. mem_ctrl に line 要求か single-beat 要求かを伝えるのは、要求者の属性である。SoC のアドレスデコードではない。
- 【決定】(M2、U28) DRAM 内の Svpbmt NC/IO は、uncached 経路と mem_ctrl の single-beat DRAM 読み書きで実装し、自 hart の line は事前に clean する。line 取引か single beat かは、D と I の両方の slot で要求者の属性が決める (PM7)。`io_unit` は uncached アクセスの前に `CMO` 要求で自 hart の line を clean する。adapter はその `CMO` を B 位置に保持し、再利用 dcache の probe の仕組みを使った自己 recall (clean と invalidate) が終わるまで (line が配列にも WB buffer にも無くなるまで) 離さない (§M.2.1)。理由: 修正前の SoC は line か beat かを PA (`mc_dram = PA[31]`) で決めていたので、DRAM 内の uncached の D 読みは accept のサイクルの `o_hrdata` を取り込み、I slot は line に固定されていた。自 hart の dirty line を clean しないと、uncached の読みは古い DRAM を読む (ACT4 Svpbmt の 2 本の失敗)。旧コアは load と store で扱いが食い違っていたため (推定)、この領域は trace diff の対象外とする (D4)。残る穴だった M4 の分は、手順 7 で閉じた (次の【決定】)。
- 【決定】(M4 手順 7、U28 解決) `mem_ctrl` に入力 `i_hunc` (uncached の 1 beat で DRAM の番地。SoC が `!line && PA[31]` から作る。D と I の両 slot) と出力 `o_hhold` を足した。slot は accept して LOOKUP に置き、L2 directory が所有者を示すなら、既存の `lk_recall_req` で所有者を recall する。所有者が自 hart の場合も recall する (自 hart の I 側の uncached fetch が自 L1D の dirty line を見ない穴も同時に塞がる)。unowned になったら `ST_UNC` (3'd7) で、非 DRAM の single-beat と同じ bus の beat を読む。cadd、c2c、rfo は抑止し、要求者が去るか line が変わったら IDLE に戻る。hold 中の beat は SoC が bus の addr mux と ren から外す (recall の WB の write grant を legacy の外部読みで塞がないため)。V14 は `i_hunc = 0` に固定する。検証: `test/coh/unc.S` (`unc_n2.hex`)、`test_{w2,w4}_smp_unc_2hart` (G0。writer が cacheable で line を dirty にし、他 hart が Svpbmt NC の alias で読む。変更前の RTL は round 0 で失敗する)。メモリ系の変更なので N=4 boot (GB4) が要る。

### 5.12 commit group 規則と retire record

所有者: `commit` (group 関数と retire record)。`rob` は oldest token とエントリの読み出しを出す。

group 関数は lane `l` ごとに outcome を求める。outcome は `{WAIT, RETIRE, RETIRE_FLUSH(kind, pc), TRAP(exc), REPLAY(pc)}` のいずれか。

- C1. lane `l` が retire するのは、outcome が RETIRE か RETIRE_FLUSH で、より古い lane がすべて retire して group を閉じておらず (RETIRE_FLUSH と alone は group の最年少になる)、lane 0 以外では alone/例外/poison で group が切られず、store の予算と lockstep の上限を満たし、割込みを受け付けておらず、その op が kill されていないときである。式の正本は §C.2.2 の retire 式で、ここには書かない (`alone` は IO アクセスの遅延属性を `alone_eff` として合成したもの)。
- oldest token は登録済みの head 状態から計算する。より古い op が retire するのと同じサイクルに、次の op へ token を渡すことはしない (token の付与は retire の 1 サイクル後になる。時刻を読む op などが決定的になる)。
- C2. 連続する lane だけが retire する。TRAP、REPLAY、割込みは、group の先頭 (lane 0) の op に対してだけ作用する。1 サイクルに flush は最大 1 つ (RETIRE_FLUSH、TRAP、REPLAY、割込みのどれか 1 つ)。
- C3. retire は ack を意味し、すべての副作用を駆動する。具体的には、arch RAT の更新と旧 pdst の解放、LQ/SQ のポインタ前進、`sb` への push、CSR への書き込み (`sys_pending` 経由、lane 0 だけ)、fflags の OR、FS/VS の dirty 化、vset/vstart、reservation と watch の解除、FENCE.I による icache の invalidate、予測器の更新 (FTQ の commit ポインタ)、`arch_next_pc_q`、retire record、instret。どれも `retire[l]` だけを条件にし、「head が valid であること」を条件にしない。
- C4. control op を含め、すべての lane が retire しうる。lane ごとの next PC の検査 (T8) を、lane ごとに独立に行う。
- C5. store は、PA とデータを持ち、fault が無く (IO store はさらに WT_DONE を受けていて、§C.2.2)、`sb` に空きがあれば、どの lane でも retire できる (予算: 1 サイクルの store は MEM_W 個まで、push する line は `PUSH_W` 本まで。line をまたぐ store は 2 本を使う)。retire は単なるポインタの前進であり、commit は TLB を再駆動しないし、SB との merge の一致も待たない。
- C6. `drain=1` の op は、`sb.ordering_empty` が成立するまで WAIT とする。MP7 により `ordering_empty` は `atomic_unit` の待ち行列も含むので、store と atomic を区別する別の条件は持たない。
- C7. REPLAY (順序違反で poison された load) は、retire させず、record も出さずに、full kill してその op 自身の pc から refetch する (D5: commit 時の replay)。poison を判定するのは `lq` であり、REPLAY の発生源は `lq` だけである (D8: atomic の失敗は `atomic_unit` の内部で再試行し、commit には届かない)。
- C8. instret は `popcount(retire[l] && !trap)` (幅 `RETIRE_CNT_W`) とし、`csr.i_instret_cnt` に与える。minstret に書く CSR op は alone なので、そのサイクルの増分は書き込みで抑止される (現行の csr の意味論と同じ)。

retire record (`retire_pkg::RetireRec`、lane ごと)。record は retire の 1 サイクル後に登録して出す (§C):

| フィールド | 意味 |
|---|---|
| `valid` | この lane が retire したか、または同期例外の trap を起こした (trap record)。replay と kill された op は record を出さない。 |
| `order` (64) | 単調増加。trap record も 1 つ消費する。 |
| `pc`, `next_pc` | `next_pc` はアーキ上の次 PC。trap record では trap ベクタではなく 0 とする (飛び先は次の record の pc で分かる)。 |
| `insn` (32), `is_rvc` | 展開後の 32 bit 命令と、RVC かどうか。【決定】理由: ROB が持っているのは展開形であり、golden も同じ形を出す。fetch fault の record の insn は不定 (比較対象外)。 |
| `trap`, `cause`, `tval` | 同期例外。trap record は lane 0 にしか現れない。 |
| `priv`, `virt` | retire 時点のモード。 |
| `rd_kind` {NONE, INT, FP}, `rd_addr`, `rd_wdata` | trap では NONE。何も書かないときは 0。FP の値は NaN-boxing 後の 64 bit。 |
| `rd2_valid`, `rd2_wdata` | amocas.q が書くレジスタ対の 2 本目 (rd != x0 のとき)。値は `atomic_unit` の `o_rd2` で、op の retire まで保持される (§5.5 の U24)。 |

| `mem_size`, `mem_vaddr`, `mem_paddr`, `mem_io` | アクセスの先頭バイト。split アクセスでも `mem_paddr` は先頭側の PA だけ。 |
| `mem_rmask`, `mem_wmask`, `mem_rdata`, `mem_wdata` (+ `_hi`) | 値は右詰めで size バイト。AMO では rdata が旧値、wdata が新値。`_hi` は 16 B アクセスの上位側。 |
| `csr_valid`, `csr_addr`, `csr_wdata` | `csr_wr=1` のときだけ。CSR 書き込みポートに与えた値 (WARL 正規化の前)。 |
| `fflags` (5) | この op が立てた fflags。 |
| `vec_v`, `vrf_wcnt`, `vrf_hash`, `vtype`, `vl`, `vstart` | vector op の観測 (VRF に書いた要素数と、書いた内容のハッシュ、retire 後の vtype/vl/vstart)。M5 までは 0。D1 のパッチは v1 からこのフィールドを持つ。 |

割込み event (`IrqEvent`): `{valid, cause, epc, order}`。`order` は次の record の order であり、event 自体は order を消費しない。lane の record が無いサイクルにだけ出る。

- (MD、§D.4) Debug Mode への入場は割込みの受付と同じく record を出さず order を消費しない。Debug Mode 中の retire は record を出し、同じタイミングで登録済みの `o_retire_dm` に印を付ける。`RetireRec` は変えない (golden のパッチが逐語コピーしているため)。retire_mon、tracer、`MTIME_SRC=INSTRET` の tick、lockstep の比較は印の付いた record を数えない。
- lane の位置は比較対象ではない。trace diff は、record を order 順に直列化した列を比較する。golden の adapter は (偽 ifault の正規化などで) 別の lane に record を置いてもよい。
- 正規化規則と MASK 対象 (counter CSR の読み出し、旧コアの minstret、偽 ifault の窓、不正な RVC の tval、rd=x0 の load の `mem_rdata` (LQ はデータを持たないので再構成できない) など) は、tracer と golden adapter の両方の隣に書く (検証計画、D4)。

### 5.13 割込みの受付点

所有者: `commit` (受付の判定と oldest token の gate)、`trap_unit` (cause と epc)。

- I1. pending は csr の (mip & mie & 委譲 & 特権による有効化) を 1 サイクル登録した `irq_q` を使う。
- I2. flush-at-head: `take = irq_q.pending && !head_started_q && 許可 && !kill.valid` が成り立ち、かつ直前のサイクルに pending に影響するアーキ状態を変える retire が無いサイクルには、lane を 1 つも retire させない。`flush_ctrl` が full kill をかけ、`trap_unit` が `epc = arch_next_pc_q` で trap を取る。head の op はまだ retire していないので、ハンドラから戻った後に再実行される。`kill.valid` のサイクルと、アーキ状態を変える retire の次のサイクル (このとき `irq_q` は 1 サイクル古い) には take しない。そのような retire (CSR 書き込み、xRET、trap) はすべて full kill を伴い、その kill が古い `irq_q` のサイクルに重なるので、実装上は `!kill.valid` の項が両方を担う (§C.2.6)。pending に影響するアーキ状態を full kill 無しで変える retire を足すときは、この論拠を見直す。
- I3. 取り消せない操作を始めた op を中断しない。取り消せない操作とその開始点、開始後の手順の扱いは §5.13.1 が定める。開始した op が retire する (または自分の trap で終わる) まで `head_started_q=1` であり、その間割込みは待つ。
- I4. 割込みが pending かつ許可されている間は、oldest token を出さない。これで新たに取り消せない操作が始まることはなくなる。既に始まった操作は token ではなく自分の started latch で進むので (§5.13.1)、token を止めても止まらず、retire した時点で割込みが受け付けられる。したがって割込みは有界時間内に必ず受け付けられる。
- I5. oldest token: `nonspec_ok = oldest.valid && !(irq_q.pending && 許可) && !(retire_limit_en && order_q >= retire_limit) && !kill.valid`。

デバッグ入力の意味 (D2):

| 入力 | 意味 |
|---|---|
| `i_dbg_retire_limit_en`, `i_dbg_retire_limit` (64) | lane l は `order_q + l < limit` のときにだけ retire できる。`order_q == limit` の op は oldest token を受け取らないので、取り消せない操作を始めない。 |
| `i_dbg_irq_mask` | 1 のとき、割込みを受け付けない (pending は保持される)。 |
| `i_dbg_irq_allow` | 1 のとき、`i_dbg_retire_limit_en=1` かつ `order_q == limit` の境界に限って mask を無視して受け付ける。`limit_en=0` なら allow は効かない (式の正本は §C.2.6 の `irq_ok`)。 |

(MD、§D.4、§D.5) Debug Mode の入場は、この節の受付点をそのまま使う。haltreq、step の完了、icount の発火は割込みと同じ flush-at-head (`dm_take`、割込みより優先)、ebreak と trigger は例外と同じ lane 0 の outcome (DEBUG) で受け付ける。`dm_req` の間は oldest token を出さないので I3/I4 の論拠がそのまま成り立つ。retire limit は lockstep (上表)、step、icount の 3 つを合成した 1 項になる (正本は §D.5 と §C.2.2)。

replay の手順 (tb が行う): golden の (K, cause) ごとに、`limit=K, limit_en=1, mask=1, allow=1` を設定する。コアは order K-1 まで retire して境界で止まり、`irq_q.pending` が立っていれば受け付ける。tb は event の cause が golden の cause と一致することを assert する。一定サイクル以内に event が出なければ、「golden の割込みが自コアで pending でない」として失敗とする。

- WFI は合法なら NOP (D2。U-mode と TW=1 の S-mode では不正命令、§C.8)。lockstep で mtime を retire 数から進める tick は SoC が作る (§S.5、検証計画)。コアは `i_mtime` を読むだけである。

#### 5.13.1 取り消せない操作のライフサイクル

取り消せない操作とは、一度メモリやデバイスや CSR に届いたら、kill しても効果が戻らない操作である。所有者は各 unit (下表) と `commit` (`head_started_q`)。

| unit | 操作 | 開始点 (最初の要求が受理される edge) | 開始後に同じ op が繰り返す手順 |
|---|---|---|---|
| `fu_sys` | SYS の実行 (CSR の読み、`sys_pending` への書き込み) | FU の受理 | なし |
| `io_unit` | IO load の `UNC_READ`、IO store の `STORE_WT` | 要求を最初に adapter へ提示した edge (応答が RETRY(BANK_CONFLICT) でも、§L.13) | RETRY を受けた後の再要求 |
| `atomic_unit` | LR、AMO、SC、amocas の `LOAD_EXCL` と `STORE_EXCL` | 最初の `LOAD_EXCL` (SC は `STORE_EXCL`) を adapter へ提示した edge (応答が RETRY(BANK_CONFLICT) でも、§L.11) | MISS と FILL_DONE の後の再要求、RETRY の後の再要求、D8 の FAIL と watch による読み直し、`STORE_EXCL` |
| `mem_pipe` (m1) | D ビットを立てる `nonspec` walk (§L.16、§M.8.4)。atomic の分も store の pass として出す | `ptw` の要求キューが `nonspec=1` の要求を受理した edge (m1 で `o_started`。M2 の実装、当初の案では `sq`) | walk の完了後に STA を完了させる再 issue (TLB の引き直し)。M4 から walk の中の D の更新は `ptw` の owned RMW (`ordering_empty` の後に `LOAD_EXCL`、`STORE_EXCL`。EXCL_FAIL か leaf の A/D 以外の差で root から引き直す) で、これは開始後の walk の内部の手順である |
| `vu_adapter` (M5) | VU の実行 (要素アクセス、VRF 書き込み) | 最初の exec 許可 (`exec_q`、§V.3 VA2) | 要素ごとの要求 |

状態 (unit ごとに 1 組。開始できる op は最古の 1 つだけなので、エントリごとには持たない):

```
IDLE --(受理 edge で token.valid && token.tag == 自分の tag)--> STARTED --(自分の retire、または自分の trap による full kill)--> IDLE
  STARTED の間: started_q = 1、o_started パルスは受理 edge の 1 回だけ
```

規則:

- IR1 (実行許可の latch)。unit は開始点の受理 edge で `started_q` を立てる。開始後に同じ op が出す要求 (上表の右列) の資格は `started_q` だけで決め、その時点の token は見ない。`mem_port_arb` の HEAD クラスへの要求資格も「token のタグが自分と等しい、または `started_q`」である (§L.14)。理由: I4 により割込みが pending の間は token が止まるので、開始後の手順が token を要すると、割込み (I2 で `head_started_q` を待つ) と op (token を待つ) が互いを待ってデッドロックする。
- IR2 (`head_started_q`)。`commit.head_started_q` は各 unit の `o_started` パルスの OR で立ち、lane 0 の retire、trap、full kill で落ちる。各 unit の `started_q` と同じ事象で落ちるので、`head_started_q` は常に `started_q` の OR に等しい (checker `chk_oldest`)。`head_started_q` が立っている間、割込みは受け付けない (I2)。その op の進行は token を必要としない (IR1)。
- IR3 (窓が無いこと)。token は開始点の受理と同じサイクルに組合せで照合する。slot を要求した時点や、slot token が m0 にあった時点の token では照合しない。そのサイクルの token は `irq_take` と同じ登録済みの `irq_q` と `!kill.valid` から作るので (I5)、受理と `irq_take` は同じサイクルに両立しない。受理の次のサイクルからは `head_started_q=1` である。したがって「token を確かめた後、要求が届く前に割込みを受け付ける」窓は無い。受理の瞬間に token を失っていたら、unit は要求を出さず、その slot は空のまま終わる。
  - 【決定】(M1b) `fu_sys` では、この規則を「`o_started` を出すのは、受理サイクル A に token が有効で、そのタグが受理した op のタグに等しいときだけ」と狭めて実装する。A に token を失っていた SYS op (select と A の間に kill か割込みが見えた) も、`fu_sys` は拒まずに完了させるが、started にはならない。理由: SYS op の効果 (CSR への書き込みと翻訳の flush) は他の op と同じく retire 時に `commit` が行うので、started でない SYS op は普通の op と同じく kill でき、割込みも待たせない。
- IR4 (開始した op は kill されない)。不変条件 (所有者 `commit`、`flush_ctrl`。checker `chk_oldest`): `started_q` が立っている op は、自分の retire (RETIRE_FLUSH を含む) か自分の trap による full kill 以外では `killed()` に選ばれない。根拠: その op は最古なので、より古い分岐が無く、部分 kill の keep はその op 以上である。full kill の発生源のうち、割込みは `head_started_q` で止まり、REPLAY は poison された load にしか起きず (IO/NC の load は poison されない、§5.14)、他の op の RETIRE_FLUSH や trap は、より古い op が無いので起きない。
- IR5 (`nonspec` の walk)。`XlateReq.nonspec=1` を付けてよいのは、IR3 と同じ照合で token を持つ受理 edge か、`sq` の `started_q` が立った後の要求だけである。M2 の実装は前者だけを使う: walk の後の再 issue は TLB を引き直して D=1 のエントリに当たるので、`nonspec` の要求を再び出さない (§L.16)。`ptw` は `nonspec` の walk の PTE 書き込み (D ビット) を、owner が有効な間しか出さない。IR4 により owner は落ちないはずなので、owner を落とした `nonspec` walk が書き込みに達したら checker が flag を立てる。投機的な A ビットの書き込みはこの規則の外にある (§L.16)。

【M4 で確認】(M4 手順 6 のレビュー、master `bbfa026` の RTL と `phase15/m4-mshr` の `6eb785a` を見た):

- 表の網羅: RTL の started の発生源は `STARTED_N = 4` の `{mp_start, st_io, st_at, ep_start[SYS_P]}` で、表の `fu_sys`、`io_unit`、`atomic_unit`、`mem_pipe` の 4 行と一致する。M4 の手順 1-4 は started の発生源を足していない。M4 が足した取り消せない書き込みは 2 つあり、どちらも表の既存の行の内部の手順か、表の外 (投機的な A) に入る: (a) `ptw` の A/D の owned RMW (`eb67415`) の `STORE_EXCL` は、D の場合は `mem_pipe` の行の `nonspec` walk の中で起き、A だけの場合は IR5 の投機的な A の書き込みで、kill の後も walk が続いてよい (§5.4 の `ptw` の要求キューの行)。(b) mem_ctrl の `i_hunc` の recall (`7cb1bb4`) は `io_unit` の `UNC_READ` の応答を遅らせるだけで、新しい開始点ではない。所有者の L1 が dirty の line を書き戻す recall は mem_ctrl と dcache の coherence agent の間で完結し、所有者の hart の commit、token、Debug Mode に依らない。`MSHR_N = 2` (`6eb785a`、master に merge 済み) は MSHR の本数を変えるだけで、開始点も手順も変えない。
- `head_started_q` の有界性: 開始後の各手順が待つものは、M4 の後も token、他の op の retire、他 hart の commit のいずれも含まない。M4 で増えた待ちは、`ptw` の A/D が待つ `ordering_empty` (`sb` の drain は commit と独立に進み、started の op は head なので、その間に新しい store が `sb` に入ることは無い)、exclusive な読みの pin (最大 64 サイクル、§M.8.4)、`i_hunc` の recall (所有者の dcache の書き戻し) で、どれも有界である。EXCL_FAIL による walk の引き直しと AMO の FAIL の再試行は、他 hart との競合の下での前進が §L.12 の pin と backoff に依ることも M2 から変わらない。したがって D.4 の「入場は有界時間で起きる」は M4 の後も成り立つ。
- `ordering_empty` の意味: RTL の `sb.o_ordering_empty` は `cnt == 0` の 1 本で、§5.9 MP7 の `resource_empty` は別の出力として存在しない。queued atomic (ASQ) は M4 の手順 5 で採否が決まるまで実装されておらず、`SHADOW_LEN = 0` なので、今は「commit 済みの store がすべて可視で、atomic の待ち行列も空」と「`sb` が空」が一致し、1 本で正しい。読み手は `commit` (C6 の drain)、`atomic_unit`、`io_unit`、D と I の `ptw` の 5 つである。ASQ を採るなら、`ordering_empty` に待ち行列の空を AND し、`resource_empty` を別の出力に分け、上の 5 つの読み手はすべて `ordering_empty` のままにする (U51)。queued atomic は retire した後に動くので started latch は持たず、`head_started_q` にも入らず、この表に行を足さない (`sb` の drain と同じく commit と独立に進むので、入場を遅らせない)。

### 5.14 I/O と非冪等アクセスの規則

所有者: `io_unit` (実行)、`lq`/`sq` (属性と park)、`commit` (retire の条件)。

| 規則 | 内容 |
|---|---|
| 分類 | 翻訳時に `PmaAttr` を求め (§5.11)、LQ/SQ のエントリに格納する。それより前に、cacheable かどうかを推測で決めない。 |
| IO load の待機 | 翻訳までは投機的に進めてよい。その後は LQ に park し、cache にもバスにも要求を出さない。 |
| IO load の発行 | 発行できるのは、自分のタグが oldest token と等しく、`sb.ordering_empty`、`atomic_unit` が空、未完了の IO store が無い、のすべてが成り立つときだけ。割込みが pending なら token は出ないので、割込みは発行の前に受け付けられる。 |
| IO load の一回性 | 1 op につき要求は 1 つ (port 0 の UNC_READ、タグは LqTag)。応答は `io_unit` の 1 本の結果レジスタで捕捉し (IO アクセスは hart あたり同時に 1 つだけ)、WB は HOLE_FILL で行う。LQ のエントリは完了だけを記録する。受理された後は、flush も、forward の受け手になることも、poison も、replay もされない (I3)。 |
| IO store | non-posted。より古いすべての store が見えた (`ordering_empty`) 後に、`io_unit` が STORE_WT として 1 回だけ発行する。retire は WT_DONE を受けた後。受理された後に再提示しない。SB には入らない。 |
| 開始点と一回性の実装 (M2 準備) | `io_unit` は要求を最初に提示した edge で `started_q` を立て (§5.13.1)、op が retire するまで保持する。LQ/SQ が head の非 cacheable op を提示し続けても、保持中の op は 2 度実行しない。PENDING の後は再提示せず、再提示するのは RETRY だけである。adapter は UNC_READ と STORE_WT を PENDING で返し、書き込みが発火したか読みが grant されるまで保持し、その後に WT_DONE か UNC_DONE を出す (device から見たアクセスは 1 回)。 |
| forwarding | IO の store は forward の送り手にならず、IO の load は forward の受け手にならない。 |
| misaligned、AMO、LR/SC | NC/IO 領域に対しては、翻訳時にアクセス fault (load は cause 5、store/AMO は cause 7) とする。分割はしない。 |
| fetch | `executable=0` の領域からの fetch は、命令アクセス fault とする。 |
| NC の load | M1-M2 では IO と同じく head でだけ発行する。投機的な発行を許すかどうかは、boot と bench で NC load の発生数を測り、0 であれば head 発行のまま確定するとしていた (U29)。【決定】(M3、U29) head 発行のまま確定する。`io_unit` の load の数 (`io.load`。IO と NC を区別しない) は、5.15 boot で 0、6.6 と 7.1 の boot で 31、bench で 0 だった。NC load はこの 31 以下で、投機させて得るものが無い。 |
| VU の IO アクセス | 【決定】(M5、U30) fault にする: PMA が `cacheable=0` の要素は、`mem_pipe` 0 の m1 でアクセス fault (load は cause 5、store は cause 7) とする。理由: 20 本の V テストは W2 と W4 で fault 案のまま全部通った (IO 領域への要素アクセスは 0。1 つでもあれば trap して失敗する)。Linux の MMIO アクセス (`memcpy_toio` など) は scalar で、vector を使わない。7.1+V boot での確認は M5 のゲートで行う。 |

検証側の obligation: SoC のモニタが、IO 領域に対する hart ごとのデバイス読み書き enable を、retire record の `mem_io` と回数・アドレス順で照合する (検証計画)。boot ではデバイス読み出しの副作用が一度も起きないので、この規則は自己検査型の directed test で守る。

### 5.15 命名、モジュールヘッダ、コメント規約とレビューゲート

命名:

| 対象 | 規約 |
|---|---|
| モジュール | snake_case の概念名詞 (`rob`, `mem_pipe`)。旧コアは `v14_` prefix。 |
| ポート | `i_`/`o_` prefix。ハンドシェイクは `_valid`/`_ready`。 |
| 段 prefix | `p<n>_` (bpu), `f<n>_` (fetch), `x_` (extract), `d_` (decode), `rn_` (rename と dispatch。同じ段、§R), `is_` (select), `rr_` (register read), `ex<n>_` (execute), `m<n>_` (memory pipe), `wb_`, `cm_` (commit)。 |
| レジスタ | 出力が登録済みの変数は `_q`。 |
| 型、定数、関数 | 型は PascalCase、定数は UPPER_SNAKE、関数は snake_case。 |
| lane の添字 | lane は `l`、ポートは `p`、エントリは `e`。 |

モジュールヘッダの書式 (英語。MDOC で `///` ドキュメントコメントに変更し、`veryl doc` で文書化する):

```
/// <One-line responsibility>.
///
/// # Owns
///
/// - <invariant this module guarantees, as a checkable statement>
///
/// # Rationale
///
/// - <design-specific choice and why; omit if none>
pub module m (
    /// <timing contract of this port>
    i_x_valid: input logic,
    /// See i_x_valid.
    i_x      : input T    ,
)
```

ポートのタイミング契約は各ポート宣言の `///` に書く。複数ポートが同じ契約を共有する場合 (valid/data、kill と redirect) は先頭ポートに本文を置き、残りは "See i_x_valid." とする。モジュール全体にかかる契約は module コメントの `# Timing` に置く。`veryl doc` の出力先は設計文書の `doc/` と衝突するため、`Veryl.toml` の `[doc] path` で `target/doc` にしてある。

RTL 規約:

- 直列リデュースを書かない。N エントリにわたる compare-select、加算、カウント、mux を `acc = f(acc, x[i])` の形で書かず、`tree_pkg` の木や prefix の helper を使う。新しい木を作ったら、`tb/test_vmspre.veryl` の型で直列参照との等価性を検証する。【決定】理由: synth は argmin の鎖を再構成しない。また 64K cell を超えるモジュールでは再構成自体を止める。
- `break` を含むループを書かない。first-match は prefix で書く。
- one-hot mux は AND-OR で書き、優先順位の if 鎖では書かない。
- 頻繁に書き換える配列は、エントリごとに decode した 1 か所の書き込みにする。
- RTL の中に `$display`/`$assert` を置かない (cc backend は whole-comb ごと bail する)。観測はポート経由で行う。
- すべての valid bit を reset する。`if_reset` の else の後に文を書かない。
- 部分的にしか組み立てない struct 出力を作らない。
- DEAD scaffolding を置かない: const で守られた arm、値を読まれない計測用カウンタ、使われない予約状態はいずれも禁止。
- タグ型のレジスタを持つモジュールは、必ず `i_kill: Kill` ポートを持つ (grep で検査する)。
- `$readmemh` の対象は tb の中にだけ置く。

レビューゲート:

| ゲート | 内容 |
|---|---|
| cold-reader | プロジェクトに関わっていないレビュア (人、または本書とそのモジュールのソースだけを渡した新しい Claude セッション) が、ポートの意味とタイミング、モジュールが所有する不変条件、非標準的な選択の理由を説明できること。旧コアや経緯を読まなければ答えられない質問が出たら、それはヘッダの欠陥とみなす。モジュールを初めて取り込むマイルストーンで実施する。 |
| 発火カウンタ | 各機構 (RETRY の理由ごと、kill の種別ごと、予算による group 切断の理由ごと、forward の hit、walk、replay、HOLE_FILL の待ち) は `o_perf` に event wire を出し、tb で数える。どの機構も、少なくとも 1 つのゲートで 0 より大きくなければならない。どこでも 0 のままなら、未テスト (directed test を足す) か dead (消す) かのどちらかである。ビット一致の結果は「発火しなかった」と読む。 |
| invariant checker | `chk_*` モジュールは観測専用で、出力を設計論理に戻さない。sticky flag を `o_chk` に出し、tb はすべてのテストの終わりに 0 であることを確認する。最低限の項目: kill 後に kill 済みのタグが残っていないか、kill のサイクルに割り当てが無いか、二重 writeback、未割り当ての ROB エントリへの完了、RAT の重複マッピング、free list の漏れと重複、未知のタグへのメモリ応答。【M1a で決定】synth からの除外方法: `#[ifdef]` で外すか、モジュール別の面積から差し引くかを、spike で決める。 |
| lint 差分 | 新しいモジュールは警告 0。veryl を更新したら、警告を種類ごとに数えて差分を取る。新しく増えた種類はバグ報告として扱う。 |
| シミュレーション速度 | 各マイルストーンで `VERYL_AOT_C_DIAG=1` の whole-comb fallback が 0 であること、cy/s を記録すること。 |
| ブランチ実験 | 計測用の変種はブランチで行い、master に knob として残さない。 |

---

## §F フロントエンド

所有範囲: `bpu`, `ftq`, `ifu`, `extract`, `icache` の CPU 側と I read slot。加えて、fetch 側での `tlb`(I)/`ptw`(I) の使い方、FENCE.I、`flush_ctrl` が出す Redirect の消費。`decode` は受け渡し (§F.8) までを扱う。`decode` の中身 (OpClass と合法性) は §5.5 と §R、`tlb`/`ptw` の内部は §M、Redirect と Kill の生成は §C が持つ。

### F.1 構造と、選択を決めた測定値

```
 bpu --BlockPred--> ftq --entry--> ifu [f0 ITLB | f1 icache req | f2 resp] --FetchBlk--> extract [x0 | x1] --XOp[FETCH_W]--> decode[FETCH_W] --> rename (§R)
  ^                 ^ ^ ^            |  fetch buffer (FBQ)    |                            decode queue (DQ)  |
  | recover/update  | | +-- cm      +-- ptw(I) --- memory port 0 (NP)                                        |
  +-----------------+ +--- pc/pred read (BRU ports only)                   pd writeback / PdRedirect <--------+
```

| 旧コアでの測定 | 値 | この設計での帰結 |
|---|---|---|
| Block W 後の N=1 boot で front end が空だったサイクル | 19.5 % (`doc/phase14_frontend_deep_ooo_plan.md:2443`) | 供給は律速の一つ。幅だけ広げても供給が伴わなければ効かない (rename slot 1 の制限を外して 2-wide rename を +26 % 発火させても、boot は -0.21 %。`doc/phase14_frontend_deep_ooo_plan.md:2252` 以降)。 |
| W2b census: fetch-ahead FIFO が空だったサイクルの内訳 | 74 % が icache miss (容量)。run-ahead の不一致は 0.3 % (`heliodor_core.veryl:4110-4118`) | L1I 32 KiB を維持し、run-ahead の仕掛けを凝らさない。miss 処理の拡張 (prefetch、2 本目の fill) は M3 の測定で決める。 |
| FTQ の深さの価値 (`doc/cp_predictor_sram_plan.md:1993`) | 予測器を extract の位置で読むかぎり 0。per-dword producer では FTQ の平均深さ 0.026 | 予測器は FTQ の上流 (block ポインタ) で読む。そうすれば FTQ の深さが bpu の bubble と miss を隠す。 |
| clocked 予測器一式のコスト (`doc/cp_predictor_sram_plan.md:3456`) | coremark +14.8 % (うち 72 % が front end idle)、boot 約 +2 % | 予測器のレイテンシを公表し、run-ahead で隠れる位置に置く。 |
| cancel できない next-line prefetch | boot +1.31 % (悪化) | M1 は prefetch を持たない。 |
| Block W 以前の slot-1 喪失 | boot 2.93M サイクル (straddle と line 越え) | 固定 2 slot をやめ、block 内で一様な N lane にする。 |
| icache の 512-bit 読み | 256-bit の約 6 倍のシミュレーション時間 | `FETCH_BYTES ≤ 32` (icache 内部 block 幅) を構造制約にする。 |

設計原則:

- F-P1. 予測は block 単位で、FTQ の上流で行う。FTQ は block 記述子のリングであり、予測メタデータ、history/RAS の checkpoint、PC の唯一の保持者を兼ねる。
- F-P2. deliver, don't follow。bpu は自分の予測に沿って FTQ の鎖を作る。ただし extract は、消費するすべてのバイトを (ftq tag, `start_pc`) で名指しし、予測を実際の命令境界と照合する。producer の誤りは predecode redirect になるだけで、誤ったバイトの解釈や命令の飛ばしにはならない。producer は extract 側の資源 (キューの幾何、head+k) を一切仮定しない。
- F-P3. front end の redirect は 2 種類だけである。backend からの Redirect (§5.4) と、extract が出す PdRedirect。bpu 内部の override は bpu の外からは見えない。旧コアでは 6 種類の re-steer があり、優先順位が 10 か所で別々のメンバーシップで書かれていたが、これを置き換える。
- F-P4. front end は割込み、CSR 書き込み、satp を見ない。割込みは flush-at-head (§5.13) で、翻訳文脈の変化は flush を伴う retire (§5.5) で受け、どちらも front end ごと捨てて再開する。

### F.2 型と構成値

```veryl
// core_types::<CFG>, front-end part
const NH    : u32 = CFG::FETCH_BYTES / 2; // halfwords per fetch block
const GRAN_N: u32 = CFG::FETCH_BYTES / 4; // PMP granules (G=0) per block
enum CfiKind: logic<3> { NONE, BR, JAL, JAL_CALL, JALR, JALR_CALL, JALR_RET, JALR_RETCALL } // RAS hint table
struct BlockPred { exit_v: logic, exit_foff: logic<FOFF_W>, exit_kind: CfiKind, target: logic<64> }
struct PdInfo    { start: logic<NH>, cfi: CfiKind [NH] }  // predecode from the block's entry point
type   PredMeta = logic<CFG::PRED_META_W>;                // opaque outside bpu
type   PredCkpt = logic<CFG::PRED_CKPT_W>;                // opaque outside bpu: history + RAS at block start
struct FetchId {                                          // icache request ID, echoed unchanged
    ftq  : FtqTag, start_pc: logic<64>, pred: BlockPred,
    probe: logic,                                         // 0: no lookup, echo only (faulted block)
    exc  : exc_pkg::ExcRec, pmp_deny: logic<GRAN_N>,      // translation/PMA fault, per-granule PMP-X deny
}
struct FetchBlk { id: FetchId, data: logic<CFG::FETCH_BYTES * 8> }  // ifu -> extract
struct XOp {                                              // extract -> decode, one per lane
    ftq : FtqTag, foff: logic<FOFF_W>, pc: logic<64>,
    insn: logic<32>, cinsn: logic<16>, is_rvc: logic,     // insn: expanded form; cinsn: raw RVC parcel
    pred_taken: logic,                                    // this op is its block's predicted taken exit
    exc : exc_pkg::ExcRec,                                // fetch fault only (cause 1/12/20)
}
struct PdRedirect { valid: logic, ftq: FtqTag, foff: logic<FOFF_W>, taken: logic, pc: logic<64> }
// ftq <-> bpu, ftq <-> ifu/extract/commit/BRU ports (sections F.3, F.4)
struct FtqEnq    { start_pc: logic<64>, pred: BlockPred, meta: PredMeta, ckpt: PredCkpt }
struct BpRecover { valid, pc, start_pc, ckpt, meta, pd: PdInfo, foff, taken, apply }
struct BpUpdate  { valid, start_pc, meta, ckpt, pd: PdInfo, res: BlockPred, last: logic<FOFF_W>, mispred }
struct FtqFetch  { ftq: FtqTag, start_pc: logic<64>, pred: BlockPred }
struct PdWrite   { valid, ftq: FtqTag, pd: PdInfo, fix: logic, pred: BlockPred, last: logic<FOFF_W> }
struct FtqCommit { valid, ftq: FtqTag, foff: logic<FOFF_W> }   // youngest op retired this cycle
struct FtqRead   { base: logic<64>, pred: BlockPred }          // BRU read port result
```

- `CfiKind` の `*_CALL`/`*_RET`/`*_RETCALL` は、非特権仕様の JALR の RAS hint 表 (link = x1, x5) に従う。rd と rs1 がどちらも link で rd≠rs1 のときは pop してから push する。旧コアはこの場合を call としか扱っていなかった (`heliodor_core.veryl:4679-4682`)。RV64 には c.jal が無い (その符号は c.addiw)。
- 【決定】`PredMeta`/`PredCkpt` は、幅だけを構成値で決める不透明型とする。`bpu` は内部の struct 幅がそれに一致することを elaborate 時に検査する。理由: 予測器を差し替えても `ftq` と `core_types` の定義は変わらない (§2.2 M3)。
- 構成値 (§3.6 の `core_cfg`。所有モジュールだけが読む、P2): `FBQ_N` (`ifu` の fetch buffer、block 数)、`DQ_N` (`extract` の decode queue、op 数)、`PRED_META_W`, `PRED_CKPT_W`。予測器内部のサイズ `BP_BTB_N`, `BP_SLOTS`, `BP_RAS_N` (TAGE/iTTAGE の分は M3 で追加) は `core_cfg` に置かず、`bpu_pkg::<CFG>` に置いて `bpu` だけが読む (§3.6)。

| 定数 | 所有者 | cfg_w2 | cfg_w4 | 初期値の根拠 |
|---|---|---|---|---|
| `FBQ_N` | `ifu` | 4 | 4 | 旧 WORD FIFO は 8 dword = 64 B。1 block が 16/32 B なので 64/128 B に相当する。 |
| `DQ_N` | `extract` | 8 | 16 | 旧 fetch buffer は 8 records。4×FETCH_W とする。 |
| `BP_BTB_N` / `BP_SLOTS` (`bpu_pkg`) | `bpu` | 4096 / 2 | 4096 / 3 | blkpred は 4096 entry。8 B の dword で cond slot 2 個が kernel の 98.1 % を覆った (`blkpred.veryl:14-21`)。32 B の block では 1 個足す。`bpu_pkg` は `BP_SLOTS = FETCH_W/2 + 1` と導く。tag は 16 bit。 |
| `BP_RAS_N` (`bpu_pkg`) | `bpu` | 16 | 32 | 旧 ras は 16。`bpu_pkg` は `BP_RAS_N = 8×FETCH_W` と導く。 |
| `PRED_META_W` / `PRED_CKPT_W` | `bpu` (幅の検査) | 41 / 132 | 63 / 133 | 【決定】(M1b) `bpu_pkg` の layout から決まる幅。(Phase 16 P1) meta は `BpMeta {dir: DirMeta, btb: BtbMeta}` に、ckpt は `BpCkpt {hist, ras: RasCkpt}` に広げた (`DirMeta` は slot ごとに `{pv, prov, pctr, pu, alt, free[DIR_N]}`、hist は `HIST_W` = 64 bit)。M1b の時点では meta は `BtbMeta {hit, tail_v, tail_foff, slots[BP_SLOTS] {v, foff, ctr}}` (2 + FOFF_W + BP_SLOTS×(3 + FOFF_W) bit)、ckpt は `RasCkpt {tos, top}` (idx_w(BP_RAS_N) + 64 bit)。構成値との不一致は `bpu_pkg::LAYOUT_ERR` が非 0 になり、`tb/test_front_unit.veryl` が両構成で 0 を検査する (§F.2 の「elaborate 時に検査」の実体)。理由: 不透明型の幅は予測器の中身が決まった時点でそれに合わせる約束だった。 |

最終値は M3 の sweep で、`ftq_full`/`fbq_full`/`dq_full` の発火数と IPC の膝の位置を見て決めるとしていた。`BP_SLOTS` は、commit された block 範囲あたりの条件分岐数を census で数えて決める。【決定】(M3、U21) M3 で sweep したのは `FTQ_N` だけで、W2 を 32 にした (§3.3、§F.3)。`FBQ_N`、`DQ_N`、`BP_*` は sweep せず上の値のままとする。予測器の大きさは、予測器の構成 (§F.4) と一緒に計画に残す。

- 公表レイテンシ: `IC_RESP_LAT` (icache、1) と `ITLB_LAT` (tlb(I) の lookup 段、§M、1。M1b には tlb(I) が無く、Bare の翻訳 (PA = VA と PMA/PMP) がこの段を占める) は `fu_pkg` に置く (§2.1 P4)。提供モジュールの段数がこの値と一致することは、elaborate 時ではなく unit test で検査する (§5.6 F8 の【決定】と同じ理由: 段数を elaborate 時の定数として取り出せない)。予測器の部品のレイテンシと meta の配置は、bpu 内部のパッケージ `bpu_pkg::<CFG>` に部品ごとに 1 か所で置く。

### F.3 FTQ

所有者: `ftq`。1 エントリ = 1 fetch block。block は `start_pc` から始まり、予測した taken exit で終わるか、そうでなければ `FETCH_BYTES` で整列した block の末尾で終わる。`start_pc` は整列 block の途中でもよい (taken の着地点の場合)。op は `(ftq, foff)` だけを運び (§5.2 OpTag)、PC は FTQ だけが持つ。

| フィールド | 書き手 | 内容 |
|---|---|---|
| `start_pc` | bpu (enqueue) | block の入口 VA。 |
| `pred: BlockPred` | bpu、extract (訂正) | 配った予測。extract が書き戻した後は変わらない。BRU はこれと比べて mispredict を判定する。 |
| `meta`, `ckpt` | bpu | update と recover のときに bpu へ返すだけ。ftq は解釈しない。 |
| `pd: PdInfo` | extract | 実際の命令境界と CFI 種別。update と recover が使う。 |
| `res: BlockPred`, `last: logic<FOFF_W>` | enqueue 時に初期化。extract、partial kill、full kill が上書き | 実際の結末と、commit されうる範囲の終端 (halfword offset。`end` は SV の予約語なので `last` と呼ぶ)。update はこの 2 つで学習する。 |

ポインタ (すべて `FtqTag`、比較は `tag_pkg::older`): `upd_q` (最古のエントリ。update 未送出で、ここが空きの境界)、`cm_q`/`cm_foff_q`/`cm_v_q` (最も若い retire 済み op の位置。`cm_q` より古いエントリは commit 済み)、`fetch_q` (ifu が次に取るエントリ)、`tail_q` (次の enqueue 位置)。順序は `upd_q ⪯ cm_q ⪯ fetch_q ⪯ tail_q` で、占有数は `FTQ_N` 以下。

| 事象 | 効果 |
|---|---|
| enqueue (bpu、valid/ready。`ready` は空きが 1 以上という登録値) | `tail_q` に書く。`res := pred`、`last := pred.exit_v ? exit_foff : NH-1`。Kill.valid か PdRedirect のサイクル k の enqueue は無視する (§5.4 T2)。k+1 以降の enqueue は、k の recover で再開した新しい path のものだけである (bpu は i_rcv を k に受けるので、古い lookup の結果が k+1 に出ることは無い)。 |
| fetch / rewind (`ifu`) | `fetch_q := next(fetch_q)`。rewind では `fetch_q := tag` (miss と walk の再送、§F.5)。 |
| extract の書き戻し `PdWrite` (block が x1 に入る edge。その block の最初の op (straddle の op を含む) が DQ に入るより 1 サイクル前) | `pd` を書く。予測を訂正したとき (`fix`) は `pred`、`res`、`last` も書く。 |
| PdRedirect (登録済みパルス) | `tail_q := next(ftq)`、`fetch_q := tail_q`。bpu へ recover を出す。 |
| commit (`FtqCommit {valid, ftq, foff}`。そのサイクルに retire した最も若い op。lane ごとではなく 1 本で、full kill のサイクルには retire が無いので valid にならない) | `cm_q := ftq`、`cm_foff_q := foff`、`cm_v_q := 1`。 |
| partial kill | `tail_q := Kill.ftq_tail`、`fetch_q := tail_q`。エントリ `ftq_keep` に対して `res := taken ? {1, foff, pd.cfi[foff], Redirect.pc} : {0, ..}`、`last := foff`。bpu へ recover を出す。 |
| full kill | `cm_v_q` が立っていれば、エントリ `cm_q` を閉じる: `last := cm_foff_q`、`res.exit_v &&= (res.exit_foff == cm_foff_q)`。ただし Redirect が branch の結末を運ぶ場合 (commit backstop) は、その結末で `res` を書く。続いて `tail_q := cm_v_q ? next(cm_q) : cm_q`、`fetch_q := tail_q` とし、bpu へ recover を出す。Redirect の `ftq_keep` は、結末を運ぶ場合にだけ使い、そのとき `cm_q` と等しいことを assert する (`chk_ftq`)。等しくなるのは、commit が BR_CM の分岐をその retire サイクルに `FtqCommit` で報告し、full kill がその 1 サイクル後に来るからである。Kill と Redirect は同じサイクルに登録済みで届く (§C.4)。 |
| update (`older(upd_q, cm_q)` のとき、1 エントリ/サイクル) | bpu に `{start_pc, meta, ckpt, pd, res, last, mispred = (pred != res)}` を渡し、`upd_q := next(upd_q)` とする。 |

ftq は recover の起点 (keep point) を bpu に 1 つの record `BpRecover` で渡す: `{pc: 再開 PC, start_pc: keep point の block の入口, ckpt, meta, pd, foff, taken, apply}`。apply で足すのは「`start_pc` から始まる block の `foff` の命令」の結末なので、その PC を求めるのに `start_pc` が要る。中身は次のとおり。partial kill と PdRedirect では、そのエントリの `ckpt/meta/pd` と、redirect が運ぶ `foff/taken` を渡し、`apply=1` とする。full kill では、`cm_q` のエントリ、`cm_foff_q`、その位置の `res` を渡し、`apply = cm_v_q` とする (`apply=0` は「ckpt をそのまま戻す」)。

不変条件 (所有者 `ftq`。FQ2 だけは `bpu`):

- FQ1 (寿命)。エントリ e は、e の op が 1 つでも生きている間は解放されない。解放は「`older(e, cm_q)` かつ update 送出後」に限る。kill による巻き戻しが捨てるのは keep より若いエントリだけで、その op は §5.4 T7 によってすでにすべて消えている。したがって、生きている op が自分の `(ftq, foff)` で PC と `pred` を読むことは、どの時点でも正しい。
- FQ2 (鎖)。間に redirect の境界が無い連続エントリ e, e+1 では、`start_pc(e+1) == next_pc(e)` が成り立つ (`next_pc` は、`res.exit_v` なら `res.target`、そうでなければ整列 block の末尾)。checker `chk_fetch_stream` が検査する。
- FQ3。`pred` は、extract の書き戻し edge の後は変わらない。【決定】(M1b) 書き戻しは、block が x1 に入る edge、すなわちその block の最初の op を DQ に入れる 1 サイクル前に行う。理由: 書き戻しは x0 が block 全体について計算した値で決まり、x1 で lane を出すのを待つ必要が無い。DQ より前なので、BRU が読む時点では必ず最終値であり、正しさは段の距離に依存しない。
- FQ4。update が学習に使うのは、commit 済みの範囲 `[start, last]` と `res` だけである。投機的な path の情報は学習に入らない。
- 【決定】`ftq` は bpu の update を待って詰まることがない。bpu の update ポートの ready は定数 1 とする (§F.4)。

読み出しポート `i_rd_tag[BRU_N]` → `o_rd[BRU_N]: FtqRead` は、tag を与えると `{整列 block の base VA, pred}` を組合せで返す。本数 `BRU_N` は BRU ポート数 (§3.2) で topology から導き、b 番目のポートは `core_types::bru_port(b)` の exec ポートが使う (§5.1)。【決定】PC は FTQ だけが持ち、ROB と IQ は 64-bit の PC を持たない。PC を読むのは BRU ポート (条件分岐、JAL、JALR、AUIPC は `fu_bru` で実行する、§X.8) だけで、自分の `(ftq, foff)` で読む。commit は FTQ から PC を読まずに導出する (正本は §C.2.3)。理由: PC の保持者が 1 つになり、PC を段ごとに写す箇所が無くなる。FQ1 によって読みは常に正しい。

サイズ `FTQ_N` (§3.3) は、ROB_N 個の in-flight op が占める block 数と run-ahead 分を覆う必要がある。

【決定】(M3、U21) `FTQ_N` は両構成で 32 (W2 は初期値 16 から上げた)。W2 の 16 → 32 で 5.15 boot は −0.98 %、fpmm は −4.4 % で、64 はそれ以上効かない (−0.97 %)。W4 の 32 → 64 は boot −0.04 %、fpmm −2.3 %。一方、FTQ を深くすると coremark は悪化する (W2 の 16 → 32 で +1.07 %、W4 の 32 → 16 で −1.35 %)。深い FTQ ほど mispredict が増えるためで、coremark の mispredict は W2 が 8,307 → 8,653 回、W4 が 8,332 (16) → 8,742 (32) 回だった。予測器は commit で更新する (FQ4) ので、run-ahead が深いと、同じ branch を更新前の古い counter で予測する回数が増える (更新の遅れ)。boot と fpmm/spmv では FTQ 満杯の解消が勝つので 32 を採る。この現象は §3.4 に登録した。

### F.4 bpu: predict/update/recover 契約

外部ポート (所有者 `bpu`):

| ポート | 向き | 契約 |
|---|---|---|
| `o_enq_valid`, `o_enq {start_pc, pred, meta, ckpt}`, `i_enq_ready` | bpu→ftq | 1 サイクルに最大 1 block。ready は ftq の登録済みの空き。ready=0 の間、bpu はパイプラインを止め、`o_enq_valid` と `start_pc` を保持する。【決定】(M1b、cold-reader gate) `pred` と `meta` は保持せず、毎サイクル同じ PC で表を引き直すので、同じエントリへの `i_upd` で変わりうる。理由: ftq が `o_enq` を捕捉するのは fire したサイクルだけで、新しい学習の結果は古い結果より悪くない。結果のレジスタは何も買わない。 |
| `i_rcv {valid, pc, start_pc, ckpt, meta, pd, foff, taken, apply}` | ftq→bpu | Kill.valid か PdRedirect のサイクル k に、ftq の登録済みエントリと、登録済みの Kill/Redirect/PdRedirect から組合せで作る 1 サイクルパルス。k に bpu は in-flight の lookup と、k に出そうとしていた enqueue をすべて捨て、投機状態を復元し、`pc` から予測を再開する。 |
| `i_upd {valid, start_pc, meta, ckpt, pd, res, last, mispred}` | ftq→bpu | 1 サイクルに最大 1 block。bpu の ready は定数 1。 |

外部の契約は valid/ready なので、ftq/ifu/extract は bpu のレイテンシに依存しない。

内部構造 (bpu の中だけで差し替える):

- 表の部品 `bp_btb`, `bp_dir`, `bp_ind`。サイクル t に `{lk_valid, lk_pc, lk_hist}` を受け取り、登録済みの結果をちょうど t+`LAT` に出す。`LAT` と meta の配置は `bpu_pkg` に部品ごとに公表し、bpu の段制御 (taken の後に捨てる lookup の数、override の整列) はこの値だけから導く。表の部品は投機状態を持たない (recover ポートが無い)。update は、運ばれてきた `meta` と `ckpt` から行う。表を読み直さず、commit 済み history から index を再計算しない。
- 投機状態は path history と `bp_ras` だけであり、`PredCkpt` で戻す。【決定】(Phase 16 P1) history は `bpu` の 1 本のレジスタ `hist_q` と `bpu_pkg::hist_push` で持ち、`bp_hist` という module は作らない。理由: 中身がレジスタ 1 本と関数 1 つで、module にしても配線が増えるだけである。
- 【決定】update は meta から行い、学習のための読み出しポート (旧 blkpred の dt コピー) を持たない。理由: 表を 1R1W のまま保て、SRAM が半分で済む。旧コアでは、TAGE と iBTB が committed history から index を再計算する前提 (`tage.veryl:13-20`) が Stage-A/B の分割で崩れていた (推定)。その種のずれも起きなくなる。
- 【決定】表の index は `start_pc` (halfword 単位) の hash とし、slot の offset は `start_pc` からの相対で表す。理由: 予測は、学習したときと同じ入口位置でしか使われない。したがって旧コアの mid-dword re-entry と decode-alignment aliasing (re-entry guard を緩めたら ext_taken_redir が 0 から 1476 に増えた) は発生源で消え、別の guard が要らない。call の整列 block の途中へ return しても別の entry を読むので、旧コアが run-ahead RAS を断念した call→ret→call の空転も起きない。代償は、同じ整列 block への入口ごとに entry を消費すること。【計画】容量は `bp_btb` の hit 率で決める (予測器とともに M3 から計画に移した)。

予測を読む位置と bubble:

- lookup ポインタ `p0_pc` は 1 サイクルに 1 block を引く。exit が not-taken なら、次の整列 block を次のサイクルに投機的に引く。taken なら、target を登録して次のサイクルに提示し、その間に投機的に出した lookup (`LAT` 個) を捨てる。
- 【決定】M1 では `bp_btb` の `LAT=1` とし、taken block 1 つにつき 1 bubble を払う。理由: target を同じサイクルに index へ戻すと「表の読み → 表の index」経路になる (旧コアで禁止と判断済み)。bpu の block 供給率は 1/(1+LAT·p_taken) で、p_taken=0.6 なら約 0.6 block/cycle。一方、消費側は 1 block を複数サイクルかけて extract するので、(IPC / block あたりの op 数) block/cycle しか要らない。差は FTQ の深さが吸収する。
- 【計画】(M3 で決めるとしていたが、予測器の構成とともに計画に残した。下の【決定】) 1 サイクルの L0 段で lookup ポインタを操り、遅い最終段 (TAGE、iTTAGE) で override する構造を入れるかどうか: `ftq_empty && ifu_idle` (bpu が供給できずに fetch が止まったサイクル) を測って決める。override は bpu の内部で閉じる。ftq には最終予測しか入らず、不一致のときは bpu 自身の若い in-flight lookup だけを捨てる。
- 【決定】(M3) 予測器の構成 (`bp_hist`、`bp_dir` の TAGE/bht、`bp_ind`、L0 段と override、下の history の定義、`bp_btb` の容量と 2 段目) は M3 では建てず、計画に残す (M3 の進捗)。大きい設計変更で、上限だけを測った: 5.15 boot の refetch は redirect の回数 × 約 8 サイクルで W2 約 3.6M (boot の約 23 %)、W4 約 3.4M サイクルで、これが予測器で取れる量の目安であり、最大の伸びしろである (§3.4 の front end の行)。

history と RAS の修復 (所有者 `bp_hist`, `bp_ras`):

1. `ckpt` (keep point の block の入口での状態) を戻す。
2. `apply` が立っていれば、keep point の block の `foff` までの結末を追加する。history には、`meta` が示す予測済み cond slot のうち `foff` より前のもの (not-taken) と、`foff` の命令 (`pd.cfi[foff] == BR` なら `taken`) を足す。RAS には、`pd.cfi[foff]` が CALL/RET/RETCALL なら、その push/pop を適用する。
3. `pc` から lookup を再開する。

この手順は、partial kill、PdRedirect、commit backstop、その他の full kill で共通であり、どれでも正確に戻る。旧コアの「commit 済みの twin から戻す」と「16×64 の RAS 全コピー」は、early redirect では近似にすぎなかったが、これを置き換える。

- 不変条件 (所有者 `bp_hist`): block n の lookup に実際に使った history を `ckpt(n)` として ftq に入れ、update はその `ckpt(n)` で行う。recover の後に出す最初の lookup は、正しい path で予測していたら使っていたはずの history を使う。
- 【決定】(Phase 16 P1) history の定義: taken の exit だけで更新する path history とする。taken の exit ごとに 1 bit shift し、その命令の PC と target の 8 bit を XOR する (`hist_push`)。not-taken の block は history を変えない。理由: taken の block の後は `BTB_LAT=1` の bubble で次の lookup が 1 サイクル後になるので、次の lookup はちょうど更新後の history を使える。not-taken の block の次の lookup は同じサイクルに出るが、history は変わらないので待つ必要が無い。したがって「block n の bit を待つ bubble」も「1 block 遅れの history」も要らない。recover は ckpt の hist に、keep point が taken ならその push を足す。CoreMark の trace モデルでは、cond の outcome を 1 bit ずつ入れる古典的な大域履歴と的中率がほぼ同じだった (straddle 以外の外れ 1.09 対 1.00 MPKI、表の大きさは同じ。`doc/phase16_perf_plan.md` §8)。
- `bp_ras` は BP_RAS_N entry の循環スタックで、投機側 1 本だけを持つ (arch stack は持たない)。`ckpt` は `{tos, top の値}`。push/pop は最終予測の段で exit_kind に従って行い、RET の target はその段の top から取る。溢れたら最古を上書きする。

旧予測器の扱い:

| 旧モジュール | 旧の形 | 新での扱いと adapter | 時期 |
|---|---|---|---|
| `blkpred` | dword index、tag 付き、cond slot 2 個 (13-bit offset + 2-bit ctr) と tail slot 1 個 (kind、64-bit target)、clocked 1R1W、2 サイクル RMW (別コピー dt) | `bp_btb` の母体で、M1 の唯一の表。block を `FETCH_BYTES` に、slot 数を `BP_SLOTS` に一般化し、index/tag を `start_pc` 単位にする。`LAT` を公表する。学習は meta から行い、dt コピーを捨てる。straddle する CFI は学習しない (§F.7 V4)。 | M1b |
| `btb` | 命令 PC で index、lane ごとに全複製 (d0/d1)、`BTB_SYNC_READ` が私有 const | 部品としては使わない。lane 複製は 4 lane で 4 コピーになり、拡張しない。役割は `bp_btb` が吸収する。2 段の BTB が要るなら `bp_btb` の大容量段として作る (【計画】: taken block の bubble 率で判断。予測器とともに M3 から計画に移した)。 | - |
| `bht` | gshare 8192×2b、index は core が計算、予測 2 + commit 側の読み 1 | `bp_dir` の base 表。block 単位の row (BP_SLOTS 個の ctr) にする。index は bpu 内で計算する。commit 側の読みポート (TAGE の altpred 用) は meta で置き換えて削除する。 | Phase 16 P1: 別表は作らず、`bp_btb` の slot の 2-bit counter を `bp_dir` の base にした |
| `tage` | 3 表 (hist 8/21/55)、register file、2 port、committed history から index を再計算して学習 | `bp_dir` の provider。history は `bp_hist` から受け取る。fold 幅を param にする (`tage.veryl:74-99` の 10/8 固定を解消)。学習は ckpt と meta から行う。`LAT` を公表する。大きな reset loop は valid bit に置き換える。 | Phase 16 P1 で `bp_dir` として建てた (4 表、各 1024 行、行に slot ごとの sub-entry) |
| `ibtb` | 512 entry、index = gshare ^ 間接 path history (core 内で計算)、2 複製 | `bp_ind`。間接になりうるのは exit slot だけなので、block あたり 1 回読む。path history は `bp_hist` から受け取る。学習は運ばれた状態で行う。 | 計画 (M3 では建てない) |
| `ras` | spec/arch/run-ahead の 3 本、recover は arch→spec の全コピー、`5'd16` リテラル | `bp_ras` に作り直す。ckpt `{tos, top}`、DEPTH を param にする、pop-then-push を追加する。 | M1b |

### F.5 ifu と fetch 側の翻訳

所有者: `ifu`。段の prefix は `f<n>_`。

| 段 | 動作 |
|---|---|
| f0 | ftq の `fetch_q` エントリを取り、整列 block の VA で tlb(I) に `XlateReq` を出す (`acc=FETCH`、`tag.client = IFU`、`tag.id = FtqTag`)。 |
| f1 (f0 + `ITLB_LAT`) | `XlateResp` を受ける。hit なら PA と `PmaAttr` と PMP の granule mask を得て、icache に `IcReq` を出す。fault なら、`exc` を載せた `probe=0` の `IcReq` を出す。miss なら、walk を要求し、自分より若い in-flight 要求を捨て、ftq を `rewind(tag)` して待つ。 |
| f2 (f1 + `IC_RESP_LAT`) | `IcResp` を受ける。HIT なら `FetchBlk` を fetch buffer (FBQ) に push する。MISS なら、若い in-flight 要求を捨て、ftq を `rewind(tag)` して `IcEvent` を待つ。 |

- 【決定】翻訳は、icache の index より前の登録段で行う (旧 `IMEM_MMU_STAGE` を実体化する)。理由: 32 KiB 4-way の icache は 1 way が 8 KiB で page より大きく、VIPT にできない。旧コアは翻訳と index を同じサイクルに置いており、V=1 の TLB cone が 5.36 ns を占めた。
- 【決定】翻訳は block ごとに 1 回行う。整列 block (32 B 以下) は page も line も越えないからである。PMA は block ごとに `pma_check` を 1 回評価する (PMA の領域は 4 KiB 以上で自然整列であることを、表の側で保証する。§S.2)。PMP は 4 B の granule ごとに `pmp_check` を `GRAN_N` 個並べて評価し、拒否の mask を運ぶ。全 granule が拒否なら、その block は fault の block として `probe=0` で流し、fill を起こさない。理由: G=0 なので PMP の境界は 4 B 単位でありうる。旧コアは dword の先頭アドレスでしか PMP を見ていなかった (`imem_mmu.veryl:165-175`。dword 内に境界があれば誤る、推定)。
- block の fault は `exc_pkg::exc_prio` で 1 つにまとめる。page fault、guest page fault、walk 中の access fault が先で、翻訳が成功した後に PMA の access fault (`executable=0` または hole、§5.14) が来る。PMP は mask として運び、op ごとの判定は extract が行う (§F.7)。
- walk を要求できるのは ifu だけで、対象は f1 にある 1 block (fetch 順で最古の未取得 block) に限る。要求は `{tag: FtqTag, va}` を ptw(I) の要求キューに valid/ready で出す。要求の `MemTag` は `client=IFU`、`id` = FtqTag とする (§5.9。front end の client なので `rob` は無効で、どの kill でも flush する)。ifu は walk の間、MMU の FSM 状態を保持しない (§5.10 X4 の I 側規則)。ptw(I) は walk の owner (ifu) に完全な XlateResp (成功でも fault でも) を返し、完了ごとに `PtwEvent` を broadcast する (§5.10 X2)。ifu はそのどちらかを受けたら block を再提示する。fault は `fault_pend {tag, exc}` に latch しておき、その block を再提示したときに TLB の結果の代わりに使う。fault は TLB に入らないので、こうしないと再 lookup のたびに walk を繰り返してしまう。
- 【決定】front end のすべての flush (Kill.valid と PdRedirect) で、ifu は ptw(I) の owner を落とし (`i_owner_drop`)、`fault_pend` を消す。walk 自体は続けてよく、install は §5.10 X2 の epoch 規則に従う。理由: 旧コアは、redirect のサイクルに古い VA で walk を始め、その fault を新しい PC に帰属させていた (boot で 1 文字あたり約 290K サイクルを失った)。また、front end 内部の re-steer ではこの walk が止まらなかった (推定)。
- I 側の A ビット更新 (Svadu) は、§M の ptw 規則に従う (ptw(I) が `mem_port_arb` の port 0 に AD クラスとして出す、§5.9)。特権仕様は A ビットの投機的な更新を許しているので、fetch の walk で立ててよい。
- 再送の規則は 1 つだけである: 「その block 以降の in-flight 要求を捨て、ftq を `rewind(tag)` して待つ」。ITLB miss にも icache MISS にも使う。要求には、lookup と PLRU 以外の副作用が無いので、捨ててよい。
- 【決定】ifu は、icache への要求を出す前に FBQ の credit を確保する: `in_flight + FBQ の占有数 ≤ FBQ_N` (所有者 `ifu`)。理由: 旧 WORD FIFO は in-flight の push を数えておらず、背圧が続くと 9 段目に溢れた (78355eb)。
- fault の block を出したら、ifu は次の flush まで要求を止める。無駄な walk を始めないためである。fault の op は commit で trap するか、より古い redirect で消えるので、front end が止まったままになることは無い。ただし、より古い block の icache MISS による rewind もこの停止を解く。fault の block は MISS した block より必ず若く、rewind で捨てられて、MISS の block の後でもう一度取り直されるからである。
- M1b の Bare 翻訳 (所有者 `ifu`): 整列 block の VA の `[63:56]` が 0 でない (PA の 56 bit に収まらない) か、PMA が `executable=0` (hole を含む) なら、その block は instruction access fault (cause 1) の block になる。【決定】(M1b、cold-reader gate) fetch の PMP は M1b から `ifu` で実装する: f0 で csr の実効特権と pmpcfg/pmpaddr を live に読み (変わるのは flush を伴う retire だけ、§5.5)、`pmp_check` を `GRAN_N` 個並べて X 権限の拒否 mask `pmp_deny` を作る。block 全体の fault (VA の上位か PMA) があれば mask は 0 にする。理由: mask を 0 に固定すると PMP の拒否を黙って通す。必要な入力は csr の既存出力だけなので、M2 を待つ理由が無い。
- ifu は割込み入力も CSR の shadow も持たない (§5.10 X5)。SFENCE.VMA/HFENCE は NEXT_PC flush を伴う (§5.5)。したがって、fence より前に取った命令が古い翻訳のまま retire することは無い (旧コアの SFENCE は redirect しなかった)。
- 不変条件 (所有者 `commit` と `tlb`): SFENCE 系による tlb(I) の無効化は、その op の retire flush の後の最初の lookup より前に効く。

### F.6 icache の CPU 側と I read slot

- 【決定】§4.4 の手順で、icache を `src/v14/v14_icache` に凍結コピーし、新コアの `icache` は CPU 側を作り直す。fill FSM、tag/valid/PLRU、hit-under-fill (victim way の除外)、streaming、FENCE.I による fill_aborted はそのまま移す。next-line/straddle/prefetch 用の tag 複製 (`u_itag_next/nl/pf`) と、使われていない prefetcher は移さない。理由: 要求のハンドシェイク、応答 ID、MISS 応答、I read slot の所有は、どれも「追加」では作れない。

```veryl
struct IcReq  { id: FetchId, pa: pma_pkg::Pa, cacheable: logic }   // pa aligned to FETCH_BYTES
enum   IcKind: logic { HIT, MISS }
struct IcResp { valid: logic, id: FetchId, kind: IcKind, data: logic<CFG::FETCH_BYTES * 8> }
enum   IcEvKind: logic<2> { FILL_DONE, FILL_ABORT, UNC_DONE }
struct IcEvent { valid: logic, line: logic<50>, kind: IcEvKind }
```

- IC1. 要求は valid/ready で受理する。M1b の `o_req_ready` は定数 1 である (lookup が fill の書き込みと衝突しないので、登録済み状態から作るという契約は自明に満たされる)。受理した要求には、ちょうど `IC_RESP_LAT` サイクル後に応答を 1 つだけ返す。`id` はそのまま返す (§5.6 F3 と同じ)。これが、旧コアで sync read のデータに PC と fault を揃えていた `wf_push_*_q` レジスタを置き換える。
- 【決定】(M1b) icache は `i_kill` を持たず、front end の flush は `ifu` からの `i_flush` 1 本で受ける。理由: icache が保持する op 識別子は応答までの 1 サイクルだけ運ぶ `FetchId` だけで、応答を捨てるかどうかは ifu が決める。`i_flush` は、まだ受理されていない fill 要求、進行中の uncached 読み、uncached buffer を取り消す。受理済みの fill は IC3 のとおり完走させる。
- IC2. 応答の幅は `FETCH_BYTES` とする。cfg_w2 の 16 B は、内部の 256-bit block の半分を `pa[4]` で選ぶ。構造制約 `FETCH_BYTES ∈ {8, 16, 32}` (内部 block 幅 32 B を超えない) は icache が宣言する。旧ポートは内部で 32 B を読みながら 8 B しか出していなかった (`icache.veryl:158-170`)。
- IC3. miss は、データではなく `MISS` 応答で伝える。旧コアは NOP 0x13 を返していたので、利用側が組合せの stall と登録済みの stall を使い分ける必要があった (78355eb)。MISS を返したサイクルに、icache は miss した line を自分のレジスタに latch して fill を要求する。受理される前の fill 要求は front end の flush で取り消してよい。受理された後は落とさずに完走させ (mem_ctrl の slot と lockstep を保つため)、line を install する。旧 icache は、受理前の要求が live の `i_addr` に追従して別の line に向き直ることがあった。新しい icache の fill 要求は、latch した line だけを使う。
- IC4. `probe=0` の要求に対しては、lookup も PLRU の更新もせず、`IC_RESP_LAT` 後に `id` を HIT として返す (data は 0)。fault を持つ block を、通常の要求と同じ順序で流すためである。
- IC5 (uncached fetch)。`cacheable=0` の要求には MISS を返す。そのうえで I read slot に `FETCH_BYTES/8` 回の single-beat 読みを出し、1 block 分の uncached buffer に組み立ててから UNC_DONE を出す。再提示にはこの buffer から HIT で返し、buffer は 1 回使うか flush で無効になる。対象は boot ROM のような `executable=1, cacheable=0, idempotent=1` の領域だけである。`executable=1` かつ `idempotent=0` の領域は、PMA 表の検査で拒否する (§S.2)。これで旧 `o_imem` passthrough と、core 側の 2-beat 組み立て (`f0_nc_*`) が不要になる。
- IC6. `i_inval_all` (commit の `retire && FENCE.I`) の後に受理した要求には、pulse より前の内容を返さない。進行中の fill は aborted として完走させて INVALID で終え、streaming の読み出しにも使わない。進行中の uncached 読みも完走させて event を出すが、読んだデータは buffer に残さない。
- IC7 (I read slot)。slot の調停は `islot_arb` が行い、client (icache の fill、icache の uncached 読み)、優先順位、owner の latch の規則は §M.5 が正本である。ptw(I) の PTE 読みは M2 から memory port 0 を使い、この slot を使わない (§M.5 の【決定】)。`islot_arb` は line の 8 beat を critical dword から順に流す (beat k は line の dword `(addr[5:3] + k) mod 8`)。icache の側から見た契約は「fill と uncached 読みを `islot_arb` に要求し、受理から最終 beat まで beat を受け取る」ことだけである。
- M1 の再提示規則: MISS を受けた ifu は、いずれかの `IcEvent` が出た後に再提示する。fill は 1 本しかないので、その event は自分の line か、自分を塞いでいる line のどちらかである。【M3 で決定】streaming の early restart (block 単位の到着 event)、cancel できる prefetch、2 本目の fill: N=1 boot の front-end-empty の内訳を測って決める。
- 宣言された上限 (§3.4 に登録済み): icache の fill 文脈は 1 本。I read slot は 1 本で、fill と uncached 読みが共有する (`islot_arb`)。

### F.7 extract

所有者: `extract`。段の prefix は `x_`。入力は FBQ の先頭の `FetchBlk` と carry。出力は、decode queue (`lane_queue #(XOp, FETCH_W, FETCH_W, DQ_N)`) への最大 FETCH_W 個の op と、ftq への pd の書き戻し、PdRedirect。

- x0 (block 単位。block が x1 に入るときに 1 回だけ計算する): 各 halfword 位置 h (`NH` に関する for-generate) で predecode を行い、`is32[h]` と CFI の種別を求める。入口状態 (start foff、carry の有無) から始まる命令開始 mask `start` は、halfword ごとの 2 状態 (開始 / 継続) automaton の合成として、`tree_pkg` の prefix で求める (段数は log2(NH))。下表の予測検証も、ここで block 全体について行う。target を計算するのは、exit の位置と最初の未予測 JAL の 2 か所だけである。
- x1 (lane 選択): cursor 以降の `start` のうち l 番目の位置を lane l が取る (prefix count との比較で one-hot を作り、AND-OR の mux で選ぶ)。lane ごとに `c_expander` を 1 個置く。lane の並びは、exit (訂正点を含む)、block の末尾 (straddle 命令は carry へ回す)、fault、DQ の credit のいずれかで切る。DQ は flush のサイクルの push も捨てる (§5.4 T7)。
- 【決定】境界は prefix で求め、lane の位置は「cursor 以降の l 番目の開始」として lane ごとに独立に求める。理由: lane l が lane l-1 の長さに依存する直列の鎖 (旧 slot-1 の `s1_b1`) を作らず、`FETCH_W` を変えても段数が変わらない (§5.15、R4)。
- 【決定】extract が 1 サイクルに取り出すのは 1 block (と carry) からだけである。理由: `FETCH_BYTES = 8×FETCH_W` なので、block の前半から入れば、非圧縮命令だけでも FETCH_W 個が残る。2 block から読むと、境界の論理とキューの読みポートが倍になる。2 block からの取り出しの要否は `x_cut_block_end` (block の末尾で lane が余ったサイクル) を測って決めるとしていた。【計画】(M3) 建てずに計画に残す。5.15 boot の `cut_block_end` は W2 2.39M、W4 3.46M サイクル (boot の 15 % / 28 %) だが、取り出しを 2 block にして取れる量の上限は未測定で、oracle 実験が要る。

straddle (block の末尾をまたぐ 32-bit 命令):

- 位置 NH-1 から始まる 32-bit 命令は、その block では出さず、下半分を carry `{lo, pc, ftq, foff, exc, deny}` に入れる。carry と結合するのは、次の block の `start_pc` が carry の pc+2 (= 次の整列 block の先頭) と等しいときだけである。等しくない block が来たら carry を捨てる (FQ2 により、その block は redirect の後のものなので、捨てるのが正しい)。
- straddle 命令の op は、下半分がある block の `(ftq, foff=NH-1)` を持つ。
- 【決定】(Phase 16 P1.5) straddle する direct の CFI (BR、JAL、JAL_CALL) は block の exit として予測できる。bpu は、straddle する taken exit (`exit_foff = NH-1` で 16-bit でない。BTB の slot に `s_rvc` を持たせた) の block に `pred.str` を立て、その次に carry block (`pred.carry`) を enqueue する。carry block は次の整列 block を fetch するだけで自分の op を持たず、同じ target へ exit し、学習しない (ftq は update を出さない)。taken の block の bubble のサイクルに enqueue するので、ふつうの taken exit と同じ 1 bubble で済む。extract は carry block で carry の op だけを出し、その op が予測 exit なら `pred_taken` を付ける。種別は下半分だけで決まるので (`pd.cfi[NH-1]` は direct の CFI か NONE、`pd.str` が straddle を示す) x0 で検査し、target は上半分が要るので検査せず BRU に任せる。JALR の straddle は予測しない (V4)。理由: op の持ち主を下半分の block のままにすれば、PC の再構成 (base + foff) も BRU の照合も変わらない。次の block の入口で予測する案 (op を次の block の entry に持たせる) は、foff の範囲の外の PC を表す仕掛けが backend まで要る。
- 【決定】op の fault は、op のバイトが属する各部分の fault を、program order の前の部分から順に見て最初のものとする。具体的には、まず下半分 (その block の `exc` と、属する granule の PMP 拒否) を見て、無ければ上半分 (次の block の `exc` と granule の拒否) を見る。上半分による fault の tval は上半分の VA (= pc+2) とし、epc は pc とする。block 内の 32-bit 命令が 2 つの granule にまたがる場合も同じ規則に従う。理由: 特権仕様は「fault を起こした部分のアドレス」を tval とする。旧コアは、straddle の上半分と slot-1 の dword について fault ビットを見ておらず、`fb_ifault[tail+1]` を 0 に固定していた (推定の cross-page の穴、`heliodor_core.veryl:1204-1207, 3864-3867`)。新コアは op ごとに、自分のバイトが覆う部分すべての fault を合流させるので、この穴は構造的に生じない。
- fault を持つ op を 1 つ出したら、extract は次の flush まで出力を止める。fault op の `insn` は 0 とする (比較対象外、§5.12)。

予測の検証 (deliver, don't follow)。x0 で、block の入口から見て最初に違反した位置を訂正点とする (first-match は prefix で求める)。

| 検査 | 違反時の訂正 | PdRedirect の pc |
|---|---|---|
| V1. 予測 exit の `exit_foff` が命令の開始である | exit を消す (fall-through) | 整列 block の末尾 |
| V2. exit の位置にある命令が CFI である | exit を消す | 同上 |
| V3. exit が直接分岐 (BR/JAL 系) なら `target == pc+imm` | target を訂正する (taken のまま) | `pc+imm` |
| V4. exit が straddle 命令でない。ただし `pred.str` があり direct の CFI なら straddle の exit を認める (carry block が続く) | exit を消す | 整列 block の末尾 (carry で結合する) |
| V5. exit より前 (exit が無ければ block 全体) に、予測されていない JAL が無い | 最初の JAL を exit にする | その target |
| V6. exit の種別が pd と一致する (例: RET と予測した命令が ret の形をしている) | `res.exit_kind` を pd に合わせる。target は backend が検証する | 出さない |

- 訂正点までの op は、訂正済みの `pred_taken` を持って出る。訂正した `pred`/`res`/`last` と `pd` は、block が x1 に入る edge (その block の最初の op が DQ に入る 1 サイクル前) に ftq に書く (FQ3)。PdRedirect は登録して、block が x1 に入った次のサイクルに出し、ifu (FBQ を含む) と x0 段を flush する。x1 にある当該 block の残り (訂正点まで) と carry は残す。
- 不変条件 X1 (所有者 `extract`): `pred_taken=1` を持つ op は、pd が CFI と判定した命令であり、かつその block の (訂正済みの) exit である。非 control op の `pred_taken` は常に 0 である。したがって commit の mispredict 検査は control op だけで足りる (§5.4 T8)。旧コアにあった「非 control op が stray な pred_next を持つ」類 (10ca81f、28dbde7、f2a2046 の c.swsp skip) は構造的に起きない。
- 不変条件 X2 (所有者 `extract` と `ftq`。checker `chk_fetch_stream`。checker は redirect の pc を `extract.i_redirect` で受け、設計論理はこの入力を使わない): extract が続けて出す op a, b について、間に redirect が無ければ `b.pc == (a.pred_taken ? ftq[a.ftq].pred.target : a.pc + len(a))` が成り立つ。redirect の後の最初の op の pc は redirect の pc と等しい。この不変条件が命令の飛ばしを禁じる。旧コアではこの類が 3 件起き、instret の不一致でしか見つからなかった。
- 不変条件 X3 (所有者 `extract`): PdRedirect を出した block より若い block の op は、DQ に入らない。
- PdRedirect と backend の Redirect が同じサイクルに来たら、backend が勝つ。backend にある op は、どれも extract の中身より古いからである。
- 検証しないもの: 条件分岐の方向と JALR の target。これらは backend の resolve と commit backstop が担う。予測されていない RET を RAS で直すことは、M1 ではしない (【M3 で決定】: 発生数を数えて決める)。

### F.8 decode への受け渡し

- decode queue (DQ) が x|d の境界である。flush するのは backend の Kill.valid のときだけで、PdRedirect では flush しない (中身はすべて訂正点より古い)。
- decode は、DQ の先頭 FETCH_W lane に対して、純関数のインスタンス (`decoder` + `imm_gen` + §5.5 の `op_class`) を FETCH_W 個並べたものである。状態を持たない。合法性は、commit 済みの CSR 状態に対して評価する (§5.5)。出力は、§R の rename 入口のキューが登録する。
- `is_rvc` は、旧 `decode` と同じく入力として渡す。
- 不正な RVC: `c_expander` が illegal を出した lane は、`insn` を不正命令として decode させ、illegal-instruction の tval を `cinsn` (16 bit) にする。旧コアは命令を 32'h0 に置き換えていたため tval が 0 になっていた (`heliodor_core.veryl:1221`)。この差は trace diff の MASK 項目にする (D4)。
- fetch fault の op は、§5.5 のとおりこの境界で class ビットを捨て、`NONE` に例外を付けた op になる。
- `pc` は XOp に載せて decode まで運ぶ (decode は使わない、§R.2)。decode より後の op は `(ftq, foff)` だけを運ぶ。PC の読み手は §F.3 の【決定】のとおり。
- JAL の target は、V3 と V5 によって通常は front end で確定しており、mispredict しない。例外は block の末尾をまたぐ (straddle する) JAL である: BTB が学習するまでは未予測のまま出て、BRU の resolve で mispredict として直る (M1b で判明)。学習した後は carry block で予測する (§F.7、Phase 16 P1.5) が、target は BRU が照合する。どちらの場合も link の計算に PC が要るので `fu_bru` で実行する (§X.8 の【決定】)。

### F.9 redirect の消費と正しさの網

| 消費者 | Kill.valid (partial と full) | PdRedirect |
|---|---|---|
| `bpu` | in-flight の lookup を捨て、ftq の recover record で復元し、`Redirect.pc` から再開する | 同左 (`pc` は PdRedirect.pc) |
| `ftq` | §F.3 の表 | §F.3 の表 |
| `ifu` (f0-f2、FBQ、`fault_pend`、ptw(I) の owner、icache の未受理の fill 要求) | すべて捨てる | すべて捨てる |
| `extract` (x0、x1、carry) | すべて捨てる | x0 だけ捨てる |
| DQ | flush する | 触らない |

- `RedirKind` の定義は `core_types` にあり、生成者は `flush_ctrl` である (§5.4、§C.4)。front end が区別するのは、「branch の結末 (`Redirect.foff`, `Redirect.taken`、§5.4) を運ぶかどうか」だけである: BR (partial、BRU の resolve)、BR_CM (commit backstop による full kill)、それ以外 (trap、xRET、割込み、NEXT_PC flush、REPLAY による full kill。§C はこれらを細分してよいが、front end から見れば同じ扱い)。
- mispredict の定義 (BRU、§X): `taken != op.pred_taken || (taken && target != ftq[op.ftq].pred.target)`。pc (= block base + 2·foff) と `pred` は ftq から読む。
- early redirect は最適化にすぎず、正しさは T8 の commit backstop が持つ。front end の側の規則は次の 2 つ。
  - 予測値は書き換えない。`ftq.pred` は不変で、partial kill が書くのは `res` だけである。二重の redirect は ROB の `recovered` で防ぐ (T8)。旧コアは ROB の `pred_next_pc` を resolve した target で上書きしたので、TAGE がその誤りを `c_early_fix` で拾い直す必要があった。
  - T1/T9 で捨てられた resolve は、commit backstop (BR_CM) として front end に届く。そのとき ftq は、まず `cm_q` の結末を書き直してから recover を出す。
- full kill の再開点は `Redirect.pc` である。割込みの epc は front end のポインタからは取らない (§5.8)。
- M1 での redirect から rename までの距離: Redirect のサイクルを k とすると、k に bpu の lookup、k+1 に BlockPred と enqueue、k+2 に f0、k+3 に f1、k+4 に f2 (FBQ へ push)、k+5 に x0、k+6 に x1 (DQ へ)、k+7 に decode、k+8 に rename となり、約 8 サイクルである。【M3 で決定】短縮の手段 (FTQ が空のときの bpu→ifu bypass、ifu が enqueue を待たずに redirect の pc を取りに行くこと、x0 と x1 の統合): mispredict 1 回あたりのコストと回数を測って決める。

### F.10 FENCE.I と coherent ifetch

- FENCE.I の OpClass は §5.5 の表、retire 時の動作 (`icache.i_inval_all` と `pc+4` からの full kill) は §C.6 の表が正本である。
- 正しさの連鎖は次のとおり。(1) drain=1 (`sb.ordering_empty` を待つ) により、より古い store はすべて自 hart の dcache に入っている。(2) I 側の fill と PTE 読みは、directory に数えない coherent 読み (所有者がいれば recall) なので、invalidate の後の再 fill は最新の値を読む。(3) IC6 により、invalidate より前の内容は返らない。(4) full kill により、FENCE.I より前に取った後続の命令は DQ と ROB から消える。
- 【決定】予測器の表は FENCE.I で消さない。理由: 古い予測は §F.7 の検証と backend の resolve が正すので、消しても正しさは変わらず、的中率だけが落ちる。
- 【決定】非 coherent な I 側 (旧 `COHERENT_IFETCH=0` の D$ flush sweep) は持たない。理由: D3 で non-coherent な bare 構成を廃止したため。
- 他 hart の store は、その hart が自分で FENCE.I を実行するまでは見えなくてよい (RISC-V の規約)。I 側の line は directory に載らないので、remote の書き込みでは invalidate されない。

### F.11 M1b で出すものと M3 で決めるもの

| 項目 | M1b (最終構造 + 最も単純な policy) | M3 以降 |
|---|---|---|
| bpu の部品 | `bp_btb` (blkpred 由来、slot の 2-bit ctr)、`bp_ras` (ckpt あり)。global history は持たない (読まれない状態は DEAD scaffold になるため) | 【計画】`bp_hist`、`bp_dir` (tage/bht 由来)、`bp_ind` (ibtb 由来)。L0 段と override の要否。M3 では建てず、M1b の形のまま (§F.4 の M3 の【決定】) |
| 予測のレイテンシ | `LAT=1`。taken block ごとに 1 bubble | 【計画】最終段の `LAT` と L0 段を `ftq_empty && ifu_idle` で決める |
| recover の経路 | partial kill、PdRedirect、commit backstop、full kill をすべて動かす (RAS の ckpt で FTQ の ckpt 経路が M1 から働く) | 【計画】history の定義を決める |
| ifu / icache | f0-f2、block ごとに 1 回の翻訳 (M1b は Bare。tlb(I)/ptw(I) と ITLB miss の再送は M2)、granule ごとの fetch の PMP (F.5)、miss でブロックする、tag からの再送、fill 1 本、任意の event で再提示 | early restart、prefetch、2 本目の fill、redirect の fast path |
| extract | x0/x1、1 サイクルに 1 block、V1-V6 | 2 block からの取り出し (【計画】、§F.7)、未予測 RET の訂正 |
| 構成 | cfg_w2 で `FETCH_BYTES=16`。cfg_w4 (`32`、4 lane) は elaborate でき、rv64ui のサブセットが通る | M3 の sweep で `FTQ_N` を両構成 32 に決めた。他の front end のサイズは据え置き (§F.2) |

- H 拡張 (V=1 の 2 段翻訳、`gpa` 付きの guest page fault) は、tlb(I)/ptw(I) の内部変更として M5 で入る。ifu の契約は変わらない。
- 発火カウンタ (§5.15) に出す event: `bp_taken_bubble`、`ftq_full`、`ftq_empty_ifu_idle`、`itlb_miss`、`ic_miss`、`ic_fill_busy`、`fbq_full`、`x_cut_block_end`、`pd_redirect[V1..V5]`、`fetch_fault_stall`、`dq_full`。M1b ではモジュールごとの `o_ev_*` 出力として出す: `bpu.o_ev_taken_bubble`、`ftq.o_ev_full`、`ifu.o_ev_fbq_full`/`o_ev_ftq_empty_idle`/`o_ev_fault_stall`、`icache.o_ev_miss`/`o_ev_fill_busy`、`extract.o_ev_cut_block_end`/`o_ev_dq_full`/`o_ev_pdr[5]` (V1..V5、`o_pdr` と一緒に登録)。`itlb_miss` は M2。いくつかは状態からの組合せであり、§4.5 の「登録済みの `o_perf`」にするための登録を各モジュールが持つか core top がまとめて持つかは決めていない (top は配線だけ、§4.3)。checker の出力は `ftq.o_chk` (1 bit、`chk_ftq`) と `extract.o_chk` (4 bit、`chk_fetch_stream`) である。boot と bench で V1、V2、V4 が 0 のままなら、aliasing を起こす directed test (自己書き換えと FENCE.I で予測と内容をずらす) を足す。straddle と cross-page fault、PMP の granule 境界にも directed test を用意する。

### F.12 旧コアとの差異 (trace diff)

trace diff に現れうる差異 (D4。推定のものは、M2 の前に golden 上の directed test で確かめる。front end が防ぐバグ類は付録 §F):

- 不正な RVC の tval: 新コアは 16 bit の符号、golden は 0 (MASK)。
- straddle の上半分が fault する場合: 新コアは pc+2 を tval として trap する。golden は fault を見落とす (推定)。directed test は「page 境界をまたいで未 map の page に入る 32-bit 命令」。
- dword 内に PMP 境界がある fetch: 新コアは granule 単位で判定する。golden は dword の先頭でしか判定しない (推定)。
- `executable=0` の領域 (MMIO) からの fetch: 新コアは access fault にする。golden は、PMA_FAULT=1 の構成で CLINT/UART/PLIC を backed として扱う (`imem_mmu.veryl:176-181`)。
- SFENCE.VMA の後の再 fetch: 新コアは行う。golden は行わない。trace には、古い翻訳で fetch した命令がある場合にしか現れない。
- satp の shadow と偽の ifault: 新コアは持たない (§5.10 X5)。trampoline の窓は、検証計画の allow-list で扱う。

---

## §R decode・rename・dispatch

範囲: §F の decode queue (`DQ`) の出力から、ROB/IQ/LQ/SQ (M5 以降は VU) への割り当てまで。型、kill と回復、OpClass はそれぞれ §5.1-§5.2、§5.4、§5.5 に従い、本章では再定義しない。本章が所有するモジュールは `decode`、`rename`、`free_list`、`dispatch` と、decode と rename の間の lane_queue `rq` である (extract と decode の間の `DQ` は §F が所有する)。

### §R.1 段構成と責務

```
§F の DQ (lane_queue #(XOp, ...)) --> decode[l] (d_、lane ごとの組合せ) --> rq: lane_queue #(DecOp, W_IN=FETCH_W, W_OUT=RENAME_W)
  --> rn_ 段: dispatch が take を決め、rename が lane 0..take-1 を写像し、
      同じ clock edge で RAT、free_list、rob、iq[k]、lq、sq、busy_table に書く
```

| モジュール | 保持する状態 | 主な出力 |
|---|---|---|
| `decode` | なし (csr の登録済み出力を組合せで読む) | lane ごとの `DecOp` |
| `rename` | 投機 RAT、arch RAT、(M3) checkpoint pool | lane ごとの source/宛先の写像 |
| `free_list` (int 用と fp 用の 2 instance) | pdst の循環 FIFO、head/tail | pop 窓、`o_free`、`o_head_after` |
| `dispatch` | なし (credit は各所有者が持つ) | `take`、各所有者への割り当て要求と書き込み内容 |

- 【決定】rename と dispatch は同じ段 `rn_` に置く。lane 0..take-1 について、RAT への書き込み、free list の pop、ROB の割り当て (walk 記録となる `{has_rd, cls, rd_arch, old_pdst}` と dispatch snapshot を含む)、IQ/LQ/SQ への書き込み、busy_table のクリアを同じ edge で行う。理由: RAT を書き換えた op は必ず同じ edge で ROB に載るので、walk (§R.3.4) は ROB の範囲だけで完結する。「rename 済みだが ROB に未登録」の op が存在すると、それを巻き戻す経路が別に必要になる。
- 段を足すとき (§2.1 P3) は、IQ/LQ/SQ への payload 書き込みの側に `stage_reg` を挟む。タグと credit は `rn_` で確定しているので、変わるのは IQ の ready 初期値に 1 サイクル分の wake を畳み込むことだけである。段を足すかどうかは、CP 分解で `rn_` が名指しされた場合だけ検討する (周波数は目標でない、§2.6)。【計画】(M3) 判定できず計画に残す。core 全体の synth が dynamic range select に対応しておらず走らないので、CP の分解ができていない。
- 【決定】`rq` の深さ `RQ_N` (`core_cfg`) の初期値は 2×FETCH_W とする (cfg_w2 で 4、cfg_w4 で 8)。理由: ready は登録済みの占有数から作る (§5.3 R2) ので、1 group/サイクルを維持できる最小の深さがこれである。dispatch の部分受理 (§5.3 R4) で残った lane もここに残る。

### §R.2 decode

lane ごとに `decoder` と `imm_gen` (どちらも再利用) を 1 つずつ置き、その出力と §F の `XOp` から `DecOp` を作る。中身は純関数で、lane は一様な for-generate で書く。RVC の展開は extract が済ませている (§F)。旧 `decode.veryl` (改名後は `v14_decode`) は instantiate せず、decoder 出力から record への詰め替えを移植する (§4.4: 新コアは `src/v14/` に依存しない)。

入力は §F の `XOp` (§F.2) で、decode は次のように使う:

| フィールド | decode での使い方 |
|---|---|
| `insn` (展開後 32 bit), `is_rvc` | decoder に渡す。ROB に載せて retire record に使う (§5.12)。 |
| `cinsn` (RVC の元の 16 bit) | 不正な RVC の tval (§F.8) |
| `ftq`, `foff` | OpTag (§5.2) にそのまま載せる。PC が要る後段は FTQ の読出ポートで読む (§F.3)。 |
| `pred_taken` | そのまま運ぶ。fu_bru が mispredict の判定に使う (§X.8)。 |
| `pc` | 使わない。PC 相対の値 (AUIPC、リンク、分岐の target) は fu_bru が計算する (PC の読み手は §F.3) ので、PC を即値に畳まず、`DecOp` にも載せない。 |
| `exc: ExcRec` | fetch fault (cause 1/12/20)。gpa/gva を含む。 |

`DecOp` (rq に積む record。幅は `core_types` が決める):

| フィールド | 内容 |
|---|---|
| §F 由来のフィールド | `insn`, `is_rvc`, `ftq`, `foff`, `pred_taken` |
| `cls: OpClass` | `opclass_pkg::op_class()` の結果 (§5.5) |
| `sret`, `fence_i` | xRET の種類 (1 = SRET、0 = MRET。`cls.flush == XRET` のときだけ意味を持つ) と、retire 時に icache を invalidate する印。dispatch が ROB エントリ (`RobEnt`) にそのまま写す (§C.1.1) |
| `uop` | FU 固有の op 符号 (`UOP_W` = 7 bit)。ALU/MUL/DIV は `alu_pkg::AluOp`、FP は `fpu_pkg::FpuOp`、BRU/SYS/LOAD/STORE/ATOMIC は `opclass_pkg` の小さな enum と struct (`BruOp`、`SysUop`、`LdUop`、`StUop`、`AmoUop`、§5.1)。 |
| `rs1`, `rs2`, `rs3` | `ArchSrc {used, rcls: RegClass, arch: logic<5>}`。rs3 を使うのは FMA だけ。 |
| `dst` | `ArchDst {has_rd, rcls, arch}` |
| `imm` (32 bit), `rm` | 即値の下位 32 bit (符号拡張して使う)、命令の静的な丸めモード。CSR 命令は `{uimm, csr}` を `imm[16:12]`、`imm[11:0]` に詰める。 |
| `exc: ExcRec` | fetch の例外があればそれ、無ければ decode の例外 (DC3) |

規則:

- DC1. 特権・状態に依存する合法性 (§5.5 の【決定】) の規則表は §C.8 が所有し、decode はそれを実装する。入力は csr の登録済み出力 (priv、V、mstatus/hstatus の TVM/TSR/TW/VTVM/VTSR/VTW/FS/VS、frm、*counteren、menvcfg/senvcfg の CBIE/CBCFE/CBZE (CBO の有効化) と STCE) と、`csr_pkg` に追加する CSR 属性表 (§C.8) だけで、どちらも組合せで読む。csr と csr_pkg への変更は追加だけで済む (§4.4)。lane ごとに同じ関数を for-generate で並べ、lane 0 だけの検査は無い。旧コアは同じ検査の一部を commit 時に head だけで行っていたので、slot 1 を通った op は検査を逃れた。
- M1b の decode が実装する合法性 (§C.8 の M1b 行): CSR の存在 (`csr_pkg::csr_exists`)・最低特権 (`addr[9:8]`)・読み出し専用への書き込み、HS-mode で TVM のときの satp アクセス、MRET の特権と SRET の特権 + TSR、HS-mode で TVM のときの SFENCE.VMA/SINVAL.VMA、SYSTEM funct3=000 の未定義符号化 (ECALL、EBREAK、MRET/SRET、WFI、SFENCE/SINVAL 系、WRS 以外)、vector 命令すべて (DC6)、M1b の build が持たない op クラス (下の【決定】)。読む csr 出力は `i_priv`、`i_virt`、`i_mstatus_tsr`、`i_mstatus_tvm` の 4 本だけで、残りの入力は M2 で足す。counteren は検査しない (再利用する csr は値を持つだけで強制しない。§C.8 の M2 行)。
- 【決定】(M1b、cold-reader gate) M1b の decode は、その build に実行する unit が無い op クラスをすべて不正命令 (cause 2) にする: F と D (演算、FP の load/store、fflags/frm/fcsr の CSR)、A 拡張 (LR/SC、AMO、amocas)、CBO、H 拡張 (HLV/HLVX/HSV、HFENCE/HINVAL、hypervisor と VS の CSR)、V の CSR。決めるのは decode の `illegal` 関数 1 か所だけで、他のモジュールに「この build はこの op を持たない」という条件を書かない。理由: unit の無い op を通すと、行き先の無い FU 種別 (§3.5 の bit 14) か、受け手の無い memory op になり、黙って wedge するか誤った値で retire する。不正命令にすれば trace の上で golden との差としてすぐ見える。M2 で各 unit を入れるときに、その分の拒否を外す。
- decode のポート (§R.6): DQ の出力 lane (`i_valid`/`i_xop`) を組合せで `DecOp` にし、`i_rq_ready` (rq の登録済み ready) が立っていれば全 valid lane を `o_dq_take` で取る (group は全部動くか動かないか)。`rq` (`lane_queue`) は core top が instantiate する。
- 【決定】decode は live な csr 出力をそのまま読み、shadow を持たない。理由: csr の出力が変わるのは、flush を伴う retire、trap、xRET、割込みのいずれかだけである。どれも次のサイクルに `kill.valid` を立て、そのとき DQ、decode、rq にいる op をすべて捨てる (§5.4 の消費者表)。したがって生き残った op が decode で見た状態は、その op の commit 時の状態に等しい。
- DC2. rm=DYN で frm が予約値 (101-111) の FP 命令は不正命令にする (非特権仕様の規定)。frm も commit 済み状態なので、上の【決定】と同じ理由で decode で判定してよい。静的な予約 rm は §C.8 の表にある。
- DC3. fetch fault を持つ lane は decoder の出力を使わず、`fu=NONE` に例外を付けた op にする (§5.5)。decode が作る例外は、不正命令 (tval は `insn`、RVC なら `cinsn`、§F.8)、仮想命令、ECALL (cause は priv と V から決める)、EBREAK (tval は `trap_unit` が epc にする、§C.3) の 4 種類。fetch と decode の両方に該当すれば fetch fault を取る。fetch fault はどの decode 時の例外よりも優先順位が高いので、decode は `exc_prio` を呼ばない (§5.8 の【決定】)。
- DC3a (FU のオペランド規約。所有者 `decode`、読み手は FU と `exec_port`): 使わない rs1 は 0 として読み、使わない rs2 は `imm` (符号拡張) として読む。AUIPC は BRU で実行するが分岐ではなく、mispredict しない。それでも resolve record (not-taken、`next_pc = pc + len`) を書くので、commit は `fu == BRU` の全 op の次 PC を resolve record から取る (§X.8、§C.2.3)。
- DC4. `has_rd = (rd を書く命令) && !(rcls == INT && arch == 0)`。加えて `fu == NONE ⇒ has_rd = 0`。x0 の特例はこの式だけにある (§R.3.1)。
- DC5. 非 control op の `pred_taken` は 0 である (§F の不変条件 X1)。decode はこれを `chk_*` に出すだけで、設計論理では使わない。
- DC6. M1-M4 は VU を持たないので、decode は OP-V と vector の load/store をすべて `NONE` + 不正命令にする (§V.1 の【決定】)。dispatch 側から見た要求は「VQ の credit が 0 の構成に `fu = VEC` の op を流さない」ことで、流すと dispatch が止まり続ける。
- DC7. CBO (Zicbom/Zicboz): cbo.clean/flush/inval と cbo.zero は `fu = STORE` の op にし (§5.5)、`budget.SQ` を持つ。CBIE/CBCFE/CBZE による合法性 (不正命令か仮想命令か) は DC1 の表 (§C.8) で判定する。その後の処理 (翻訳と権限検査、cbo.zero の `sb` 経由の書き込み) は §L が持つ。

### §R.3 rename

#### §R.3.1 RAT の形

- 【決定】投機 RAT と arch RAT は、どちらも `{rcls, arch}` (6 bit) で引く 64 エントリの表とし、中身は `PReg.idx` とする。理由: group 内の依存比較、walk、checkpoint を、int と fp を区別しない 1 本の for-generate で書ける。また、同じ arch 番号の int と fp を取り違える経路が構造的に無い。旧コアは `rat` と `rat_fp` に分かれ、fp の rename は lane 0 だけだった。
- reset 時の写像は `{c, a} → a` とする (各クラスの pdst 0..31)。int の pdst 0 は x0 専用で、free list に入らず、どの WB も書かない (DC4 により x0 は rename されない)。`prf` も `busy_table` も pdst 0 を特別扱いしない。reset 値 0 と ready=1 が永久に保たれるだけである。理由: x0 の特例を rename の 1 式に閉じ込めるため。旧コアでは PRF[0] への書き込みと ready のクリアが別々の場所で壊れた。
- ポート:

| ポート | 本数 | 用途 |
|---|---|---|
| 投機 RAT 読み出し | 4×RENAME_W | rs1, rs2, rs3, 旧 rd |
| 投機 RAT 書き込み | RENAME_W | rename と walk が共用する (§3.2 の WALK_W = RENAME_W) |
| 投機 RAT 全面書き込み | 1 | full kill で arch RAT をコピーする。M3 では checkpoint の restore も |
| arch RAT 書き込み | COMMIT_W | retire (§R.3.6) |

- 書き込みは、エントリごとに decode した 1 か所で行う。`for e in 0..64` の本体で、そのエントリを書く lane を選ぶ (§5.15、シミュレータの単一 slot 経路に乗る)。

#### §R.3.2 group 内の依存解決

lane l (0..take-1) について、RAT の edge 前の値を読み、より古い lane j<l の書き込みで上書きする。j の昇順に適用するので、最も若い j が勝つ。

```
wr[l]  = (l < take) && has_rd[l]                      // key = {rcls, arch}
for l, s:  src_p[l][s] = RAT[src[l][s]]; src_grp[l][s] = 0
           for j in 0..l: if wr[j] && dst[j] == src[l][s] { src_p[l][s] = pdst[j]; src_grp[l][s] = 1 }
for l:     old_p[l] = RAT[dst[l]]
           for j in 0..l: if wr[j] && dst[j] == dst[l] { old_p[l] = pdst[j] }
for e:     RAT_next[e] = pdst[最も若い l : wr[l] && dst[l] == e]   (該当が無ければ保持)
```

- 連鎖は lane 方向に O(RENAME_W) で、W ≤ 4 である。エントリ方向の直列リデュースではない (§5.15)。
- `src_grp = 1` の source は IQ の ready 初期値を 0 にする (§R.5.3)。その pdst の busy_table の値は前の持ち主のものなので読まない。
- `pdst[l]` は free_list の pop 窓から選ぶ。添字は、同じクラスで pop する lane のうち l より前にあるものの数 (lane 順の prefix) である (§R.4)。

例 (cfg_w4。SQ の credit が 0、int の pop 窓が p40, p41, ...、fp の pop 窓が p33, ... とする):

| lane | 命令 | source の写像 | 宛先 → 新 pdst (old_pdst) | 需要 | ok |
|---|---|---|---|---|---|
| 0 | `add x5, x1, x2` | x1, x2 は RAT | x5 → p40 (old = RAT[x5]) | ROB, iq_int, INT_RD | 1 |
| 1 | `fcvt.d.l f1, x5` | x5 → p40 (`src_grp`、ready 0) | f1 → fp p33 (old = RAT[f1]) | ROB, iq_fp, FP_RD | 1 |
| 2 | `add x5, x5, x5` | x5 → p40 (`src_grp`) ×2 | x5 → p41 (old = p40) | ROB, iq_int, INT_RD | 1 |
| 3 | `sd x5, 0(x2)` | x5 → p41 (`src_grp`) | なし | ROB, iq_m, SQ | 0 (SQ の credit) |

take=3 となり、lane 3 は rq に残る。RAT は x5 → p41 (lane 2 が勝つ)、f1 → p33 に更新される。int の head は 2、fp の head は 1 だけ進む。snapshot の `fl_int` は lane 0 が head+1、lane 1 が head+1、lane 2 が head+2 である。

#### §R.3.3 投機 RAT の書き込み優先順位

1 サイクルに投機 RAT を書く要因は 1 つだけで、優先順位は full kill (arch RAT をコピー) > (M3) checkpoint の restore > walk > rename である。kill.valid のサイクルと walk 中は、dispatch が take=0 にする (§R.5.2)。このため、rename の書き込みが優先順位に負けて黙って捨てられることは無い。旧 `rat.veryl` では、restore のサイクルに rename の書き込みが失われる形を、外側のゲート (`!any_redirect`) が隠していた。

#### §R.3.4 walk

- 起動: 部分 kill で `ckpt_v = 0` のとき。M1 ではすべての部分 kill がこれにあたる。順序づけは `rob` が持つ (§C.1.5): kill が見えるサイクル K の edge で、`rob` は tail を `next(keep)` にし、K+1 から毎サイクル、旧 tail から keep の直後までのエントリを若い順に WALK_W 個ずつ `o_walk[WALK_W] {valid, cls, rd_arch, old_pdst}` に登録済みで出す (has_rd=0 のエントリは valid=0 の lane)。終わるまで `rob.o_walk_busy = 1`。範囲の走査を `rob` が持つのは、ROB_N と tail を知っているのが `rob` だけだからである (§2.1 P2)。walk 中は割り当てが起きないので、巻き戻した tail より先のエントリは上書きされない。
- 適用: rename は、valid な walk lane (`WalkLane {valid, cls, rd_arch, old_pdst}`。`cls` は `rob` がエントリから埋める) を `RAT[{cls, rd_arch}] := old_pdst` で書く。バッチの中では lane 0 が最も若く、番号の大きい lane ほど古い。同じバッチの中に同じキーが複数あれば、より古いエントリ (番号の大きい lane) が勝つ。若い順に戻していくので、最後に書かれた値が keep 時点の写像になる。has_rd=0 のエントリも 1 枠を消費する (詰めるかどうかは §C.1.5 の【M3 で決定】)。
- free list、LQ、SQ は walk を待たない。K の edge で snapshot の値に巻き戻る (§5.4 T5)。busy_table には触らない。
- 終了と再開: 殺されたエントリ数を N とすると、walk は K+1 から ceil(N/WALK_W) サイクルかかり、take の再開は K + 1 + ceil(N/WALK_W) である (N=0 なら K+1)。
- full kill は walk に優先する。walk を打ち切り、arch RAT をコピーする (1 サイクル)。
- §5.4 T9 (walk 中に届いた部分 kill を捨てる) は、kill を生成する側で守る。`flush_ctrl` は `rob.o_walk_busy` の間と kill の直後のサイクルには部分 kill を採用せず、その resolve は commit の backstop (T8) に任せる (§C.4)。rename だけが kill を無視すると、ROB/LQ/SQ/free list は巻き戻るのに RAT だけが戻らない状態になる。

遅延の見積もり。walk は front end の refetch と並行して進むので、露出するのは refetch した op が rn_ に着いた時点で残っている分だけである。

| 構成 | WALK_W | N=10 | N=20 | 最悪 (N = ROB_N-1) | refetch で隠れる N の目安 |
|---|---|---|---|---|---|
| cfg_w2 | 2 | 5 サイクル | 10 | 32 | ≤ 14 |
| cfg_w4 | 4 | 3 | 5 | 32 | ≤ 28 |

「隠れる N」は、§F.9 の見積もり (M1 で Redirect から refetch した op が rename に着くまで約 8 サイクル) から、K+1+ceil(N/WALK_W) ≤ K+8 を解いた値である。旧コアでは redirect から rename までが 4.01 サイクル、commit 時 replay 1 回あたりに殺されるエントリが約 9.94 だった (ROB 32、`doc/phase14_frontend_deep_ooo_plan.md:1453-1460`)。【決定】(M3、U22) NUM_CKPT は W2 4、W4 8 (値と測定は §3.3)。walk に待たされた dispatch のサイクル (`disp.walk_stall`) は 5.15 boot で W2 が 199,290 (0) から 28,216 (4)、W4 が 128,544 (0) から 20,715 (8) に減った。

#### §R.3.5 checkpoint pool (M3)

M1-M2 には pool の論理が無かった。M3 で入れた (`NUM_CKPT` は W2 4、W4 8、§3.3)。`NUM_CKPT=0` は今も合法な値で、そのとき pool の for-generate は空になり、`Kill`、`DispSnap`、`RenOut` の `ckpt_v` は 0 に固定される。

- 【決定】(M3) 割り当て: 1 group に 1 個とする。group の中で最古の `fu == BRU` の op が、最小番号の空き slot を取る (空き slot の順位比較で選び、lane をまたぐ直列の鎖を作らない)。保存する像は「その lane l* までの書き込み (自分の rd を含む) を反映した投機 RAT」の 1 本で、§R.3.2 の上書き連鎖の lane l* 時点の値 (lane ≤ l* の書き込み) から作る。dispatch は、checkpoint を持つ BRU の op より後ろにある BRU の op の手前で group を切る (§R.5.2 の切断理由 4、`DispPerf.cut_ck`)。理由: BRU の lane ごとに slot を割り当てる形 (M3 準備で作った最初の形) は、lane ごとの RAT 像 W×64 本の mux を毎サイクル作り、W4 で `NUM_CKPT=8` のシミュレーションが約 1/2-1/3 の速度に落ちた。1 group 1 個なら像は 1 本 (64 エントリ × W lane の比較) で済む。IPC の差は W2 の `NUM_CKPT=4` で 9.7k サイクル (+0.06 %、lane ごと 15,657,140 対 1 group 1 個 15,666,863) だった。
- 割り当てる対象はすべての BRU の op で、確信度は見ない。
- 枯渇: rename を止めない。その op は `ckpt_v = 0` のまま、walk で回復する (§5.4)。枯渇は `RenPerf.ck_none` として数え、W2 と W4 の boot で定常的に発火する (§3.3)。
- pool が保存するのは RAT の像だけである。free list の head と、LQ/SQ/FTQ/barrier の巻き戻し位置は、walk のときと同じく `rob` の dispatch snapshot から `Kill` が運ぶ (§5.4 T5、T6)。
- restore: `Kill.ckpt_v = 1` なら、K の edge で投機 RAT を pool から 1 サイクルで戻す。投機 RAT の書き込みの優先順位は full kill > restore > walk > rename である。`rob` は `ckpt_v = 0` の部分 kill のときだけ walk する。
- 【決定】(M3) 解放: 持ち主の op が mispredict せずに resolve したとき (WB packet のタグと slot の持ち主のタグを比べる)、kill で殺されたとき、restore に使われたとき。full kill ではすべて解放する。retire では解放しない。理由: checkpoint が要るのは持ち主自身の mispredict だけなので、正しく resolve した時点で返せる。mispredict したが部分 kill が採用されなかった op は、commit の backstop の full kill まで slot を持ち続ける。pool は kill の消費者である (§5.4)。
- 不変条件 (所有者 rename、`chk_rename`): bit 2 は「keep が持っていない slot を restore した」、bit 3 は「keep が slot を持つのに部分 kill が walk した」。M3 で見つけたバグ: 像の範囲を lane ≥ l* (`tree_prefix_or(ck_req)`) としていた。正しくは lane ≤ l* (`~(prefix_or << 1)`) で、`test_rename` の参照モデルが 146 サイクル目に RAT の重複 (bit 0) で検出した。

#### §R.3.6 retire 側の更新

commit が retire させた lane l (§5.12 C3) ごとに、`RenCm {retire, has_rd, cls, arch, pdst, old_pdst}` を受け取る。commit はこの 1 本の配列 `o_ren_cm[COMMIT_W]` を rename (`i_cm`) と 2 つの `free_list` (`i_rel`) の両方に配る (§C.2.4)。arch RAT は `arch_RAT[{rcls, arch}] := pdst` で更新する (同じキーなら若い lane が勝つ)。old_pdst は該当クラスの free_list に push する。trap や replay で終わる op は retire しないので、何もしない。その op の pdst は full kill で回収される (§R.4)。

不変条件 (所有者は rename):

- 投機 RAT と arch RAT は、どちらも同じ pdst を 2 つの arch に写さない (checker: RAT の重複マッピング)。
- 投機 RAT が写している pdst は、そのクラスの free list の空き区間 `[head, tail)` に含まれない (checker: free list の漏れ)。
- walk が終わった時点の投機 RAT は、keep を rename した直後の投機 RAT に等しい。

### §R.4 free_list

レジスタクラスごとに 1 instance を置く。エントリ数は `core_types` が導出して出す定数 `FREE_INT_N`/`FREE_FP_N` (= `PRF_<cls>_N - 32`) で、`free_list` は PRF のサイズを直接参照しない (§2.1 P2、§3.3)。以下ではこれを `FREE_N` と書く。中身は循環 FIFO で、中身は `PReg.idx`、ポインタは `FlPtr {wrap, idx}`。reset 時には pdst 32..PRF_N-1 が入っており、head=0、tail=FREE_N (満杯) である。cfg_w2 の FREE_N は int 64 / fp 32、cfg_w4 は int 128 / fp 64。

| ポート | 本数 | 契約 |
|---|---|---|
| pop 窓 `o_pop[k]` | RENAME_W | `entries[head + k]`。登録済みの配列を組合せで読む。 |
| `o_head_after[k]` | RENAME_W+1 | k 個 pop した後の head。dispatch snapshot に使う。 |
| `o_free` | 1 | `tail - head` (登録済み)。dispatch の credit。 |
| `i_pop_n` | 1 | rn_ で実際に pop する数 (受理した lane のうち、このクラスの宛先を持つものの数。dispatch の `o_pop_n_int`/`o_pop_n_fp`)。 |
| push `i_rel` | COMMIT_W | commit の `o_ren_cm[COMMIT_W]: RenCm` (§C.2.4)。retire し、`has_rd` を持ち、自分のクラスの lane の old_pdst を、lane 順に tail から詰める。 |
| `i_kill` | 1 | §5.4 |

巻き戻しの代数。旧 `free_list.veryl:148-174` を一般化し、n_inflight は持たない:

- 部分 kill (checkpoint の有無によらない): int の instance は `head := kill.fl_int`、fp の instance は `head := kill.fl_fp`。
- full kill: `head := tail - FREE_N`。同じサイクルに commit は無い (§5.4 T4)。
- それ以外: `head := head + i_pop_n`。tail は push 数だけ進み、kill とは独立。

正しさの根拠: pop は op の順に、push は retire の順 (= op の順) に起こる。したがって「pop されたが、まだ push で埋め戻されていない区間」`[tail - FREE_N, head)` には、rename 済みで未 retire の op が持つ pdst がちょうど順に並んでいる。部分 kill は「keep を割り当てた直後の head」に戻すだけで、keep より若い op の pdst がすべて空きに戻る。旧コアが別に持っていた n_inflight は、同じサイクルの push 数を引き忘れる bug を起こした (`free_list.veryl:160-166` のコメント)。この式ではその種の bug は生じない。

- head と tail は、それぞれ 1 サイクルに 1 回だけ代入する (旧 `free_list.veryl:12-16` の NBA 規則)。push の書き込みはエントリごとに decode した 1 か所で行う。
- 不変条件: `0 ≤ tail - head ≤ FREE_N`。同じ pdst が空き区間に 2 回現れない (checker: free list の重複)。

### §R.5 dispatch

#### §R.5.1 credit と需要

credit はすべて所有者の登録済み出力であり、dispatch 自身は数を持たない (§5.3 R2)。

| 資源 | 所有者の出力 | 1 op あたりの需要 (`OpClass.budget` と `fu` から) |
|---|---|---|
| ROB | `rob.o_free`、`rob.o_alloc_tag[RENAME_W]` | すべての op に 1 |
| IQ k | `iq[k].o_free` | `fu ∉ {NONE, VEC}` なら、その fu を実行する IQ に 1 |
| LQ / SQ | `lq.o_free`/`sq.o_free`、`o_alloc_tag[RENAME_W+1]` | budget.LQ / budget.SQ |
| (credit ではない入力) `ld_barrier` の通し番号 | `lq.o_bar_after[RENAME_W+1]`、`lq.o_bar_ret` (§L.10) | `ld_barrier` op の数 (snapshot と load の `bar_w`、`obey_fence` に使う) |
| pdst | `free_list[c].o_free`、pop 窓 | budget.INT_RD / budget.FP_RD |
| VU | VU の dispatch FIFO の登録済み空き `o_alloc_rdy` (M5、§V の VA1) | budget.VQ (1 group に 1 まで、§3.4) |
| checkpoint | pool の空き数 (M3) | budget.CKPT |

- 【決定】ある FuKind を実行できる issue ポートは、すべて同じ IQ に属する (§X.2 の構成制約。`core_cfg` の FU トポロジ表 `PORT_FU`/`PORT_IQ` (§3.6) に対して elaborate 時に検査する)。理由: op の行き先 IQ が `fu` だけで決まるので、take の計算が IQ 内のポート選択 (§X.3) を待たずに済む。

#### §R.5.2 take と group の切断

```
d[l][r] = lane l の資源 r への需要 (上表)
P[l][r] = Σ_{j≤l} d[j][r]                              // lane 方向の prefix (W ≤ 4)
ok[l]   = valid[l] && (∀r: P[l][r] ≤ credit[r]) && !cut_struct[l]
take    = lane 0 から連続して ok である lane の数        // prefix-AND
take    = 0   if kill.valid || rob.o_walk_busy
```

group を切る理由。lane l で ok[l]=0 になった最初の理由を、理由ごとの event として `o_perf` に出す (§5.15。旧 HPM の sel 4 にあたる)。

1. ROB、IQ k、LQ、SQ、pdst (クラスごと) の credit 不足。
2. 2 つ目の VEC op、または VU が ready でない (M5)。
3. (欠番) amocas.q の 2 宛先による切断。U24 で amocas.q は rd+1 を in place で書く 1 宛先の op に決まった (§5.5) ので、`budget.PAIR_RD` を使う op は無く、この切断も無い。
4. (M3) 1 group あたりの checkpoint 割り当て数の上限 (§R.3.5)。【決定】(M3) 上限は 1 で、checkpoint を持つ BRU の op の後ろにある BRU の op の手前で切る。event は `DispPerf.cut_ck` (W4 の 5.15 boot で `NUM_CKPT=8` のとき 622,528 サイクル)。

切らないもの: 例外付きの op、nonspec、alone、flush を伴う op。これらは IQ の select 条件 (§X.3) と commit の group 関数 (§5.12) が扱う。rename と dispatch に op の種別リストを書かない (§5.5 の不変条件)。旧コアの slot-1 可否リスト (`heliodor_core.veryl:4800-4810`) にあたるものは存在しない。

#### §R.5.3 割り当てと書き込み

lane l < take について、すべて同じ edge で次を行う。タグは所有者が出した値をそのまま使い、dispatch が `next()` を計算することはない (リングのサイズを知るのは所有者だけ、§2.1 P2)。

- ROB: タグは `rob.o_alloc_tag[l]`。lane ごとに `RobAlloc {done, ent: RobEnt, exc, snap: DispSnap}` を渡す。`ent` は §C.1.1 の表のうち dispatch が書く列で、commit 用の class (`fu`, `drain`, `flush`, `alone`, `csr_wr`, `effect`, `is_rvc`, `sret`, `fence_i`。最後の 2 つは `DecOp` からそのまま写す)、rename 情報 (`has_rd`, `cls`, `rd_arch`, `pdst`, `old_pdst`。walk 記録を兼ねる)、OpTag の `lq`/`lq_v`/`sq`/`sq_v`/`ftq`/`foff`、`insn` である。`recovered` は `rob` が割り当て時に 0 にする。例外 (`exc`) はエントリに書かず、`rob` が `exc_q` の木に入れる (§C.1.2)。PC は書かない (§F.3)。
- dispatch snapshot (§5.4 T6): `{lq_tail, sq_tail, fl_int, fl_fp, bar_seq}` は、lane l までの割り当てを済ませた後の値で、`lq.o_alloc_tag[P[l][LQ]]`、`sq.o_alloc_tag[P[l][SQ]]`、`free_list[c].o_head_after[P[l][c]]`、`lq.o_bar_after[P[l][BAR]]` (lane l までの `ld_barrier` op の数、§L.10) から取る。ROB の割り当てと同じ edge で書くので、ROB にいる op は必ず snapshot を持つ。
- dispatch 時完了: `fu == NONE` の op は、ROB エントリを done=1 で割り当て、例外があれば同じ edge で `exc_q` の木に入れる (§C.1.3)。IQ にも FU にも行かない (§5.5)。
- LQ/SQ: `budget.LQ`/`budget.SQ` を持つ op にタグを割り当てる。lane l の LQ タグは `lq.o_alloc_tag[P[l][LQ] - 1]`、SQ タグも同形である。load の `sq_lim` は `sq.o_alloc_tag[P[l][SQ]]`、store の `lq_lim` は `lq.o_alloc_tag[P[l][LQ]]` で、どちらも同じ表から読む (§L.3)。エントリの中身は §L が定める。
- IQ k: `fu` から決まる IQ に `IqAlloc {tag: ExTag, fu, nonspec, src[3] {en, pr}, rdy[3], obey_fence, bar_w, cold: IqCold}` を渡す。`cold` は `{uop, imm, rm, ftq, foff, pred_taken, rvc, lq, sq}`。出力は IQ ごとに詰めた slot (`o_iq[q*RENAME_W + i]` が IQ q へ向かう i 番目の op、program order) で、iq は lane が連続でなくても受け取る。IQ 内のエントリ選択とポート割り当ては IQ が行う (§X.3)。
- `bar_w` は、その load より前の lane までに dispatch した `ld_barrier` op の数で、自分自身は数えない (`lq.o_bar_after[P[l][BAR] - d_bar[l]]`)。`obey_fence = (fu == LOAD) && bar_w != lq.o_bar_ret` (§L.10)。
- LQ/SQ への割り当て record: load は `LqAlloc {ex: ExTag, fu, uop, sq_lim}`、store は `SqAlloc {rob, fu, uop, lq_lim}`。どちらも program order に詰め、queue が slot i に `o_alloc_tag[i]` を与える。
- ready の初期値: source s が `use = 0` なら 1、`src_grp = 1` なら 0、それ以外は `busy_table.prf_ready[src_p] || (同じサイクルの wake lane に src_p が出ている)`。同じサイクルの wake を畳み込まないと、その wake を取り逃がす (旧 `iq_int.veryl:677-688` と同じ規則)。
- busy_table: has_rd を持つ lane の pdst について、`prf_ready` を同じ edge で 0 にする (§X.4)。`prf_done` は M5 で最初の消費者と同時に加わり (§5.7)、そのときから同じ edge で 0 にする。

不変条件 (所有者は dispatch):

- kill.valid のサイクルと walk 中は、どの所有者にも割り当てを要求しない (checker: kill のサイクルの割り当て)。
- 受理する lane は lane 0 から連続し、受理しなかった lane は `rq` に残る (§5.3 R4)。
- 各所有者に要求する割り当て数は、その所有者が出した登録済みの credit を超えない。旧 `load_queue` は `is_full` を持っていたが割り当てには使わず (`load_queue.veryl:242` は診断 `:893` でだけ読まれ、割り当ては `:249-252` で ROB の満杯だけを見る)、LQ_N = ROB_DEPTH のときしか正しくなかった。
- `fu == NONE` の op は IQ に入らず、ROB には done=1 で入る。

### §R.6 ポートのタイミング契約 (モジュールヘッダの要約)

| モジュール | 入力 | 出力 | 契約 |
|---|---|---|---|
| `decode` | §F の DQ の出力 (登録済み)、csr の登録済み出力 | `rq.i_data` | 組合せで、状態を持たない。kill は両側の lane_queue が受ける。 |
| `rename` | `rq.o_data` (`i_valid`/`i_op`)、`i_take`、pop 窓 (`i_pop_int`/`i_pop_fp`)、`i_kill`、`rob.o_walk` (`i_walk`、登録済み)、commit の `o_ren_cm` (`i_cm`) | lane ごとの写像 `o_ren: RenOut {ps1, ps2, ps3, grp, pdst, old_pdst}` (組合せ。`i_take` に依存しない) | 投機 RAT は rn_ の edge で、優先順位 §R.3.3 に従って 1 回だけ書く。 |
| `free_list` #(CLS) | `i_pop_n`、`i_rel[COMMIT_W]`、`i_kill` | pop 窓 `o_pop[RENAME_W]` と `o_head_after[RENAME_W+1]` (登録済みの配列とポインタから組合せ)、`o_free` (登録済み) | head と tail はそれぞれ 1 サイクルに 1 回だけ代入する。full kill では head := (次の) tail - N。 |
| `dispatch` | `rq.o_valid`/`o_data`、rename の `RenOut`、各所有者の credit と割り当て表 (登録済み: `i_rob_free`/`i_rob_tag[RENAME_W]`、`i_iq_free[N_IQ]`、`i_lq_free`/`i_lq_tag`/`i_lq_bar[RENAME_W+1]`、`i_bar_ret`、`i_sq_free`/`i_sq_tag`、`i_fl_*_free`/`i_fl_*_head`)、`i_bt_rdy[3l+s]`、`i_wake[WB_N]`、`i_kill`、`i_walk_busy` | `o_take` (rq と rename へ)、`o_pop_n_int/fp`、`o_bar_n`、`o_rob_valid`/`o_rob: RobAlloc`、`o_iq_valid`/`o_iq: IqAlloc` (IQ q の i 番目の op を slot `q*RENAME_W+i` に詰める)、`o_lq_*: LqAlloc`、`o_sq_*: SqAlloc` (program order に詰め、queue が slot i に `o_alloc_tag[i]` を与える)、`o_bt_clr_v/p` | すべて組合せで、書き込みはこのサイクルの edge に起こる。take は登録済みの値だけから作る。下流の ready からの組合せ経路は無い (§5.3 R2)。 |

### §R.7 M1b と M3 で出荷するもの

| 項目 | M1b | M3 以降 |
|---|---|---|
| 段 | decode (組合せ) + rq + rn_ の 1 段 | rn_ の分割は、CP 分解で名指しされたときだけ |
| 回復 | 部分 kill は walk、full kill は arch RAT のコピー。NUM_CKPT=0。 | 【決定】(M3) checkpoint pool。1 group 1 個、NUM_CKPT は W2 4 / W4 8 (§R.3.5、§3.3)。walk は fallback として残る。 |
| walk 中の部分 kill | flush_ctrl が出さない (T8 に任せる) | 【決定】(M3、U23) M1b のまま受け入れない (§5.4 T9) |
| amocas.q の形 | M2 で決定 (U24): 1 宛先の op で、rd+1 は `atomic_unit` が in place で書く (§5.5)。rename と dispatch は変わらない | |
| VEC | dispatch しない (VQ の credit 0、DC6) | M5 で VU の alloc を接続する |
| unit の無い op クラス | F/D、A、CBO、H、V の CSR を decode で不正命令にする (§R.2 の M1b の【決定】) | F/D、A、CBO は M2 で各 unit と同時に外す。H と V の CSR は M5 |
| cfg_w4 | elaborate でき、rv64ui のサブセットが通る | ゲートの梯子をすべて通す |
| rq の深さ `RQ_N`、IQ ポート割り当て方針 | 2×FETCH_W、最小占有 (§X.3) | sweep で決める |
| group の切断 (§R.5.2) | credit 不足だけ。VEC (2 つ目と VU の ready)、`PAIR_RD`、checkpoint の切断は持たない (M1b では発生しない) | VEC は M5。checkpoint の切断 (`cut_ck`) は M3 で足した。`PAIR_RD` は U24 で不要になった |
| checker | `chk_decode` (非 control op の `pred_taken`)、`chk_rename` (RAT の重複マッピング、kill/walk 中の rename 書き込み)、`chk_free_list` (占有数、空き区間への push)、`chk_dispatch` (kill/walk 中の割り当て、credit 超過、`fu == NONE` と IQ/done の不整合)。「投機 RAT が写す pdst は free list の空き区間に無い」はモジュールをまたぐので、core top (統合の stage g) に置く | |

---

## §X スケジューラと実行

範囲: dispatch が IQ に書いた後から、WB packet が PRF・ROB・busy_table に届くまで。FU 契約は §5.6、WB・wakeup・bypass の方針は §5.7、kill は §5.4 に従う。memory pipe (§L) の中身は扱わないが、memory 側の IQ と WB 予約には本章の `iq` と `wb_resv` をそのまま使う。本章が所有するモジュールは `iq`、`busy_table`、`wb_resv`、`prf`、`exec_port`、`fu_*` と、`fu_blocking_shell`、`fp_misc` (いずれも §4.2 に登録済み、中身は §X.8) である。

### §X.1 発行パイプラインとタイミング定数

```
サイクル  S                  A = S + ISS_TO_ACC         A+1 .. A+L-1     W = A + L                 W+1
          is_: select        rr_/ex1_: PRF 読み出し     FU 内部の段      o_wb (登録済み) が WB バス  PRF から読める
          WB 枠の予約        + bypass + FU 受理                          PRF/ROB/busy に書く
          (L=1 なら wake)    iq_release                                  bypass の源
wake lane: WB サイクル W の値は W - WAKE_LEAD に、その WB ポートの wake lane に出る
```

`fu_pkg` の定数。すべての構成で共通の値を取るパラメータであり、knob ではない (§2.1 P4):

| 定数 | M1 の値 | 意味 |
|---|---|---|
| `RR_DIST` | 0 | PRF を読むサイクルから FU 受理までの距離 |
| `ISS_TO_ACC` | 1 + RR_DIST = 1 | select から FU 受理 (A) までの距離。間に `stage_reg` が 1 つある。 |
| `WAKE_LEAD` | ISS_TO_ACC + 1 = 2 | wake event から WB までの距離 |
| `PRF_WR` | 1 | WB バスに出たサイクル W の値を PRF から読めるのは W+1 から |
| `LAT_<FU>`, `is_blocking(k)` | §X.2 (ALU/BRU/SYS 1、MUL 2、DIV 36、FMA 3、FMISC 2、FDIV 4 (Phase 16 までは FMA 2、FMISC 1、FDIV 6)) | §5.6 の LATENCY と、PIPELINED でない種別 (DIV、FDIV)。`lat(k)`、`claim_off(k) = ISS_TO_ACC + lat(k)` も `fu_pkg` の関数 |
| `RESP_LAT`、`SNAP_OFS`、`LD_LAT`、`FWD_SKEW`、`SHADOW_LEN` | 2、0、2 + RESP_LAT = 4 (Phase 16 P5 までは 3 + RESP_LAT = 5)、0、FWD_SKEW = 0 | memory 側 (§5.9、§L.2、§L.5、§L.8)。LOAD/STORE/ATOMIC の `lat` は `LD_LAT` |
| `IC_RESP_LAT`、`ITLB_LAT` | 1、1 | front end (§F.2) |

導出:

- wakeup: WB サイクルが W の値を使う消費者は、W - ISS_TO_ACC に select されれば A = W となり、bypass から受け取れる。select は登録済みの ready だけを見るので、wake event は W - WAKE_LEAD に出す。pipelined FU の op をサイクル S に select した場合、W = S + ISS_TO_ACC + L なので、wake は S + L - 1 に出す。L=1 なら select と同じサイクルで、grant から組合せで出る。
- 安全条件: wake を W - WAKE_LEAD より前に出してはならない (投機 wakeup を導入するまで)。それより後に出すのは正しい。その場合、消費者は PRF から読む。
- bypass の深さ = RR_DIST + PRF_WR = 1。bypass の源は WB バス (登録済みの `o_wb`) だけで、FU 内部の中間値は使わない。そのため深さは LATENCY に依存せず、各 bypass 点の入力本数は、その source のクラスを書く WB ポートの数になる。
- 【決定】M1 は PRF の読み出しを FU の受理サイクルに置く (RR_DIST=0)。理由: bypass 点が 1 つで済み、ALU の back-to-back を保ったまま、select と PRF 読み出しの間に `stage_reg` が入る。旧コアの FP 経路では、select、PRF 読み出し、FPU の第 1 段が 1 サイクルに入っていた。RR 段を足すときは、`stage_reg` を 1 つ挟んで RR_DIST=1 とし、bypass 点を `for k in 0..=RR_DIST` で 1 つ増やす。wake のタイミングは上の式で自動的に追従する (§5.3 R6 の局所変更)。

### §X.2 構成表

#### ポート、FU、WB、PRF

cfg_w2 (2-2-2-1-2)。§5.7 で決定済みの表を、FU 単位に展開したもの:

| issue ポート | FU | LATENCY / PIPELINED | WB ポート (種別) | PRF 書込 |
|---|---|---|---|---|
| p0 | ALU, BRU, SYS | 1 / 1 | wb0 (RESERVED) | int |
| p0 | MUL | 2 / 1 | wb0 (RESERVED) | int |
| p0 | DIV | 36 (最小) / 0 | wb0 (HOLE_FILL) | int |
| p1 | ALU | 1 / 1 | wb1 (RESERVED) | int |
| p1 | FMISC | 2 / 1 | wb1 (RESERVED) | int, fp |
| p1 | FMA | 3 / 1 | wb1 (RESERVED) | fp |
| p1 | FDIV (div, sqrt, fround) | 4 (最小) / 0 | wb1 (HOLE_FILL) | fp |
| m0 | LOAD, STORE (cbo.* を含む、§5.5), ATOMIC | §L | wbm0 (load は pipe の固定レイテンシで予約、io_unit/atomic_unit は HOLE_FILL) | int, fp |

【決定】(Phase 16) FMISC は 2 段にした。変換 (`fp_cvt`) は bypass の後に展開と丸めを 1 サイクルで行っていて、周期の床の 1 つだった。1 段目で展開し、2 段目で丸める。他の FMISC の op も 2 サイクルになる。FMA (`fu_fma`) は 3 段にした。2 段目の正規化 (clz とシフト) の後で切り、3 段目で丸める (`fp_fma` の `NORM`)。加算と乗算は 2 段目で終わり、結果を 1 段待たせる。

cfg_w4 (4-4-6-2-4)。【決定】(M3、U18) BRU は p0/p1 の 2 本 (§3.2)。【決定】(M3、U20) FU の配置はこの表のまま確定する (ALU 4 本、FMA 2 本、FDIV と FMISC は各 1 本)。PRF のポート数はこの表からの導出 (下の「PRF のポート数」) なので、それも確定する。測定は表の下:

| issue ポート | FU | LATENCY / PIPELINED | WB ポート (種別) | PRF 書込 |
|---|---|---|---|---|
| p0, p1 | ALU, BRU | 1 / 1 | wb0, wb1 (RESERVED) | int |
| p2 | ALU / MUL | 1 / 1、2 / 1 | wb2 (RESERVED) | int |
| p3 | ALU, SYS / DIV | 1 / 1、36 / 0 | wb3 (RESERVED / HOLE_FILL) | int |
| p4 | FMA / FMISC | 3 / 1、2 / 1 | wb4 (RESERVED) | int, fp |
| p5 | FMA / FDIV | 3 / 1、6 / 0 | wb5 (RESERVED / HOLE_FILL) | fp |
| m0, m1 | §L (§5.9 の能力表: ATOMIC は m0 だけ) | §L | wbm0, wbm1 | int, fp |

blocking FU の LATENCY は最小値 (= leaf の固定サイクル + WAKE_LEAD) で、スケジューラは使わない (§5.6 F2)。FDIV の最小は fround の 2+2、FP の単精度 div/sqrt は 17、倍精度 div は 31、倍精度 sqrt は 32。

cfg_w4 の使用率 (M3 の手順 6、`CorePerf.iss[p]` = exec ポート p が op を受理したサイクル): W4 の N=1 boot 4 本の合計 (約 59M サイクル) で p0-p5 が 14.70M / 12.85M / 9.97M / 7.97M / 0 / 0 (25 / 22 / 17 / 13 %)、memory pipe の issue が m0 12.19M / m1 9.77M。ポートは最小占有で割り当てるので若い番号ほど忙しい。整数の 4 本は飽和しておらず、FP の 2 本は boot では使われない (カーネルに FP が無い)。FP の比率は FP の負荷で測る (U20 の sweep)。

U20 の sweep (M3 の手順 7、§3.3 と同じ測り方): FMA を p4 だけに置くと fpmm が +6.26 % 遅い (基準では p4 と p5 がそれぞれ 31 % と 30 % のサイクルで op を受理している)。p3 から ALU を外すと coremark が +1.80 % 遅く、fpmm は変わらない。どちらも減らすと遅くなるので、表どおりとした。

#### PRF のポート数 (導出)

source slot ごとに、読み得るクラスを FU から決める:

| FU | s0 | s1 | s2 |
|---|---|---|---|
| ALU, BRU, MUL, DIV, SYS | INT | INT | |
| FMA | FP | FP | FP |
| FMISC | INT/FP | FP | |
| FDIV | FP | FP | |
| LOAD | INT | | |
| STORE, ATOMIC (§L が変えうる) | INT | INT/FP | |

ポートの読出本数 = slot ごとに、そのポートの FU 集合が使うクラスの和をとり、数えたもの。書込本数 = そのクラスを書ける WB ポートの数。

| | int 読出 | fp 読出 | int 書込 | fp 書込 | bypass 比較器 (読出 slot × 源の WB ポート数) |
|---|---|---|---|---|---|
| cfg_w2 | 6 (p0 2, p1 2, m0 2) | 4 (p1 3, m0 1) | 3 | 2 | int 6×3 + fp 4×2 = 26 |
| cfg_w4 (【決定】M3、U20) | 13 (p0-p3 各 2, p4 1, m0/m1 各 2) | 8 (p4 3, p5 3, m0/m1 各 1) | 7 | 4 | int 13×7 + fp 8×4 = 123 |

cfg_w2 の値は §3.2 と一致する。この本数には、retire record の rd 値 (§5.12) と VU の scalar 読み出し (M5) の分は含まない。それらを PRF から読むと決めた場合は、§C/§V がその分を足す。

#### IQ の構成

| 構成 | IQ (番号 q) | 担当ポート | エントリ数 | source 数 | wake lane | wake 比較器 |
|---|---|---|---|---|---|---|
| cfg_w2 | iq_x (0) | p0, p1 | 24 | 3 | 3 | 216 |
| cfg_w2 | iq_m (1 = `MEM_IQ`) | m0 | 16 | 2 | 3 | 96 |
| cfg_w4 | iq_int (0) | p0-p3 | 32 | 2 | 8 | 512 |
| cfg_w4 | iq_fp (1) | p4, p5 | 24 | 3 | 8 | 576 |
| cfg_w4 | iq_m (2 = `MEM_IQ`) | m0, m1 | 24 | 2 | 8 | 384 |

- 【決定】memory 側の IQ も FU トポロジ表に含める。`N_IQ`、`IQ_N[]`、`IQ_NSRC[]` は memory IQ を含めた全 IQ を数え、新しい定数 `MEM_IQ` がその番号を表す。すべての memory pipe は `MEM_IQ` から発行する。`PORT_IQ[]` は exec ポートだけを表し、`MEM_IQ` を指さない。理由: memory 側の IQ も同じ generic `iq` の instance なので、エントリ数と source 数を同じ表で持てば構成の差が表だけに閉じるため。

- 【決定】cfg_w2 では、p1 が ALU と FP を兼ねるので、整数と FP を 1 つの IQ (iq_x) に入れる。cfg_w4 では、FuKind を担当するポートが int 側と fp 側にきれいに分かれるので、IQ を分けて source 数と比較器を減らす。どちらも同じ generic `iq` の instance で、違いは構成表だけである。
- エントリ数。初期値は IQ 合計を ROB_N の約 0.6 倍とした (旧コアは 16/32)。IQ ごとに 1 軸ずつ sweep し、IPC 曲線の膝で決めるとしていた。【決定】(M3、U21) すべて初期値のまま据え置く。sweep (§3.3 と同じ測り方): W2 の iq_x 16 / 32 は boot +0.07 % / −0.01 %、fpmm +1.8 % / +0.05 %。W2 の iq_m 8 / 24 は boot +0.17 % / −0.03 %。W4 の iq_int 24 / 48 は coremark +0.40 % / +0.34 %、boot (48) −0.04 % (IQ 満杯による dispatch の切断 `cut_iq` は 286k から 179k に減るが、その分 dispatch が空のサイクルが増える)。W4 の iq_m 16 / 32 は coremark +0.25 % / +0.51 %。W4 の iq_fp 16 / 32 は fpmm +4.8 % / −1.87 % (16 から急に悪くなる)。増やして coremark がわずかに悪化する現象は §3.4 に登録した。
- wake 比較器は「エントリ × source × wake lane」で増える。cfg_w4 は cfg_w2 の約 5 倍で、シミュレーション速度 (§5.15 の cy/s) の主要な項になる。

#### 構成制約 (`CFG_ERR` で検査、§3.5)

下の各項目は §3.5 の `CFG_ERR` の bit として検査する (最後の項目を除く)。

- ある FuKind を担当するポートは、すべて同じ IQ に属する (§R.5.1)。
- 1 つの exec ポートに載せる HOLE_FILL の FU は高々 1 つ (wb_resv の HOLE_FILL 要求者が 1 つで済む)。
- SYS を持つポートはちょうど 1 つ。BRU を持つポートは 1 つ以上。
- `op_class` が出す FuKind (NONE, LOAD, STORE, ATOMIC, VEC を除く) は、どれも 1 つ以上のポートに載っている。NONE, LOAD, STORE, ATOMIC, VEC は exec ポートに載せない。
- 各 IQ は 1 本以上の issue ポート (`MEM_IQ` なら memory pipe) を持つ。`PORT_IQ[p]` は `MEM_IQ` 以外の有効な番号である。
- WB ポートが書けるクラスは、そのポートの FU の宛先クラスの和である (これは FU 集合からの導出であり、構成の検査ではない)。

これらの表は `core_cfg` (§3.6) の FU トポロジ表 `PORT_FU: FuSet [ISSUE_W]`、`PORT_IQ: u32 [ISSUE_W]`、`N_IQ: u32`、`MEM_IQ: u32`、`IQ_N: u32 [N_IQ]`、`IQ_NSRC: u32 [N_IQ]` で表し、構成によって変わるのはこれらの値だけである。

- 【決定】トポロジ表は M1b から最終形の FU 集合を持つ。M1b が instantiate するのは必要な FU だけで、残りは表の上で予約された枠とする (§X.12)。理由: 上の制約 (どの種別にも行き先がある、SYS は 1 本、HOLE_FILL は 1 つ) の検査が、最終形の FU 集合に対して働く必要があるため。
- 【決定】(M1b、cold-reader gate) 上の決定を、ポートの本数と IQ の割り当ては最終形のまま、FU 集合は「その build が作る FU だけ」に改める。M1b の `PORT_FU` は cfg_w2 が p0 = {ALU, BRU, SYS, MUL, DIV}、p1 = {ALU}、cfg_w4 が p0-p3 は上の表のとおりで p4/p5 は空集合 (FU を持たず、iq_fp (1) には op が来ない) とする。`ISSUE_W=6` と `PORT_IQ` は変えない。FP の FU を入れる M2 で p1 (cfg_w2) と p4/p5 (cfg_w4) に FMA、FMISC、FDIV を戻し、§3.5 の bit 11 と bit 14 を広げる (M2 統合で実施。bit 11 の意味を「memory 系と NONE を載せない」に改め、HOLE_FILL の FU を 1 つに限る項目を bit 18 として戻した)。理由: build が作らない FU 種別を表に載せると、その種別の op の行き先があるように見えるのに受け手が無く、decode の拒否 (§R.7) と表が食い違う。ポートの本数と IQ を残すのは、W4 の 6 ポートの WB、bypass、PRF の配線を M1b から elaborate し続けるためである。

### §X.3 iq

汎用の issue queue。ポート数、エントリ数、source 数は構成表から読む (サイズを所有するのは iq、§2.1 P2)。

エントリの中身は 2 つの配列に分ける:

| 配列 | フィールド | 読み方 |
|---|---|---|
| hot (毎サイクル全エントリを走査) | `state` {FREE, WAIT, ISSUED}、`port`、`tag: ExTag`、`fu`、`src[N_SRC]` {use, pr: PReg, rdy}、`nonspec`、(memory 側の load) `obey_fence` と `bar_w` (§L.10) | wakeup、select、kill |
| cold | `uop`、`imm`、`rm`、`ftq`/`foff`、`pred_taken`、(memory 側) LQ/SQ タグなど | select された 1 エントリだけを読む |

【決定】hot と cold を別配列にする。理由: 毎サイクル全エントリを舐めるのは hot だけで、cold はポートごとに 1 回の動的読み出しで済む (シミュレーション速度。§5.15)。

エントリの寿命:

```
FREE --(dispatch の割り当て)--> WAIT --(select)--> ISSUED --(iq_release)--> FREE
任意の状態 --(killed(kill, tag.rob))--> FREE
```

- `iq_release[p] = {valid, entry}` は、そのポートの受理段 (exec_port/mem_pipe) が、op と一緒に運んできたエントリ番号で返す。M1 では FU (または pipe) の受理と同義である (§5.7)。release は再試行も拒否も無く、返されたエントリは次のサイクルから FREE である。
- 投機 load-hit wakeup を後で足すとき (M3 では入れず、V 段からの非投機の wake を採った、§5.7 の U26) の追加は、入力 `i_cancel[p] = {valid, entry, src mask}` (ISSUED から WAIT に戻し、指定された source の rdy を落とす) と、`iq_release` の定義の変更 (投機が確定してから解放する) で済む。これを局所変更にするため、次を M1 から保証する: (a) payload は release まで保持する、(b) source の rdy は 1 本ずつ立て下げできる、(c) エントリ番号が select から受理まで op と一緒に運ばれる、(d) grant と release は別のポートである、(e) `o_free` は FREE の数だけを数える。dispatch と FU 契約は変わらない。busy_table には、取り消した wake の `prf_ready` を落とすクリア入力が加わる。

割り当て (dispatch のサイクル):

- この IQ に向かう op が最大 RENAME_W 個来る (`i_alloc_valid[RENAME_W]`。valid な lane は連続でなくてよい)。i 番目の valid な op は i 番目の空きエントリに入る。エントリ e が受け取る op は、`rank(e) = popcount(free[0..e-1])` で決まる (`free[e] && rank(e) < n_in` のとき)。popcount は `tree_pkg` の prefix で求め、直列ループで書かない。書き込みはエントリごとに 1 か所。
- 【決定】ポートの静的割り当て: 候補は、この IQ のポートのうち `PORT_FU` がその op の fu を含むもの。その中から「登録済みの割り当て数 `cnt_q[p]` + 同じ group で先に割り当てた数」が最小のポートを選び、同数なら番号の小さいポートを選ぶ (lane 方向の O(RENAME_W) 連鎖)。理由: M1 で最も単純で、lane やポートの特例を持たない。方針の比較 (最小占有、round robin、FU 種別ごとの固定) はポート使用率の sweep で行うとしていた。【決定】(M3) 最小占有の静的割り当てのまま変えない。M3 の sweep では他の方針を実装して比べておらず、IQ を深くしたときの coremark のわずかな悪化 (§3.4) がこの方針によるかは未確定である。比べるには、ポートに束縛された ready な op が他の空きポートを見送ったサイクルの event が要る。
- 割り当て後、エントリのポートは変わらない。

wakeup: 毎サイクル、各エントリの各 source について `rdy |= ∃w: wake[w].valid && wake[w].pdst == src.pr` とする (PReg の比較なのでクラスも含む)。wake lane は WB ポートと 1 対 1 で、本数は ISSUE_W + MEM_W。lane 方向の OR は synth が平衡化する AND/OR 形で書く。memory ポートの wake lane は、§L が公表する固定の先行量 (WB の何サイクル前か、0 以上 WAKE_LEAD 以下) で出る。先行量がポートごとに固定なので、どの lane でも event は 1 サイクルに高々 1 つである。M1 の load は HIT 応答を見てから wake する (§5.7) ので、先行量が WAKE_LEAD に満たない分だけ、消費者は bypass ではなく PRF から読む。

select (ポート p ごとに 1 本の木):

```
req[p][e] = state[e]==WAIT && port[e]==p && ∀s (rdy[e][s] || !use[e][s])
         && fu_avail[p][fu[e]]                                   // blocking FU: o_ready かつ issue 段に先行 op が無い
         && (fu[e] が RESERVED ⇒ wb_ok[p][claim_off(p, fu[e])])  // §X.5
         && (!nonspec[e] || (tok.valid && tok.tag == tag[e].rob)) // oldest token、§5.13 I5
         && (memory 側: !i_port_hold[p] && !(load && obey_fence[e])、§L.10。§5.7)
winner[p] = argmin_older(req[p][*])   // heap 木、段ごとの配列、1 節点に older() を 1 回
```

- `claim_off(p, fu)` は exec ポートでは ISS_TO_ACC + LAT_fu、memory ポートでは §L.2 が定める。
- `obey_fence[e]` は dispatch で `bar_w != lq.o_bar_ret` (dispatch の入力 `i_bar_ret: BarSeq`) のとき立ち (より古い ld_barrier op が未 retire)、`i_load_fence {valid, seq}` (`lq` が出す、barrier が 1 つ retire したサイクルに valid で、その retire 後の `bar_ret`) の seq が `bar_w` に等しいサイクルに落ちる (§L.10)。
- 【決定】select は ROB タグの木で行う (葉は 2 の冪に詰め、無効で埋める)。理由: 任意の IQ_N に一様に書け、age の比較は `older()` の 1 本で済む。age matrix は IQ_N² bit を要する。旧コアで 8 エントリの両者を比べた測定 (2026-06-30) は、合成器がゲートの一部しか見ていなかった期間のものなので根拠にしない。select 方式の再検討は、CP 分解で select が名指しされたときだけ行う。
- grant の出力: `{valid, entry, ExTag, fu, uop, src[*].pr}` と、winner の cold payload。これらは exec_port の `stage_reg` へ。同時に wb_resv に予約を、exec_port の wake 遅延線に wake を出す。
- kill: killed() に当たるエントリは、その edge で FREE になる。rdy ビットは kill では触らない (§5.4)。

不変条件 (所有者は iq):

- ISSUED のエントリは select されない。`iq_release(p, e)` を受けたとき、e は ISSUED で、そのポートは p である (checker)。
- `o_free` は登録済み状態から作り、FREE の数に等しい。FREE ビットの `tree_popcount` で求め、別のカウンタは持たない。
- select が使うのは、登録済み状態、wb_resv の同じサイクルの HOLE_FILL 予約 (登録済み状態からの前向きの組合せ)、oldest token (登録済み) だけである。select から wb_resv の grant に戻る組合せ経路は無い。
- nonspec の op は、oldest token のタグが自分のタグに等しいサイクルにだけ select される。

### §X.4 busy_table

レジスタクラスごとに `prf_ready` を PRF のエントリ数だけ持つ。エントリ数は `core_types` の導出定数から `FREE_INT_N + 32`/`FREE_FP_N + 32` として取る (PRF のサイズ `PRF_*_N` は参照しない、§3.3、P2)。【決定】`prf_done` は M1 では作らず、最初の消費者 (M5 の VU の scalar オペランド、§V) と同時に加える。理由: 読まれない状態は DEAD scaffolding である (§5.15、§5.7)。下表の `prf_done` の行は M5 からのものである。

| ポート | 本数 | 契約 |
|---|---|---|
| クリア | RENAME_W | rn_ で割り当てた pdst のビットを 0 にする (M5 からは `prf_done` も) |
| prf_ready のセット | ISSUE_W + MEM_W | wake lane |
| prf_done のセット (M5) | WB ポート数 | `wb.valid && wb.tag.has_rd` の pdst |
| prf_ready の読み出し | RENAME_W × 3 | dispatch の ready 初期値 (組合せ) |
| prf_done の読み出し (M5) | 消費者ごと | IQ を通らずに PRF を読む消費者 (VU の scalar オペランド) |

- reset 値はすべて 1 (arch に写っている pdst は ready。空きの pdst の値は割り当て時にクリアされる)。
- 同じサイクルに同じ pdst のクリアとセットが来たら、クリアが勝つ。kill の完全性 (§5.4 T7) と割り当て禁止 (T2) により、正しい動作では両者は重ならない。重なった回数は checker が数える。
- `prf_ready` はスケジュール上の wakeup で、使うのは IQ の初期値だけである。`prf_done` (M5) は「読んだ時点で値が PRF にある」ことを示す (W の終わりにセットされる)。
- checker `chk_sched` の「受理時の source が PRF にあるか、WB バスに出ているか」の検査は、checker 自身が WB を観測して持つビット表で行い、設計論理の `prf_done` には頼らない (checker は観測専用、§5.15)。
- 書き込みはエントリごとに decode した 1 か所で行う。

### §X.5 wb_resv

WB ポートごとに 1 つ (ISSUE_W + MEM_W 個)。状態は未来の WB 枠の予約ビット `resv_q[o]` で、o は現在から何サイクル先の枠かを表す。`D_p = ISS_TO_ACC + (そのポートの RESERVED FU の最大 LATENCY)` とすると、持つのは o = WAKE_LEAD..D_p-1 だけでよい。o < WAKE_LEAD の枠は、もう誰も予約できない (select の予約は ISS_TO_ACC+1 = WAKE_LEAD 以上、HOLE_FILL も WAKE_LEAD 以上)。o = D_p の枠は、サイクルの始めに必ず空いている。cfg_w2 では p0/p1 とも D_p=3 で、状態は `resv_q[2]` の 1 bit になる。memory pipe の WB ポートでは、memory の op が `claim_off = ISS_TO_ACC + LD_LAT` を予約するので D = `wb_depth(ISSUE_W + m)` = 1 + 5 = 6 である。LATENCY 1 の FU しか持たないポート (cfg_w4 の p0, p1, p3) では D_p=2 で、状態は無い。

- RESERVED: サイクル t に LATENCY L の op を select したら、o = ISS_TO_ACC + L の枠を予約する。select の条件は `wb_ok[o] = !resv_q[o] && !(hf.valid && hf.off == o)`。予約ビットは毎サイクル 1 つずつ近づく (`resv_d[o] = resv_q[o+1] || (今サイクルの予約 == o+1)`、`resv_q[D_p]` は 0 とみなす)。
- HOLE_FILL: 要求者 (exec ポートでは blocking shell が高々 1 つ。memory 側の保持者 `io_unit`、`atomic_unit`、VU の scalar 結果は、どれも最古の op の結果しか持たないので、同時に `hf_req` を出すのは高々 1 つである、§5.13.1) が `hf_req` を出す。`hf_req` は登録済みの値 (shell の状態、leaf の `o_valid` パルス、kill) だけから作る。grant は `hf.off = min{ o ∈ [WAKE_LEAD, D_p] : !resv_q[o] }` (prefix の first-zero で、D_p は小さい)。o = D_p の枠はサイクルの始めに必ず空いているので、grant は同じサイクルに必ず出る。保持中の結果は、要求から D_p = ISS_TO_ACC + 最大 LATENCY サイクル以内に WB する (§5.7 の上限そのもの)。
- grant の下限を WAKE_LEAD にするのは、HOLE_FILL の結果についても wake を WB の WAKE_LEAD 前に出せるようにするためである。これで、どの WB ポートでも wake lane の event は 1 サイクルに高々 1 つになる。DIV の結果が使えるのは最大 1 サイクル遅れるが、34 サイクルの演算に対しては無視できる。
- 組合せ経路の向きは、`resv_q` → hf grant → select のマスク → `resv_d` だけである。select から grant へ戻る経路は無い (§5.7)。
- kill の消費者ではない。kill された op の枠は、空のまま使われずに終わる (§5.4)。
- 1 つのポートに LATENCY の異なる FU が載る場合 (cfg_w2 の p0 の ALU 1 と MUL 2、p1 の ALU 1 と FMA 3) の衝突は、予約で解消する。M2 から整数側 (rv64um) でも FP 側でも動く (M1b で `fu_mul` を入れればその時点から)。

例 (cfg_w2 の p0。D=3):

| サイクル | 出来事 |
|---|---|
| t0 | MUL a (L=2) を select。off 3 (WB t3) を予約し、wake 遅延線に遅延 1 で積む。 |
| t1 | a と独立な ALU b (L=1) は off 2 (= t3) を要求するが、`resv_q[2]` が埋まっているので p0 では select されない。a の wake が出る (t1 = t3 - WAKE_LEAD)。 |
| t2 | a に依存する ALU d を select (ready は t1 の終わりに立った)。off 2 (WB t4) を予約。ここでは d が b より古いとする。b は t3 に select され、WB は t5。 |
| t3 | a の WB。d が受理され、a の値を WB バスから bypass で受け取る (back-to-back)。 |
| t4 | d の WB。 |

DIV (同じ p0) の場合: 受理 A、leaf の `o_valid` は V = A+34。V に kill されていなければ `hf_req` が立ち、同じサイクルに grant (たとえば off 2) が出る。wake は遅延 0 で V に出て、WB は V+2 = A+36。`o_ready` は WB のサイクルに戻る (shell は WB 枠の 1 サイクル前の edge で packet を登録し、同じ edge で占有を落とす、§X.8.1)。

### §X.6 prf

汎用の多ポート FF 配列 `prf::<CFG> #(FP, N_ENTRY)` で、クラスごとに 1 instance (`FP` は 0 = INT、1 = FP)。読出ポートは `PRF_RD_N = (ISSUE_W + MEM_W) × SRC_N` 本で、ポート r は issue ポート `r / SRC_N` (exec ポート、続いて memory pipe) の source slot `r % SRC_N` に対応する。そのポートの FU がそのクラスで読まない slot (`core_types::rd_live` が偽) のポートは作らず、0 を読む。書込ポートは全 WB ポート (`i_wb[WB_N]`) で、クラスの一致で enable する。

- 読み出しは、登録済みの配列から組合せで行う。アドレスは `stage_reg` の出力 (登録済み) である。
- 書き込みはエントリごとに decode した 1 か所で、書込ポートを one-hot の AND-OR で選ぶ。pdst ごとに生産者は 1 つなので、同じエントリに 2 本の書込ポートが同時に来ることはない (checker: 二重 writeback)。
- 書き込みから読み出しへの forwarding は持たない (PRF_WR=1。W のサイクルは bypass が受け持つ)。
- エントリ 0 を特別扱いしない。すべて 0 で reset する (int の pdst 0 は x0 として永久に 0、§R.3.1)。
- 書込ポート k はクラスを書ける WB ポートに 1 対 1 で接続し、書込 enable は `wb.valid && wb.tag.has_rd && wb.tag.pdst.cls == C` とする。宛先クラスは packet が運ぶので、旧コアの `cdb_dest_is_fp` のような、優先順位をなぞる mux は存在しない (§5.7)。
- SRAM には推論させない (多ポートの RF は、実在する RF と同じく FF と書込 decoder として作る。§5.15 の「エントリごとに decode した 1 か所の書き込み」に従う)。

### §X.7 exec_port

issue ポート 1 本分。for-generate で ISSUE_W 個並べ、中身は `PORT_FU[p]` を見る generate-if だけで変わる。

- is→ex の `stage_reg` (kill を内蔵)。中身は grant の出力。
- RR と bypass (サイクル A): source slot ごとに、そのクラスを書く WB ポートの packet のうち `valid && has_rd && pdst == src.pr` のものがあればそのデータ、無ければ PRF の読み出し値を使う。一致は高々 1 つなので AND-OR で選ぶ。比較と選択は `core_types` の関数にし、memory pipe の第 1 段 (§L) も同じ関数を使う。
- FU への分配: `i_valid[k] = stage.valid && stage.fu == k`。FU 固有の入力 (`imm`、`rm`、PC と予測、CSR の読み出し値) はここで配る。FP の FU には命令の `rm` と csr の frm (live。§5.5 により正しい) の両方を配り、rm=DYN の解決は FU が行う (§X.8.2)。
- PC と予測: BRU を持つポートは、PRF と同じサイクル A に、`stage` の ftq タグで ftq の読出ポート (§F.3) を 1 本引き (`o_ftq_rd: FtqTag` → `i_ftq: FtqRead {base, pred}`)、`pc = base + 2·foff` と `pred.target` を得る。b 番目の BRU ポート (`bru_port(b)`) が ftq の読出ポート b を使う。読み出しは、op が生きている間はいつでも正しい (§F の FQ1, FQ3)。
- WB packet: そのポートの FU の `o_wb` の OR。予約により、有効なのは高々 1 つである (checker)。packet は PRF の書込ポート、ROB の完了ポート、busy_table の done、全 bypass 点に配り、BRU を持つポートでは `flush_ctrl` の resolve 入力 (§C) にも配る。packet の外に sideband は無い (§5.6 F5)。
- wake 遅延線: `stage_reg` (kill を内蔵) の深さ D_p - WAKE_LEAD の列。select (遅延 L-1) と HOLE_FILL の grant (遅延 off - WAKE_LEAD) から押し込み、遅延が 0 になったものを `o_wake {valid, pdst}` に出す。予約の一意性により、1 サイクルに高々 1 つ。遅延線は kill を消費するので、kill された op の wake は edge の後には出ない。
- blocking FU の可用性: `fu_avail = fu.o_ready && !(issue 段がその FU 向けの op を保持している)`。`o_ready` は登録済みで、受理の次のサイクルにならないと落ちない。そのため、select から受理までの ISS_TO_ACC サイクルの間に 2 つ目を select しないように、このマスクを掛ける。
- `iq_release[p]`: サイクル A に、`stage.valid` とエントリ番号を IQ へ返す。
- SYS を持つポートは `fu_sys` の信号をそのまま外に出す: `o_csr_raddr`/`i_csr_rdata` (A の組合せ読み)、`i_tok`、`o_started` (A のパルス)、`o_sys: SysPending` (`o_wb` と同じサイクルに登録済み)。core top は `o_started` を `commit.i_started[STARTED_N]` に、`o_sys` を `commit.i_sys_wr` に配線する。
- op 符号の配り方: ALU/MUL/DIV には `uop[5:0]` を `alu_pkg::AluOp` として、BRU には `uop[3:0]` を `BruOp` として、SYS には `SysUop` として、FP の FU には `fpu_pkg::FpuOp` (`UOP_W` = 7 bit に収まる) として渡す。BRU の命令長 (`rvc`) と `pred_taken` は IQ の cold payload から取る。
- FDIV を持つポート (M2): `fu_fdiv` の `o_ready` から作る `fu_avail` のマスクを DIV と同じく FDIV にも掛け (blocking FU が 2 つになる)、`o_chk` を `fu_fdiv` の 2 bit の分だけ広げる。

### §X.8 FU

| FU | 由来 | LATENCY / PIPELINED | 中身 |
|---|---|---|---|
| `fu_alu` | 旧 `alu.veryl` の ALU 部を移植 (MUL/DIV 部は除く) | 1 / 1 | RV64I (AUIPC を除く)、Zba/Zbb/Zbs/Zicond、Zimop (rd に 0)。PC は入力に取らない。cpop/clz/ctz (`alu.veryl:94-131` の 64 反復の直列ループ) は `fpu_pkg::popcount64`/`clz::<W>` の木に置き換える。 |
| `fu_bru` | 旧 `alu_wrap.veryl:143-187` の比較と target を移植 | 1 / 1 | 条件分岐、JAL、JALR、AUIPC。data はリンク (pc+2/pc+4) か、AUIPC の pc+imm。実行したすべての op (AUIPC を含む) で `br = {valid, mispredict, taken, next_pc, ftq, foff}` を出す。AUIPC は `valid=1`、not-taken、`next_pc = pc + len`、mispredict しない。`mispredict = taken != op.pred_taken \|\| (taken && target != pred.target)` (§F.9。「予測した次 PC と解決した次 PC の不一致」と同値)。not-taken でも `next_pc = pc + len` を出す (§C.1.4)。C 拡張があるので target の misaligned 例外は生じない。 |
| `fu_mul` | 旧 `alu.veryl:40-62, 139` の乗算を移植 | 2 / 1 | 段 1: 部分積と積、段 2: hi/lo/W の選択と符号補正、出力レジスタ。 |
| `fu_div` | `int_divider` (共有、そのまま) + `fu_blocking_shell` | 36 / 0 | leaf は 34 サイクル固定 (`int_divider.veryl:10`)。 |
| `fu_fma` | `fp_adder`/`_s`、`fp_multiplier`/`_s`、`fp_fma`/`_s` (PIPE=1、STAGE3=0) | 2 / 1 | leaf の中点レジスタは毎サイクル捕捉するので、valid/ExTag/op/rm は並走する `stage_reg` で運ぶ (§5.6 F1)。source は 3 本。 |
| `fu_fmisc` | 新 leaf `fp_misc` (`fpu_wrap.veryl` の結果 case `:1480-2767` と fflags case `:1069-1476` から cheap-op の arm を抽出)。FCVT は `fp_misc` の中の `fp_cvt`、丸めは `fp_round_pack` | 1 / 1 | sgnj、min/max(m)、比較 (quiet 含む)、class、cvt (Zfhmin、fcvtmod を含む)、mv、FLI。source は 2 本。 |
| `fu_fdiv` | `fp_divider`/`_s`、`fp_sqrt`/`_s` (共有) + fround 経路 + `fu_blocking_shell` | 4 / 0 (最小) | 一度に 1 op。source は 2 本。fround は専用の経路 (小数部をマスクし、丸めモードに従って整数部を増やす) で、オペランドを A でレジスタに取り、A+2 に結果が揃う。ポートは `fu_div` と同じで、`o_perf` (kill による abort、1 bit) と `o_chk` (2 bit) を持つ。 |
| `fu_sys` | 旧 `alu_wrap.veryl:376-393` の CSR 新値計算を移植 | 1 / 1 | §X.8.3 |

- 【決定】(M1b 統合) BRU のすべての op が resolve record を書く。AUIPC も not-taken の record を書く。理由: commit は `fu == BRU` の op の次 PC を resolve record から取る (§C.2.3) ので、AUIPC を例外扱いする条件を commit に書かずに済む。
- 【決定】AUIPC と JAL も `fu_bru` で実行する。理由: PC を読めるのは ftq の読出ポートを持つ BRU ポートだけで (§F.3)、IQ に 64 bit の PC や decode で畳んだ 64 bit の定数を持たせずに済む。JAL は通常 front end で target が確定しており mispredict しない (straddle する JAL だけは BRU が直す、§F.8) が、リンクの計算に PC が要る。
- 【決定】`fu_mul` の LATENCY は 2 とする。理由: MUL を ALU から外して乗算器の数をトポロジ表で決められるようにし、さらに整数側でも、1 つの WB ポートに異なる LATENCY が混在する予約と、wake 遅延線を rv64um で動かす。【M3 で決定】最終値: coremark/dhrystone の LATENCY sweep で決める。
- 【決定】fround と froundnx は `fu_fdiv` の shell で実行し、FuKind は FDIV とする。理由: 1 FU = 1 LATENCY (§5.6) を崩さず、RESERVED ポートに 4 サイクルの経路を足さずに済む。Zfa の fround は稀で、旧コアも 4 サイクル占有の blocking 扱いだった。
- 【決定】(M2 準備、Phase 16 で改訂) fround のタイミングは、結果が揃って HOLE_FILL を要求するのが A+2、最も早い WB が A+4 で、これが `LAT_FDIV` (FDIV の最小 LATENCY) になる。fround は指数から小数部のビット数を求めてマスクし、捨てたビットと丸めモードから整数部を 1 増やすかを決める専用の経路で行う。理由: fround が FDIV の中で最短の経路なので、公表する最小値はこの経路で決まる。M2 では `copysign(2^p, x)` を足して引く加算器 2 回の経路だったが、加算器を 3 段にすると 9 サイクルになり、専用の経路より不自然に長い。
- 【決定】(M2 準備) `fp_misc` を 3 つのモジュールに分ける: 1 サイクル演算と FLI の `fp_misc`、全 FCVT の `fp_cvt` (`fp_misc` が instantiate する)、形式ごとの丸めと詰め直しの `fp_round_pack` (`#(EW, MW)`)。`fp_cvt` は入力をすべて `(-1)^sign × sig × 2^(exp-63)` (`sig[63]=1`) の 1 つの形に展開し、出力の形式ごとに `fp_round_pack` を 1 つ使う。理由: 1 モジュール 600 行の目安 (§2.2 M4) に収めるためと、変換の組ごとに丸めのコードを持たないためである。移植の途中で、旧 `fpu_wrap` の変換経路に検証計画付録 B の B49-B54 の誤りが見つかった。`fp_round_pack` は tininess を丸めの後で判定する (B54 を直す)。
- 【決定】`fu_fmisc` の中身は新しい leaf `fp_misc` (純組合せ) に抽出し、`fpu_wrap` には手を入れない (§5.6 の凍結)。M5 までは cheap-op の論理が `fpu_wrap` と `fp_misc` に 2 重にある。【M5 で決定】VU の `u_vfpu` も新しい FP FU に移して 2 重を解消するか、`fpu_wrap` を VU 専用のまま残すか: VU の vector テスト群がビット一致で通るかと、移したときの VU の LATENCY 変化で決める。【決定】(M5) `fpu_wrap` を VU 専用のまま残し、2 重は §V.10 の上限として宣言する。理由: VU の FP FSM は `fpu_wrap` の PIPE=1 の present/capture 2 相、`o_fpu_busy` による保持、owner による div/sqrt の再起動に合わせて書かれており、新しい FP FU (exec_port の受理と WB の契約) に移すには VU の FSM を書き直すことになる。これは §V.2 の「VU の契約の変更は VM1-VM4 だけ」を超える。20 本の V テストは `fpu_wrap` のままで W2 と W4 で通っている。移したときの LATENCY の測定はしていない。残る代償: vector の変換 (vfcvt 系) は B49-B54 の誤りを持ち続ける (§V.9 の G14)。【MI 手順 4a で改訂】vector の変換は VU の中の `fp_cvt` (scalar と同じ変換器) に移し、`u_vfpu` には発行しない (§V.9 の G14)。`fpu_wrap` は変換以外の vector FP のために VU 専用のまま残る。
- 旧コアの `alu`、`alu_wrap`、`lsu` は `v14_` に改名される private モジュールである (§4.4) ので、instantiate せずに論理を移植する。`int_divider` と fp_* の leaf は共有モジュールで、そのまま instantiate する。

#### §X.8.1 fu_blocking_shell

`fu_div` と `fu_fdiv` が使う共通の shell。旧コアが FU ごとに別々に持っていた `started`/`done`/`owner` の 3 つのレジスタを、1 つの占有状態に置き換える (§5.6 F2)。

| 状態 | 意味 |
|---|---|
| `occ_q` | 受理から WB (または kill) まで 1 |
| `tag_q`, `op_q` | 受理時に latch した ExTag と op。完了はこのタグに帰属させ、提示中の op とは比較しない。 |
| `res_q`, `hold_q` | leaf の結果 (data、fflags) と、保持中フラグ |
| `wb_off_q` | HOLE_FILL の grant で得た WB までのサイクル数 |

- `o_ready = !occ_q` (登録済み)。受理で occ を立て、leaf の start (`i_valid` パルス) と operand を出す。受理のサイクルに kill が見えていれば、その op にも `killed()` を適用し、捕捉も start もしない。
- leaf の `o_valid` を見たサイクルに結果を捕捉し、`hf_req` を立てる。そのサイクルに `killed(kill, tag_q)` なら、`o_valid` をマスクして捕捉しない。
- grant を受けたら `wb_off_q` を数え、WB 枠の 1 サイクル前の edge で `o_wb` を登録し、同じ edge で occ を落とす。したがって `o_ready` は WB のサイクルに戻る。
- kill: `killed(kill, tag_q)` で leaf の `i_flush` を駆動し、occ、hold、`hf_req` を落とす。予約済みの WB 枠は空のまま終わる。
- leaf の `o_busy` は使わない。受理のサイクルと `o_valid` のサイクルに low になるため、そのまま使うと再 start を許してしまう。
- fround は leaf が valid を持たないので、shell の中の 2 サイクルのカウンタを `o_valid` の代わりにする。

#### §X.8.2 FP の共通規則

`fpu_pkg::FpuOp` の FU への割り当て (decode の `op_class` がこの表を実装する):

| FU | FpuOp |
|---|---|
| `fu_fma` | FADD/FSUB/FMUL、FMADD/FMSUB/FNMADD/FNMSUB (S, D) |
| `fu_fmisc` | FSGNJ*/FMIN/FMAX/FMINM/FMAXM、FEQ/FLT/FLE/FLEQ/FLTQ、FCLASS、FCVT の全種 (整数との変換、S/D 間、Zfhmin の H、FCVTMOD.W.D)、FMV.X.*/FMV.*.X、FLI |
| `fu_fdiv` | FDIV/FSQRT (S, D)、FROUND/FROUNDNX (S, D) |

- 入力の NaN-unboxing (S/H)、rm=DYN の解決、結果の NaN-boxing は、`fpu_wrap` の該当部を移植し、`fpu_pkg` に関数として追加する (`resolve_rm`、`unbox_s/h`、`box_s/h`、`round_up`。追加だけの変更、§4.4)。
- 【決定】(M2 準備) rm=DYN の解決は各 FP の FU が行う。FU は `i_rm` (命令の rm、IQ の cold payload) と `i_frm` (csr の frm、live) を受け、サイクル A に `fpu_pkg::resolve_rm` で 1 つにする。理由: rm を使うのは FP の FU だけで、`exec_port` に FP 固有の選択を置かずに済む。frm を live に読んでよい理由は §5.5 (frm の書き込みは flush を伴う retire) である。
- 【決定】(M2 準備) FLI の定数の番号 (命令の rs1 欄) は `imm[4:0]` で運ぶ。decode は FLI の rs1 欄を即値として詰め、rs1 を source として使わない。理由: FLI は source を読まないので、番号を IQ の source slot や別の欄に置く必要が無い。
- source slot の規約: slot 0 = rs1、slot 1 = rs2、slot 2 = rs3 (`fu_fma` だけ)。slot 0 は、FMV.*.X と整数から FP への FCVT では整数の rs1 で、クラスは PReg が運ぶ。`fu_fmisc` と `fu_fdiv` は 2 本、`fu_fma` は 3 本を読む。
- 出力: FP の結果は S/H を NaN-boxing し、整数の結果は 64 bit に符号拡張する。`fu_fma` と `fu_fmisc` は `o_ready=1` (定数) で、結果は A+LAT に出し、`o_perf` を持たない。
- `fpu_wrap` の変換の誤り (検証計画付録 B の B49-B54、golden 上の probe で確定) は移植しない。新コアが正しく golden が誤りなので、lockstep では許容差異として扱う。VU は `fpu_wrap` を使い続けるので、M5 まで同じ誤りを持つ (上の §X.8 の【M5 で決定】で扱う)。
- 宛先クラスは decode が決め、`ExTag.pdst.cls` が運ぶ。FMV.X.*、FCVT.{W,L}*、FEQ/FLT/FLE (quiet 版を含む)、FCLASS は INT、それ以外の FP op は FP である。rd=x0 の INT 宛先は has_rd=0 になるので、PRF[0] を書く経路は無い。
- fflags は packet の 5 bit で運び、ROB エントリに記録し、commit が retire した lane の分を OR する (§5.12 C3)。
- 例外: exec ポートの FU は例外を作らない。合法性はすべて decode で決まる (§5.5、§R.2)。packet の `exc` は形をそろえるために残し (§5.6 F5)、exec ポートでは定数 0 になる。0 でない `exc` を出すのは memory pipe だけである。
- §5.6 の【決定】のとおり、スカラの FMA は `fp_fma` の STAGE3=0 で使う。STAGE3=1 は rm を 2 つのサイクルで読む (`fp_fma.veryl:211, 321`) ので、tag の shift register だけでは毎サイクル投入できない。

#### §X.8.3 fu_sys と oldest token

- select の条件で oldest token を要求する (§X.3)。SYS を持つポートは 1 つだけで、oldest の op は 1 つなので、fu_sys の中にいる op は高々 1 つである。
- `fu_sys` は受理を拒まない (`o_ready` は定数 1)。select されるのは token を持つ op だけだが、select と受理 A の間に kill か割込みが見えて token を失った op も完了させる (§5.13.1 IR3 の【決定】)。
- 受理のサイクルに csr の読出ポート (`fu_sys` の `o_csr_raddr`/`i_csr_rdata`。csr 側は `i_rd_addr`/`o_rd_data`、読む者は fu_sys だけ) から live な値を読み、`csr_op` (RW/RS/RC、即値版) で新しい値を計算する。`o_wb.data` は旧値である。live に読んで正しいのは、op が最古であり、CSR への書き込みはすべて retire を伴うからである (§5.6 F6)。
- `o_sys` (型は §C.2.5 の `SysPending`: CSR の番地と新値、SFENCE.VMA/SINVAL.VMA/HFENCE の `XlateFlush {kind, va, asid, all_va, all_asid}`) を `o_wb` と同じサイクルに `commit` の `sys_pending` へ渡す。`all_va`/`all_asid` (rs1/rs2 が x0) は decode が `uop` に入れておく。CSR ファイルへの書き込みと TLB の flush は retire 時に commit が行う (§5.5、§5.10)。これは `fu_sys` と `commit` の間の専用の型付きチャネルで、WB packet の sideband ではない。
- 受理したサイクル A に、token が有効でそのタグが受理した op のタグに等しいときだけ `o_started` パルスを出す (組合せ)。commit はこれで `head_started_q` を立てる (§5.13.1 の SYS 行。開始後に繰り返す手順は無いので、`fu_sys` 自身は latch を持たない)。パルスは A の token と照合済みなので、タグを運ばない (§5.2 の例外)。
- AMO/LR/SC は `fu=ATOMIC` で memory 側の `atomic_unit` が実行する (D5)。旧 `alu_wrap.veryl:283-372` の AMO 演算 (Zabha、Zacas を含む) は `atomic_unit` に移植する (§L)。fu_sys は atomics を扱わない。

#### §X.8.4 load の整形

旧 `lsu.veryl:44-95` の整形 (128 bit の窓のシフト、forward されたバイトの重ね合わせ、符号/ゼロ拡張、FLH/FLW の NaN-boxing) を関数として移植し、mem_pipe の最終段で使う (§L)。CdbBus との互換のためだけにあったフィールド (`lsu.veryl:28-31, 103-109` の pc と rs2) は捨てる。結果は wbm の WbPacket の data に入り、宛先クラスは op の `pdst.cls` で決まる。

### §X.9 kill と checker

本章の構造の kill への応答は §5.4 の消費者表が正本である (iq のエントリ、`stage_reg` と wake 遅延線、`fu_blocking_shell`、非消費者の `wb_resv`)。iq はエントリを FREE にするとき port も触らない。§5.4 の表に無い本章の規則は次の 2 つ:

| 構造 | kill への応答 |
|---|---|
| WB packet、`o_sys` | フィルタしない。状態を持つ受け手 (`rob`、`flush_ctrl`、`o_sys` を捕捉する `commit` の `sys_pending`) が `killed()` を適用する。PRF と busy_table への書き込みは無害である。その pdst は edge の後でなければ再割り当てされず、割り当て時にクリアされるからである。 |
| `busy_table`、`prf` | 消費者ではない。 |

`chk_sched` (観測専用、§5.15) が数える項目:

- 1 つの WB ポートで、同じサイクルに 2 つの FU 出力が有効 (二重 writeback)。PRF の同じエントリへの同時書き込み。
- wake lane の event に対して、WAKE_LEAD 後に同じポートで同じ pdst の WB が無い (kill されたものを除く)。
- FU 受理時に、使う source が `prf_done` でも WB バス上でもない (早すぎる wakeup)。
- INT の pdst 0 への WB。busy_table の同一 pdst のクリアとセットの同時発生、空きの pdst への wake。
- `iq_release` の対象が ISSUED でない。nonspec の op が token 無しで select された。blocking FU が `o_ready=0` のときに `i_valid` を受けた。

M1b では、1 つのモジュールで閉じる項目を各モジュールの `o_chk` に置いた: `wb_resv` (grant の欠落、予約の衝突)、`busy_table` (同じ pdst のクリアとセット)、`prf` (2 本の WB ポートによる同じエントリへの書き込み)、`iq` (ISSUED でないエントリの release、kill のサイクルの割り当て、行き先ポートの無い op)、`exec_port` (WB の無い wake、INT pdst 0 への WB、busy 中の blocking FU への issue、2 つの FU 結果)。`tb/test_sched_chk.veryl` が違反を注入して各 flag を確かめる。【決定】(M1b) 早すぎる wakeup の検査 (FU 受理時に source が PRF にも WB バスにも無い) は、モジュールをまたぐので core top (統合の stage g) の `chk_sched` に置き、WB を観測して「書かれた」ビット表を自分で持つ。理由: iq、exec_port、prf のどれも単独では受理時の値の所在を知らず、設計論理の `prf_done` は M5 まで無い (§X.4)。

### §X.10 ポートのタイミング契約 (モジュールヘッダの要約)

| モジュール | 主な入力 | 主な出力 | 契約 |
|---|---|---|---|
| `iq` | `i_alloc[RENAME_W]` (rn_ の edge)、`i_wake[ISSUE_W+MEM_W]`、`i_release[N_PORT]`、`i_tok`、`i_kill`、wb_resv の `wb_ok`、`fu_avail`、(memory 側) `i_load_fence` と `i_port_hold[p]` (登録済み、§L.10、MP3) | `o_grant[N_PORT]` (S の組合せ)、`o_free` (登録済み) | select は登録済み状態と前向きの組合せ入力だけを使う。wake はその edge で rdy に入る。 |
| `busy_table` | クリア、ready のセット (M5 から done のセット) | `prf_ready` の読み出し (組合せ)。M5 から `prf_done` の読み出し | edge で更新し、クリアが勝つ。 |
| `wb_resv` | select の予約 (組合せ)、`hf_req` | `wb_ok[o]`、`hf_grant {valid, off}` (同じサイクル) | 経路は `resv_q` → grant → select → `resv_d` の一方向だけ。 |
| `prf` | 読出アドレス (登録済み)、WB ポート | 読み出しデータ (組合せ) | edge で書く。forwarding は無い。 |
| `exec_port` | grant | `o_wb` (A+L に登録済み)、`o_wake` (W - WAKE_LEAD、高々 1/cycle)、`o_release` (A)、`fu_avail` | §X.7 |
| `fu_*` | §5.6 | §5.6 | LATENCY が `fu_pkg` の値と一致することは unit test で照合する (§5.6 F8)。 |
| `fu_blocking_shell` | 受理、leaf の出力、`i_wb_grant {valid, off}`、`i_kill` | `o_ready` (登録済み)、`hf_req`、`o_wb` (grant の off 後) | 完了は latch したタグに帰属させる。 |

### §X.11 CP の事実 (構造の指針としてのみ、§2.6)

- `fp_adder` を pipeline しないと 13.450 ns / 154 段で、旧コアの床だった (align 4.71、normalize 3.31、exp 2.54、round 2.48)。PIPE=1 は 4.71 / 8.74 に分ける。FP の FU が LATENCY 2 なのはこの既存の切れ目を使うためである。さらに深くするには leaf に新しい切れ目 (normalize | round) が要る。そうしたら `LAT_FMA` を 1 増やし、`stage_reg` を挟む局所変更になる。
- 旧コアの FP の発行経路は、select 2.82 + prf_fp 読み出し 1.20 + FPU operand 段 3.93 + adder が 1 サイクルに入っていた。新コアは select と RR の間に必ず `stage_reg` を置く (§X.1)。
- 旧コアの CP (15.160 ns) を決めていたのは commit + TLB + PMP + poison の scan で、実行部ではなかった。
- 実行段を 1 サイクル深くした EX_PIPE は、CP に中立のまま coremark を 12.06 % 悪化させた (そのうち WB 調停は 1.02 pt で、残りはレイテンシそのもの)。ALU を LATENCY 1 とし、WB バスからの bypass と LATENCY から導く wakeup で back-to-back を保つのはこのためである。
- synth は compare-select の鎖を再構成せず、64K cell を超えるモジュールでは再構成そのものを止める。IQ の select は段ごとの木にし、`iq`、`exec_port`、各 FU を別モジュールに保つ。`alu.veryl:94-131` の cpop/clz/ctz の直列ループは置き換える (§X.8)。
- kill の比較は旧コアの CP の壁にならなかった (§5.4 の【決定】)。

### §X.12 M1b と M3 で出荷するもの

| 項目 | M1b | M3 以降 |
|---|---|---|
| 発行パイプライン | select \| RR+受理 (RR_DIST=0)、bypass 1 段 | RR 段は CP 分解で名指しされたときだけ |
| wakeup | LATENCY から導く正確な wakeup のみ。load は §L が出す wake (投機なし) | M3 は投機 wakeup を入れず、dcache の V 段の HIT か全 forward から WAKE_LEAD 前に起こす非投機の wake を採った (§5.7 の U26、§L.2)。`i_cancel` は足さない |
| トポロジ | cfg_w2 の表 (§5.7 で決定済み)。cfg_w4 は表の案で elaborate し、rv64ui のサブセット | BRU ポート数は 2 本に決定 (U18)。cfg_w4 の FU 集合、IQ 分割、PRF のポート数 (int 13R/7W、fp 8R/4W) は §X.2 の表のまま確定した (U20) |
| IQ | 表の初期値、最小占有のポート割り当て、ROB タグの木 | M3 の sweep でエントリ数を据え置き (U21)、割り当ては最小占有のまま (§X.3) |
| FU | 表の LATENCY。FMA は STAGE3=0。fround は FDIV の shell | STAGE3 は使わない (§5.6 の U25)。`LAT_MUL` は M3 の sweep で測っていない (§X.8) |
| FU の範囲 | `fu_alu`、`fu_bru`、`fu_sys` (rv64ui のゲートが確かめるもの) と、`fu_mul`、`fu_div` (`fu_blocking_shell`)。FP の FU (`fu_fma`、`fu_fmisc`、`fu_fdiv`) は M1b では instantiate せず、M2 で入れ、正しさを arch suite と ACT4 で確定させる。トポロジ表はポートの本数と IQ を最終形のまま持ち、FU 集合はその build が作る FU だけにする (§X.2 の M1b の【決定】)。cfg_w4 の p4/p5 は M1b では FU を持たない | |
| PC | BRU ポートが ftq の読出ポートで読む (§F.3)。IQ と ROB は持たない | |

---

## §C ROB・commit・トラップ・CSR

本章は `rob`, `commit`, `trap_unit`, `flush_ctrl` の 4 モジュールと、再利用する `csr` の接続を定める。§5.4 (kill), §5.5 (OpClass), §5.8 (例外), §5.12 (commit group と retire record), §5.13 (割込み) を前提とし、ここではモジュールの中身と、契約が決めていない部分だけを書く。旧コアの行番号は `b0f4668` のもので、無印の `:N` は `src/core/heliodor_core.veryl` を指す。

### C.0 マイルストーンごとの範囲

| 項目 | M1b | M2 | M3 | M5 |
|---|---|---|---|---|
| `rob` | 全構造 (完了ポート、`exc_q`、resolve/recovered、snapshot、walk、head 出力) | | `ROB_N` の sweep | VU の owner 幅の切り離し (§3.4) |
| `commit` | group 関数の全 outcome、副作用、`sys_pending`、`order_q`、retire record、`head_started_q` (SYS の分) | 割込み経路 (`irq_q`、`irq_take`、token の抑止) とその発火 (rv64mi/si, boot)、debug 入力による lockstep、fflags と FS dirty、HPM | `COMMIT_W=4` のゲート | vset/vstart/vxsat、VS dirty、VU の started latch (`exec_q`) |
| `trap_unit` | rv64ui の環境が使う同期例外 (ECALL、不正命令、アクセス fault)、`medeleg`、tvec、xRET | S-mode の残りの同期例外、割込みの cause と委譲、Sstc、LCOFI | trap 段の要否 | VS への委譲、htval/mtval2、GVA、tinst、cause 22 |
| `flush_ctrl` | partial kill (`BRU_N` 本の resolve から最古を選ぶ木。cfg_w2 で 1、cfg_w4 で 2) と full kill | | checkpoint (`Kill.ckpt`)、T9 (受け入れない)、kill の段数 (足さない)、cfg_w4 の BRU ポート数 (2 本)。すべて M3 の手順 6 で決定 | |
| `csr` の接続 | `i_instret_cnt`、rv64ui の環境が使う CSR の読み書きと trap/xRET の入力 | 割込み関係の出力、`i_fs_dirty`、追加出力、`v14_csr` 凍結後の仕様修正 | | `i_vs_dirty`、H 関連の修正 |
| decode 時の特権検査 (規則は C.8、評価は §R) | CSR の存在・特権・RO、xRET の特権 (SRET は TSR も)、TVM の satp と SFENCE/SINVAL、未定義 SYSTEM、vector 命令。F/D、A、CBO、H、V の CSR は unit が無いので全部不正命令 (§R.2)。AMO の予約 funct5 は A を入れる M2 | counteren、FS=Off、TVM/TSR、WFI、CBO、Sstc | | VS=Off、HLV/HSV、HFENCE、VTVM/VTSR/VTW、VS 階層の CSR |

REPLAY outcome は M1b から group 関数に入るが、発火するのは §L が順序違反の検出を入れてからである。割込み経路は M2 で実装する (rv64ui のゲートは割込みを使わない)。

MD (§D) で本章のモジュールに足すもの: `commit` の outcome DEBUG、`dm_take` と `dm_pend_q`、step と icount の retire 制限 (`limit_ok` の合成、§D.5)、`o_retire_dm`、入場と dret での reservation の解除。`trap_unit` の Debug Mode 中の飛び先 (`i_dm_exc_pc`、ebreak は `i_dm_halt_pc`) と trigger の tval。`flush_ctrl` の `RedirKind::DEBUG`。`rob` の xRET 種別の 2 bit 化 (`XretKind {MRET, SRET, DRET}`)。`csr` の dcsr/dpc/dscratch0/1、`debug_mode`、`i_dm_enter`/`i_dret_fire`、stopcount、trigger の CSR の `trig_unit` への振り分け。decode の DRET と debug CSR の合法性 (C.8)。設計の確定は M4 で行う (§D.16)。

M1b の `commit` が持たない副作用ポート (C.2.4 の表のうち M2 以降のもの): `o_xlate_flush` (翻訳の無効化、tlb/ptw と同時に M2)、`o_rsv_clr` と atomic の retire (`atomic_unit` と同時に M2)、FS/VS の dirty 化 (`i_fs_dirty` を足す M2、VS は M5)、vector のフィールド (M5)。`head_started_q` の発生源は `fu_sys` だけである (`STARTED_N = 1`)。M2 で `atomic_unit` と `io_unit` の `o_started` を足して `STARTED_N = 3` にする。M2 統合でこれらをすべて入れた: 翻訳の無効化は commit が `XlateFlush` から作る `o_tlb_inv: TlbInv` として I/D の `tlb` と `ptw` に出し (C.2.4 の表の `o_xlate_flush` にあたる)、`o_rsv_clr`、`o_head_retired`、`o_bar_ret`、FS の dirty 化、`STARTED_N = 3` (`fu_sys`、`atomic_unit`、`io_unit`) がある。D ビットの `nonspec` walk の `mem_pipe` の分を足して、RTL は `STARTED_N = 4` である (§C.2.6)。

---

### C.1 `rob`

#### C.1.1 ペイロードの分割

【決定】ROB エントリに置くのは、commit の判断と回復に必要で dispatch 時に決まる小さなフィールドと、完了ポートが書く数ビットだけとする。実行結果の大きなデータは所有キューが持ち、commit は所有キューの commit 窓から tag の一致で読む。理由: ROB の書込ポート数は完了ポート数 (ISSUE_W+MEM_W) に等しく、ポート数 × 幅が sim 速度と面積の両方を支配するため。

| データ | 置き場所 | 書き手 (時点) | 読み手 |
|---|---|---|---|
| `done` | エントリ | dispatch (`fu==NONE` なら 1)、完了ポート | commit |
| commit 用 class: `fu`, `drain`, `flush`, `alone`, `csr_wr`, `effect`, `is_rvc`, `sret`, `fence_i`, `ld_barr` | エントリ | dispatch | commit |
| rename 情報: `has_rd`, `cls`, `rd_arch`, `pdst`, `old_pdst` | エントリ | dispatch | commit (arch RAT, free list)、walk |
| `OpTag` の `lq`, `sq`, `ftq`, `foff` | エントリ | dispatch | commit (窓の選択、FTQ への報告) |
| `fflags` | エントリ | 完了ポート | commit (lane 間 OR) |
| `insn` (展開後 32 bit) | エントリ | dispatch | retire record のみ |
| 最古の例外 (`ExcRec`) | 単一レジスタ `exc_q` | dispatch、例外を運ぶ完了ポート | commit, `trap_unit` |
| resolve record `{mispred, taken, next_pc}` | 副配列 `res[ROB_N]` | BRU を持つ WB ポート | commit |
| `recovered` | 副配列 | `flush_ctrl` (set)、dispatch (clear) | commit |
| dispatch snapshot `{lq_tail, sq_tail, fl_int, fl_fp, bar_seq}` | 副配列 `snap[ROB_N]` | dispatch | `flush_ctrl` (読出し 1 本) |
| `rd_wdata` | 観測用副配列 `obs[ROB_N]` | 完了ポート | retire record のみ |
| load の VA/PA/size/data、poison、`PmaAttr` | `lq` | `mem_pipe`, `lq` | commit (LQ 窓) |
| store の VA/PA/mask/data、`PmaAttr` | `sq` | `mem_pipe`, `sq` | commit (SQ 窓)、`sq` から `sb` への push |
| CSR の新値と番地、SFENCE のオペランド | commit の `sys_pending` | `fu_sys` | commit |
| PC | どこにも置かない (C.2.3) | | |

- 【決定】(M1b 統合) `RobEnt` は `ld_barr` (OpClass の `ld_barrier`) を持ち、commit はそれが retire したサイクルに `o_bar_ret` (retire した lane の `ld_barr` の OR) を出して `lq.i_bar_ret` に配る。ld_barrier の op は alone なので 1 サイクルに高々 1 つである。理由: `lq` の barrier の retire 数 (§L.10) を数える源が他に無い。
- 【M4 で決定】(MD で実装) `sret` は `xret: XretKind {MRET, SRET, DRET}` (`logic<2>`、MRET = 0、SRET = 1) に置き換える。`DecOp` と `RobEnt` の両方で、bit 0 は今の `sret` と同じ意味である (§D.4 の M4-6)。
- 【決定】(M1b) ROB エントリ `RobEnt` は `sret` (xRET の種類、1 = SRET) と `fence_i` (retire で icache を invalidate する) を持ち、dispatch が `DecOp` の同名フィールドから写す。理由: commit は xRET の retire で MRET と SRET のどちらの飛び先 (`mepc` か `sepc`) と csr 入力 (`mret`/`sret`) を使うかを、FENCE.I の retire で `o_icache_inv` を出すかを、エントリだけから決める必要があり、`flush` (XRET/NEXT_PC) と `fu` (NONE) からは区別できない。
- 窓の規則 (所有者は各キュー。§L はこの規則に従う): `lq` は最古から `COMMIT_W` 個、`sq` は最古から `MEM_W` 個 (SB push 予算, §3.2) のエントリを登録済みの窓として出す。commit の lane は自分が運ぶタグと窓エントリのタグの等値比較で 1 つを選ぶ (one-hot の AND-OR)。`idx - head` は計算しない (§5.2)。一致がちょうど 1 つであることは checker が検査する。
- `insn` と `obs` は retire record 専用で、設計論理には戻さない。decode 不正の tval は `ExcRec.tval` が運ぶので `insn` を使わない。synth からの除外は checker と同じ方法 (§5.15 の【M1a で決定】) による。
- 旧コアの RobEntry は 50 を超えるフィールドに予測器・store queue・CSR・vector・amocas の payload を混ぜていた (`pipeline_pkg.veryl:254-345`)。これを上の表に分解する。

#### C.1.2 例外の保持 `exc_q`

【決定】ROB エントリは例外ビットも `ExcRec` も持たない。`rob` は最古の例外 1 件だけを `exc_q {valid, tag: RobTag, rec: ExcRec}` に保持し、lane l の op が例外を持つことを `exc_q.valid && exc_q.tag == tag[l]` で判定する。理由: trap は lane 0 の最古の例外でしか起きない (§5.8)。それより若い例外はその trap の full kill で消え、より古い例外が後から報告されれば置き換わる。tval と gpa (118 bit) をエントリごとに持たずに済む。

- 入力: dispatch の lane (例外付きの `NONE` op、`RobAlloc.exc`) と、例外を運びうる WB ポート。後者は M1-M4 では memory pipe の WB ポート (index ≥ ISSUE_W) だけで (`io_unit`, `atomic_unit` は wbm0 を通る)、`rob` はそのポートにだけ `exc` の入力を作る。
- 更新: `killed(i_kill, tag)` が真の報告と保持値を落とした後、`exc_q` と全報告の中の最古を `tag_pkg::older` の木で選ぶ。
- 不変条件 (所有者 `rob`): head が valid で、head の op が例外を報告済みなら `exc_q.tag == head.tag` である。
- `exc_q` はタグ型のレジスタなので kill の消費者である (§5.4 の表に記載済み)。

#### C.1.3 完了ポート

- 【決定】`rob` の完了入力はちょうど 2 種類だけで、どちらも `rob` のヘッダに宣言する: WB ポートと 1 対 1 の `WbPacket` ポート (`i_wb[ISSUE_W+MEM_W]`) と、M5 で加える VU の完了入力 `i_vu_done: VuDone` (§V.3 VA4、調停なしの予約済み入力。VEC op は alone で同時に高々 1 つ)。理由: 完了の経路を数えられる形にし、「sideband で `done` を立てる」経路を構造的に無くす。
- 完了ポートは WB ポートと 1 対 1 に対応する。各ポートは `WbPacket` を受け、`tag.rob.idx` のエントリに `done`, `fflags`, `obs` を書き、`exc.valid` なら `exc_q` の木に入れ (memory pipe のポートだけ)、BRU を持つポート (`wb_has_bru(p)`) なら `res` を書く。
- 完了ポートはフィルタではない (T7)。エントリの valid は確認するが世代は照合しない。kill 済みの op の packet を出さないのは送り手の責任である。
- この 2 種類以外の完了経路は作らない。§L が WB を伴わない完了 (store のアドレスとデータの合流など) を必要とするなら、`WbPacket` 形式の完了ポートとして `rob` のポート一覧に追加する。sideband で `done` を立てる経路は禁止する。IO store のように ROB の done の後にも retire の条件がある op は、その条件を所有キューの commit 窓で出す (`sq.retire_ok`、§C.2.2)。
- dispatch 時完了 (§5.5 の `fu == NONE`) は割り当てと同じ書込みで `done=1` とし (dispatch が `RobAlloc.done = (fu == NONE)` を渡す)、例外があれば `exc_q` の木に入れる。
- タイミング: サイクル t に WB した op は、t+1 から commit 窓で done に見える。

#### C.1.4 resolve record と `recovered`

- `res[e]` は BRU の op の WB で書く。AUIPC を含めて BRU のすべての op が resolve record を書く (§X.8 の【決定】。AUIPC は not-taken、`next_pc = pc + len`、mispredict しない)。`mispred` は BRU が「予測した次 PC と解決した次 PC の不一致」として計算する (§X)。not-taken でも `next_pc = pc + len` を書く。
- `recovered[e]` は、`flush_ctrl` が partial kill を採用したサイクルの終わりの edge で keep の index に立つ。これは BRU の `res` 書込みと同じ edge である (C.4 で採用判定を WB サイクル内に置く)。【決定】理由: `recovered` が `res` より遅れて見えると、commit が `mispred && !recovered` を見て冗長な full kill を出す。
- dispatch は割り当て時に `recovered=0` とする。予測値は上書きしない (T8)。

#### C.1.5 walk の順序づけ

【決定】walk の順序づけは `rob` が行う。partial kill (`ckpt_v=0`) を受けた `rob` は tail を `next(keep)` にした上で、旧 tail から keep の直後までのエントリを若い順に `WALK_W` 個ずつ `o_walk[WALK_W] {valid, cls, rd_arch, old_pdst}` に登録済みで出し、終わるまで `o_walk_busy` を立てる。`has_rd=0` のエントリは `valid=0` の lane として流す。理由: ROB の index を rename に見せずに済み (P2)、rename は受け取った lane を若い順に RAT へ適用するだけになる。

- walk 中は dispatch が止まっているので、旧 tail 側のエントリは上書きされない。
- full kill は walk を打ち切る (rename は arch RAT をコピーする)。partial kill は walk 中には来ない (C.4)。`ckpt_v=1` の partial kill (M3) では walk せず、tail の巻き戻しだけを行う。
- 【M3 で決定】`has_rd=0` のエントリを詰めて流すか: walk サイクル数の分布と mispredict 1 回あたりの回復コストを測り、詰める木の面積と比べて決める。

#### C.1.6 dispatch snapshot と割り当て

- `snap[e]` は、エントリ e の op を割り当てた直後の `{lq_tail, sq_tail, fl_int, fl_fp, bar_seq}` である。dispatch が lane ごとに「その lane までを割り当てた値」を書く。読出しは 1 本で、`flush_ctrl` が resolve のサイクルに、分岐自身が運ぶ `RobTag` で読む (T6)。full kill は snapshot を使わない。
- `rob` は次に割り当てる `RENAME_W` 個のタグ `o_alloc_tag[RENAME_W]` と空き数 `o_free` を登録済みで出す。dispatch はそのうち `take` 個を使う (§5.3 R4)。
- head は commit の `i_retire_cnt` だけ進む。`o_head {valid, tag}` は登録済みで、commit が gate して oldest token にする (C.2.6)。

```
// rob: reorder buffer storage, completion, oldest-exception record, walk sequencing
// Ports (timing contract):
//   i_alloc_valid[RENAME_W]/i_alloc : dispatch group, lanes contiguous from lane 0
//   o_alloc_tag[RENAME_W], o_free   : registered state only
//   i_wb[ISSUE_W+MEM_W]             : WbPacket; done visible to commit next cycle
//   i_vu_done                       : VuDone (M5); the only completion input besides i_wb
//   o_cm[COMMIT_W], o_exc, o_head   : read from registered state with the registered head
//   i_retire_cnt                    : from commit; head advances on the edge
//   i_kill                          : tail := next(keep) or empty; filters exc_q; a partial kill without ckpt starts the walk
//   i_rec_set {valid, tag}          : from flush_ctrl, on the edge that registers the partial Kill
//   i_snap_tag -> o_snap            : combinational read for flush_ctrl
//   o_walk[WALK_W], o_walk_busy     : registered, youngest first
```

---

### C.2 `commit`

#### C.2.1 lane の入力

lane l は次を見る。すべて登録済み状態であり、commit の判断は「登録済み状態 + 登録済みの `Kill` + debug 入力」の組合せ関数である。

- `rob.o_cm[l]` (done, class, rename 情報, OpTag, fflags)、`exc[l] = exc_q.valid && exc_q.tag == tag[l]`、`res[l]`, `recovered[l]`。
- load なら LQ 窓の一致エントリ (poison, `PmaAttr`, mem フィールド)、store なら SQ 窓の一致エントリ。atomic は `atomic_unit` の単一エントリ (atomic は alone で lane 0 にしか来ない)。
- `sb.ordering_empty`, `sb` の空き credit (いずれも §L の登録済み出力)。

#### C.2.2 group 関数

lane ごとの outcome (上から最初に当たったもの):

| 順 | 条件 | outcome |
|---|---|---|
| 1 | `!valid[l] \|\| !done[l]` | WAIT |
| 2 | `exc[l]` | TRAP (`exc_q.rec`) |
| 3 | load で LQ 窓の `poison` | REPLAY (`pc[l]`) |
| 4 | store で SQ 窓の `retire_ok` が偽 (`addr_v && data_v && (kind != IO \|\| wt_done)`、§L.4。IO store は `io_unit` の WT_DONE で `wt_done` が立つまで待つ) | WAIT |
| 5 | `drain[l]` かつ `!sb.ordering_empty` (C6。`ordering_empty` は `atomic_unit` の queue を含む、MP7) | WAIT |
| 6 | `flush[l] == XRET` | RETIRE_FLUSH (XRET, csr の epc) |
| 7 | `flush[l] == NEXT_PC` | RETIRE_FLUSH (SERIAL, `pc[l] + len[l]`) |
| 8 | control op で `res.mispred && !recovered` | RETIRE_FLUSH (BR_CM, `res.next_pc`) (T8) |
| 9 | それ以外 | RETIRE |

flush の kind (XRET、SERIAL、BR_CM、および TRAP、IRQ、REPLAY) は `RedirKind` (§C.4) の値をそのまま使う。

(MD、§D.4) 2 行目は `exc_q.rec.dm` なら outcome DEBUG (kind `DEBUG`、飛び先 `i_dm_halt_pc`) になり、そうでなければ TRAP のままである。DEBUG は TRAP と同じく lane 0 でだけ作用する。flush の優先順位の先頭に `dm_take` (非同期の入場) が入る: `dm_take` > `irq_take` > `trap_fire`/`dbg_fire` > `replay_fire` > RETIRE_FLUSH。下の式の `limit_ok` は MD から §D.5 の合成項 (lockstep、step、icount) になり、`retire[l]` には `!dm_take` が足される。【M4 で決定】式は §D.4 の M4-1 と M4-3、§D.5 の合成で確定した (`dbg_fire = head_go && outc[0] == DEBUG`、`head_go` と `retire` に `!dm_take`、`irq_take` に `!dm_req`)。

retire の式 (正本。§5.12 C1 はこの式の要約):

```
alone_eff[l] = alone[l] || ((is_ld[l] || is_st[l]) && win[l].attr.io_ordered)   // late attribute, PM2
ok[l]   = outcome[l] in {RETIRE, RETIRE_FLUSH} && !killed(i_kill, tag[l])
          && n_st[l] <= MEM_W && n_line[l] <= min(PUSH_W, sb_credit) && limit_ok[l]
cut[l]  = l > 0 && (alone_eff[l] || exc[l] || poison[l])     // these act only as the group head
end[j]  = outcome[j] == RETIRE_FLUSH || alone_eff[j]          // nothing younger joins the group
retire[l] = !irq_take && ok[l] && !cut[l] && AND over j<l of (retire[j] && !end[j])
limit_ok[l] = !i_dbg_retire_limit_en || order_q + l < i_dbg_retire_limit
```

- IO/NC の遅延属性 (§5.5) のうち、commit が合成するのは `alone_eff` だけである。nonspec と drain は `io_unit` が発行の条件 (oldest token、`ordering_empty`) として満たし (§5.14)、IO store の書き込みの完了は 4 行目の `retire_ok` が待つ。
- `n_st[l]` は lane 0..l の store 数で、IO store も数える (alone なので実害は無い)。`n_line[l]` は lane 0..l の store が `sb` に push する line 数で、line を跨ぐ store は 2、cbo.clean/flush/inval と IO store は 0 と数える (§3.2 の `PUSH_W`)。前置和と前置 AND は `tree_pkg` の prefix helper で書く (§5.15)。
- `!killed(i_kill, tag[l])` の項が要る理由: BRU の WB がサイクル t-1、partial kill の採用もサイクル t-1 なら、サイクル t には `recovered=1` の分岐 (RETIRE) と、その後ろの wrong-path の完了済み op が同時に窓に見える。tail が巻き戻るのは t の edge なので、この項が無いと wrong-path の op が retire する。full kill のサイクルはこの項で全 lane が止まり、T4 が成り立つ。
- TRAP と REPLAY は group の先頭 (窓の最古、すなわち lane 0) でだけ作用する。`trap_fire = !irq_take && outcome[0]==TRAP && !killed(i_kill, tag[0]) && limit_ok[0]`。REPLAY も同形で、TRAP が優先する。lane l>0 の TRAP/REPLAY は `cut` で group を切るだけである。
- flush は 1 サイクルに 1 つ: 優先順位は `irq_take` > `trap_fire` > `replay_fire` > 「retire した最年少 lane の RETIRE_FLUSH」。`end` により RETIRE_FLUSH の lane は group の最年少なので、retire した lane の中に RETIRE_FLUSH は高々 1 つである。
- `i_retire_cnt = popcount(retire)` (前置なので先頭からの個数と等しい)。

#### C.2.3 PC の導出と `arch_next_pc_q`

- 不変条件 (所有者 `commit`): ROB の head が valid のとき、head の op の PC は `arch_next_pc_q` に等しい。根拠: `arch_next_pc_q` は最後に retire した op のアーキ上の次 PC か、最後の flush の飛び先である。これと異なる PC の op が head に来るのは、retire 済みの control op が外れていて回復されていない場合だけであり、その場合は RETIRE_FLUSH (BR_CM) が younger を消している。予測した taken が非 control op に付いた場合は、§F の extract が rename より前に正す。
- lane の PC: `pc[0] = arch_next_pc_q`、`next_pc[l] = is_ctrl[l] ? res[l].next_pc : (flush[l] == XRET ? xRET の飛び先 : pc[l] + (is_rvc[l] ? 2 : 4))`、`pc[l] = next_pc[l-1]`。段ごとの配列を持つ generate で書く。xRET の飛び先は `sret[l]` で `trap_unit` の `o_sret_pc` か `o_mret_pc` を選ぶ。
- 【決定】(M1b 統合) `is_ctrl[l] = (fu[l] == BRU)` とし、AUIPC も含める。理由: BRU のすべての op が resolve record を書く (§X.8) ので、commit は op の種類を見分けずに済む。AUIPC の record は not-taken で `next_pc = pc + len`、`mispred = 0` なので、T8 の backstop を起こさない。
- 更新: flush があれば飛び先 (trap vector、xRET の epc、SERIAL の `pc+len`、BR_CM の `res.next_pc`)、REPLAY なら不変、retire があれば最年少 retire lane の `next_pc`。reset 直後の値は `i_reset_pc` である。`i_reset_pc` はパラメータではなく入力 (§4.5) なので reset 値にできず、commit は reset 後の最初のサイクルだけ立つ `boot_q` で `arch_next_pc_q` の代わりに `i_reset_pc` を使う。
- 結果として、同期例外・割込みとも epc は `arch_next_pc_q` である (§5.8 と同値)。
- 【決定】commit は PC を ROB からも FTQ からも読まない。理由: 上の不変条件だけで足り、FTQ に `COMMIT_W` 本の読出しポートを足すことも、ROB に `ROB_N`×64 bit を置くことも要らない。front end が送った命令列と commit の PC 計算は、retire record の (pc, insn) の対が golden と一致することで相互に検査される。

#### C.2.4 retire の副作用

すべて `retire[l]` (と lane 0 の `trap_fire`/`irq_take`) だけを条件とする (C3)。

| 副作用 | 条件 | 宛先 | 本数 |
|---|---|---|---|
| arch RAT の更新と旧 pdst の解放 | `has_rd` | 1 本の配列 `o_ren_cm[COMMIT_W]: RenCm {retire, has_rd, cls, arch, pdst, old_pdst}` を rename (`i_cm`。同じ `{cls, arch}` は若い lane が勝つ) と int/fp 両方の `free_list` (`i_rel`。自分のクラスの lane だけを push) に配る | COMMIT_W |
| LQ/SQ の head 前進 | load/store の個数 | `lq`, `sq` (`o_lq_ret_cnt`, `o_sq_ret_cnt`)。`sq` は retire した store を `sb` へ push する (IO store は push しない) | 1 |
| CSR 書込み | lane 0 が SYS で `csr_wr` | `csr.i_wr_*` (`sys_pending` から) | 1 |
| xRET | `flush == XRET` (`sret` で MRET/SRET を区別) | `csr.i_mret_fire` / `i_sret_fire` (`o_csr.mret`/`sret`) | 1 |
| fflags | `effect.FFLAGS` の lane の OR | `csr.i_fflags_set`, `i_fflags` | 1 |
| FS/VS の dirty 化 | `effect.FS_DIRTY` / `VS_DIRTY` の OR | `csr.i_fs_dirty` / `i_vs_dirty` (新設) | 1 |
| 翻訳の無効化 | SFENCE.VMA, SINVAL.VMA, HFENCE.*, HINVAL.* | I/D の `tlb` と `ptw` (`o_xlate_flush`) | 1 |
| icache の無効化 | `fence_i` (ROB エントリ) | `icache` (`o_icache_inv`) | 1 |
| head の retire | lane 0 の retire | `atomic_unit` と `io_unit` の `i_head_retired` (started latch を下ろし、保持中の op を手放す。M2) | 1 |
| reservation の解除事象 | trap の受付、xRET、satp への書込み。MD から Debug Mode への入場と dret (§D.4) | `atomic_unit` (`o_rsv_clr`) | 1 |
| FTQ と予測器 | retire した最年少 lane の `{ftq, foff}` | `ftq` の `i_cm` へ 1 本の `o_ftq_cm: FtqCommit {valid, ftq, foff}` (§F.3)。valid は retire した lane が 1 つ以上あることなので、full kill のサイクルには立たない。予測器の更新は ftq が commit 済みの範囲から作る (§F.4) | 1 |
| instret | `popcount(retire)` | `csr.i_instret_cnt` | `RETIRE_CNT_W` |

- 【決定】(M1b 統合) commit から ftq へは lane ごとの記録ではなく、retire した最年少の op の位置 1 本 (`FtqCommit`) を送る。理由: ftq は commit 済みの境界を `cm_q`/`cm_foff_q` の 1 組で持ち、予測器の学習も commit 済みの範囲から作る (§F.3) ので、lane ごとの `{is_ctrl, res}` は使わない。この表の旧版の lane ごとの行は §F.3 と食い違っていた。
- 【決定】(M1b 統合) arch RAT の更新と旧 pdst の解放は同じ 1 本の `o_ren_cm` で配る。理由: どちらも同じ lane の同じ ROB フィールドから作り、消費者がクラスと `has_rd` で自分の分を選べる。
- 【決定】「trap した op はアーキ状態に書かない」(§5.8) を lane ごとの 1 本の `retire[l]` に集約し、副作用の側では例外を個別に判定しない。理由: 旧コアは消費者ごとに gate を書き、valid と ack が混在した (`commit_mret`, fflags, vset, vstart, minstret, arch_regs が valid 側, `:7146-7147, :7370-7426, :7808`)。その結果、priv-illegal の rd や trap する AMO/amocas.q の rd が漏れうる (推定。`:6427`, `:6958`、検証計画付録 B の B09 と B36)。
- reservation の解除事象は旧コアの集合 (`:8288-8312`) を受け継ぐが、satp は書込みに限る (旧コアは読み出しでも解除した)。kill では解除しない (§5.4 の非消費者)。他 hart の inv、line の追い出し、SC による解除は §L が持つ。

#### C.2.5 `sys_pending`

```veryl
struct XlateFlush { valid: logic, kind: XfKind, va: logic<64>, asid: logic<16>, all_va: logic, all_asid: logic } // kind: SFENCE, HFENCE_VVMA, HFENCE_GVMA
struct SysPending { valid: logic, tag: RobTag, csr_addr: logic<12>, csr_wdata: logic<64>, xf: XlateFlush }
```

- `fu_sys` は oldest token を持つ op を実行したサイクルに、専用ポートで `sys_pending` を書く (F6)。rd (CSR の旧値) は通常の WB packet で返す。`fu_sys` は例外を出さない (CSR の合法性はすべて decode, C.8)。
- 1 本で足りる理由: SYS は nonspec かつ alone なので、生きている SYS の実行結果は高々 1 つである。
- 不変条件 (所有者 `commit`): `retire[0] && fu[0]==SYS` ならば `sys_pending.valid && sys_pending.tag == tag[0]` (checker で検査)。retire で消費し、`killed(i_kill, tag)` でも落とす (§5.4 の表に記載済み)。
- 旧コアは SFENCE と amocas.q のオペランドを `arch_regs` から読んでいた (`:7850-7851, :8766-8769`)。`arch_regs` は持たない (§5.5)。

#### C.2.6 割込みの受付、oldest token、`head_started_q`

- `irq_q <= {csr.o_irq_pending, o_irq_cause, o_irq_to_s, o_irq_to_vs}` (I1)。
- `irq_ok = !i_dbg_irq_mask || (i_dbg_irq_allow && i_dbg_retire_limit_en && order_q == i_dbg_retire_limit)`。
- `irq_take = irq_q.pending && irq_ok && !head_started_q && !i_kill.valid` (I2)。ROB が空でも受け付ける (epc は `arch_next_pc_q`)。`!i_kill.valid` の 1 項が I2 の 2 つの条件 (kill のサイクルと、アーキ状態を変える retire の次のサイクル) を両方担う理由は §5.13 I2 にある。
- `o_oldest = {valid: rob.o_head.valid && !(irq_q.pending && irq_ok) && !(i_dbg_retire_limit_en && order_q >= i_dbg_retire_limit) && !i_kill.valid, tag: rob.o_head.tag}` (I5)。登録済み状態だけから作る。`rob.o_head` は retire の edge で進む登録済みの値なので、token の付与は retire の次のサイクルになる (§5.12)。
- `head_started_q` (§5.13.1 IR2): 各 unit が開始点の受理 edge で出すパルス `i_started[*]` の OR で立ち、lane 0 の retire、trap、full kill で落ちる。発生源は §5.13.1 の表どおり: `fu_sys`、`io_unit`、`atomic_unit`、`mem_pipe` (D ビットの `nonspec` walk。当初の案では `sq`)、(M5) `vu_adapter`。RTL は M2 統合から `STARTED_N = 4` で、core top が `{mp_start, st_io, st_at, ep_start[SYS_P]}` を配線する。RTL の名前は `commit.started_q` である (§D.4 の名前の対応)。パルスはタグを運ばない (§5.2 の例外)。入力は `i_started[STARTED_N]` で、M1b は `fu_sys` の 1 本だけ (`STARTED_N = 1`。SYS ポートの `exec_port.o_started` を core top が配線する)。
- 統合 (stage g) で合わせる型: `commit.i_priv` は `logic<2>`、`trap_unit.i_priv` と `decode.i_priv` は `csr_pkg::PrivLevel` である。どちらも csr の同じ出力を受ける。
- 受付のサイクル: lane は 1 つも retire しない。commit は flush 要求 (kind=IRQ) を出し、`trap_unit` が cause、委譲、vector を計算して `csr.i_trap_fire` を駆動する。`o_irq_evt = {cause, epc: arch_next_pc_q, order: order_q}`。
- debug 入力 (§5.13) を使うのは `limit_ok`, `o_oldest`, `irq_ok` の 3 か所だけである。

#### C.2.7 `order_q` と retire record

- `order_q` (64 bit) は毎サイクル、record の個数 (`retire[l]` の lane 数 + `trap_fire`) だけ進む。
- record の各フィールドの出所 (§5.12 の表に対応):

| フィールド | 出所 |
|---|---|
| `pc`, `next_pc` | C.2.3 (trap record の `next_pc` は 0) |
| `insn`, `is_rvc` | ROB エントリ |
| `trap`, `cause`, `tval` | `exc_q.rec` と `trap_unit` が選んだ tval (C.3) |
| `priv`, `virt` | retire サイクルの csr の現在値 |
| `rd_kind`, `rd_addr`, `rd_wdata` | `has_rd`, `cls`, `rd_arch`, `obs` |
| `rd2_*` | `atomic_unit` の `o_rd2_valid`/`o_rd2` (amocas.q の rd+1 の値を op の retire まで保持する)。amocas.q は head で alone なので、lane 0 の ATOMIC の record に付ける (§5.5 の U24) |
| `mem_*` | LQ/SQ 窓、atomic は `atomic_unit`。load の `mem_rdata` は `obs` (rd に書いた値) から作る。LQ はデータを持たないので、rd=x0 の load の `mem_rdata` は再構成できず、MASK とする (検証計画の正規化規則) |
| `csr_*` | `sys_pending` (`csr_wr` のとき) |
| `fflags` | ROB エントリ |
| `vec_v`, `vrf_wcnt`, `vrf_hash`, `vtype`, `vl`, `vstart` | M5 まで 0。M5 では VU の retire 情報 (§V) |

- 【決定】`o_retire[COMMIT_W]` と `o_irq_evt` は retire の次のサイクルに登録済みで出す。理由: 観測ポートの組み立てが commit の判断経路を延ばさないようにする。

---

### C.3 `trap_unit`

commit サイクルに評価する組合せモジュールで、入力はすべて登録済みである (`exc_q.rec`, `irq_q`, csr の状態, `arch_next_pc_q`)。出力は csr の `i_trap_*` と、commit への飛び先。

| 項目 | 規則 | 旧コア |
|---|---|---|
| cause | 同期は `exc_q.rec.cause` をそのまま使う。優先順位は発生源が `exc_pkg::exc_prio` で解決済み (§5.8)。割込みは `irq_q.cause`。head の例外と割込みが同時なら割込みを取る (C.2.6)。 | 優先順位のエンコーダが core にあり、FS-off を load/store fault より下に置いていた (`:7213-7230`) |
| 同期の委譲 | `to_s = priv != M && medeleg[cause]`、`to_vs = to_s && virt && hedeleg[cause]` (to_vs は M5) | `o_priv_prev`/`o_virt_prev` を使用 (`:7255-7265`) |
| 割込みの委譲 | `irq_q.to_s`, `irq_q.to_vs` (csr が計算済み) | 同じ |
| tval | `exc_q.rec.tval`。ただし cause 3 (breakpoint) は epc。割込みは 0。 | EBREAK は 0、不正 RVC は展開形 (`:7338-7346`) |
| htval/mtval2 | HS/M に入る trap で、cause ∈ {20, 21, 23} なら `gpa >> 2`、それ以外は 0 (M5) | GPF 以外では古い値が残る |
| GVA | `exc_q.rec.gva` (HS/M に入る trap)。M5。 | ROB 経由の store/AMO GPF で live な MMU 値を読む (`:7281`) |
| tinst/htinst | 0。ただし VS-stage の暗黙の PTE 読みの guest-page fault は擬似命令 `0x3000` (`ExcRec.implicit`、M5) | 常に 0 |
| trap vector | `tvec = to_vs ? vstvec : to_s ? stvec : mtvec`、`base = {tvec[63:2], 2'b00}`、`target = base + (tvec[0] && is_irq ? 4 * code : 0)` | 同じ (`:7480-7491`) |
| xRET の飛び先 | MRET は `mepc`、SRET は `virt ? vsepc : sepc`。retire サイクルの csr 出力を読む (更新は次の edge)。 | 同じ (`:7714-7725`) |

- 【決定】priv と V は csr の現在値を使い、旧コアの `o_priv_prev`/`o_virt_prev` は使わない。理由: priv と V が変わるのは trap と xRET の retire だけで、どちらも full kill を伴う。したがって retire サイクルの現在値は、その op を実行したときのモードと常に等しい。
- 【決定】breakpoint の tval は `trap_unit` が epc で埋める。理由: ACT4 の構成 (`test/act/config/heliodor/heliodor.yaml:171`, REPORT_VA_IN_MTVAL_ON_BREAKPOINT) と一致させる。MD まで Sdtrig の trigger を持たないので cause 3 の発生源は EBREAK だけであり、decode に PC を配る必要もない。【決定】(MD、§D.6) MD からは trigger (action=0) も cause 3 を起こす。その tval は発生源 (execute は `ifu`/`extract`、load/store は `mem_pipe`) が `ExcRec.tval` に載せ、`trap_unit` は `ExcRec.trig=1` ならそれを、`trig=0` (EBREAK) なら epc を使う。icount の action=0 は非同期の breakpoint で、epc は `arch_next_pc_q` である。
- 【決定】(MD、§D.4) Debug Mode 中の trap は CSR を書かない: `trap_unit` は `csr.i_trap_fire` を出さず、飛び先を EBREAK なら `i_dm_halt_pc`、それ以外の例外なら `i_dm_exc_pc` にする。dret の飛び先は dpc (`o_dret_pc`)。
- decode 不正の tval は元の符号化 (RVC なら 16 bit) を発生源が `ExcRec.tval` に載せる (ACT4 構成の REPORT_ENCODING_IN_MTVAL_ON_ILLEGAL_INSTRUCTION)。cause 22 も同じ規則とする (M5)。
- 特権検査はしない。合法性はすべて decode で済んでいる (C.8)。
- 【M5 で決定】VS-stage の暗黙アクセスによる guest-page fault で、spec が tinst に擬似命令値を要求するかを照合する。要るなら `ExcRec` に `implicit` bit を足す (§5.8 で予告済み)。【M5 で決定、ユーザ承認】要る: 特権仕様は、VS-stage の暗黙のアクセスの guest-page fault で htval/mtval2 に 0 でない GPA を書くなら、htinst/mtinst に擬似命令を書くことを求める (0 を書けるのはそれ以外の trap)。`ExcRec.implicit` を足し、`ptw` が G-stage の walk の目的 (VS-stage の PTE か最終の GPA か) から立てる。`trap_unit` は guest-page fault で `implicit` なら `0x3000` (VS-stage 翻訳のための 64 bit の読み) を、それ以外は 0 を書く。VS-stage は Svade (§M.12) なので PTE の書き込み (`0x3020`) は起きない。旧コアは常に 0 を書いていた。【MI 手順 2 で改訂】VS-stage が henvcfg.ADUE に従うようになったので、VS-stage の PTE の A/D の書き込みを G-stage で store として翻訳する暗黙のアクセスが起きる。`ExcRec.imp_wr` を足し、その guest-page fault では `0x3020` を書く。
- 【M5 で実装】VS への委譲は `to_vs = to_s && virt && hedeleg[cause]` (割込みは csr の `to_vs`)、tvec は `to_vs ? vstvec : to_s ? stvec : mtvec`。htval/mtval2 は guest-page fault なら `ExcRec.gpa` (= GPA >> 2)、それ以外の trap では 0 で、csr は HS/M に入るすべての trap で書く (付録 B の B25)。GVA は V = 1 からの trap で tval が番地である cause (0、1、3-7、12、13、15、20、21、23) すべてと、V = 0 では発生源が `ExcRec.gva` を立てたもの (HLV/HSV と、MPRV で MPV = 1 のアクセス) に立てる。hstatus.SPVP は V = 1 から HS に入る trap でだけ書く (B25)。
- 【MI 手順 3 で決定】Ssdbltrp の double trap は `trap_unit` が決める: 委譲先が HS で `mstatus.SDT` (csr の `o_sdt`、menvcfg.DTE で gate 済み) が 1、または委譲先が VS で `vsstatus.SDT` (`o_vsdt`、menvcfg.DTE と henvcfg.DTE で gate 済み) が 1 なら、その trap を M への cause 16 (例外) に置き換える。mtval、GVA、mtinst は置き換えた trap が M に入った場合と同じ値を書き、mtval2 には置き換えた trap が書くはずだった mcause の値 (割込みなら最上位 bit 付き) を書く。tvec は mtvec で、割込みを置き換えても vectored の offset は付けない (cause 16 は例外)。Sail (`sys_control.sail` の `trap_handler` と `double_trap_cause`) と同じ。Smdbltrp は Sail が Ssdbltrp に要求しないので入れない (M への trap では SDT も MDT も変えない)。retire record の cause は op が起こした例外のまま残す (op の結果の記録であり、どの CSR に書いたかではない)。
- 【計画】(M3 で決めるとしていたが、判定できず計画に残した。core 全体の synth が dynamic range select に対応しておらず走らないので、CP の分解ができていない) trap 段を足すか: 深さは「cause から委譲ビットの選択、tvec の加算」で、入力はすべて登録済みである。CP の分解で `trap_unit` が名指しされた場合に限り、出力を登録し、commit は lane 0 の TRAP を 1 サイクル待たせる。commit の outcome に 1 条件を足すだけの局所変更である。

---

### C.4 `flush_ctrl`

入力: BRU を持つ WB ポートの resolve (`BRU_N` 本。FU トポロジ表から導くパラメータで、M1b から任意の本数を受ける。cfg_w2 で 1、cfg_w4 で 2)、commit の flush 要求 `{valid, kind, pc}`、`rob.o_walk_busy`、snapshot の読出し、自分の出力 `Kill` の帰還。

選択 (サイクル t、組合せ):

1. commit の flush 要求があれば full kill を採用し、partial の候補はすべて捨てる (T1)。
2. なければ、`mispred && !killed(kill_q, tag)` の resolve の中から最古を `older` の木で選ぶ (`BRU_N=1` なら木は退化する)。
3. partial を採用するのは `!kill_q.valid && !rob.o_walk_busy` のときだけである。捨てた resolve は T8 が commit で拾う。

登録 (t+1 に有効):

- full: `Kill {valid, full=1}`。`Redirect.pc` は commit の要求 pc。
- partial: `keep` = 分岐のタグ、`lq_tail/sq_tail/fl_int/fl_fp/bar_seq` = `snap[keep]`、`ftq_tail = next(br.ftq)` (`BrResolve` が運ぶ分岐の FTQ タグ。keep は RobTag なので FTQ タグを持たない)、`ckpt` (M3)。`Redirect = {pc: res.next_pc, ftq_keep: br.ftq, foff: br.foff, taken: res.taken, kind: BR}`。
- full で commit の要求が T8 の backstop (BR_CM) のとき: `Redirect = {pc: res.next_pc, ftq_keep: 分岐の ftq, foff, taken, kind: BR_CM}`。それ以外の full では `foff`/`taken` は無効で、`kind` は要求の kind。
- partial を採用したサイクルの edge で `rob` の `recovered[keep]` を立てる (C.1.4)。

`RedirKind` (定義は `core_types`、§5.4。生成するのは `flush_ctrl` だけ): `BR` (BRU の resolve による部分 kill)、`BR_CM` (commit 時の検査 T8 による full kill)、`TRAP`, `IRQ`, `XRET`, `SERIAL`, `REPLAY`。`BR` と `BR_CM` のときだけ `Redirect.foff`/`taken` が有効である。§F はこれを予測器の回復方針と発火カウンタにだけ使い、飛び先の計算には使わない。

不変条件 (所有者 `flush_ctrl`):

- `Kill` と `Redirect` は同じサイクルに有効になる。`Kill` は 1 サイクルに 1 つ (T1)。
- full kill の `Redirect.pc` は commit が決めたアーキ上の次 PC であり、fetch 側のポインタは使わない。
- 連続する partial kill は出さない。kill の直後のサイクルは、rob が walk を始める前でも partial を採用しない。

- 【決定】(M3) kill の配布に段を足さない。synth で `flush_ctrl::<cfg_w4>` 単体を測ると 1.780 ns / 21 段 (`kill_q` → `i_wb` → `tree_oldest` → `s_br` → `kill_q`) で、旧コアの壁 (13-15 ns) の約 1/8 だった。下の条件 (CP 分解で名指しされる) に当たらない。この測定は wire load を含まないので fan-out は見えず、`rob` の snapshot 読出し (`o_snap`) を含むモジュールをまたぐ経路も測っていない。段を足す条件と制約は次のとおり: cfg_w4 の CP 分解で kill の fan-out が名指しされた場合に限る。制約: `rob.recovered` は Kill を登録するのと同じ edge で書く (C.1.4、C.2.2 の `!killed()` 項の論拠)。段を足すときは `i_rec_set` も同じ段だけ遅らせ、両者が同じサイクルに見えるようにする。Kill だけを遅らせると、`recovered=1` が見えていて Kill がまだ無効なサイクルに wrong-path の op が retire する。したがってこの変更は §2.1 P3 の意味での局所変更ではなく、`flush_ctrl` と `rob` の 2 か所と、遅れた間に T8 が冗長な full kill を出しうる分の発火数の確認を伴う。測るものは、段を足したときの冗長な T8 の発生数と CP の改善量である。
- T9 (walk 中により古い kill を受け入れるか): 【決定】(M3、U23) 受け入れない。測定と理由は §5.4 T9。

---

### C.5 `csr` の接続

【決定】csr の commit 側は 1 本のインタフェースのまま再利用し、lane 間の集約は commit が行う。理由: csr の累積器は、同じサイクルの CSR 書込みや trap と排他であることを前提にしている (`csr.veryl:1163-1189` のコメント「1-wide commit makes this mutually exclusive」)。alone 規則と、trap が group を空にする規則で、この排他が構造的に成り立つ。

| csr のポート | 駆動元 | 条件・備考 |
|---|---|---|
| `i_rd_addr` / `o_rd_data` | `fu_sys` | 唯一の読み手。token 保持 op の実行時だけ |
| `i_wr_en/addr/data` | commit | `retire[0] && fu==SYS && csr_wr`、値は `sys_pending` |
| `i_trap_fire/pc/cause/tval/to_s/to_vs`, `i_htval`, `i_trap_gva` | `trap_unit` | `trap_fire \|\| irq_take`。M1-M4 は `to_vs`, `htval`, `gva` を 0 に固定 |
| `i_mret_fire`, `i_sret_fire` | commit | lane 0 の XRET の retire |
| `i_instret_cnt` (幅パラメータ `INSTRET_CNT_W` 付き、既定 1。旧コアは既定値のまま) | commit | `popcount(retire)` |
| `i_fflags_set`, `i_fflags` | commit | lane 間 OR |
| `i_fs_dirty` (新)、`i_vs_dirty` (新, M5) | commit | lane 間 OR。V=1 では vsstatus 側も dirty にする (M5) |
| `i_vxsat_set`, `i_vset_wr`…, `i_vstart_wr`… | commit (M5) | 【決定】(M5) `sys_pending` と同形の単一レジスタ `commit.vec_q` で渡す。`vu_adapter` の `VuDone` が運ぶ `VecSide` を `vec_q` に置き、lane 0 の VEC op の retire で vset (`vcfg_v` のとき)、vstart (0)、vxsat を csr に書き、要素アクセスの trap では vstart に fault した要素を書く。理由: VEC op は nonspec かつ alone なので、完了済みで未 retire の VEC op は常に高々 1 つであり (VA5)、ROB の各エントリに vector の側帯を持たせる必要がない。 |
| `i_hpm_events` | 各所有者の登録済みビットを top で連結 (C.7) | |
| `i_mtime`, `i_irq_*` | core の外部ポート | |
| `o_priv`, `o_virt`, status/envcfg/counteren 系 | decode (C.8)、`tlb`/`ptw` (X1)、`trap_unit` | |
| `o_irq_pending/cause/to_s/to_vs` | commit (`irq_q`) | |
| `o_priv_prev`, `o_virt_prev`, `o_dbg_*` | 新コアは使わない | M6 で旧コアと一緒に消える |

- 不変条件 (所有者 `commit`): 1 サイクルに csr へ入るのは、{trap, xRET, CSR 書込み} のうち高々 1 つで、それがあるサイクルには fflags、dirty、vset、vstart の入力は 0 である。これで csr の NBA 上の上書き順 (累積器が同サイクルの書込みに勝つ、trap が書込みを捨てる) は観測されない。
- minstret の書込み: minstret に書く CSR op は alone なので、そのサイクルの増分は書込みで抑止され、書いた op 自身は数えない (C8, rv64mi `instret_overflow` の期待どおり)。
- csr の変更 (§4.4):
  - 追加のみ (M1-M2): `i_instret_cnt` (幅はパラメータ `INSTRET_CNT_W`、既定 1 で旧コアは従来の 1 bit を与える)、`i_fs_dirty`/`i_vs_dirty` (旧コアは 0)、decode 用の出力 (mcounteren, scounteren, hcounteren, mstatus.TW, hstatus.VTW, menvcfg/senvcfg/henvcfg の CBIE/CBCFE/CBZE と STCE)。
  - 挙動の修正 (C.9 で「csr 修正」とした行): 最初の修正が必要になった時点 (M2 を想定) で `src/v14/v14_csr` を凍結コピーし、旧コアはそちらを使う。
  - 【決定】(M2 統合) `v14_csr` を凍結し、`src/core/csr.veryl` は新コア専用になった。以後 csr にポートを足すブランチは `src/core/csr.veryl` を直接編集し、`v14_csr` を写し直さない。理由: 凍結の後は 2 つが別物で、写し直すと新コア側の修正が消える。M2 で足した入出力: `i_hart_id` (mhartid)、パラメータ `MISA` (core top の定数、C.9)、`i_fs_dirty`、`o_mstatus_tw`、`o_mcounteren`/`o_scounteren`、`o_menvcfg`/`o_senvcfg`、Supm/Ssnpm の `o_pmm_m/s/u` (mseccfg/menvcfg/senvcfg の PMM。`mem_pipe` の m0 の pointer masking が使う)、`o_data_priv` (MPRV=1 なら MPP、それ以外は現在の特権)。データの翻訳と PMP の特権は `o_data_priv` から取る (§M.7)。HPM のバスは csr の中で登録してから数える。
  - (MD、§D.4、§D.9) csr に足すもの: dcsr/dpc/dscratch0/1、`o_debug_mode` (登録済み)、`i_dm_enter {cause, dpc}`、`i_dret_fire`、`o_dret_pc`、Debug Mode での priv := M と dret での復帰 (新しい特権が M 未満なら MPRV を落とす)、`o_data_priv` の mprven の規則、stopcount によるカウンタの停止、`o_dm_stoptime`、0x7A0-0x7A5 の `trig_unit` への読み書きの振り分け。いずれも §C.5 の不変条件 (1 サイクルに csr へ入るのは trap、xRET、CSR 書込みのうち高々 1 つ) に入場と dret を足して保つ。
  - 【MI 手順 3 で決定】RVA23.1 の optional で csr に足したもの: srmcfg (Ssqosid、RCID と MCID は 12 bit ずつ)、miselect/siselect/vsiselect (Smcsrind/Sscsrind、0-0xFFF を持ち、書き込みの上位 bit は捨てる)、sireg/sireg2 の窓 (Smcdeleg、下の C.7)、menvcfg.CDE と DTE、henvcfg.DTE、mstatus/sstatus/vsstatus の SDT (Ssdbltrp)、mstateen0 の CSRIND と SRMCFG、hstateen0 の CSRIND。出力 `o_siselect`/`o_vsiselect` (decode が sireg* の合法性に使う)、`o_sdt`/`o_vsdt` (`trap_unit`)。SDT の規則は Sail に合わせた: 記憶した SDT は menvcfg.DTE (vsstatus は henvcfg.DTE も) が 0 の間 0 を読み、DTE が 0 の間の書き込みは 0 を書く。SDT を 1 にする書き込みは同じ書き込みで SIE を 0 にする。HS への trap は SDT を 1 にし、VS への trap は vsstatus.SDT を 1 にする。HS からの SRET は SDT を 0 にし、M からの MRET と SRET は戻り先が U、VS、VU のときだけ 0 にする。VS からの SRET と、戻り先が VU の xRET は vsstatus.SDT を 0 にする。henvcfg.DTE は menvcfg.DTE が 1 のときだけ書ける (Sail の `legalize_henvcfg`)。

---

### C.6 fence 系と satp

各命令の OpClass (fu、nonspec、drain、flush、alone、`ld_barrier`) の正本は §5.5 の表であり、本表は retire の条件と retire 時の動作を定める。

| 命令 | retire の条件 | retire 時の動作 | 旧コアとの差 |
|---|---|---|---|
| FENCE, FENCE.TSO | C6 | なし (若い load の待ちは §L.10 の `ld_barrier` 規則で解ける) | 同じ |
| PAUSE、rd=x0 の hint | なし | なし | 同じ |
| FENCE.I | `sb.ordering_empty` | `o_icache_inv`、full kill で `pc+4` から refetch (FENCE.I には RVC の形が無い) | dcache の sweep を持たない (D3) |
| SFENCE.VMA, SINVAL.VMA | 同上 + `sys_pending` | `o_xlate_flush {va, asid, all_va: rs1==x0, all_asid: rs2==x0}`、full kill | 旧は refetch せず (`:8451` の commit_redirect に sfence の arm が無い)、オペランドは `arch_regs` |
| SFENCE.W.INVAL, SFENCE.INVAL.IR | `sb.ordering_empty` (C6。SYS op ではないので `sys_pending` は無い) | full kill だけ | 同じ |
| HFENCE.VVMA/GVMA, HINVAL.* (M5) | SFENCE.VMA と同じ (`sb.ordering_empty` + `sys_pending`。SYS op、§5.5) | `o_xlate_flush {kind, ...}`、full kill | 旧は `is_sfence` に相乗り |
| CSR 書込み (satp を含む) | なし | csr 書込み、full kill | 旧は satp/frm/fcsr だけ redirect |

- `o_xlate_flush` は I/D の `tlb` と `ptw` の両方に入る。契約 (所有者 `tlb`/`ptw`, §M): 同じサイクルの install より flush が勝つ。`ptw` は flush を full kill と同じく epoch の更新として扱い、flush より前に始まった walk の結果を install しない。理由: flush パルス (retire サイクル t) と full kill (t+1) の間に完了した walk が、古い翻訳を TLB に入れないようにするため。
- FENCE.I が成り立つ前提 (所有者 §S、§S.6): `sb` から L1D に入った store を、I read slot の fill が観測できること (coherent ifetch)。tohost の検出は retire ポートで行うので、FENCE.I に依存しない (PM5)。
- satp: 【決定】`satp_shadow` も偽の ifault 注入も持たない (X5)。csrw satp は CSR 書込みとして retire し、full kill 後の refetch は新しい satp で翻訳する。Linux head.S の trampoline では、satp 書込みの直後の `pc+4` の fetch が本物の instruction page fault (cause 12, epc = tval = `pc+4`) を起こす。旧コアは同じ trap を偽造し、satp の書込みを捨てていた (`:7050`, `csr.veryl:905` と `:1047`)。差は C.9 の #1 (検証計画付録 B の B02) で吸収する。
- satp の書込みは TLB を flush しない (spec どおり。ASID 付きの TLB が文脈を区別する)。M2 統合の実装もこのとおりで、satp の書込みが起こすのは full kill による実行中の walk の stale 化だけである (§M.8.1)。
- vsatp, hgatp, hstatus, PMP, envcfg への書込みも、同じ「CSR 書込みは full kill」の規則に入る。旧コアの翻訳 barrier (`rob.veryl:751-774`) はこれらを覆っていなかった。

---

### C.7 カウンタと HPM 事象

- mcycle は csr 内部のまま。minstret は `i_instret_cnt`。time は `i_mtime` (lockstep 時の tick は §S.5 と検証計画)。
- 【決定】csr の 8 bit HPM バスの符号化は保ち、各ビットの意味を新コアの構造で定義し直す。各ビットは所有モジュールの登録済み出力であり、top は連結するだけである (§2.2 M2)。理由: 旧 synth では `dcache_stall -> rob_commit_ack -> mhpm` が最長経路の終点だった。計数は統計なので 1 サイクルの遅れはどのテストにも影響しない。

| sel | 事象 | 所有者 | 備考 |
|---|---|---|---|
| 1 | retire した control op の `res.mispred` (recovered を含む) | `commit` | |
| 2 | `Redirect` の発行 | `flush_ctrl` | |
| 3 | rename の入口が空 (stall でも redirect でもない) | rename (§R) | |
| 4 | rename/dispatch が資源不足で止まった | dispatch (§R) | |
| 5 | memory port のいずれかが要求を運んだ (MEM_W 本の OR。load, drain, PTW, VU) | `mem_port_arb` (§L) | `test_arch_hpm_counter` と `test_arch_sscofpmf` が 0 より大を要求する |
| 6 | retire した lane が 0 | `commit` | |
| 7 | 発行済みの load が memory を待っている | `lq` (§L) | 旧コアと意味が変わる |
| 8 | 予約 | | ポート飽和の事象を足すのは M3 の sweep で使う場合に限るとしていた。【決定】(M3) 足さず、予約のまま。sweep はポートの使用率を `o_perf` の `iss[]` で測り、HPM を使わなかった |

- 旧コアの事象源 (`:13196-13207`) はどれも新コアに存在しない構造である。
- counter CSR の読み値は lockstep で比較しない (検証計画付録 B の B15、MASK:CNT)。
- 【MI 手順 3 で決定】Smcdeleg/Ssccfg の counter 委譲: menvcfg.CDE = 1 で mcounteren[i] = 1 の counter i は、siselect = 0x40 + i のとき sireg で mcycle (i = 0)、minstret (i = 2)、mhpmcounter i (i ≥ 3) として、sireg2 で mhpmevent i (i ≥ 3) として読み書きできる。sireg2 から見た mhpmevent の MINH (bit 62) は 0 を読み、書き込みは MINH を変えない。csr は sireg/sireg2 の番地を対応する M の番地に読み替えてから既存の読み書きと counter の増分抑止に通すので、窓を通した書き込みも直接の書き込みと同じに扱われる。cyclecfg/instretcfg (sireg2 の i = 0、2) は Smcntrpmf が無いので不正命令。scountinhibit は mcountinhibit の委譲された bit の別名だが、mcountinhibit が 0 を読む (MI 手順 1 の構成) ので scountinhibit も 0 を読み書き込みを捨てる。scountovf を VS から読むと hcounteren でも mask する (Sail の `get_scountovf`、MI 手順 3 で直した)。Sscofpmf の LCOFI については、hvip.LCOFI を求めるのは Smaia/Ssaia を持つ場合だけなので、足すものは無い。

---

### C.8 decode 時の特権・状態検査 (規則表)

§5.5 の決定により、特権と状態に依存する合法性はすべて decode で、commit 済みの CSR 状態に対して評価し、不正な op は `NONE` に例外を付けた op にする。本節は規則表の所有者で、評価は §R の `decode` が実装する。CSR の存在、最低特権、読み出し専用、FS/VS ゲート、counteren ビット、H 階層は、`csr_pkg` に追加する CSR 属性表 1 つから引く (追加のみ)。旧コアは CSR 番地を 3 か所に持ち (`csr_pkg`, `csr.veryl:208-316`, core のリテラル)、`csr_pkg` の定数はどこからも参照されていなかった。

| 検査 | 不正の条件 (V=1 の扱いは M5) | cause | 旧コア | M |
|---|---|---|---|---|
| CSR の存在 | 属性表に無い番地 | 2 | 0 を読み書込みを捨てる | M1b |
| CSR の特権 | `addr[9:8]` > 実効特権 | 2 (VS 階層は 22) | 2 のみ | M1b |
| RO への書込み | `addr[11:10]==3 && csr_wr` | 2 | 書込み意図ではなく opcode で判定 | M1b |
| xRET | MRET は priv != M。SRET は U、または S で TSR=1 | 2 (VU/VTSR は 22) | 検査なし (`:7146-7147`) | M1b |
| SYSTEM の未定義 | SYSTEM funct3=000 の未定義 funct12 (MD までは DRET を含む。ECALL、EBREAK、MRET、SRET、WFI、SFENCE/SINVAL 系、WRS.NTO/STO 以外) | 2 | NOP として実行 | M1b |
| DRET | Debug Mode の外 (§D.4) | 2 | NOP として実行 (B30) | MD |
| debug CSR | dcsr、dpc、dscratch0/1 (0x7B0-0x7B3) へのアクセスで Debug Mode の外 (§D.14) | 2 | 存在しない | MD |
| counteren | S/U からの cycle/time/instret/hpmcounterN で mcounteren (U は scounteren も、V=1 は hcounteren も) のビットが 0 | 2 / 22 | 検査なし | M2 |
| Sstc | stimecmp は mcounteren.TM && menvcfg.STCE (vstimecmp は hcounteren/henvcfg も) | 2 / 22 | 検査なし | M2 |
| FS=Off | FP 演算、FP load/store、fflags/frm/fcsr | 2 | commit で判定、メモリアクセスの後、FP CSR は対象外 | M2 |
| TVM | S での satp アクセス、SFENCE.VMA/SINVAL.VMA | 2 (VTVM は 22) | commit で判定 | M2 |
| U の SFENCE 系 | U での SFENCE/SINVAL/Svinval fence | 2 (VU は 22) | VU は検査なし | M2 |
| WFI | U、または S で TW=1 | 2 (VTW は 22) | 常に NOP | M2 |
| stateen | M 未満から hstateenN/sstateenN を mstateenN.SE = 0 で、senvcfg/henvcfg を mstateen0.ENVCFG = 0 で、siselect/sireg*/vsiselect/vsireg* を mstateen0.CSRIND = 0 で、srmcfg を mstateen0.SRMCFG = 0 でアクセス。V=1 で mstateen の bit が 1 で hstateen の bit が 0 なら 22 (CSRIND は siselect と sireg* だけ) | 2 / 22 | 存在しない | MI |
| 間接 CSR | sireg* を V=0 で: menvcfg.CDE = 0、siselect が 0x40-0x5F の外か 0x41、mcounteren[i] = 0、sireg と sireg2 以外、sireg2 で i < 3。V=1 の sireg* は 22、ただし VS で hstateen0.CSRIND = 1 なら vsiselect が窓の内で CDE = 1 のときだけ 22 で、それ以外は 2。vsireg* は V=0 で 2、V=1 で 22。mireg* は存在しない | 2 / 22 | 存在しない | MI |
| counter 委譲 | scountinhibit は menvcfg.CDE = 0 なら (M でも) 2、V=1 なら 22。scountovf は CDE = 1 で V=1 なら 22 | 2 / 22 | 存在しない | MI |
| srmcfg | V=1 なら 22 (stateen の行が先に 2 にする) | 22 | 存在しない | MI |
| CBO | S/U で menvcfg (U は senvcfg も) の CBIE/CBCFE/CBZE が禁止 | 2 / 22 | 検査なし | M2 |
| 予約符号化 (AMO) | AMO の予約 funct5 | 2 | 実行 | M1b |
| 予約符号化 (その他) | AMO の予約幅、静的な予約 rm | 2 | 実行 | M2 |
| 予約符号化 (LOAD/STORE) | LOAD の funct3=111、STORE の funct3=1xx (整数の LOAD/STORE opcode。FP の load/store は別 opcode) | 2 | 実行 (B30) | M2 |
| vector 命令 | OP-V と vector の load/store すべて (VU が無い M1-M4、§R DC6) | 2 | VU で実行 | M1b |
| 動的丸めの予約値 | rm=DYN の FP 命令で、frm が予約値 (101-111) を持つ (§R DC2) | 2 | 実行 | M2 |
| 不正な OP-V | decoder が `illegal` を立てた vector 符号化 | 2 | ROB head が wedge (`:5971, :6075`) | M2 |
| VS=Off, vill | vector 命令と vector CSR | 2 | mstatus.VS のみ、VU 実行後 | M5 |
| H 命令 | HLV/HSV/HFENCE/HINVAL を V=1 で、U で HU=0 | 22 / 2 | VU の HFENCE は検査なし | M5 |

- 【決定】属性表に mvendorid, marchid, mimpid, mconfigptr, mcountinhibit を「存在・RO・値 0」で登録する。理由: 旧コアはこれらを未実装のまま 0 で読ませており、boot の firmware が m*id を読む。存在しない CSR を trap にしても boot の挙動は変わらない。
- 【決定】(M2 統合、MD まで) Sdtrig の trigger の CSR (tselect 0x7A0、tdata1 0x7A1、tdata2 0x7A2、tcontrol 0x7A5) は存在する CSR として登録し、0 を読み書き込みを捨てる (trigger は 1 つも実装しない)。理由: rv64mi の breakpoint が tselect を読み書きし、0 が読めれば trigger 無しとしてテストを飛ばす。存在しない CSR にすると cause 2 の trap で止まる。この決定は MD で §D.14 の存在表 (`TRIG_N` 個の mcontrol6/icount、tdata3、tinfo、tcontrol の mte/mpte) に置き換わる。【MD 手順 6 で置換】`csr_pkg::csr_exists` に tdata3 (0x7A3) と tinfo (0x7A4) を足し、0x7A0-0x7A5 は `trig_unit` が持つ (§D.6)。
- 【決定】(MD、§D.14) dcsr、dpc、dscratch0/1 は CSR 属性表に「Debug Mode でだけ存在」の属性で登録し、decode は csr の登録済み出力 `debug_mode` に対して評価する。`debug_mode` が変わるのは入場と dret の full kill だけなので、priv と同じ論拠で decode 時の値は op から見て正しい。Debug Mode の EBREAK は `ExcRec.dm=1` で再入場し、Debug Mode の外の EBREAK は現在の特権の dcsr.ebreakm/s/u が 1 なら `dm=1` を付ける。
- 【決定】(M2 統合) decode の M2 行は csr の登録済み出力 (`DecCsr {tw, fs, mcounteren, scounteren, menvcfg, senvcfg}`) に対して評価する。counteren の行に加え、stimecmp は HS で mcounteren.TM と menvcfg.STCE の両方を要する。
- 【決定】WFI は、合法なら NOP (D2)、上表の条件では trap とする。理由: ACT4 の参照である Sail は U-mode の WFI と TW=1 の S-mode の WFI を illegal にする。NOP は「有界時間で完了する」ので spec 上は trap しなくてもよいが、ACT4 の比較対象に合わせる。boot の WFI は S-mode・TW=0 だけなので lockstep には影響しない。M2 で確認した: ACT4 の `sail.json` は `wfi_is_nop: false`、`wfi_available_to_user_mode: false` で、この規則と一致する。
- 【M5 で実装】H の行 (`decode` の `illegal` は {不正命令、仮想命令} の 2 bit を返し、両方なら不正命令が勝つ。cause 22 の tval も命令の符号化): HLV/HLVX/HSV は V=1 で 22、V=0 の U で hstatus.HU = 0 なら 2。HFENCE/HINVAL は V=1 で 22、U で 2、HS で mstatus.TVM なら GVMA だけ 2。SFENCE.VMA/SINVAL.VMA は VU で 22、VS で VTVM なら 22。SFENCE.W.INVAL/INVAL.IR は VU で 22。SRET は VU で 22、VS で VTSR なら 22。WFI は mstatus.TW なら (M 以外のどのモードでも) 2、そうでなく VU か VTW の VS なら 22。CSR は、HS で許されるアクセス (mstatus.TVM を除く) を V=1 から hypervisor と VS の CSR (`addr[9:8] = 2'b10`) へ、VU から S の CSR へ行うと 22、VS の satp は VTVM なら 22、HS の hgatp は TVM なら 2。counter は mcounteren が 0 なら 2、そうでなく V=1 で hcounteren が 0 (VU では scounteren も) なら 22。VS の stimecmp は mcounteren.TM と menvcfg.STCE が無ければ 2、hcounteren.TM と henvcfg.STCE が無ければ 22。CBO は menvcfg (V=0 の U は senvcfg も) が禁じれば 2、V=1 で henvcfg (VU では senvcfg も) が禁じれば 22。FS=Off は V=1 では vsstatus.FS = Off も含む。ECALL は VS で 10、VU で 8。EBREAK の Debug Mode 入場は VS/VU で dcsr.ebreakvs/ebreakvu。HINVAL.VVMA/GVMA は再利用の decoder が知らないので `decode` が SYSTEM の符号化から拾い、SFENCE と同じ OpClass にする。SFENCE.VMA/SINVAL.VMA を V=1 で retire すると HFENCE.VVMA と同じ無効化 (hgatp の VMID) になる。旧コアの H の directed のうち、counteren を立てずに guest で time/stimecmp を読むもの (hsstc、hvtmr) と、VS-stage の PTE を書き換えて M の `sfence.vma` で済ませるもの (htwostage、HFENCE.VVMA が要る) はテスト側を直した (どちらも旧コアの逸脱に依存していた。付録 B の B23 の系統)。
- 【MI 手順 3 で決定】間接 CSR、counter 委譲、srmcfg の行。Sail 0.16 は Sscsrind/Smcsrind と Smcdeleg/Ssccfg を持たないので仕様 (`smcsrind.adoc`、`smcdeleg.adoc`) に従い、Ssqosid は Sail (`ssqosid.sail` と `stateen_access_checks.sail`) に従った。仕様が UNSPECIFIED とする「実装していない select 値での *ireg* のアクセス」は、仕様の推奨どおり不正命令にした (V=1 の sireg* は、HS で実装されていない vsiselect の値なら 2)。実装している select 値は Smcdeleg の 0x40-0x5F だけで、miselect の値は 1 つも実装しないので mireg* は CSR 属性表に載せず常に不正命令になる。sireg* と vsireg* は H の「HS で合法なら 22」の規則ではなく Sscsrind の規則に従う (仕様がそう定める)。decode は siselect と vsiselect を commit 済みの csr の出力から読む。siselect の書き込みは他の CSR の書き込みと同じく flush を伴って retire するので、decode 時の値は op から見て正しい (他の行と同じ論拠)。
- 不正判定が decode にあるので、FS=Off の FP load がメモリに触れることも、illegal と load fault の優先順位が逆転することも構造的に起きない。

---

### C.9 旧コアの仕様逸脱と allow-list (D4)

新コアはアーキテクチャ的に正しく作り、golden との差は検証計画 (`doc/phase15_verification_plan.md`) 付録 B の許容差異表で吸収する。【決定】allow-list の語彙と行番号は検証計画付録 B のものを唯一の正本とし、本節は付録 B の行番号 (B01-B56) で参照する。本節が決めるのは新コア側の挙動だけである。扱いの語彙 (REPLAY、NORM、MASK:<tag>、EXCL:<tag>、STOP:<tag>、OUT、SAME) の意味も付録 B に従う。理由: 2 か所でタグ名を持つと、書式だけでなく扱いの意味まで分かれる。「推定」の行は M2 の前に golden 上の directed test で確かめる (D4)。本表は commit・trap・CSR の範囲に限る。misaligned や fetch の straddle などは §L, §M, §F の表にある。

| # | 旧コアの逸脱 (根拠) | 新コア | 付録 B の行と扱い |
|---|---|---|---|
| 1 | 最初の S-mode Sv39 satp 書込みで偽の instruction page fault。書込みは捨てられ retire にも数えない (`:7050`, `csr.veryl:905` 対 `:1047`) | retire 後に `pc+4` で本物の fault (C.6) | B02: NORM (N4) と MASK:SATP_ENABLE_WIN |
| 2 | MMU は sfence か satp アクセスまで古い satp を使う (`:7181`) | 書込み直後から新しい satp | B03: boot に影響しなければ SAME、影響すれば EXCL:SATP_LAG (M2 前に golden で判定) |
| 3 | CSR の読み出しが書き戻す: counter の巻き戻し、mip/sip の LCOFIP 消去、csrr satp/frm/fcsr による flush と reservation 解除 (`:7000`) | `csr_wr` のときだけ書く | B13: NORM (N9)、値の差は MASK:CNT と STOP:SD |
| 4 | minstret が retire 数でない: 保持サイクルと replay を数え、slot 1 を数えない (`:7420`) | `popcount(retire)` | B14: MASK:CNT |
| 5 | frm/fcsr への CSR op と同じサイクルに slot 1 が retire し、`pc+4` の refetch で 2 回実行される (`:8451` に `commit_csrw_frm` が無い) | group 規則で起きない | B04: NORM (N6)、冪等でない op は STOP:FRM_CORETIRE |
| 6 | poison された SC が retire した後に replay される (record が 2 つ) (`:6402`) | SC は REPLAY されない (D8: 失敗は rd=1 で retire する) | B05: NORM (N1)、rd==rs1 は STOP:SC_REPLAY |
| 7 | 割込みを ROB が空になってから受け付ける (`:7144`) | flush-at-head (§5.13) | B01: REPLAY (D2 の schedule replay) |
| 8 | MRET を S/U で、SRET を U で実行できる | decode で trap (C.8) | B12: STOP |
| 9 | M 未満へ戻る xRET が MPRV を消さない (`csr.veryl:981-1021`) | 消す (csr 修正) | B24: STOP |
| 10 | FS が FP load や FP CSR 書込みで dirty にならない、VS は常に dirty にならない、SD を書込みで保存する (`csr.veryl:1163-1169, :1060`) | `effect` から `i_fs_dirty`/`i_vs_dirty`、SD は読み出し時に計算 (csr 修正)。【決定】(M2 統合) FS を Dirty にするのは、FP の FU で実行する全 op (整数宛先の比較や FMV.X.* を含む)、FP の宛先を持つ load、FP CSR への書込み (`csr_wr`) で、値が変わらなくても立てる。理由: Dirty を余分に立てるのは spec 上合法で、OpClass の `effect` だけで決まる。Sail はこれより狭い場合に限って Dirty にしうるので、新コアは保守的な側にある | B27: STOP:FS_DIRTY (5.15 は FPU off で 0 回)。SD は B13 の STOP:SD。arch suite で発火したテストは lockstep から外して pass/fail で判定する |
| 11 | FS/VS=Off を commit で判定し、メモリアクセスの後、優先順位も load/store fault より下 (`:7213-7230`) | decode で `NONE` | B26: STOP。FP/vector CSR の Off 検査は B28: STOP |
| 12 | 不正 RVC の tval が展開形 (実質 0) (`:7345`) | 16 bit の符号化 | B16: MASK:RVC_ILL |
| 13 | EBREAK の tval が 0 | epc (C.3) | B17: MASK:EBREAK_TVAL |
| 14 | counteren を強制しない (`csr.veryl:408-409`) | decode で trap | B32: STOP |
| 15 | 未実装 CSR が 0 を読む、未定義 SYSTEM と予約 AMO 符号化を実行する | decode で trap (C.8) | 未実装 CSR は B31 (golden が 0 を読ませる必須 CSR は存在表に入れて SAME、それ以外は STOP:CSR_EXIST)。ただし riscv-tests の env が全テストで書く mnstatus (0x744) は B48。予約符号化は B30: STOP |
| 16 | WFI が常に NOP | 合法なら NOP、U-mode と TW=1 の S-mode では trap (C.8) | B29: S-mode・TW=0 の WFI は SAME (5.15 の idle ループはこれだけ)。trap する条件の WFI は STOP:WFI_TRAP |
| 17 | trap した op の rd が残りうる: priv-illegal の rd が `arch_regs` に入る (`:7808`)、trap する AMO/amocas.q の rd (`:6958`, `:6427`) | `retire[l]` に集約 (C.2.4) | B09: NORM (adapter は arch_regs を読まない)、オペランドに影響したら STOP:PRIV_ILL_RD。amocas.q は B36: STOP |
| 18 | 翻訳 barrier が hstatus, hgatp, vsatp(0x280), PMP, envcfg を覆わない | すべての CSR 書込みで full kill | B21: STOP |
| 19 | SFENCE.VMA が younger を refetch しない | full kill | B22: STOP |
| 20 | satp の MODE が WARL でない (`csr.veryl:1088`) | Bare と Sv39 以外の書込みを無視 (csr 修正) | B43 の satp 部分: STOP:SATP_WARL (5.15 は MODE を probe しないので 0 回)。B43 の mstatus[63] は SAME。mip は【MD で決定】新コアが pin を読ませる (下記) ので MASK:IRQ_PIN。misa は下記の【決定】のとおり新コアが値を変えたので、B43 の misa の扱い (付録 B) に従う |
| 21 | OF が既に立っていても LCOFI を再び pend する (`csr.veryl:1226-1239`) | OF の 0→1 でだけ pend (csr 修正) | B45: STOP:LCOFI |
| 22 | H 関連: HS への trap で SPVP を書く、htval/mtval2 が GPF 以外で残る、ROB 経由の store/AMO GPF が cause 15、VU の SFENCE/HFENCE と VS の HFENCE を trap しない、VU の S-CSR アクセスが cause 2、vsstatus.VS 未検査、VSINH/VUINH を無視、cause 22 の tval が 0 | spec どおり (csr 修正を含む) | B11、B18、B23、B25: OUT (M5 の hvlinux と H directed test) |

意図して直さない差: tinst/htinst=0 (spec 上合法)、WFI が待たないこと (D2)。

- 【決定】(M2 統合) misa は、その build が実行する ISA をそのまま報告する。値は csr のパラメータ `MISA` で、core top の定数が与える。M2 の値は `0x8000_0000_0014_112d` (RV64、A、C、D、F、I、M、S、U)。golden の `0x8000_0000_0034_1181` (A、H、I、M、S、U、V) とは F/D/C/H/V で違う。理由: build が持たない拡張を名乗ると、misa を見るソフトウェアと ACT4 がその拡張を使い、不正命令の trap で止まる。持つ拡張を隠すと、firmware と ACT4 がその拡張を使わず、網羅が減る。本節の旧版の「misa は M6 まで変えない」はこれで置き換える。差の吸収は付録 B の B43 による (misa を読む rv64mi の csr、mcsr、ma_fetch は pass/fail で判定する)。
- 【決定】(M2 統合) WARL の正規化は ACT4 と Sail が要求する分を csr 修正として入れた。csr の選択: mepc/sepc の bit 0 は 0 を読む。mtvec/stvec への予約 mode の書込みは無視する。satp は Bare と Sv39 以外の MODE の書込みを無視する。mideleg、mip、sip は書ける割込み bit だけを書き、sie と sip は S に委譲した割込みだけを見せる。mideleg は H が無くても VS の読み出し専用 1 の bit (2、6、10) を保つ (旧コアと同じ値を読ませ、rv64si の lockstep が mideleg で食い違わないため)。mcounteren/scounteren は 32 bit。menvcfg/senvcfg は実装したフィールドだけを持ち、予約値の CBIE や PMM の書込みはそのフィールドを変えない (Supm/Ssnpm の PMM は M2 で実装した)。MPP への 2'b10 の書込みは U になる。mstatus.SD は格納せず読み出し時に計算する。H_EN=0 では MPV と GVA は読み出し専用 0。理由: ACT4 の比較対象である Sail の WARL の選択に合わせる。golden との差は付録 B の各行 (B43 など) で扱う。
- 【MD で決定】(B43) mip と sip の読み値は、CLINT と PLIC の pin (MSIP、MTIP、MEIP と SEIP) を含む。mip.SEIP は pin とソフトウェアが書いた bit の OR を読み、CSRRS/CSRRC の read-modify-write の元はソフトウェアが書いた bit だけにする (特権仕様の規則)。そのため csr は読み値 `o_rd_data` と別に read-modify-write の元 `o_rmw_data` を出し、`fu_sys` は CSRRS/CSRRC の書き込み値をそこから作る。書ける bit とその意味は変えない。hip と vsip は H を持たない build では pin の源を持たない (guest の外部割込みは無い) ので変えない。理由: InterruptTest (GG) が trap の入口で mip.MTIP を読むように、ソフトウェアは pending の pin を mip で見る。golden (旧コア) はこの bit を読ませないので、lockstep は tracer の MASK:IRQ_PIN (検証計画付録 B の B43) で既知の差として扱う。


---

### C.10 発火カウンタと checker

`o_perf` に出す本章の事象 (§5.15): (MD で §D.15 の `CorePerf.dbg` と `chk_debug` を足す) retire した lane 数ごとのサイクル数、group を切った理由ごと (alone, 例外, poison, store 予算, drain 待ち, limit, irq, kill)、outcome の種別ごと (TRAP, REPLAY, RETIRE_FLUSH の kind 別, T8 backstop)、`irq_take`、`head_started_q` による受付待ちサイクル、partial kill の採用と破棄 (walk 中、連続、full 優先)、full kill の kind 別、walk サイクル数、`exc_q` の置き換え。

CPI スタック (`cpi_obs`、`CorePerf.cpi`、Phase 16 の P0 で追加)。毎サイクルをちょうど 1 つの class に入れるので、class の合計はサイクル数に等しい。commit が 1 つ以上 retire したサイクルは `base`、retire が 0 のサイクルは、次の順で最初に当てはまる class とする。

| 順 | 条件 | class |
|---|---|---|
| 1 | ROB が空 (lane 0 が無効) で、kill か PdRedirect の後、ROB にまだ op が入っていない | kill が BR/BR_CM なら `fe_mis`、PdRedirect なら `fe_pdr`、その他の kill なら `fe_flush` |
| 2 | ROB が空で、ifu が icache の fill を待っている / fetch の walk を待っている / それ以外 | `fe_ic` / `fe_tlb` / `fe_other` |
| 3 | 先頭が未完了の load。dcache が idle でない (miss、uncached、writeback が出ている) / idle | `ld_mem` / `ld_other` |
| 4 | 先頭が未完了の store か atomic | `st` |
| 5 | 先頭が未完了の DIV か FDIV (fsqrt、fround を含む) | `long` |
| 6 | 先頭が未完了のその他の op | `exec` |
| 7 | 先頭は完了しているが retire しない: store (retire_ok か SB の予算待ち) / それ以外 (drain、trap、replay、割込みの受付) | `cm_st` / `cm_other` |

- 回復の class (`fe_mis` など) は、ROB が空になってから新しい path の最初の op が ROB に入るまでを数える。回復中でも ROB に古い op が残っている間は、その op の class に入る。したがって `fe_mis` は「予測外れ 1 回の代金のうち、古い op の実行で隠れなかった部分」である。
- `ld_mem` は dcache 全体の状態で判定する近似で、先頭の load 自身が miss したかどうかは見ない。CoreMark のように miss が少ない負荷では差は無い。
- 分岐の種類別の予測外れ (`CmPerf.mis_br`/`mis_jal`/`mis_jalr`/`mis_ret`) は、retire した mispredict を命令の形で分ける (サイクル単位で、同じサイクルの 2 つ目は数えない)。`BtbPerf.cold` は、bp_btb の update で、taken の条件分岐の exit に lookup 時の slot が無かったものを数える。これは BTB に無いために not-taken と予測した外れで、`mis_br` の内数である。方向予測器 (TAGE) が直せるのは `mis_br - cold` の部分である。
- 集計は `test/gates/perf_report.py` (CPI スタック、MPKI、1 と 10 iteration の差からの定常状態)。

予測の天井 (`bp_oracle`、`HELIODOR_OBS` の下で `heliodor_core` の `BP_ORACLE` が 0 でないときだけ実体化する)。前の実行の retire trace (制御 op ごとに `{pc, taken, target, 種別}`) を読み、bpu の予測を置き換える。MODE 1 (dir) は bp_btb が slot を持つ条件分岐の方向だけ、MODE 2 (cond) はすべての条件分岐 (target を含む)、MODE 3 (all) はすべての制御 op を trace どおりに予測する。trace 上の位置は bpu の投機状態として持ち、ftq のエントリに入れて recover の record で返すので、予測が外れた後も RAS と同じ方法で正しい位置に戻る。正しい path の上では、block の trace は「位置から始まり、pc が block の中にあり、最初の taken までの record」である。RTL の中で完全な方向予測を作ること (resolve の結果を予測の時点に持ち込むこと) は、run-ahead の深さだけ未来の値が要るのでできない。trace を使う方法は、retire の流れが timing に依存しないプログラム (bench) でだけ正しい。0 サイクルの redirect の天井は作っていない (fetch の再開は 8 段の pipeline を通るので、段を飛ばす口を作ると実際の機構と同じだけの変更になる)。代わりに `fe_mis` が予測外れの代金の上限を与える。

`chk_commit` と `chk_rob` (観測専用、sticky) の項目:

- retire が lane 0 から連続している。1 サイクルの flush は高々 1 つ。TRAP、REPLAY、割込み受付のサイクルに lane の record が他に無い。
- `killed()` が選ぶタグを retire していない。`sys_pending.tag` が lane 0 の SYS op と一致する。LQ/SQ 窓との一致がちょうど 1 つ。
- 未割り当てエントリへの完了と二重完了が無い (§5.15 の最低限の項目)。
- T8 backstop の発火数は、捨てた mispredict の resolve 数を超えない。超えたら、早期 kill の採用経路か `recovered` の書込みに欠陥がある。
- M1b の `chk_commit` の bit: lane の retire が prefix でない、1 サイクルに flush 源が 2 つ以上、trap/replay/割込みのサイクルに retire がある、kill が選ぶ op の retire、`sys_pending` を持たない SYS op の retire、LQ/SQ 窓との一致がちょうど 1 つでない、token が無効なサイクルの started パルス。started パルスについては「token が有効」だけを見る。パルスの発生源の op のタグとの照合と、`head_started_q` が各 unit の latch の OR に等しいことの検査 (`chk_oldest`、§5.2) は、`io_unit`/`atomic_unit`/`sq` の latch が揃う M2 で入れる。

---

## §L LSU・LSQ・アトミック・I/O

本章は memory pipe (`mem_pipe`)、`lq`、`sq`、`sb`、`atomic_unit`、`io_unit`、`mem_port_arb` を定める。dcache の CPU 側 (`dcache_port_adapter` と M3 の再構築)、`tlb`/`ptw`/`pmp_check` は §M、型と横断契約は §5.9 (メモリポート)、§5.10 (翻訳)、§5.11 (PMA)、§5.14 (I/O) に従う。D5 に従い LSQ は新規に設計し、旧コアから移植するのはアルゴリズムと実測済みの契約だけである。移植元の行番号は L.19 にまとめる。

### L.1 モジュールと責務

| モジュール | 責務 | 所有する不変条件 (要約) |
|---|---|---|
| `mem_pipe` (×MEM_W) | AGU、翻訳要求、PMP/PMA、dcache 要求、forward 照会、load 整形、WB packet | 入口は m0 の 1 か所だけ。すべての op は同じ段 (m2+RESP_LAT) で packet を出す。 |
| `lq` | load の実行状態 (park と再 issue)、store-resolve scan、CoRR line scan、commit 窓の poison 出力 | poison を判定するのは `lq` だけ (§5.12 C7)。kill 後に古い応答を受け取らない。 |
| `sq` | commit 前の store (STA/STD)、forward 照会の SQ 部分、retire 可否の出力 | SQ には commit 前の store しか無い (§5.4 T5)。SQ からの pop と SB への push は同じエッジで行う。 |
| `sb` | commit 済み store の line write-combining、drain、forward 照会の SB 部分 | 可視性契約 (§5.9 MP7) と `ordering_empty`/`resource_empty` の区別。 |
| `atomic_unit` | AMO/LR/SC/amocas、reservation、watch、queued atomic (M4) | 書き込みはすべて exclusive write (§5.9 MP6)。watch 中に line が離れたら書かない。 |
| `io_unit` | IO/NC の load と store を exactly-once で実行する (§5.14) | 受理 (PENDING) 後は再提示しない。同時に未完了の要求は 1 本だけ。 |
| `mem_port_arb` (×MEM_W) | port ごとに m0 の slot を要求者クラスに割り当て、要求と応答を多重化する | クラスごとの待ちに上限 B を持つ (§5.9 MP4)。 |

【決定】forwarding 網は「PA を鍵とする 1 つの網」とし、物理的には `sq`、`atomic_unit`、`sb` の lookup ポートと、`mem_pipe` での優先順位による合成に分けて置く (L.5)。理由: サイズ (`SQ_N`, `SB_N`) を参照してよいのは所有モジュールだけであり (§2.1 P2)、網を 1 モジュールにまとめると両方のサイズを参照することになる。鍵 (PA)、照会の型、照会する段はどれも 1 つしかない。旧コアのように VA 網と PA 網を OR で合成することはしない。

§L が `core_types::<CFG>` に追加する型 (幅はすべて §5.1 の型から導く):

```veryl
enum LqState: logic<3> { ISSUE, INFLIGHT, PARK, READY, DONE }
enum ParkWhy: logic<3> { FILL, BUSY, XLATE, SQ, AQ, HEAD, DBIT }   // DBIT: SQ only
struct FwdQuery {                    // one per memory pipe, presented in m2
    valid : logic, line: logic<50>, dw: logic<3>,
    mask  : logic<16>,               // bytes of dwords dw and dw+1 (same line)
    sq_lim: SqTag,                   // only SQ entries older than this are candidates
}
struct FwdPart {                     // returned by sq, atomic_unit and sb in the same cycle
    cov : logic<16>, data: logic<128>,
    wt  : logic, wait_sq: SqTag,     // a covering entry cannot supply data yet
}
struct StaWrite {                    // mem_pipe -> sq (and the store-resolve scan request to lq)
    valid: logic, sq: SqTag, lq_lim: LqTag, half: logic,
    va   : logic<64>,                // VA of the access (both halves)
    line : logic<50>, dw: logic<3>,
    mask : logic<16>,                // lo half: the full 16-byte window; bits past the line mark a crossing
    attr : pma_pkg::PmaAttr, exc: exc_pkg::ExcRec,
}
struct StdWrite  { valid: logic, sq: SqTag, data: logic<128> }   // bytes placed in the lo half's window
struct LqSnap    { valid: logic, lq: LqTag, half: logic, line: logic<50>, dw: logic<3>, mask: logic<16> } // m2
struct LqVerdict {                   // outcome of a load pass at R = m2 + RESP_LAT
    valid: logic, lq: LqTag, state: LqState /* PARK, READY or DONE */, why: ParkWhy,
    fill_id: FillId, sq_key: SqTag,
    split_lo: logic, lo_data: logic<64>, // lo pass of a line-crossing load: keep lo_data, next pass is hi
    va    : logic<64>,               // for re-issue and the commit window
    io    : logic,                   // not cacheable: io_unit executes it, the scans skip it
    io_ord: logic,                   // attr.io_ordered
}
struct MemReissue {                  // a pass re-entered at m0 from lq or sq
    valid: logic, tag: ExTag, op: MemOp, va: logic<64>, half: logic, lq: LqTag, sq: SqTag,
}
struct MemOp { st: logic, size: logic<2>, sgn: logic, fp: logic } // decoded from {fu, uop} by core_types::mem_op
```

- 【決定】(M1b) `FwdPart` のフィールド名は `cov` と `wt` とする。理由: `cover` と `wait` は SV の予約語で、生成する SV がコンパイルできない。
- `MemOp` は LSU の内部表現であり、IQ、`LqAlloc`/`SqAlloc` は `{fu, uop}` を運び、使う側が `mem_op` で復号する。

### L.2 memory pipe の段構成

| 段 | 処理 | 出力 |
|---|---|---|
| m0 | slot の受理 (IQ からの新規 issue、LQ/SQ からの再 issue、非 pipe 要求者の slot token のいずれか 1 つ)。AGU: `rs1 + imm` (atomic は imm=0)、Supm/Ssnpm の pointer masking、line 跨ぎの判定、misaligned atomic の判定 | VA、split 情報 |
| m1 | `XlateReq` を `tlb` の lookup ポート p へ出す。`pmp_check` と `pma_pkg::pma_check` を並べて評価する (§5.11 PM2)。例外を `exc_pkg::exc_prio` で合流させる | PA、`PmaAttr`、`ExcRec`、TLB hit/miss |
| m2 | load: `MemReq` を出し、同じサイクルに forward 照会を行い、LQ に snapshot (`LqSnap`、`seen`) を書く。store: SQ に STA (`StaWrite`) と STD (`StdWrite`) を書く。atomic: `atomic_unit` に渡す (M2) | 要求、forward 結果 (段レジスタで運ぶ) |
| m2+1 ... m2+RESP_LAT | store: m2+1 に store-resolve scan を行う (L.6)。load: m2+RESP_LAT に応答を受け、forward した byte を応答データに重ね、`lsu.veryl` から移植した整形関数 (shift、符号拡張、NaN-boxing) を通す | `WbPacket` を wbm_p に登録する |

- 【決定】すべての op (load、store、fault した op) は m2+RESP_LAT の段で packet を出す。store の packet は ROB の完了だけを運ぶ (`has_rd=0`)。理由: 段ごとに出口が違うと、wbm_p 上で段の違う 2 つの op が衝突する。応答が HIT 以外 (MISS、RETRY、PENDING) のときは packet を出さず、その WB サイクルは空く。
- 【決定】(Phase 16 P5) m1 と m2 を 1 サイクルにまとめた (VIPT)。dcache の set index (`INDEX_W` 6 + line 64 B = 12 bit) はページ内 offset に収まるので、tag と data の配列は VA の bit で読み始められ、DTLB の PA を待つのは tag の比較だけになる。下の表の m1 と m2 の処理は同じサイクルに行い、名前は処理の区別として残す。理由: ld_other はほぼすべて発行済みで結果を待つ先頭の load で (phase16_perf_plan §10)、load のレイテンシ 1 サイクルが CoreMark の IPC で W2 約 +5 %、W4 約 +8 % に当たる。
- サイクルの関係 (memory IQ の select を S とする): m0 = S + ISS_TO_ACC、m1 = m2 = m0+1 = adapter の受理サイクル A。応答サイクル R = m2 + RESP_LAT。packet は R の edge で登録し、W = R+1 に wbm_p に出る。公表レイテンシ `LD_LAT` (m0 から W まで) = 2 + RESP_LAT (RESP_LAT=2 なら 4) で、`claim_off(p, LOAD)` = ISS_TO_ACC + LD_LAT とし、wb_resv はこの枠を select の時点で予約する (§X.3、§X.5)。依存 op の wake は HIT 応答を受けた R に出す (先行量 1。WAKE_LEAD に満たない分、消費者は PRF から読む。§5.7、投機 wakeup は無し)。【決定】(M3、U26) M3 から、値が V = R − 1 で確定する load は V で起こす (先行量 WAKE_LEAD = 2。exec ポートと同じく、消費者は WB サイクルに受理されて bypass を読む)。条件は、V の段 (`dl_d[RESP_LAT-1]`) で `req && !fwd_w && (fwd_cov == pmask || i_vhit)`、すなわち要求を出し、forward が WAIT でなく、全 byte を forward で覆うか dcache の `o_vhit[p]` が立つこと。`req` は m2 で要求を出したことを表し、例外、atomic、IO/NC、TLB miss、line 跨ぎの最初の pass、store では立たないので、V の wake は R の HIT の判定 (`req && !fwd_w && (full || hit)`) と同値になる。除外は line 跨ぎの lo の pass と `has_rd=0`。R の pass の wake (`r_need`) か hole-fill の wake がそのサイクルの wake lane を使うときは、V の wake が譲って R で起こし、`ew_q` が R の二重の wake を止める。kill: V で kill された要求は dcache でも PREEMPTED になり、V の wake も落ちる。R と R+1 の kill は消費者 (より若い) も同時に消すので、exec ポートの wake と同じ扱いでよい。再 issue の pass は同じ経路を通る。PTW_READ、LOAD_EXCL、CMO は non-pipe client で `req=0` なので対象外。それ以外の load は R で起こす。`LD_LAT`、`FWD_SKEW`、`SHADOW_LEN` は `fu_pkg` に置く (§2.1 P4)。IQ エントリは m0 の受理で解放する。miss した load の再実行は LQ の責任である (旧コアの「miss 経路を持たない構造に可変レイテンシ op を入れるな」という教訓、`iq_int.veryl:534-542`)。
- AGU と翻訳を 1 段にまとめるか、整形を応答サイクルの組合せに入れるかは、M3 の latency sweep で load-use 鎖に対する IPC 感度を測って決めるとしていた (旧コアでは EX が 1 サイクル延びると CoreMark が約 12 % 落ちた)。段の増減は §5.3 R6 の局所変更で済み、`LD_LAT` と `FWD_SKEW` (L.5) が追従する。【決定】(M3) M3 では段を変えない。感度は load の wake 1 サイクルあたり 5.15 boot で 2-3 %、coremark で約 4 % だった (wake を V に早めて W2 −3.21 % / −4.5 %、W4 −2.88 % / −3.5 %、R から 1 サイクル遅らせて W2 +2.01 % / +4.2 %、W4 coremark +4.5 %。§5.7 の U26)。その 1 サイクルは V 段の早期 wake で取った。`LD_LAT` の段そのものを減らせれば、さらに同じ大きさの利得が見込める。
- 翻訳の文脈 (特権、SUM、MXR、PMLEN など) は m0/m1 で CSR ファイルから読む。これが正しいのは §5.10 X1 による。
- 【決定】(M1b) load の pass の判定 (`LqVerdict`) は、park するもの (IO/NC、line 跨ぎ load、FILL/BUSY/SQ、M2 からは TLB miss) も含めて、すべて R = m2 + RESP_LAT に 1 回だけ出す。理由: どの pass も R で抜けるので、1 つの pass が出す判定と packet は高々 1 つずつになり、m0 に入ったときに予約した WB 枠以外を使わない。同サイクルの規則 (§5.9 MP2 の形): 判定と同じサイクルに来た MemEvent、STD、SQ の退出、token は判定の後に来たものとして扱い、`lq` はその判定を書いた後の状態で評価する。
- line 跨ぎのアクセスは 2 つの pass として走り、どちらの pass も自分の line で翻訳と PMP/PMA の検査を受ける (L.15)。WB packet を出すのは最後の pass (load は hi、store は hi の STA) か、fault した pass だけで、lo の pass は packet を出さない。
- `mem_pipe` の入口: IQ の grant `i_iss: IqGrant` と再 issue `i_re: MemReissue` (`mem_port_arb` から。同じサイクルに有効なのは高々 1 つ)。grant の `src[0]` が rs1、`src[1]` が rs2 で、cold payload の `uop`/`imm`/`lq`/`sq` を使う。load では `cold.lq` が自分の LqTag、`cold.sq` が `sq_lim`、store では `cold.sq` が自分の SqTag、`cold.lq` が `lq_lim` である (この規約に合わせた dispatch の cold payload の詰め方は統合の stage g で揃える、L.18)。IQ エントリは m0 の受理で `o_iq_rel` によって解放する。レジスタは m0 で `o_rf_addr1/2` から読み、`i_wb` から bypass する。
- M1b の翻訳は Bare (PA = VA)。VA が PA の幅 (56 bit) を超えるときは hole としてアクセス fault になる。PMA は `pma_check` (パラメータ `PMA_N`/`PMA_TBL`)、PMP は再利用の `pmp_check` (`i_priv`、`i_pmpcfg`、`i_pmpaddr`) で m1 に評価する。
- m1 で TLB が miss したら、`ptw` の要求キューに valid/ready で walk 要求を出し (§5.10 X4、タグは `MemTag{LQ または SQ, idx, rob}`。`rob` は owner の RobTag)、op は m2 で park する。要求キューが ready でなければ「walk 未要求」として park し、次に walk 完了の broadcast (`PtwEvent`、§5.10 X2) を受けたときに再 issue して要求をやり直す。

### L.3 LQ/SQ のエントリ、割り当て、kill

割り当て: `dispatch` が `OpClass.budget` (LQ, SQ) に従って割り当てる (§5.2)。インタフェースは §R.5.1 の形で、`lq`/`sq` は登録済みの空き数 `o_free` (`tail - head` から計算し、別のカウンタは持たない) と、次に割り当てるタグの表 `o_alloc_tag[RENAME_W+1]` (`o_alloc_tag[k]` は k 個割り当てた後の tail) を出す。dispatch は group 内の前置和 `P[l]` でこの表を引くだけで、`next()` もリングのサイズも使わない (§2.1 P2、§R.5.3)。各 load には `sq_lim` (その load より若い最初の SQ 位置、`sq.o_alloc_tag[P[l][SQ]]`) を、各 store には `lq_lim` (同じく `lq.o_alloc_tag[P[l][LQ]]`) を持たせる。旧 `load_queue` は `is_full` (`load_queue.veryl:242`) を割り当てに使わず (割り当ては `:249-252` で ROB の満杯だけを見る)、`LQ_N == ROB_DEPTH` でしか正しくなかった。新しい LQ/SQ は credit による背圧を持つので、どのサイズでも正しく動く (§3.3)。

| 割り当て先 | 対象 op |
|---|---|
| LQ | 通常 load、FP load、IO/NC load、LR |
| SQ | 通常 store、FP store、cbo.zero、cbo.clean/flush/inval、AMO、SC、amocas (store 側のふるまいを持つ atomic) |
| どちらも無し | FENCE |

【決定】LR は LQ に割り当てる。理由: TLB miss した LR が park し、walk を自分のタグで要求する場所が要る (§5.10 X4)。LR の LQ エントリは翻訳待ちの park と walk 要求の名義のためだけにあり、`seen` を立てない (store-resolve scan と CoRR scan の対象外)。LR の順序と結果は `atomic_unit` (reservation、watch、§L.11) が持つ。

LQ エントリ: `{ex: ExTag (rob, pdst, has_rd), ldk (size, signed, fp), sq_lim, va, line[2], mask[2], split, attr, exc, state, why, key (fill_id か SqTag), seen, poison}`。SQ エントリ: `{rob, lq_lim, kind (STORE, ZERO, CMO, AMO, SC, CAS, IO), size, va, line[2], mask[2], split, attr, addr_v, data, data_v, exc, state, why}`。`[2]` は line 跨ぎの lo/hi の半分である (L.15)。どちらも load の値そのものは持たない (例外は L.15 の split buffer 1 本)。

主なポート (lane/port は for-generate の配列、タイミングはヘッダに書く):

| モジュール | 入力 | 出力 |
|---|---|---|
| `lq` | `i_alloc_valid`/`i_alloc: LqAlloc` (dispatch、RENAME_W slot に詰めたもの)、`i_bar_alloc` (dispatch の `o_bar_n`)/`i_bar_ret` (§L.10)、`i_snap[MEM_W]: LqSnap` (m2)、`i_sta[MEM_W]` (scan 要求)、`i_verdict[MEM_W]: LqVerdict` (R)、`i_mem_ev` (`MemEvent`)、`i_coh_v`/`i_coh_line[COH_N]` (inv、inv2、evict1、evict2 の line)、`i_std[MEM_W]` と `i_sq_head` (PARK(SQ) を起こす STD 書き込みと SQ からの退出)、`i_oldest`、`i_retire_cnt`、`i_reissue_gnt`、`i_kill` (M2 から `i_xlate_ev`) | `o_free`、`o_alloc_tag[RENAME_W+1]`、`o_bar_after[RENAME_W+1]`、`o_bar_ret`、`o_load_fence` (§L.10)、`o_reissue: MemReissue`、`o_win[COMMIT_W]: LqCmWin`、`o_split_lo`、`o_perf` |
| `sq` | `i_alloc_valid`/`i_alloc: SqAlloc`、`i_sta[MEM_W]`、`i_std[MEM_W]`、`i_fwd_q[MEM_W]`、`i_retire_cnt`、`i_reissue_gnt`、`i_kill` (M2 から `i_xlate_ev`、`i_wt_done`、`i_oldest`) | `o_free`、`o_alloc_tag[RENAME_W+1]`、`o_fwd[MEM_W]`、`o_win[MEM_W]: SqCmWin`、`o_push[PUSH_W]: SbPush` (retire と同じサイクル)、`o_head`、`o_reissue: MemReissue` (line 跨ぎの hi の STA)、`o_perf` (M2 から `o_started`) |
| `sb` | `i_push[PUSH_W]`、`i_vu_push` (M5)、`i_fwd_q[MEM_W]`、`i_drain_ack`、`i_aq_empty` | `o_fwd[MEM_W]`、`o_credit`、drain ポート (`o_drain_v`/`addr`、8 lane の `data`/`strb`、`o_drain_urgent`)、`o_resource_empty`、`o_drained`、`o_ordering_empty` |

- 【決定】(M1b) LQ と SQ の commit 窓は、エントリごとに retire record 用の `MemObs {size, vaddr, paddr, io, rmask, wmask, wdata, wdata_hi}` を持ち (`LqCmWin {valid, tag, poison, io_ordered, obs}`、`SqCmWin {valid, tag, retire_ok, io_ordered, lines, obs}`)、head 1 つ分の `o_head_rec` は持たない。理由: commit は窓のどの lane でも load/store を retire させうる (§5.12 C5) ので、retire record の値も lane ごとに要る。`SqCmWin.lines` は retire で `sb` に push する line 数 (CMO と IO は 0、通常 1、line 跨ぎ 2) で、commit の `n_line` (§C.2.2) の源である。`io_ordered` は commit が `alone_eff` を作るための遅延属性である。
- 統合の stage g で閉じた接続: `lq.i_bar_ret` は `commit.o_bar_ret` (RobEnt の `ld_barr`、§C.1.1) から来る。`IqCold` の `lq`/`sq` は「load は自分の LqTag と `sq_lim`、store は自分の SqTag と `lq_lim`」を運ぶ (L.2)。

kill への応答は §5.4 の消費者表 (`lq`、`sq` の行) と T5 のとおりで、生存数の popcount は使わない。

- 不変条件 (所有者 `mem_pipe`、`lq`/`sq`): pipe が出した要求の応答は、その op を運んでいる段レジスタが受け取り、判定 (`i_verdict`) として LQ/SQ に渡す。op が kill されていれば段レジスタは空なので、応答はそこで捨てられる (§5.3 `stage_reg`、§5.4 T3)。したがって、巻き戻されて同じタグで再割り当てされたエントリに古い応答が届くことはない。LQ/SQ が直接受け取るものは 2 つあり、どちらも別の仕組みで守る。fill の event は `fill_id` の世代で照合する (§5.9 MP2)。walk の応答 (成功でも fault でも完全な XlateResp) は、walk 要求が owner の RobTag (`MemTag.rob`) を運び、`ptw` の要求キューが `killed()` を適用して kill された owner への応答を出さないことで守る (§5.4 の消費者表)。要求を保持する `io_unit` と `atomic_unit` も同じく `MemTag.rob` に `killed()` を適用する (§5.9)。
- retire: `commit` が lane ごとの retire mask から load 数と store 数を数え、`lq`/`sq` の head を進める (§5.12 C3)。

`lq` のヘッダ (§5.15 の書式。他の §L モジュールも同じ粒度で書く。M1b の実装のもの):

```
// lq: load queue; owns each load's execution state, ordering-violation
// poison, the ld_barrier sequence and the commit window
//
// Ports (timing contract):
//   i_alloc_valid/i_alloc[RENAME_W] : the loads of the dispatch group,
//                       compacted in program order; slot i takes the tag
//                       o_alloc_tag[i]; never valid in a kill cycle
//   o_free, o_alloc_tag[RENAME_W+1] : registered state only (free = LQ_N -
//                       (tail - head); o_alloc_tag[k] = tail advanced by k)
//   i_snap[MEM_W]     : m2 of each pipe; sets seen on the capture edge
//   i_sta[MEM_W]      : store-resolve request at m2; scanned the next cycle
//   i_verdict[MEM_W]  : m2 + RESP_LAT; only for ops still live in the pipe
//   i_mem_ev, i_coh_*, i_std, i_sq_head, i_oldest : wake and scan events of
//                       this cycle; an event in the verdict's cycle counts as
//                       after the verdict
//   o_reissue         : registered; the oldest READY entry; i_reissue_gnt in
//                       the same cycle moves it to INFLIGHT
//   o_win[COMMIT_W]   : from registered state, the COMMIT_W oldest entries;
//                       commit selects by tag equality
//   i_retire_cnt      : loads retired this cycle; head advances on the edge
//   i_bar_alloc, i_bar_ret : ld_barrier ops dispatched / retired this cycle
//   o_bar_after[k], o_bar_ret : registered barrier counts (o_bar_after[k] =
//                       allocated + k)
//   o_load_fence      : registered, the cycle after a barrier retired: seq is
//                       the retired count, IQ loads with bar_w == seq obey no
//                       fence any more
//   i_kill            : tail := kill.lq_tail (partial) or empty (full); the
//                       barrier count rewinds to kill.bar_seq or the retired
//                       count; applied on the edge
// Owns:
//   - poison is set only on entries with seen = 1 and is cleared by the lo
//     snapshot of a re-issue
//   - a store's scan covers every load whose snapshot did not include that
//     store: a snapshot at or before the store's m2 is registered by the scan
//   - no entry leaves PARK except on its own key (fill_id, SqTag, token) or a
//     broadcast
// Rationale:
//   - commit-time replay only, with no dependence predictor and no precision
//     filters: both levers were measured to be negligible against the cost of
//     the structure
```

### L.4 store: execute 時の翻訳と address/data の分離

- 【決定】すべての store を execute 時 (m1) に翻訳する。SQ エントリは PA、`PmaAttr`、例外を持ち、commit は TLB を再駆動しない (§5.12 C5)。理由: 旧コアの事前翻訳は空きポートがあるときだけ動いたため、store 側の PA 被覆率は 31-39 % にとどまった。その結果、PA で比較する網を作れなかった。
- SQ のインタフェースは M1 から 2 系統の書込ポートを持つ。STA (`{line, mask, attr, exc, addr_v}`, `mem_pipe` から) と STD (`{data, data_v}`)。
- 【決定】M1-M2 では、store は rs1 と rs2 の両方が揃ってから 1 つの op として issue し、m2 で STA と STD を同時に書く。理由: skeleton の段階では issue の経路が 1 本で済む。インタフェースは分離してあるので、M3 で issue を分けても `sq` は変わらない。
- STA と STD を別々に issue するか (STD は実行ポートの op として SQ の STD ポートに書く案) は、M3 の sweep で 2 つを測って決めるとしていた: store-resolve scan による replay の数 (STA の遅れが原因の分) と、STA の準備ができていて data だけを待っている store の滞在サイクル数。【計画】(M3) 分離せず計画に残す。後者の census の event が無く、上限を測れていない。IQ mem の sweep で boot が ±0.2 % しか動かない (§X.2) ので優先度は低い。
- retire 可否: `sq` は最古の MEM_W 個のエントリについて、登録済みの `{tag, retire_ok}` を commit 窓として出す。`retire_ok = addr_v && data_v && (kind != IO || wt_done)` で、IO store の `wt_done` は `io_unit` が WT_DONE を受けたサイクルに立てる (L.13)。commit はタグの等値比較で自分の lane のエントリを選び、`retire_ok` が偽なら WAIT にする (§C.2.2 の 4 行目)。例外は `exc_q` が運ぶので `retire_ok` には入れない。cbo.clean/flush/inval (kind CMO) は翻訳と権限検査 (Zicbom) だけを行い、cache への要求を出さず、SB にも何も入れない。retire は no-op である (プラットフォームが完全に coherent なため、§5.5、§M)。【MS で撤回 (2026-11-19、ユーザ決定): AXI の先に coherence の外の観測者 (DRAM を直接読むデバッガ) がいるので「完全に coherent」は成り立たない。実装の設計案は §MS】【MS で実装 (2026-11-20): cbo.clean/flush/inval は ROB の head で `io_unit` が実行し、どれも flush (すべての cache から line を消し、その line の書き込みが DRAM に届いてから完了) として retire する。§MS の CBO の節】cbo.zero (kind ZERO) は line 全体の 0 を `sb` に push する (常に新しいエントリを割り当てる、L.8)。
- 不変条件 (所有者 `mem_pipe`): store の ROB 完了 packet (R で登録、L.2) は、その store の store-resolve scan (m2+1) が立てた poison が登録された後に出る。これは RESP_LAT ≥ 1 で成り立つ。こうしておけば、若い load が store と同じ group で poison を逃れて retire することはない。
- IO/NC の store は SQ に入るが、forward の送り手にならず、SB にも入らない (§5.14)。

### L.5 forwarding 網 (PA キー、memory port ごと)

照会: `mem_pipe` は m2 で `FwdQuery{line, dw, mask(16), sq_lim}` を `sq`、`atomic_unit`、`sb` に同時に出す (port ごとに 1 本)。line 跨ぎのアクセスは半分ごとに別の pass になるので、照会は常に 1 line、隣接 2 dword の範囲に収まる (§5.9 MP5)。

byte ごとの優先順位 (高い順):

1. SQ: `sq_lim` より古く、`addr_v` で、その byte を覆うエントリのうち最も若いもの。比較は `older()` で行う (§5.2)。そのエントリの `data_v=0` なら照会の結果は WAIT (key = その SqTag) になる。
2. `atomic_unit` の queued atomic (M4): その byte を覆えば WAIT。
3. SB: その byte を覆うエントリのうち最も若いもの (SB は program order に並んでいる)。drain shadow のエントリは SB のどのエントリよりも古い (L.8)。
4. dcache の応答。

- 送り手から除くもの: IO/NC の store、CMO。atomic (AMO/SC/CAS) の SQ エントリは「覆うなら WAIT」の送り手であり、data は渡さない (旧 ASQ の重なり待ち `heliodor_core.veryl:9843-9851` と同じ意味)。cbo.zero は line 全体を 0 で覆う送り手になる。
- 受け手から除くもの: IO/NC の load (oldest token を持ち、`ordering_empty` の後でしか発行しないので、送り手は存在しない)。
- 実装: 各候補について line を 1 回比較し、byte の被覆は strobe の AND で求める。byte ごとの最若選択は `tree_pkg` の argmax 木で行い、直列の累積は書かない (§5.15)。旧網は `ROB_DEPTH=32` 前提で木を手で展開しており、32 より小さければ隣の byte の候補を読み、大きければ候補を落としていた (`heliodor_core.veryl:8079-8116`)。網のコストは MEM_W × 16 byte × (SQ_N + SB_N + 1) であり、旧コアの port あたり 8 × ROB_DEPTH を置き換える。
- 【決定】(M3) 満杯のリングと限界タグの比較: `sq_lim` は「その load より前の store の次に割り当てるタグ」なので、SQ が満杯のときは最古の store と同じ index で wrap だけが違う。`tag_older` が正しいのは 2 つのタグの割り当て数の差が N 未満のときだけなので、`tag_older(store, sq_lim)` はこの場合に「古くない」と読み、最古の store を候補から落とす。候補の条件は `!tag_older_eq(sq_lim, store)` と書く (限界タグを左に置き、差がちょうど N の組を正しい側に倒す)。この誤りは W4 の 5.15 lockstep boot の record 4,309,272 で hash の不一致として出た。2 ポートの dcache で速くなり、W4 で SQ の満杯が初めて起きたためで、M1b からある LSU のバグだった。
- 不変条件 (所有者 `sq`/`sb`): retire する store は、SQ からの pop と SB への push を同じエッジで行う。どのサイクルでも、その store は SQ か SB のちょうど一方に見えている。
- 【決定】forward の snapshot は dcache の配列読み出し (要求の受理、Stage-A) と同じサイクル m2 に取る。したがって `fu_pkg` の `FWD_SKEW` (配列 snapshot から forward 判定までの段数。`SNAP_OFS` と forward 判定段の差として導く) は 0 である。理由: これなら drain の ack と同じエッジに読む load も、配列か SB のどちらかでその store を必ず見る。adapter が配列をもう一度読む場合 (nf 経路など) は、配列読み出しが forward より後になるが、この向きの skew は安全である (drain 済みの store は配列に入っている)。forward を 2 段に分けるときは `FWD_SKEW` が 1 になり、L.8 の shadow が 1 段になる。

### L.6 順序違反の検出と commit 時の replay

store-resolve scan (所有者 `lq`、`mem_pipe` ごとに 1 ポート): store S の STA は m2 の終わりのエッジで SQ に書かれ、S の scan は m2+1 に行う。対象は、`lq_lim(S)` 以降の LQ エントリのうち、`seen=1` で、IO/NC ではなく、S の byte と PA で重なるもの。それらに poison を立てる。

- load は forward snapshot を取った m2 の終わりのエッジで `seen` を立てる。この時刻の割り当てによって、同じサイクルの畳み込み (fold) が要らなくなる。m2 が S の STA 書き込みと同じサイクルかそれより前の load は S を forward で見ないが、S の scan の時点では `seen` が登録済みである。m2 がそれより後の load は S を forward で見る。2 本の pipe で load と store が同じサイクルに来る場合も、この時刻規則だけで覆える。旧コアは同じサイクルの畳み込みを scan ごとに書いており、1 本漏れると違反を見逃した (`load_queue.veryl:332-349`、`efcdf7c`)。
- 【決定】精度を上げる工夫 (S より若い store から forward した load を除外する、など) はしない。理由: 精度レバーの実測天井は 0.41 % と 0.02 % だった。
- 【決定】record 時の self-scan は持たない。理由: self-scan は、VA キーの forward 網が見逃しうる「既に住所が分かっていた古い store」を PA で拾い直すために存在し、そのせいで「網が実際に供給した byte は免除する」という網と LQ の結合 (S16/P1_SERVED、`FWD_PA` との flip 結合) を必要とした。port 1 にだけこの免除が欠けていたことが poison の大半の出所だった (`b3266ab`)。PA キーの網が 1 つだけなら、load の snapshot は STA 済みの古い store をすべて見ており、それより後の STA は上の時刻規則で scan が拾うので、self-scan が捕まえるべき事象は残らない。

- 【決定】(M3) store-resolve scan の対象 (`lq_lim(S)` 以降) も L.5 と同じ形で `tag_older_eq(lq_lim, e)` と書く。LQ が満杯のときに旧形は余分に poison を立てる側に誤っていた (値は正しいが不要な REPLAY になる)。M3 の手順 5 で、満杯になりうるリングに対する他の比較を監査した。新しい scan は足していない。`lq` の PARK(SQ) の wake 条件 `tag_older(key, sq_head)` は、head が key + SQ_N に達したときだけ偽になるが、そこに至るには SQ_N/MEM_W サイクル以上かかり、その途中で必ず wake する (verdict から R までは 2 サイクル) ので安全である。`tree_oldest` と `rtags` は生きている窓の中のエントリだけを比べるので、満杯でも正しい。

CoRR line scan (§5.9 MP8、所有者 `lq`): dcache の inv、inv2、evict の各 event (line PA) を受け、line (lo か hi) が一致し、`seen=1` で IO/NC でないエントリをすべて poison する。旧アルゴリズム (`load_queue.veryl:534-557`) をそのまま移植する。PA 同士で比較するので Sv39 でも健全である (旧コアでは VA の record に対して PA の event を比べていたため、Sv39 で一度も一致しなかった)。

- 不変条件 (所有者 `lq` と §M の adapter): m2 の snapshot と同じサイクル t に届いた inv/evict は、adapter が `RETRY(INV_RACE)` で返す。t+1 以降の event は登録済みの `seen` で捕まえる。
- 【決定】再 issue した load は、新しい m2 snapshot を取るときに `seen` と `poison` を消す。理由: 値を決めるのは最後の snapshot だけである。MISS で値を得ていない load への poison は、再 issue が無効にする。

commit 時の replay (§5.12 C7): `lq` は最古の COMMIT_W 個のエントリについて登録済みの `{tag, poison}` を出す。`commit` の各 lane は自分が運ぶ LqTag と窓エントリのタグの等値比較で 1 つを選ぶ (§C.1.1 の窓の規則。位置 head+k では対応させない)。poison された load が lane 0 にあれば REPLAY、lane l>0 にあればその手前で group を切る。

- 【決定】D5 に従い、回復は commit 時の full kill + refetch だけで行い、依存予測器は作らない。理由: 予測器の天井は 0.13 % だった (完全な予測器でも +0.66 %)。
- 【M3 で決定】replay のコスト (旧コアでは 1 件 10.8 サイクル、boot の 1.33-1.57 %) を cfg_w4 で測る。実行時の部分 kill (keep = load の直前) に変える価値があるかをそれで判断する。変える場合も `lq` が出す poison の意味は変わらず、`flush_ctrl` 側の変更で済む。

### L.7 非ブロッキング load: park、wakeup、再 issue

LQ エントリの状態:

| 状態 | 入る条件 | 起きる条件 (READY へ) |
|---|---|---|
| ISSUE | 割り当て | (IQ から m0 に入ると INFLIGHT) |
| INFLIGHT | m0 で受理された | 応答による (下の行) |
| PARK(FILL, fill_id) | `MISS(fill_id)` | 同じ `fill_id` で `FILL_CRIT` (crit dword が自分の dword と一致)、`FILL_DONE`、`FILL_ABORT` |
| PARK(BUSY) | `RETRY(FILL_BUSY)` | 任意の `FILL_DONE` か `FILL_ABORT` |
| READY | `RETRY(INV_RACE / PREEMPTED / WB_BLOCKED / BANK_CONFLICT)` (M3 の dcache は WB_BLOCKED を出さない、§M.6.7) | 次のサイクルに直ちに |
| PARK(XLATE) (M2) | TLB miss | `ptw` の walk 完了の broadcast (install でも fault でも)。walk の受理から park の edge までに同じキーの event が来ていれば park せず READY (§5.10 X2 の同サイクル規則)。自分のタグ宛ての fault 応答を受けたら `exc` を保存して READY |
| PARK(SQ, SqTag) | forward が WAIT (覆う store の data が無い、または atomic) | その SQ エントリに STD が書かれたか、エントリが SQ を出た |
| PARK(AQ) | queued atomic と重なった (M4) | `atomic_unit` の queue が空になった |
| PARK(HEAD) | IO/NC load (`io_unit` が実行する)、line 跨ぎの load (M1-M2) | IO/NC: `io_unit` が完了させる。line 跨ぎ: oldest token が自分のタグに等しい |
| DONE | HIT、全 byte の forward、例外 | retire で解放 |

- 【決定】park した load は event の data を使わず、必ず再 issue で値を得る。理由: 再 issue すれば forward の snapshot も取り直せる。また load の WB 経路が「pipe の固定レイテンシで予約した wbm_p」の 1 本だけで済む (§5.7 LOAD)。M1-M2 の adapter は、`FILL_CRIT` の後で crit dword を要求されたとき、fill 中の critical word を HIT として返す (§M)。
- 再 issue の調停 (所有者 `lq`): READY のエントリから最古のものを `tree_pkg` の argmin 木 (`older()`) で選び、`mem_port_arb` に REISSUE クラスとして要求する。再 issue する op は m0 から入り、VA と、保持している `{line, attr}` または `exc` を運ぶ。m1 はそれらがあれば TLB の結果の代わりに使う。fault を保持していたエントリは m2+RESP_LAT で例外付きの完了 packet を出すので、例外の報告経路は 1 本に保たれる (§5.8)。
- 【決定】`RETRY(BANK_CONFLICT)` を受けたエントリは READY に戻り、他の READY エントリと同じく最古優先の再 issue 調停 (下記) で、空いているどの pipe からでも再 issue する。特定の pipe へ回す規則は持たない (§2.3 R4)。前進の論拠: port 0 を含むどの論理ポートも衝突に負けうるが、衝突の勝者は予約の無い限り `MemTag.rob` の古い方である (§M.2.6、M3 は §M.6.3)。したがって machine の最古の load は衝突に負けず、他の load はより古い load が退いた後に前進する。adapter が HOLD 中に全要求を BANK_CONFLICT で返す間の空回りは、HOLD の終わり (fill の開始) で終わる。
- 1 サイクルに再 issue する数 `REISSUE_W` (初期値 1、上限 MEM_W) は、FILL_DONE のあとに READY のまま待ったサイクル数の分布を、cfg_w4 の boot と memcpy bench で測って決めるとしていた。【決定】(M3、U21) 1。W4 で 2 にしても 5.15 boot と bench 4 本のサイクル数がビット一致した (待ち時間の分布は測っていない)。
- `sq` も同じ形で再 issue する。対象は、TLB miss の STA、line 跨ぎの hi 側の STA、D bit を待つ STA (L.16) である。
- M1-M2 の adapter は fill 中のアクセスを (行 4 の critical-word 早期完了を除いて) HIT にしないので (§M.2.3)、fill 中の load はすべて PARK(BUSY) になる。pipe は止まらず、load 以外の op は進み続ける。fill 中の hit (`o_hit_safe`) は §M の M3 の測定項目である。

### L.8 SB: line write-combining、drain、可視性契約

エントリ: `{line: logic<50>, data: logic<512>, strb: logic<64>}`。循環バッファで、旧コアの shift FIFO のように merge 先の index がずれることは無い (`heliodor_core.veryl:9926`)。

push (所有者 `sb`、ポート数 `PUSH_W = max(MEM_W, 2)`、単位は line):

- 同じサイクルの push は program order (ポート順) に処理する。push k は、既存エントリと、同じサイクルの push j<k が作るエントリの中から、同じ line を持つ最も若いエントリに merge する。見つからなければ新しいエントリを割り当てる。旧コアの「最も若い同一 line に merge する」規則 (`heliodor_core.veryl:9806-9825`) と同じであり、byte ごとの最若選択の forward とこの規則が組になって正しさを保つ。
- 【決定】(M3) 同じサイクルの先行 push の扱いの実装形: push k と同じ line を持つ先行 push j<k があるとき、push k の行き先は、その中で最も若い fresh (cbo.zero) の push の行き先、無ければ最初の push の行き先とする (fresh でない先行 push はどれも最初の push と同じエントリに入るため)。新しいエントリの番号は prefix count で振り、push のポートをまたぐ鎖を作らない。M3 の手順 5 で「同じ line の push の中で最初のもの」から改めた。`PUSH_W = 2` では両者は同じ結果になり (両構成のビット一致を確認)、違いが出るのは `PUSH_W > 2` (`MEM_W ≥ 3`) で fresh でない / fresh / fresh でない の 3 push が同じ line に来たときで、旧形では 3 本目が古いエントリに入って消える。
- 【決定】次の 2 つは merge 先にしない: drain の ack を受けたサイクルの head エントリ、cbo.zero が割り当てたエントリ以外への cbo.zero 自身 (cbo.zero は常に新しいエントリを割り当てる)。cbo.zero のエントリへ後の store が merge するのは許す。
- 契約 (読み手への明示): merge は、間に別の line のエントリがあっても古いエントリに入る。したがって、別の line への store は program order と異なる順に見えるようになる。RVWMO ではこれが許される。順序を回復するのは `ordering_empty` を待つ操作だけである (FENCE、IO、atomic、VU)。Ztso は支援しない。
- tohost の store は普通の cacheable store として扱う。harness 用の write-through 窓は持たない (§5.11 PM5、D3)。

drain (§5.9 MP7、所有者 `sb`): drain ポートを駆動するのは head エントリだけで、line 幅、8 lane の data と strobe を出し、ack まで保持する。ack のエッジで pop する。`sb` は再利用 dcache の drain ポート (`i_saddr`/`i_swen`/`i_swdata`/`i_swstrb`/`i_sdrain_urgent`、ack は `o_sdrain_ack`) を直接駆動し、adapter を通さない (§M.2.1)。
- commit への credit `o_credit` は登録済みの空きエントリ数 (line 単位) を `PUSH_W` で飽和させた値 (`SB_CREDIT_W` bit) である。1 サイクルに push できるのは `PUSH_W` line までなので、それ以上の値は要らない。
- `i_aq_empty` (`atomic_unit` の queue が空) は、`atomic_unit` が入る M2 までは 1 に固定する。

- `o_drain_urgent = (占有数 >= SB_N - 1)` を dcache の `i_sdrain_urgent` に渡し、新しい load miss の fill 開始よりも drain の RFO を優先させる。【決定】旧コアの「`sb_cnt >= 3` で load の issue を止める」水位制御は持ち込まない。理由: N_FILL=1 なので、urgent があれば drain が待つのは実行中の fill 1 本までで、待ちは有界になる。M4 の N=4 boot で SB 満杯のサイクル数と drain の最大待ちを `o_perf` で確かめる (旧コアの N=4 の drain 飢餓が再発しないこと)。
- 出力 (旧 `sb_empty` は 15 か所で 2 つの問いに使われていた。これを 3 つに分ける):

| 出力 | 意味 | 使ってよい消費者 |
|---|---|---|
| `o_resource_empty` | drain するエントリが無い | dcache への drain 要求だけ |
| `o_drained` | エントリも shadow も無い (commit 済みの通常 store がすべて可視) | `atomic_unit` が queued atomic の RMW を始めるとき |
| `o_ordering_empty` | `o_drained && atomic_unit の queue が空` | FENCE、IO、atomic の開始、VU、D bit 更新 |

- 可視性契約の具体化: shadow の長さは `SHADOW_LEN = FWD_SKEW` (L.5)。ack のエッジで pop したエントリの line、data、strobe は SHADOW_LEN サイクルの間、最古の SB 候補として forward に見え続け、`o_drained` も偽のまま保たれる。初期の段構成では SHADOW_LEN=0 (M1b の `fu_pkg` は `FWD_SKEW = 0`、`SHADOW_LEN = FWD_SKEW`) なので shadow のハードウェアは生成されない。ack のサイクルの load は forward と配列の読みを同じサイクルに行うので、ack の edge そのものが受け渡しになる。それでも長さは定数として定義し、段の追加で自動的に追従させる (旧コアの shadow は Block T と L1 が別々の扉から同じ窓を開けた後で作られた。`heliodor_core.veryl:9967-10040`)。
- §S への依存: full line の write-through drain (`wt_fires`) は、bus の grant で ack を返し、自分の S コピーを落とす。その後にこの hart の load がその line を refill したとき、merge 済みの line が返ることは L2/バスの順序で保証されている。旧コアではこれを検査で閉じただけで、テストは無い (`48b2f51`)。M4 で directed test を追加する。

### L.9 store の複数 lane での retire

- 1 サイクルに retire できる store は MEM_W 個まで、push する line は PUSH_W 個までとする (§3.2)。上限を超える store の lane の手前で group を切る (§C.2.2 の予算)。どの lane の store でも retire できる (C5)。
- 予算の式の正本は §C.2.2 で、`n_st[l] <= MEM_W` かつ `n_line[l] <= min(PUSH_W, sb_credit)` とする。`sb_credit` は SB の空きエントリ数で、line 単位で数える (SB のエントリは line なので、store の個数ではない)。予算は登録済みの値 (`sb_credit` と `sq.o_retire_ok[0..MEM_W-1]`) だけから作る。【決定】満杯時に merge できる store を受け入れる旧コアの特例はやめ、空きエントリ数だけで判定する。理由: merge の判定は line 比較の組合せ経路を commit に引き込む。代償は SB が満杯のサイクルにだけ現れ、旧コアの N=1 boot では 1.03 % だった。
- line 跨ぎの store は 2 line を push するので、PUSH_W を 2 つ消費する。cfg_w2 (MEM_W=1) でも PUSH_W=2 なので、この store は 1 サイクルで retire できる。

### L.10 特殊アクセスの順序規則

`ordering_empty` は L.8 の `sb.o_ordering_empty` を指す。oldest token は §5.12/§5.13 I5 の `nonspec_ok` 付きの token である。

| アクセス | 実行を始める条件 | 若い load | 若い store | forward | poison/replay | retire の条件 | 所有者 |
|---|---|---|---|---|---|---|---|
| cacheable load | 投機的に issue してよい。アドレス未知の古い store も追い越す | | | 受け手 | store-resolve scan と CoRR scan、commit で REPLAY | done && !poison | `lq` |
| cacheable store | STA/STD を投機的に実行してよい | 重なる load は forward か WAIT | | 送り手 | | L.9 | `sq`/`sb` |
| IO load (NC load も M1-M2 では同じ) | 翻訳までは投機的。その後 park し、oldest token、`ordering_empty`、`atomic_unit` が空、のすべてが成り立ったら 1 回だけ発行する | 投機を続けてよい (IO の強順序は IO 同士にだけ効く) | | 受け手でない | 対象外 (§5.14) | `io_unit` が完了させる | `io_unit` |
| IO store (NC store も M1-M2 では同じ) | oldest token && `ordering_empty`。non-posted で 1 回だけ発行する | 後続の IO load は head 条件で自然に待つ | in-order retire で待つ | 送り手でない | | `WT_DONE` の後 | `io_unit` |
| AMO、SC、amocas (aq/rl 無し) | oldest token && `ordering_empty` (すべての atomic を release として扱う) | 重なる load は WAIT。重ならない load は投機してよい | in-order retire で待つ | WAIT を返す送り手 | L.11 | L.11 | `atomic_unit` |
| aq 付きの AMO/LR/SC | 同上 | `ld_barrier=1`: より若い load は retire するまで issue しない (下記) | 同上 | 同上 | | | `decode` (OpClass)、`lq` |
| rl 付き | 上の `ordering_empty` で満たされる | | | | | | |
| LR | oldest token && `ordering_empty`。`LOAD_EXCL` で読む | 投機してよい (CoRR scan が守る) | | | | 結果の WB の後 | `atomic_unit` |
| queued atomic (M4) | retire して queue に入り、`sb.o_drained` の後に RMW を行う | 重なる load は PARK(AQ) | queue が空になるまで store を retire させない | WAIT を返す送り手 | | queue に空きがある | `atomic_unit` |
| FENCE (pred/succ、.TSO にかかわらず rw,rw として扱う) | なし | `ld_barrier=1` (下記) | | | | `ordering_empty` (§5.5 の drain=1。MP7 により atomic の queue も含む) | `commit` |
| FENCE.I、SFENCE.VMA、HFENCE など | なし | NEXT_PC flush で refetch される | | | | `ordering_empty`、retire 後に flush | `commit` |
| cbo.clean/flush/inval | m1 で翻訳と権限検査だけ行う (fault を出す)。コヒーレントな SoC ではメモリへの効果を持たない | | | 送り手でない | | 通常の store と同じ | `sq` |
| cbo.zero | store と同じ。SB に full line の 0 を割り当てる | 重なる load は 0 を forward | | 送り手 | | 通常の store と同じ | `sq`/`sb` |
| PAUSE | NOP (FENCE として扱わない) | | | | | | `decode` |
| VU のメモリ op (M5) | oldest token && `ordering_empty`。mem_pipe 0 の issue slot (HEAD クラス) を使う client として要求する。forward も load 整形も行わず、128 bit の生の応答を受ける | vector store の retire で NEXT_PC flush | vector store は `sb.i_vu_push` から `sb` に入る | | | §V | §V |
| Svadu の D bit 更新 | store が oldest token を持つ受理 edge で `nonspec` walk を出したとき (L.16、§5.13.1) | | | | | | `mem_pipe`/`sq`/`ptw` |

- 【決定】atomic はすべて `ordering_empty` を待ってから始める。理由: release の有無で場合を分けずに済む。旧コアの穴 H2 (rl 付きの読み出しが queued atomic を見ない) と H3 (VU が queued atomic を見ない、`heliodor_core.veryl:11324`) は、どの消費者も `ordering_empty` という同じ 1 つの述語を読むことで構造的に消える。atomic はもともと head でしか動かないので、待ちのコストは SB の drain だけであり、その 96.6 % はローカル merge である。
- 【決定】atomic の `OpClass.drain` は 0 とする。理由: 待つのは `atomic_unit` が最初の要求を出す前であって、retire の時点ではない。`ld_barrier` は aq bit に等しい (§5.5 の ATOMIC 行)。

`ld_barrier` の規則 (所有者 `lq`、消費者 memory 側の `iq`):

- 契約: load L が issue してよいのは、L より古い未 retire の `ld_barrier` op が無いときだけである。すなわち、未 retire の `ld_barrier` op のうち最古のものを B とすると、`older(B.tag, L.tag)` の load は待ち、それ以外の load (B より古い load と、B が無いときの全 load) は決して止めない。B より古い load を止めると、B は自分より古い load の完了を待って head に来られず、デッドロックする。
- 実装: タグを保持して比較する代わりに、`lq` が barrier の通し番号を持つ。`bar_alloc_q` は dispatch した `ld_barrier` op の数、`bar_ret_q` は retire した数で、どちらも `BarSeq` (幅 `ROB_IDX_W+2` の巡回カウンタ。未 retire の barrier は ROB_N 個以下なので巡回しても比較は曖昧にならない)。dispatch は load ごとに `bar_w` = 「その load より前の lane までを数えた `bar_alloc`」(`lq.o_bar_after[P[l][BAR]]`、§R.5.3) を IQ に書き、`bar_w != bar_ret_q` なら `obey_fence` を立てる。barrier は alone なので 1 サイクルに retire するのは高々 1 つであり、`bar_ret_q` は 1 ずつ進む。`lq` は barrier が retire したサイクルの次のサイクルに、登録済みの `o_load_fence: LoadFence {valid, seq: 進んだ後の bar_ret}` を出し、iq は `seq == bar_w` のエントリの `obey_fence` を落とす。barrier の retire は入力 `lq.i_bar_ret` (1 bit) で知らせる。M1b ではこれを作る `commit` の出力がまだ無い (L.3 の未接続、統合の stage g で決める)。`bar_w` 以前の barrier がすべて retire したことと、最古の未 retire の barrier が L より古くないことは同値なので、上の契約が成り立つ。
- kill: 部分 kill は `bar_alloc_q := Kill.bar_seq` (keep の dispatch snapshot、§5.4 T5/T6)、full kill は `bar_alloc_q := bar_ret_q`。生き残る load の `bar_w` は keep 以前の barrier しか数えていないので、巻き戻しの影響を受けない。
- `ld_barrier` を持つ op は FENCE と aq 付きの atomic である (§5.5)。M1b は FENCE だけで発火する。

### L.11 atomic_unit

入力: m2 で `mem_pipe` から受け取る翻訳済みの atomic `AtomicOp {tag: ExTag, amo: AmoUop {op, f3}, pa, rs2 の値, rd_arch, rs2_arch}` (rs1 と rs2 は通常の issue と同じく memory IQ の 2 source で読む。AGU は imm = 0 で使う。`rd_arch` と `rs2_arch` は amocas の追加オペランドを引くための番号。【決定】(M2 統合) decode が IQ の cold payload の `imm[9:0]` に `{rs2, rd}` の番号として入れ、`mem_pipe` が m2 まで運ぶ。理由: atomic の AGU は imm を使わないので、欄を足さずに済む)。例外を持つ atomic は `mem_pipe` が自分で完了させ、`atomic_unit` には渡さない。oldest token を持つ atomic の要求は port 0 の HEAD クラス、queued atomic (M4) の要求は ASQ クラスの slot で出す (L.14)。開始と開始後の再要求は §5.13.1 の規則に従う: 最初の `LOAD_EXCL` (SC は `STORE_EXCL`) を提示した edge で `started_q` を立て、それ以降の再要求 (MISS と FILL_DONE の後、RETRY の後、FAIL と watch による読み直し、`STORE_EXCL`) はすべて `started_q` で出す。LR も同じ扱いである (LOAD_EXCL の slot は fill の DONE まで保持され、§M.2.6 はそれが kill されないことを前提にしている)。
- 【決定】(M2 統合) DTLB を miss した atomic は 2 つの pass で `atomic_unit` に渡す。最初の pass (`AtomicOp.first=1, xmiss=1`) が tag、`AmoUop`、rs2 の値、`rd_arch`/`rs2_arch` を渡し、`atomic_unit` はそれを受理して PA を待つ (状態 XLATE)。walk の後に再 issue された pass (`xmiss=0`) が PA だけを運ぶ。TLB に hit した atomic は最初の pass が両方を運ぶ。理由: 再 issue の pass は LQ/SQ から入るので IQ の source と cold payload を持たず、operand は最初の pass にしか無い。
- 【決定】(M2 統合) atomic の再 issue は HEAD pipe (memory pipe 0) にだけ出す (L.14)。理由: m2 で atomic を `atomic_unit` に渡すのは HEAD pipe だけである。
- 【決定】(M2 準備) `started_q` は、最初の要求を adapter に提示した edge で立て、その応答が RETRY(BANK_CONFLICT) であっても下ろさない (`io_unit` も同じ、L.13)。理由: adapter の `o_req_ready` は定数 1 で、提示と受理は同じ edge であり、IR3 の token の照合もこの edge で行う。応答は `RESP_LAT` 後に来るので、開始を応答で決めると、token を照合した edge と開始の edge が分かれ、IR3 の「窓が無い」が崩れる。
- 【決定】(M2 準備) `AmoUop` は aq と rl を持たない (`{op, f3}` だけ)。aq は OpClass の `ld_barrier` (§5.5) が若い load を止め、rl も含めて、どの atomic も開始前に `ordering_empty` を待つ。理由: D8 の方式では atomic は最古で、より古い store が全部見えてから始まるので、aq/rl を unit の中で区別しても振る舞いが変わらない。

【決定】amocas の追加オペランド (比較値の rd、amocas.q の rd+1 と rs2+1) は、`atomic_unit` が開始時に自分で読む。arch RAT の読出ポートで写像を引き、PRF の読出ポートで値を読む。理由: op は最古なので、より古い op はすべて retire しており、arch RAT の写像がそのままこの op の source の写像であり、値は PRF にある (§V.3 VA3 と同じ論法)。これで `DecOp.src[3]`、memory IQ の `IQ_NSRC=2`、§X.2 の slot 表を amocas のために広げずに済む。この読出ポート (arch RAT の int 読みと PRF の int 読みを各 `CAS_RD_N = 3` 本: rd、rd+1、rs2+1。amocas の開始時だけ使い、1 本につき 1 サイクルの組合せ読み) は §X.2 の本数に含まれず、M2 で amocas を入れるときに足す。rs2 自身は通常の source で読むので 4 本目は要らない。結果は wbm0 に HOLE_FILL で書く (§5.7)。【決定】(M2、U24) amocas.q は、rd の packet の前に rd+1 を `pair=1` の packet (§5.6) で、rd+1 が commit 済みで写している物理レジスタに in place で書く。rd+1 は rename しない。rd+1 の値は `o_rd2_valid`/`o_rd2` として retire まで保持し、commit が retire record の `rd2` に入れる (§5.12)。理由: op は最古で、開始した後は自分の retire か trap 以外では kill されない (§5.13.1) ので、commit 済みのレジスタを先に書いても取り消しは起きない。amocas.q は CSR 書込みと同じく retire で flush する (NEXT_PC) ので、rd+1 の古い値を読んだ若い op は残らない。

dcache との契約 (§5.9 MP6、§M):

- `LOAD_EXCL` は所有権付きの読み出しである。E/M なら hit、S なら upgrade、miss なら RFO を起こす (`MISS(fill_id)` の後、`FILL_DONE` で再要求する)。データが届くと dcache は有界の probe 延期 pin を張る (64 サイクル。同じ line を読み直しても延長しない。`dcache.veryl:621-638`)。
- `STORE_EXCL` は試行したサイクルで PASS か FAIL に確定する。所有している hit にサイクルを足してはならない。
- watch (所有者 `atomic_unit`): 要求を受理したサイクルから、対象 line の inv、inv2、evict の各 event を監視する。読み出しから書き込みまでの間に line が離れたら、書き込みを試みない。理由: line がいったん離れてから若い load の fill で E 状態に戻ると、dcache の試行時の所有権検査は PASS してしまい、その間に入った remote の書き込みが失われる。presence ポートの監視 (旧コア) は使わず、event だけで判定する。

【決定】(D8) AMO と SC の書き込みは、op が oldest のまま `LOAD_EXCL` → 計算 → `STORE_EXCL` を続けて行い、PASS してから rd を WB する。AMO の FAIL と watch の発火は、`atomic_unit` の中で読み出しからやり直す (hart id の全 bit を種にした指数 backoff 付き)。SC は reservation が有効なら `STORE_EXCL` を出し、rd は PASS なら 0、FAIL なら 1 とする (偽の失敗は仕様上許される)。理由: atomic の pipeline replay が無くなり、REPLAY の発生源は `lq` だけになる (§5.12 C7)。読み出しから書き込みまでの窓が数サイクルになり、64 サイクルの pin の中に必ず収まる。書き込みは retire より前だが、op は oldest で、例外も起こりえず、`head_started_q` によって割込みも待たせるので (§5.13.1)、アーキ的には retire 時の書き込みと区別できない。

dcache との契約 (ownership read、pin、MP6、watch) と queued atomic (ASQ) という旧方式の中身は変わらず、変わるのは書き込みの時点だけであり、D5 の「既存方式のまま」はこの範囲で読み替える (D8。旧方式を採らなかった経緯は付録 §L)。

- LR: `LOAD_EXCL` が HIT したら reservation を張り (L.12)、rd を WB する。書き込みは無い。【決定】(M2 準備) 読みの間に watch が発火した LR は、AMO と同じく backoff の後に読み直す。理由: line が離れた後の値で reservation を張ると、その間の remote の書き込みを見落としたまま SC が成功しうる。
- SC: 【決定】(M2 準備) reservation が無い (か PA が一致しない) SC は、要求も token も使わずに rd = 1 で完了する。理由: 失敗が確定しているので、メモリに何も出さないのが最短であり、取り消せない操作も始まらない。
- amocas.w/d/q: 比較値は上の【決定】のとおり `atomic_unit` が arch RAT と PRF から読む (旧コアの `arch_regs` の shadow は持たない)。amocas.q は 16 B 境界に整列している必要があり (整列していなければ misaligned AMO として access fault)、`LOAD_EXCL` と `STORE_EXCL` に 2 dword の mask と 128 bit の data を使う。line は跨がない。rd の対は上の U24 の【決定】のとおり、rd+1 を in place で書く。
- AMO の演算 (swap/add/xor/and/or/min/max/minu/maxu、Zabha の幅) は `atomic_unit` の中の関数 1 つで行う。旧コアは execute 側と ASQ の drain 側に同じ演算を 2 つ持っていた (`heliodor_core.veryl:10958-10991`)。
- 不変条件 (所有者 `atomic_unit`): FAIL した AMO、watch が発火した AMO、例外を持つ atomic は、rd もメモリも書かない。比較が一致しなかった amocas はメモリに書かない (`STORE_EXCL` を出さず、読んだ値を rd に書く)。atomic の分類は decode の op 種別と翻訳時の `PmaAttr` だけから決め、横の latch からは決めない。

queued atomic (ASQ、M4):

- クラス: rd=x0、RMW の funct5 (LR/SC/amocas は除く)、aq 無し、`attr.cacheable && attr.amo == FULL`、例外無し。分類は m1 の翻訳結果で確定するので、旧コアの「uncacheable と分かったら replay する」fallback (`amo_fread_q`) は要らない。
- retire すると、`{pa, op, src, size}` を持って queue (深さ 1) に入る。SQ からの pop と queue への push は同じエッジで行う (L.5 の SQ と SB の関係と同じ不変条件)。若い store は queue が空になるまで retire しない (旧 `asq_st_block`)。若い load のうち重なるものは PARK(AQ) で待つ。`o_ordering_empty` は queue が空であることを含む。
- RMW は `sb.o_drained` の後に `LOAD_EXCL` → `STORE_EXCL` を、watch と backoff 付きで行う。FAIL は内部でやり直す。MP6 の pass/fail があるので、旧コアの 128 サイクルの watchdog と「書き込み完了が同じサイクルの poison に勝つ」という特例 (`heliodor_core.veryl:10898-10931`) は要らない。
- 旧コアの穴の扱い: H1 (aq 付きの queued atomic が younger load を順序づけなかった) は aq をクラスから除いて閉じる。H2/H3 は `ordering_empty` で閉じる (L.10)。backoff の種には hart id の全 bit を使う (旧コアは `HART_ID[1:0]` だけだったため、N=8 では 2 つの hart が同じ系列を使っていた)。
- 【M4 で決定】ASQ クラスを入れるか。旧コアでは `ATOMIC_SQ` の flip が N=4 boot で −4.2 % (N=1 は +0.03 %、N=2 は同一) だった。新コアの N=4 boot でブランチ実験 (あり/なし) を行い、差で判断する。入れない場合、この種の atomic は head での RMW になる。

### L.12 LR/SC の reservation と前進保証

reservation (所有者 `atomic_unit`、1 hart に 1 つ): `{valid, pa (LR の正確な PA), line}`。

- 張る: LR の `LOAD_EXCL` が HIT したとき。line は所有権付きで pin されている。
- SC の成功条件: `valid && SC の PA == reservation.pa` で、かつ `STORE_EXCL` が PASS すること。【決定】アドレスは PA で正確に一致させる。理由: Sail と ACT4 の Zalrsc は正確なアドレス一致を期待しており、旧コアの VA の正確な一致と同じ挙動になる。
- 消す (仕様と旧コアの livelock の教訓に従う): SC の retire (成否にかかわらず)、trap の受付、xRET、その line の inv/inv2/evict の event。【決定】次の場合には消さない: 分岐の mispredict と部分 kill (旧コアでは消したことで read_lock が livelock した。`heliodor_core.veryl:8296-8312`)、REPLAY や CSR 書き込みによる full kill、同じ hart の store (仕様は自 hart の store による失敗を要求しない。旧コアは issue 時に VA が一致すると消していたため、wrong path の store で正しい reservation が消えた)。
- 【決定】(M2 統合) satp への書込みの retire は、上の「CSR 書き込みによる full kill では消さない」の例外として reservation を消す。commit の解除事象の表 (§C.2.4 の「reservation の解除事象」の行と `o_rsv_clr`) を正本とし、本節はそれに従う。理由: 本節と §C.2.4 が食い違っていたので、旧コアの集合を受け継ぐ §C.2.4 に揃えた。消すのは full kill ではなく satp の書込みそのものであり、他の CSR 書込みでは消さない。
- precise invalidation の下では、line が L1 を離れると remote の書き込みは見えなくなる。したがって evict の event で消すことは必須であり、方針として選べるものではない。

前進保証 (N ポートのコアでの論拠):

1. remote 側: LR は所有権付きで読み、64 サイクルの pin が remote の probe を延期する。制約付きの LR/SC ループ (16 命令以下、他のメモリ op 無し) では、SC は D8 により oldest のまま数サイクルで書き込む。`ordering_empty` の待ちも、ループ中に store が無いので生じない。
2. 自 hart の投機: 部分 kill でも自 hart の store でも消えないので、wrong path の op が reservation を壊すことは無い。
3. 自 hart の追い出し: 若い投機 load の fill がその set の victim に reservation の line を選ぶと消える。tree-PLRU の 4-way で MRU の line が victim になるには、その set で 3 回以上の fill が必要であり、N_FILL=1 なら 64 サイクルの窓の中では起こりにくい。しかし M3 以降で MLP を上げると、この論拠は崩れる。
- 【M4 で決定】fill の victim 選択から pin 中の line を除外するか (§M の変更)。`o_perf` の `rsv_lost_evict` (自 hart の追い出しで消えた reservation) と、SC の連続失敗の最大長を、cfg_w4 の N=4 boot と litmus で数えて決める。0 でなければ除外を入れる。
- 【決定】(M2) lockstep での SC の扱い: 何もしない (成否を強制する tb 入力を足さない)。新コアの SC が失敗するのは、D8 により reservation が失われた場合 (追い出し、inv) か watch が発火した場合だけである。旧コアの SC の成否はマイクロアーキに依存する (追い出し、issue 時の VA 一致による消去)。理由: 5.15 N=1 boot の GL-B は全 record が golden と一致した (SC の rd は record に入る) ので、この boot では SC の成否が両コアで食い違わない。食い違いが出たら、その時点で検証計画の allow-list (D4) か tb による成否の強制を選ぶ。決める前の基準は「golden の N=1 boot で SC が失敗した回数を数え、0 なら何もしない」だった。

### L.13 io_unit

- 対象: `!attr.cacheable` の load と store。IO (`attr.io_ordered=1`) のほか、M1-M2 では NC (`io_ordered=0`) もここで実行する。
- IO load: LQ に PARK(HEAD) で置かれ、`io_unit` は次の条件がすべて成り立つと HEAD クラスの slot を要求する: oldest token == エントリのタグ、`ordering_empty`、`atomic_unit` が空 (§5.14)。`UNC_READ` (タグは `MemTag{IO, LqTag}`) を最初に提示した edge で `started_q` を立て、`o_started` を出す (§5.13.1。RETRY(BANK_CONFLICT) を含め RETRY が返っても retire まで下ろさず、RETRY の後の再要求は token ではなく `started_q` で出す。mem_ctrl は非 DRAM の読み出しを grant のサイクルに行うので、要求を出した時点で副作用が起こりうる)。`PENDING(fill_id)` の後、同じ `fill_id` の `UNC_DONE` の event で data を受け取る。
- IO store: oldest token と `ordering_empty` が成り立ったら、`STORE_WT` を出し、最初に提示した edge で同じく `started_q` を立てる。`WT_DONE` を受けたら `sq.i_wt_done` で SQ エントリの `wt_done` を立てる。retire はその後である (non-posted、§C.2.2 の 4 行目)。旧コアの doorbell 規則 (mailbox への store の後、fence 無しで CLINT の msip を書く。`heliodor_core.veryl:6369-6374`) を `ordering_empty` で満たす。
- 不変条件 (所有者 `io_unit`): 同時に未完了の要求は 1 本だけ。要求を再提示してよいのは RETRY を受けたときだけで、PENDING の後は決して再提示しない。結果は `io_unit` の結果レジスタ 1 本で捕まえ、wbm0 に HOLE_FILL で書く。LQ エントリは完了だけを記録する。
- misaligned アクセス、AMO、LR/SC が IO/NC 領域を指したら、m1 で access fault にする (§5.14)。
- DRAM の PA を指す NC/IO アクセス (Svpbmt): §5.11 の U28 の【決定】に従う。`io_unit` は uncached アクセスの前に、自 hart の line を `CMO` (clean) 要求で書き戻して落とす。`CMO` クラスの要求者は現時点でこれだけである。
- NC load の投機的な発行 (§5.14) は、boot と bench で NC load の発生数を数えて決めるとしていた。【決定】(M3、U29) head での発行のまま確定する (測定は §5.14)。
- 接続 (M2 準備): `io_unit` は `lq` (head の非 cacheable load) と `sq` (head の非 cacheable store) から登録済みの `IoOp` の申し出を受け、op が retire するまで保持する (`i_head_retired` = commit の lane 0 の retire)。`i_atomic_empty` は `atomic_unit.o_empty` である。要求は `mem_port_arb` の HEAD クラスで出し、応答は `MemTag.client = IO` で HEAD ポートの応答から選ぶ。完了は `o_ld_done`/`o_st_done` で LQ/SQ に返す。
- 【決定】(M2 準備) adapter (§M.2) は、uncached の読みが grant された瞬間を、新しい dcache の export を足さずに `!fill_busy && !unc_wait` (既存の出力と stall の項 E3) で検出する。理由: fill の状態機械が idle のときだけ uncached の読みが進み、idle の読みは grant まで `unc_wait` で止まるので、2 つの既存の項で足りる。export を足すと §4.4 の追加変更が 1 つ増える。
- 【決定】(M2 準備) adapter は `CMO` を受理サイクル A で判定して HIT を返し (nf 群の他の要求と同じく B 位置が空いているときだけ受理する)、再利用 dcache には操作を出さない。`io_unit` は HIT を受けてから uncached のアクセスを出す。理由: 応答の形 (A で確定する HIT) を最終形の契約どおりに固定しておけば、clean の実体を足しても `io_unit` は変わらない。【決定】(M2、U28) 自 hart の dirty line は残りうる (ACT4 Svpbmt の 2 本がそれで失敗した) ので、clean の実体を入れた。adapter は `CMO` を B 位置に保持し、再利用 dcache に追加した local clean (`i_clean_v`/`i_clean_addr` → `o_clean_done`。probe の仕組みを使う自己 recall で、home の probe には譲る) で line を書き戻して落とし、line が配列にも WB buffer にも無くなってから離す。kill では途中で止めない。done の event は持たない。B 位置を保持していること自体が、要求者が次に出す uncached アクセスをその後ろに並べるからである。v14 は `i_clean_v = 0` に固定する。

### L.14 `mem_port_arb`: 要求者クラスと slot

- 要求者クラスと port の能力 (定数配列 `PORT_CLASSES[p]`。サイズではなく能力の表で、`core_types` が `MEM_W` から導く: port 0 は全クラス、port ≥1 は NEW/LQ/SQ。lane 番号による特例は書かない):

| クラス | 要求者 | port 0 | port ≥1 |
|---|---|---|---|
| NEW | memory IQ の select | ✓ | ✓ |
| LQ | `lq` の再 issue | ✓ | ✓ |
| SQ | `sq` の再 issue | ✓ | ✓ |
| HEAD | `atomic_unit`、`io_unit`、VU (M5)。要求の資格は「token のタグが自分の op と等しい」か「自分の `started_q`」(§5.13.1 IR1)。どちらも最古の op にしか成り立たないので、要求者は互いに排他 | ✓ | |
| PTW | D-`ptw` と I-`ptw` の `PTW_READ` (I は M2 から、§M.5) | ✓ | |
| AD | D-`ptw` と I-`ptw` の A/D 書き込み (`STORE_WT`、M4 からは `LOAD_EXCL`+`STORE_EXCL`)。クラス内は round-robin | ✓ | |
| ASQ | `atomic_unit` の queued atomic (M4) | ✓ | |

- slot: `mem_port_arb[p]` はサイクル t に、登録済みの要求だけから、t+1 の m0 の slot の持ち主を決める (§5.9 MP3)。NEW 以外が勝ったサイクルは、memory IQ が pipe p の select をしない。非 pipe のクラスが勝つと slot token が m0 から m2 へ流れ、token が m2 に達したサイクルに勝者が `MemReq` を出す。応答は `MemTag.client` で振り分ける。pipe の op は自分の段で応答を受ける。
- LQ と SQ の slot は、その op が m2+RESP_LAT で使う wbm_p のサイクルが wb_resv で空いていることを条件とする (memory IQ の select と同じ規則。§5.7)。非 pipe のクラスの token はその WB サイクルを使わないので、そこが HOLE_FILL の空きになる。
- 【決定】全クラスを round-robin にし、絶対優先のクラスは作らない。VU (M5) も HEAD クラスの普通の要求者であり、例外にしない。理由: HEAD に絶対優先を与えると、M5 の VU の要素の連続要求が、VU 自身が必要とする PTW を飢えさせ、デッドロックしうる。待ちの上限は B = (その port のクラス数 − 1) slot、すなわち port 0 で 6、port ≥1 で 2 であり、モジュールのヘッダに書く (MP4)。
- 【決定】(M2 統合) port 0 の非 pipe の要求者 (上表の HEAD、PTW、AD) は、調停の上では 1 つのクラス NP にまとめる。クラスは NEW、LQ、SQ、NP の 4 つで pipe ごとに round-robin (待ちの上限 B = 3 slot)、NP の中の client も round-robin にする。client の配列は `core_types` の `NP_N = 4`: `NP_PTW_D = 0`、`NP_PTW_I = 1`、`NP_ATOMIC = 2`、`NP_IO = 3`。client k はサイクル t に `o_np_gnt[k]` を受け、token が m2 に達する t+2 (= A、Phase 16 P5 までは t+3) に登録済みの `o_np_slot[k]` を見て port 0 に要求を出す。応答は grant から `NP_RESP_LAT = 2 + RESP_LAT` 後に来る。token が m1 にあるサイクル (A-1) に登録済みの `o_np_resv_next` を立て、adapter の `i_p0_resv_next` (§M.2.1) に配る。HEAD pipe の WB ポートに HOLE_FILL で書く非 pipe の要求者は `HF_N = 2` (`HF_ATOMIC = 0`、`HF_IO = 1`) で、その要求は高々 1 つしか立たず (HEAD の要求者は互いに排他)、`mem_pipe` 0 の WB ポートに合流する。A/D の書き込み (AD) は別の client を持たず、walker が自分の slot (`NP_PTW_D`/`NP_PTW_I`) で出す (§5.9、M2 の Svadu で有効)。ASQ は M4。理由: HEAD、PTW、AD の要求者はどれも port 0 の空き slot を 1 つ取るだけで、slot の使い方が同じである。クラスを分けると port 0 の待ちの上限が 6 slot に延びるが、まとめれば 3 slot で、NP の中の待ちも client 数で抑えられる。
- M1b の `mem_port_arb` はクラス NEW/LQ/SQ だけを持つ (待ちの上限 B = 2)。ポート: `i_new_req[p]` (memory IQ が pipe p に select しうる op を持つ、登録済み)、`i_wb_ok[p]` (pipe p の wb_resv で、次のサイクルに m0 に入る pass が使う WB 枠が空いている)、`i_lq_re`/`i_sq_re` (登録済みの再 issue 要求、各 1 本)。出力はどれも登録済みの入力だけからの組合せで、`o_port_hold[p]` (IQ の pipe p への select を止める)、`o_re[p]` (m0 に捕捉する再 issue)、`o_lq_gnt`/`o_sq_gnt`、`o_wb_claim[p]` である。`o_wb_claim[p]` は memory 側の wb_resv の予約入力で IQ の select の予約と OR し、再 issue の pass の WB 枠を select と同じく予約する。HEAD/PTW/AD/ASQ クラスと adapter への `p0_resv_next` は M2 で足す。
- 旧コアでは、1 本の dcache ポートの調停が、要求者ごとの譲歩条件の OR としてファイル全体に散っていた (`heliodor_core.veryl:10651-10676, 10859-10860, 11102-11222`)。排他性が構造で保証されていなかったので、probe P1-P4 が必要だった。新コアではこれを slot の付与 1 つに置き換える。

### L.15 misaligned アクセス (§5.9 MP5)

- line 内の misaligned (隣接 2 dword 以内): 1 回の要求で行う。forward も 1 回の照会で済む。Zama16b の原子性が保たれる。
- line 跨ぎ: m0 で検出し、2 つの pass に分ける。【決定】(M1b) page を跨ぐかどうかによらず、どちらの pass も自分の line の VA で翻訳し、PMP/PMA を検査する。hi の pass は LQ/SQ からの再 issue で入る (store の hi の STA は `sq` が再 issue する)。理由: pass ごとの翻訳と検査は m1 の通常の経路そのものなので、同じ page かどうかの判定と、hi 側だけの別経路を持たずに済む。旧コアは 1 回しか翻訳せず、hi 側を PA+8 に書いていた。
- lo の pass の `StaWrite.mask` は 16 byte の窓全体を持ち、line を越える bit が跨ぎの印になる。完了 packet を出すのは最後の pass か fault した pass だけである (L.2)。
- store: SQ エントリが lo と hi の 2 つの半分を持つ。retire は両方の半分が翻訳と検査を終えてからなので、どちらの半分も先に書かれることは無い。SB には 2 line を push する (L.9)。
- 【決定】M1-M2 の line 跨ぎの load は、oldest token を持ったときだけ、2 pass で実行する。lo 側の byte は `lq` の split buffer (128 bit、1 本) に置き、hi 側の pass で合成して WB する。理由: LQ の各エントリに data を持たせずに済む。line を跨ぐアクセスは原子的でなくてよい (granule = 64)。投機的に実行するかは、boot と bench で line 跨ぎの load の比率を数えて決めるとしていた。【決定】(M3) 投機的に実行しない。line 跨ぎの load (`mp.split`) は 5.15 boot で W2 136 回、W4 154 回しかない。
- 例外: misaligned atomic は翻訳の前に access fault (cause 5/7) とする (Sail の順序。旧 `heliodor_core.veryl:7939-7952`)。load/store の address-misaligned 例外 (cause 4/6) は出さない。page を跨ぐアクセスの fault の tval は、fault した半分の先頭の VA とする (特権仕様の "portion" の規定)。ACT4 の `sail.json` の設定と M2 で照合する。
- ACT4 の `MISALIGNED_MAX_ATOMICITY_GRANULE_SIZE` は M2 で 64 に下げる (MP5)。

### L.16 Svadu: A/D の更新

- A bit: walk 中の投機的な更新を許す (特権仕様が許している)。
- 【決定】D bit の更新は exact にする。具体的には、store (と AMO/SC) がその命令自身の oldest token を持つときにだけ行う。理由: 仕様は、明示的な store による D の更新が非投機的で、自 hart から program order に見えることを要求している。execute 時に翻訳する新コアでは、これを head の条件で担保するしかない (旧コアは commit 時に翻訳していたので、自然に満たしていた)。
- 流れ (M2 の実装): m1 で ADUE=1 かつ W=1・D=0 のエントリに当たった store の pass (AMO と SC を含む。atomic も SQ エントリを持つ) は、PA を確定させず TLB miss と同じに扱う (`xmiss`)。その pass の op が m1 で oldest token を持っていれば、m1 が `nonspec=1` の walk を要求し、`ptw` の要求キューがそれを受理した edge が開始点で、`mem_pipe` が `o_started` を出す (`commit` の `i_started` は `STARTED_N = 4` 本: `fu_sys`、`atomic_unit`、`io_unit`、mem pipe の D ビット walk)。STA の書き込みは通常の TLB miss と同じく SQ エントリを walk の `PtwEvent` に park し (`xpark`)、walk の後の再 issue は TLB を引き直して D=1 のエントリに当たる。token を持たないか、要求が受理されなかった pass は、STA の書き込みに `StaWrite.dpark` を立て、SQ エントリは `e_dw` に park する (アドレス未知の store として扱われ、若い load はこれを追い越して投機し、後の scan が守る)。`sq` は `i_tok` を読み、token が自分のタグに等しくなったらその entry を再 issue する。TLB に無い page へ head の store が最初に当たると、通常の walk で W=1・D=0 のエントリを入れ、再 issue でもう一度 `nonspec` の walk をするので、walk は 2 回になる。
- 【決定】(M2) 上の流れで Svadu を入れ、ADUE は `menvcfg.ADUE` から取る (`xlate_ctx`)。M2 の統合で置いた暫定の制限 (ADUE=0 固定) は外した。ACT4 Svadu/SvaduPMP の 4 本、`test_arch_svadu`、`svadu_amo` (AMO と oldest でない store が D を立てる経路)、7.1 boot がこれで通る。
- A/D の書き込みは M4 手順 3 で owned RMW (§5.9) に変えた。
- 未決 (期限は未定): 失敗する SC も D を立てる。SC の pass は成否が決まる前 (m1) に D ビットの walk を出すので、reservation を失っていて書き込まない SC でも PTE の D が立つ。特権仕様が許すかを確かめ、許さないなら、SC の D ビット walk を reservation の有効なときに限る。どのゲートもこの差を見ない (golden は ADUE=0 で、7.1 は pass/fail)。
- ADUE=0 (Svade) で A=0 か D=0 なら、m1 で page fault を記録し、commit で precise に trap する。
AMO は W と D の権限で翻訳する (旧コアは AMO の W/D の検査を逃していた。`heliodor_core.veryl:8733-8736`、`mmu.veryl:584-594`、検証計画付録 B の B10)。

### L.17 構造サイズと、それを決めた census

| 定数 | 所有者 | cfg_w2 / cfg_w4 | 状態 | 決め方 |
|---|---|---|---|---|
| `LQ_N` | `lq` | 32 / 64 | 【決定】(M3、U21) | LQ の占有ヒストグラムと、「LQ 予算で dispatch の group を切ったサイクル数」(`o_perf.ds_cut_lq`) を、各構成の boot、coremark、memcpy で測り、IPC 曲線の膝を選ぶ。旧コアの LQ の high-water は ROB 32 で boot 16、suite 8 だった。【決定】(M3、U21) 据え置き。W2 の 16 / 64 は boot +0.02 % / 0、W4 の 32 / 128 は spmv +1.0 % / 0 で、`cut_lq` は boot で 0-100 程度。 |
| `SQ_N` | `sq` | 16 / 32 | 【決定】(M3、U21) | 旧コアには「in-flight の store 数」の census が存在しない (ROB の index で store を持っていたため)。M3 で初めて、SQ の占有ヒストグラムと `ds_cut_sq` を同じ負荷で測る。memcpy と boot の store の密度が上限を決める。M3 の sweep: W2 の 8 / 32 は boot +1.65 % / −0.26 %、W4 の 64 は boot +0.10 %。据え置き。増やして効かないのは drain ポートが 1 本だからで (§3.4)、`cut_sq` が減った分は `cut_iq` と commit の `cut_store` に移る。 |
| `SB_N` | `sb` | 8 / 16 | 【決定】(M3、U21)、N=4 での確認は M4 | 旧コアの N=1 boot の値: 2 本目の line が待つ 9.96 %、3 本目 3.39 %、SB 満杯 1.03 %。N=4 での SB の占有は未測定 (watermark が存在したのは、N=4 で drain が飢えたため)。M3 で N=1、M4 で N=4 の boot について、占有ヒストグラム、SB 満杯による retire の停止、drain の最大待ちを測る。M3 の sweep (初期値 4 / 8 から): W2 の 2 / 4 / 8 は boot +10.2 % / 0 / −1.80 % で `sb.full` が 435k から 42k、W4 の 8 / 16 は boot 0 / −0.77 % で `sb.full` が 116k から 22k。 |
| `REISSUE_W` (`core_cfg`) | `lq` | 1 / 1 | 【決定】(M3、U21) | L.7 (W4 の 2 とビット一致) |

占有数は `o_perf` に値として出し、tb がヒストグラムにする (§5.15)。

### L.18 マイルストーンごとの出荷範囲

| M | §L が出荷するもの |
|---|---|
| M1b | `mem_pipe` (m0-m2+RESP_LAT、Bare の翻訳経路、PMP/PMA)、`lq` (credit、store-resolve scan、PARK(FILL/BUSY/SQ/HEAD)、再 issue、commit 窓の poison、`ld_barrier` の通し番号、kill)、`sq` (STA/STD ポート、一括 issue)、`sb` (PUSH_W ポート、write-combining、drain、3 つの empty)、`mem_port_arb` (NEW/LQ/SQ)、PA キーの forward、FENCE/FENCE.I の順序、line 内と line 跨ぎの misaligned (rv64ui の ma_data)。cfg_w4 は MEM_W=2 で elaborate でき、論理ポートの衝突は負けた側の `RETRY(BANK_CONFLICT)` になる。実装の結果 (stage f): `lq` は CoRR の line scan の入力 (`i_coh_*`、adapter と同じ inv/inv2/evict) も持つ。adapter は fold 群 (LOAD) だけを扱い、nf 群、`io_unit`、cbo、atomic、TLB は M2。`lq.i_bar_ret` の源 (`commit.o_bar_ret`、§C.1.1) と dispatch の cold payload の規約 (L.2) は統合の stage g で接続した。【決定】(M1b、cold-reader gate) M1b の `mem_pipe` が実行するのは cacheable な PA への 1/2/4/8 byte の整数 load/store だけで、それ以外は m1 でアクセス fault (load は 5、store は 7) にする: hole、PMP の拒否、非 cacheable な PA、`misaligned_ok` を持たない領域への misaligned。理由: M1b には uncached の経路 (`io_unit`) が無い。非 cacheable な PA を cacheable として扱うと IO の副作用を壊すので、fault にして trace で見えるようにする (特権仕様はアクセスできない属性へのアクセスを access fault にしてよい)。M2 で `io_unit` を入れるときに非 cacheable の fault を外す。 |
| M2 | `atomic_unit` (AMO/LR/SC/amocas/Zabha、watch、reservation、started latch)、`io_unit` (IO/NC、DRAM 上の Svpbmt と CMO clean)、`tlb`/`ptw` と Sv39 の TLB miss の park (PARK(XLATE)) と D-PTW (PTW クラス)、Svadu (AD クラスは `STORE_WT`)、cbo.*、PMA/PMP の fault、IO/AMO の misaligned fault、CoRR scan (N=1 でも追い出しで発火する)。gate は arch suite、ACT4、5.15 N=1 の lockstep。 |
| M3 | 2 ポートの dcache で MEM_W=2 を実働させる。port ごとの forward と scan、複数 lane からの store retire は M1b から `MEM_W` で generic に書いてあり (`sq`/`sb` の forward は `for p in 0..MEM_W`、`lq` の STA scan は `sta_q[MEM_W]`、`sq` の STA/STD は MEM_W ポート、commit の予算は `n_st <= MEM_W && n_line <= sb_credit`、push は PUSH_W ポート)、手順 4 の 2 ポート dcache で初めて 2 本が同時に動いた。手順 5 で足したのは検証 (directed `test/directed/mem2.S`、`test_w{2,4}_mem`)、event、`chk_sq` bit 4 と、L.5/L.6 の満杯リングの比較と L.8 の push 先の修正で、RTL の新しい機構は要らなかった。drain ポートは 1 本のまま (§5.9 MP7、§M.6.6)。W4 の 5.15 boot 2 本の合計では、store を retire したサイクル 2.39M のうち 2 本同時が 1.31M (55 %) で、その 85 % (`sb.merge_same` 1.12M) は同じ line への 2 push だった。STA は 2.81M サイクル中 1.44M が 2 pipe 同時。`cm.cut_store` 818k、`sb.full` 230k (`SB_N = 8`)。手順 7 の sweep と M3 の末で閉じたもの: サイズ (`SB_N` を W2 8 / W4 16、他は据え置き、L.17)、`REISSUE_W` = 1 (L.7)、NC の投機はしない (§5.14、U29)、line 跨ぎ load の投機はしない (L.15)、`LD_LAT` の段は変えず V 段からの早期 wake を入れた (L.2、§5.7 の U26)、STA/STD の分離は【計画】(L.4)。replay コストの測定 (L.6) は M3 では行っていない。 |
| M4 | コヒーレンスの下での CoRR、reservation、watch の検証 (litmus N=2/4、N=2/4 boot。メモリ系の変更には N=4 boot を必須とする)。ASQ の判定、AD クラスを所有権付き RMW に変える、victim 除外の判定、drain の飢餓の確認、`wt_fires` の directed test。 |
| M5 | VU を mem_pipe 0 の issue slot の client (HEAD クラス、forward と整形なし、128 bit の生の応答) として接続し、vector store を `sb.i_vu_push` で `sb` に入れる (§V、§5.9)。HLV/HSV、VU の IO アクセスの判定 (§5.14)。 |

### L.19 アルゴリズムの移植元 (旧コア `b0f4668`)

| アルゴリズム | 旧コアの位置 | 新コアでの変更 |
|---|---|---|
| 年齢順の LQ、store-resolve scan | `load_queue.veryl:244-289, 351-385` | PA で正確に比較する。page offset の近似と page を跨ぐ包括判定を捨てる。scan の時刻規則によって同じサイクルの畳み込みを不要にする。 |
| CoRR line scan | `load_queue.veryl:534-557`、入力 `heliodor_core.veryl:6832-6839` | `SMP_COHERENT` の条件を捨て、常に有効にする。 |
| byte ごとの最若選択の forward 木 | `heliodor_core.veryl:7991-8127` (`pick_youngest_fwd` は 8053)、SB 側は 10042-10260 | VA と PA の 2 つの網を、PA キーの 1 つの網に置き換える。 |
| SB の write-combining | `heliodor_core.veryl:9806-9825, 9883-9965` | 循環バッファ、PUSH_W ポートでの in-order merge。 |
| drain shadow、`sb_empty_eff` | `heliodor_core.veryl:9967-10040` (理由は 1009-1024) | 長さを `FWD_SKEW` から導き、出力を 3 つに分ける。 |
| drain ポート、urgency | `heliodor_core.veryl:9957-9965, 10715-10738` | watermark を `SB_N-1` から導く。load の issue は止めない。 |
| commit 時の replay | `heliodor_core.veryl:6303-6325, 7729-7752` | load だけに使う (D8)。 |
| ASQ (クラス、queue、drain) | `heliodor_core.veryl:1028-1090, 6390-6401, 10803-11003` | aq を除外する。pass/fail で watchdog を不要にする。オペランドは op が運ぶ。 |
| reservation、SC watch、AMO watch | `heliodor_core.veryl:8200-8361, 8363-8407, 8408-8447` | PA で正確に比較し、event で監視する。age gate は head での実行で不要になる。 |
| misaligned atomic の fault | `heliodor_core.veryl:7939-7952` | そのまま。 |
| AGU と pointer masking | `heliodor_core.veryl:7893-7920` (と `alu_wrap.veryl:219-229`) | 3 つあったコピーを pipe ごとに 1 つにする。 |
| fill の帰属 (line と dword) | `heliodor_core.veryl:11999-12014` | `fill_id` による照合に置き換える (§5.9 MP2)。 |
| load の整形 | `lsu.veryl` | 関数として移植する。 |
| MMIO store の doorbell 順序 | `heliodor_core.veryl:6369-6374, 9779-9793` | `ordering_empty` で満たす。 |

旧コアの DEAD な fallback (`LQ_REAL=0`、ROB の `sh_load_*` scan、`SQ_RETRY`、`FWD_PA`、`S15_SELF_SCAN`) は golden の挙動に含まれないので、移植しない。

### L.20 checker と発火カウンタ

- `chk_lsq` (観測専用、§5.15): LQ/SQ の各エントリの rob タグが ROB で生きていること。walk の fault 応答が、PARK(XLATE) で生きているエントリにだけ届くこと。SB への push が retire した store に限られること。HEAD クラスの要求が oldest token を持たない op から出ていないこと。`io_unit` の未完了の要求が 2 本以上にならないこと。`resource_empty` を順序の待ちに使っていないこと (`ordering_empty` の消費者一覧と照合する)。
- 発火カウンタ (`o_perf`): forward (全 byte、部分、WAIT)、store-resolve の poison、CoRR の poison (inv と evict 別)、REPLAY、park の理由別、RETRY の理由別、再 issue、SB の merge と満杯、drain の urgent、`ordering_empty` の待ち、EXCL_FAIL、watch の発火、reservation が消えた理由別 (`rsv_lost_evict` を含む)、IO の読み書き、D bit の head 更新、line 跨ぎ、AD 書き込み。どれも少なくとも 1 つの gate で 0 より大きくなければならない。ACT4 と litmus だけで発火するもの (EXCL_FAIL など) は、そのゲートを明記する。 M3 の手順 5 で、2 本の pipe の並走を数える event を足した: `sq.sta_multi` (2 本以上の pipe の STA 書き込み)、`sq.fwd_multi` (2 本以上の pipe の照会が SQ から forward した)、`sq.ret_multi` (2 個以上の store の retire)、`lq.scan_multi` (2 本以上の pipe の store-resolve scan)、`sb.push_multi` (2 line 以上の push)、`sb.merge_same` (push が同じサイクルの先行 push の行き先に入った)。どれも W4 の default で発火する。M3 の末に `MemPipePerf.ewake` (`mp.ewake`、load の pass が V で consumer を起こした、L.2) を足した (default で発火)。
- `chk_sq` bit 4 (M3): 有効な push ポートが、退出するエントリの line 数の先頭 prefix になっていない。
- directed test (自己検査型、golden とは比べない): 特殊アクセスの順序 (L.10 の表の各行)、IO 群 (claim の読み出し回数、wrong path の claim、UART の THR/RBR の同じ offset、misaligned IO の fault。検証計画 §8)。aq 付きの queued atomic の litmus 形 (H1)。page を跨ぐ misaligned store の fault。

---

## §M dcache/MMU の CPU 側・TLB・PTW・PMP/PMA

本章は、メモリポートの CPU 側 (§5.9 の型を実装する側)、翻訳 (`tlb`, `ptw`)、保護 (`pmp_check`, PMA の評価点) を定める。要求者側 (`mem_pipe`, `lq`, `sq`, `sb`, `atomic_unit`, `io_unit`, `mem_port_arb`) は §L、icache の CPU ポートと `ifu` は §F、L2 以下と SoC は §S が扱う。§5.9-§5.11 の契約は再掲せず、その実装と、契約が §M に委ねた決定だけを書く。旧コアの行番号は `b0f4668` のもの。

前半 (M.1-M.6) は dcache の CPU 側と L1/L2 の境界、後半 (M.7-M.12) は MMU、M.13 は両者に共通の検査である (§M が防ぐバグ類は付録 §M)。

### M.1 マイルストーンごとの範囲

| 項目 | M1b | M2 | M3 | M4 | M5 |
|---|---|---|---|---|---|
| dcache CPU 側 | `dcache_port_adapter` (論理 `MEM_W` ポート、物理 1 経路) | 同左 | 2 ポートに再構築 (bank 化、ポートごとの tag lookup、`fill_id = {index, 世代}` の MSHR file の構造、`MSHR_N=1`)。N=1 のゲート (M.6)。M3 の手順 4 で実装 (`src/core/mem/dcache*.veryl`、`DC_NB` は W2 2 / W4 4)。adapter と旧 `src/cache/dcache.veryl` は削除した | 【M4 で決定】`MSHR_N = 2` (§M.6.4)。`N_FILL` を増やすのは新コアの N=4 boot でゲートした後に限る | VU の要素アクセス (§V) |
| 再利用 dcache への変更 | 追加 export E1/E3/E5 (M.2.2) | 同左 | `src/v14/v14_dcache` を凍結して本体を改造 (§4.4)。凍結後も V14 の dhrystone/coremark はビット一致 | | |
| `tlb` | (無し。Bare の翻訳を `mem_pipe`/`ifu` の m1/f1 で行う) | V=0、`LOOKUP_PORTS=MEM_W`、`ENTRIES` = `DTLB_N`/`ITLB_N` | DTLB 2 lookup ポートの実働 (手順 4、event `dtlb.lk2`)、`ENTRIES` と ptw キュー深さの sweep | | V=1 エントリ |
| `ptw` (D, I) | (無し) | V=0 Sv39 (Svade、Svnapot、Svpbmt、PTE の PMP/PMA)、Svadu (A/D は STORE_WT) | | A/D を owned RMW に (M4 で済み) | 二段翻訳 |
| PMP/PMA | ポートごとに評価 | PMP 端点検査の要否 (M.10) | | | guest PBMT |
| 主なゲート | rv64ui trace (Bare, U-mode) | `tb/test_mmu.veryl` を載せ替えた unit test、arch (rv64si を含む)、ACT4 の Sv 系、5.15 N=1 lockstep | 両構成の N=1 の梯子 (M.6.1。新コアの SMP は M4 から) | litmus N=2/N=4、新コアの N=2/N=4 boot | hvlinux |

【決定】`tlb` と `ptw` は M2 で最終形の module として入れる。M1b の `mem_pipe` と `ifu` は Bare の翻訳 (PA = VA、`pma_check`、`pmp_check`) だけを持つ。理由: rv64ui は Bare の U-mode で走るので、M1b のゲートは `tlb`/`ptw` を動かさない (§2.5 の M1 分割)。§L の状態機械を作り直さずに済むのは、翻訳待ちの状態 (PARK(XLATE)、`XlateReq`/`XlateResp`/`PtwEvent` の型、§5.10 X2 の同サイクル規則) を本書が最初から定めているからで、M2 で足すのは遷移と module であり状態の形ではない。

### M.2 `dcache_port_adapter` (M1-M2)

#### M.2.1 構造

- 再利用 dcache の主ポート (`i_addr`/`i_ren` と修飾入力) と Stage-A 折り返し (`i_addr_r`/`i_ren_r`/`i_ren_folded`) を駆動するのは adapter だけである。drain ポート (`i_saddr`/`i_swen`/`i_swdata`/`i_swstrb`/`i_sdrain_urgent` → `o_sdrain_ack`) は `sb` が直接駆動し、adapter は触らない (MP7)。第 2 hit ポート (`i_addr2`) と hi-dword 系 (`i_wstrb_hi`、misaligned 書き込み) は 0 に固定する (MP5)。
- `dcache` は core top で adapter の兄弟として instantiate する。M1b の adapter が駆動するのは主ポートの `i_addr`/`i_ren`/`i_ren_folded` と折り返しの `i_addr_r`/`i_ren_r` だけで、主ポートの他の入力 (nf 群が使う `i_wen` 系、`i_amo_read`、`i_uncached` など) は M2 まで core top が 0 に固定する。adapter が受ける SoC の inv/inv2 と dcache の evict1/evict2 は、同じ信号を `lq` の `i_coh_*` (CoRR scan、§L.6) にも配る。
- 物理経路は 1 本で、位置が 2 つある。A 位置は、受理したサイクルに Stage A を提示する要求で、1 サイクルだけ存在する。B 位置 (`slot`) は、主ポートを駆動している要求である。`slot` は M1 の 1 エントリ MSHR を兼ねる (§5.9)。1 サイクルに物理経路へ入る要求は 1 つだけ。
- 論理ポートは `MEM_W` 本で、`o_ready[p]` は登録済みの定数 1 とする。物理経路に入れなかった要求には、理由を問わず RETRY(BANK_CONFLICT) を返す。1 bank の adapter では、経路が塞がっていることが bank 衝突に当たる (§3.2)。

```veryl
module dcache_port_adapter::<CFG: core_cfg> (
    i_kill         : input  Kill,
    i_req_valid    : input  logic   [CFG::MEM_W], i_req: input MemReq [CFG::MEM_W],
    o_req_ready    : output logic   [CFG::MEM_W],   // registered constant 1
    o_resp         : output MemResp [CFG::MEM_W],   // registered, RESP_LAT cycles after accept
    o_evt          : output MemEvent,               // registered, one per cycle
    i_p0_resv_next : input  logic,                  // mem_port_arb: port 0 reserved for a non-pipe client next cycle
    // to the reused dcache: main port + Stage-A fold + qualifiers; E1/E3/E5 and fill outputs back
);
```

- 要求クラスは主ポートの使い方で 2 群に分かれる。

| 群 | クラス | 主ポートの使い方 | 判定サイクル |
|---|---|---|---|
| fold 群 | LOAD (1 line 内の 1-2 dword)、PTW_READ | A で `i_addr_r`/`i_ren_r`、A+1 で `i_addr`/`i_ren`/`i_ren_folded=1` | V = A+1 |
| nf 群 | LOAD_EXCL | A で `i_addr`/`i_ren`/`i_amo_read` (2 dword は `i_load_next`) | V = A+1 (nf の登録読み) |
| nf 群 | STORE_EXCL | A で `i_wen`/`i_wen_excl` (2 dword は `i_wen_excl_q` と `i_wdata_hi`) | A |
| nf 群 | STORE_WT | A から `i_wen`/`i_wstrb`/`i_wdata` | 書き込みが fire したサイクル |
| nf 群 | UNC_READ | A から `i_addr`/`i_ren`/`i_uncached` | grant のサイクル |
| (下記) | CMO (`io_unit` の自 line clean だけ) | 下記 | A |

- 【決定】nf 群は、受理サイクルに B 位置が空いているときだけ物理経路に入れる。A-1 に受理した fold 群の要求が A で `i_addr` を使うからである。nf 群の要求者はすべて port 0 の非 pipe client (`atomic_unit`, `io_unit`, A/D 書き込み) で、`mem_port_arb` が 1 サイクル前に port 0 を予約する (MP3)。adapter はこの予約を `i_p0_resv_next` として受ける。これは nf 群の要求が受理されるサイクル A (slot token が m2 に達するサイクル) の 1 サイクル前 (A-1) に立つ登録済みの信号で、`mem_port_arb` の決定を token と一緒に運んで作る (§5.9 MP3)。adapter は A-1 に全論理ポートの fold 群を RETRY(BANK_CONFLICT) にして、A に B 位置を空ける。これで nf 群の待ちは「保持中の slot の解放」だけで有界になる。fold 群を 1 つ捨てるが、nf 群は稀である。
- 【決定】2 dword の LOAD も fold 群に入れ、上位 dword は新しい export E5 から取る。理由: nf 群にすると B 位置の空きを要し、hit が毎サイクル続く間 misaligned load が RETRY を受け続けて飢餓しうる。旧コアの ma_data の事故は、lo を登録済み line から、hi を live 読みから取った混在が原因だった。両方を同じ登録済み line から取れば起きない。
- 【決定】cbo.clean/flush/inval の命令は dcache に要求を出さない (§5.5、§5.9)。翻訳と権限検査だけを行い、retire は no-op である。理由: プラットフォーム上の全エージェントが coherent であり (DMA 無し、L2 は inclusive)、旧コアも PMP 検査だけの NOP として扱っている (`heliodor_core.veryl:8797`)。cbo.zero は `sb` の全 line store である (§L)。
- CMO クラスの要求者は `io_unit` だけで、uncached な DRAM アクセスの前に自 hart の line を clean する (§5.11 の U28、§L L.13)。U28 で clean が要ると判定したので、adapter は `CMO` を B 位置に保持し、再利用 dcache に追加した local clean で line を書き戻して落とし終えてから離す (再利用 dcache への入力追加。v14 は 0 に固定。規則の詳細は §L.13 の【決定】)。

#### M.2.2 再利用 dcache への追加 export

いずれも既存の内部信号を出力ポートに出すだけで、v14 コアは未接続にする。受入条件は §4.4 のビット一致。

| ID | 出力 | 中身 (既存信号) | 用途 |
|---|---|---|---|
| E1 | `o_fill_start`, `o_fill_start_line`, `o_fill_start_off`, `o_fill_start_rfo` | `fill_start_fire` (`dcache.veryl:1137`) と、そのサイクルにエントリへ latch される `{f_tag, f_index}`, `f_offset`, `f_rfo` | FILL_START、`fill_id` の採番、slot の解放判定 |
| E1 | `o_fill_busy`, `o_fill_line`, `o_fill_off` | `state` が FILL か DONE、`m_tag_q`/`m_index_q`/`m_off_q` | attach と FILL_BUSY の判定、FILL_CRIT/DONE/ABORT の line |
| E3 | `o_stall_terms` (struct `dcache_pkg::StallTerms`。`dcache.veryl` の中に置くパッケージ) | `o_stall` の項を分解したもの (`:3304-3305`): `dhit_miss`, `nf_gap_stall`, `nf_reg_stall`, `miss`, `dhit_c3_squash`, `dhit_cap_pre_q`, `inv_hits_active \|\| inv2_hits_active`, `write_wait_grant`, `write_during_fill`, `write_wait_local`, `uncached_active && !i_memr_grant`。加えて実際の発火信号 `wenl_fires` (`:1597`) と `wen_fires` | 判定表 (M.2.3) |
| E5 | `o_dhit_used`, `o_dhit_rdata_next` | `dhit_use` (`:1277`) と、折り返し読みの登録済み line (`dhit_way` の way) の dword `dhit_off_q + 1` | 1 line 内 2 dword の fold LOAD |

- store-RFO を含む全 fill を E1 で見るので、旧コアの `fill_busy_q` の盲点 (RFO fill が見えず、boot の 8.7 % を誤ラベルした) は起きない。`o_miss_valid` と `o_miss_offset` は使わない。fill の帰属は E1 の latch 値だけで決め、ポートを誰が駆動しているかは見ない。
- 排他書き込みの FAIL は E3 の `write_wait_local` で判定し、adapter が要求を取り下げる。dcache に fail 出力を足す必要は無い。

#### M.2.3 判定表

fold 群と LOAD_EXCL は、判定サイクル V に次の行を上から評価する。応答は V の値を登録して A+2 に出す (`RESP_LAT=2`)。

| 行 | 条件 (V の値) | 応答 | slot |
|---|---|---|---|
| 1 | `MemTag.rob` が有効で `killed()` が真 (M.2.6) | RETRY(PREEMPTED) | 解放 |
| 2 | E3 の inv 競合、`dhit_c3_squash`、`dhit_cap_pre_q`、または受理サイクル A に同じ line の inv/inv2/evict1/evict2 が来ていた | RETRY(INV_RACE) | 解放 |
| 3 | `!o_stall && o_data_valid` (2 dword の要求はさらに `o_dhit_used`) | HIT (`o_rdata`。2 dword なら E5 を上位に) | 解放 |
| 4 | `o_fill_busy`、`o_fill_line` = slot の line、1 dword の要求で `o_fill_off` = slot の dword、`o_fill_data_ready` | HIT (`o_fill_rdata`) | 解放 |
| 5 | `o_fill_busy`、`o_fill_line` = slot の line | MISS(`fill_id_q`) (attach) | LOAD_EXCL は保持、他は解放 |
| 6 | `o_fill_busy` (別の line) | RETRY(FILL_BUSY) | 解放 |
| 7/8 | 上のいずれでもない (過渡的な stall の項 `dhit_miss`/`nf_gap_stall`/`nf_reg_stall`、または `miss`) | MISS(`gen_q`) | 保持 (HOLD, M.2.4)。V に fill が始まれば保持しない。fill を伴わずに hit で終わったら空の世代の FILL_ABORT を出す |

- 【決定】(M1b) 行 7 と行 8 は区別せず 1 行として扱う。理由: V で見える `miss` は slot 自身の miss ではありえない (`miss_q` は折り返し読みの miss の 1 サイクル後に立つ、M.2.4) ので、V では両者の処置が同じになる。slot 自身の miss (HOLD 中の `nf_gap_stall`) を見た後に fill なしの hit で終わったら checker が flag を立てる (M.2.5)。
- 行 2 の A の項は §L.6 の不変条件 (m2 の snapshot と同じサイクルに届いた inv/evict は adapter が RETRY(INV_RACE) で返す) の実装である。adapter は A の比較結果を slot に latch し、V で使う。
- 行 4 は、旧コアの MSHR owner が使っていた critical-word 早期完了 (`o_fill_data_ready`/`o_fill_rdata`, `dcache.veryl:2908-2917, 2990`) であり、新しい組み合わせではない。これにより、FILL_CRIT を受けた要求者の再 issue (MP2) が fill の途中で完了する。中断が早期完了の後に来ることは正当な順序である。
- hit-under-fill (FILL 中の別 set への hit を `o_hit_safe` で返すこと) は M1-M2 ではしない。理由: 出荷形の LSR は `!o_stall` でしか完了しておらず、`o_hit_safe` を使う折り返し hit はどのゲートも通っていない組み合わせである。M3 の再構築で既定の経路にする (M.6.5)。
- 書き込みと uncached の判定:

| クラス | 条件 | 応答と処置 |
|---|---|---|
| STORE_EXCL | A で `wenl_fires` | EXCL_PASS。merge は A の edge で入る (MP6) |
| STORE_EXCL | A で `write_wait_local` | EXCL_FAIL。A+1 で `i_wen` を落とす |
| STORE_EXCL | A で配列が空いていない (上の 2 つはどちらも `m_arr_free` を要するので、3 行で排他かつ網羅) | RETRY(BANK_CONFLICT) (M2 で FILL_BUSY から変更、下の【決定】) |
| STORE_WT | 常に | PENDING(id)。`wen_fires` のサイクルに slot を解放して WT_DONE(id) |
| UNC_READ | 常に | PENDING(id)。`i_memr_grant` のサイクルに `o_rdata` を捕捉し、次のサイクルに `i_ren` を落として UNC_DONE(id, data)。デバイスの読み出しは 1 回だけ起こる |

- 【決定】(M2) 配列が空いていないために受けられない STORE_EXCL は RETRY(BANK_CONFLICT) で返し、要求者は即座に再提示する。理由: STORE_EXCL は A で判定し A+2 に応答するので、その間に fill が終わりうる。FILL_BUSY で返すと、要求者 (`atomic_unit`) は既に過ぎた fill の終わりの DONE/ABORT を待ち続ける (Linux の spinlock で hang した)。
- adapter が `i_wen` を出している間は `sb` の drain がすべて止まる (`store_can_drain` は `!i_wen` を要する, `dcache.veryl:1414`)。`i_wen` を出すのは STORE_EXCL の A と STORE_WT の保持中だけで、どちらも有界である。
- 再利用 dcache は、UNC_READ と drain RFO の間で read channel の grant を調停しない。§5.14 により UNC_READ は `sb.ordering_empty` の下でしか出ないので、両者は重ならない。checker が「UNC_READ の保持中に `o_fill_start`」を検査する。

#### M.2.4 HOLD の終わり方

【決定】過渡的な場合 (行 7) も MISS で保持する。保持した slot が fill を伴わずに hit で終わったときは、adapter が `gen_q` を 1 つ進めてその世代の `FILL_ABORT` を出し (空の世代)、park した要求者を再 issue させる。理由: `dhit_miss` は折り返し経路での本物の miss の最初のサイクルでもあり (`dcache.veryl:1278-1286`。`miss_q` は 1 サイクル遅れて立つ)、ここで RETRY すると再 issue のたびに同じ項に当たって fill に到達しない。

行 7/8 の slot は、V+1 からは非折り返し (`i_ren_folded=0`) で同じ要求を毎サイクル提示し続け、次のいずれかで終わる (上が優先)。この表は V 自身でも評価する。V に別の line の fill が始まると、約束した `gen_q` はその fill に使われるからである。

| 事象 | 処置 | 要求者への通知 |
|---|---|---|
| `o_fill_start` で start line = slot の line | 自分の fill (または同じ line の RFO fill)。LOAD_EXCL 以外は解放 | 約束した `gen_q` を id とする FILL_START/CRIT/DONE/ABORT |
| `o_fill_start` で別の line | 黙って解放 | 約束した `gen_q` はその fill の id になるので、その DONE/ABORT で再 issue する |
| 要求が `killed()` で選ばれた (M.2.6) | 黙って解放 | 無し (要求者は死んでいる) |

- 【決定】LOAD_EXCL の slot は、自分の fill の DONE (または ABORT) まで `i_amo_read` 付きで保持する。理由: RFO fill 完了時の ownership pin は `pin_arm_fill = DONE && fill_rfo && i_amo_read` (`dcache.veryl:1602`) なので、DONE に AMO 読みが提示されていなければ張られない。pin が無いと、DONE から `atomic_unit` の再 issue までの間に remote recall が line を奪い、競合する atomic が livelock しうる (`:1297-1302` と同じ事故類)。`atomic_unit` は、FILL_DONE から pin の窓 (64 サイクル) 以内に LOAD_EXCL を再 issue する義務を負う。
- 不変条件 (所有者 adapter、checker で検査): 要求者が生きている MISS(g) と PENDING(g) には、ちょうど 1 つの終端イベント (FILL_DONE/FILL_ABORT、または UNC_DONE/WT_DONE) が有界時間内に続く。

例 (単一の論理ポート。R1 と R2 は同じ set の別 line、R0 は hit):

| サイクル | A 位置 (`i_addr_r`) | B 位置 (`i_addr`) | dcache | adapter の判定 | 出力 |
|---|---|---|---|---|---|
| t | R0 | | | | |
| t+1 | R1 | R0 (`i_ren_folded`) | R0 hit | R0: 行 3、解放。同じサイクルに R1 を A に入れる (back-to-back) | |
| t+2 | (R2 は経路に入れない) | R1 | `miss` | R1: 行 7/8、MISS(`gen_q`=g)、HOLD。R2 は RETRY(BANK_CONFLICT) | R0 HIT |
| t+3 | | R1 (非折り返し) | `o_fill_start`、line = R1 | R1: 自分の fill なので解放 | R1 MISS(g) |
| t+4 | | | FILL | | FILL_START(g)、R2 RETRY(BANK_CONFLICT) |
| t+5 | R2 (再 issue) | | FILL | | |
| t+6 | | R2 | FILL | R2: 行 6 | |
| t+7 | | | FILL | | R2 RETRY(FILL_BUSY) |
| DONE の次 | | | | | FILL_DONE(g): R1 と R2 が再 issue |

#### M.2.5 `fill_id` と MemEvent

- `gen_q` (adapter が持つ `FillId`、`FILL_ID_W = 4` bit) は、`o_fill_start` のサイクルと、HOLD (行 7/8) の slot が fill を伴わずに hit で終わったサイクル (空の世代、`FILL_ABORT` を出す) にだけ 1 つ進む。fill の開始時に `fill_id_q := gen_q` を latch する。
- MISS(g) は「次に開始する fill の id」を約束するだけで、その fill が自分の line である必要はない。別の line なら再 issue が 1 回増えるだけである。HOLD 中の slot の本物の miss は dcache の fill FSM を起動するので、次の fill の開始は有界時間内に必ず来る。HOLD 中の slot が自分の miss (`nf_gap_stall`) を見た後に「fill なしの hit」で終わったら、checker (`chk_mem_port`) が flag を立てる。
- PENDING の id は FILL 系とは別の空間として扱い、要求者はイベント種別で区別する (`io_unit` と A/D 書き込みの client は UNC_DONE/WT_DONE だけを見る)。adapter では PENDING は同時に高々 1 つなので、値は `gen_q` をそのまま使い、進めない。

| EvKind | 発生条件 | fill_id | line / crit / data |
|---|---|---|---|
| FILL_START | `o_fill_start` (RFO と持ち主の無い fill を含む全 fill) | `gen_q` | E1 の start 値 |
| FILL_CRIT | `o_fill_data_ready` の立ち上がり | `fill_id_q` | `o_fill_line`, `o_fill_off`, `o_fill_rdata` |
| FILL_DONE | `o_fill_complete` | `fill_id_q` | `o_fill_line` |
| FILL_ABORT | `o_fill_aborted` | `fill_id_q` | `o_fill_line` |
| UNC_DONE | UNC_READ の grant | PENDING の id | data = `o_rdata` |
| WT_DONE | STORE_WT の書き込みが fire | PENDING の id | |

- 【決定】MemEvent は、それを生む dcache の状態から 1 サイクル登録して出す。応答も判定サイクルから登録して出すので、判定に関わるイベントが応答より前に出ることはない。要求者は、応答と同じサイクルに来たイベントを「その応答の後に起きたもの」として扱う (要求者の義務。§L)。理由: DONE のサイクルに attach や FILL_BUSY と判定された要求が、その DONE を取りこぼして永久に待つことを防ぐ。
- MemEvent は 1 サイクルに 1 つである。dcache 起源の FILL_* は互いに同じサイクルに起きない。WT_DONE だけは FILL_START と同じサイクルに起きうる (read channel と write channel は独立) ので、1 エントリの skid に入れ、dcache 起源のイベントが無い最初のサイクルに出す。

#### M.2.6 kill、論理ポートの調停、公表定数

- `i_kill: Kill` を持つ (§5.15)。kill は `MemTag.rob` が有効な要求に `killed(kill, tag.rob)` で適用する (§5.9)。LQ 用の別 helper は持たない。PTW_READ と AD の要求は walker 自身の要求として `rob` を無効にして出すので取り消されない (walk は owner が死んでも続く、X2)。ATOMIC と IO の要求は started latch を立てた op のものであり、§5.13.1 IR4 によりその op は自分の retire か trap 以外の kill に選ばれないので、adapter がそれらを取り消すことは無い (選ばれたら checker が flag を立てる)。
- 取り消せるのは fill の開始前だけである (§5.9)。fill 開始後も保持する slot は LOAD_EXCL だけで、これは kill されない。
- `MEM_W=2`: 両方の論理ポートが同じサイクルに有効なら、1 本だけが物理経路に入る。`mem_port_arb` が port 0 に非 pipe client の予約 (登録済み) を出していれば port 0 が勝つ。そうでなければ `MemTag.rob` が `older()` で古い方が勝つ (port ≥1 には LOAD しか来ないので、比べる両方が有効な RobTag を持つ)。負けた側は、port 0 であっても RETRY(BANK_CONFLICT) を受ける。【決定】age で決め、toggle は使わない。理由: 最古の load が衝突に負けないことが、再 issue を特定の pipe に回さずに前進を保証する論拠になる (§L.7)。
- 公表定数 (`fu_pkg` に置く。§5.3 R6 の「経路のレイテンシ定数」):

| 定数 | 値 | 定義 |
|---|---|---|
| `RESP_LAT` | 2 | 受理サイクル A から応答まで。【決定】(M1b、U8) A で `i_addr_r` を提示し、V = A+1 で `i_addr`/`i_ren` を折り返し (`i_ren_folded`) で提示して判定し、判定を登録して A+2 に出す。応答は登録済みで、要求者へ組合せ経路は戻らない (MP1)。 |
| `SNAP_OFS` | 0 | A から data array の snapshot (登録読み) までの距離。HIT のデータは常に A の edge で登録された line から来る。`sb` の drain shadow の長さ (MP7) は、これと `mem_pipe` の forward 判定段から導く。 |

- shadow が要る具体例: 全 line の write-through drain は local merge をせず、ack の edge で自分の S コピーを落とす。A で登録された古い S line は Stage B で HIT になり、`dhit_c3_squash` は inv ポートしか見ない (`dcache.veryl:2534`)。この load は SB の shadow からの forward でしか正しい値を得られない。
- 発火イベント (`o_perf`): RETRY の理由別、空の世代の FILL_ABORT、HOLD への入り、attach、行 4 の早期完了、fold 群の back-to-back 受理 (A と V の重なり)、nf 群の BANK_CONFLICT。

### M.3 一貫性、presence、invalidate のポート

| ポート | 出所 | 消費者 | 契約 |
|---|---|---|---|
| `i_inv_valid/addr`, `i_inv2_*` | mem_ctrl (§S) | dcache (同じサイクルに適用。fill の abort と、完了サイクルへの畳み込みを含む)、`lq` (CoRR の line scan)、`atomic_unit` (reservation と SC/AMO watch) | 3 者に同じサイクルで届く。gate しない。 |
| `o_evict1_*`, `o_evict2_*` | dcache (fill victim、probe、全 line WT drain による自 S コピーの廃棄、flush capture) | `lq`, `atomic_unit` | 旧コアの `SMP_COHERENT` による gate は廃止し、常に配線する。 |
| `i_chk_addr`→`o_chk_present`、`chk2`、`chk3` | 再利用 dcache (M2 まで) | `atomic_unit` (reservation、SC watch、AMO watch) | 登録済み状態だけを反映する。消費者は必ず、同じサイクルの inv/inv2/evict との line 比較と組にする。3 本の割り当ては §L。M3 の再構築版はこのポートを持たない。`atomic_unit` は reservation と watch を inv/inv2/evict の event だけで保つ (M.6.2)。 |
| `i_probe_*` → `o_probe_ack` | mem_ctrl | dcache 内部だけ | pin による defer は 64 サイクル以内。 |
| `i_flush_req` | なし | | 0 に固定。COHERENT_IFETCH=0 の構成は D3 により存在しない。 |

- precise invalidation の下では、L1 を去った line への remote 書き込みはこの hart にパルスを生まない。CoRR と LR/SC の健全性は、退出時 (evict) の poison と、すべての load 経路が同じサイクルの inv を見ることに依存する。adapter では判定表の行 2 がこれを担い、M3 ではポートごとの再検証 (M.6.2) が担う。
- D3 で SoC を 1 つにするので、N=1 でも invalidate が配線される。旧 N=1 SoC は abort-invalidate を捨てていたが、それが安全だったのは「dcache が自分の fill 中に書かない」(`m_arr_free`) からにすぎない。M3 の beat 単位 drain (M.6.6) はこの前提を崩すので、配線の統一はその前提条件である。

### M.4 L1↔L2 / mem_ctrl インタフェース

【決定】L1↔L2 のインタフェースは bit 単位で変えない。対象は D read slot (`o_memr_req/addr/ren/rfo`, `i_memr_grant`, `i_mem_rdata`, `i_fill_excl`)、write channel (`o_memw_*`, `o_memw_wb`)、probe/ack、inv/inv2。理由: N 本の CPU 側ポートは L1 内部の事情であり、mem_ctrl/l2cache/memory_bus を触らずに済む。

- 【決定】D read slot の束は `[N_FILL]` の配列として宣言し、`N_FILL=1` だけを支援する (§3.2, §3.4)。SoC の slot 数は `SPH = N_FILL + 1` (D と I)。
- L1 側の義務 (M1-M2 は再利用 dcache が、M3 以降は再構築した CPU 側が守る):
  - grant は fill の開始と同じサイクルである。開始できない間 (WB buffer に dirty victim、または取りに行く line そのものがある間) は要求を出さない。
  - accept まで要求を保持し続ける。mem_ctrl の 64 サイクル aging (3da1aa2) は、要求が落ちると年齢をリセットする。
  - STREAM の 8 beat では毎サイクル slot の line を提示する。dword は自由に選べる。beat の受理を自分の要求で gate しない (STREAM は `i_hreq` に依存しない、9d9f013)。
  - write channel の属性は要求と同じサイクルに有効にする。posted な write-through は、S を含む自分のコピーを更新する。全 line の write-through drain は自分の S コピーを落とす。
  - probe には WB か ack で答える。defer してよいのは pin の 64 サイクルだけである。
  - uncached 読みは exact-address の 1 beat で、デバイスの read enable は grant のサイクルに 1 回だけ立つ。
  - misaligned の hi-dword バイパス (`o_dmem_wdata_hi`/`o_dmem_wstrb_hi`) は使わない (MP5)。再利用モジュールの該当入力は 0 に固定する。
- `SPH > 2` (`N_FILL ≥ 2`) に必要なもの。M4 で `MSHR_N = 2` にしたが `N_FILL` は 1 のままなので (§M.6.4)、以下は不要のままで範囲外 (§2.6)。上げるときは N=4 boot を入口ゲートとする (§2.5、§3.4)。§5.11 の SB drain の watermark の根拠も `N_FILL = 1` に基づくので変わらない:
  - mem_ctrl の `o_inst_hart = h as 3` (`mem_ctrl.veryl:1067`) を `h % N_HARTS` に直す。N=1/2/4 でも、番号 `h ≥ N_HARTS` の slot が install すると sharer mask が壊れる。
  - slot の割り当てを (N_HARTS, N_FILL) から生成する (slot-major、D 系を先に)。`inst_sel_h`/`lkc_nin` の `logic<4>` (N_SLOTS ≤ 16) を導出幅にする。lookup と install の選択にも aging を入れる。
  - L1 に、MSHR エントリごとの line buffer を置く。STREAM は back-pressure できず、複数の slot が同じサイクルに流し込むからである。mem_ctrl は同じ line の accept を直列化するので、secondary-miss merge も L1 で行う。
  - store 側の MLP は、`sb` が head 以外の line を提示しない限り増えない。旧コアの測定では、fill 中に別の line を待つ母集団 (load と drain の合計) は boot の 1.26 % で、これが `N_FILL` を増やす利得の上限である。

### M.5 I 側: icache、I read slot、I-PTW

- I read slot (§4.5) の使い手は、M1b の設計では 3 つあった: icache の line fill、I-PTW の PTE 読み、非 cacheable な fetch の 1 beat 読み。M2 で I-PTW を memory port 0 に移した (下の【決定】) ので、M2 からの使い手は icache の 2 つだけである。【決定】この共有を新モジュール `islot_arb` に置く。理由: 旧コアではこの調停 (`ic_owns`/`is_ptw_q`/`iptw_addr_q`, `heliodor_core.veryl:12215-12312`) が core top に直書きされており、§2.2 M2 (top は配線のみ) に反する。
- `islot_arb` の規則:
  - 優先順位は I-PTW > icache fill > 非 cacheable fetch。fetch は in-order で、翻訳が済まなければ fill も始まらないので、固定優先でも飢餓しない (待ちの上限は walk 1 本分)。
  - accept から 8 beat の終わりまで所有者を latch する。所有者の要求が途中で落ちても (redirect)、beat は所有者に流し続ける。
  - I-PTW の読みは、要求時に PTE アドレスを latch し、8 beat の間それを提示し続ける。旧コアでは、読みの途中の redirect が offset を書き換えて PTE を壊した。【決定】(M1b) line の 8 beat は critical dword から順に流す (beat k は dword `(addr[5:3] + k) mod 8`)。PTE は要求した dword なので beat 0 に来る。理由: icache の fill と PTE 読みを同じ line 取引で扱え、PTE 読みは最初の beat で値が揃う。
  - client の番号は 0 = I-PTW (M2 まで要求を 0 に固定)、1 = icache の fill、2 = 非 cacheable fetch の 1 beat 読みで、番号の小さい方が優先する。M2 からは `N_CL = 2` で、0 = icache の fill、1 = 非 cacheable fetch である。I-PTW に関する上の規則 (優先順位と PTE アドレスの latch) は `islot_arb` には残らない。
  - 非 cacheable fetch は、要求者の属性 (`pma.cacheable=0`) で single-beat 要求として出す。SoC が要求者の属性で legacy grant に回すこと (PM7) が前提で、これは M1a で入れる §S.4 の変更である (SoC は今 I slot を DRAM 固定にしている、`heliodor_soc_smp.veryl:447`)。
  - I-PTW と icache の読みは `i_iread=1` (計数しない coherent 読み、owned なら recall) を使う。自 hart の L1 にある dirty line も recall で見える。SB の中の store は見えないが、sfence は drain を待つ (§5.5) ので問題ない。
  - 【決定】(M1b、cold-reader gate) `i_iread` は client ごとの静的な属性 (その client の読みは命令の読み) であり、`o_slot_iread` は提示中か slot を所有中の client の `i_iread` である。mem_ctrl はこれを line の accept と一緒に latch し、最新の line を返すが sharer として記録せず L2 にも install しない。single beat (`o_slot_dram = 0`) は uncached で、mem_ctrl はこの bit を無視する。理由: 旧版の「`o_slot_iread` は line 取引の印」は PTE 読みも命令の読みとして扱うことになり、意味が client の属性と食い違っていた。M2 の 2 つの client はどちらも `i_iread=1` である。
- I-PTW の A ビット書き込みは、旧コアの drain ポート借用をやめ、`mem_port_arb` の port 0 に client=AD、STORE_WT として出す (M.8.4)。
- 【決定】(M2 統合) I-PTW の PTE 読みは、D-PTW と同じく memory port 0 の非 pipe client (`NP_PTW_I`、§L.14) として出し、`islot_arb` には出さない。§5.9 の能力表の PTW_READ と `islot_arb` の client はこれに合わせて改めた。理由: M2 準備で作った `ptw` は D と I で同じ port 0 形の client (`MemReq`/`MemResp`/`MemEvent`、PTW_READ) を持つので、I read slot の要求に変換する adapter が要らない。PTE の読みが自 hart の dcache を通るので、自 hart の L1D の dirty な PTE とも coherent になる。代わりに I-PTW の読みが port 0 の slot を使う (U27 の port 0 のクラス別占有の測定に PTW_I も含める)。

### M.6 M3: dcache CPU 側の再構築

#### M.6.1 順序とゲート

【決定】dcache の作業を次の順に行う。新コアの SMP は M4 から存在するので (§2.5)、M3 の作業はすべて N=1 のゲートで検査する。
1. (M3) cfg_w4 (adapter の 2 論理ポートは M1b から、`tlb` の 2 lookup ポートは M2 から elaborate 済み) で、adapter の上のまま両構成の N=1 の梯子を通す。
2. (M3) 旧コアのブランチで N2.2a の livelock の原因を確かめる。候補は、ALLOC→FILL の launch でエントリの line と live ポート由来の `o_miss_offset` が組になること (`dcache.veryl:2898-2907`) である。`MSHR_ALLOC=1` 単独と、それに `o_miss_offset` をエントリ由来に直したものを、それぞれ旧コアの N=4 boot で判定する (hart 0 の retire stream を健全なトレースと diff)。結果は master に残さない。旧コアの N=4 boot は M3 でも回せるので、この手順は新コアの SMP を待たない。結果 (M3): 候補のとおりだった。`MSHR_ALLOC=1` 単独は N=4 boot で誤った値の後に spin し、offset をエントリ由来に直すと 24.01M サイクルで通った (詳細は M.6.4)。
3. (M3) CPU 側を 2 ポートに再構築する: data の bank 化 (M.6.3)、ポートごとの tag lookup (M.6.2)、`fill_id = {index, 世代}` を持つ MSHR file の構造 (M.6.4)。支援する `MSHR_N`/`N_FILL` は 1 のままとし、N=1 のゲート (両構成の梯子、N=1 boot) で検査する。DTLB の 2 lookup ポートもここで実働させる。
4. (M4) 新コアの N=2/N=4 boot を通す。N=4 boot の扱い (D7) は M3 で決め、M4 から適用する。
5. (M4) 新コアの N=4 boot ができた後に限り、`MSHR_N` (と、必要なら `N_FILL`) を 1 より大きくする。そのコミットはすべて新コアの N=4 boot をゲートとする。

理由: 非ブロッキングのポートでは、grant をまだ得ていない miss を保持できるのはエントリだけである。accept aging は要求が保持され続けることを要件とするので、grant 前の確保 (N2.2a の ALLOC と同じ形) は避けられない。N2.2a はこの形で N=1 のビット一致を保ったまま N=4 boot を livelock させ、18 コミットの間露見しなかった (95753c8)。したがって、grant 前の確保が複数エントリで並走しうる構成 (`MSHR_N > 1`) は、N=4 boot が回せるようになるまで出荷しない。`MSHR_N=1` の構造は旧コアの出荷形と同じ並走しか作らないので、N=1 のゲートで足りる。

- 再構築は §4.4 の「追加では済まない変更」に当たる。着手時に `src/v14/v14_dcache` を凍結する。作り直す CPU 側 (ポート、bank の調停、MSHR file) は §2.1 P5a の新規モジュールとして書き、新規モジュールの規則 (knob 0 個、ヘッダ、600 行の目安、cold-reader gate) をすべて適用する。再利用する内部 (fill FSM、tag/data 配列、coherence) は子として残し、P5 で免除する。

#### M.6.2 ポートと tag

- 要求ポートは `MEM_W` 本で、能力は §5.9 の表に従う (port ≥1 は LOAD だけ)。`RESP_LAT=2` と `SNAP_OFS=0` を保つ。
- (M3、U26) ポートごとに `o_vhit[p]` を出す。V 段 (受理の次のサイクル) で、そのサイクルに `o_resp[p]` へ登録する応答が HIT であることを表す (`s1_v[p] && v_resp[p].kind == HIT`)。登録する値そのものなので、V の HIT と R の HIT は一致する。memory pipe はこれで load の consumer を V で起こす (§L.2)。
- 【決定】tag 読みは 1 アクセスにつき 1 回、Stage A (受理サイクル) でだけ行う。ポートごとに `dcache_tagbank` を 1 つ持ち、hit/way/excl/dirty を登録する。Stage B では、同じサイクルの inv/inv2/probe/evict/fill install のうち同じ line のものとだけ比較して再検証する。理由: 旧形 (Stage A の C0b と Stage B の live な C0) は 1 ポートに 2 copy を要し、hit と miss で配送経路が 2 つに分かれていた。
- 再検証には自 hart の退出 (evict、全 line WT drain による自 S コピーの廃棄) を含める。旧 `dhit_c3_squash` は inv ポートしか見ていない。
- 【決定】(M3) tag の copy は読み手ごとに 1 つとし、時分割の調停器は置かない。読み手は memory port `MEM_W` 本、inv、inv2、probe、victim (launch)、書き側 (nf slot の STORE_WT、無ければ drain) の `MEM_W + 5` で、W2 で 6、W4 で 7 copy になる (`dcache_tags`)。各 copy は 1R1W の配列で、書き込みは fill の install だけなので全 copy が同じ tag を持つ。valid、owned (E/M)、dirty と set ごとの PLRU は FF に置く (連想的に読まれ、1 サイクルに 1 set の複数 way が変わるため)。presence の 3 本は無い (M.3)。理由: どの読み手も待たないので、同じサイクルに適用する契約 (M.3 の inv と probe) と launch の victim 選択が調停を挟まない。tag の複製は 1R1W の実在構成のままで、realism 規則 (M.6.3) に反しない。代わりに copy 数は `MEM_W` とともに増える。

#### M.6.3 data の bank と bank 衝突

- data array を dword interleave の `NB` bank に分ける。bank `b` は、line 内 offset `o` が `o % NB == b` の dword を持つ 1R1W SRAM である。【決定】(M3) bank の行は「1 つの set の、その bank の dword (8/NB 個) を 4 way 分」で、幅は (8/NB) × 4 × 64 bit (NB=2 で 1024、4 で 512、8 で 256 bit) である。way の選択は V で、登録済みの行から行う。2 dword のアクセスは隣り合う 2 bank を読む。WB capture は bank ごとに 1 行ずつ読めば line 全体が揃う。
- 【決定】(M3、U19) `NB` は W4 で 4、W2 で 2。W4 の 5.15 lockstep boot で NB = 2 / 4 / 8 のサイクル数は 12,669,780 / 12,641,493 / 12,622,924、`dc.r_bank` (RETRY(BANK_CONFLICT)) は 69,981 / 28,005 / 15,943 (hit は約 1.73M) で、4 が膝である。W2 は物理ポートが 1 本なので最小の 2 にした (`CFG_ERR` bit 6 が {2, 4, 8} だけを許す)。
- 読み側の調停 (bank ごと、Stage A):
  - bank は 1 サイクルに 1 行を読む。同じ行 (同じ set) を読む要求はその読みを共有する (event `dc.share`)。
  - それ以外の衝突は、HEAD ポートの非 pipe 要求を優先し、無ければ M.2.6 と同じく `MemTag.rob` の古い方を勝者とする。敗者が hit なら RETRY(BANK_CONFLICT) を返す。最古の load は負けないので前進は保証される (§L.7)。
  - 【決定】(M3) WB capture は、決めたサイクル A に全 bank の読み口を取る。予約のサイクルは前に置かない。capture はそのサイクルの launch (dirty な victim) か probe (dirty な line) で決まり、どちらも登録済み状態とそのサイクルの probe 入力から作る。A に受理した要求のうち hit になるものは V で RETRY(PREEMPTED) を受ける。miss の判定は data を要しないので、capture の影響を受けない。
- 書き側 (bank ごとに 1 サイクル 1 書き込み) の優先順位: fill beat (1 bank) > STORE_EXCL/STORE_WT の merge (1-2 bank) > drain merge (strobe のある bank)。fill beat は back-pressure できないので最優先とする。下位の書き手はそのサイクルを待つ (drain は ack しない、event `dc.drain_bank`)。
- 登録読みの write-forward bypass を bank とポートごとに置き、Verilator のゲートを通す。Veryl sim は read-new、Verilator と実 SRAM は read-old であり、bypass が無いと Verilator でだけ boot が止まった (0267094)。
- 【決定】data の複製はしない。理由: 131 Kbit の array の複製は realism 規則 (大きな array は 1R1W/1RW の実在構成で作る) に反する。複製版は bring-up の比較用にブランチで持つだけにする。

#### M.6.4 MSHR file

実装は `dcache_mshr` (M3 の手順 4)。エントリの状態と主なフィールド:

```veryl
enum MshrSt { FREE, WAIT_LAUNCH, WAIT_GRANT, FILL, DONE }
// per entry: line (50), crit (the demanded dword, the first beat), rfo, xl
// (an exclusive waiter), way, gen (FILL_GEN_W = 3), abort, beat count, and the
// critical-dword buffer {cv, cdat}; an age matrix orders the entries
// FillId = {idx: logic<MSHR_IW>, gen: logic<FILL_GEN_W>} (section 5.9); the LQ side is unchanged
```

- 【決定】(M3) 状態は 5 つにする。WAIT_LAUNCH: 確保済みで、fill 文脈と victim を待つ。WAIT_GRANT: launch 済み (victim を取って落とした) で、read channel を要求して grant を待つ。FILL: grant (= FILL_START) から 8 beat を流し込む。DONE: 最後の beat で install し、FILL_DONE か FILL_ABORT を出す。理由: launch (victim の決定と退出) と grant (fill の開始) を別のサイクルにすると、WAIT_GRANT の間に victim の way は既に空なので、fill 中の set の他の way は hit-safe のまま (M.6.5)、grant の持ち主の判定もエントリの状態だけで済む (下の「3 つの意味」)。
- 確保: 1 サイクルに 1 個で、最小番号の空きエントリに WAIT_LAUNCH で入れる。候補は、V で miss と判定された要求のうち HEAD ポートの非 pipe 要求、無ければ最古のポートの要求 (`tree_oldest`)、または drain の RFO (urgent のとき、またはポートの候補が無いとき)。同じサイクルに同じ line を miss した他のポートは、確保されたエントリの `fill_id` で MISS を受ける。同じ line の生きたエントリがあれば attach して、そのエントリの `fill_id` で MISS を返す。空きが無いか、同じ set に生きたエントリがあれば RETRY(FILL_BUSY)。同じ set を拒むのは、victim 選択と way 除外を「1 set に 1 fill」で作るためである。排他の要求 (LOAD_EXCL、drain の RFO) が WAIT_LAUNCH のエントリに attach したら、そのエントリを RFO に上げる。
- launch: fill 文脈が空いているとき、最古の WAIT_LAUNCH のエントリ (確保順、age matrix) が launch する。victim はそのサイクルに登録済みの tag と PLRU から選んで落とす (同じ line の S コピーがあればその way を in place で RFO に上げる)。dirty な victim はそのサイクルに WB buffer に入り、clean な退出も同じサイクルに evict イベント (`o_ev1`) を出す。launch は、そのサイクルに probe が働いているとき、uncached 読みが read channel を持つとき、WB buffer が別の dirty line を持っていて victim が dirty なとき (または WB buffer がその line 自身を持つとき) に待つ。fill 文脈は `N_FILL=1` 個なので、WAIT_GRANT/FILL/DONE のエントリは同時に高々 1 つである。
- 【決定】(M3) waiter の束縛 (N2.2a の原因から作った規則): waiter は MISS(`fill_id`) を受け取ったとき (確保のサイクル、または生きたエントリへの attach) に fill に束縛される。イベント (FILL_START/CRIT/DONE/ABORT) と critical dword は、エントリが確保時に latch した `{line, crit, way}` とエントリ自身の状態からだけ作る。launch や grant のサイクルに live なポートの値を読まず、アドレスを再導出しない。critical-dword buffer から HIT を返すのは、到着済みの critical dword そのものを要求する 1 dword の LOAD/PTW_READ だけで、それ以外の waiter は install の後に再 issue で完了する (FILL_DONE で起きる)。`chk_dcache` bit 8 が「別の line の fill に束縛された waiter」と「line か critical dword が確保時の束縛と違う fill イベント」を検査する。
- N2.2a の原因 (M3 の手順 3、旧コアのブランチで確認): livelock の正体は誤った値の後の spin で、プロトコルの livelock ではなかった。ALLOC→FILL の launch が、エントリの latch した line と live なポートの offset (`o_miss_offset = f_offset`) を組にしていた。コアの owner 判定は自分のアドレスを `{line, miss_offset}` と比べるので、同じ line の別の dword を読む load が owner になり、critical dword を受け取った (サイクル 15,982,893、hart 1、line 0x80a7fe00)。offset を `fill_offset` から取る 1 行の修正で、ALLOC を有効にした N=4 boot が 24.01M サイクルで通った (ブランチ `phase15/m3-n22a`、`phase15/m3-n22a-offfix`、デバッグ専用で master には残さない)。もう 1 つの潜在的な穴として、ALLOC の launch は victim の退出に `ev_fill_vic` を出しておらず、boot 1 回で 38 回の victim の退出が黙って起きていた。litmus N=4 はどちらも再現しない。上の束縛の規則と、launch の evict イベントは、この 2 つをそれぞれ構造で消す。
- 大域の stall は無い。WAIT_LAUNCH と WAIT_GRANT のエントリが塞ぐのは他の miss の確保 (同じ set か、空きが無いとき) だけで、probe、invalidate、他のポートは止めない。
- 旧 `state == IDLE` が持っていた 3 つの意味を分ける: エントリごとの状態、「このサイクルに array の書き込み口が空いている」、「次の read channel の grant の持ち主」。3 つ目は、WAIT_GRANT/FILL のエントリか uncached 読みのどちらか 1 つを、登録済みの選択 (`own_unc_q`) で決める。read channel の grant は、MSHR が channel を持つ間だけ MSHR に渡る。N2.2a で、他人の grant を自分の launch と誤認した事故はこの 3 つ目の混同である。
- 自 hart の probe (`i_probe_self`) は自分の fill を abort しない。他 hart の probe と inv は、FILL のエントリの line と比較し、当たれば abort する (grant でそのエントリが始まるサイクルを含む)。
- kill: エントリは kill の消費者ではない。kill が効くのは V の判定 (行 1、RETRY(PREEMPTED)) だけで、MISS を返した後に waiter が殺されても、エントリは FILL_DONE か FILL_ABORT まで進む。確保したエントリはすべて、自分の id の FILL_DONE か FILL_ABORT で終わる。
- `MSHR_N` は M3 では 1 とした (M.6.1)。測定済みの天井 (fill 中に別の line を待つ load は boot の 0.79 %) から見て、IPC の利得は小さい。主な価値は構造 (ポートが miss で塞がらないこと) なので、IPC が下がらない最小値を採る。
- 【決定】(M4、`90f6f8e`、`6eb785a`) `MSHR_N = 2` を `cfg_w2` と `cfg_w4` に採る。`CFG_ERR` bit 6 は `MSHR_N == 0` だけを拒否する形に緩めた (RTL の module はもともと `MSHR_N` について generic で、変更は無い。`MSHR_N = 1` の bench は M3 の末とビット一致)。`N_FILL` は 1 のままで、§M.4 の mem_ctrl の `SPH > 2` の修正は要らず、§5.11 の SB drain の watermark の根拠も変わらない。`tb/test_lsu` の seed は h0 1 → 5、h1 3 → 7、h2 2 → 9 に替えた。`MSHR_N = 2` では、旧 seed で W2 の `sb.urgent` と `at.watch`、W4 の `at.fail` の coverage assert が発火しなくなったためで、機構の変更ではなく乱数列の変化である。
  - 理由 (sweep、`MSHR_N` = 1 / 2 / 4): GL-B は W2 14,398,090 / 14,316,714 / 14,313,517、W4 11,763,601 / 11,681,911 / 11,675,464。fpmm は W2 1,115,855 / 1,044,649 / 1,044,450、W4 975,168 / 861,025 / 855,571。spmv は W2 43,773 / 41,165 / 40,852、W4 36,113 / 32,160 / 32,190。coremark は W2 381,245、W4 315,611 で 3 点とも同一、dhrystone はほぼ不変。2 から 4 への利得は 0.05 % 以下 (fpmm の W4 だけ 0.6 %) で、2 が「IPC が下がらない最小値」である。
  - 計測 (`b7b852d`): `DcachePerf` に `mshr_live2` (live な MSHR エントリが 2 本以上のサイクル) と `alloc_ovl` (別のエントリが live の間の alloc) を足した。GL-B は W2 331,640 サイクル (2.3 %)、alloc 32,166 のうち 11,703 が重なり、W4 は 349,443 サイクル (3.0 %)、32,167 のうち 12,396 が重なる。2 本目が使われる母集団は 2-3 % で、旧コアの天井の測定 (0.79 % から 1.26 %) と同じ桁である。
  - ゲート (`MSHR_N = 2`、W2): G0 860 passed、0 failed。GL-B は record 10,417,776、hash `74d4b7982390260f`、`chk_dcache` 0。GB2 19,082,790。GB4 24,808,238 (pass、checker はすべて 0)。GT4 5,029,995 (pass)。W4 の GB2/GB4/GT4 は未実行 (マイルストーン末)。

#### M.6.5 hit-under-fill

- 【決定】ポートごとの fill-safe hit を既定の hit 経路にする (M3 で実装、event `dc.huf`)。除外するのは、有効なエントリの set の victim way だけ (way 単位) である。理由: 旧 `dhit_use` は fill 中の set 全体を折り返しから外しており (`dcache.veryl:1277`)、出荷形の LSR は `!o_stall` でしか完了しなかったので、無関係な hit も fill の全期間を待っていた。way 単位の除外は `o_hit_safe` (`:2926-2940`) に既にある。
- fill 中の line への要求: critical dword が到着済みならエントリの critical-word buffer から HIT、それ以外は attach する。

#### M.6.6 store drain と fill の beat 単位調停

- drain ポートは、`sb` 専用の line 幅の書込ポート 1 本のままとする (MP7)。
- 【決定】drain の merge は fill の全期間ではなく beat ごとに調停する。drain が止まるのは次の 3 つの場合だけである: (a) 同じサイクルに同じ bank へ fill beat がある、(b) merge 先が fill 中の victim way である、(c) 同じ set のエントリがそのサイクルに launch する。理由: 旧コアの測定は「fill 全期間の締め出し」のコストを最大 1.7 % とし、beat 単位の調停を釣り合った修正と結論した。非ブロッキングでは fill の重なる時間が伸びるので、効き目は旧コアより大きい。(c) は、ack 済みの drain が同じ set の fill 開始と同じサイクルに重なって消えた事故 (litmus MP 違反、`dcache.veryl:1402-1415`) を防ぐ。
- 所有していない部分 line の drain は RFO (drain ポートから rfo=1 のエントリを確保)、全 line の drain は write-through のままとする (全 line を RFO にしたら boot が 5 倍以上遅くなった、`:701-706`)。

#### M.6.7 その他

- misaligned: 1 要求は 1 line 内の隣接 2 dword まで (MP5)。`i_load_next`、`hi_miss`、xline の直列化、`i_wstrb_hi` は再構築版から無くなる。
- PLRU: 全ポートの hit で更新する。同じ set への同時の更新は、登録済みの toggle で 1 つを採る (PLRU は性能だけに効くので age で決める必要は無い)。victim の選択は launch 時に行う。【決定】(M3) install も、install した way を MRU にする (hit の更新の後に適用する)。理由: install で更新しないと、critical-dword buffer からの hit だけで使われた line は PLRU に一度も触れず、同じ set の 2 つの line が way 0 で互いに追い出し合う livelock になった (`probe_b05_sc`)。
- LOAD_EXCL: S hit か miss なら rfo=1 のエントリを確保する (WAIT_LAUNCH のエントリに attach したらそれを RFO に上げる)。owned な hit にサイクルを足さない (MP6)。【決定】(M3) pin の規則: pin を張るのは、HEAD ポートの LOAD_EXCL が新しい line で A に owned hit したとき、または排他の読みが待つ RFO の fill が無傷で DONE に達したとき (MSHR の `o_pin_v`。waiter が DONE のサイクルに要求を提示している必要は無い) である。外すのは、その line への STORE_EXCL の書き込み (EXCL_PASS) か、64 サイクルの経過である。pin 中は、その line への自 hart 以外の probe を待たせる (`dc.probe_defer`)。pin されていない probe がその line に来たサイクルは、その line の書き手を止め、STORE_EXCL は EXCL_FAIL になる。理由: 旧 `pin_arm_fill` は DONE に AMO 読みが提示されていることを要し、M1-M2 の adapter は LOAD_EXCL の slot を DONE まで保持する必要があった (M.2.4)。エントリ基準にすれば保持は要らない。
- UNC_READ: 「grant を受けたら要求を落とす」を dcache の内部で保証する。旧形のように、要求者が `i_ren` を落とす義務を負わない。UNC_READ、STORE_WT、CMO は 1 つの nf slot を使い、UNC_DONE、WT_DONE、または line が配列にも WB buffer にも無くなるまで slot を持つ。slot が塞がっているときの要求は RETRY(BANK_CONFLICT) を受ける。slot の UNC_READ と STORE_WT は started latch を立てた op のもので kill されない (`chk_dcache` bit 2)。CMO だけは op より長く生きてよい。
- 【決定】(M3) RETRY(WB_BLOCKED) は返さない。victim が dirty で WB buffer が別の dirty line を持つときは、エントリが WAIT_LAUNCH のまま launch を待つ (M.6.4)。理由: victim は確保ではなく launch で選ぶので、確保の時点ではまだ dirty victim が要るかどうか分からない。要求者は普通に MISS を受け、fill の id で待つ。`RetryReason::WB_BLOCKED` の値は型に残るが、それを出す経路は無い (`lq` は READY として扱う、§L.7)。

#### M.6.8 再構築した CPU 側の不変条件 (所有者 dcache)

- 受理した要求には、ちょうど `RESP_LAT` 後に応答が 1 つ返る。ポートの ready は登録済みの定数 1 で、応答から要求者への組合せ経路は無い。
- MISS(f) を返した要求者が生きていれば、f のエントリは FILL_DONE(f) か FILL_ABORT(f) を必ず出す (要求者が死んでいても出す)。WAIT_GRANT のエントリは grant まで要求を落とさない。
- どのイベントのフィールドも、エントリの latch 値とエントリ自身の状態からだけ作る。
- 1 set に有効なエントリは高々 1 つ。FILL/DONE のエントリは高々 `N_FILL` 個。
- fill 中の victim way から HIT を返さない。ack した drain は、同じサイクルの fill 開始や probe に負けない (負けるなら ack しない)。
- HIT のデータは受理サイクル A の edge の snapshot であり (`SNAP_OFS=0`)、同じサイクルの書き込みは bypass で含む。

### M.7 `tlb`

```veryl
module tlb #(param ENTRIES: u32, param LOOKUP_PORTS: u32) (
    i_lk  : input  TlbLookup [LOOKUP_PORTS],   // {valid, vpn, asid}; M5 adds {virt, vmid, vs_mode}
    o_lk  : output TlbEntry  [LOOKUP_PORTS],   // combinational: {hit, ppn, level, r, w, x, u, d, g, pbmt, napot}
    i_fill: input  TlbFill,                    // from ptw only; round-robin victim
    i_inv : input  TlbInv,                     // sfence/hfence operands, applied at retire
);
```

- 照合、選択、PA の構成、選択的 flush の述語は `mmu.veryl` から移植する: level ごとの VPN 照合と一致ベクトルの clz による選択木 (`:250-282`)、level による PA の構成 (`:285-292`)、sfence の述語 (`:645-668`)。サイズのリテラル (`[16]`、`logic<4>` の置換ポインタ) は `ENTRIES` から導く。
- lookup は組合せで、副作用を持たない (X4)。登録済みの出力を作るのは `mem_pipe`/`ifu` の段レジスタである。TLB+PMP と順序検査の間には段の境界を置く (旧コアの残る CP は commit + Sv39 TLB + PMP + 順序検査が 1 サイクルにあることだった)。
- 置換は fill ごとの round-robin で、hit では更新しない。理由: 書き手が `ptw` だけになり、`LOOKUP_PORTS` に依存しない。
- 同じサイクルに install と無効化が重なったら、無効化を優先する。
- A=1 のエントリしか入れない (A=0 の leaf は、Svade なら fault、Svadu なら `ptw` が A を立ててから入れる)。W と D は別々に持つ。旧コアは W を `w && d` に畳んでいたため (`mmu.veryl:918-921`)、ADUE=1 で D=0 のエントリに当たった store が D の更新ではなく page fault になっていた。
- 【決定】(M2 統合) データアクセスの翻訳と PMP の実効特権は csr の `o_data_priv` (MPRV=1 なら MPP、それ以外は現在の特権) から取り、`xlate_ctx` (`i_dpriv`) と `mem_pipe` に配る。fetch は現在の特権を使う。理由: MPRV の規則を csr の 1 か所に置き、翻訳側で同じ選択を書き直さない。
- 【決定】権限検査は純関数 `xlate_pkg::perm(entry, acc, ctx) -> {ok, need_d, cause}` に置き、`mem_pipe`、`ifu`、`ptw` が共用する。理由: 旧コアにはこの検査の近いコピーが 4 つあった (`mmu.veryl:294-308, 383-388, 1183-1187, 580-595`)。`ctx` (実効特権、SUM、MXR、ASID。M5 で VMID と V) は X1 に従い、lookup 時に CSR から作る。
- インスタンス: DTLB は `LOOKUP_PORTS=MEM_W`、ITLB は `LOOKUP_PORTS=1` (`FETCH_BYTES ≤ 32` の block は 4 KiB の page をまたがない)。`ENTRIES` は core top が instantiate 時に `CFG::DTLB_N`/`CFG::ITLB_N` を束縛する (§3.3、P1)。初期値は 16/16。`ENTRIES` ∈ {16, 32, 64} は boot の walk 回数と IPC で sweep して決めるとしていた。【決定】(M3、U21) DTLB は両構成で 32、ITLB は sweep せず 16 (測定は §3.3)。
- Sv39 で canonical でない VA (`VA[63:39]` が `VA[38]` の符号拡張でない) は、lookup も walk もせずに page fault とする。Bare では PA = VA とし、`VA[63:56] ≠ 0` は PMA の hole としてアクセス fault にする (PM4)。

### M.8 `ptw` (D と I)

#### M.8.1 要求キュー、合流、epoch

- D と I に 1 つずつ instantiate する。walker の状態遷移は `mmu.veryl` の LEVEL2/1/0、GST_L2/1/0、VS_RD、WRITE_AD (`:744-1137`) と、leaf と non-leaf の検査 (`:525-560`。予約 bit、W&!R、PBMT、N bit、superpage の整列) を移植する。DONE/FAULT/FAULT2/TS_DONE/TS_FAULT/TS_FAULT2 のような結果を保持する状態は持たない。完了は 1 サイクルの COMPLETE で、そこで install、応答、イベントを出して IDLE に戻る。

```veryl
module ptw::<CFG: core_cfg> #(param QN: u32) (   // QN bound from CFG::PTW_D_QN / PTW_I_QN; XlateReq depends on CFG
    i_kill : input  Kill,
    i_req_valid: input logic, i_req: input XlateReq,  o_req_ready: output logic, // registered: queue has room
    o_fill : output TlbFill,                          // to this side's tlb (V=0, and V=1 from M5)
    o_resp : output XlateResp,                        // owner response, registered
    o_evt  : output PtwEvent,                         // waiter wakeup, registered
    // D: MemReq/MemResp/MemEvent client on port 0: PTW_READ; as client AD, LOAD_EXCL then STORE_EXCL (STORE_WT before M4)
    // I: the same port-0 client (NP_PTW_I) for PTE reads and the same owned RMW for A-bit writes
    // M4 additions (both sides): i_ordering_empty, i_coh_v/i_coh_line[COH_N] (inv, inv2, local departures),
    //   i_mem_slot (the accepted request is due on the port this cycle), o_mem_av (slot withdrawn: low)
    // CSR context XlateCtx {prv, sum, mxr, adue, pbmte, asid, root} latched at walk start; pmpcfg/pmpaddr read live
);
```

- 要求は valid/ready で受ける (ready は登録済みのキュー空き)。要求を出せるのは、LQ/SQ に割り当て済みで kill されていない op (D。LR を含む)、M5 からは VU の要素アクセス (D)、`ifu` (I) だけである (X4)。キューのエントリは `{tag: MemTag, va, acc, hlv, hlvx, nonspec}`。
- 【決定】合流: キー `{VPN, regime}` (regime は V=0、V=1、HLV のいずれか) がキュー内のエントリか実行中の walk と一致する要求は、キューに入れずに受理し、要求者を PtwEvent の waiter にする。理由: N 本のポートが同じ page で miss しても、walk は 1 回で済む。
- 【決定】(M2 準備) `nonspec` の要求は合流させず、必ず自分のエントリとしてキューに入る。理由: `nonspec` の要求は D ビットを書く walk の owner にならなければならず (M.8.4)、waiter になると PtwEvent しか受け取らないので、D を立てる walk がどこにも無くなる。
- キュー深さ `QN` (初期値 D=4、I=1) は、cfg_w4 の bench と boot で、キューが満杯で受理を待ったサイクル数を測って決めるとしていた。【決定】(M3、U21) D=4、I=1 のまま据え置く。W2 の D=1 / 8 は 5.15 boot が −0.01 % / 0 で、満杯 (`ptw_d.full`) は 0 だった。N=1 では 1 でも変わらないので、深さが効くかは SMP (M4) で見直す。
- kill: D のキューは、エントリの owner の RobTag (`MemTag.rob`) に `killed()` を適用して owner を落とす (§5.4、§5.9)。【決定】(M2 準備) キューのエントリは、owner と合流した waiter のうち最も古い RobTag (最古の参加者) を持ち、エントリ自体を捨てるのはその参加者が kill されたときだけとする。owner だけが kill されたエントリは owner の valid を落として残し、walk は waiter のために行う。理由: kill は keep より若い op をすべて消すので、最古の参加者が残っていれば、その walk を待つ生きた waiter が少なくとも 1 つある。owner の kill で捨てると、生きた waiter が PtwEvent を受け取れず永久に park する。I のキュー (`MemTag.rob_v = 0`) は、どの kill でも、また `i_owner_drop` (F.5) でも空にする (front end の規則, §5.4)。実行中の walk の owner が kill されたら owner の valid だけを落とし、walk は続ける。ただし `nonspec` の walk は、owner の valid が落ちていたら D ビットの PTE 書き込みを出さず、TLB への install だけで終える (§5.13.1 IR5。IR4 により起こらないはずなので、checker が flag を立てる)。
- epoch (X2): walk の開始時に、文脈 `XlateCtx {prv, sum, mxr, adue, pbmte, asid, root}` (satp/vsatp/hgatp のルートと mode、実効特権、SUM/MXR、ADUE、PBMTE) を latch する。【決定】(M2 準備) epoch はカウンタで持たず、walk ごとの stale bit で表す: walk の開始で 0 にし、その後の full kill か retire 時の TLB 無効化 (`i_inv`) で 1 にする。COMPLETE のサイクルに起きたものも数える。install、owner への `o_resp`、合流は stale でない walk にだけ行う。したがって kill と同じサイクルに完了した walk は install されない。理由: 比べる相手は「開始以後に epoch が動いたか」だけなので 1 bit で足り、カウンタの巡回を考えずに済む。
- 【決定】(M2 準備) PMP (pmpcfg/pmpaddr) は latch せず、毎サイクル csr から live に読む。理由: PMP の CSR への書き込みは flush を伴う retire であり (§5.5、§5.10 の文脈 CSR のリスト)、full kill は walk を stale にするので、walk の途中で値が変わっても、その walk の結果は使われない。latch すると 16 本の pmpaddr を walker ごとに複製することになる。

#### M.8.2 完了と応答

```veryl
o_resp: XlateResp                                              // to the owner tag, registered (section 5.10)
o_evt : PtwEvent  // {valid, key: PtwKey = {vpn, regime}, fault} (section 5.10); every walk completion, success or fault
```

- 【決定】walk の owner には、完全な XlateResp (pa、pma、exc。owner の acc で権限、PMP、PMA を検査済み) を返す。合流した waiter には PtwEvent を送り、waiter は TLB をもう一度 lookup する。fault のときも PtwEvent を送る。waiter は再 lookup で miss し、自分の walk の owner になって自分の fault を受け取る。理由: owner が install 直後の置換で再 lookup に負け続ける余地を消すため (owner は必ず前進する)。walker は結果を保持する状態を持たないので、TS_DONE が投機要求に握られて guest Linux を 2 か月 deadlock させた事故 (c358684) の類は構造的に起きない。
- そのため `ptw` は、最終 PA 用に `pmp_check` と `pma_check` を持つ。【決定】(M2 準備) 最終 PA の検査は owner の `AccKind` ごとに行う: PMP は LOAD が R、STORE が W、AMO が R かつ W、CBO が R または W、FETCH が X。PMA は backed であること (hole はアクセス fault)、FETCH ではさらに `executable`。PBMT は PMA と合成して `XlateResp.pma` に入れる (M.8.5)。理由: owner に返す応答は「そのまま使える最終の翻訳」であり (上の【決定】)、要求者が受け取った後に検査をやり直す経路を作らないため。M.10 の `mem_pipe` 側の規則と同じ表である。
- 冗長な walk (lookup の miss の直後に、同じキーの walk が完了していた場合) は許す。正しさには影響しない。
- 不変条件 (所有者 `ptw`): walker は、要求者が VA を再提示することにも、ポートの live な状態にも依存しない。応答の帰属は tag だけで決める。

#### M.8.3 PTE 読みのメモリ client

- D-PTW は `mem_port_arb` の port 0 の client=PTW_D (`MemTag.rob` は無効、M.2.6) で、クラスは PTW_READ (fold 群) である。応答は tag で照合する。MISS なら `fill_id` に park して MemEvent で再 issue し、RETRY(FILL_BUSY) なら任意の DONE/ABORT を待ち、それ以外の RETRY は即座に再 issue する。旧コアの「ポートが返したものを PTE とみなす」構造 (replay が `i_addr` を上書きし、load のデータを PTE として install した, `heliodor_core.veryl:10601-10612`) は、tag の照合で構造的に消える。
- 各 level の PTE 読みの前に `pma_check(pte_pa)` の `pte_ok` と PMP の R を検査し、拒否なら読みを出さずにアクセス fault で終える。旧コアは PMP 拒否の PTE 読みを抑止したまま完了させず、特権が M に戻った後に誤ったエントリを install した (54c7d87)。PTE への PMP 検査の特権は S とする (暗黙のアクセス)。
- PTE 読みは常に cacheable で、PBMT を見ない (PM3)。PMA 表には「`pte_ok=1` の領域は `cacheable=1` かつ `coherent=1`」という制約を課し、PM6 の表検査で確かめる。
- I-PTW も D-PTW と同じく port 0 の非 pipe client (`NP_PTW_I`、`MemTag.rob` は無効) で PTE を読む (M.5 の【決定】)。

#### M.8.4 Svadu の A/D

- M2 の実装 (§L.16 の流れ): ADUE は `menvcfg.ADUE` から取る。D ビットの `nonspec` walk を要求して開始点 (`o_started`) を出すのは `sq` ではなく `mem_pipe` の m1 で、`ptw` が要求を受理した edge である。token を持たない pass は `StaWrite.dpark` で SQ エントリを park し、`sq` が token (`i_tok`) で再 issue する。walk の後の再 issue は TLB を引き直す。A/D の書き込みは M4 手順 3 で owned RMW に変えた (下の【決定】(M4))。
- A ビットは投機的に立ててよい。ADUE=1 で A=0 の leaf に当たったら、PTE|A を書いてから install する。
- D ビットは正確でなければならない (非投機、プログラム順)。【決定】store/AMO の lookup が W=1・D=0 のエントリに当たったら、ADUE=0 なら page fault、ADUE=1 なら XlateResp に `need_d=1` を返し、PA は確定させない。`sq` (atomic も SQ エントリを持つので、atomic の分も `sq` が出す) は、§5.13.1 の開始点の規則に従って `nonspec=1` の `ptw` 要求を出す (受理 edge で token を照合し、`started_q` を立てる。§L.16)。walker は PTE を読み直し、valid で store を許すことを確かめてから PTE|A|D を書き、D=1 のエントリを install して owner に XlateResp を返す。理由: D を更新した時点の walk を、その store の翻訳とする (Sv39 の更新手順と同じ)。execute 時の PA を使わないので、途中で PTE が書き換わった場合の照合も replay も要らない。代わりに、D=0 の page への最初の store だけが head まで PA 不明になり、その間 LSQ はこれを「アドレス未知の store」として扱う (§L)。
- `nonspec` の要求が受理されてから store が retire するまで、head の op は取り消せない操作を開始した状態 (`head_started_q`、§5.13.1) とする。割込みで store が捨てられると、D だけが立って store が行われないことになるからである。
- 書き込みの経路は、M1-M3 では port 0 の client=AD、STORE_WT (PENDING の後、WT_DONE で完了)。【決定】A/D の書き込みは `sb.ordering_empty` の下でだけ出す。理由: PTE を読んでから書くまでの間に、自 hart の SB にある同じ PTE への store が drain されると、古い PTE|A で上書きしてしまう。
- 【決定】(M2 準備) 上の規則は「書き込みの時点で `ordering_empty`」だけでは足りないので、次の手順にする: A/D を書く walk は、`ordering_empty` が成り立ってから leaf の PTE を読み直し、その読みから書き込みの提示まで `ordering_empty` が途切れずに成り立っていたときだけ、読み直した値から作った PTE|A|D を書く。途中で `ordering_empty` が落ちたら leaf をもう一度読み直す。理由: 最初の walk の読みと `ordering_empty` の成立の間に SB の store が PTE を書き換えうる。書き込みの時点だけを見ると、その書き換えを古い値で上書きする。読み直しの後に SB が空のままなら、読んだ値と書く値の間に自 hart の store は入らない (M4 では owned RMW がこの役を負う)。M4 では、LOAD_EXCL で PTE を読み、walk で読んだ値と比較して、一致すれば STORE_EXCL で書く owned RMW にする。不一致か FAIL なら walk をやり直す (§5.9 の A/D の決定。SMP での原子性)。
- 【決定】(M4 手順 3、済み) 書き込みの経路は LOAD_EXCL + STORE_EXCL (client AD)。規則の全文は §5.9 の【決定】(M4 手順 3)。要点: 比較は A/D 以外のビット (`& ~0xc0`) で行い、不一致と `EXCL_FAIL` は walk の再開、stale な walk は再開せず終了、`w_clean_q` は `ordering_empty` と PTE の line への coherence の inv/退出を見張り、`i_mem_slot`/`o_mem_av` で slot の取り下げを行う。
- A/D の書き込みは PTE アドレスへの W であり、PMP で拒否されればアクセス fault とする (`mmu.veryl:453` の検査を移植)。

#### M.8.5 Svnapot と Svpbmt

- Svnapot: level 0 の N=1 leaf は PPN[3:0]=1000 のときだけ有効とし (それ以外と、level 1/2 の N=1 は fault)、PPN の下位 4 bit を VA[15:12] で埋めた 4 KiB のエントリとして install する (`mmu.veryl:856-880` の移植)。【決定】エントリに `napot` ビットを持ち、VA を指定した SFENCE.VMA は napot エントリを 64 KiB 単位 (VA[38:16]) で照合して消す。理由: 4 KiB 単位で照合すると、同じ NAPOT 範囲の別の 4 KiB エントリが残る。広めに消すのは常に安全である。
- Svpbmt: PBMTE=0 で PBMT≠0、または PBMTE=1 で PBMT=11 は予約として fault。エントリは PBMT (PMA/NC/IO) を持ち、`mem_pipe` が lookup の結果を PMA と合成する (PM3: 厳しくする方向にだけ)。M5 では、VS-stage の PBMT (henvcfg.PBMTE) と G-stage の PBMT (menvcfg.PBMTE) の両方を合成する。旧コアは V=1 で PBMT を無視していた (`mmu.veryl:1228-1235` の `o_uncached` は `vm_enabled` が偽なら 0 で、`vm_enabled` は `:209` で V=1 のとき偽になる)。
- 【MI 手順 3 で決定】Svrsw60t59b: PTE の bit 60:59 はソフトウェアのための bit として、S-stage、VS-stage、G-stage の leaf と non-leaf のすべてで無視する。予約として fault にするのは bit 58:54 だけになる。Sail (`vmem_pte.sail` の `pte_is_invalid`) と同じく、検査は walker の 1 か所 (`ptw` の `p_fault`) で 3 つの stage に共通である。A/D の書き戻しで PTE を比べる `ad_diff` は PTE 全体を比べるので、ソフトウェアが bit 60:59 を書き換えた PTE も別物として walk をやり直す (正しい側に倒れる)。

### M.9 sfence/hfence

- SFENCE.VMA と SINVAL.VMA は、SYS FU がオペランド (rs1 の VA、rs2 の ASID、それぞれの x0 フラグ) を PRF から読み、`commit` の `sys_pending` を経て retire 時に両方の TLB へ `TlbInv` を出す (OpClass は §5.5、retire 時の動作と epoch の扱いは §C.6 が正本)。同じ edge で full kill が起き、epoch が進み、younger の op は refetch されて新しい TLB で翻訳し直される。
- 無効化の述語: V=0 のエントリには旧コアの選択的な述語を使う (rs1=x0 か level を考慮した VPN 一致、かつ rs2=x0 か「ASID 一致かつ G=0」)。napot エントリは M.8.5 のとおり。
- SFENCE.W.INVAL と SFENCE.INVAL.IR は順序だけで、TLB は触らない (§5.5 の表)。
- M5: HFENCE.VVMA/GVMA と V=1 での SFENCE.VMA は、V=1 エントリを VMID の一致で消す。GPA を指定した GVMA は、合成エントリが GPA を持たないので、その VMID の全エントリを消す。V=0 のエントリは触らない。旧コアは V=1 のエントリを全部消し、guest のオペランドで host の V=0 エントリも消していた (どちらも消しすぎで、正しい)。

### M.10 PMP と PMA

- 【決定】`pmp_check` は変更せずに再利用し、用途ごとに instantiate する: 各メモリポートに R と W を 1 つずつ (load は R、store は W、AMO は R かつ W、cbo.clean/flush/inval は R または W)、fetch に X、各 walker に PTE の R と W、最終 PA 用 (M.8.2)。旧コアでは使う場所ごとに増え、1 hart に 16 個あった。
- 評価は op ごと・ポートごとに翻訳時に 1 回だけ行い、結果を LQ/SQ のエントリか fetch block に入れる (PM2)。複数の cause の優先順位は `exc_pkg::exc_prio` で決める。PMP と PMA は翻訳が成功したときだけ評価するので、page fault が PMP/PMA に勝つ。
- 【M2 で決定】PMP の端点検査: `pmp_check` は先頭 word のアドレスしか見ない (サイズを取らない)。NA4/TOR の境界をまたぐアクセスでは、最後のバイトのアドレスでも検査する必要がありうる。ACT4 の PMP テストに境界をまたぐ directed test を足し、必要なら `mem_pipe` 側で 2 つ目の検査を追加する (`pmp_check` 自体は変えない)。
- PMA は §5.11 の `pma_check` を 3 か所で評価する: `mem_pipe` (データ。PBMT と合成)、`ifu` (fetch。`executable=0` は命令アクセス fault)、`ptw` (PTE。PBMT を見ず `pte_ok`)。

### M.11 例外フィールド

翻訳で生じた例外は、`ExcRec` (§5.8) を次のように埋めて op と一緒に運ぶ。live な MMU 出力は読まない (旧コアは store の htval を commit 時に live な `dmem_mmu_gpa` から読んでいた、`heliodor_core.veryl:7272-7281`)。

| フィールド | 規則 |
|---|---|
| `cause` | page fault 12/13/15、アクセス fault 1/5/7、guest-page fault 20/21/23。どれも元のアクセス種別 (fetch、load、store/AMO) で選ぶ。cbo.* と AMO は store 側。旧コアは ROB 経由で届いた store/AMO の guest-page fault を 15 にしていた (推定)。 |
| `tval` | fault した部分の VA。分割アクセスの後半の page で fault したら、後半の先頭バイトの VA (特権仕様の「アクセスのうち fault した部分の仮想アドレス」)。canonical でない VA はそのまま入れる。 |
| `gpa` | guest-page fault のときだけ有効。最終アクセスなら data の GPA、VS-stage の暗黙の PTE アクセスならその PTE の GPA。`trap_unit` は htval/mtval2 に `gpa >> 2` を、それ以外の trap では 0 を書く。旧コアは cause 20/21/23 以外の trap で古い値を残していた。【M5 で実装】フィールドは `GPA >> 2` そのもの (62 bit、Bare の VS-stage の 64 bit の GPA も切り詰めない) で、`trap_unit` はそのまま htval/mtval2 に書く。 |
| `gva` | tval が guest の仮想アドレスであるとき 1: V=1 のアクセス、HLV/HLVX/HSV、MPRV で MPV=1 のアクセス。 |
| `implicit` | 【M5 で決定】VS-stage の暗黙の PTE 読みの guest-page fault で 1 (§C.3 の【M5 で決定】)。`trap_unit` は htinst/mtinst に `0x3000` を書き、それ以外の trap では 0 を書く。 |

### M.12 二段翻訳と V=1 (M5)

- `tlb` のエントリに `{virt, vmid, vs_mode}` を足し、V=1 の合成エントリ (GVA → HPA、権限は段ごとの AND、level は 2 段の小さい方) を入れる。vsatp が Bare の翻訳 (G-stage だけ) と HLVX も入れる (HLVX は合成エントリの x を見る)。これで「キャッシュされない翻訳」が無くなり、walker が結果を保持する理由も無くなる。
- 合成エントリで権限検査に落ちたら fault にせず miss として walk し、VS と G のどちらの fault かと GPA を owner への応答で返す (旧コアの規則を保つ)。
- 【M5 で決定】V=1 のエントリを V=0 と同じ `tlb` に同居させるか、別の instance (初期値 32) にするか: hvlinux の walk 回数を両方で測って決める。【M5 で決定、ユーザ承認】同居させる (DTLB 32、ITLB 16 のまま)。エントリは `{virt, vmid, s1_on}` を持ち、lookup は virt が一致し、guest のエントリでは vmid と s1_on も一致したときだけ hit する。理由: guest が走っている間、hypervisor (HS) 自身の翻訳はほとんど使われない (hvlinux の hypervisor は Bare) ので、guest が使える容量は旧コアの別 instance の V=1 TLB (32) と同じになる。別 instance は lookup ポートと fill の振り分けを mem_pipe と ifu に二重に持たせる。walk 回数の比較は測っていない (同居で GH が通ったことだけを確かめた)。測るなら `o_perf.ptw_d.two` を hvlinux で数え、別 instance の版と比べる。
- `i_no_walk` (投機要求の walk 抑止) は持たない。lookup には副作用が無く、walk を始めるのはキューへの要求だけである (X4)。c358684 の教訓「投機要求は共有 FSM の状態を保持しない」は、この 2 点と結果保持状態の廃止 (M.8.1) で構造的に満たされる。
- walk の間は、hgatp も walk の開始時に latch した値を使う。旧コアは G-stage を再開するたびに live な hgatp を読んでいた。
- 旧コアの二段 walk の欠落を M5 で直す。これらは golden と食い違うが、hvlinux は pass/fail だけで判定するので D4 の範囲内である: GST_*/VS_RD での PTE の PMP/PMA 検査、VS と G の PTE の予約 encoding の検査、Sv39x4 の GPA[63:41]=0 の検査、GVA の canonical 検査、二段 walk での cbo の権限 (R または W、D は不要)、MXR の意味 (vsstatus.MXR は VS-stage だけ、sstatus.MXR は両段)。
- 【M5 で決定】guest 側の Svadu (henvcfg.ADUE による VS-stage の A/D、menvcfg.ADUE による G-stage の A/D) を実装するか、旧コアどおり A/D=0 を fault にするか: hvlinux と ACT4 の H 系テストがどちらを要求するかで決める。【M5 で決定、ユーザ承認】VS-stage は Svade (henvcfg.ADUE は read-only zero、A = 0 の leaf と D = 0 の leaf への store は page fault)、G-stage は menvcfg.ADUE に従う (Svadu なら walker が V = 0 と同じ owned RMW で G-stage の leaf の A/D を立てる。D は nonspec の要求だけ)。理由: hvlinux は G-stage の leaf に A/D を立てて作り、guest の Linux は Svade で動くので、どちらの選択でも通る。ACT4 に H は無い。一方 hvlinux の firmware は menvcfg.ADUE = 1 にしており、特権仕様は menvcfg.ADUE が G-stage の A/D 更新も支配すると定めるので、G-stage を fault にすると V = 0 の Svadu と食い違う。G-stage の A/D は既存の walker の A/D 手順を段に依らず使うだけで足りる。VS-stage の A/D の書き込みは PTE の GPA を G-stage で書き込みとして翻訳し直す経路が要り (暗黙の store、`0x3020` の tinst)、旧コアにも無いので持たない。directed は `h_gad` (G-stage の A と D、ADUE = 0 の guest-page fault)。【MI 手順 2 で改訂】(ユーザ決定 2026-11-06 (2)) henvcfg.ADUE を書けるようにし (menvcfg.ADUE = 0 の間は 0 を読む)、VS-stage も henvcfg.ADUE で Svadu にした (`XlateCtx.vadue`、`xeff`)。VS-stage の leaf の A/D の書き込み先は GPA なので、その PTE のページの G-stage の leaf が書き込みを許す必要がある: walk が読んだ G-stage の leaf が W と D を持たなければ、`ptw` はその PTE の G-stage の walk を store としてやり直し (`w_vsw_q`)、W が無いか D = 0 で menvcfg.ADUE = 0 なら暗黙の書き込みの guest-page fault (`imp_wr`、tinst `0x3020`)、そうでなければ G-stage の D を立て、VS-stage の leaf を読み直してから A/D を書く (Sail の `update_and_write_pte` と同じ順)。この G-stage の D は VS-stage の A の更新 (投機でもよい) のためにも立てる。`perm_x` の guest のエントリの `need_d` は VS-stage の D も見る。directed は `miprobe/mi_vs_adue` (W2、W4)、`test_ptw2` の参照は VS-stage の A/D と G-stage の書き込みの検査を henvcfg.ADUE の乱数で覆う。
- 【M5 で実装】`xlate_pkg::xeff` が op ごとの regime (V0、V1、HLV) を `XlateCtx` から解く: 第一段の特権 (HLV は hstatus.SPVP)、SUM (V=1 は vsstatus.SUM)、MXR (mstatus.MXR は両段、vsstatus.MXR は VS-stage だけ)、PBMTE (V=1 は menvcfg と henvcfg の両方)。`mem_pipe` と `ifu` は lookup の前に Sv39 の canonical (VS-stage が on) と GPA < 2^41 (VS-stage が Bare で G-stage が on、違反は lookup せずに guest-page fault) を検査する。`ptw` は 1 つの cursor で両段を歩き、G-stage の walk の目的 (VS-stage の次の PTE か最終の GPA) を持つ。guest の leaf の権限が落ちたらその段の fault で終え (VS-stage の page fault が後の段の guest-page fault に化けない)、合成エントリでは落ちた権限を miss にして walk に回す。G-stage の PTE 読みも暗黙のアクセスとして S の PMP と `pte_ok` を検査する。PtwEvent の照合は vpn だけで行い (regime は比べない)、別の regime の event は pass を早く再 issue させるだけである。
- 【M5 で確認】hgatp.PPN[1:0] は read-only zero (Sv39x4 の root は 16 KiB 境界)。旧コアの H の directed 9 本は root を 0x80016000 (PPN[1:0] = 2) に置いており、新コアでは root が 0x80014000 になって guest-page fault になった。テスト側を 0x8001C000 に移した (旧コアでも通る)。
- 旧コアの `o_gstage_fault` は VA の一致で gate されていなかった (`mmu.veryl:1304`)。新設計では gstage と gpa は、tag 付きの fault 応答の中にだけ存在する。

### M.13 checker と発火イベント

- `chk_*` (観測専用、§5.15) に足す項目:
  - 受理していない tag への MemResp、1 つの要求への 2 つ目の応答。
  - 生きている MISS(g)/PENDING(g) に終端イベントが続かないまま、上限サイクルを越えた。
  - UNC_READ の保持中の `o_fill_start` (M.2.3)。同じ set に有効な MSHR エントリが 2 つ (M3)。
  - kill 済みの owner への XlateResp。epoch が一致しない walk の install。
  - 同じサイクルの TLB への install と無効化の両方が同じエントリに効いた。
- `o_perf` に出す機構: RETRY の理由別、HOLD、attach、critical-word 早期完了、back-to-back 受理、bank 衝突 (M3)、WAIT_LAUNCH のサイクル (M3)、TLB miss、walk の開始、合流、epoch による install の棄却、D 更新の要求、A/D 書き込み。どれも少なくとも 1 つのゲートで 0 より大きくなること (§5.15)。WAIT_LAUNCH は旧コアでは boot 全体で 14 サイクルしか入らなかったので、M4 で新コアの N=4 boot ができた時点から発火数を記録する。

---

## §S SoC とプラットフォーム

本章は統合 SoC `heliodor_soc_smp`、PMA 領域表の値、L2/mem_ctrl/bus から見たコアの外部契約、時刻と割込みと観測の配線を定める。L2、mem_ctrl、memory_bus、CLINT、PLIC、UART の内部ロジックは再利用し、本章が足すのは本章に書いた追加と変更だけである。dcache 側から見た L1↔L2 の義務は §M.4、検証が要求するパラメータとポートの一覧は検証計画 §2.1 が持ち、本章はそれを再掲しない。旧コアの行番号は `b0f4668` のもの。

### S.1 統合 SoC

- 【決定】`heliodor_soc` を削除し、`heliodor_soc_smp` を `N_HARTS>=1` で使う 1 つの SoC にする (D3)。M1a の作業である。パラメータは `CORE` (enum `V14`/`W2`/`W4`)、`N_HARTS`、`PMA_REGIONS` (S.2)、`MTIME_SRC`/`MTIME_DIV` (S.5)、`RESET_PC`。MD で `DM_BASE` (debug memory の base、§D.7) を足す。DM は新コアの枝には常にあり、有無の knob は持たない。V14 の枝には DM が無く、APB のポートは `pready = 1`、`prdata = 0` を返す (§D.17)。
- `CORE` は generate-if でコアを選ぶ (D6、§3.6)。V14 枝は現在の SoC の配線をそのまま保つ (PA[31] による DRAM デコード、`o_imem` の tb 供給、I slot の DRAM 固定)。V14 のゲート結果を動かさないためである。新コアの枝では、アドレスのデコードを `pma_pkg::pma_check(PMA_REGIONS)` の 1 か所で行う (§5.11 PM1)。
- コアとの接続は §4.5 の外部ポート群だけである。D read slot と I read slot は hart ごとに 1 本ずつ (S.3)、write channel と coherence 入力は再利用 dcache の既存仕様、割込みは CLINT と PLIC からの pin、時刻は `i_mtime` である。
- `N_HARTS=1` で幅 0 の信号が生じないように、hart 番号の幅は `idx_w` 相当の helper で作る (§5.1)。

### S.2 PMA 領域表とプラットフォームマップ

所有者: 表の値は §S、型と評価関数は `pma_pkg` (§5.11)。harness ごとの表 (`MAP_BOOT`、`MAP_ARCH`、`MAP_LITMUS`) の置き場所と違いは検証計画 §2.2 にある。下表は boot 系 (`MAP_BOOT`) のプラットフォームマップで、現在の SoC のデコード (`heliodor_soc_smp.veryl:138-146`) と DTS (`test/linux/dts/heliodor.dts`) から取った値である。

| 領域 | base | PMA の大きさ | DTS の reg | target | cacheable | coherent | executable | idempotent | io_ordered | amo | misaligned_ok | pte_ok | cbo_ok |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ROM | 0x0000_0000 | 16 KiB | (無し) | ROM | 0 | 0 | 1 | 1 | 0 | NONE | 0 | 0 | 0 |
| CLINT | 0x0200_0000 | 64 KiB | 0x10000 | IO | 0 | 0 | 0 | 0 | 1 | NONE | 0 | 0 | 0 |
| PLIC | 0x0C00_0000 | 4 MiB | 0x1000_0000 | IO | 0 | 0 | 0 | 0 | 1 | NONE | 0 | 0 | 0 |
| UART | 0x1000_0000 | 4 KiB | 0x100 | IO | 0 | 0 | 0 | 0 | 1 | NONE | 0 | 0 | 0 |
| DRAM | 0x8000_0000 | 32 MiB | 0x1FFF000 | DRAM | 1 | 1 | 1 | 1 | 0 | FULL | 1 | 1 | 1 |
| DM code (MD) | `DM_BASE` (0x0000_4000、U38) | 4 KiB | (無し) | DEBUG | 0 | 0 | 1 | 1 | 0 | NONE | 0 | 0 | 0 |
| DM data (MD) | `DM_BASE` + 0x1000 | 4 KiB | (無し) | DEBUG | 0 | 0 | 0 | 0 | 1 | NONE | 0 | 0 | 0 |

それ以外の PA はすべて hole であり、アクセス fault になる (§5.11 PM4)。DM の 2 領域は `MAP_BOOT`、`MAP_ARCH`、`MAP_LITMUS` のすべてに入れ、Debug Mode の外からのアクセスは target DEBUG の規則でアクセス fault になる (§D.8)。DTS と `sail.json` には載せず、PM6 の照合は target DEBUG の領域を外す。

- 表の不変条件 (所有者 `pma_pkg`。elaborate 時に const 関数で検査し、PM6 の照合スクリプトでも検査する): 各領域は 4 KiB 以上の 2 の冪の大きさで、その大きさに自然整列している。領域は重ならない。`executable=1` ならば `idempotent=1` (§F.6 IC5)。`pte_ok=1` ならば `cacheable=1 && coherent=1` (§M.8.3)。`amo != NONE` ならば `cacheable=1`。
- 旧コアとの差: 旧 SoC は UART を PA[31:28]==1 の 256 MiB の窓で、CLINT と PLIC を PA[31:24] の 16 MiB の窓でデコードし、PA[63:32] を見ない。新コアの枝では上表の大きさだけが backed で、残りは hole になる。旧コアは ROM を hole に置き、`PMA_FAULT=0` で hole 判定を切っていた (検証計画付録 B の B42)。
- PLIC の大きさは、hart あたり 2 context で 8 hart まで (`heliodor_soc_smp.veryl:660`) のレジスタを覆う 4 MiB とする。DTS の reg (0x1000_0000) はこれより大きく UART と重なっている。【M1a で決定】DTS を表に合わせて直すか、PM6 の照合を「DTS のノードの base が領域の base と一致し、デバイスが実装するレジスタがすべて領域に入る」に緩めるか: DTS を直すと boot イメージを作り直し、V14 の cy の基準値も取り直すことになる。推奨は照合を緩めて DTS は直さないことで、差は表の備考として残す。DRAM の DTS の reg が 4 KiB 短い件も同じ扱いにする。
- 【決定】領域の最小単位を 4 KiB にする。理由: `ifu` は fetch block ごとに `pma_check` を 1 回評価し (§F.5)、`mem_pipe` は line 跨ぎの hi 側を同じ page なら再翻訳しない (§L.15)。どちらも、page の中で PMA の属性が変わらないことを前提にしている。UART の 0x100 のように実際のデバイスが小さくても、領域は 4 KiB にする。

### S.3 mem_ctrl の slot プロトコル (コアの外部契約)

L1 から見た mem_ctrl の read channel の規約を、コアの外部契約としてここに固定する。出典は `mem_ctrl.veryl` の先頭のコメント (`:1-60`) である。L1 側が守る義務の一覧は §M.4 にある。

- slot: hart ごとに `SPH = 2` 本 (D 側 1 本、I 側 1 本)。番号は slot-major で、slot `h` が hart h の D、slot `N_HARTS + h` が hart h の I である (`heliodor_soc_smp.veryl:437-447`)。
- DRAM の line 読み (`i_hdram=1`): 要求 `{i_hreq, i_haddr, i_hrfo, i_iread}` を受理するとき、mem_ctrl は 1 サイクルの `o_hgrant` (ACCEPT) を出す。その後、L2 を lookup し、他 hart が所有していれば recall を待ち、L2 の hit なら `HIT_WAIT`、miss なら `DRAM_WAIT` と gather の後に、`o_hgrant` を 8 サイクル連続で立てる (STREAM)。STREAM の各サイクルの `o_hrdata` は、そのサイクルに要求者が `i_haddr[5:3]` で指した dword である (critical-word-first)。grant の状態 `o_hexcl` (E/M か S) は完了時に有効である。同じ line への accept は直列化される。
- 非 DRAM の読み (`i_hdram=0`): legacy の single-beat。要求は memory_bus の read channel にそのまま通り、grant のサイクルにデータが返る。デバイスの read enable は grant のサイクルに 1 回だけ立つ。【決定】(M2、U28) 新コアの枝では、D と I の両 slot で `i_hdram` を要求者の属性 (line 取引なら 1、uncached の 1 beat なら 0) から作り、DRAM の番地への single beat もこの経路で読む (§5.11 PM7)。理由: 修正前の SoC は D slot の `mc_dram` を PA[31] で決めていたので、DRAM 内の uncached の読み (Svpbmt NC/IO) が line 取引として扱われ、accept のサイクルの `o_hrdata` を取り込んでいた。mem_ctrl は hart の bus grant を I slot より先に D slot に与える。V14 の枝は従来どおり。
- 【決定】(M4 手順 7) `i_hunc=1` の読み (DRAM の番地への uncached 1 beat): L2 directory が所有者を示す間は `o_hhold` で beat を bus から外し、所有者 (自 hart を含む) を recall してから `ST_UNC` で読む。詳細は §5.11 の U28。
- `i_iread=1` の読み: coherent だが directory に sharer として数えない読み。owned な line は recall してから読み、L2 には install しない (S.6)。
- write channel: posted な 1 サイクルの line 書き込み (8 dword lane と lane ごとの strobe、WB フラグ)。他 hart が所有する line への WB 以外の書き込みは、SoC の write-grant veto で recall が済むまで待たされる。
- coherence: `probe` と `probe_ack` (pin による延期は 64 サイクル以内)、directory から来る precise な `inv`/`inv2`。
- 不変条件 (所有者 mem_ctrl と L1。§M.4 と同じ): accept の grant は必ず L1 の fill の開始と一致する。要求者は accept まで要求を保持し続ける (落とすと 64 サイクルの aging がリセットされる、3da1aa2)。STREAM の beat の受理を自分の要求で gate しない (9d9f013)。

- 【決定】(D11) 以上は L1 から mem_ctrl への内側の契約で、MM の後も変わらない。変わるのは mem_ctrl の外側 (DRAM 側の `o_mem_*` と write の外部ポート) で、新コアの枝では AXI4 になる (§MM)。

### S.4 I read slot の非 DRAM ルーティング (M1a の前提作業)

- 現状: SoC は I slot の `mc_dram` を `1'b1` に固定している (`heliodor_soc_smp.veryl:447`)。I slot は常に DRAM の line 読みであり、ROM からの fetch は `o_imem` のパススルーで tb が直接返している (`tb/test_soc_smp_linux_boot.veryl:132-137`)。新コアは `o_imem` を持たない (§4.5) ので、このままでは ROM から 1 命令も fetch できない。reset PC が ROM にある boot 系 (GL-B、GB1) と smode_plic がすべて止まる。
- 【決定】新コアの枝では、I slot の `mc_dram` を要求者の属性から作る: icache の uncached fetch (§F.6 IC5) と `islot_arb` が出す single-beat 要求は `i_hdram=0`、line fill は `i_hdram=1` とする (PTE 読みは M2 から I slot を使わない、§M.5) (§5.11 PM7: line か single-beat かを決めるのは要求者の属性で、SoC のアドレスデコードではない)。`i_hdram=0` の I slot 要求は D 側の legacy 読みと同じく memory_bus の read channel を通し、ROM の読みデータは D 側の legacy 読みと同じ外部ポートから返す。V14 の枝は `1'b1` のまま保つ。理由: 外部メモリプロトコルを 1 つにする (D3) と、ROM fetch のためだけの別線 (`o_imem`) が不要になる。
- 時期とゲート: SoC 統合と同時に M1a で入れる。M1a の時点では新コアが無いので、SoC 単体の unit test (I slot に ROM 番地の single-beat 読みを出し、1 beat で値が返ること) で確かめる。M1b の rv64ui は ROM を使わない (`MAP_ARCH`) ので、端から端まで動くのは M2 の boot と smode_plic である。

### S.5 時刻、割込み、デバッグ入力、観測

- CLINT: 追加の入力 `i_tick_sel`/`i_tick` (§3.4)。`i_tick_sel=0` で従来の /10 prescaler、1 で `i_tick` のサイクルに mtime を 1 進める。SoC の `MTIME_SRC` は `CYCLE`、`INSTRET`、`EXTERNAL`、`OFF` の 4 値で、`MTIME_DIV` はその分周 (既定は `CYCLE` と 10)。値の意味と harness の対応は検証計画 §4.1 にある。
- (MD) CLINT に追加入力 `i_time_stop` を足す。新コアの枝では全 hart の `o_dm_stoptime` の AND を入れ、V14 の枝は 0 に固定する (§D.9)。`MTIME_SRC=INSTRET` の tick は `o_retire_dm` の印の付いた record を数えない。
- 【決定】`MTIME_SRC=INSTRET` の tick は、hart 0 の retire record (サイクル r の retire はサイクル r+1 に登録済みで出る、§C.2.7) から組合せで作り、そのサイクルの edge で mtime に入れる。tick の経路にレジスタを足さない。理由: 時刻の読みが retire 順位だけで決まるという論証 (検証計画 §4.1) は余裕が 0 サイクルである。op X がサイクル r に retire すると、record は r+1、mtime の更新は r+1 の edge、次の op Y が token を得るのは r+1、Y の `fu_sys` の受理は早くて r+2 である。tick に 1 段でもレジスタが入ると、Y は X の分の tick を見ずに読む。SoC は `MTIME_SRC==INSTRET` のとき `N_HARTS==1` と `MTIME_DIV ≥ COMMIT_W` を elaborate 時に検査する。
- 割込み: CLINT から hart ごとの timer と software の pin、PLIC から hart ごとの M と S の外部割込みの pin (hart あたり 2 context)。`i_ext_irq_src` は PLIC に足す外部ソースで、tb が smode_plic のパルスを入れる (既定 0)。ゲスト外部割込みは M5。【M5 で決定】GEILEN = 0 とし、ゲスト外部割込みのファイル (IMSIC の guest file) は持たない。hgeie、hgeip、hstatus.VGEIN は read-only zero で、SGEIP は立たない。ゲストへの外部割込みは hypervisor が hvip.VSEIP で注入する。理由: 旧コアも hgeip を 0 に固定しており、PLIC はゲストの context を持たない (AIA が無い)。GEILEN = 0 は特権仕様で合法である。
- デバッグ入力: hart ごとの `i_dbg_retire_limit_en/limit`、`i_dbg_irq_mask/allow` をコアへそのまま配る (§5.13)。harness が駆動しない限り 0。
- Debug Module (MD): `dm` の hart ごとの `haltreq`/`hartreset` をコアへ、コアの `o_dm_quiet`/`o_dm_stoptime` を `dm` と reset 木と CLINT へ配り、`dm_mem` を memory_bus の slave に、`dm_sba` を mem_ctrl の SBA の経路に置く。`ndmreset` は DM と APB 以外の reset 木に OR する。設計の正本は §D。
- 観測: hart ごとの `o_retire`、`o_irq_evt`、`o_perf`、`o_chk` をそのまま出す。`o_chk_io` は SoC 側の IO モニタ `chk_io_mon` の sticky flag で、照合規則は検証計画 §8 にある。V14 の枝では retire port が無いので無効である。
- M2 で SoC に入れたもの (新コアの枝。V14 の枝は変えない): `MTIME_SRC`/`MTIME_DIV` と retire 数で進む mtime (hart 0 の retire record の非 trap 数を累算し、`MTIME_DIV` ごとに CLINT の `i_tick` を 1 回。`MTIME_SRC=CYCLE` かつ `MTIME_DIV=10` 以外では `i_tick_sel=1`)、hart ごとの `i_dbg_retire_limit_en/limit`、`i_dbg_irq_mask/allow`、PLIC のソースに OR する `i_ext_irq_src` (bit 10 は UART)、device 側のアクセスの観測 `o_io_obs[2]` (`soc_pkg::IoObs`、[0] が読み、[1] が書き込み)、hart ごとの `o_core_perf` (`PERF_W` = 512 bit に 0 拡張した CorePerf、V14 枝は 0)、param `UART_WRCNT` (UART + 0x100 の読み出しが device 側の UART 書き込み回数を返す。試験用で既定 0)。新コアの枝では UART の読みデータを offset の byte lane に置き、書きデータを offset の byte lane から取る (V14 の枝は下位 byte 固定のまま)。
- 【決定】(M2) IO モニタ `chk_io_mon` は SoC には置かず tb のモジュールにし、SoC は `o_io_obs` だけを出す (`o_chk_io` は作らない)。理由: 照合の相手の retire record と PMA 表は harness が持っており、SoC に置くと SoC が checker のために `retire_pkg` の照合を抱える。

### S.6 coherent ifetch

- I 側の line fill は `i_iread=1` で出す (§M.5)。I-PTW の PTE 読みは M2 から port 0 を通って自 hart の dcache を読む (§M.5 の【決定】)。
owned な line は recall されてから読まれるので、自 hart と他 hart の L1D にある dirty な line も、要求の時点の最新値で I 側に届く。
- I 側の line は directory に載らないので、他 hart の書き込みでは invalidate されない。RISC-V の規約どおり、他 hart の store が自 hart の命令として見えるのは、自 hart が FENCE.I を実行した後である。
- FENCE.I に要るのは、自 hart の SB を drain すること (drain=1) と icache の invalidate だけである (§F.10)。旧 `COHERENT_IFETCH=0` の D$ flush sweep は持たない (D3)。
- 不変条件 (所有者 §S、L2 と mem_ctrl): `i_iread=1` の読みは、受理の時点で他の L1 が持つ dirty な値を返す。

### S.7 宣言された上限

| 上限 | 出所 | 値 |
|---|---|---|
| hart 数 ≤ 8 | mem_ctrl の `o_cadd_hart: logic<3>` と `o_inst_hart`、CLINT のデコード (`clint.veryl:33-34` の `logic<3>`) | N_HARTS ∈ {1, 2, 4, 8} |
| hart あたりの slot は 2 本 | `SPH=2` (D 1 本、I 1 本)。`SPH > 2` には `o_inst_hart = h as 3` (`mem_ctrl.veryl:1067`) の修正などが要る (§M.4) | `N_FILL=1` |
| PLIC のソース数 | DTS の `riscv,ndev = <31>` | 31 |
| (MD) SBA の slot | U33 の推奨 (a) では全 hart の D/I の後に 1 本。N=8 で 17 本になり、mem_ctrl の slot 番号 `logic<4>` (N_SLOTS ≤ 16、§M.4) を導出幅に直す必要がある | 1 本 |

MD の行を除き、どれも §3.4 に載っている。

### S.8 マイルストーンごとの範囲

| M | §S が出荷するもの |
|---|---|
| M1a | SoC の統合 (`CORE=V14` の枝だけ)、S.1 のパラメータ、S.4 の I slot ルーティング、CLINT の tick 入力、`MAP_BOOT`/`MAP_ARCH`/`MAP_LITMUS` の表と PM6 の照合スクリプト、S.2 の DTS の扱いの決定 |
| M1b | `CORE=W2/W4` の枝 (新コアの instantiate と `pma_check` によるデコード) |
| M2 | 新コアでの boot と smode_plic (ROM fetch、割込みの pin、`i_ext_irq_src`)、`chk_io_mon` の有効化。済み: S.5 の M2 の追加と U28 の single beat (S.3)。smode_plic の新コア枝は ROM ではなく DRAM から走らせる (検証計画 §2.4) |
| M4 | PLIC claim の競合の directed test (検証計画 §8) |
| MM | 新コアの枝の DRAM 側ポートを AXI4 master に置き換える (§MM)。`mem_ctrl` の read gather と write path をハンドシェイクで駆動する。ROM と MMIO のデコードは SoC に残す。V14 の枝は旧ポートのまま |
| MD | DM (`dmi_apb`、`dm`、`dm_mem`、`dm_sba`)、APB のポートと `i_dm_rst`、`DM_BASE` と DM の PMA 領域、ndmreset と hartreset の reset 木、CLINT の `i_time_stop`、mem_ctrl の SBA の経路 (U33)、`o_dm_obs` (§D) |
| M6 | V14 の枝の削除 |

---

## §V ベクトルユニットの統合

本章は M5 で行う VU (RVV 1.0, VLEN=128, ELEN=64) の統合を定める。旧コアの `vector_unit` (3,044 行) と `vrf` を内部ロジックごと再利用し、新コアとは明示した契約だけで接続する。旧コアの行番号は `b0f4668` のものである。

### V.1 範囲と M5 までの扱い

- VU は「oldest token を持つ op としてだけ動く in-order コプロセッサ」とする。VRF は rename しない。vector op は IQ にも LQ/SQ にも入らない。ROB エントリを 1 つ持ち、VU の dispatch FIFO に入る。
- 【決定】M1-M4 の新コアは VU を持たない。`decode` は OP-V と vector の load/store encoding をすべて `NONE` + illegal (cause 2) にする。理由: M4 までのゲート (rv64ui..., ACT4、5.15/SMP boot) は V を使わない。V を使うのは、旧コアの default suite に入っている 20 本の `test_arch_v*` (`tb/test_arch_common.veryl`) だけであり、新コア用のハーネス (D3) ではこれらを M5 まで外す。旧コアで不正な OP-V が head で wedge した経路 (§5.5) は、M1 の時点で構造的に存在しない。
- csr の misa.V は M5 まで旧コアと同じ値のままにする。V を検出して使うソフトウェア (7.1+V boot) は M5 まで回さない。

### V.2 構成と VU への変更

| モジュール | 由来 | 役割 |
|---|---|---|
| `vector_unit` | 再利用 (M5 で下記 4 点を変更) | dispatch FIFO (8 エントリ)、作業用 vtype/vl、要素直列の各 FSM、専用の `fpu_wrap` と `int_divider` |
| `vrf` | 再利用 (変更なし) | 32×128 bit。読出は組合せ、書込は登録。読み書きするのは VU だけ。`vector_unit` と並べて top で instantiate する |
| `vu_adapter` | 新規 | alloc、exec 許可、scalar オペランド、完了、側帯、kill、事前検査、観測 (V.3) |
| `vu_mem_adapter` | 新規 | VU の要素アクセスを memory pipe 0 と `sb` に載せる (V.4) |

【決定】M5 で `vector_unit` の契約 (ポートと年齢の扱い) に入れる変更は、次の 4 点だけとする。理由: §3.4 の VU 上限のうち、窓の大きさと年齢計算に関わるもの (ROB_IDX_W ≤ 8, ROB_N = 2^k) を消し、ROB head 番号を配らない (§5.2) ために必要な最小限である。これとは別に、VU 内部の適合性の修正 (V.9 の G5、G8、場合により G7) を同じ凍結の後に入れる。

| # | 変更 | 置き換える旧仕様 |
|---|---|---|
| VM1 | FIFO のタグを `RobTag` にし、`i_flush`/`i_squash_en`/`i_squash_idx` を `i_kill: Kill` 1 本に置き換える。エントリは `killed(i_kill, tag)` で落とす。 | `fifo_rob - i_rob_head_idx` による年齢計算 (`vector_unit.veryl:2589-2593`)。2 の冪の ROB と ROB head 番号を前提にしていた。 |
| VM2 | `i_rob_head_idx` を exec 許可 `i_exec: {valid, tag: RobTag}` に置き換える。`at_head = i_exec.valid && h_tag == i_exec.tag`。FIFO head の `o_head: {valid, tag, vtype_dep, is_fp}` を出力に足す。 | `at_head = h_rob == i_rob_head_idx` (`:2377`)。 |
| VM3 | 専用 `u_vfpu` の owner 幅を `ROB_IDX_W` から切り離し、固定幅にする。【決定】(M5) 5 bit (要素番号の下位 5 bit) とする。理由: `fpu_wrap` の owner は `pipeline_pkg::CdbBus` の 5 bit の `rob_idx` に出るので、それより広くできない。owner に要るのは「連続する要素で値が変わること」だけである。 | `fp_elem[ROB_IDX_W-1:0]` で `fp_elem: logic<8>` (`:925, :2272`)。ROB_IDX_W > 8 が elaborate できない。 |
| VM4 | `o_wb_req` (head op に完了待ちの結果がある) と `o_wb_rd` (その完了が scalar rd を書く) を出力に足す。どちらも `i_cdb_free` には依存しない。 | 完了の要求は外から見えず、`i_cdb_free` を組合せで受けて即座に発火していた (`:2373-2477`)。 |

- VM1-VM4 と V.9 の VU 内部の修正は、追加だけでは済まない変更である。§4.4 に従い、M5 で変更を入れる前に `src/v14/v14_vector_unit` へ凍結コピーを取り、旧コアはそちらを使う。受入条件は dhrystone/coremark のビット一致と、旧コアでの 20 本の V テスト。
- パラメータは `MEM_PIPE=0`、`VINT_PIPE=1`、`PRF_W=PREG_W` (§3.2 の共通幅) とする。`VFP_PIPE`、`VALU_PIPE`、`VFP_EX_PIPE` は出荷時の値のまま VU 内部に残す。VU は §2.1 P4 (knob 0 個) の対象外の再利用モジュールとして扱い、cold-reader gate も `vu_adapter`/`vu_mem_adapter` のヘッダだけに適用する。
- `vector_pkg` (VLEN=128) と `decoder` の vector 部は変更しない。vector の合法性検査は新しい `decode` に置く (V.6)。

### V.3 `vu_adapter` の契約

```veryl
struct VuAlloc {                     // dispatch -> vu_adapter, one per rename group
    valid: logic, tag: RobTag, op: vector_pkg::VecOp, insn: logic<32>,
    src1 : PReg, src2: PReg, fsrc1: PReg,  // renamed int rs1, int rs2, fp rs1 (unused ones ignored)
    dst  : PReg, has_rd: logic,            // vset*/vmv.x.s/vcpop/vfirst (INT), vfmv.f.s (FP)
}
struct VecSide {                     // rides the completion packet, held in commit.vec_pending
    vcfg_v: logic, vtype: logic<64>, vl: logic<64>,       // vset*, fault-only-first trim
    vstart: logic<64>,                                    // faulting element on trap, else 0
    fflags: logic<5>, vxsat: logic,
    vrf_wcnt: logic<8>, vrf_hash: logic<64>,              // section V.7
}
struct VuDone { valid: logic, tag: RobTag, exc: exc_pkg::ExcRec, side: VecSide, data: logic<64> } // to rob and commit
```

| # | 契約 (所有者) |
|---|---|
| VA1 | alloc (`dispatch`): rename group の中で最初の VEC lane だけを VU に割り当てる。2 つ目の VEC lane の手前で group を切る (§5.3 R4 の部分受理、予算 `VQ`、§3.2 の「群あたり 1」)。VU の credit は FIFO の登録済み空き (`o_alloc_rdy`) である。最初の VEC lane は prefix の one-hot で選び、lane 番号で特例を書かない (R4)。割り当ては ROB の割り当てと同じサイクルに行い、kill のサイクルには行わない (T2)。 |
| VA2 | exec 許可 (`vu_adapter`、許可の生成は `commit`、タグは `rob`): VU が FIFO head の作業を始めてよいのは、`i_exec.tag` が head のタグと等しいときだけ。M1-M5 では exec 境界 = oldest token とし、`i_exec.tag = rob.oldest.tag`、`i_exec.valid = nonspec_ok \|\| exec_q` とする (§5.12, I5)。この信号には「exec 境界」として名前を付け、将来の緩和 (V.8) を `vu_adapter` 内の局所変更にする。`exec_q` は §5.13.1 の started latch の VU 版である: `nonspec_ok` かつ `o_head.tag == rob.oldest.tag` のサイクルを開始点とし、その edge で `exec_q` を立てて `o_started` を出し、その op が retire するか自分の trap で full kill されるまで保持する。開始後の要素要求は token ではなく `exec_q` で出す (§5.13.1 IR1)。保持がないと、開始後に割込みが pending になった時点で token が止まり (I4)、VU が途中で止まったまま head が retire できずに固まる。 |
| VA3 | scalar オペランド (`vu_adapter`, `prf`): VU が読む scalar source はすべて `prf_done=1` でなければならない (§5.7)。`busy_table` の `prf_done` は、この最初の消費者と同時に M5 で作る (§5.7、§X.4)。M5 ではこの条件は VA2 から構造的に成り立つ。head より古い producer はすべて retire 済みであり、retire した op の値は PRF にあるからである。`vu_adapter` は exec 許可の条件に `prf_done` の項を入れ、その項が許可を止めた回数を `chk_vu` で数える (0 であるべき)。`prf` への要求: ROB に完了を記録したサイクルの次のサイクルからは、その値が PRF の読出ポートで見えること。VU の CDB snoop 入力は 0 に、`i_alloc_scalar_ready` は 1 に固定する (head でしか動かないので snoop は要らない、§3.4)。読出ポートは VU 専用に int 2 本と fp 1 本を足す (§3.2 の表に M5 からの追加として記載)。 |
| VA4 | 完了 (`vu_adapter`, `rob`, `wb_resv`): 完了は `rob` の VU 専用完了入力 `i_vu_done` (予約済み、調停なし) に `VuDone` を出して行う。これは §C.1.3 が認める 2 種類の完了入力の 1 つで、`rob` のヘッダに宣言する。scalar rd を書く op (VM4 の `o_wb_rd`、1 サイクル op だけ) は、wbm0 の HOLE_FILL 枠を登録済みの予約表から予約する。その枠のサイクルに `i_cdb_free=1` を返し、PRF への書込と完了を同時に行う。【決定】(M5) PRF への書込は pair packet (`WbPacket.pair=1`、完了を伴わない) として WB ポートに出し、完了は `VuDone` だけが行う。retire record の rd の値は `VuDone.data` で運ぶ。理由: 1 つの op を 2 つの入力で完了させない (`chk_rob` bit 1)。rd を書かない op は `o_wb_req` のサイクルにそのまま完了する。`i_cdb_free` は予約表と `o_wb_req/o_wb_rd` だけから作り、同じサイクルの issue へ組合せで戻る経路を作らない。 |
| VA5 | 側帯 (`commit`): `VecSide` は packet に載せて運び、`commit` の `vec_pending` レジスタ 1 本に置く。1 本で足りる理由: VEC は `nonspec=1, alone=1` なので、完了済みで未 retire の VEC op は常に高々 1 つしかない (F6 の `sys_pending` と同じ論法)。retire 時に適用し、full kill で捨てる。例外 (`ExcRec`) は `VuDone.exc` として `rob` に渡し、保持の方式は §C に従う。 |
| VA6 | kill (`vector_unit`): VM1 により dispatch FIFO は §5.4 の消費者になる。部分 kill が実行中の op を消すことは無い。実行中の op は最古であり、`keep` と等しいかそれより古いからである。full kill は、その op 自身の trap/flush でしか起きない (I3)。 |
| VA7 | 事前検査 (`vu_adapter`): `o_head.vtype_dep=1` で csr の `vtype.vill=1` の場合、または `o_head.is_fp=1` で SEW が 32/64 以外の場合は、VU に exec 許可を渡さない。代わりに illegal (cause 2) 付きで `VuDone` を出す。retire の TRAP による full kill で FIFO から消えるので、VM2 の `o_head` 以外に VU 側の変更は要らない。【MI 手順 4a で改訂】`is_fp` を `sews` (その op が合法な SEW の集合、bit k が SEW 8<<k) に替え、`vstart_max` (その op が始めてよい vstart の上限) を足した。illegal の条件は、vill、`sews` に無い SEW、`vstart > vstart_max` の 3 つである。`sews` は vector FP で 32/64、2*SEW の側を持つ FP op と整数 op で 32 以下 (FP は 16 の変換を含む、下の V.9)、vzext/vsext で元の EEW が 8 以上になる SEW、それ以外は全部。`vstart_max` は load/store でその op の要素数 - 1 (VLMAX、whole-register は NREG*VLEN/EEW、mask は VLEN/8)、vset* で 255、それ以外は 0。【MI 手順 4c で改訂】illegal の条件に 4 つ目として「register group の規則に反する」を足した。判定は新しい組合せの leaf `vu_grp_chk` が `VuHead.insn` と csr の vtype から行い、`vu_adapter` が instantiate する (`VuHead` の struct は変えない)。規則は V.9 の G15 の行。 |
| VA8 | 観測 (`vu_adapter`): VU の `o_vd_wen/o_vd_addr/o_vd_data` から、その op の VRF 書込回数と hash を作り、`VecSide` に入れる (V.7)。設計論理には戻さない。 |

### V.4 `vu_mem_adapter` と memory pipe 0

- 【決定】VU は `MEM_PIPE=0` で instantiate する。理由: `MEM_PIPE=1` の FETCH/ACCESS の 2 相は旧コアの M-stage のタイミング (無条件捕捉と、直前の要素の dcache 再読出が hit すること) に依存している (`vector_unit.veryl:35-43, 2752-2763`)。`MEM_PIPE=0` なら契約は「要素ごとに `i_mem_ready` か `i_mem_fault*` まで要求を保持する」だけになる。ただしこの arm は `a21c499` 以降に一度も動いておらず、`VINT_PIPE=1` と組み合わせた形 (`MEM_PIPE=0, VINT_PIPE=1`) は一度も動いたことがない。そこで M5 の最初の作業として再検証する (V.11)。
- 要素要求の受け方: `o_mem_active` は VU の状態と VRF の v0 読出から組合せで作られる。adapter は要素を要求レジスタに 1 回だけ取り込み、VRF からポートへの組合せ経路を切る。未完了の要素は常に高々 1 つで、MemTag は `{client: VU, id: 1 bit の世代, rob: その VEC op の RobTag}` とする (§5.9)。
- 【決定】VU は port 0 の生の client ではなく、memory pipe 0 の issue 段に入る client とする。理由: 要素アクセスには、AGU の pointer mask、DTLB lookup、`pmp_check`、`pma_check` が必要だからである。これらは memory pipe ごとに 1 つずつあり (§5.10)、VU 専用の lookup ポートを足すと MEM_W の軸の外に TLB ポートが増える。issue 枠は `mem_port_arb` が登録済み状態から 1 サイクル前に予約し、memory IQ はそのサイクルに pipe 0 を選ばない (MP3)。VU は port 0 の HEAD クラスの普通の要求者で、他のクラスと round-robin で並び、優先はしない (§L.14 の【決定】)。VU の待ちにも他の要求者の待ちにも MP4 の上限 B が適用される。【決定】(M5) `mem_port_arb` では VU を NP (非 pipe client) の 1 つにせず、HEAD pipe だけにある 5 番目のクラス VU とする (NEW、LQ、SQ、NP、VU の round-robin、B = 4)。理由: NP は空の slot を m2 で port に出すだけで、翻訳と検査を通らない。VU の要素は再発行と同じく m0 に入る。VU の pass は WB slot を予約しない。
- DTLB miss の扱い (M5 の実装): walk の要求が受理され、その walk の `PtwEvent` がまだ来ていなければ、pass は `XPARK` を返し、adapter はその page の event を待って要求し直す。受理されなかったか event が既に来ていれば `RETRY` を返す。adapter が owner の walk が fault したら、`XlateResp` の `ExcRec` で要素を終える。D bit を立てる walk は、VEC op が開始済みなので token 無しで nonspec として要求する。
- VU client に対して `mem_pipe` が行う処理と行わない処理:
  - load は forward 判定と load 整形を行わず、生の 128 bit を返す。dword の選択は adapter が行う。応答の扱いは MP2 に従う: HIT ならその場で返し、MISS なら `fill_id` に park して FILL_CRIT/DONE/ABORT で再 issue し、RETRY なら再 issue する。
  - store は翻訳と PMP/PMA 検査だけを行い、dcache には要求を出さず、PA と属性を返す。
  - TLB miss のときは VEC op の RobTag を owner として `ptw` に要求を出し (§5.10 X4 が VU を要求者として認める)、walk の owner として XlateResp を受けるか、合流した waiter として `PtwEvent` を受けて lookup をやり直す (§5.10 X2)。
- 【決定】vector store の要素は `sb` に push する。push には VU 専用の入力 `sb.i_vu_push {pa, data<64>, strobe<8>}` を使い、`sb` に空きがあれば受理する。受理したサイクルを、その要素の `i_mem_ready` とする。理由: drain を `sb` の head だけが駆動するという「駆動者 = 持ち主」の構造 (MP7) を保てる。若い scalar load も、要素を `sb` から forward できる。要素を push してよいのは、op が exec 許可を得て取り消せなくなった (I3) 後なので、`sb` に「commit 済み」と同じ意味で入れてよい。`commit` は VEC op が head にある間は store を retire しないので、push 入力は排他になる。この排他は `chk_vu` で検査する。
- fault: 翻訳、PMP、PMA で生じた `ExcRec` (cause 5/7/13/15/21/23、tval、gpa、gva) を adapter が latch し、VU には `i_mem_fault`/`i_mem_fault_st` だけを渡す。VU は fault した要素で FSM を止め、`vstart` を出す。adapter は自分の `ExcRec` を `VuDone.exc` に入れる。これで旧コアの「PMP fault を落とす」「G-stage の cause と htval を live な MMU から拾う」の 2 つの穴 (`heliodor_core.veryl:5249, 6540-6547`) が構造的に消える。
- 【決定】EEW に自然整列していない要素は、adapter が要求を出さずに address-misaligned (load は cause 4、store は cause 6) とする。理由: RVV 1.0 は要素ごとに「転送するか、misaligned 例外か」を実装に任せている。旧コアは dword の中で黙って切り詰めていた (`vector_unit.veryl:1982-2001`)。
- NC/IO 領域への要素アクセスは §5.14 の【M5 で決定】に従う。fault 案を採った場合は、PMA の `cacheable=0` を検出した時点で access fault (cause 5/7) とする。
- 開始条件 (`sb` が所有): VU の `i_mem_idle` には `vu_mem_ok = sb.o_ordering_empty` を与える。MP7 により `ordering_empty` は `atomic_unit` の待ち行列を含む。これで旧 `vu_mem_idle` の欠けていた項のうち ASQ の項 (`heliodor_core.veryl:11324`) が入る。もう一方の LSR の項は不要になる。応答がタグで帰属し、ポートのアドレスを他者が上書きする経路が無いからである (MP2, MP3)。
- 【決定】VU は port 0 を占有しない。旧コアの `o_mem_port_req` による scalar load/AMO の issue 停止はやめ、この信号は `o_perf` の event にだけ使う。理由: 順序の正しさは V.5 の規則で保たれ、ポートの排他は不要である。占有をやめれば、待ちの間に `atomic_unit` が drain のために port 0 を必要としてデッドロックする形も生じない。

### V.5 メモリ順序の規則

| 関係 | 規則 | 所有者 |
|---|---|---|
| 古い scalar store → vector load | 古い store は retire 済みで `sb` にある。VU は最初の要素の前に `vu_mem_ok` を待つ。VU の load は forward しない。 | `sb`, `vu_mem_adapter` |
| 古い no-return AMO (待ち行列にある) → vector アクセス | `ordering_empty` は `atomic_unit` の待ち行列を含む (MP7)。旧コアの穴 (推定) を閉じる。 | `sb`, `atomic_unit` |
| 古い vector store → 若い scalar load | vector store の retire で RETIRE_FLUSH(NEXT_PC) をかけ、若い op をすべて再実行する。再実行した load は、`sb` からの forward か、drain 後の dcache から新しい値を得る。 | `commit` |
| 古い vector load → 若い scalar load (SMP の CoRR) | `lq` の CoRR line scan は、inv を受けた完了済み・未 retire の load を poison する。その条件を「同じ line のより古い load が LQ にいること」に依存させない。vector load は LQ にいないからである。 | `lq` |
| 古い vector op → 若い scalar store | 若い store は VEC op の retire まで SQ に留まる (commit 前)。 | `sq`, `commit` |
| vector → vector | VU の中で in-order に、1 op ずつ実行する。 | `vector_unit` |
| vector load の実行中の若い scalar load | pipe 0 で交互に実行してよい。cfg_w4 では pipe 1 も使える。旧コアの port 占有 (Rule A 違反) はやめる。 | `mem_port_arb` |

FENCE との関係は通常の規則で足りる: vector store の要素は `sb` に入るので、後続の FENCE の `drain` が待つ対象に含まれる。

### V.6 commit 規則と OpClass

§5.5 の VEC 行を次のように確定する。

| フィールド | 値 |
|---|---|
| `fu` / `nonspec` / `alone` | `VEC` / 1 / 1 |
| `drain` | 0。順序は V.4 の開始条件で取る (retire 時ではなく実行開始時に待つ)。 |
| `flush` | vector store (unit-stride、strided、indexed、segment、whole-register) は `NEXT_PC`、それ以外は `NONE`。vset は flush しない。decode が vtype に依存しないからである。 |
| `effect` | すべての VEC op: `VS_DIRTY`, `VSTART`。vset* と fault-only-first: `VCFG`。vector FP: `FFLAGS`, `FS_DIRTY`。vfmv.f.s: `FS_DIRTY`。固定小数点: `VXSAT`。【決定】(M5) `Effect` に足すビットは `vs_dirty` と `vstart` だけとする。`VCFG` と `VXSAT` は `VecSide` の `vcfg_v` と `vxsat` がそのまま条件になる (vleff が vl を切り詰めたかは実行するまで分からないので、decode のビットでは表せない)。vector FP は OPFVV と OPFVF の命令 (funct3 001、101) とする。 |
| `budget` | `VQ`。scalar rd を書く op はさらに `INT_RD` か `FP_RD`。 |

- retire (C1-C3): VEC op は lane 0 で単独で retire する。retire[0] だけを条件に次を行う: `vcfg_v` なら csr の vtype/vl を書く。vstart を書く (成功時は 0)。fflags と vxsat を OR する。VS を Dirty にし、`FS_DIRTY` を持つ op なら FS も Dirty にする。旧コアは vector の CSR 副作用を valid で gate していた (冪等なので安全だった) が、新コアは C3 に揃えて retire だけで gate する。
- TRAP: `VuDone.exc` があれば lane 0 で TRAP する。trap しても vstart を書き、それまでの VRF 書込は残る。これは §5.8 に書かれた唯一の例外である。
- full kill のときの VU の復元: VU は flush の時点で、作業用 vtype/vl を csr の commit 済みの値から読み直す。kill は retire の次のサイクルに登録済みで出るので (§5.4)、retire 済みの vset はその時点で必ず csr に反映されている。
- 合法性 (`decode`, §5.5): mstatus.VS=Off のとき、または V=1 で vsstatus.VS=Off のときは、vector op と vector CSR へのアクセスを `NONE` + illegal にする。vector FP op は、さらに FS=Off (V=1 では vsstatus.FS も) を検査する。reserved encoding (`vssubu.vi` など、`decoder.veryl:1186-1188`) も illegal にする。csr には追加だけの変更を入れる: `o_vsstatus_vs` の export と、`i_vs_dirty` 入力。
- 割込み: 【決定】実行を始めた VEC op には割り込まない (I3)。要素境界での割込み (vstart による再開) はしない。理由: VU は再開時に vstart を無視して要素 0 からやり直すので (V.9)、要素境界で割り込むと正しくない。その代わり、割込みの受付遅延の上限には最長の vector op が入る (V.10)。【MI 手順 4a で改訂】理由の前提が変わった: 算術は vstart≠0 で illegal にし、load/store (segment を除く) は vstart から再開する (V.9 の G7)。要素境界で割り込まないこと自体は変えない (受付遅延の上限は V.10 のまま)。【MI 手順 4c で改訂】segment の load/store も vstart から再開するようになった (V.9 の G7)。要素境界で割り込まないことは変えない。

### V.7 golden での可視性

- 【決定】`retire_pkg::RetireRec` に vector 用のフィールド `{vec_v, vrf_wcnt, vrf_hash, vtype, vl, vstart}` を足す。値は `VecSide` から取る。`vrf_hash` は、`(vd, data)` を書込順に畳み込む順序依存の 64 bit 関数で、`retire_pkg` に 1 つだけ置く。vector のメモリアクセスについては `mem_*` を 0 とし、比較の対象外 (MASK) にする。
- golden 側では、D1 の retire adapter が `b0f4668` の `u_vrf` の書込ポートを監視し、head の vector op の retire record にその hash を載せる。旧コアでも VU は head でしか書かないので、ある op の VRF 書込は、その op が head に来てから retire するまでの間に限られる。【決定】このフィールドは D1 パッチの最初の版に入れる。理由: パッチを変更すると golden の成果物をすべて作り直すことになる (D1)。
- 用途: lockstep の対象は 5.15 N=1 だけである (D4)。vector の trace diff は 20 本の V テストと 7.1+V boot のデバッグ道具であり、ゲートではない。新コアが直した既知の差異 (V.9) は、テストごとの allow-list で吸収する。

### V.8 ReOVE との比較

ReOVE (Kimura and Shioya, ISLPED '24) は OoO コアに vector を載せる方式で、vector 同士の並べ替えをやめ、vector と scalar の並べ替えだけを残す。完全な OoO 構成に比べて性能 -2.7 %、面積 -21.1 %、エネルギー -21.9 % と報告されている (Sniper、RiVec/FFT/SpMV、P670 相当の baseline)。

| 項目 | ReOVE | heliodor M5 |
|---|---|---|
| Constraint 1 (vector は古い命令を待つ) | 古い命令が「実行済み」になるまで待つ。wakeup matrix の列を立てて実現する。 | より強い: 古い命令が「retire 済み」になるまで待つ (exec 許可 = oldest token)。 |
| Constraint 2 (若い命令は vector を待つ) | 緩和する。若い scalar は vector を追い越せる。 | 同じく緩和する。若い scalar は issue・実行・memory pipe 0 を使える。ただし retire は追い越せないので、重なりは ROB_N で頭打ちになる。 |
| 規則 2: 古い scalar store → vector load | vector load が scalar LSQ を粗い粒度で検索し、hit したら store の書込後に再実行する。 | 古い store は retire 済み。`sb.ordering_empty` を待てば足り、LSQ の検索は要らない。 |
| 規則 3: vector → vector | FIFO と scoreboard で in-order。vector の rename はしない。 | 同じ (VU FIFO、VRF は rename しない)。 |
| 規則 4: 古い vector store → 若い scalar load | vector store が LSQ を line/page 単位で検索し、hit したときだけ flush する。 | 無条件に flush する (retire 時の RETIRE_FLUSH)。 |
| vector のメモリ経路 | cache と store buffer に直接アクセスする。vector LSQ は持たない。 | 同じ (load は pipe 0 経由、store は `sb`)。 |

Constraint 1 を強めたままにする理由【決定】:

1. 再利用する VU は head でしか動かない。
2. D5 は順序違反を commit 時の replay で回復する。このため、古い load は retire するまで「実行済み」とは言えない。「実行済み」を境界にすると、rename していない VRF への書込を巻き戻す手段が要る。

拡張の道筋 (どちらも Phase 15 の範囲外で、測ってから決める):

- (a) 規則 4 の精密化: vector store が line の範囲を `lq` の CoRR line scan に投入し、完了済みの若い load を poison する。無条件の flush は REPLAY に置き換わる。判断材料は、vector store による flush の回数と、それで再取得した op 数。
- (b) exec 境界の緩和: 「未解決の分岐、fault しうる op、replay しうる load」のうち最古のものを境界にする。VU は許可しか見ないので、変更は `vu_adapter` と境界の生成で閉じる。前提として VA3 の gate を論理に入れる。

### V.9 既知の RVV 適合性ギャップと M5 計画

| # | 旧コアの挙動 | M5 の計画 | 場所 |
|---|---|---|---|
| G1 | 不正・未実装の OP-V が head で wedge する (推定) | M1 から `NONE` + illegal。M5 でも未実装の encoding は illegal のまま。 | `decode` |
| G2 | VS=Off の op が実行されてから commit で trap する (VRF やメモリが書き換わる) | decode で合法性を検査する。(M5 の確認) `v_vs_off`。 | `decode` |
| G3 | V=1 で vsstatus.VS を見ない。VS=Off でも vector CSR へのアクセスが trap しない | decode で合法性を検査する。csr に `o_vsstatus_vs` を追加する。(M5 の確認) `v_vs_virt`。 | `decode`, `csr` |
| G4 | VS が Dirty にならない。vfmv.f.s と vector FP が FS を Dirty にせず、FS=Off も検査しない | `effect` で VS/FS を Dirty にする (V.6)。decode で FS を検査する。(M5 の確認) `v_vs_dirty` で、vector CSR (vstart、vxsat、vxrm、vcsr) への CSR 書込が VS を Dirty にしていなかったことが分かり、decode の `DecInfo.csr_vec` から CSR op の `effect.vs_dirty` を立てるよう直した。 | `commit`, `decode` |
| G5 | vill が強制されない。reserved bit や SEW > LMUL×ELEN を vill と判定しない | 強制は VA7 で行う。判定の修正は VU の vset 論理を直す (VM 群と同時に入れ、v14 は凍結コピー)。(M5 で実装) vtype の bit 63:8 のどれかが 1、または分数 LMUL で SEW > LMUL×ELEN のときも vill にする。(M5 の確認) `v_vill`。 | `vu_adapter`, `vector_unit` |
| G6 | 算術 op が vstart を 0 に戻さない | VEC op の retire で必ず vstart を書く (V.6)。(M5 の確認) `v_vstart`。 | `commit` |
| G7 | 再開時に vstart を無視し、要素 0 からやり直す | 【M5 で決定】7.1+V boot と V テストで、vstart≠0 で再開した回数を数える。0 なら上限として宣言し、0 でなければ VU を修正する。(M5 の測定) `vu_adapter` の event `vu.vstart_nz` (vstart≠0 で開始した op) は 20 本の V テストで W2、W4 とも 0。7.1+V boot の値を待って確定する。【M5 手順 3 で決定】7.1+V の N=1 boot (W2) でも 0 だったので、VU は直さず上限として宣言する (V.10)。(M5 の確認) segment の load/store は field を外側に回すので、segment の途中の fault で書く vstart は、それより前の segment の残りの field が済んだことを意味しない。`v_vpmp` に一時的に足した確認で、vlseg2e32 の field 0 の要素 1 の PMP fault は vstart 1 を書き、segment 0 の field 1 は読まれていなかった。再開は vstart を無視して要素 0 からやり直すので結果は正しい。G7 と一緒に上限として宣言する (V.10)。【MI 手順 4a で改訂】(ユーザ決定 (4)) やり直しをやめた。算術 (load/store と vset* 以外のすべての VU op。scalar move を含む) は vstart≠0 で illegal (cause 2、vstart は変えない) にする。RVV 1.0 が許す選択で、Sail の `vstart.zero_required` の `arith` と `scalar_move` (どちらも true) に一致する。load/store は vstart の要素から始め、それより前の要素は vd の古い値を残す (register の書込は読んだ要素の bit だけを古い vd と merge するので、追加の機構は要らない)。vstart が要素数 (VLMAX、whole-register は NREG*VLEN/EEW、mask は VLEN/8) 以上なら illegal (Sail の `vstart_out_of_bounds` = `Vstart_Illegal`)。vstart が vl 以上なら要素を読まずに完了して vstart を 0 にする。例外: segment の load/store は要素 0 からやり直すまま残す (field を外側に回すので、fault で書く vstart は前の segment の完了を意味しない。MI 手順 4c で要素を外側に回すときに直す)。(MI の確認) `mi_vstart` (W2/W4)。【MI 手順 4c で実装】segment の load/store を要素 (segment) を外側、field を内側に回すように直し、vstart の segment から再開するようにした。fault で書く vstart はその segment の番号 i で、i より前の segment の field はすべて済んでいる。segment i のうち fault より前の field は書かれたまま残る (RVV 1.0 が実装に任せている。Sail も同じく field を書きながら進む)。各 field はレジスタに届いた時点で、その要素の bit だけを古い vd と merge して書く (要素ごとの read-modify-write。segment でない load の register 単位の蓄積は変えない)。fault-only-first の segment は、segment i > 0 の fault で vl を i に切り詰める。これで G7 の上限は残っていない (V.10)。(MI の確認) `mi_vseg` (W2/W4): segment 1 の field 1 の fault の vstart 1 と segment 0 の完了、vstart 1 からの load と store の再開、strided と indexed の segment の fault、fault-only-first の segment の切り詰めと segment 0 の trap。 | `vector_unit`, `vu_adapter` |
| G8 | mask された要素と tail の要素に、load が 0 を書く (どちらの policy でも違反) | VU を修正する。ALU op と同じく、古い vd と merge する。(M5 で実装) load は書いた要素のビットを集め、レジスタの書込で古い vd (`o_vdold_addr` を load の書込先にする) と merge する。(M5 の確認) `v_vld_mask` (unit-stride、strided、indexed、segment、fault-only-first)。あわせて、途中の要素で trap した load がそのレジスタで読み終えた要素を書いていなかった (vstart より前の要素が済んでいない) ので、fault-only-first の部分書込 (`mem_trim_wr`) をすべての load に広げた (`v_vmisalign`、`v_vpmp`、`v_vgpf` で確認)。 | `vector_unit` |
| G9 | misaligned な要素を黙って切り詰める | address-misaligned 例外にする (V.4)。(M5 の確認) `v_vmisalign`。 | `vu_mem_adapter` |
| G10 | PMP fault を落とす。G-stage fault の cause/htval が誤る | port の `ExcRec` で報告する (V.4)。(M5 の確認) `v_vpmp`、`v_vgpf` (VS-mode と MPRV/MPV の M-mode)。 | `vu_mem_adapter` |
| G11 | VU のアドレスに pointer mask (Supm/Ssnpm) をかけない | `mem_pipe` 0 が VU client にも同じ関数をかける。(M5 の確認) `v_vpm` (Smmpm の M-mode、PMLEN16 と PMLEN7)。 | `mem_pipe` |
| G12 | reserved encoding (`vssubu.vi` など) を実行してしまう | decode で illegal にする。(M5 で実装) `decoder` が op に割り当てる OPIVV と OPIVI の funct6 のうち RVV 1.0 が予約しているもの (vrsub.vv、vmsgt{u}.vv、vsub.vi、vmin{u}.vi、vmax{u}.vi、vmslt{u}.vi、vssub{u}.vi)。golden の probe `b39_opv_ill` で旧コアが vssubu.vi を trap せずに実行することを確かめた。(M5 の確認) `v_opv_sweep` で、funct6 以外の field が予約されている 17 種 (vmv.v.* と vfmv.v.f の vs2≠0、vmv.x.s・vfmv.f.s・vcompress・mask 論理演算の vm=0、vfmv.s.f の vm=0 と vs2≠0、vid.v の vs2≠0、mask と whole-register の load/store の vm=0、vlm.v・vsm.v と whole-register store の EEW≠8) を trap せずに実行していたので、`decode` の `vec_rsv` に加えた。 | `decode` |
| G14 | vector の変換 (vfcvt 系) が `fpu_wrap` の変換経路 (付録 B の B49-B54) を使う | `fpu_wrap` を VU 専用に残すので (§X.8 の【決定】(M5))、M5 では直さない。G13 と一緒に M5 の後で判断する。【MI 手順 4a で実装】VU に `fp_cvt` を 1 つ置き、vfcvt/vfwcvt/vfncvt のすべてをそれで計算する (`u_vfpu` には発行しない。結果は COMPUTE の capture 相で取る)。丸めは frm (rtz 形は RTZ)。vfncvt.rod.f.f.w は RTZ で変換して、inexact なら LSB を立てる (round to odd。overflow は RTZ で最大の有限数になり、その LSB は 1 である)。frm が予約値 (101-111) のときの vector FP は decode で illegal にする (Sail の `valid_fp_op`)。(MI の確認) `mi_vcvt` (frm RUP/RDN の vfcvt/vfwcvt/vfncvt、rod、vfncvt.f.f.w の overflow、frm 5)、ACT の Vf32 101/101、Vf64 66/66 (手順 3 は 99、66)。 | `vector_unit`, `decode` |
| G13 | 未実装: vmv.s.x、vmv<nr>r.v、vmacc 系、vadc/vsbc/vmadc/vmsbc、vzext/vsext、vwmacc 系、strided/indexed/fault-only-first の segment | M5 では illegal として trap させる。実装するかどうかは M5 の後に判断する (下記)。【MI 手順 4a で実装】segment 以外の 6 群と、一覧から漏れていた SEW=16 の整数と FP の幅変換 (vfwcvt.f.x[u].v、vfncvt[.rtz].x[u].f.w)、Zvfhmin (vfwcvt.f.f.v と vfncvt.f.f.w の SEW=16)。segment は MI 手順 4c で扱う。(M5 の確認) `v_opv_sweep` (7 つの funct3 の全 funct6、unary 群の sub-op、load/store の各形、計 624 行) で、一覧の encoding 55 行はすべて illegal で trap し、実装済みの 306 行はどれも trap しない。一覧は過不足なくこのとおり。【MI 手順 4c で実装】strided、indexed (ordered と unordered)、fault-only-first の segment と、すべての segment の EMUL>1。field f は register group vd + f*EMUL (indexed の EMUL は LMUL、それ以外は EEW/SEW*LMUL) に入る。`decode` の `vec_more` で受ける (`vec_seg`、uop は VLE/VSE)。`v_opv_sweep` の NI の 14 行を EX に直し、未実装として illegal にする encoding は 0 行になった (予約の encoding は illegal のまま)。 | `decode` (`vector_unit`) |
| G15 | register group の揃いと重なり、widening/narrowing の EMUL 16、segment の register の範囲を検査しない (MI 手順 4a の決定 (4) で宣言しない範囲としていた) | 【MI 手順 4c で実装】(ユーザ決定 2026-11-07) `vu_grp_chk` (V.3 の VA7) で、Sail 0.16 が各命令の実行前に行う検査 (`vext_*_insts.sail`、`zvbb_insts.sail`) に合わせて illegal (cause 2) にする: register group が EMUL (分数は 1) の倍数でない。widening/narrowing の 2*SEW の側、vzext/vsext の source、load/store の data と index の EMUL が 1/8 から 8 の外。widening の source と dest の重なり (dest の上位の部分で、source の EMUL が 1 以上のときだけ許す) と narrowing の重なり (source の下位の部分だけ許す)。vrgather、vslideup、vslide1up、vcompress、viota、vmsbf/vmsif/vmsof の vd と source の重なり、vwmacc 系の vd と source の重なり、EEW の違う source どうしの重なり。mask 付きの op の vd が v0 (結果が mask の op と reduction を除く)、mask 付きの op の EEW が 1 でない source が v0 (store の vs3 を含む)。segment の NFIELDS*EMUL > 8 と vd + NFIELDS*EMUL > 32、indexed の segment load の index と field の重なり。whole-register の vd が NREG の倍数でない。vtype に依らず `decode` が既に検査するもの (vmv<nr>r.v、vadc の vm = 1 など) は重ねない。Sail に合わせた点: vrgatherei16 の index の EMUL の範囲 (SEW 8、LMUL 8 で 16) と widening reduction は検査しない。vfwmacc.vf は vd と vs2 の重なりを widening の規則でだけ検査し、vwmacc.vx はさらに重なりを禁じる (Sail の WMVXTYPE と FWVFMATYPE の違い)。(MI の確認) `mi_vemul` (W2/W4)。 | `vu_grp_chk`, `vu_adapter` |

G13 (基本 RVV の未実装 encoding) と RVA23 の未実装 V 拡張 (Zvbb, Zvfhmin, Zvkt) の扱い: §2.6 に従い、M5 の後に RVA23 の不足分とまとめてユーザが判断する (M0 時点の選択肢のうち (2) を採る)。M5 の範囲では実装せず、illegal として trap させる。理由: G13 が無くても、20 本の V テストと 7.1+V boot は通る (旧コアで実証済み)。M5 の目的は統合の構造であり、ISA の拡張ではない。ただし README の「complete RVA23」は M5 の時点で事実と食い違うので、記述の修正だけは M5 で行う。【MI 手順 4b で決定】Zvbb (Zvkb を含む) を実装し、Zvkt を監査の上で宣言した (MI の進捗の手順 4b)。Zvfhmin は MI 手順 4a で実装済み。

- G13 の一覧はコード調査 (`decoder` と `vector_unit` の静的な読み) から作ったものであり、実行で確かめていない。M5 で、各 encoding を 1 つずつ実行する directed test によって「未実装 = illegal で trap する」ことを確かめ直し、一覧を確定させる。【M5 手順 3 で確認】`v_opv_sweep` (W2、W4) で確定した (上の表の G13 行)。

### V.10 VU の上限 (§3.4 への登録)

| 上限 | 値 | 処置 |
|---|---|---|
| ROB_N ≤ 256、かつ 2 の冪 | VM1 と VM3 の後は消える | 【解消】(M5) VM1 (タグと `killed`) と VM3 (owner 5 bit) で無くなった。§3.4 の行は消した。 |
| VU の CDB snoop は 2 lane | head でしか動かないので snoop は使わない | 【解消】(M5) snoop の入力は 0、`i_alloc_scalar_ready` は 1 に固定し、開始の条件に `prf_done` を入れた (VA3)。§3.4 の行は消した。 |
| VLEN | 128 固定 (`vector_pkg`、VU 内のリテラル 45 か所) | 宣言された上限として残す。 |
| alloc | rename group あたり 1、1 サイクルに 1 | 宣言された上限として残す (§3.2)。 |
| 実行 | 1 op ずつ、oldest token を持つときだけ | 宣言された上限として残す。exec 境界の緩和は V.8 (b)。 |
| dispatch FIFO | 8 エントリ (2 の冪) | `VQ` の credit。 |
| メモリ | 未完了の要素は 1 つ。1 要素は 8 B 以下。pipe 0 だけを使う。hit が続く場合でも、1 要素あたり約 `RESP_LAT`+1 サイクル (推定) | 宣言された上限として残す。line 幅のアクセスや複数 pipe の利用は再設計を要する。 |
| PRF 読出ポート | VU 専用に int 2 本と fp 1 本 | `prf` の読出ポート数に加算する。 |
| hart ごとの専用 `fpu_wrap` と `int_divider` | 面積とシミュレーション速度を食う | 宣言する。シミュレーション上の割合は M5 では測っていない (リスク R1、M6 の GS で測る)。【MI 手順 4a で追記】VU の変換用に `fp_cvt` を 1 つ足した (組合せ。`fpu_wrap` の変換経路は VU からは使わなくなった)。 |
| 割込みの受付遅延 | 最長の vector op 1 本分 (例: LMUL=8 の要素直列 vdiv、または要素ごとに miss する load) | 宣言する (V.6)。 |
| vstart による再開 | VU は vstart を無視して要素 0 からやり直す (V.9 の G7) | 宣言する。vstart≠0 で始まった op は 20 本の V テストと 7.1+V の N=1 boot で 0 回。【MI 手順 4a で改訂】上限は「trap」に変わった: 算術は vstart≠0 で illegal、load/store は vstart から再開する。segment の load/store だけが要素 0 からやり直す (次の行、MI 手順 4c まで)。【MI 手順 4c で解消】segment も vstart から再開する。上限は無い。 |
| segment の load/store の fault | field を外側に回すので、fault で書く vstart は前の segment の完了を意味しない (V.9 の G7 の行) | 宣言する。再開は G7 のとおり要素 0 からなので結果は正しい。【MI 手順 4a で改訂】segment だけは要素 0 からのやり直しを残す。vstart≠0 で始まる segment は、vstart より前の要素も読み直して書く (ACT の ExceptionsVls の `cp_vstart` はこれで fail する)。MI 手順 4c で直す。【MI 手順 4c で解消】要素を外側に回し、fault で書く vstart は前の segment の完了を意味するようになった (V.9 の G7)。 |

### V.11 M5 の作業順とゲート

1. `MEM_PIPE=0` の arm を再検証する。(M5 の結果) (a) は使えなかった: 旧コアの `MEM_PIPE` を 0 にすると elaboration が combinational loop で失敗する (`v14_heliodor_core.veryl` の `alu_cdb_eff` を含む loop)。そこで (b) を取り、新コアの上で `MEM_PIPE=0, VINT_PIPE=1` の VU を統合した。20 本の V テストは W2 と W4 で通り、retire record の `vrf_hash` を含む rolling hash は 20 本すべてで W2 と W4 が一致した。
   - (a) 旧コアのブランチで core と VU の `MEM_PIPE` を 0 にし、20 本の V テストと `test_vmspre` を回す。
   - (b) 旧コアの側の `MEM_PIPE=0` の arm が腐っていて (a) が使えない場合は、新コアの上で直接統合する。V.7 の `vrf_hash` の trace diff で最初に食い違う vector op を見つけ、VU の arm の問題か adapter の問題かを切り分ける。
2. 旧コア上の directed test で、推定段階の旧コアのバグを確かめる (D4)。対象は、`amoadd x0` の直後に同じ line へ `vle` を出す ASQ の穴、LSR が残っている状態での VU 要素の読出、不正な OP-V の wedge。(M5 の結果、golden 上の probe) ASQ の穴は `b39_amo_vle` で再現せず (M2 で確認済み)。LSR は `b39_lsr_vle` (cold な line への scalar load、別の line の vle64、さらに別の line の scalar load) で再現せず (tohost 1)。不正な OP-V は `b39_opv_ill` で、未実装の vmv.s.x が trap せずに止まり (200k サイクルで tohost 0、wedge を確認)、予約された vssubu.vi は trap せずに実行された (G12)。3 本は新コアの `test_w{2,4}_vprobe` に入れた。
3. `v14_vector_unit` を凍結し、旧コアのビット一致を確認する。その後に VM1-VM4 と G5/G8 を入れる。
4. `vu_adapter`、`vu_mem_adapter`、`sb.i_vu_push`、`mem_pipe` 0 の VU client、decode の合法性、commit の VEC 規則、csr への追加を入れる。
5. ゲート:
   - 20 本の `test_arch_v*` と `test_vmspre`
   - G2-G12 を 1 つずつ確かめる新しい directed test
   - 7.1+V の N=1 boot (pass/fail)
   - hvlinux
   - N=4 boot (memory pipe と `sb` を変えるので、§2.5 M4 の規則により必須)
   - `chk_vu` (VA3、VA4 の二重完了、`i_vu_push` と commit の push の排他) がすべてのテストで 0
   - `o_perf` の VU event (exec 許可の待ち、`vu_mem_ok` の待ち、vector store による flush) がどこかのゲートで 0 より大きいこと
6. 【M5 で決定】N=2 の vector ゲートを足すかどうか。旧コアには SMP の vector テストが無い。判断材料は、7.1+V の SMP カーネルで N=2 boot を作るコストと、V.5 の CoRR 規則を directed test で代替できるかどうか。【M5 で決定、ユーザ承認】(2026-11-06) 足さない。旧コアにも SMP の vector テストは無く、7.1+V の SMP カーネルを作るコストに見合わない。V.5 の CoRR 規則は directed で代替する。

---

## §D デバッグ (Debug Specification 1.0)

本章は RISC-V Debug Specification 1.0 (以下 spec) の Sdext (core の Debug Mode)、Sdtrig (trigger)、Debug Module (DM) と System Bus Access (SBA) を、新コアと統合 SoC に入れる設計を定める。根拠はユーザ決定 D9 (§1.4) である。実装はマイルストーン MD (M4 と M5 の間) で行い、core 側の入場の設計は M4 の中で確定する (D.16)。§5.4 (kill)、§5.8 (例外)、§5.12 (commit group と retire record)、§5.13 (割込みの受付点と lockstep の debug 入力)、§5.13.1 (取り消せない操作) と §C を前提とし、ここではそれに足すものだけを書く。spec のレジスタの bit 配置と値の意味は spec を正本とし、本章は再掲しない。

### D.0 範囲

| 区分 | 範囲 | 扱い |
|---|---|---|
| Sdext | Debug Mode への入場 (haltreq、`dcsr.ebreakm/s/u` による ebreak、`dcsr.step`、trigger)、dcsr、dpc、dscratch0/1、dret、stepie、stopcount、stoptime | MD (D.4、D.5、D.9) |
| DM | dmcontrol、dmstatus、hartinfo、abstractcs、command、abstractauto、data、progbuf、hart の選択、halt/resume/ndmreset/hartreset、Access Register (GPR/FPR/CSR)、program buffer の実行 | MD (D.3、D.7、D.13) |
| Sdtrig | mcontrol6 の address 照合 (execute/load/store)、icount、trigger 数 `TRIG_N` (2-4、構成ごと) | MD (D.6)。§C.8 の「0 を読む trigger CSR」を置き換える |
| SBA | sbcs、sbaddress、sbdata | MD (D.11) |
| SMP | halt group と resume group、hasel/hawindow、haltsum0 | MD (D.12) |
| H との相互作用 | dcsr.v と prv、ebreakvs/vu、mcontrol6 の vs/vu、HLV/HSV と VU の要素アクセスの照合 | M5 (D.16) |
| 範囲外 | trace (E-trace/N-trace)、debug の認証、設計内の JTAG DTM、V14 のデバッグ | 実装しない (D.1) |

### D.1 目標と非目標

目標:

- OpenOCD と GDB が、統合 SoC の DM を spec どおりの DM として扱えること。riscv-tests の debug suite (`gdbserver.py`) が、spike で通る範囲を除外表 (U37) の外で同じく通ること (検証計画 §9)。
- Debug Mode への入場と trigger の発火を、例外や割込みと同じ精密な commit 時の事象にすること。投機的な op が hart を止めることも、hit bit を立てることも構造的に無い。
- DMI が idle のとき、コアと SoC の振る舞いが MD の前とサイクル単位で同一であること。lockstep の梯子は DM を持ったまま動き、結果を変えない (検証計画 §9.3)。
- 新コアの規則 (knob 0 個、§5.15 のヘッダ、600 行の目安、cold-reader gate、checker、発火カウンタ) を DM と `trig_unit` にも適用する。

非目標:

- 設計内の JTAG DTM。DM への入口は APB の slave ポート 1 本で (D.3)、JTAG DTM が要るなら SoC を使う側が外に足す。シミュレーションで OpenOCD をつなぐための JTAG DTM は tb にだけ置く (検証計画 §9.2)。
- trace と debug の認証。`dmstatus.authenticated` は常に 1 で、authdata は持たない。
- Abstract command の Access Memory と Quick Access。【決定】持たない (cmderr = 2)。理由: OpenOCD は SBA と program buffer のどちらかがあればメモリを読み書きでき、Access Memory を入れると hart の翻訳と PMP を DM の command の側で再現することになる。
- Debug Mode 中の性能。Debug Mode の命令は uncached の DM の領域から fetch し、step と icount の間は lane 0 だけが retire する (§3.4 の MD の行)。
- V14 のデバッグ。V14 は M6 で消えるまでデバッグを持たない (D.17)。

### D.2 構造

```
  integrator's JTAG DTM (outside the design) or tb-only DTM (verification)
        |
        v  APB4 slave: DMI register space, 512 B
  +-----------+     +--------------------------------------------+
  |  dmi_apb  |---->| dm: DM registers, per-hart state, groups,  |
  +-----------+     |     abstract command generator, ndmreset   |
                    +----+--------------+--------------+---------+
                         | haltreq[h]   | ABS/progbuf  | sb* registers
                         | hartreset[h] | flags        |
                         v              v              v
  +----------------------------+  +-------------+  +--------+
  | core h (x N_HARTS)         |  | dm_mem      |  | dm_sba |
  |  commit, trap_unit, csr,   |  | (memory_bus |  +---+----+
  |  trig_unit, ifu/extract,   |->|  slave)     |      | SBA path
  |  mem_pipe (trigger match)  |  +-------------+      v
  +----------------------------+                   mem_ctrl / memory_bus
     fetch/load/store to the DM region (Debug Mode only)
  dm.ndmreset and each core's o_dm_quiet drive the SoC reset tree
```

| モジュール | 置き場所 | 責務 | 由来 |
|---|---|---|---|
| `dmi_apb` | SoC (`src/peripheral/dm/`) | APB4 の 1 transfer を DMI の 1 アクセス `{op, addr: logic<7>, data: logic<32>}` にする。1 wait state 固定 (D.3) | 新規 |
| `dm` | SoC | spec の DM のレジスタ、hart ごとの状態 (halted、resumeack、havereset、resethaltreq、hartreset の要求)、halt/resume group、abstract command の生成と進行、`ndmreset`。600 行を超えるなら register の decode と hart の状態と command の生成で分ける (【MD で決定】、§2.2 M4) | 新規 |
| `dm_mem` | SoC (memory_bus の slave) | debug memory: debug ROM (const)、abstract command の命令語、progbuf、data、hart ごとの flag と、hart が書く HALTED/GOING/RESUMING/EXCEPTION の受け口 (D.7) | 新規 |
| `dm_sba` | SoC | SBA の master。アクセスを 1 つずつ出す (D.11) | 新規 |
| `trig_unit` | core (`src/core/debug/`) | trigger の CSR (tselect、tdata1-3、tinfo、tcontrol)、照合に使う登録済みの構成 `TrigCfg`、hit bit と icount の更新、tcontrol の mte/mpte (D.6) | 新規 |
| `csr` | core | dcsr、dpc、dscratch0/1、`debug_mode`、入場と dret での特権の切替、stopcount、mprven (D.4、D.9) | 変更 (新コア専用、§C.5) |
| `commit`、`trap_unit`、`flush_ctrl`、`rob` | core | outcome DEBUG、`dm_take`、step と icount の retire 制限、Debug Mode 中の trap の飛び先、`RedirKind::DEBUG`、xRET 種別の 2 bit 化 | 変更 (§C.0 の MD の段落) |
| `decode` | core | DRET、debug CSR、ebreak の `dm` の合法性と属性 (§C.8) | 変更 |
| `ifu`/`extract`、`mem_pipe`/`lq`/`sq` | core | execute と load/store の trigger の照合 (D.6)、DM 領域の PMA/PMP の規則 (D.8) | 変更 |
| `clint` | SoC | `i_time_stop` (D.9)。V14 の枝は 0 に固定する追加入力 | 変更 (追加のみ) |

- 【決定】DM は SoC に 1 つだけ置き、全 hart を受け持つ (`nextdm = 0`)。理由: hart の選択、hasel、halt group は全 hart を見る 1 か所で決まり、spec の「1 つの DM が複数 hart を受け持つ」形にそのまま一致する。
- 【決定】Debug Spec の信号と状態は `dm_` prefix で呼び、§5.13 の lockstep 用の `i_dbg_*` とは名前で分ける。`i_dbg_*` は改名しない。理由: `i_dbg_*` は検証用の制御入力で Debug Mode とは無関係だが、改名すると lockstep の harness と SoC のポートを触ることになり、得るものが名前の衝突の回避だけである。

### D.3 APB の DMI ポート

SoC の外部ポート (DM のドメイン):

| ポート | 幅 | 意味 |
|---|---|---|
| `i_dm_rst` | 1 (async_low) | DM と APB のドメインの reset。power-on でだけ下げる。ndmreset と hartreset では下がらない (D.13) |
| `i_dm_psel`、`i_dm_penable`、`i_dm_pwrite` | 1 | APB4 |
| `i_dm_paddr` | 9 | byte address。`paddr[8:2]` が DMI のアドレス (0x00-0x7F)。`paddr[1:0]` は無視する |
| `i_dm_pwdata` / `o_dm_prdata` | 32 | |
| `i_dm_pstrb` | 4 | `4'hF` 以外の書き込みは捨て、`o_dm_pslverr = 1` を返す |
| `i_dm_pprot` | 3 | 無視する |
| `o_dm_pready`、`o_dm_pslverr` | 1 | |

【決定】APB は SoC の `clk` に同期させ、どの transfer も ACCESS 相を 2 サイクル (1 wait state) にする。

| サイクル | APB | DM |
|---|---|---|
| T0 | SETUP (`psel=1, penable=0`) | なし |
| T1 | ACCESS (`penable=1`)、`pready=0` | アドレスを decode し、読み値を登録する |
| T2 | ACCESS、`pready=1`、`prdata` 有効 | T2 の終わりの edge で、書き込みと読みの副作用 (autoexecdata、sbreadondata、sbautoincrement など) を 1 回だけ起こす |

理由: 読み値を登録して出すので、DM のレジスタから APB へ組合せの経路が出ない。spec の DMI アクセスの副作用は 1 アクセスに 1 回であり、それを T2 の edge の 1 か所に置ける。

- DM は DMI のアクセスを待たせない。spec の DMI の busy は DTM の概念で、DM 側の「処理中」は spec どおり abstractcs.busy/cmderr と sbcs.sbbusy/sbbusyerror で返す。
- 存在しないアドレスは 0 を読み、書き込みを捨てる (spec)。`pslverr` は pstrb の部分書き込みにしか使わない。
- 非同期の clock domain への橋渡し、JTAG DTM、APB の address decode (`psel` の生成) は SoC を使う側の責任である。
- 統合 SoC の既存の harness はすべて `i_dm_psel = 0`、`i_dm_rst = rst` を明示的に接続する (検証計画 §2.1、新規ファイルの missing_port 警告 0)。
- 【MD 手順 2 で決定】`dmi_apb` は APB の相だけを持ち、DMI の読みの decode は `dm` が組合せで返す (`o_raddr`/`i_rdata`)。`dmi_apb` は最初の ACCESS のサイクルにその値を登録し、2 つ目の ACCESS のサイクルに 1 サイクルの `DmiReq` を `dm` に出す。部分書き込みは `DmiReq` を出さない。SoC は `i_dm_rst` を DM のドメイン (`dmi_apb`、`dm`) にだけ配り、SoC 自身の `always_ff` は `(clk, rst)` を明示する (reset が 2 本になるため)。`i_dm_pprot` は受けて捨てる。
- 【MD 手順 2 で決定】debug memory (`dm_mem`) は SoC の bus の read と write の channel に CLINT と同じ形でつなぐ。新コアの枝は PMA の target DEBUG を見て、DEBUG の single beat を AXI ではなく bus の read channel に出し (`d_on_axi`/`i_on_axi` を DRAM と ROM に限定)、読みデータを D と I の両方の読み口に mux する。`dm_mem` は読みと書きの番地を別に持つので、write grant の条件 (`wgrant_ok`) に項を足さない。DEBUG の領域に触れない限り、bus と mem_ctrl の振る舞いは MD の前と同じである (§9.3 の idle 等価)。ただし手順 3 で D.8 の規則 (Debug Mode の外の target DEBUG はアクセス fault) が入るまでは、core から見た DM の 2 領域は hole ではなく通常の uncached 領域で、wrong path の fetch も bus に出うる。
- 【MD 手順 2 で決定】`dm` の hart ごとの haltreq は、core の受け口 (`i_dm_haltreq`、手順 3) ができるまで SoC の観測出力 `o_dm_obs.haltreq` にだけ出し、tb の `chk_dm` が読む。`o_dm_obs` (`soc_pkg::DmObs`) は手順 2 では DMI の読み、書き、部分書き込みの事象と haltreq を持ち、D.15 の残りの事象は機能と同じ手順で足す。
- 【MD 手順 10 で決定】tb の JTAG DTM (`sim/verilator/jtag_dtm.sv`、設計には入らない) は TAP (IR 5 bit: IDCODE 0x01、DTMCS 0x10、DMI 0x11、それ以外は BYPASS。IDCODE は 0x10000a03)、dtmcs (version 1、abits 7、idle 1)、dmi (転送中の capture は op 3 の busy を返し dmistat を sticky にする。dmireset と dmihardreset で消える。pslverr は op 2) を SV で持ち、APB の master として `dmi_apb` を駆動する。JTAG の pin は DPI の `rbb_dpi.c` (OpenOCD の remote_bitbang) から clk の 1 サイクルに 1 回だけ変わるので、TCK は clk の半分以下で動く。理由: OpenOCD の `reset halt` (riscv-013 の `deassert_reset`) は、ndmreset を離した後に unavail でなくなったのを見ると haltreq を下ろし、続く poll で halted を期待する。heliodor の halted は ROM が HALTED を書いた時点で (D.7)、reset を離してから HALTED までは 103 サイクルある (GD `dm_reset` で測った)。scan を 1 サイクルで済ませる (TCK を clk より速くする) 試作では poll がこの窓に入り、OpenOCD が hart を running とみなして resume し、`reset halt` が timeout した。実機の TCK は core の clock より遅いので、窓は 1 回の scan より短い。

### D.4 core の Debug Mode: 精密な commit 時の事象

入場の原因と受付:

| 原因 (dcsr.cause) | 発生源 | 受付の形 | dpc |
|---|---|---|---|
| ebreak (1) | `decode`: EBREAK で、現在の特権の `dcsr.ebreakm/s/u` が 1 | 同期: op が `ExcRec {cause 3, dm=1}` を運び、lane 0 で outcome DEBUG | その ebreak の pc |
| trigger (2)、address | `ifu`/`extract` (execute) と `mem_pipe` (load/store) の照合で action=1 の trigger が一致 (D.6) | 同期: `ExcRec {dm=1, trig=1, trig_hit}`、outcome DEBUG | その op の pc (before) |
| trigger (2)、icount | `trig_unit` の icount が pending (D.6) | 非同期 (`dm_take`) | 次に実行する命令の pc |
| haltreq (3) | DM の `haltreq[h]`。resethaltreq と halt group による停止も DM が haltreq で伝える | 非同期 (`dm_take`) | 次に実行する命令の pc |
| step (4) | `commit` の step (D.5) | 非同期 (`dm_take`) | 次に実行する命令の pc (trap したならハンドラの先頭) |

【決定】resethaltreq (5) と halt group (6) の cause は報告せず、3 を報告する。理由: spec はどちらにも 3 での報告を許している。core の入力は `i_dm_haltreq` 1 本で済み、DM が原因を core に伝える必要が無い。

【決定】入場は例外と割込みの受付点をそのまま使う。理由: 精密さ (dpc が正確で、それより古い op はすべて retire し、若い op は 1 つも効果を残さない) は、例外と割込みについて既に §5.4、§5.12、§5.13 の不変条件と checker で守られている。新しい受付点を作ると同じ論証をもう一度要する。

- 同期の入場は例外の経路 (§5.8、§C.1.2) に乗せる。`ExcRec` に `dm`、`trig`、`trig_hit` を足し (§5.8)、`exc_q` の最古の 1 件の選択と `exc_prio` の合流をそのまま使う。§C.2.2 の 2 行目は `exc_q.rec.dm` なら outcome DEBUG、そうでなければ TRAP になる。DEBUG は TRAP と同じく lane 0 でだけ作用し、lane l>0 では group を切るだけである。
- 非同期の入場は割込みと同じ flush-at-head にする。`dm_q` (`i_dm_haltreq` を 1 サイクル登録したもの) と commit の内部の pending (step の完了、icount の発火) の OR に `!debug_mode` を掛けたものを `dm_req` とし、`dm_take = dm_req && !head_started_q && !i_kill.valid` とする。`dm_take` のサイクルには lane を 1 つも retire させない。式の正本は下の「M4 で確定した commit/trap の形」の M4-3。
- 1 サイクルの flush は 1 つ (§C.2.2): `dm_take` > `irq_take` > lane 0 の DEBUG/TRAP > REPLAY > RETIRE_FLUSH。lane 0 の DEBUG と TRAP は同じ `exc_q` の 1 件なので同時には起きない。haltreq と割込みが同時なら Debug Mode に入り、割込みは pending のまま残る (Debug Mode では受け付けず、dret の後に受け付ける)。
- oldest token (§5.13 I5) の valid に `!dm_req` を足す。これで割込みと同じく、入場を待つ間に新しい取り消せない操作は始まらず、始まった操作は自分の started latch で終わる (§5.13.1 IR1)。したがって入場は有界時間で起きる。M4 が足す取り消せない操作 (ASQ など) もこの論拠に入る (D.16)。【M4 で確認】M4 は started の発生源を足しておらず、A/D の owned RMW と `i_hunc` の recall が足した待ちはどれも有界である (§5.13.1 の【M4 で確認】)。
- WRS.NTO/STO を待つ実装にする場合は、haltreq でも待ちを解く (割込みと同じ扱い)。NOP として実装するなら何も要らない。

入場のサイクルの動作 (所有者 `commit`):

- `flush_ctrl` へ full kill (`RedirKind::DEBUG`、`Redirect.pc = i_dm_halt_pc`)。`arch_next_pc_q := i_dm_halt_pc`。
- `csr.i_dm_enter {cause, dpc: arch_next_pc_q}`。csr は dcsr.cause、dcsr.prv (と M5 から dcsr.v) に現在値を、dpc に `arch_next_pc_q` を書き、`debug_mode := 1`、priv := M とする。同期の入場では op は retire しないので、`arch_next_pc_q` はその op の pc に等しい (§C.2.3 の不変条件)。dpc の式は原因によらず 1 つである。
- trigger による入場なら `trig_unit.i_hit {mask: trig_hit}` で hit bit を立てる。
- reservation を消す (`o_rsv_clr`、§C.2.4)。
- record も IrqEvent も出さない (割込みの受付と同じく order を消費しない、§5.12)。

Debug Mode 中の hart:

| 事項 | 規則 | 所有者 |
|---|---|---|
| 特権 | M で実行する。mstatus.MPRV は `dcsr.mprven=1` のときだけ data の特権に効く (`o_data_priv`) | `csr` |
| 割込み | 受け付けない (`irq_ok` に `!debug_mode`)。pending は保持される | `commit` |
| trigger | 一致しない (`TrigCfg` の有効 bit を `!debug_mode` で落とす) | `trig_unit` |
| 例外 | CSR を書かない (mcause、mepc、mtval、mstatus を変えない)。`trap_unit` は `csr.i_trap_fire` を出さず、飛び先を `i_dm_exc_pc` にする。trap record は出す | `trap_unit`、`commit` |
| ebreak | 再入場: dpc と dcsr を変えず、`i_dm_halt_pc` へ飛ぶ。decode は Debug Mode の EBREAK に `dm=1` を付け、commit は `debug_mode` なら入場の動作を「飛ぶだけ」にする | `decode`、`commit` |
| WFI | NOP (D2 と同じ) | |
| カウンタ | `dcsr.stopcount=1` なら mcycle、minstret、hpmcounter を進めない (D.9) | `csr` |
| retire record | 出す。同じタイミングの `o_retire_dm` (登録済み、1 bit) で印を付ける | `commit` |
| 翻訳 | 特権が M なので Bare (MPRV と mprven による場合を除く) | `tlb`、`ptw` |
| DM の領域 | アクセスでき、PMP を適用しない (D.8) | `ifu`、`mem_pipe` |

- 【決定】Debug Mode 中の retire は record を出し、`o_retire_dm` で印を付ける。`RetireRec` は変えない。理由: `retire_pkg` は golden のパッチが逐語コピーしており (§1.4 D1)、フィールドを足すと golden の成果物をすべて作り直すことになる。retire_mon、tracer、`MTIME_SRC=INSTRET` の tick、lockstep の比較は印の付いた record を数えない (検証計画 §9.3)。step の「1 record」(D.5) と icount の数え方 (D.6) も印の付いた record を数えない。

dret:

- decode は Debug Mode の外の DRET を不正命令 (cause 2) にする (§C.8)。Debug Mode の DRET は SYS、nonspec、alone、`flush = XRET` である。ROB エントリの xRET の種別は 1 bit (`sret`) から 2 bit (`xret: XretKind {MRET, SRET, DRET}`) に広げる (§C.1.1)。
- retire で `csr.i_dret_fire`: priv := dcsr.prv、V := dcsr.v (M5)、`debug_mode := 0`。新しい特権が M 未満なら mstatus.MPRV を落とす (spec の dret の規則)。飛び先は dpc (`trap_unit.o_dret_pc`)、full kill は RETIRE_FLUSH (XRET)。reservation を消す。
- `dcsr.step = 1` なら commit が step を arm する (D.5)。

M4 で確定した commit/trap の形 (M4 手順 6。RTL は MD で入れ、M4 では DEAD scaffolding を作らない。信号名は master の RTL のものを使う。本書の概念名との対応は `head_started_q` = `commit.started_q`、`arch_next_pc_q` = `commit.arch_pc_q` (reset 直後は `boot_q` で `i_reset_pc` を選んだ `apc`)、`limit_ok` = `lim_ok`、token の lockstep の項 = `limit_hit` である):

- M4-1【M4 で決定】outcome DEBUG。`commit` の局所 enum `Outcome` (`logic<3>`、今は WAIT、RETIRE、RETIRE_FLUSH、TRAP、REPLAY の 5 値) に `DEBUG` を足す (6 値で幅は変わらない)。§C.2.2 の表の 2 行目は `exc[l] && i_exc.rec.dm` なら DEBUG、`exc[l]` だけなら TRAP とする。発火は `dbg_fire = head_go && outc[0] == Outcome::DEBUG` で、`trap_fire`/`replay_fire` と同じ `head_go` を使う。lane l>0 の DEBUG は今の `cut` の `exc` の項で group を切るので、`cut` に項は足さない。`dbg_fire` は `order_q` を進めず record を出さない (`order_q` の加算は今どおり `trap_fire` だけ)。`debug_mode` の間の `dbg_fire` (Debug Mode の ebreak) は飛ぶだけで、`csr.i_dm_enter` を出さない。理由: 例外の経路と同じ `exc_q` の 1 件から作るので、TRAP との排他と lane 0 だけで作用することが、今の RTL の構造のまま成り立つ。
- M4-2【M4 で決定】`RedirKind::DEBUG` は `core_types` の enum の 8 番目の値として足す。`logic<3>` はこれで埋まるので、9 つ目の kind を足すときは幅を `logic<4>` に広げる。`flush_ctrl` は full kill の kind を `i_cm_flush.kind` からそのまま写すので変更は無い。front end で kind を見るのは `ftq` (`br_cm`) と `chk_ftq` の `BR_CM` の比較だけなので、DEBUG は TRAP と同じ扱いになり、front end の変更も要らない。`CmFlush.kind` の選択 (`commit` の `o_flush.kind`) に `dm_take || dbg_fire` の枝を先頭に足す。発火カウンタは `FlushPerf.full_kind` がそのまま DEBUG を数える。
- M4-3【M4 で決定】非同期の入場を割込みと同じ受付点に置き、token の抑止を共通の項にする。式 (`commit` の「Interrupt acceptance and the oldest token」の置き換え):

  ```
  dm_req   = !debug_mode && (dm_q || step_done || icnt_dm)   // step_done = step_q && step_n_q (D.5)
  dm_take  = dm_req && !started_q && !i_kill.valid
  irq_take = irq_q.pending && irq_ok && !dm_req && !started_q && !i_kill.valid
  acc_hold = (irq_q.pending && irq_ok) || dm_req             // the common term for both acceptances
  o_oldest.valid = i_head.valid && !acc_hold && !lim_hold && !i_kill.valid   // lim_hold: D.5
  retire   = if irq_take || dm_take ? 0 : tree_prefix_and(...)
  head_go  = !irq_take && !dm_take && !kil[0] && lim_ok[0]
  ```

  `!debug_mode` は `dm_take` ではなく `dm_req` に掛ける (M0 の文の訂正)。理由: DM は hart が halted になった後も haltreq を保持しうる (dmcontrol.haltreq は debugger が下ろすまで 1)。`dm_req` に `!debug_mode` が無いと、Debug Mode の間 token が止まり、ROM の CSR 命令 (dscratch の退避、dcsr の読み) と DM 領域の IO が token を得られずに止まる。`irq_take` には `!dm_take` ではなく `!dm_req` を掛ける。理由: `dm_take` と `irq_take` を止める項 (`started_q`、`i_kill.valid`) は共通なので、`dm_req` が立つ間に割込みが先に受け付けられることは無く、haltreq と割込みが同時なら必ず入場が勝つ (D.4 の優先順位)。step と icount の pending は別の register を持たず、登録済みの `step_q`、`step_n_q` と `trig_unit` の pending から作る。入場のサイクルにアーキ状態 (priv、`debug_mode`) が変わるが、入場は full kill を伴うので、次のサイクルの古い `irq_q` は §5.13 I2 の `!i_kill.valid` が担う。
- M4-4【M4 で決定】`ExcRec` (`exc_pkg`) のフィールドは `gva` の後ろに `dm: logic`、`trig: logic`、`trig_hit: logic<TRIG_MAX>` の順に足し、`exc_pkg` に `const TRIG_MAX: u32 = 4` を置く (§3.4 の上限、`CFG_ERR` bit 19 が `TRIG_N <= TRIG_MAX` を検査する)。`exc_pkg` は CFG を取らない package なので、幅は構成値ではなく上限で決める。`dm = 1` の record の cause は常に 3 とする (ebreak と action=1 の trigger)。`rob` の `EXC_W` は `$bits(exc_pkg::ExcRec)` から導くので変更は要らない。増える 6 bit は `exc_q`、`ifu` の `xexc_q`、`lq`/`sq` の `e_xexc[QN]`、`mem_pipe` の段レジスタ、WB packet の `exc`、`DecOp` の例外に載る。MD の実装では、フィールドを個別に代入している発生源 (`mem_pipe` の m1 の `m2_in.exc.*`、`decode` の不正命令、ECALL、EBREAK の枝) に新しい 3 つの代入を足す。`decode` が EBREAK に `dm` を付ける条件は登録済みの csr 出力 `dcsr.ebreakm/s/u` と現在の特権で、CSR 書込み (full kill) でしか変わらないので、`decode.i_priv` と同じ論拠で op から見て正しい。
- M4-5【M4 で決定】`exc_prio` での trigger の位置。RTL には `exc_pkg::exc_prio` という 1 つの関数は無く、優先順位は 3 つの発生源の固定の優先 chain で実現されている: `ifu` (walk の fault `xexc_q` > page fault (12) > access fault (1))、`decode` (運ばれた fetch の例外 > 不正命令 > ECALL > EBREAK)、`mem_pipe` の m1 (walk の fault `m1_xf` > page fault `m1_pf` > misaligned と access fault)。各発生源が扱う cause の集合は互いに素なので、この 3 本の chain が特権仕様の表そのものである。§5.8 の「1 つの関数」はこの 3 本の chain と読み替え、関数は作らない。trigger は次の位置に入れる: execute は `extract` で lane に割り振った後の命令ごとの最初の枝 (運ばれた fetch の `ExcRec` より上。instruction address breakpoint は表の最上位)、load/store は `mem_pipe` の m1 の最初の枝 (`m1_xf`、`m1_pf`、`m1_amis`、`m1_af` より上)。`decode` は今どおり運ばれた例外を優先するので、execute の trigger が EBREAK や不正命令より上に来ることに変更は要らない。理由: 関数にまとめると、合流点ごとに全 cause の入力を mux することになり、各発生源に無い入力を 0 で埋めるだけの配線が増える。
- M4-6【M4 で決定】xRET の種別の 2 bit 化。`core_types` に `enum XretKind: logic<2> {MRET, SRET, DRET}` を置き、`DecOp.sret` と `RobEnt.sret` を `xret: XretKind` に置き換える (`dispatch` の `rob_l[l].ent.sret = op.sret` も)。MRET = 0、SRET = 1 にするので、bit 0 は今の `sret` と同じ意味である。`commit` の 2 か所の選択 (`a_adj` と `xpc`) は `i_mret_pc`、`i_sret_pc`、`i_dret_pc` (`trap_unit.o_dret_pc`、csr の dpc) の 3 択になり、`mret[l]`/`sret[l]` に `dret[l]` を足す。`CsrCm` に `dret` を足して `csr.i_dret_fire` に配り、`o_rsv_clr` の OR に `|dret` を足す。`CsrCm` の `mret`/`sret`/`dret` は lane 0 の alone な SYS の retire からしか立たないので、§C.5 の「1 サイクルに csr へ入るのは高々 1 つ」は保たれる。理由: 3 つ目の xRET を独立の 1 bit にすると、`sret` と `dret` が同時に立つ不正な組が型で表せてしまう。
- M4-7【M4 で決定】入場のサイクルの csr への入力。`dm_take` のサイクルは retire が 0 なので CSR 書込み、xRET、fflags の入力は 0 であり、`dbg_fire` は lane 0 の op を retire させないので同じである。したがって §C.5 の不変条件は、集合を {trap, xRET, CSR 書込み, `i_dm_enter`} に広げてもそのまま成り立つ。Debug Mode の中の trap (`trap_fire && debug_mode`) は `trap_unit` が `o_trap.fire` を落とすだけで、`order_q` と trap record は今どおりである。`chk_commit` の flush の一意性の項に `dm_take` と `dbg_fire` を足す (D.15 の `chk_debug` (1))。
- 【MD 手順 3 で決定】`ExcRec` には手順 3 で `dm` だけを足し、`trig` と `trig_hit` は Sdtrig と同じ手順 6 で `dm` の後ろに足す。理由: trigger の発生源が無い間に 2 つを足すと、どこからも 1 にならない DEAD なフィールドになる (§D.16 の DEAD scaffolding を作らない方針)。
- 【MD 手順 3 で決定】DRET の op class は MRET/SRET と同じ (fu NONE、alone、flush XRET) にする。本節の「SYS、nonspec」は採らない。理由: RTL の xRET はどれも fu NONE で dispatch 時に完了し、効果 (priv、`debug_mode`、飛び先) は retire の `csr.i_dret_fire` と RETIRE_FLUSH でしか起きないので、投機的に実行されて困るものが無い。`XretKind` は `core_types` に置き、`DecOp.xret`/`RobEnt.xret` が旧 `sret` を置き換える (MRET = 0、SRET = 1)。
- 【MD 手順 3 で決定】csr への入場の入力は `CsrCm` の `dm_enter` (`(dm_take || dbg_fire) && !debug_mode`)、`dm_cause` (`dm_take` なら 3、そうでなければ 1) と `dret` で、dpc には commit の `o_epc` (`arch_next_pc_q`) を渡す。`o_retire_dm` は `debug_mode` を `ret_q` と同じ edge で登録した 1 bit で、SoC は hart ごとの `o_retire_dm[N_HARTS]` として出す。`order_q` は M4-7 のとおり Debug Mode の record と trap でも進む。印の付いた record は retire_mon では order と lane の検査だけを受け、instret、終端 (tohost/x3)、shadow には入らない。tracer は hash にも trace にも入れない。retire_mon の `DM_OK = 0` (DMI を使わない全 run、lockstep を含む) で印の付いた record が 1 つでも出たら fail にする。
- 【MD 手順 3 で決定】dcsr は手順 3 では ebreakm/s/u、mprven (reset 0)、prv (WARL: 2 の書き込みは捨てる) を持ち、cause を入場で書き、debugver は 4 を読む。step、stepie、stopcount、stoptime は手順 4 まで 0 を読み書き込みを捨てる (D.7 の「持たない機能を公表しない」と同じ)。Debug Mode の data の特権は `o_data_priv = MPRV && (!debug_mode || mprven) ? MPP : priv` である。

### D.5 single step と retire 制限

【決定】step は「1 record だけ retire させ、その次の命令の前に再び入場する」で実装し、§5.13 の lockstep の retire limit と同じ 1 項に合成する。理由: step の要件 (ちょうど 1 命令を実行し、次の命令に取り消せない操作を始めさせない) は、lockstep の replay の境界 (`order_q == limit` の op は token を受け取らない、§5.13) と同じ形である。制限を 1 か所に置けば、両者が同じ不変条件と checker を共有する。

- dret の retire で `dcsr.step` が 1 なら、commit は `step_q := 1`、`step_n_q := 0` とする。
- `step_q` の間、lane 0 だけが retire でき、それも最初の 1 つだけである (`step_ok`)。最初の 1 つの op は oldest token を受け取れる (CSR 書き込みや IO の op も step できる)。
- 1 つの record (retire か trap) か、`irq_take` (stepie=1 のときだけ起きうる) が出たら `step_n_q := 1` とし、`step_done = step_q && step_n_q` が step の pending (cause step) になる (【M4 で決定】別の `dm_pend_q` は持たない、D.4 の M4-3)。その後は oldest token が出ず (D.4)、次の `dm_take` で入場する。`step_q` と `step_n_q` は入場 (`dm_take` と `dbg_fire`) で落とす。dpc は `arch_next_pc_q` で、次に実行する命令の pc、trap か割込みを取ったならハンドラの先頭である。
- `dcsr.stepie = 0` の間は割込みを受け付けない (`irq_ok` に `!(step_q && !stepie)`)。
- step する命令が ebreak (ebreakX = 1) か trigger の一致なら、lane 0 の DEBUG が先に起き、cause は 1 か 2 になる。step の状態は入場で消える。
- WFI は NOP なので step で止まらない。

retire 制限の合成 (正本。§C.2.2 の `limit_ok` を置き換え、§5.13 の「debug 入力を使うのは 3 か所だけ」はこの合成項と `irq_ok`、token の 3 か所に読み替える):

```
lim_ok[l]  = ls_ok[l] && step_ok[l] && icnt_ok[l]
ls_ok[l]   = !i_dbg_retire_limit_en || order_q + l <: i_dbg_retire_limit   // lockstep replay (5.13), today's lim_ok
step_ok[l] = !step_q || (l == 0 && !step_n_q)
icnt_ok[l] = !icnt_act || (l == 0 && !icnt_pend)                          // D.6
lim_hold   = limit_hit || step_done || icnt_pend                          // token side of the same limit
o_oldest.valid = i_head.valid && !acc_hold && !lim_hold && !i_kill.valid  // acc_hold: D.4 M4-3
irq_ok = !debug_mode && !(step_q && !stepie) && (lockstep mask/allow, C.2.6)
```

- 【M4 で決定】上の合成を確定した。`step_n_q` は 1 bit で、record の数を数える counter にはしない。`step_ok` と `icnt_ok` が pending の後も retire を止める項を持つ理由: `dm_take` は `!i_kill.valid` を要するが、BRU の部分 kill は head の op を殺さない (keep は head 以上)。今の RTL の `retire` を止めるのは `irq_take` だけなので、step の record の次のサイクルに若い分岐の部分 kill が重なると、`dm_take` が 1 サイクル遅れ、その間に head の完了済みの op が retire して step が 2 record になる。`lim_ok[0]` は `head_go` にも入るので、pending の後は TRAP、DEBUG、REPLAY も起きない。lockstep の `ls_ok` は order で数えるので、この窓の影響を受けない。icount の pending (`icnt_pend`、`trig_unit` の出力) も同じ理由で `icnt_ok` と `lim_hold` に入れる。action=1 なら `icnt_dm` (D.4 の `dm_req` の項)、action=0 なら `irq_take` と同じ受付点で breakpoint の trap を取る。
- 【MD 手順 4 で決定】RTL は上の合成のとおりに入れた (icount の項は手順 6)。`step_q` は dret の retire で `dcsr.step` が 1 なら立ち (`step_n_q := 0`)、`step_q` の間に retire、`trap_fire`、`irq_take` のどれかが起きたら `step_n_q := 1`、入場 (`dm_take`、`dbg_fire`) で両方を落とす。step による `dm_take` の cause は 4 で、haltreq (`dm_q`) と step の pending が同じサイクルにそろえば 3 にする。理由: spec の cause の優先順位は haltreq が step より上である。dpc は原因によらず `arch_next_pc_q` のままである。commit は `dm_req` と `step_q` を `chk_debug` に出す。発火カウンタ `CmPerf.dm_halt` は haltreq による入場だけを数えるように変え、`dm_step` (step による入場) を足した。
- 【MD 手順 4 で決定】step の検証は commit の単体の directed `tb/test_step.veryl` (W2 と W4、commit、`trap_unit`、csr と台本の ROB 窓) で行い、検証計画 §9.1 の GD `dm_step` は手順 5 に送る。理由: dcsr は Debug Mode でだけ書け、手順 4 の Debug Mode で走るのは debug ROM だけなので、DMI から dcsr.step を立てる経路が無い (Access Register は手順 5)。`test_step` は haltreq で入場し、行ごとに Debug Mode で dcsr と dpc を書いて DRET を出し、次の入場で dret 以後の record と IrqEvent の数、dcsr.cause、dpc、minstret を確かめる。行: ALU の group (record 1 つ、W4 では窓に 3 つ並ぶ)、trap する op (dpc はハンドラ)、stepie = 0 の割込み (受け付けない)、stepie = 1 の割込み (record 0、IrqEvent 1、dpc はハンドラ)、mispredict した分岐 (dpc は分岐先)、step の record の次のサイクルの部分 kill (record は 1 つのまま)、step と同じサイクルの haltreq (cause 3)、EBREAK (cause 1、dpc はその pc)、step = 0 の dret (lane 数だけ retire)。`step_ok` の部分 kill の項と stepie の項をそれぞれ外した RTL で fail することを確かめた。WFI と CSR 書き込み、IO の step は core の上でしか意味が無いので、手順 5 の GD `dm_step` で確かめる。

### D.6 Sdtrig: 照合は fetch と LSU、発火は commit

`trig_unit` (所有者) と構成:

- `TRIG_N` (§3.3): W2 2、W4 4 (【MD で決定】U34)。上限 4 は `ExcRec.trig_hit` の幅 (§3.4、§3.5 bit 19)。
- tdata1 の type は mcontrol6 (6)、icount (3)、disabled (15) で、tinfo はこの 3 つと version を報告する。legacy の mcontrol (2) は持たない。
- mcontrol6: `select = 0` (address) だけ。`match` は 0 (一致)、1 (NAPOT)、2 (以上)、3 (未満) と `chain`。`size` は 0 (any) だけ。data value の照合 (select = 1)、textra (tdata3) による context の照合、mcontext/scontext は持たない。どれも WARL で、持たない値は書かれない (U34 で gdbserver の結果と照合する)。
- action は 0 (breakpoint 例外) と 1 (Debug Mode に入る)。spec どおり、action = 1 は dmode = 1 の trigger にだけ書け、dmode = 1 の trigger は Debug Mode でしか書けない。
- tcontrol: mte と mpte。M への trap で `mpte := mte, mte := 0`、MRET で `mte := mpte`。M での action = 0 の trigger は mte = 1 のときだけ一致する (ハンドラの中での再入を防ぐ)。入力は commit の `m_trap_fire` と `mret_fire`。【MI 手順 2 で改訂】(ユーザ決定 2026-11-06 (1)) 再入の防止を Sail の `Use_interrupt_enables` に替え、tcontrol は削除した (0x7A5 は存在しない CSR になり不正命令)。action = 0 の trigger (chain では最後の trigger の action) は、M では mstatus.MIE = 0、HS では medeleg[3] = 1 かつ sstatus.SIE = 0、VS では medeleg[3] = hedeleg[3] = 1 かつ vsstatus.SIE = 0 の間、一致も icount の計数もしない。U と VU では止めない。HLV/HSV の照合でも、この判定は現在のモードで行う (Sail と同じ)。理由: breakpoint が入るハンドラは自分のモードの割込み許可が 0 で走るので、どの委譲の段でも再入しない。tcontrol は M への trap しか守らないため、medeleg[3] を書ける (riscv-tests の rv64si sbreak と Linux が S に委譲する) 新コアでは S と VS のハンドラを守れなかった。`trig_unit` の入力は csr の mstatus.MIE、mstatus.SIE、vsstatus.SIE と medeleg[3]、hedeleg[3] で、どれも full kill を伴ってしか変わらない。
- csr は 0x7A0-0x7A5 の読み書きを `trig_unit` に振り分ける。`fu_sys` の読みは csr の 1 本の読出しのまま (§C.5)。照合の構成は登録済みの `TrigCfg` (trigger ごとの有効、type、action、chain、match、tdata2、特権ごとの有効、execute/load/store) として `ifu`、`extract`、`mem_pipe`、`commit` に配る。

【決定】照合は投機的に行い、効果は commit でだけ起こす。照合の結果は op が運ぶ `ExcRec` の bit にすぎず、hit bit、Debug Mode への入場、breakpoint の trap はどれも lane 0 の op が受け付けられたサイクルにだけ起きる。理由: trigger の構成は CSR 書き込み (full kill) でしか変わらないので、fetch や m1 で読む `TrigCfg` はその op から見て正しい commit 済みの値である (§5.10 X1 と同じ論拠)。kill された op の一致は `ExcRec` と一緒に消えるので、wrong path の一致が hart を止めることは構造的に無い。

| 種類 | 照合の場所 | 比較する値 | `exc_prio` での位置 |
|---|---|---|---|
| execute | `ifu` (block 単位、下記) と `extract` (lane への割り振り) | 命令の VA | 最上位。instruction address breakpoint は fetch の page fault と access fault より上で、fetch の record と合流する (§5.8) |
| load、store | `mem_pipe` の m1 (翻訳と同じ段) | アクセスの VA の byte 範囲 | 不正命令と同じ群で、misaligned、page fault、access fault より上 (特権仕様の同期例外の優先順位) |
| icount | `trig_unit` (commit の record 数) | 有効な mode での record 数 | 非同期 (D.4) |

- 【決定】execute の照合は block 単位にする。`ifu` が fetch block ごとに、trigger 1 つにつき 1 回、`[start_pc, start_pc + FETCH_BYTES)` と tdata2 の関係 (一致と NAPOT なら block に入るか、以上と未満なら block の全部か一部か無しか) を評価し、境界が block の中にあるときだけ `extract` が foff の下位 bit で lane に割り振る。理由: lane ごとに 64 bit の比較器を `FETCH_W × TRIG_N` 個置かずに済む。特権と mode は block の中で変わらない。
- load/store の照合の結果は、翻訳の fault と同じく LQ/SQ のエントリの例外として `ExcRec` に入る。
- timing は常に before である (mcontrol6 の address 照合)。アクセスを起こさないことは、例外を持つ op の既存の扱いで成り立つ: 例外付きの store は retire しないので `sb` に入らない。`io_unit` は例外付きの IO/NC の load と store を発行しない。`atomic_unit` は例外付きの op を開始しない。照合は m1 で翻訳と同時に済むので、§5.13.1 の開始点より必ず前である。cacheable な load は投機的に読まれうるが、rd を書かずに受け付けられるのでアーキ上の効果は無い。
- line 跨ぎ (§L.15) の 2 pass は、それぞれ自分の byte 範囲で照合し、エントリで OR する。どちらの半分で一致しても op は retire しないので、lo の半分も書かれない。line 内の misaligned は、1 pass の 16 byte 窓の mask が表す byte 範囲で照合する。
- AMO は load と store の両方の照合を受ける (load bit か store bit のどちらかで一致する)。LR は load、SC は store として、成否によらず照合する。
- chain は同じ照合点 (execute どうし、load/store どうし) の連続した trigger にだけ効く。照合点の違う trigger を chain したものは一致しない (spec が許す WARL の制限)。
- PTE の読み書き (暗黙のアクセス) は照合しない。cbo.* の扱いと action = 0 の tval の値は U35、vector の要素アクセスは M5 (U39)。
- action = 0 の tval: 発生源が `ExcRec.tval` に載せる (execute は命令の VA、load/store はアクセスの VA)。`trap_unit` は `trig = 1` ならそれを使う (§C.3)。
- icount: count は有効な mode での record ごとに 1 減る (印の付いた Debug Mode の record は数えない)。icount の trigger が有効な間 (`icount_active`)、commit は lane 0 だけを retire させる (`icnt_ok`)。count が 1 から 0 になったら pending とし、次の命令の前に発火する: action = 1 なら `dm_pend_q` (cause 2)、action = 0 なら epc = `arch_next_pc_q` の breakpoint の trap を `irq_take` と同じ受付点で取る。pending の保持と発火する mode の条件は spec に従い、`trig_unit` が持つ。理由: lane を 1 本に絞れば count の境界が group の途中に来ず、count を数える経路が 1 bit の加算で済む。icount はデバッガの step の代わりにしか使われず、性能は問わない。
- hit bit は、受け付けた (DEBUG か TRAP になった) op の `trig_hit` で立てる。照合しただけでは立てない。
- 【MD 手順 6 で決定】`trig_unit` は `src/core/debug/trig_unit.veryl` に置き、`heliodor_core` が instantiate する。CSR の読みは `trig_unit` が `fu_sys` の読みの番地 (`ep_csr_a`) から作り、csr が 0x7A0-0x7A5 でそれを返す (`csr.i_trig_rd`、§C.5 の 1 本の読出しのまま)。書き込みは commit の `CsrCm` (wr_en、wr_addr、wr_data) を `trig_unit` が直接見る。`TrigCfg` (`core_types`、trigger ごとの bit 列 x/ld/st/chain/dm と match、tdata2) は登録済みの trigger の状態、csr の priv と `debug_mode`、tcontrol.mte の組合せ関数で、これ自体は register にしない。理由: 入力はどれも register で、変わるのは full kill を伴う CSR 書き込み、trap、xRET、入場と dret のときだけなので、組合せでも f0 と m1 から見て op の commit 済みの値である。register にすると priv が変わった直後の 1 サイクルに古い構成が残る。
- 【MD 手順 6 で決定】tdata1 の WARL: type 6、3、15 以外の書き込み (legacy の mcontrol (2) を含む) は disabled (15) になる。mcontrol6 の match は 4 以上を 0、action は 0 と 1 以外を 0 にし、action 1 は dmode = 1 のときだけ残す。dmode は Debug Mode の書き込みでだけ 1 になる。chain は最後の trigger では 0 で、dmode = 0 の trigger から dmode = 1 の次の trigger へは chain しない。hit (mcontrol6 の hit0、icount の hit) は書ける。理由: OpenOCD は tinfo で type を選び、未対応の type の書き込みが読み返しで分かれば足りる。
- 【MD 手順 6 で決定】照合する値: execute は命令の先頭の address だけ (spike と同じ。32 bit の命令の 2 つ目の halfword には一致しない)、load と store はアクセスの全 byte `[va, va + size)` (CBO は 64 byte の line、amocas.q は 16 byte) で、match 0 は tdata2 がその範囲に入るとき、1 は NAPOT の領域と範囲が重なるとき、2 は範囲の最後の byte が tdata2 以上、3 は最初の byte が tdata2 未満のときに一致する。CBO (cbo.zero、clean、flush、inval) はすべて store として照合し、tval はアクセスの VA (CBO は rs1) である (U35)。
- 【MD 手順 6 で決定】line 跨ぎのアクセスは、各 pass が自分の半分ではなくアクセス全体の byte 範囲で照合する。したがって hi の半分の一致も最初 (lo) の pass が報告し、lo の pass の page fault や access fault より上に来る。一致した pass は DTLB を引かず walk も出さない (`m1_lk` に `!m1_trig`)。理由: 本節の「各 pass が自分の範囲で照合して OR」では U50 の順序の食い違いが残るが、アクセス全体で照合すれば breakpoint が同じアクセスの fault より上という特権仕様の順序がそのまま成り立つ。照合は VA だけなので翻訳は要らない。walk を出さないのは、timing before のアクセスが D bit の更新 (nonspec の walk) も起こさないためである。U50 はこれで閉じる。
- 【MD 手順 6 で決定】execute の照合の配送: `ifu` は f0 で block ごとに `FetchId.tr_hit[NH]` (halfword ごとに、そこで始まる op が発火させる trigger の mask) と `tr_dm[NH]` を作り、`extract` が op の先頭 halfword の値を `trig_exc` で `ExcRec` にする。block を跨ぐ 32 bit の op (carry) は前の block の最後の halfword の値を `x1_scx_q` に載せ、上半分の fault より上に置く。chain の解決と action の選択は照合点ごとに `core_types::trig_fire` で行い、chain は連続した trigger のすべてが同じ照合点で一致したときだけ発火する。action 1 の chain と action 0 の chain が同時に発火したら Debug Mode に入り、hit はその chain の trigger だけに立てる。tcontrol.mte の規則は chain の action (最後の trigger の action) で判定する。
- 【MD 手順 6 で決定】icount: 数える事象は Debug Mode の外の lane 0 の record (retire と trap record) と割込みの受付で、step の `step_n_q` と同じ集合である。数えるのは事象のサイクルの特権が有効な trigger だけで、count が 1 から 0 になったら pending を立てる。pending は有効な mode で `o_icnt_dm` (action 1) か `o_icnt_bp` (action 0) になる。`icnt_dm` は `dm_req` の項で、cause は haltreq と step より上の 2 (spec の cause の優先順位。spike は step を先に報告するが spec に従う)。`icnt_bp` は `bp_take` として割込みの後 (同じサイクルに割込みが受け付けられるならそちらが先) に受け付け、`trap_unit` が cause 3、tval 0、epc `arch_next_pc_q` の trap にし、commit は lane 0 に trap record (insn 0) を出して order を 1 進める。取った pending は消え、hit が立つ。pending は debugger も書ける。CSR 書き込みと同じサイクルの減算は書き込みが勝つ。理由: trap record にすれば retire_mon と tracer の既存の規則 (trap record は order を 1 消費する) のまま扱え、spike の振る舞い (次の命令の位置で breakpoint の例外) とも一致する。
- 【MD 手順 6 で決定】LR の retire record の `mem_paddr`: LR は scan に載らないので `lq` の line を書くスナップショットが無く、record の paddr は entry の前の持ち主の値だった (load の record の paddr は hash に入らないので lockstep では見えない)。`dm_trig_ldst` で DM data 領域の前の持ち主の paddr が出て `chk_debug` bit 4 が立ったので、`LqSnap.lr` で LR の line だけを書くようにした。LR の entry は park せず scan にも載らないので、振る舞いは変わらない。
- 【MD 手順 10 で確認】(U35) action 0 の trigger の 23 ケース (execute の 32 bit の op と奇数 halfword の 16 bit の op、load と store のアクセス内の byte と範囲の外、AMO の load と store、LR と SC、cbo.zero/clean/flush/inval の store と load の bit、line 跨ぎの load の上と下の line、match 2/3/1、M の icount) を、同じ ELF で spike と heliodor に走らせて比べた (`test/debug/xcheck/run_xcheck.sh`。結果は OpenOCD で読む)。一致の有無は 23 ケース中 22 で同じで、一致したケースの mcause と mepc はすべて同じ。違いは 2 種類: (1) 予約の無い SC を spike は照合しない (store が起きないため)。heliodor は上の決定どおり成否によらず store として照合する。(2) load、store、CBO の tval を、spike はアクセスの範囲で最初に一致した byte の番地 (CBO も line の中のその byte) にし、heliodor はアクセスの VA (CBO は rs1) にする。アクセスの先頭の byte が一致するケース (AMO、LR、match 3、NAPOT の先頭) は同じ値になる。execute と icount (0) の tval は一致する。spike は tcontrol を持たず、M の action 0 を mstatus.MIE で許すので (spec が認める他方の方式)、program は tcontrol.mte と mstatus.MIE の両方を立てる。本節の選択 (tval はアクセスの VA、SC は成否によらず照合) は変えずに記録する。spike に合わせるなら、`mem_pipe` の照合が一致した最初の byte の番地を `ExcRec.tval` に載せる変更になる。OpenOCD と GDB は action 0 の tval を使わないので、GG には影響しない。
- 【MD で決定】(U35) 予約の無い SC の照合と、load、store、CBO の action 0 の tval (アクセスの VA、CBO は rs1) は、いまの振る舞いのまま変えない (RTL の変更なし)。理由: どちらも spec の範囲内で、spike との差は spec が実装に任せた選択の違いである。SC を成否によらず照合すると、照合点 (`mem_pipe`) が SC の成否を待たずに済み、trigger は他の store と同じ規則のままである。tval のアクセスの VA は、match の種類によらず fault の tval と同じ値になる。spike との差は §D.6 の【MD 手順 10 で確認】のとおりで、OpenOCD と GDB はこれらの値を使わない。

### D.7 DM と hart: debug memory と実行ベースの abstract command

【決定】abstract command は実行ベースにする。DM は Access Register を命令列に変換して debug memory に置き、halt 中の hart がそれを実行する。DM から hart の register file を直接読み書きする経路は作らない。理由: 新コアのアーキレジスタは arch RAT の先の PRF にあり、DM から直接読むには PRF の読出ポートと RAT の lookup を足すことになる (§X.2 の PRF のポート数を動かす)。実行ベースなら、GPR、FPR、CSR の区別も、FS=Off などの合法性も、通常の命令の規則がそのまま効く。

DM と core の間の配線は hart ごとに次だけである:

| 信号 | 向き | 意味 |
|---|---|---|
| `i_dm_haltreq` | DM → core | level。core は 1 サイクル登録して使う (D.4) |
| `i_dm_hartreset` | DM → core | hartreset の要求 (D.13) |
| `o_dm_quiet` | core → SoC | hartreset の前の quiesce が済んだ (D.13) |
| `o_dm_stoptime` | core → SoC | `debug_mode && dcsr.stoptime` (登録済み、D.9) |
| `i_dm_halt_pc`、`i_dm_exc_pc` | SoC → core | 静的入力。`i_reset_pc` と同じ理由 (§4.5) でパラメータにしない |

【決定】halt と resume の handshake は debug memory の flag だけで行い、halted/running/resumeack の専用の配線を持たない。理由: hart の入場は必ず debug ROM の実行を経るので、「halted」を ROM が HALTED を書いた時点と定義すれば、spec の意味 (hart が DM の指示を待っている) にそのまま一致する。core は ROM の存在を知らず、入場、dret、Debug Mode の規則だけを持つ。

debug memory の配置 (`DM_BASE` は SoC のパラメータ。値は U38 で 0x0000_4000 に決定):

| 領域 | 範囲 | PMA (§S.2) | 中身 |
|---|---|---|---|
| DM code | `DM_BASE` から 4 KiB | target DEBUG、executable、uncached、idempotent | debug ROM (halt の入口と例外の入口)、abstract command の命令語 (ABS)、progbuf 8 語、impebreak の ebreak 1 語 |
| DM data | `DM_BASE + 0x1000` から 4 KiB | target DEBUG、uncached、io_ordered | data0-1、hart ごとの flag (GO、RESUME)、hart が書く HALTED、GOING、RESUMING、EXCEPTION |

- 2 領域に分けるのは、§S.2 の不変条件 (`executable=1` なら `idempotent=1`、領域の最小単位 4 KiB) を満たしつつ、hart が書く flag を IO (non-posted、1 回だけ) にするためである。hart の data 領域へのアクセスは `io_unit` が head で行い、DM code の fetch は ROM と同じく I read slot の single beat で行う (§S.4)。
- 【MD 手順 2 で決定】(U38) 領域内の offset (`DM_BASE` から。`dm_pkg` と `src/peripheral/dm/dm_rom.S` が同じ値を持つ):

  | offset | 中身 | 手順 |
  |---|---|---|
  | 0x000 | halt の入口 (`i_dm_halt_pc = DM_BASE`) | 2 (ROM)、3 (配線) |
  | 0x004 | 例外の入口 (`i_dm_exc_pc = DM_BASE + 4`) | 2 (ROM)、3 (配線) |
  | 0x000-0x2FF | debug ROM (手順 5 で 72 語) | 2 |
  | 0x300-0x32F | ABS (生成コード 12 語) | 5 |
  | 0x330-0x34F | progbuf0-7 | 5 |
  | 0x350 | impebreak の ebreak | 5 |
  | 0x1000、0x1004 | data0、data1 | 5 |
  | 0x1100、0x1104、0x1108、0x110C | hart が書く HALTED、GOING、RESUMING、EXCEPTION (32 bit の語) | 2 (HALTED、RESUMING)、5 (GOING、EXCEPTION) |
  | 0x1400 + h | hart h の flag の byte。bit 0 が GO、bit 1 が RESUME (8 hart で 1 dword) | 2 (RESUME)、5 (GO) |

  ROM は位置独立で、`auipc` で自分の位置から data 領域 (+0x1000) を指す。理由: ROM の命令語が `DM_BASE` に依存しないので、ROM を `DM_BASE` ごとに作り直さずに済む。x0 を base にした絶対番地 (spike の形) は ±2 KiB にしか届かず、boot ROM が [0, 0x4000) を占めるので使えない。そのため ROM は base に s1 を使い、s0 と s1 の両方を dscratch0/1 に退避する。ROM の data 領域へのアクセスは spike の ROM と同じく `dcsr.mprven` を一時的に落として行う (mstatus.MPRV が M の物理番地から外さないように)。命令列は `dm_rom.S` が正本で、`gen_dm_rom.py` が `dm_rom_pkg` の定数を生成する。
- 【MD 手順 2 で決定】(U38) `hartinfo` は `nscratch = 1`、`dataaccess = 0`、`datasize = 0`、`dataaddr = 0` とする。理由: spec の `dataaddr` は x0 を base にした 12 bit の符号付きの絶対番地で、`DM_BASE + 0x1000` の data0 は表せない。dataaccess = 1 で番地を偽ると、OpenOCD は data を scratch として使う progbuf (`scratch_reserve`) で誤った番地を読み書きする。dataaccess = 0 なら OpenOCD は progbuf か work area を scratch に使い、RV64GC では FPR の読み書きも `fmv` で済む。data0/data1 は ROM と生成コードのために debug memory に置いたままにする (デバッガに公表しないだけ)。`nscratch` は U38 の推奨どおり 1 (ROM と例外の入口は dscratch を command の間の一時領域としてしか使わない)。

ROM の手順 (命令列は `dm_rom.S`、U38。spike の DM と同じ流れ):

1. 入口 (`i_dm_halt_pc`。入場と Debug Mode 中の ebreak の両方): s0 (と s1) を dscratch0/1 に退避し、`fence` で自分の committed store と queued atomic を見えるようにする (D.10)。mhartid を HALTED に書く。
2. 自分の flag を IO load の loop で待つ。GO なら GOING を書き、`fence.i` の後に s0/s1 を戻して ABS へ飛ぶ。RESUME なら RESUMING を書き、`fence.i` の後に s0/s1 を戻して dret を実行する。
3. ABS の最後 (postexec が無ければ ABS の直後の ebreak、あれば progbuf の後の impebreak) の ebreak は Debug Mode の ebreak なので、入口 (1) に戻る。
4. 例外の入口 (`i_dm_exc_pc`): s0 と s1 を退避して EXCEPTION を書き、s0 と s1 を戻してから入口 (1) に戻る (入口が hart の s0/s1 を退避し直せるように)。

| hart の書き込み | DM の解釈 |
|---|---|
| HALTED (hartid) | その hart で command が実行中なら完了 (`abstractcs.busy := 0`)。そうでなければ halted := 1 (halt group の伝播の起点、D.12) |
| GOING | その hart の GO を下ろす (手順 5 で値は mprven の bit、下の【MD 手順 5 で決定】) |
| RESUMING | RESUME を下ろし、halted := 0、resumeack := 1 |
| EXCEPTION | cmderr := 3 (exception)、busy := 0 |

- 【MD 手順 2 で決定】hart ごとの状態 (halted、resumeack、RESUME と GO の flag) は `dm` が持ち、`dm_mem` は状態を持たない bus の slave (ROM と flag の読み、hart の書き込みの decode) にする。理由: dmactive = 0 と DM の reset で消える状態を 1 か所に置ける。hartid が `N_HARTS` 以上の書き込みは捨てる。
- 【MD 手順 2 で決定】resumereq は、書き込みの時点で halted の選択 hart にだけ RESUME を立て、選択 hart の resumeack は halted かどうかによらず下ろす (spec の文言どおり。haltreq = 1 と同時の resumereq は無視する)。spike は走っている hart にも RESUME を立てるが、それでは次の halt の直後に hart が勝手に再開する。
- 【MD 手順 2 で決定】選択した hart が存在しないとき、dmstatus は anynonexistent と allnonexistent だけを立て、他の all* と any* は 0 にする (空集合の「all」を真にしない)。

- abstract command: Access Register の GPR (0x1000-0x101F)、FPR (0x1020-0x103F)、CSR (0x0000-0x0FFF) を、aarsize 2 と 3、transfer、write、postexec で受ける。aarpostincrement と 128 bit は持たない (cmderr = 2)。ROM が使う s0/s1 は ABS に入る前に戻っているので、progbuf は hart の GPR をそのまま見る (spec の要求)。生成コードが s0/s1 を対象にするときと、base の作り方に使う dscratch の本数と `hartinfo.nscratch` は U38。FPR と FP CSR は FS = Off なら不正命令になり cmderr = 3 を返す (デバッガが mstatus.FS を上げる。spec が許す振る舞い)。
- 【MD 手順 5 で決定】(U38) 生成コード (`src/peripheral/dm/dm_abs.veryl`) は 12 語の固定の枠で、使わない語は nop にする: (0) probe、(1)(2) `csrw dscratch0, s0`、`csrw dscratch1, s1`、(3) CSR の読み (`csrr s0, csr`) か s1 の読みのための `csrr s0, dscratch1`、(4) `csrci dcsr, mprven` (GOING で報告された mprven が 1 のときだけ)、(5) `auipc s1, 1` (data0 の base、位置独立)、(6) data0 との転送 (`ld/lw/sd/sw/fld/flw/fsd/fsw`、offset -0x314)、(7) `csrsi dcsr, mprven` (4 と同じ条件)、(8) CSR の書き込み (`csrw csr, s0`) か s0/s1 の書き込みのための dscratch への書き込み、(9)(10) s0/s1 を dscratch0/1 から戻す、(11) postexec が無ければ ebreak、あれば nop で progbuf に落ちる。理由: probe (FPR は `fmv.x.d/w x0, f`、CSR の読みは `csrrs x0, csr, x0`、read-only の番地 (csr[11:10] = 3) への書き込みは `csrrw x0, csr, x0`) は転送と同じ条件でだけ fault し、他の効果を持たない。probe は全 GPR が hart の値のときに実行されるので、例外の入口が退避する s0/s1 は正しく、probe の後の語は fault しない (生成コードの途中の fault で s0/s1 の退避先が食い違う窓を作らない)。CSR の読みを (4) より前に、書き込みを (7) より後に置くので、dcsr の読み書きも mprven を含めて正しい。
- 【MD 手順 5 で決定】(U38) ROM の GOING の書き込みは hartid ではなく hart の `dcsr.mprven` の bit (0 か 0x10) を運び、DM はそれを command の間 (`mprven_q`) 保持して生成コードの (4)(7) に使う。ROM は GOING を書く前に mprven を落とし、書いた後に戻す。GOING と EXCEPTION は command の実行中にだけ効き、完了の HALTED は command の hart (開始時の hartsel、`cmdh_q`) のものだけを数える。理由: 生成コードは data0 の base と CSR の値で s0/s1 を使い切るので、mprven の旧値を hart 側に置く場所が無い。command を実行する hart は 1 つなので hartid は要らない。
- 【MD 手順 5 で決定】command の進行: 開始 (`command` の書き込みか autoexec、`busy = 0` かつ `cmderr = 0`) で、`cmd_err` (cmdtype 0 以外、aarpostincrement、transfer のときの aarsize 2/3 以外と GPR/FPR/CSR 以外の regno と dscratch0/1) なら cmderr 2、選択 hart が halted でなければ 4、transfer も postexec も無ければ何もせず完了、それ以外は busy := 1 で GO を立てる。GOING で GO を下ろし (`run_q`)、その後の HALTED で完了、EXCEPTION で cmderr 3 として完了する。GOING より前の HALTED は ROM の待ちの loop のもので command を終えない。cmderr は 0 のときだけ書かれ、busy 中の data/progbuf の読み書き、command、abstractauto、abstractcs の書き込みは cmderr 1 になり、効果を持たない (abstractcs の W1C も busy 中は効かない)。autoexec は読みの値を返した同じ edge で command を再び開始する。`command` は 0 を読む。dmactive = 0 で data、progbuf、command、abstractauto、cmderr も消える。理由: spec の cmderr の文言 (「0 のときだけ書かれる」、busy の対象) どおりで、読みの副作用を DMI の 1 アクセスに 1 回にする D.3 の規則にそのまま乗る。
- 【MD 手順 5 で決定】Access Register の細部: size 2 の GPR/CSR の書き込みは `lw` (符号拡張)、FPR は `flw` (NaN-box)。spec は部分書き込みの上位 bit を規定しない。dscratch0/1 は生成コードが s0/s1 の退避に使うので Access Register では扱えず、読みも書き込みも `cmd_err` が cmderr 2 (not supported) にする (書き込みを通すと、(9)(10) の戻しが書いた値を s0/s1 に入れてしまう)。`hartinfo` は手順 2 のまま (`dataaccess = 0`)、`abstractcs` は `datacount = 2`、`progbufsize = 8`、`dmstatus.impebreak = 1` を公表する。
- DM の固定値: `progbufsize = 8`、`impebreak = 1`、`datacount = 2` (RV64 の 64 bit の値を data0/data1 で運ぶ)、`hartinfo.dataaccess = 0` (上の【MD 手順 2 で決定】)、`hasresethaltreq = 1`、abstractauto の autoexecdata/autoexecprogbuf を持つ、`authenticated = 1`、`confstrptrvalid = 0`、`nextdm = 0`、dmstatus.version は 1.0 を示す値 (3)。機能を入れる手順 (impebreak と progbufsize と datacount は 5、hasresethaltreq は 9) までは 0 を返し、持たない機能を公表しない。
- 【決定】hart は ABS へ飛ぶ前と dret の前に必ず `fence.i` を実行する (ROM の手順 2)。理由: DM code は uncached でも、front end は ROM の flag の読みが retire する前に、予測に従って ABS や dpc の先を先読みしうる。`fence.i` の full kill (§C.6) により、GO を観測した後の内容で fetch し直す。SBA や progbuf の store で書き換えた命令についても同じ (D.10)。

### D.8 PMP と PMA の免除

- 【決定】DM の 2 領域は PMA の target `DEBUG` とし、「target が DEBUG で `debug_mode = 0` ならアクセス fault」の規則を `ifu` (命令アクセス fault) と `mem_pipe` (load/store アクセス fault) が `pma_check` の結果に適用する。理由: debug memory を通常の実行から見えなくする。`debug_mode` は入場と dret の full kill でしか変わらないので、翻訳時に読む値は op から見て正しい。
- 【決定】Debug Mode 中の DM 領域へのアクセス (fetch、load、store) には PMP を適用しない。それ以外のアクセスは M の通常の規則 (lock された entry を含む) に従う。理由: lock された PMP の entry が DM 領域を覆うと、デバッガは hart を二度と動かせない。免除は「Debug Mode かつ DM 領域」に限り、免除の判定は `pma_check` の target だけから作る (アドレスの比較を足さない)。
- DM 領域は DTS にも `sail.json` にも載らない。§5.11 PM6 の照合スクリプトは target DEBUG の領域を照合から外す。
- 【MD 手順 3 で決定】規則の実装: `ifu` (f0) と `mem_pipe` (m1) は、target DEBUG で `debug_mode = 0` なら `pma_check` の結果を全 0 の属性 (hole) に置き換え、Debug Mode の target DEBUG では PMP の拒否を捨てる。理由: hole に置き換えれば、Debug Mode の外の振る舞いは cause と tval を含めて MD の前 (DM の番地が hole だった) と同一で、wrong path の fetch も icache に要求を出さない。これが §9.3 の idle 等価の根拠になる。`ptw` の最終 PA の検査は変えない (Debug Mode の外で DM 領域を指す PTE は、walk の終わりではなく再発行の lookup で同じ access fault になる)。`chk_io_mon` は target DEBUG の record を IO として数えない (debug memory は監視する device ではない)。
- SBA は hart の PMP を経由しない (system bus の master であり、PMP は hart ごとの検査である)。PMA は `pma_check` で引き、hole と DM 領域は `sberror = 2` にする (D.11)。

### D.9 stopcount、stoptime とカウンタ、mtime

- stopcount: `dcsr.stopcount = 1` の間、csr は mcycle、minstret、hpmcounter を進めない。Debug Mode の record (`o_retire_dm`) で minstret を進めないのは、この規則の一部である。
- 【決定】stoptime: mtime は CLINT が全 hart で共有しているので、`i_time_stop = AND over h (o_dm_stoptime[h])` の間だけ止める (CLINT の追加入力、V14 の枝は 0)。理由: spec の stoptime は hart-local な timer を対象にしており、この platform には hart-local な timer が無い。走っている hart がある間に共有の mtime を止めると、その hart の時刻が実時間からずれる。全 hart が止まっているときだけ止めるのが、spec の意図 (デバッグで止めている間に時間が進んで timer 割込みが溜まらない) を保つ最も近い形である。N = 1 では spec の意味と一致し、OpenOCD の SMP 構成は全 hart を一緒に止めるので実用上も止まる。
- `MTIME_SRC = CYCLE` の prescaler も `i_time_stop` の間は進めない。`MTIME_SRC = INSTRET` の tick は印の付いた record を数えない (§S.5)。
- Sstc の stimecmp と CLINT の mtimecmp は mtime を比べるだけなので、変更は無い。
- 【MD 手順 4 で決定】stopcount は `debug_mode && dcsr.stopcount` の間 mcycle、minstret、mhpmcounter3-31 の増分を止める (CSR の書き込みは効く)。Debug Mode の record (dret を含む) はこの間 minstret を進めない。stoptime: csr の `o_dm_stoptime = debug_mode && dcsr.stoptime` (どちらも register) を core と wrapper が出し、SoC が全 hart の AND を `time_stop` として CLINT の `i_time_stop` に渡す。CLINT は `i_time_stop` の間 mtime も内部の prescaler (`MTIME_DIV = 10` の CYCLE) も進めず、外部の tick (`i_tick_sel`) はその間捨てる。SoC の `mt_acc_q` (他の `MTIME_DIV` の CYCLE と INSTRET の累算) も止める。V14 の枝は `o_dm_stoptime` を 0 にするので `time_stop` は 0 である。dcsr の step、stepie、stopcount、stoptime は書けるようになり、reset 値は 0 (D.13)。検証は `test_step` (Debug Mode の mcycle と minstret、`o_dm_stoptime`) と `test_clint` (`i_time_stop` の間 mtime と prescaler が止まる) で、SoC の AND と N=1 の mtime の停止は手順 5 の GD `dm_counters` で確かめる。

### D.10 メモリの一貫性: halt、SBA、progbuf と fence.i

- halt の時点: ROM の入口の `fence` (drain = 1、`sb.ordering_empty` を待つ、§C.6) で、それまでに retire した store と queued atomic (M4 で ASQ を入れた場合) は自 hart の dcache に入る。dcache は coherent なので、その後の SBA の読み (D.11) は最新の値を見る。
- SBA の書き込みは mem_ctrl を通る coherent な書き込みで、所有者を recall し、L1D の sharer を invalidate する (D.11)。I 側の line は directory に載らないので (§S.6)、SBA の書き込みは icache を invalidate しない。再開する hart は ROM の手順で `fence.i` を実行するので (D.7)、書き換えた命令 (software breakpoint の ebreak の挿入と除去を含む) を必ず fetch し直す。
- progbuf の store は hart 自身の store で、通常の SB と dcache を通る。同じ hart の命令として見えるのは `fence.i` の後であり、ROM は ABS へ飛ぶ前と dret の前に必ずそれを実行する。
- SMP: debug で止めた hart はすべて ROM を通って再開するので、他 hart が書き換えた命令についても `fence.i` の条件 (RISC-V の規約、§F.10) が自動で満たされる。

### D.11 SBA: mem_ctrl と memory_bus への経路

- `dm_sba` は spec の sbcs (sbversion 1、sbaccess 8/16/32/64、sbreadonaddr、sbreadondata、sbautoincrement、sbbusy、sbbusyerror、sberror)、sbaddress0/1、sbdata0/1 を持ち、アクセスを 1 つずつ出す。sbasize は PA の幅 56 (§5.1)。
- 経路: DRAM の番地は mem_ctrl の uncached な single-beat の経路で読み書きし、非 DRAM の番地 (CLINT、PLIC、UART、ROM) は memory_bus の read/write channel を通す (§S.3 の非 DRAM の読みと同じ)。DRAM の読みは、他の L1 が所有する line を recall してから読む。【M4 手順 7 で確定】M4 で入れた `mem_ctrl` の `i_hunc=1` の 1 beat の読み (§5.11 の U28、§S.3) をそのまま使えばよい。`i_iread` の line 読みではない (line は転送せず、sharer にも L2 にも入らない)。DRAM の書き込みは、所有者の recall の後に書き、sharer を invalidate する (hart の write-through と同じ義務、§S.3)。
- 依存: DRAM の uncached 読みで他 hart の dirty コピーを recall することは、M4 に残した U28 の残り (§5.11) である。M4 手順 7 で入った (DRAM の読み側)。MD はそれを前提にする (D.16)。SBA の書き込み側の recall (所有者の recall の後に書き、sharer を invalidate する) は未検証である。MD で directed test を書く。
- mem_ctrl への接続形は U33 (推奨は SBA 専用の slot を 1 本足す形)。MM の後は、SBA の DRAM アクセスも他の slot と同じ AXI4 の ID 空間に乗る (§MM.3)。
- エラー: hole と DM 領域は `sberror = 2`、size に整列していない番地は 3、128 bit の要求は 4。bus は必ず応答するので timeout (1) は起きない。
- SBA は走っている hart と並行に動いてよく、coherent な追加の agent として振る舞う。SBA の書き込みと hart の store の間の順序は保証しない (spec どおり)。
- 【MD 手順 7 で決定】(U33) 推奨 (a) を採る。`mem_ctrl` の最後の slot (`SBA_S = N_HARTS × SPH`) を SBA 専用にし、どの hart にも属さない (directory の hart の one-hot、`eng_self`、`o_cadd`、c2c に入らない)。slot は新コアの `mem_ctrl` に常にあり、`AXI_ID_W` は `$clog2(2 × N_HARTS + 1)` (N=1 で 2、N=2 で 3、N=4 で 4) になる。install の選択の slot 番号は導出幅 (`SLOT_W`) にした (§S.7 の MD 行)。SBA の slot は全 encoder で最下位の優先度なので、SBA が要求しない限り slot の調停は MD の前と同じである。理由: §9.3 の idle 等価をこの形で保てる (手順 7 の結果を参照)。
- 【MD 手順 7 で決定】経路: DRAM と ROM の読みは SBA の slot の `i_hunc` の 1 beat (U28 の経路そのまま。MM の後は ROM も AXI の側にあるので、上の「ROM は memory_bus」は ROM について改める)。DRAM の書き込みは、slot が LOOKUP で所有者がいなくなるまで待ち (recall は lookup の recall engine が行う)、`ST_UNCD` で line を保持して `o_sba_wok` を出し、SoC がその間に write channel を 1 サイクル SBA に渡す (`sba_wfire`、`i_w_sba`)。slot が line を保持している間は per-line の直列化で他の accept が入らないので、書き込みまでに L1 が line を再び所有することは無い。書き込みは書き手の hart を持たないので、`mem_ctrl` は全 sharer を invalidate し (`w_hart_oh` を 0)、L2 の directory は sharer を全部消す (`l2cache` の追加入力 `i_w_nohart`、既定 0 で V14 は不変)。理由: hart の書き込みと同じ write-grant veto を使うと、SBA が write channel を握ったまま所有者の WB を待つことになり、N=1 で自 hart の WB が write channel に乗れず deadlock する。recall を slot の側で済ませれば write channel を持つのは 1 サイクルだけである。
- 【MD 手順 7 で決定】device (target IO: CLINT、PLIC、UART) は最初のサイクルに 1 回だけアクセスする。そのサイクルは hart の bus の read 要求を落とし (`bus_in_rreq`)、write grant を止める (`wgrant_ok`) ので、device のポートは SBA だけが使う。SBA の device アクセスは `o_io_obs` に出さない (`chk_io_mon` は hart の retire record と照合するため)。ROM への書き込み、DM の 2 領域、hole は bus に出さずにそのサイクルに sberror = 2 で完了する。
- 【MD 手順 7 で決定】`dm_sba` は `dm` と別のモジュールで DM のドメイン (`i_dm_rst`) にあり、DMI の読みは SoC が `dm` の読みと OR する。sbcs は busy の間も書ける (アクセスは開始時に size、番地、data を latch する)。読みは sbdata1:sbdata0 を 0 拡張で埋める。書きは access の size の byte だけを書く (sbdata の残りの byte は使わない)。dmactive = 0 はすべてのレジスタを reset し、未完了の要求を取り下げる (mem_ctrl の slot は要求者の離脱を許す)。sbaccess の 5-7 は 4 と同じく sberror = 4。

### D.12 SMP: hart の選択、hasel、haltsum、group

- hartsel: `hartsello` の下位 `idx_w(N_HARTS)` bit だけを持つ (他は WARL で 0)。存在しない hart を選ぶと dmstatus の anynonexistent/allnonexistent を立てる。
- hasel と hart array mask: `hawindowsel` は 0 だけ (N_HARTS ≤ 8 ≤ 32)、`hawindow` は `N_HARTS` bit。hasel = 1 なら hartsel と mask の和集合が選択で、haltreq、resumereq、hartreset、ackhavereset、setresethaltreq/clrresethaltreq はその全 hart に効く。dmstatus の any*/all* はその集合で集計する。abstract command は hartsel の 1 hart だけで実行する (spec)。
- haltsum0 の bit h は hart h の halted。haltsum1-3 は持たない (32 hart 以下では不要。spec どおり 0 を読む)。
- halt group と resume group (dmcs2、`hgselect = 0` だけ。外部 trigger の group は持たない): group の数は `N_HARTS` (どの hart も別々の group に置ける最小の数)。group 番号の意味 (0 の扱いを含む) は spec の dmcs2 に従う。
- 【決定】group による停止の伝播は DM の中で行う。hart h が新しく halted になった (HALTED の書き込みが command の完了でない) サイクルの次に、同じ halt group の走っている hart に haltreq を出し、それらが halted になるまで保持する。core 側は通常の haltreq として受け付ける (cause 3)。resumereq が resume group の hart に効いたら、同じ group の halted な全 hart に RESUME を立てる。理由: hart の間に配線を足さずに済み、伝播の遅れは ROM の入口の命令数と受付の待ち (`head_started_q`、有界、D.4) で決まる。
- 【MD 手順 8 で決定】選択の集合 `sel_m` は「hartsel の hart (存在すれば)」と「hasel = 1 なら hawindow の hart」の和である。dmcontrol の書き込みが haltreq と resumereq を効かせる集合は、書いた hartsel と hasel と今の hawindow で作る (spike と同じ)。hawindow は `N_HARTS` bit しか持たないので、存在しない hart を選ぶ手段は hartsel だけになり、anynonexistent は「hartsel が hart を指さない」、allnonexistent は「`sel_m` が空」である。all* (allhalted、allrunning、allresumeack) は、選択に存在しない hart が 1 つでもあれば 0 にする (手順 2 の「空集合の all を真にしない」の一般化)。any* は選択の中の存在する hart で見る。abstract command と dmcs2 の group の読みは hasel によらず hartsel の 1 hart で決まる。hartsel の幅は `idx_w(N_HARTS)` のままなので、N = 2 と 4 では hartsel のどの値も存在する hart を指し、anynonexistent は N = 1 (hartsel = 1) でしか起きない。
- 【MD 手順 8 で決定】hawindowsel は 0 だけ (書き込みは捨てて 0 を読む)。haltsum0 は `halted_q` をそのまま返す (`N_HARTS` ≤ 8 なので hartsel[19:5] は常に 0)。haltsum1-3 は持たず 0 を読む (spec はどれも 33 hart 未満では不要としている)。
- 【MD 手順 8 で決定】dmcs2: group の番号は 1..`N_HARTS` で、0 は group 無し (spec)。幅は `$clog2(N_HARTS + 1)` で、`N_HARTS` を超える番号の hgwrite は何も変えない (WARL)。grouptype は register として保持し、group の読みは hartsel の hart の、grouptype の側の group を返す。hgwrite は書いたその grouptype で、今の `sel_m` の全 hart の group を書き換える。hgselect は 0 に固定し (外部 trigger を持たない)、hgselect = 1 の hgwrite は無視する。dmexttrigger は 0 を読む。dmactive = 0 で hasel、hawindow、grouptype、全 hart の group が消える。理由: group が `N_HARTS` 個あれば、どの分け方 (全 hart を別々の group に置くことを含む) も表せる。
- 【MD 手順 8 で決定】伝播の RTL: HALTED の書き込みで `halted` が 0 から 1 になった hart (`new_halt`。ROM の待ちの loop と command の完了の HALTED は `halted` が既に 1 なので入らない) と同じ 0 でない halt group の hart に、次のサイクルから `ghreq_q` を立て、その hart が halted になるまで保持する。core への haltreq は `haltreq_q | ghreq_q` で、dmcontrol.haltreq の書き込みは `ghreq_q` に触れない。dcsr.cause は 3 (D.4 の【決定】)。resume group は、resumereq が RESUME を立てる hart (選択の中の halted な hart) と同じ 0 でない resume group の halted な hart に、同じ edge で RESUME を立て、その resumeack も下ろす (自分の RESUMING で再び立つ)。走っている hart への resumereq は group を動かさない (再開していないので)。
- 【MD 手順 8 で決定】havereset と unavail は手順 9 で入れる。手順 8 の dmstatus の anyhavereset/allhavereset と anyunavail/allunavail は 0 のままで、ackhavereset は効果を持たない。理由: havereset と unavail を立てるのはどれも reset (power-on、ndmreset、hartreset、D.13) であり、立てる源の無い hart ごとの register を先に置くと DEAD なフィールドになる。手順 9 は hart ごとの `havereset_q` を `sel_m` で ackhavereset から下ろし、any/all を halted と同じ式で作ればよい。

### D.13 reset

| reset | 範囲 | 起こし方 | 備考 |
|---|---|---|---|
| power-on | 全体 (`rst`) と DM (`i_dm_rst`) | SoC の外 | harness は両方を同じ信号にする |
| dmactive = 0 | DM の状態 (dmactive 以外) | DMI の書き込み | DM は haltreq、ndmreset、hartreset を出さない |
| ndmreset | DM と APB 以外のすべて (全 hart、L1、L2、mem_ctrl、周辺) | dmcontrol.ndmreset | DM の登録済み出力を SoC の reset 木に OR し、1 の間 reset を保つ |
| hartreset | 選択した hart の core ドメイン | dmcontrol.hartreset | quiesce の後 (下記) |

- 【決定】hartreset は hart の core ドメイン (front end、rename、scheduler、LSQ と `sb`、`csr`、`trig_unit`、TLB と `ptw`、icache) だけを reset し、dcache とその coherence agent は reset しない。reset の前に core が quiesce する: `i_dm_hartreset` を受けた core は、haltreq と同じ受付点 (D.4) で in-flight の op を full kill して fetch を止め、`!head_started_q`、`sb.resource_empty`、dcache の MSHR と書き込みの idle、`islot_arb` の idle、D と I の `ptw` の idle (M4 の A/D の owned RMW が line を pin しているため、§5.13.1 の【M4 で確認】) がそろったら `o_dm_quiet` を出す。SoC は `hartreset && o_dm_quiet` の間、その hart の core ドメインの reset を下げる。理由: dcache は directory に載った line を持つ coherence の agent なので、hart 単独で reset すると他 hart から見た所有と directory が食い違う。line の中身はアーキ状態ではないので残してよい。ドメインの境界と quiesce の条件の細部は U32。
- DM は hartreset = 1 の書き込みを hart ごとの要求として latch し、その hart が reset を通過する (havereset が立つ) まで保持する。理由: OpenOCD は hartreset の 1 と 0 を続けて書くので、quiesce がその間に終わらなくても reset を取りこぼさない。
- havereset: どの reset (power-on、ndmreset、hartreset) から出ても立ち、ackhavereset で消える。DM のドメインにあるので ndmreset では消えない。
- resethaltreq: DM が hart ごとの bit を持ち (DM のドメインなので ndmreset を越えて残る)、reset 中とその後 hart が halted になるまで haltreq を出す。core は reset の後の最初の命令の前に入場する (cause 3、dpc = `i_reset_pc`)。
- core の reset 値: `debug_mode = 0`、dcsr は spec の reset 値 (prv = M、debugver は 1.0 を示す値、他は 0)、trigger は disabled。
- reset 中の hart (power-on と ndmreset の直後、hartreset の間) は dmstatus で unavail とする。
- 【MD 手順 9 で決定】ndmreset の範囲と AXI: SoC は `sys_rst = rst & !dm_ndm` を DM のドメイン (`dmi_apb`、`dm`、`dm_sba`) 以外のすべて (core、L1、L2、`mem_ctrl`、`memory_bus`、CLINT、PLIC、UART、SoC 自身の register) に配る。`dm_ndm` は `dm` の登録済みの `nd_rst_q` である。dmcontrol.ndmreset = 1 の書き込みで `dm` は `o_drain` を立て、`mem_ctrl` は新しい AR を出さず (`ar_cand` に `!i_drain`)、SoC は hart と SBA の write grant を止める。`mem_ctrl` が AXI 上で idle (`o_axi_idle`: AR を出しておらず、R を待つ slot (GATHER) が無く、write buffer が空) になったサイクルの次から reset を下げ、ndmreset が 1 の間保持し、0 の書き込みで解放する。1 を書いてすぐ 0 を書いても、要求 (`ndp_q`) が drain の終わりまで残り、1 サイクルだけ reset する。dmactive = 0 は ndmreset を解放する。理由: MM の規則 (valid と payload は ready まで保持し、burst を途中で捨てない) は SoC の外の slave を前提にしており、slave は ndmreset で reset されないので、取引の途中で master を reset すると slave と食い違う。書き込みは AW と W を独立に出すので、出し始めた entry を完了させる最も簡単な形が write buffer を空にすることである。
- 【MD 手順 9 で決定】ndmreset と memory の中身: DRAM (SoC の外の slave) は変わらない。`mem_ctrl` の write buffer に入っていた書き込みは drain で DRAM に届く。L1 と L2 の dirty な line は失われる (platform の reset そのもの)。in-flight の SBA: `dm_sba` は DM のドメインにあり、要求と sbbusy を保持する。SoC は platform が reset の間 SBA の要求を隠し (`sba_req.valid` に `!dm_ndm`)、解放の後に SBA の slot が新しく受け付ける。DRAM と ROM の読みは冪等で、DRAM の書き込みは drain の前に終わるか (write channel は drain の間止まる) 解放の後に 1 回だけ行われ、device のアクセスは 1 サイクルで reset の間には出ない。したがって ndmreset をまたぐ SBA のアクセスは値を失わず、sberror も立たない。
- 【MD 手順 9 で決定】(U32) hartreset は実装する (hartreset は D9 のユーザ決定で範囲に入っている)。境界は推奨どおり: `heliodor_core` の dcache 以外の unit (front end、icache と `islot_arb`、rename、scheduler、LSQ と `sb`、`atomic_unit` と reservation、`io_unit`、TLB と `ptw`、`csr`、`trig_unit`、commit) が core ドメインで、`rst` (SoC の `core_rst[h] = sys_rst & !dm_hrst[h]`) で reset される。dcache は新しい入力 `i_dc_rst` (`sys_rst`) で reset され、hartreset では reset されない。quiesce: commit は `i_dm_hartreset` を `hr_q` に登録し、`hr_take = hr_q && !hold_q && !started_q && !i_kill.valid` で full kill (`RedirKind::DEBUG`、飛び先 `i_dm_halt_pc`、reservation を消す。Debug Mode には入らず record も出さない) をして `hold_q` を立てる。`hr_q` の間は入場、割込み、icount の breakpoint を受け付けず token も出さず (hartreset は haltreq より優先)、`hold_q` の間は何も retire しない。Debug Mode の外では DM の領域は hole なので、kill の後の fetch は fault の op を 1 つ作って止まる (Sv39 の下ではその前にその pc の walk が 1 回ある)。Debug Mode の中では ROM を fetch し、待ち行列が満ちたら止まる。`o_dm_quiet = hold_q && !started_q && ordering_empty && dcache idle && islot idle && D/I の ptw idle` で、dcache の idle は live な MSHR、nf slot の uncached 読みと write-through、writeback buffer、pin がどれも無いこと。ASQ は採っていないので `ordering_empty` は `sb` の空と同じである (U51)。`dm` は hart ごとに要求 (`hrp_q`、hartreset = 1 の書き込みで立ち、reset に入ったら落ちる) と reset (`hr_rst_q`: quiet の次のサイクルから、dmcontrol の hartreset の bit (`hrl_q`) が 1 の間) を持つ。理由: reset に入るときに MSHR、uncached 読み、writeback、walker の owned RMW、I read slot の取引が残っていれば、dcache の側か `mem_ctrl` の slot の側で相手のいない状態が残る。fetch を止める専用の配線を足さず、DM の halt の入口へ飛ばすことで、Debug Mode の外ではメモリへの要求が自然に止まる。
- 【MD 手順 9 で決定】havereset は hart ごとの `haverst_q` (DM のドメイン、power-on で 1) で、hart が reset にある (ndmreset か hartreset) サイクルに立ち、ackhavereset (書いた選択 `w_sel`) で消える。dmactive = 0 では消えない (spike と同じ)。anyhavereset/allhavereset は halted と同じ式で集計する。unavail は reset にあるサイクルで、unavail な hart は halted でも running でもない。stickyunavail は 0 で ackunavail は持たない。dmcontrol は ndmreset と、hartsel の hart の hartreset の bit を読み返す。
- 【MD 手順 9 で決定】resethaltreq: `hasresethaltreq = 1`。setresethaltreq と clrresethaltreq は `w_sel` に効き、両方 1 なら clr が勝つ (spec)。dmactive = 0 で消え、ndmreset と hartreset では残る。DM は reset にある間 (`hrst & rhr_q`) と、その後 hart が halted になるまで (`rhreq_q`) haltreq を出す。core は reset の後の最初のサイクルに `dm_q` に 1 を取り、op が head に来るのはそれより後なので、最初の命令の前に入場する (cause 3、dpc = reset の pc)。dmcontrol.haltreq と resumeack は reset で消えない (OpenOCD は resethaltreq が無い target で ndmreset の間 haltreq を保つ)。
- 【MD 手順 9 で決定】reset にある hart の `dm` の状態: halted、RESUME、group の haltreq (`ghreq_q`) は落ちる。command の hart が reset されたら command は cmderr 4 (hart が必要な状態に無い) で終わる。

- 【MD 手順 10 で確認】OpenOCD (riscv-openocd `10b7a647`) の `reset halt` と `reset run` は ndmreset だけを使い (halt では haltreq を保ったまま離す)、resethaltreq と hartreset は使わない。OpenOCD の `reset halt`/`reset run` と、DMI を直接書く hartreset (dmcontrol の hartreset の読み返しが 1 と 0、havereset と ackhavereset、reset の pc での再開)、resethaltreq と hartreset、resethaltreq と ndmreset、clrresethaltreq の後の ndmreset (止まらない) を、OpenOCD の Tcl (`test/debug/openocd/reset_check.tcl`、`test/debug/run_ocd.sh`) で W2 N=1、W4 N=1 と W2 N=4 (4 hart のそれぞれ) に流し、すべて通った (N=4 は 64 項目。checker と `chk_dm` は 0)。GG の `InstantHaltTest` と `InstantChangePc` も `monitor reset halt` を通る。

### D.14 CSR の存在表の変更

| CSR | MD の前 (§C.8) | MD の後 |
|---|---|---|
| tselect (0x7A0) | 存在、0 を読み書き込みを捨てる | WARL、0..`TRIG_N`-1 |
| tdata1 (0x7A1) | 同上 | mcontrol6 / icount / disabled (D.6) |
| tdata2 (0x7A2) | 同上 | 照合する address。icount では WARL |
| tdata3 (0x7A3) | 存在しない | 存在、0 を読み書き込みを捨てる (textra を持たない) |
| tinfo (0x7A4) | 存在しない | 存在、RO (type 6、3、15 と version) |
| tcontrol (0x7A5) | 存在、0 を読み書き込みを捨てる | mte、mpte。【MI 手順 2 で削除】存在しない (D.6) |
| mcontext (0x7A8)、scontext (0x5A8)、hcontext (0x6A8) | 存在しない | 存在しない (不正命令) |
| dcsr (0x7B0)、dpc (0x7B1)、dscratch0 (0x7B2)、dscratch1 (0x7B3) | 存在しない | Debug Mode でだけ存在。Debug Mode の外では不正命令 (§C.8 の MD の行) |

- dcsr のフィールド: ebreakm/s/u、stepie、stopcount、stoptime、mprven、step、prv は書ける。cause と debugver は RO。ebreakvs/ebreakvu と v は M5 まで 0 (H が無い)。【M5 で実装】ebreakvs/ebreakvu (bit 17、16) と v (bit 5) は書ける。入場で v に V を保存し (Debug Mode は V = 0)、dret で V := v (prv が M なら 0) に戻す。nmip、extcause、cetrig、pelp は 0 (NMI、Smdbltrp、Zicfilp を持たない)。
- 存在表は `csr_pkg` の属性表 1 つ (§C.8) に「Debug Mode でだけ存在」の属性を足して表す。
- misa には何も足さない (Sdext と Sdtrig は misa に bit を持たない)。
- rv64mi の breakpoint は tselect に書いた値が読めるかで trigger の有無を判断するので、MD からは実際に trigger を使って走る。trigger を持たない golden とは制御の流れが分かれるので、このテストは MD から pass/fail で判定する (検証計画 §9.3 と付録 B)。
- 【MD 手順 6 で確認】rv64mi の breakpoint は legacy の mcontrol (type 2) を書いて読み返し、一致しなければ各段を飛ばす。新コアは type 2 を持たないので disabled (15) を読み、golden と同じく全段を飛ばす。制御の流れは golden と同じだが、`csrr a1, tdata1` の rd の値が異なる (golden 0、新コア 0xf000...0) ので、lockstep のまま比べられない。予定どおり `test/gates/m2_csr.list` から `m2_csr_pf.list` (`rv64mip/breakpoint`) へ移した。trigger の実際の照合は GD の `dm_trig_*`、`dm_icount` が受け持つ。

### D.15 発火カウンタと checker

`o_perf` に足す事象 (`CorePerf.dbg`): 入場の原因ごと (ebreak、trigger、haltreq、step) と Debug Mode 中の ebreak の再入場、dret、Debug Mode 中の例外、`dm_req` が `head_started_q` を待ったサイクル、trigger の照合 (execute、load、store) と受付 (action ごと)、icount の発火、step の完了、hartreset の quiesce のサイクル。照合したが kill された op の数は、照合数と受付数の差として tb が求める (wrong path の一致が実際に起きていることの確認)。DM 側は SoC の観測出力 `o_dm_obs` に出し、tb が数える: DMI の読み書き、abstract command の種類と cmderr ごと、SBA の読み書きと sberror ごと、halt/resume group の伝播、ndmreset と hartreset。

| checker | 置き場所 | 不変条件 |
|---|---|---|
| `chk_debug` | core | (1) 入場と dret は lane 0 の flush で、他の flush と同じサイクルに起きない (`chk_commit` の flush の一意性の項を拡張する)。(2) `debug_mode` の間は割込みを受け付けず、csr の trap 入力が立たない。(3) `dm_req` の間に started のパルスが出ない。(4) step を arm してから入場までの record と IrqEvent は合わせて高々 1。(5) trigger の hit bit が立つのは DEBUG か TRAP を受け付けたサイクルだけ。(6) `debug_mode = 0` で target DEBUG への fetch、load、store が完了しない |
| `chk_dm` | tb | APB の手順 (SETUP の後に ACCESS、ACCESS の間 address と制御が不変)、存在しない hart へ haltreq を出さない、abstractcs.busy の間 hartsel の hart が halted のまま (command 中に running にならない)、SBA の未完了は高々 1 |

- 【MD 手順 4 で決定】`chk_debug` は `src/core/commit/chk_debug.veryl` に置き、`heliodor_core` が `HELIODOR_CHK` の下で instantiate する (`CoreChk.dbg`)。理由: (2)-(6) は commit、`trap_unit`、`ifu` と retire record にまたがる。bit 0 は (2) (Debug Mode の `irq_take` と csr の trap 入力)、bit 1 は (3) (`dm_req` の間の started のパルス)、bit 2 は (4) (`step_q` の間の record、trap、`irq_take` の合計が 2 以上)、bit 3 と bit 4 は (6) で、bit 3 は Debug Mode の外の probe する icache 要求 (`ifu` の f1) が target DEBUG を指すこと、bit 4 は印の付かない load/store の record (trap でない) の `mem_paddr` が target DEBUG を指すこと。f1 の要求は kill のサイクルに出ず、dret の kill は `debug_mode` が落ちるのと同じサイクルに来るので、Debug Mode で作った要求が Debug Mode の外で出ることは無い。(5) (trigger の hit bit) は trigger の発生源が入る手順 6 で足す (DEAD な項を作らない)。(1) は手順 3 のとおり `chk_commit` にある。`test_chk_debug` が違反を 1 つずつ注入して各 bit が立つことを確かめる。W4 の `CoreChk` は 130 bit になり `soc_pkg::CHK_W` (128) を超えるので、`CHK_W` を 192 に広げた。
- 【MD 手順 5 で決定】DM の abstract command の事象は `o_dm_obs.cmd` (`dm_pkg::CmdObs`: 開始と種類 (EXEC、GPR、FPR、CSR)、新しく立った cmderr の値、busy、command の hart の halted) に出す。`chk_dm` の bit 4 は「busy の間 command の hart が halted でない」で、D.15 の表の `chk_dm` の項 (abstractcs.busy の間 hartsel の hart が halted のまま) を command の開始時の hart で見る (busy 中の hartsel の書き換えは command の hart を変えない)。

- 【MD 手順 6 で決定】`chk_debug` の (5) は bit 5: trigger の hit bit (`trig_unit.o_hit`) が 0 から 1 になったサイクルの前のサイクルに、commit の受付 (`trap_fire`、`bp_take`、DEBUG の flush) も tdata1 の書き込みも無ければ立つ。`CHK_DBG_W` は 6 (W4 の `CoreChk` は 131 bit で `CHK_W` = 192 に収まる)。発火カウンタ: `CmPerf` に `trig_dm`、`trig_bp` (address trigger の受付の action ごと)、`icnt_dm`、`icnt_bp`、`FrontPerf.trig` (trigger に一致した op が DQ に入った)、`MemPipePerf.trig` (m1 の一致)。照合数と受付数の差が kill された一致の数である。`dm_halt`、`dm_step`、`dm_ebreak` は trigger による入場を数えないように変えた。
- 【MD 手順 7 で決定】SBA の事象は `o_dm_obs.sba` (`dm_pkg::SbaObs`: 開始、完了と読み書き、新しく立った sberror、sbbusyerror の立ち上がり、busy)。dmactive = 0 による取り下げも完了として出す。`chk_dm` の bit 5 は「未完了がある間の開始、または未完了が無い完了」。harness は SBA の読み、書き、sberror、sbbusyerror の数を印字する (GF の `dbg` 列への集計は手順 10 まで)。
- 【MD 手順 8 で決定】hart ごとの状態と group は `o_dm_obs.hart` (`dm_pkg::HartObs`: halted、RESUME、未完了の group の haltreq (`ghalt`)、resume group で立てた RESUME (`gresume`、事象)、hart ごとの halt group と resume group (4 bit ずつ)) に出す。`chk_dm` に 3 項目を足した: bit 6 は「hart が新しく halted になったサイクルに、同じ 0 でない halt group の走っている hart への haltreq が無い」(伝播を DM の内部の register ではなく観測した group と halted から確かめる)、bit 7 は「halted でない hart の RESUME が立つ」、bit 8 は「RESUME が立ったサイクルに、同じ 0 でない resume group の halted な hart の RESUME が無い」。`boot_soc_harness` は group の haltreq と resume の数を印字する。

- 【MD 手順 9 で決定】reset の事象は `o_dm_obs.rst` (`dm_pkg::RstObs`: platform の reset (`ndm`)、drain、`mem_ctrl` の AXI の idle、hart ごとの reset (`hrst`)、hartreset の要求 (`hreq`)、quiet、havereset、resethaltreq) に出す。`chk_dm` に 4 項目を足した: bit 9 は「platform が reset に入ったサイクルの前のサイクルに `mem_ctrl` が AXI 上で idle でない」、bit 10 は「hart が hartreset に入ったサイクルの前のサイクルにその core が quiet でない」、bit 11 は「reset にあった hart の havereset が次のサイクルに立っていない」、bit 12 は「resethaltreq を持つ hart が reset にある間に haltreq が無い」。`CmPerf.dm_hreset` は hartreset の要求か hold のあるサイクル (quiesce と reset 待ち) を数える。harness は ndmreset と hartreset の回数を印字する。retire_mon は hart が reset にある間 (`i_restart`) record の order を 0 に戻す (reset で core の order が 0 から始まり直すため)。

- 【MD 手順 10 で決定】GF の `dbg` と `gdb` 列 (検証計画 §5.2): `o_dm_obs` は tb の `dm_perf_acc` が bit ごとに 1 のサイクル数を数え、`perf_acc` と同じ形式で core 1 として印字する (`PERF 1 …`、`PB 1 <bit> <count>`)。`fire_check.py` は `dm_pkg.veryl` も読み、core 1 の bit を `soc_pkg::DmObs` で名付ける。`arch_soc_harness` と `boot_soc_harness` は `DMI_EN` のときだけ `dm_perf_acc` を置き、DMI の run では counter の dump を script の END まで待つ (program の tohost が script より先に来ても、その後の DMI の事象と core の事象を数える。`DMI_EN = 0` の run の dump は前と同じ)。GG の harness (`gdb_soc_harness`) は OpenOCD が切れたときに全 hart、mem_ctrl と DM の counter を dump する。`fire_matrix.txt` に `dbg` の 33 行と `gdb` の 20 行を足した。`cm.dm_started` (入場が started の op を待つ) は GD のどの run でも 0 だったので、`dbg/halt_resume` の数える loop に CLINT の mtime の IO load を足し、haltreq が started の IO load を待つようにした。

### D.16 マイルストーンごとの範囲

| M | §D の範囲 |
|---|---|
| M4 | 入場の設計を commit/trap で確定する (RTL は入れない。DEAD scaffolding を作らないため): outcome DEBUG と `RedirKind::DEBUG`、`dm_req` の受付と token の抑止を割込みと共通の項にすること、retire 制限の合成 1 項 (D.5)、`ExcRec` の `dm`/`trig`/`trig_hit`、xRET の 2 bit 化。M4 が足す取り消せない操作 (ASQ など) が §5.13.1 の表に載り、`head_started_q` の有界性と `ordering_empty` の意味 (queued atomic を含む) を保つことをレビューで確かめる。SBA が前提にする U28 の残り (他 hart の dirty コピーの recall) を入れる。【完了 (M4 手順 6)】確定した形は §D.4 の M4-1 から M4-7 と §D.5 の合成。レビューの結果は §5.13.1 の【M4 で確認】(M4 は started の発生源を足しておらず、`head_started_q` は有界、`ordering_empty` は ASQ が無い間は `sb` の空と一致)。MD に残した事項は U50、U51 |
| MD | §D の全部 (D.0 の MD の行) と検証計画 §9 のゲート |
| M5 | H との相互作用: 入場で dcsr.v と dcsr.prv に V と特権を保存し dret で戻す、ebreakvs/ebreakvu、mcontrol6 の vs/vu、HLV/HSV の照合 (data の翻訳の regime で比べる)、Debug Mode での MPRV と MPV (mprven)、VU の要素アクセスの trigger (U39)。debug を混ぜた H の directed を G0 に足す。【M5 手順 2 で実装】mcontrol6 の vs/vu (bit 24、23) と icount の vs/vu (bit 26、25) は V=1 のモードの照合に使い、V=0 のモードは m/s/u だけを見る。HLV/HSV の load/store の照合は `TrigCfg.ldh/sth` (hstatus.SPVP の VS か VU のモードで評価、tcontrol.mte は現在のモード) で行う。通常の load/store は現在のモードで照合する (MPRV の実効モードでは照合しない。MD のまま)。Debug Mode の data の V は `MPRV && mprven && MPP != M ? MPV : 0` (`csr.o_data_virt`)。GD の `dbgh/dm_h` (W2、W4) |

### D.17 旧コアとの関係

V14 はデバッグを持たず、M6 まで持たない。SoC の V14 の枝は DM を instantiate せず、APB のポートは `pready = 1`、`prdata = 0`、`pslverr = 0` を返す。CLINT の `i_time_stop` と mem_ctrl の SBA の経路は V14 の枝で 0 に固定し、V14 の dhrystone/coremark のビット一致で確かめる (§4.4)。

---

## §MM 外部メモリインタフェース (AXI4)

本章は SoC top (`heliodor_soc_smp`) の DRAM 側を、固定遅延を仮定する素のポートから AXI4 の master に替える設計を定める。根拠はユーザ決定 D11 (§1.4) である。実装はマイルストーン MM (M4 と MD の間) で行う。§S.3 (mem_ctrl の slot プロトコル)、§M.4 (L1 が守る義務)、§M.6 (MSHR_N と SPH)、§D.11 (SBA) を前提とし、ここではそれに足すものだけを書く。L1 から mem_ctrl への内側の契約 (accept、STREAM、write-grant veto、recall、`i_hunc` の hold) は変えない。変えるのは mem_ctrl の外側である。

### MM.0 動機と範囲

- 現状 (ソースで確認済み): SoC の DRAM 側は `o_dmem_addr`/`o_dmem_ren`/`i_dmem_rdata`/`o_dmem_wen`/`o_dmem_wdata[8]`/`o_dmem_wstrb[8]` で、valid/ready も応答の handshake も無い。`mem_ctrl` の `o_mem_addr`/`o_mem_ren`/`i_mem_rdata` は line を 1 サイクル 1 dword で gather し、`i_mem_rdata` を決まったサイクルに取り込む。write には受理の応答が無い。DRAM の遅延は tb の配列が決め、コアはそれを前提に書かれている。これでは FPGA で実物の DRAM controller (遅延が可変で、backpressure があり、応答が順不同になりうる) をつなげない。
- 【決定】(D11) 新コアの枝の DRAM 側ポートを AXI4 にする: ID、line 転送は INCR burst、AR/R/AW/W/B の 5 channel が独立に valid/ready を持つ、`mem_ctrl` と MSHR の容量までの複数 outstanding、write には B 応答。メモリ側のタイミングはコアの性質ではなく slave の性質になる。
- 範囲: (1) `mem_ctrl` の read gather と write path をハンドシェイク駆動にし、固定サイクルの仮定を残さず、どの channel の backpressure も尊重する。(2) ROM と MMIO のデコードは SoC に残す (MM.6)。(3) 順序と一貫性の不変条件をハンドシェイク上で言い直す (MM.5)。(4) V14 の枝は旧ポートのまま (MM.7)。
- 範囲外: クロックドメインをまたぐ橋 (U49)、FPGA の DRAM controller の選定 (U48)、AXI4 の exclusive access (原子操作は L1 の MESI が持つので `AxLOCK` は常に 0)、AXI の error 応答を access fault として commit に届ける経路 (U46 の推奨は sticky な観測だけ)。

### MM.1 SoC top のポート

- 【決定】新コアの枝の DRAM 側は AXI4 の master ポート 1 組である。幅は param `AXI_ID_W` (MM.3 の導出値)、`AXI_ADDR_W` (PA の幅、§5.1)、`AXI_DATA_W` (U41 の推奨は 64) で与え、ポートは Veryl の interface (`axi4_if`、modport の master/slave) にまとめる。理由: 5 channel の信号を平らに並べると、SoC の top と tb の slave でポートの対応を人が確かめることになり、可読性 (§2.3) を損なう。
- line の取引は `AxLEN = 7`、`AxSIZE = 3`、`AxBURST = INCR`、line 境界から始める (4 KiB をまたがない)。uncached の 1 beat (§S.3 の `i_hunc=1` と、`i_hdram=0` の DRAM 内アクセス) は `AxLEN = 0` で、write の byte は `WSTRB` が決める。`AxLOCK = 0`、`AxPROT`、`AxCACHE`、`AxQOS` は定数 (値は U41)。
- 【MM で決定】(U41) `AXI_DATA_W = 64`、`AxSIZE = 3` 固定、`AxBURST = INCR` だけを使う。read の line は `ARLEN = 7` で line 境界から、uncached の read は `ARLEN = 0` で、アドレスを 8 byte 境界に落とす (DRAM と ROM は idempotent で、MMIO は AXI に乗らないので、余分な byte を読んでも害が無い)。write は 1 line の中の strobe が立った lane の範囲を 1 本の INCR にする: `AWADDR` = line + 8 × 最初の lane、`AWLEN` = 最後の lane - 最初の lane (WB は 7、1 dword の store は 0)。line の中に閉じるので 4 KiB をまたがない。`AxPROT = 0`、`AxCACHE = 4'b0011`、`AxQOS = 0`、`AxLOCK = 0`。理由 (ソースで確認): 新コアの SoC への write は 1 line の 8 lane と strobe で、misaligned の hi 側 (`o_dmem_wstrb_hi`) は新コアの枝で 0 に固定されている (SoC の `o_dmem_wstrb_hi` の代入)。したがって write が 2 line にまたがることは無い。
- 【決定】critical-word-first は mem_ctrl の内側が持つ (§S.3 の STREAM が `i_haddr[5:3]` の dword を選ぶ)。AXI の側は常に line 境界から読み、line 全部を slot の buffer に集めてから STREAM に入る。理由: WRAP burst は slave の対応に依存し、line の install は全部そろってからにしたいので得が無い。
- 【MM で変更】(ユーザ指示) ポートは Veryl の interface にせず、`o_axi_*`/`i_axi_*` の平らな信号で並べる (`heliodor_soc_smp`、`mem_ctrl`、tb の `axi4_mem`)。`AXI_ID_W` は SoC の const で `$clog2(2 × N_HARTS)` (slot 数から導出し、外から上書きできない。狭くすると ARID が slot どうしで重なるため)、write buffer の本数は SoC の param `AXI_WB_N` (既定 `2 × N_HARTS`、mem_ctrl の `WB_N` に渡す。tb の `boot_soc_harness` は param `WB_N` で両方と `axi4_mon` の `MAX_WR` をそろえる)、`AXI_ADDR_W` は 56 固定、`AXI_DATA_W` は 64 固定。定数の属性 (`AxSIZE`、`AxBURST`、`AxCACHE`、`AxPROT`、`AxQOS`、`AxLOCK`) は SoC が出し、`mem_ctrl` は可変の信号だけを持つ。
- 旧ポート `o_dmem_*` は V14 の枝のためだけに残り、新コアの枝では 0 に固定する (U45)。`o_imem_*` と `o_iptw_*` は §4.5 と §S.4 のとおり新コアの枝には元から無く (I fetch は I slot、I-PTW は memory port 0)、MM で足すものも消すものも無い。

### MM.2 mem_ctrl の read path

- 【決定】read gather を R channel 駆動にする。slot が line の読みを accept し、L2 が miss だったら、固定サイクルの遅延モデル (`DRAM_WAIT`) を待たずに AR を出す。`ARVALID` は `ARREADY` まで保持する。R の beat は slot の line buffer に、到着した順に `gcnt` で書く。`DRAM_WAIT` と、DRAM 向けの bus read channel の rotation による beat の調停は無くなる。
- 【決定】`RREADY` は、AR を発行した時点で確保した slot 専用の line buffer に書く限り、常に 1 とする。理由: R を mem_ctrl の都合で止めると、R の経路が L2 の install や recall の進行に依存し、deadlock の経路が増える。buffer を AR の発行時に確保すれば、R に backpressure をかける必要が構造的に無くなる。確保できないあいだは AR を出さない (これが AR の backpressure の唯一の源)。
- 取引は beat 数で終わる (line は 8 beat、uncached は 1 beat)。mem_ctrl は `RLAST` を beat 数と突き合わせ、gather 中でない slot への R の beat、最後の beat 以外の `RLAST`、最後の beat で `RLAST` が無いことを slave の protocol 違反として sticky な `o_axi_err` の bit 2 に出す (harness は chk に含める)。`RRESP != OKAY` は U46 に従う。
- `ST_UNC` の読み (§5.11 U28) は同じ AR で `AxLEN = 0`。要求者は beat の grant まで要求を保つ (MM.5 の I3)。
- 「accept の grant は必ず L1 の fill の開始と一致する」(§S.3 の不変条件) は accept の時点で決まり、AR の発行より前なので、AR が遅れても崩れない。AR が遅れると L1 の FILL の待ちが長くなるだけである。

### MM.3 ID と outstanding

- 【MM で決定】(U42) read の ID は slot の番号そのもの (`ARID = slot`) で、`AXI_ID_W = idx_w(N_SLOTS)` (MD 以降は SBA の slot を足した数、U33)。mshr index は ID に入れない。理由 (ソースで確認): mem_ctrl の slot は line buffer (`buf_q`) を 1 本だけ持ち、1 slot に 1 取引しか無い。dcache の MSHR file は `N_FILL = 1` で、mem_ctrl に出る fill は 1 hart に 1 本である (`dcache_mshr.veryl` の Owns、§M の `SPH = N_FILL + 1`)。`MSHR_N = 2` は dcache の中の entry 数で、mem_ctrl からは見えない。`N_FILL` を上げると `SPH` と slot 数が増え、ID は slot 数から自動で広がる。同じ ID の read は slave が順序を守るが、1 slot は同時に 1 本しか出さないので、この規則に頼る場面は無い。異なる ID の応答は順不同でよい。
- 【MM で決定】(U42) read の outstanding は `N_SLOTS` 本 (W2 N=4 で 8) で、slot の line buffer がそのまま R の受け皿になる (MM.2)。`AXI_RD_OUT` の param は持たない (knob 0 個の出口条件、§2.5)。上限は §3.4 に宣言する。
- write の ID と outstanding は MM.4。
- AXI の規則のうち master が守る側 (valid の保持、payload の安定、valid が ready に依存しないこと、`xLAST`) は、検証計画 §10.3 の protocol checker が検査する。

### MM.4 write path

- 現状: write は 8 dword lane と strobe の posted な 1 サイクルの取引で、grant が返れば DRAM に届いたものとして扱う (§S.3)。
- 【決定】grant の意味を「DRAM に届いた」から「mem_ctrl の write buffer に入った」に替える。write buffer は line 単位の entry を `WB_N` 本持ち (U42)、空きが無いあいだは write grant を出さない (SoC の既存の write 調停の backpressure に載る)。entry は AW と W を独立に出し、`AWVALID` と `WVALID` は相手の ready を待たずに立てる (AXI の規則)。W は `AWLEN + 1` beat (MM.1) で、最後の beat に `WLAST` を立てる。write の ID は 1 つ (`AWID = 0`) なので、B は到着順に先頭の entry を解放する。`BID != 0` の B は slave の protocol 違反として `o_axi_err` の bit 2 に出す。
- 【決定】B の用途は 3 つだけである: (1) entry の解放。(2) 同じ line の read との順序 (MM.5 の I1)。(3) 「write がすべて DRAM に届いた」ことを待つ quiesce (hartreset、U32)。FENCE.I と SB の drain は L1 の中で閉じていて B を待たない。io_ordered な DRAM 内の store (Svpbmt IO、§5.14) の完了を B にするかは U43。
- 【MM で決定】(U42) write の ID は全 write で 1 つ (`AWID = 0`、SBA も同じ) で、write buffer は SoC の write 調停が grant した順の FIFO 1 本とし、AW をその順に出す。`WB_N` は SoC 全体で 1 つの値で、初期値は `2 × N_HARTS`。乱数遅延の GL-B と bench で write buffer 満杯による grant の停止を `o_perf` で数え、支配的なら sweep する。理由: hart 番号を ID にすると、別 hart の同じ line への write が slave の中で追い越しうる。P9.3 の c2c (`mem_ctrl.veryl` の `c2c_go_all`) では、hart A の recall の WB が write buffer に入った直後に hart B がその line の M を得て、後で B 自身の WB を出せる。A の WB の B 応答が未着のまま ID が違う B の WB が出ると、古い A のデータが最後に DRAM に残る。ID を 1 つにすれば、AXI の同一 ID の順序規則だけでこの追い越しが構造的に消える。
- 【MM で決定】(U43) write の完了はすべて write buffer への受理 (grant) とし、Svpbmt IO の DRAM 内 store も B を待たない。理由: AXI に乗るのは DRAM と ROM だけで、MMIO は SoC の内側にある (MM.6)。受理した write は L2 に hit すれば L2 が grant の時点で merge し、miss の line は I1 が B の到着まで AR を止め、write どうしは単一 ID で順序が保たれる。したがって受理の時点がすでに全 hart にとっての観測点で、B を完了にしても観測できる違いが無いのに、io_unit に完了の経路を足すことになる。`io_ordered` の store の後の load の directed test (検証計画 §10.4) は RTL の手順で足す。
- 現行の `o_mem_busy` (gather の beat のあいだ SoC が write を止める) は不要になる。read と write は別 channel で、両者の衝突は MM.5 の I1 だけが扱う。

### MM.5 順序と一貫性の不変条件 (ハンドシェイク上)

所有者はすべて `mem_ctrl` (と SoC の write 調停)。検査は検証計画 §10.3 と §10.4。

- I1 (read と write の hazard): AR と AW は別 channel で、slave は両者の順序を保証しない。したがって、ある line について write buffer の entry が残っている (B が未着の) あいだは、その line の AR を出さない。理由: 先に出した write を後の read が追い越すと、古い値を install する。固定遅延では write が 1 サイクルで届いていたので、この規則は要らなかった。
- I2 (write-grant veto と recall): 他 hart が所有する line への非 WB の write は、recall が済んでから write buffer に入る (veto の判定は write buffer の入口、grant の前)。AXI 側の遅延は veto の順序に影響しない。recall の返答の WB は、home が merge してから ownership を clear する順序を保つ (merge は write buffer に入った時点で完了とし、DRAM への到達を待たない。その line の以後の read は I1 が守る)。
- I3 (`i_hunc` の hold): uncached の 1 beat の要求者は、recall が必要なあいだも ST_UNC の AR から R までのあいだも、beat の grant まで要求を保持する。slot は LOOKUP で所有者がいなくなるのを待ってから AR を出す。AXI 版の mem_ctrl は `o_hhold` を持たない (bus の read channel に乗らないので外す必要が無い。`o_hhold` は V14 の凍結コピーだけが持つ)。
- I4 (gather と write の競合、install_ok): gather 中の line に write が入ったら `install_ok` を落とす (今の規則)。窓は AR の発行から最後の R までで、固定遅延のときより長いので、L1 の fill-abort と再 fetch の経路が通る回数が増える。設計どおりで、乱数遅延の run で発火することを GF で確かめる。
  - I-read (I-cache の fill、`i_iread = 1`) は I4 の対象外で、`install_ok` を見ずに STREAM に入る (L2 に install しないので守る相手が無い)。gather 中に別 hart の write が入った古い line が I-cache に届きうるが、穴ではない。理由 (ソースで確認): (1) I-cache の一貫性は FENCE.I が持ち、directory は I-cache を sharer として記録しない (P9.6)。命令の書き換えが自 hart の fetch に見えることを保証するのは FENCE.I だけである (Zifencei。他 hart へは Linux が IPI でその hart の FENCE.I を実行させ、remote の I-cache invalidate は存在しない)。(2) `icache_array` の fill は accept の grant (`i_fill_start`) から 8 beat 目まで `filling` で、その間に FENCE.I (`i_inval_all`) が来ると `fill_aborted` を立て、8 beat 目で line を valid にせず、途中の streaming hit も止める。fill の要求者は beat を消費して slot と歩調を合わせ、FILL_ABORT の event で再 fetch する。(3) 筋書き (hart B が line L の I-fill を始め、hart A が L に新しいコードを書いて B に知らせ、B が FENCE.I する) で gather と重なりうるのは、home への write (NC の store、recall や eviction の WB) だけである (A が L1 で L を M に取る RFO は、B の slot が L で動いているあいだ per-line の直列化で accept されない)。B の FENCE.I はその write の grant より後で、その write と重なる B の fill の accept はさらに前なので、その fill は必ず aborted になる。FENCE.I と同じサイクルかそれ以後に accept された fill は write の grant より後に LOOKUP するので、L2 の merge、recall、I1 のいずれかで新しい値を読む。AXI で gather の窓が無制限に延びても、この論法は窓の長さに依存しない。V14 の `v14_icache` も FENCE.I で in-flight の fill を aborted にする同じ規則を持つ。
- I5 (L2 の install と victim の recall): install は line buffer がそろってから 1 回、既存の規則のとおり。AXI の応答の順序は install の直列化に影響しない (gather は slot ごとの buffer、install は 1 本ずつ)。
- I6 (forward progress): 各 channel の ready は、slave が有限サイクルで立てることだけを前提にする。master 側は `RREADY` を MM.2 のとおり常に 1 にし、`BREADY` も 1 にする。master が自分の都合で slave の応答を止めないので、mem_ctrl の側に循環待ちは生じない。

### MM.6 ROM、MMIO、tb 供給のポート

- 【決定】アドレスのデコードは今までどおり SoC が `pma_pkg::pma_check(PMA_REGIONS)` で 1 か所で行う (§5.11 PM1)。CLINT、PLIC、UART、DM は SoC の内側の slave で、AXI を通らない。DRAM と ROM の置き場所は U44 で決める (推奨: ROM も AXI の側の領域とし、内容は slave が持つ)。
- 【MM で決定】(U44) ROM は AXI の側の領域で、内容は slave が持つ (tb の model は FW の hex を ROM の領域に読む。FPGA では BRAM の slave)。ROM の read は uncached の 1 beat (`ARLEN = 0`) になる。これに伴う RTL の変更 (ソースで確認): 今の ROM の read は mem_ctrl の legacy な組合せの経路 (`i_hdram = 0` かつ `i_hunc = 0`) と SoC の `legacy_ext_read` (同じサイクルに `i_dmem_rdata` を返し、`wgrant_ok` で write を止める) を通る。新コアの枝ではこれを `ST_UNC` と同じ保持付きの取引 (要求者が beat の grant まで要求を保つ) に移し、SoC の `mc_unc` のデコード (今は `PA[31]`) を `pma_check` の target ∈ {DRAM, ROM} に替える。legacy の経路は MMIO だけに残る。測るもの: boot の cycles (ROM fetch の遅延が AXI の遅延になる)。
- tb が直接返す固定タイミングの副ポート (`o_imem_*`、`o_iptw_*`) は、新コアの枝に元から無い (MM.1)。MM が新コアの枝から取り除くのは `o_dmem_*` の DRAM と ROM の読み書きの経路で、tb 供給の固定タイミングのポートは残らない。

### MM.7 V14 との関係

- 【決定】V14 は凍結である。V14 の枝の DRAM の経路 (`o_dmem_*` とその配線) は変えない。V14 の数値 (dhrystone/coremark の cycles と instret、梯子 1-5) はビット一致のままにする。
- `mem_ctrl` と `memory_bus` は V14 と新コアが共有する (D3)。MM で `mem_ctrl` の外側を変えるので、共有モジュールの変更の規則 (§4.4) に従い、V14 の枝に触れない形にする。形は U45: (a) 共有の `mem_ctrl` に AXI の外側と旧ポートの外側を両方持たせ、CORE で選ぶ、(b) 旧ポートを `mem_ctrl` の外側の固定遅延 adapter に分け、V14 の枝だけがそれを使う。どちらでも V14 の dhrystone/coremark のビット一致を受入条件にする。
- 【MM で決定】(U45) (a) でも (b) でもなく、§4.4 の凍結コピーにする: 今の `mem_ctrl` を `src/v14/v14_mem_ctrl.veryl` に写し、SoC の V14 の枝はそれを旧ポートのまま使う。`src/cache/mem_ctrl.veryl` は新コア専用の AXI 版になる。理由: (b) では V14 のビット一致が保てない。V14 の cycles は mem_ctrl の内側の時間の入り方 (accept からの `DRAM_WAIT = 20`、bus の rotation で調停する gather の beat、1 サイクルの posted write、`o_mem_busy` による write の停止) で決まり、AXI 版の mem_ctrl の外に固定遅延の adapter を置いても同じ所に遅延が入らない。(a) は共有モジュールの中に CORE の分岐を全面に持ち込む。凍結は `v14_csr`、`v14_dcache` と同じ規則で、M6 では `src/v14/` ごと消える。`l2cache` と `memory_bus` は共有のまま変えない: write buffer は l2cache の下側の write の素通し (`o_mem_*`) を受ければよく、gather が bus を使わなくなるのは新しい mem_ctrl の側の変化である。
- M6 で V14 の枝を削除すると、旧ポートと固定遅延の経路も消える。

### MM.8 検証の要約

詳細は検証計画 §10。ここでは設計側が要求するものだけを挙げる。

- tb の AXI4 slave model (遅延と backpressure を parameter と seed で振れる。固定遅延の設定を持つ) と、AXI4 の protocol checker。
- 既存のゲートを乱数遅延で再走する: GL-B (record と hash は固定遅延と一致、cycles は変わってよい)、GT2/GT4、GB2、GB4 (W2)、GV (Verilator)。
- 固定遅延の設定は MM の前の cycles に近い値を再現する。完全な一致は求めない (mem_ctrl の gather と bus の rotation が無くなり、遅延の入り方が変わる)。許容の幅は検証計画 §10.2。

### MM.9 マイルストーンごとの範囲

| M | §MM が出荷するもの |
|---|---|
| M4 | (前提) `MSHR_N`、`SPH` の値を決める (手順 4)。MM の ID 幅と buffer の本数はそれから導出する |
| MM | MM.1-MM.7 の全部と検証計画 §10 のゲート |
| MD | SBA の slot が AXI の ID 空間に 1 つ加わる (§D.11、U33)。MM の構造は変えない |
| M6 | V14 の枝と一緒に旧ポートと固定遅延の経路を削除 |

---

## リスクと未決事項

本章は 2 つの部分からなる。前半はリスク登録簿で、Phase 15 全体を通じて監視するリスクを、所有するマイルストーン、早期警報、緩和策とともに挙げる。後半は未決事項の一覧で、第 0 部が後のマイルストーンに送った判断と、M0 の調査で答えが出なかった問いのうちどの章にも属さないものを 1 つの表にまとめる。各章 (§F から §S) が自分の中で閉じている未決事項は、ここには再掲しない。

### リスク登録簿

各リスクには ID、所有マイルストーン、早期警報 (気付くための観測)、緩和策を記す。数値の出所は、旧コアの `.build/test_timings` (検証計画 §6.1) と、各項に引いたコードと commit である。

#### R1. シミュレーション速度と N=4 の崖

- 内容: 旧コアの 5.15 boot の速度は、N=1/2/4/8 でそれぞれ 84.0k/36.5k/6.64k/2.41k cy/s である。hart-cycle あたりに直すと 84.0k/73.1k/26.6k/19.2k になり、N=2 から N=4 で約 2.7 倍の段差がある。2026-06-11 の matched 測定ではほぼ線形 (251k/118k/50.6k cy/s) だったので、この段差はその後に現れた。原因は測られていない。今のゲートの梯子 (litmus4、N2、N4、hvlinux) は直列に回して約 5,008 秒かかり、そのうち 76 % を N4 boot が占める。2 構成で回すと約 167 分になる。cfg_w4 の 1 サイクルあたりのコストを k 倍とすると、k=2 で N4 boot が約 2 時間、梯子全体が約 4 時間になる (推定)。
- 所有: 測定は M1a (spike の対照測定)、判断は M3 (D7)。
- 早期警報:
  - 各マイルストーンで記録する cy/s (§5.15)。
  - `VERYL_AOT_C_DIAG=1` / `VERYL_AOT_C_EVENT_DIAG=1` で見た fallback の数。
  - skeleton と旧コアの N=1 での cy/s の比。
  - lane の uop struct の幅。128 bit を超えると wide 経路になり、旧コアの 512 bit 読出は 256 bit の約 6 倍遅かった。
- 緩和策:
  - (1) 対照を先に取る。旧コアの N=1 boot で DIAG を測り、whole-comb が成立しているかを確かめる。
  - (2) 同じ木・同じマシンで、`VERYL_AOT_C_ASYNC=0` と profile build を使い、N=1/2/4 を直列に matched 測定する (D7 注)。
  - (3) cc は lane×hart の数だけ C ソースと gcc の時間が増える。そのため lane の payload は所有モジュール側に寄せ、段境界を流れる struct を細く保つ。
  - (4) 2 構成は並行 worktree で回す (U3、採用済み)。N=4 の判定を Verilator で行うかは、D7 と合わせて M3 で決める (U2)。M3 で、Verilator の N=4 は native より遅いと分かり、判定には使わないと決めた。
  - (5) N=4 boot は節目と、メモリ系の変更時に限って回す (§2.5 M4)。
- 経過 (2026-10-15): D7 の段差の原因は、veryl の dataflow の粗粒度化の上限 `DATAFLOW_COARSE_MAX_STMTS` に N=4 の設計が掛かることだと特定した。veryl の clone 側で修正中で、修正後に同じ slice で再測定する (検証計画 §6.3 の S3-4)。M1b の GS では、W4 の arch テストが W2 の約 8-12 倍遅かった (幅は 2 倍。検証計画 §6.2)。W4 の Clock event の 2 つの大きな `If` の木が AOT-C の 1 文の上限 (16 MiB) を超えて Cranelift に落ちているが、上限を上げると逆に遅くなるので、上限そのものは W4 の遅さの原因ではない。W4 の boot 長のゲートはこの速度では高くつく (U1 の材料)。
- 経過 (2026-10-16、M3 の手順 1): 上の「`DATAFLOW_COARSE_MAX_STMTS` が原因」という結論は誤りだった。修正後の veryl で V14 を matched に測り直すと (CPU 時間で割った cy/s)、N=1 約 84k、N=2 40.1k、N=4 6.92k で、hart-cycle あたり N=1 から N=2 は平ら、N=4 で約 2.9 倍の段差が残った。原因はホストの L2 (1 コアあたり 2 MB) の生成コードの容量で、hart の instance ごとにコードを複製するためである。veryl のバグではない (instance 間のコード共有は veryl のロードマップ項目、N=4 で約 3 倍の見込み)。Verilator の N=4 は 4.66k cy/s で native より遅い。新コアの N=4 boot の見積もりは、W2 が静かなマシンで約 3 時間 (負荷下で 5-6 時間)、W4 が 4-14 時間。これで U1 と U2 を決めた (未決事項の一覧)。M3 の手順 2 の GS では、W4 の arch は 1 CPU で 5.1k cy/s (fallback 0) だが、boot と ACT4 には whole-event と dataflow の fallback が残る (検証計画 §6.2)。

#### R2. Veryl の generics の成熟度と §3.7 の spike

- 内容: §3.6 の運び手は、analyzer と emitter のテストでしか確認されていない。対象は、generic module、proto package に束縛した generic package、`core_types::<CFG>` の import、struct 配列ポート。simulator にはこれらの単体テストが無い。toolchain の変化も速く、2026-07-01 以降に `fix(simulator)` が 92 件、`fix(analyzer)` が 61 件ある。過去には struct 配列について simulator のバグが 3 件あった。旧コアには回避コードが残っているが、それが今も必要かは確かめられていない。該当するのは、部分 squash の動的書込の消失、代入後の field 上書きの消失、後方参照する配列での settle hang で、どれも新しい ROB の walk と IQ の squash がそのまま使う形である。また AOT-C は `$assert` を emit しないので、RTL に置くとその event が Cranelift に落ちる。
- 所有: M1a (spike がゲート。SoC 統合より前に置く)。
- 早期警報:
  - spike の単体テストの失敗。
  - whole-comb の fallback が 0 でない。
  - native と Verilator の結果の食い違い。
  - veryl を更新した後の lint の警告種別の増加。
- 緩和策:
  - (1) §3.7 の各構文ごとに、veryl clone 側に simulator の単体テストを足す。旧コアの 3 つの回避コードについても、現行の veryl で単体テストを書いて再検証する (U5)。
  - (2) バグは clone 側で直し、heliodor 側では回避しない。
  - (3) spike が通らなければ、§3.7 の fallback (`#[ifdef]` で選ぶ素の config パッケージ) に切り替える。import 規則 (§3.6) を守っていれば、モジュール本体は変わらない。
  - (4) veryl の版はマイルストーンごとに固定し、更新するときは旧コアのビット一致 (dhrystone/coremark) と lint 差分を確認する (U4)。

#### R3. 第二システム症候群

- 内容: 作り直しの機会に、旧コアに無かった機能や過度に一般化した抽象を積み増してしまう危険がある。例: RVA23 の追加拡張、MLP、依存予測、早期の checkpoint、FU や予測器の過剰な proto 化、旧コアとの性能パリティの追求。旧コアは 1 つのモジュールが 13,315 行に膨らみ、bit knob を 62 個持っていた。また、天井が小さいと実測された機構 (MLP 1.26 %、依存予測 0.13 %) にも労力を費やしていた。
- 所有: 全マイルストーン。scope の判定はユーザが行う。
- 早期警報:
  - 600 行を超えるモジュール (§2.2 M4)。
  - `const/param X: bit` の出現 (P4)。
  - §2.6 の非目標や §3 の表に無い機構が設計に現れる。
  - 再利用モジュールに「ついでの」変更が入る (§4.4 の追加のみ規則に反する)。
  - skeleton の正しさより先に sweep や性能調整が始まる。
  - マイルストーンの遅延。
- 緩和策:
  - (1) M1 は最も単純な policy で最終構造だけを作る walking skeleton とし、M1a (基盤) と M1b (rv64ui に要るものだけ) に分ける (§2.5)。
  - (2) 新しい機構を入れるときは、測定した天井を根拠にする (§2.4)。
  - (3) 実験はブランチで行う。
  - (4) 各マイルストーンの終わりに、scope の変更点をユーザに候補として示し、判断を委ねる。

#### R4. golden モデルの網羅の穴

- 内容: lockstep の対象は 5.15 N=1 だけである (D4)。7.1+ADUE、SMP、H/V、vector は pass/fail でしか判定しない。golden 自身にも、確定したバグや推定段階のバグがある。例: minstret の数え漏れ、偽 ifault と satp 書込の欠落、FP div と s2 の WB 衝突、AMO のページ権限の穴、ASQ の aq/rl、VU のギャップ (§V.9)。さらに、パッチを当てた旧コアが mtime-by-instret モードで 5.15 を最後まで boot できるかは、一度も走らせていない。割込みの replay で allow が足りるか force が要るかの頻度も分かっていない。ACT4 には H、V、割込みのスイートが無い。
- 所有: M1a (パッチと retire adapter、D1 の受入)、M2 (lockstep と directed test)、M4/M5 (pass/fail だけで判定する領域)。
- 早期警報:
  - allow-list の項目が増える速さ。
  - 原因の分からない trace の食い違い。
  - tick モードの golden の boot の timeout。
  - replay で「golden の割込みが自コアで pending でない」と失敗した回数。
- 緩和策:
  - (1) D1 の受入条件 (ビット一致) を満たした後、tick モードの boot を M1a の時点で走らせる (U11)。
  - (2) 推定段階のバグは、M2 の前に golden 上の directed test で確かめ、allow-list のタグに結び付ける (U17)。
  - (3) lockstep が届かない領域は、§5.15 の発火カウンタ、`chk_*`、litmus、hvlinux で覆う。
  - (4) vector の trace diff には、D1 パッチの最初の版から `vrf_hash` を載せておく (§V.7)。

#### R5. 載せ替え後のテスト時間

- 内容: D3 は、bare の flat-memory ハーネスで動いていた約 936 テストを、L2 と mem_ctrl を持つ SoC に載せ替える。1 テストあたりのモデル構築とメモリの遅延が増えるので、今は数十秒から 1 分程度で終わる default suite が何倍になるかは分からない。旧コアと新コアが master に共存し (D6)、2 構成を回すので、ビルド対象も増える。
- 所有: M1a (約 20 テストで時間を測る、D3)、M2 (全体)。
- 早期警報:
  - テスト 1 本あたりの壁時間の中央値と、bare での値との比。
  - default suite の総時間。
  - モデルの構築時間。
- 緩和策:
  - (1) 遅すぎれば、D3 にあるとおり flat-memory slot adapter に切り替える。
  - (2) retire ポートで pass を検出し、早期終了する。
  - (3) DUT-reuse cache が効くように、テスト top の形を揃える。
  - (4) 構成ごとに worktree を分けて並行に回す (U3、採用済み)。

#### R6. 再利用モジュールの隠れた天井

- 内容: M0 の調査で見つけた再利用モジュールの天井は、§3.4 に「宣言された上限」として載っている。ただし、sweep が新しい天井を掘り当てる可能性は残る。既知のものは次のとおり。
  - dcache: data の読出が 1 サイクルに 1 本。fill 文脈が 1 本。
  - icache: CPU ポートが 64 bit。
  - TLB: 旧 mmu ではサイズがリテラル (新しい `tlb` は M2 から `ENTRIES` パラメータを持つので、新コアでは解消している)。
  - csr: instret の増分が 1 bit。
  - mem_ctrl: `o_inst_hart = h as 3`。
  - hart 数: 8 以下。
  - `fpu_wrap`: タグ幅の既定値がパッケージと偶然一致しているだけ。
  - VU: 各種の上限 (§V.10)。
- 所有: M1b (宣言と elaborate 時の拒否)、M3 (dcache、MMU、icache)、M5 (VU)。
- 早期警報:
  - sweep で、ある軸を増やしても IPC が平らなまま (§2.5 M3)。
  - 幅の不一致の lint 警告。
  - `o_perf` の RETRY の理由別の比率 (BANK_CONFLICT、FILL_BUSY)。
- 緩和策:
  - (1) 平らな軸は原因を特定して §3.4 に登録する。
  - (2) 支援外の値は `CFG_ERR` と `test_cfg_constraints` で拒否する (§3.5)。
  - (3) 天井を上げる変更 (N_FILL>1 など) は N=4 boot を入口のゲートにする。`95753c8` では、N=1 でビット一致のまま N=4 がライブロックした。

#### R7. cfg_w4 の腐敗

- 内容: M3 までのゲートは cfg_w2 で回す。そのため、lane 数が 2 を超える経路や MEM_W=2 の経路が使われないまま腐る危険がある (旧コアの ID_SPLIT=0 の arm と同じ類)。
- 所有: M1-M3。
- 早期警報:
  - cfg_w4 の rv64ui のサブセットの失敗や elaborate の警告。
  - `RETRY(BANK_CONFLICT)` の発火カウンタが 0。
- 緩和策: cfg_w4 を elaborate し、rv64ui のサブセットを回すことを、M1b から default suite に入れる (§3.2)。

#### R8. SMP でしか出ない退行

- 内容: N=1 で正しく見えた変更が N=4 で固まった例がある。MSHR ALLOC は 18 コミット、3 週間にわたって見逃された。ゲスト Linux も 2 か月壊れていた。litmus N=4 は N=4 boot の代わりにならない。
- 所有: M3 (dcache の 2 ポート化。新コアの SMP が無いので N=1 のゲートで検査し、`MSHR_N=1` に留める)、M4、M5。
- 早期警報: 書き上げる前に N=2 boot を回すこと。メモリ系の変更のたびに N=4 boot を回すこと。
- 緩和策:
  - (1) 新コアの SMP は M4 から存在するので、M3 では天井を上げるメモリ系の変更 (`MSHR_N`/`N_FILL` > 1) を出荷しない。それらは M4 で新コアの N=4 boot ができた後に限り、コミットごとに N=4 boot をゲートとする (§2.5)。M3 の 2 ポート化そのものは `MSHR_N=1` で N=1 のゲートを通す。旧コアの N=4 boot を使う N2.2a の原因調査 (§M.6.1) は M3 で行う。
  - (2) hvlinux を梯子に入れたままにする。

#### R9. デバッグの経路が commit の精密さと既存のゲートを崩す

- 内容: MD は commit に新しい flush の源 (`dm_take`、outcome DEBUG)、token を止める新しい条件 (`dm_req`)、retire 制限の新しい源 (step、icount) を足し、SoC に DM と SBA の経路と reset 木の分岐を足す。DMI が idle でも、これらの項の書き方しだいで lockstep のサイクル数や SMP の振る舞いが動きうる。さらに、`dm_take` は `head_started_q` を待つので、M4 で足す取り消せない操作が有界でなければ、halt が返ってこない (hart が「止まらない」) 形で現れる。SBA は他 hart の dirty コピーの recall (U28 の残り) を前提にしており、それが欠けていると古い値を読む。
- 所有: M4 (入場の設計の確定と U28 の残り)、MD。
- 早期警報:
  - DMI が idle のときの GL-B と bench が MD の前とビット一致しない (検証計画 §9.3)。
  - `chk_commit`、`chk_debug` の flag。
  - N=4 の halt と halt group の directed (GD4) の timeout。
  - SBA の読みと hart の store の結果が N=4 の directed で食い違う。
- 緩和策:
  - (1) 入場を例外と割込みの受付点に載せ、新しい受付点を作らない (§D.4)。retire 制限は lockstep と同じ 1 項に合成する (§D.5)。
  - (2) 設計を M4 で確定し、M4 の変更 (ASQ など) がその前提を壊さないことを M4 のレビューで確かめる (§D.16)。
  - (3) DM の出力 (`haltreq`、`hartreset`、`ndmreset`) は登録済みで、DMI が idle なら定数 0 である。idle のビット一致を MD の各コミットのゲートにする (検証計画 §1.3)。
  - (4) メモリ系に触れる MD のコミット (SBA、hartreset の quiesce) は GB4 を通す (§2.5 の M4 行の規則のまま)。

#### R10. 外部ツールとシミュレーション速度に依存する debug suite

- 内容: GG (検証計画 §9.2) は OpenOCD、GDB、spike、riscv-tests の `gdbserver.py` と、Verilator のラッパの DPI による TCP の remote_bitbang に依存する。どれも heliodor の外の版で振る舞いが変わり、sandbox の中で localhost の TCP が使えることも前提である。JTAG を bit 単位で shift する remote_bitbang は 1 回の DMI アクセスに数十から百を超える TCK を使い、W2 の Verilator が 10-20k cy/s 程度なので、GDB の `load` やメモリ読みを多用するテストは timeout しうる。
- 所有: MD。
- 早期警報:
  - spike では通るテストが heliodor で timeout する。
  - OpenOCD や gdbserver の更新で、同じ木の結果が変わる。
- 緩和策:
  - (1) OpenOCD、GDB、spike、riscv-tests の版を `toolchain/versions.env` で固定する (U36)。
  - (2) 主ゲートは native シミュレーションの GD (DMI を tb から直接駆動する) とし、GG はマイルストーンの節目と末にだけ回す (検証計画 §1.2)。
  - (3) gdbserver の target の timeout を sim の速度に合わせて伸ばす。それでも遅ければ、tb の DTM の transport を OpenOCD の `jtag_dpi` (scan 単位の転送) に替える (U36)。どちらも tb だけの変更で、設計は変わらない。
  - (4) 除外表 (U37) には、持たない optional 機能に結び付いたテストだけを載せ、不具合を除外で隠さない。

#### R11. 遅延耐性のある外部インタフェースが、固定遅延が隠していた順序の穴を開ける

- 内容: MM は DRAM 側を AXI4 にし、遅延と応答の順序を slave に任せる。固定遅延では write が 1 サイクルで届き、read が write を追い越せなかったので、AR と AW の順序、write の B の前に read が出る窓、gather 中の line への write (install_ok)、応答の順不同は一度も試されていない。また、旧コアでは N=1 のビット一致が N=4 boot の正しさを含意しなかった (§2.5 の M4 行、検証計画 §1.3) ので、N=1 の GL-B が一致しても SMP でライブロックしうる。
- 所有: MM。
- 早期警報:
  - 乱数遅延の GL-B で record または hash が固定遅延の run と食い違う。
  - GB2 または GB4 (W2) が乱数遅延の seed によって timeout する。
  - AXI の protocol checker の違反 (valid の取り下げ、payload の変化、`xLAST` の誤り)。
  - litmus N=2/N=4 の禁止結果。
- 緩和策:
  - (1) slave model の遅延と backpressure を seed 付きで乱数にし、固定遅延の設定との差を機能の差として扱う (検証計画 §10.1)。
  - (2) 順序の不変条件 (MM.5 の I1-I6) を 1 つずつ directed test にし、先に slave model の最悪の遅延の設定で当てる (検証計画 §10.4)。
  - (3) メモリ系なので MM の全コミットを GB4 (W2) のゲートにする (§2.5)。
  - (4) 失敗した seed は固定して回帰に加える。

### 未決事項の一覧

出所の列: 「§n」は第 0 部の該当箇所にある【M<n> で決定】、「D7」は第 0 部 §1.4 のユーザ決定に付いた期限、「調査:」は M0 の調査で答えが出なかった問い (括弧内はその分野)。調査の問いのうち、第 0 部で解決済みのものと、ある章に明確に属するものは載せない。本書に残る【要判断】は無い。U3 は採用済み、U1/U2/U4/U6/U7/U8/U13/U15/U17/U18/U19/U20/U21/U22/U23/U24/U25/U26/U27/U28/U29 は決定済み、U16 は M5 の後に送ってあり、それ以外は【M<n> で決定】である。U32-U38 は D9 で足したデバッグの項目で期限は MD (U36 は MD の開始時)、U39 はその M5 分である。U41-U49 は D11 で足した外部メモリインタフェースの項目で期限は MM (U45 は MM の開始時) である。U50 と U51 は M4 手順 6 (Debug Mode の入場の確定) で足した項目で期限は MD である。

| # | 項目 | 出所 | 期限 | 何を測るか / 選択肢と推奨 |
|---|---|---|---|---|
| U1 | N=4 boot のゲートを両構成で回すか | D7 | M3 | matched な N=1/2/4 の測定で崖の原因を特定した後、cfg_w4 の cy/s から梯子全体の時間を見積もって決める。【決定済み (M3 の手順 1)】崖の原因はホストの L2 のコード容量で、veryl のバグではない (D7 の注、R1 の経過)。見積もりは W2 の N=4 boot が約 3 時間 (負荷下で 5-6 時間)、W4 が 4-14 時間。M4 から: W2 の N=4 boot をメモリ系の変更ごとのゲートにし、litmus N=4 は両構成で回す。W4 の N=4 boot はマイルストーンの末に (夜間に) 回す (検証計画 §6.3)。 |
| U2 | N=4 の判定を Verilator で行うか (D7 と合わせて決める) | 調査 (シミュレーション速度)、D7 | M3 | U1 の matched 測定と同じ機会に、N=4 boot の壁時間を native と Verilator (`-O1`) の両方で測り、梯子全体の時間で比べる。候補: native だけ、N=4 だけ Verilator、併用。初期の見込みは「N=4 boot は Verilator を正とし、native は N=1/2 と節目の N=4」。Verilator は約 1.6 倍速く、NBA の基準でもある。ただし `-O1` が要り、veryl の cache は効かない。決めた方針は M4 から適用する。【決定済み (M3 の手順 1)】Verilator は N=4 の判定に使わない。matched に測ると V14 の N=4 boot は Verilator で 4.66k cy/s、native で 6.92k cy/s で、「約 1.6 倍速い」は誤りだった。Verilator はマイルストーン末の NBA の相互確認 (GV、`-O1 -j 2`) にだけ使う。 |
| U3 | 2 構成を並行 worktree で回すか: 採用済み (第 0 部 §1.4 の運用) | 調査 (シミュレーション速度) | M1a から適用 | マシンは 16 CPU で、各シミュレーションは単一スレッドで動く。veryl は同時に 1 起動しか許さないので、`.build` を分けるには worktree を分ける必要がある。 |
| U4 | 新コアで使う veryl の版 | 調査 (Veryl) | M1a 開始時 | 【決定済み (§3.7.1)】新コアは `local/heliodor-fixes` の veryl を使う。旧コアはこの版でも dhrystone/coremark がビット一致する。 |
| U5 | 旧コアの simulator 回避コードは今も必要か | 調査 (Veryl) | M1a | 部分 squash の動的書込、代入後の field 上書き、後方参照する配列の settle の 3 つを、spike の単体テストとして現行の veryl で再現させてみる。 |
| U6 | 拒否の仕組み | §3.5 | M1a | 【決定済み (§3.7.1)】`#[test] test_cfg_constraints` で全構成の `core_types::CFG_ERR` を検査する (§3.5)。 |
| U7 | checker を synth から外す方法 | §5.15 | M1a | 【決定済み (§3.7.1)】`#[ifdef(HELIODOR_CHK)]` で囲み、`[test].defines` にだけ定義する。 |
| U8 | `RESP_LAT` の値 | §5.9 MP1 | M1b | 【決定済み (§5.9 MP1、§M.2.6)】`RESP_LAT = 2`。adapter は A で Stage-A の折り返し読みを提示し、V = A+1 で判定し、判定を登録して A+2 に応答を出す。あわせて `SNAP_OFS = 0`、`FWD_SKEW = SHADOW_LEN = 0` (SB の shadow のハードウェアは無い)、`LD_LAT = 3 + RESP_LAT = 5`。 |
| U9 | CP の基準値 | 調査 (過去の教訓) | M1a | 現行の synth で `b0f4668` を合成し直して基準を取る。2026-06-15 から 08-28 の CP の数値は無効である (synth がゲートの 52.5 % しか見ていなかった)。 |
| U10 | cranelift backend の到達範囲と `--backend-validate` の可否 | 調査 (Veryl) | M1a | spike は cranelift で通る (§3.7.1)。skeleton 規模での到達範囲は M1b で測る。 |
| U11 | パッチを当てた旧コアが tick モードで 5.15 N=1 を完走するか | 調査 (検証) | M1a | D1 の受入の後に 1 回走らせる。timeout や drain の問題がないかを確認する。 |
| U12 | 5.15 boot が cycle/instret/hpm の CSR や MMIO の mtime を読むか | 調査 (検証) | M1a | tracer で数える。読むなら、MASK にするか、csr に mcycle-by-instret を足すかを決める。 |
| U13 | 割込み replay で allow と force のどちらが要るか | 調査 (検証) | M2 | 【決定済み (M2)】allow で足りる。5.15 N=1 の GL-B で golden の割込み 30 回をすべて allow で replay し、「golden の割込みが自コアで pending でない」は 0 回だった (D2、検証計画 §4.2)。 |
| U14 | golden 成果物の置き場所と commit の方針 | 調査 (検証) | M1a | schedule と hash の列 (小さい) は commit し、boot の trace (約 1 GB) は再生成する方式を推奨する。 |
| U15 | ACT4 の非既定スイートと H/V の directed test を、マイルストーンのタグ付きで commit するか | 調査 (ISA の網羅) | M2 | ACT4 の tb は gitignore されており、再生成には sandbox を外す必要がある。ゲートの再現性を優先して commit を推奨する。Sstc、Sscofpmf、Supm、Zawrs (ACT4 に無い) の directed test も同じ一覧に入れる。【決定済み (M2 の実装)】ACT4 の新コア用 tb は commit せず、`test/gates/run_act.py` がゲートリストから生成して走らせた後に消す。commit するのはゲートリスト `test/gates/m2_act.list` (Zabha/Zacas を含む 696 本) と golden の final `test/golden/act/*.final` で、hex は gitignore のまま pin されたツールチェーンで `make -C test/act` から作る。Sstc、Sscofpmf、Supm、Zawrs の directed test は `test/gates/m2_*.list` に載せて commit した。H/V の directed は M5 で同じ扱いにする。 |
| U16 | ISA の目標と README の「complete RVA23」: M5 の後に送る | 調査 (ISA の網羅、vector) | M5 の後 (README の記述修正は M5) | 第 0 部 §2.6 で M5 の後に送ってある。§V.9 の G13 (基本 RVV の未実装 encoding) と RVA23 の不足分とまとめて、M5 の後にユーザが判断する。M5 では実装せず illegal で trap させ、README の「complete RVA23」の記述だけを直す。G13 の一覧はコード調査から作ったものなので、M5 で directed test によって確かめ直す (§V.9)。 【決定】(2026-11-05、ユーザ) 不足分は M5 の後の MI で実装する。README は M5 で直した。 |
| U17 | 推定段階の旧コアのバグを確かめる directed test 群 | 調査 (複数) | M2 の前 (VU 関係は M5 の前) | 【決定済み (M2、VU 関係を除く)】golden 上の probe で確かめ、結果を検証計画付録 B に結び付けた (検証計画 §7.4)。対象: minstret の数え漏れ、FP div と s2 の WB 衝突、AMO のページ権限の穴、ASQ の aq/rl、dword をまたぐ命令の fault の穴、`vu_mem_idle` の ASQ/LSR の穴、不正な OP-V の wedge。D4 に従い、結果を allow-list のタグに結び付ける。 |
| U18 | BRU ポート数 (cfg_w4) | §3.2 | M3 | 1 サイクルの resolve 数を sweep する。【決定済み (M3 の手順 6)】2 本 (p0/p1)。1 本にすると W4 の 5.15 boot が 0.27 % 遅い (12,688,563 対 12,654,345)。2 本同時の mispredict で若い方を捨てた (`flush.drop_older`) のは 8,230 回。3 本目は測らない (§3.2)。 |
| U19 | dcache の data bank 数 (cfg_w4) | §3.2 | M3 | 2 ポート化したときの bank conflict 率を sweep で測る。【決定済み (M3 の手順 4)】W4 は 4、W2 は 2。W4 の 5.15 lockstep boot で NB = 2 / 4 / 8 が 12,669,780 / 12,641,493 / 12,622,924 サイクル、RETRY(BANK_CONFLICT) が 69,981 / 28,005 / 15,943 (§M.6.3)。 |
| U20 | PRF の書込/読出ポート数と `PORT_FU` (cfg_w4) | §3.2, §5.7 | M3 | FU ごとの使用率を sweep で測る。【決定済み (M3 の手順 7)】§X.2 の表どおり (ALU 4、FMA 2、FDIV と FMISC 各 1)。FMA を p4 だけにすると fpmm +6.26 %、p3 から ALU を外すと coremark +1.80 %。PRF のポート数はその導出で int 13R/7W、fp 8R/4W (§3.2、§X.2)。 |
| U21 | 構造サイズの最終値 | §3.3 | M3 | 1 軸ずつ sweep し、IPC 曲線の膝で決める。【決定済み (M3 の手順 7)】`SB_N` は W2 8 / W4 16、`FTQ_N` は両構成 32 (W2 を 16 から上げた)、`DTLB_N` は両構成 32。他 (ROB、PRF、LQ、SQ、IQ、`PTW_D_QN`、`REISSUE_W`) は据え置き (§3.3、§X.2、§L.17)。期待方向に動かなかった軸は §3.4 に登録した。 |
| U22 | `NUM_CKPT` | §3.3 | M3 | walk のサイクル数と、mispredict 1 回あたりの回復コストを測る。pool が枯渇して walk に落ちる経路が、少なくとも 1 構成で定常的に発火していること。【決定済み (M3 の手順 6)】W2 は 4 (−0.73 %)、W4 は 8 (−1.41 %)。1 group に 1 個 (§R.3.5)。枯渇の経路は両構成の boot で発火する。測定は §3.3。 |
| U23 | walk の途中で、より古い kill を受け入れるか | §5.4 T9 | M3 | walk 中に捨てた resolve の数と回復コストの積を測る。【決定済み (M3 の手順 6)】受け入れない。実験パッチで W2 の boot が 0.03 % 速いだけで (W4 の上限見積もり 0.14 %)、rob に walk の続行と打ち切りの経路が要る (§5.4 T9)。kill の配布に段も足さない (§C.4)。 |
| U24 | amocas.q の形 | §5.5 | M2 | 【決定済み (§5.5)】1 op、1 ROB エントリ、1 retire record (rd と rd2)。rd+1 は `atomic_unit` が commit 済みの物理レジスタに in place で書く (`WbPacket.pair`)。crack (ROB エントリが 2 つ) と rename した `PAIR_RD` (RAT の書込ポートが 1 本増える) は採らない。ACT4 Zacas 5 本が W2/W4 で hash 一致。 |
| U25 | スカラ FMA で `STAGE3` を使うか | §5.6 | M3 | rm を s1a に載せる leaf の修正の後に、CP の分解でこの段が律速になっているかを見る。【決定済み (M3)】使わない。`fp_fma` 単体の synth で `STAGE3=0` が 9.59 ns、`STAGE3=1` が 9.43 ns で、利得は 0.16 ns (§5.6)。 |
| U26 | 投機的な load-hit wakeup | §5.7 | M3 | latency sweep で、load-use 鎖の密度に対する IPC の感度を測る。【決定済み (M3 の末、`087a7d1`)】投機 wakeup は入れず、dcache の V 段の HIT か全 forward から WAKE_LEAD 前に起こす非投機の wake を採った。cancel の経路は無い。5.15 boot (GL-B) は W2 −3.19 %、W4 −2.85 % (§5.7、§L.2)。 |
| U27 | D-PTW を L2 直結にするか | §5.9 | M3 | W4 の sweep で port 0 の占有率をクラス別に測り、PTW が上位 2 位以内に入った場合に限って評価する。【決定済み (M3 の手順 7)】評価しない。W4 の 5.15 boot で D-PTW は port 0 の 3 位 (IQ の発行 2.62M、再 issue 0.26M、PTE 読み 105k、§5.9)。 |
| U28 | DRAM 内の Svpbmt NC/IO | §5.11 | M2 | 【決定済み (§5.11)】line か single beat かを D/I 両 slot で要求者の属性が決め、`io_unit` は uncached の DRAM アクセスの前に自 hart の line を本物の clean で書き戻して落とす。他 hart の dirty なコピーの recall と、DRAM からの uncached fetch が自 hart の L1D の dirty line を見ないことは、M4 手順 7 (`i_hunc`/`o_hhold`、`ST_UNC`) で解決した (§5.11)。 |
| U29 | NC load の投機的な発行 | §5.14 | M3 | boot と bench で NC load の発生数を数える。0 なら head 発行のまま確定する。【決定済み (M3 の手順 7)】head 発行のまま確定する。`io.load` (IO と NC の合計) は 5.15 boot と bench で 0、6.6 と 7.1 の boot で 31 (§5.14)。 |
| U30 | VU の IO アクセス | §5.14 | M5 | 【決定】(M5) fault にする (§5.14)。 |
| U31 | 本書の編集上の積み残し | M0 のレビュー | M1a (ヘッダ雛形は M1b) | 完了 (2026-10-14): 規則の正本を 1 か所に決め、他の箇所は参照と 1 行の要約にした (PC の保持者と読み手は §F.3、commit の PC 導出は §C.2.3、割込みの受付は §5.13、FENCE 系の OpClass は §5.5 で retire 時の動作は §C.6、adapter の規則は §M.2、kill の消費者表は §5.4、I read slot の調停は §M.5、`MSHR_N` を増やす条件は §2.5)。各章の「防ぐバグ類」と経緯だけの旧コアの参照は付録に移し、§1.6 の用語集と §5.1 の型の索引を補った。設計の変更は伴わない。続けて、章の間で食い違っていた規則 7 件を正本側に揃えた: adapter の MISS 判定 (E1 の latch 値、`o_miss_valid` は使わない) と保持 slot の駆動 (fold 群と nf 群) は §M.2 を正とし §5.9 は参照だけにした。commit の retire 式は §C.2.2 を正とし §5.12 C1 は要約と参照にした (`alone_eff` が足すのは IO だけなので、§5.5 の load の行を IO (alone=1) と NC (nonspec だが alone=0) に分けた)。store の retire 予算は §C.2.2 の `n_st <= MEM_W`、`n_line <= min(PUSH_W, sb_credit)` (credit は line 単位) に §L.9 を揃えた。dispatch snapshot に `bar_seq` を足した (§C.1.6)。`i_dbg_irq_allow` が `limit_en` を要すること (§C.2.6) を §5.13 の表に書いた。HFENCE.*/HINVAL.* の retire 条件を SFENCE.VMA と同じ (`ordering_empty` + `sys_pending`) にした (§C.6)。残り (M1b): cold-reader gate の対象モジュールすべてに §5.15 書式のヘッダ雛形を置く。 |
| U32 | hartreset の reset ドメインの境界と quiesce の条件 | §D.13 | MD | 【MD 手順 9 で実装】推奨どおりの境界 (dcache だけが `i_dc_rst`) と quiesce (commit の `hold_q`、`o_dm_quiet`) を入れた (§D.13 の【MD 手順 9 で決定】)。GD4 の `dbg4/dm_smp_reset` で、1 hart と mask の 2 hart の hartreset の間に他の hart が共有の line への amoadd を続け、reset した hart の dirty な line が残ることを確かめた。GB4 相当の負荷と litmus 型の検査の下での hartreset は覆っていない。推奨: dcache とその coherence agent は reset せず、core ドメイン (front end、rename、scheduler、LSQ と `sb`、`csr`、`trig_unit`、TLB と `ptw`、icache) だけを reset する。quiesce の条件は `!head_started_q`、`sb.resource_empty`、dcache の MSHR と書き込みの idle、`islot_arb` の idle。【M4 で追加】D と I の `ptw` の idle (A/D の owned RMW が `LOAD_EXCL` と `STORE_EXCL` の間で dcache の line を pin したまま reset されないため)。ASQ を採るなら `sb.resource_empty` を `ordering_empty` に替える (U51)。MSHR の idle は `MSHR_N` 本すべて。測るもの: N=4 で 1 hart を reset し、他の hart が走り続けたまま litmus 型の共有データの検査と GB4 相当の負荷で一貫性が保たれること。dcache を残すと reset の後に古い line を hit しうるが、line はアーキ状態ではなく coherence で最新に保たれているので問題ない、という論拠を directed で確かめる。代案 (dcache を clean して invalidate してから reset) は quiesce に dcache の sweep が要るので採らない。 |
| U33 | SBA の mem_ctrl への接続形 | §D.11 | MD | 選択肢: (a) SBA 専用の slot を 1 本足す (slot 番号は全 hart の D/I の後)、(b) memory_bus の第 2 の master にし、DRAM だけ mem_ctrl の uncached な経路へ渡す。推奨は (a)。理由: recall と write-grant veto と sharer の invalidate の仕組みは mem_ctrl の slot の経路にあり、(b) は同じ義務を別の経路で作り直すことになる。(a) では N=8 で slot が 17 本になるので、mem_ctrl の slot 番号の `logic<4>` (§M.4) を導出幅に直す (§S.7)。前提は M4 の U28 の残り (他 hart の dirty コピーの recall)。 |
| U34 | `TRIG_N` の値と mcontrol6 の照合機能の範囲 | §3.3、§D.6 | MD | 【MD 手順 6 で実装】W2 2、W4 4 (`core_cfg::TRIG_N`、`CFG_ERR` bit 19)。match 0-3 と chain、size 0、select 0、timing before、textra 無し (§D.6 の【MD 手順 6 で決定】)。gdbserver suite と synth での確認は手順 10 に残る。【MD 手順 10 で確認】gdbserver suite: trigger を使うテスト (Hwbp1、Hwbp2、TooManyHwbp、Mcontrol6Test、IcountTest、ProgramHwWatchpoint、TriggerExecuteInstant、TriggerLoadAddressInstant、TriggerStoreAddressInstant) は W2 (`TRIG_N` = 2) と W4 (4) の N=1 ですべて pass し、持たない機能で通らないのは McontrolTest と HwbpManual (legacy の mcontrol)、EtriggerTest、ItriggerTest だけで、どれも除外表 (U37) に持たない optional 機能として載る。synth で照合器が CP の分解に名指しされないことは確かめていない (残り)。推奨: W2 2、W4 4。match は 0/1/2/3 と chain、size は 0 だけ、select は 0 だけ (data value の照合と textra は持たない)。測るもの: gdbserver suite (検証計画 §9.2) で、持たない機能のために落ちるテストが除外表 (U37) に載せられる範囲に収まるか。`ifu` の block 照合と `mem_pipe` の照合器を `TRIG_N` = 2/4 で synth し、CP の分解で名指しされないこと。 |
| U35 | trigger の照合の対象 (cbo.*) と action=0 の tval の値 | §D.6 | MD | 【MD 手順 6 で決定】cbo.* はすべて store として line 全体で照合し、tval は execute が命令の VA、load/store がアクセスの VA (CBO は rs1)、icount が 0 (§D.6)。spike との突き合わせは手順 10 の GG の時に行う。【MD 手順 10 で確認】spike との突き合わせ (`test/debug/xcheck/`、23 ケース): 一致の有無は予約の無い SC (spike は照合しない) を除いて同じで、cbo.* を store として照合し load では照合しない点も spike と同じ。tval は execute と icount で一致し、load、store、CBO では spike がアクセスの中で最初に一致した byte の番地、heliodor がアクセスの VA を返す (§D.6 の【MD 手順 10 で確認】)。heliodor の選択は変えずに記録した。【MD で決定】予約の無い SC の照合と、load/store/CBO の tval (アクセスの VA) は、どちらも spec の範囲内なのでいまのまま変えない (§D.6 の【MD で決定】)。推奨: cbo.zero は store として照合し、cbo.clean/flush/inval の扱いと tval の値 (execute は命令の VA、load/store はアクセスの VA) は Sail と spike の振る舞いに合わせる。PTE の暗黙のアクセスは照合しない。測るもの: 同じ directed を spike で走らせて tval と照合の有無を比べる。 |
| U36 | OpenOCD、GDB、spike、riscv-tests の版と取得、tb の JTAG DTM の transport | §D.1、R10 | MD の開始時 | 推奨: `toolchain/fetch.sh` に OpenOCD (riscv-openocd)、riscv64 の GDB、spike を pin した版で足す (prebuilt が無ければ pin した commit からの build の手順を `toolchain/README.md` に書く)。riscv-tests の debug suite は `test/riscv-arch-test/upstream/debug/` の clone を使い、commit を記録する。transport はユーザ決定どおり remote_bitbang (Verilator のラッパの DPI、localhost の TCP) から始め、GG の壁時間が梯子の予算 (目安 2 時間) を超えるときだけ `jtag_dpi` に替える。 |
| U37 | gdbserver.py の除外表 | 検証計画 §9.2 | MD の末 | 【MD 手順 10 で決定】`test/debug/heliodor_excludes.yaml` に置き、`run_gg.sh` が `--exclude-tests` で渡す。全 target 共通の 11 本 (spike 専用の CustomRegisterTest と Unavailable*Test 4 本、持たない optional 機能の McontrolTest、HwbpManual、EtriggerTest、ItriggerTest、Sv39 だけなので Sv48Test、simulator の速さで OpenOCD の keep_alive の警告が monitor の出力に混ざる RepeatReadTest) と、`w2_n4` の MulticoreRunAllHaltOne (simulator の速さ) で、各行に理由を書く。手順 10 の時点で spike で通り heliodor で落ちて除外に無いのは InterruptTest で、原因は付録 B の B43 (mip の読み値が pin 由来の MTIP を含まない) だった。【MD で決定】B43 を直し (§C.9 の【MD で決定】)、mip の検査は通るようになった。残る「2 秒ずつ 10 回 continue して割込みが 1000 回を超える」は壁時間に依存し simulator の速さでは届かず、gdbserver.py は 1 本の test を分けられないので、InterruptTest は理由付きで全 target の除外に載せた (検証計画 §9.2)。検証計画 §9.2 の【MD 手順 10 で決定】。推奨: `test/debug/heliodor_excludes.yaml` に commit し、各行を持たない optional 機能 (Access Memory、Quick Access、aarpostincrement、data value の trigger、textra、128 bit) か spike との意図した差に結び付ける。不具合を除外で隠さない。spike で通るテストが heliodor で落ち、除外の理由が無ければ MD の出口を満たさない。 |
| U38 | `DM_BASE`、debug memory の配置、ROM と生成コードの命令列、`hartinfo.nscratch` | §D.7、§S.2 | MD | 【MD 手順 2 で決定】`DM_BASE = 0x0000_4000`、offset の表と位置独立な ROM (`dm_rom.S`)、`nscratch = 1`、`hartinfo.dataaccess = 0` (§D.7)。【MD 手順 5 で決定】生成コードは 12 語の固定の枠 (probe、dscratch0/1 への s0/s1 の退避、`auipc s1, 1` の base、mprven の一時的な解除) と progbuf 8 語、impebreak (§D.7)。以下は M0 の推奨: `DM_BASE = 0x0000_4000` (boot ROM の直後で、どの map でも空いている)。DM code と DM data を 4 KiB ずつ、ROM の base register から ±2 KiB に収める配置。ROM は s0/s1 を dscratch0/1 に退避し、ABS に入る前に戻す (spike の DM と同じ流れ)。`nscratch` は生成コードが使わずに済む本数で、推奨 1。測るもの: gdbserver suite の register と progbuf のテストが spike と同じ結果になること。 |
| U39 | VU の要素アクセスの trigger (M5) | §D.6、§D.16 | M5 | 【M5 で決定、ユーザ承認】推奨を採る。VU の要素アクセスは mem pipe 0 の pass なので、`mem_pipe` の m1 が他の pass と同じ照合器で要素ごとに照合する (照合の場所は `vu_mem_adapter` ではなく pipe になる)。一致は要素の fault と同じ経路 (`vu_mem_adapter` の FAULT、VU の vstart) で報告し、action = 1 の Debug Mode の入場でも commit は vstart に一致した要素を書く (`commit` の `vec_trap` に `dbg_fire` を足した)。理由: 照合器を二重に持たず、precise な要素の fault の仕組みをそのまま使える。GD の `dbgh/dm_h` の MARK 9 (vle64 の要素 2 に load trigger、vstart = 2 で止まり、再開で残りを読む)。推奨: `vu_mem_adapter` で要素ごとに load/store の照合を行い、一致した要素の手前で precise fault と同じく vstart を残して受け付ける (§V)。代案は vector の op を照合の対象外と宣言することだが、spec の load/store の照合は vector を除外しない。測るもの: V のテスト群と、vector の memcpy に watchpoint を置く directed。 |
| U40 | ユーザ向け book の公開の場と mdbook、mdbook-i18n-helpers の版 | §MDOC | MDOC の開始時 | 推奨: 版は `toolchain/versions.env` に pin して `fetch.sh` で取る。公開 (GitHub Pages など) はユーザの判断で、MDOC は build までを出口とする。 |
| U41 | AXI4 のデータ幅、burst の形、属性 | §MM.1 | MM | 【MM で決定 (§MM.1)】`AXI_DATA_W = 64`、`AxSIZE = 3`、INCR だけ。write は strobe の lane 範囲の 1 本 (1 line の中)。属性は下の推奨どおり。以下は決定前の記録。推奨: `AXI_DATA_W = 64`、line は `AxLEN = 7` の INCR (line 境界から)、uncached の 1 beat は `AxLEN = 0`。`AxLOCK = 0`、`AxPROT = 0`、`AxCACHE = 4'b0011` (Normal Non-cacheable Bufferable)、`AxQOS = 0`。line 幅 (512 bit) は選ばない。理由: 内側の STREAM が 64 bit/beat で、FPGA の DRAM controller の幅は AXI の width converter で吸収できる。測るもの: 固定遅延の設定で line の gather が MM の前の cycles に近いこと (検証計画 §10.2)。 |
| U42 | ID の割り当て、read の outstanding 数、write buffer の本数 `WB_N` | §MM.3、§MM.4 | MM | 【MM で決定 (§MM.3、§MM.4)】read の ID は slot 番号 (mshr index は mem_ctrl に届かない)、outstanding は `N_SLOTS`。write の ID は 1 つ (hart 番号の ID は c2c の後の WB を追い越させる)、`WB_N` は全体で 1 つの FIFO で初期値 `2 × N_HARTS`、sweep は測定の後。以下は決定前の記録。推奨: read の ID は `{slot, mshr index}`、outstanding は `N_SLOTS` と `MSHR_N` の積まで。write の ID は hart 番号 (SBA は専用に 1 つ) で、`WB_N` は hart あたり 2 本から始める。測るもの: 乱数遅延の GL-B と bench で、write buffer 満杯による write grant の停止と AR の停止の回数 (`o_perf`)。停止が支配的なら `WB_N` を sweep する。 |
| U43 | io_ordered な DRAM 内の store (Svpbmt IO) と、write 全体の「届いた」の完了を B にするか | §MM.4、§5.14 | MM | 【MM で決定 (§MM.4)】代案を採る: すべて受理の grant で完了。AXI に MMIO が乗らず、L2 の merge と I1 と単一 ID で受理の時点が観測点になるため。directed test は RTL の手順で足す。以下は決定前の記録。推奨: 通常の cacheable な write の grant は write buffer への受理、Svpbmt IO の DRAM 内 store の完了だけ B の応答にする (後続の IO load との順序を保つため)。代案: すべて受理の grant。測るもの: IO の DRAM 内 store の発生数 (5.15 boot で 0 に近い)。順序が変わるかを directed test (`io_ordered` の store の後の load) で確かめる。 |
| U44 | ROM の置き場所 | §MM.6 | MM | 【MM で決定 (§MM.6)】推奨どおり AXI の側、内容は slave。ROM の read は legacy の組合せの経路から保持付きの 1 beat の取引に移す。以下は決定前の記録。推奨: ROM も AXI の側の領域にし、内容は slave が持つ (tb の model は hex を読む)。代案: SoC の内側の ROM モジュール (`INIT` の hex を param に持つ)。測るもの: 新コアの uncached の ROM fetch (M4 の持ち越し (a)) の AXI での遅延と、boot の cycles。FPGA では BRAM の slave を AXI につなぐ。 |
| U45 | V14 の枝との共存の形 | §MM.7 | MM の開始時 | 【MM で決定 (§MM.7)】§4.4 の凍結コピー `v14_mem_ctrl`。(b) は V14 のビット一致を保てない。以下は決定前の記録。選択肢: (a) 共有の `mem_ctrl` が AXI の外側と旧ポートの外側を両方持ち CORE で選ぶ、(b) 旧ポートを外側の固定遅延 adapter に分け、V14 の枝だけがそれを使う。推奨は (b)。理由: 共有モジュールに CORE の分岐を増やさず、M6 で adapter ごと消せる。どちらでも V14 の dhrystone/coremark の cycles と instret のビット一致と梯子 1-5 を受入条件にする。 |
| U46 | AXI の error 応答 (SLVERR/DECERR) の扱い | §MM.2 | MM | 【MM で決定】推奨どおり sticky な観測だけ: `mem_ctrl` が `o_axi_err` (bit 0 = RRESP、bit 1 = BRESP が OKAY 以外、bit 2 = slave の protocol 違反: 予期しない R の beat、`RLAST` の位置の誤り、`BID != 0`) を保持し、SoC の `o_axi_err` と `McPerf` の `r_err`/`b_err` に出す。error の beat のデータはそのまま使い、core には何も届けない。harness は `o_axi_err` を chk に含める (`test_axi_err` は `AXI_ERR_EXP` で bit 0 と bit 1 を要求し、bit 2 は常に fail)。以下は決定前の記録。推奨: MM では sticky な観測 (`o_perf` と `chk`) に出すだけで、access fault として commit には届けない。理由: 今の設計に bus error の経路が無く (bus は必ず応答する、§D.11)、足すと §5.8 の例外の経路が増える。ユーザの判断で FPGA の実機の段階で再検討する。 |
| U47 | 簡単な AXI4-to-SRAM / FPGA 向けの例の wrapper を足すか | §MM | MM の末 | 【MM で決定】足す (`src/peripheral/axi4_sram.veryl`、作るのは MM の末)。【MM で実装】`axi4_sram` は 1R1W の RAM (byte-enable の write port、read-enable の同期 read) の上の slave で、read と write をそれぞれ 1 burst ずつ受ける (ID ごとの順序は自明に守られる)。範囲外の beat を含む burst は DECERR。`INIT_EN`/`INIT_HEX` (64 bit/行) で初期値を読める。単体テストは `test_axi4_sram` (G0、`test_axi4_harness` の master と `axi4_mon` の下で RREADY/BREADY を乱数で落とす)。GV と、boot の harness で tb の model の代わりに使う形は未着手。tb の model とは別のモジュールで (model は LFSR と hex 読み込みを持つ tb 専用)、`axi4_mon` の下の単体テストと GV で検査する。以下は決定前の記録。推奨: 足す。合成できる単純な slave (ID 付き、順序は ID ごと、BRAM 相当) を `src/peripheral/` に置き、tb の model と同じ AXI の規則で検査し、Verilator の GV でも使う。理由: ポートの使い方の例と、FPGA の最初の bring-up の足がかりになる。足さない場合は tb の model だけを持つ。 |
| U48 | FPGA の DRAM controller の対象 (MIG、LiteDRAM など) | §MM.0、P11 | P11 (MM では決めない) | 推奨: MM では選ばず、ポートを汎用の AXI4 に保つ。選定は FPGA の段階 (将来の Phase の P11) でユーザが行う。MM の出口は「標準の AXI4 slave ならつながる」ことまでで、特定の controller での動作は主張しない。 |
| U49 | クロックドメインをまたぐ橋 | §MM.0 | MM (記録だけ) | 推奨: MM の範囲外。SoC top は単一クロックで、AXI の master も同じクロックである。controller が別クロックなら、利用者が AXI の async FIFO か vendor の clock converter を外に足す。MM は単一クロックを前提に書き、設計に CDC を持ち込まない。 |
| U50 | line 跨ぎの load/store で、lo の pass の fault と hi の pass の trigger の一致が重なるときの報告 | §D.4 の M4-5、§D.6 | MD | 【MD 手順 6 で決定】代案を採った: 各 pass がアクセス全体の byte 範囲で照合するので、hi の半分の一致も lo の pass が lo の fault より上で報告する (§D.6)。今の RTL では lo の pass が例外を持つと op はその場で完了し (`mem_pipe` の `r_exc`)、hi の pass は出ない。そのため lo の page fault や access fault が hi の半分の trigger より先に報告され、同じアクセスの中の「breakpoint が fault より上」の順序と食い違う。推奨: 2 つの pass を別のアクセスとみなして lo の例外を報告する今の形を受け入れ、spec (Debug Spec の misaligned の照合の規定と特権仕様の misaligned の分割の規定) の許容範囲かを MD の開始時に本文で確かめる。許されない場合の代案: m0 で両方の半分の範囲を trigger と照合し (照合は VA だけで翻訳は要らない)、一致すれば lo の pass の例外として報告する。測るもの: `dm_trig_ldst` の line 跨ぎの行に lo が page fault の場合を足し、spike と比べる。 |
| U51 | ASQ を採ったときの `ordering_empty` と `resource_empty` | §5.13.1 の【M4 で確認】、§5.9 MP7、§L.11 | MD (ASQ を採る場合は M4 の手順 5) | ASQ を採るなら: `sb` は `ordering_empty = sb の空 && atomic_unit の待ち行列の空` と `resource_empty = sb の空` を別に出し、`commit`、`atomic_unit`、`io_unit`、D/I の `ptw` は `ordering_empty` を読む。hartreset の quiesce (U32) は `resource_empty` を `ordering_empty` に替える。queued atomic は §5.13.1 の表に行を足さない (retire 後の操作で、入場を遅らせない)。D.10 の ROM の `fence` が queued atomic を待つことを directed (`dm_halt_resume` に `amoadd x0` の直後の halt と SBA の読みを足す) で確かめる。ASQ を採らないなら、この項目は閉じる。 |

---

## マイルストーン計画

本章は本文の最後の章であり、M0-M6 と MM (D11 で M4 と MD の間に足した外部メモリインタフェースのマイルストーン)、MD (D9 で M4 と M5 の間に足したデバッグのマイルストーン。既存の番号を動かさないため番号ではなく MD と呼ぶ)、MDOC (D10 で M6 の後に足したユーザ向けドキュメントのマイルストーン)、MI (U16 で M5 の後に足した ISA の補完のマイルストーン) の各マイルストーンについて、目標、作業の順序、実装する章とモジュール、出口条件 (ゲート)、そのマイルストーンの中で決める事項をまとめる。出口条件のゲート ID は検証計画 §1.1、構成ごとの投入時期は検証計画 §1.2、機能ゲートと構造ゲートの区分は第 0 部 §2.5 に従う。各章の出荷範囲の表 (§F.11、§R.7、§X.12、§C.0、§L.18、§M.1、§S.8、§V.11、§D.16、§MM.9) は本章の要約の正本であり、ここではそれを順序と出口に並べ直すだけで、範囲を足しも削りもしない。決定事項の番号 U<n> は「リスクと未決事項」章の一覧のものである。

全マイルストーンに共通する規則:

- V14 (master 上の旧コア) は M6 まで既定コアであり、CLAUDE.md の回帰の梯子 1-5 (既定、litmus4、N=2 boot、N=4 boot、hvlinux) を通り続ける (D6)。共有モジュールに触れるコミットでは V14 の dhrystone/coremark の cycles と instret のビット一致を受入条件にする (第 0 部 §4.4、検証計画 §1.3)。
- 2 つの構成 (cfg_w2、cfg_w4) は別々の git worktree で並行に回す (第 0 部 §1.4 の運用、U3)。
- 各マイルストーンの末に、GS (cy/s と whole-comb fallback) と GF (発火行列) を記録し、scope の変更点をユーザに候補として示して判断を委ねる (リスク R3)。
- 新しく取り込むモジュールは、取り込んだマイルストーンで cold-reader gate を通す (第 0 部 §2.1 P5、§5.15)。

### M0: 設計文書と独立レビュー

- 目標: 本書 (第 0 部と §F-§V、リスクと未決事項、本章) と検証計画を確定させる。
- 作業: (1) 各章の起草と第 0 部への統合 (D1-D8 の反映)。(2) 独立レビュー: プロジェクトに関わっていないレビュア (人、または本書と検証計画だけを渡した新しいセッション) が、各契約を「所有者と検査方法を持つ不変条件」として読めるかを確かめる。旧コアや経緯を読まなければ答えられない質問が出たら、本書の欠陥として直す。
- 出口: レビューの指摘がすべて本文の修正か【M<n> で決定】への登録で閉じていること。本書に【要判断】が残っていないこと。

### M1a: 基盤

目標: 新コアの RTL を書き始める前に、旧コア側の前提作業、統合 SoC、golden、ツールチェーンを揃える。M1a の終わりに新コアのモジュールは 1 つも無くてよい。

作業 (この順に行う):

1. 死んだハーネスの削除: `test_arch_common_harness_dbg` (どこからも instantiate されていない)、`test_smoke`、`test_hello`、`test_linux_boot` (forensic `o_dbg_*` の唯一の消費者) を消す (検証計画 §2.4)。v14 改名の対象を減らすため、改名より前に行う。
2. `v14_` 改名: 旧コアの private モジュール 20 個 (第 0 部 §4.4 の一覧) を `src/v14/` に機械的に移す。受入条件は dhrystone/coremark の cycles と instret のビット一致。
3. §3.7 のツールチェーン spike: 2 構成の skeleton (rename + ROB + FU 1 個 + struct 配列ポートの `lane_queue`) で §3.7 の 6 項目を通す。SoC 統合が使う構文 (const struct 配列パラメータ、ポート集合の異なる 2 本の generate-if 枝) もここで simulator unit test として確かめるので、SoC 統合より前に置く。veryl clone 側に構文ごとの simulator unit test を足し、同一関数の入れ子呼び出しの recursion 誤判定を clone で直す。同じ機会に S1/S2 (検証計画 §6.4) の fallback の対照を取り、U5、U6、U7、U10 と、`#[ifdef]` による `CORE` 既定値の切替 (検証計画 §2.5) を決める。spike が通らなければ §3.7 の fallback に切り替える。
4. SoC の統合 (§S): `heliodor_soc` を削除して `heliodor_soc_smp` に統合し、`N_HARTS>=1`、`CORE` (この時点では `V14` だけ)、`PMA_REGIONS`、`MTIME_SRC`/`MTIME_DIV`、`i_mtime_tick`、`i_ext_irq_src`、hart ごとの `i_dbg_*`、`o_chk_io` を持たせる (第 0 部 §4.5、§S.1、検証計画 §2.1)。I read slot の非 DRAM single-beat ルーティング (§S.4) もここで入れる。同時に追加のみの共有モジュール変更を入れる: CLINT の `i_tick_sel`/`i_tick`、csr の `i_instret_cnt` の幅パラメータ (既定 1)、dcache の追加 export E1/E3/E5 (§M.2.2)。受入: V14 の N=1 boot (5.15/6.6/7.1/7.1v) と hvlinux が統合 SoC (`N_HARTS=1`) で通り、cy の新しい基準値を記録する。V14 の arch・ACT4・bench の arm は旧 bare ハーネス本体を逐語で保つ (D3 の補足)。
5. 観測の正本を master に置く: `retire_pkg` (vector フィールドを含む RetireRec、§5.12)、`tb/rvfi_tracer.veryl`、`tb/retire_mon.veryl`、`test_rvfi_tracer_selftest`。golden パッチはこれらを逐語コピーするので先に要る。
6. golden: ブランチ `golden/b0f4668-obs` と worktree `.golden/` を作り、veryl `fbd14729` を固定してビルドする (D1、検証計画 §3.1)。観測専用パッチ (検証計画 §3.2) を当て、受入条件 (検証計画 §3.4 の 5 項目。中心は dhrystone/coremark のビット一致) を通す。続けて最初の成果物 (検証計画 §3.5): `MTIME_SRC=INSTRET`、K=10 で 5.15 N=1 boot を x3==0xAA まで走らせ、checkpoint 列、schedule、`gtag` を `test/golden/` に置く。この run で U11 と U12 を閉じ、付録 B の「不明」の発火欄を埋める。
7. 20 テストの時間測定 (検証計画 §2.6): V14 の平坦ハーネスと統合 SoC 上の V14 を比べ、倍率 f が 1.5 を超えたら flat-memory slot adapter を作る。新コアの arch ハーネスの載せ先はこの結果で決まる。

出口条件:

| 区分 | 条件 |
|---|---|
| V14 | 改名と SoC 統合の後も梯子 1-5 が緑で、dhrystone/coremark がビット一致。 |
| 基盤 | spike を通過 (または fallback に切り替え済み)。golden の受入と最初の成果物がある。retire_pkg と tracer が master にある。20 テストの判定が済んでいる。 |

M1a で決める事項: U4 (新コアの veryl の版、M1a 開始時)、U5、U6 (§3.5 の拒否の仕組み)、U7 (checker の synth からの除外)、U9 (CP の基準値の取り直し)、U10 (cranelift の到達範囲)、U11、U12、U14 (golden 成果物の置き場所)、U31 (編集上の積み残し。ヘッダ雛形だけは M1b)。加えて、検証計画 §2.5 の `CORE` の切替方法と §2.6 の載せ先。U3 は M1a から適用する。

#### M1a の完了 (2026-10-14)

出口条件はすべて満たした。V14 は統合 SoC と新しい veryl (origin/master `6a671a6b` + 修正) の上で梯子 1-5 が緑: 既定 254 passed、litmus N=4 pass (3.87M)、N=2 boot 16.42M、N=4 boot 25.18M、hvlinux 22.32M、5.15 N=1 12.23M。dhrystone/coremark はビット一致。基盤側は spike (§3.7.1)、retire_pkg と tracer (`0675176`)、golden の受入と最初の成果物 (`0bc2467`)、rv64ui 54 本の golden checkpoint (`3cd76ae`)、20 テストの判定 (検証計画 §2.6.1、統合 SoC に載せる) が揃った。手順 4 で予定していた SoC への追加 (CORE、PMA_REGIONS、MTIME_SRC、デバッグ入力、I slot の ROM 経路、dcache の export) は、使う側と同時に入れる (DEAD scaffolding を作らないため)。

### M1b: 歩く骨格 (最終構造 + 最も単純な policy)

目標: rv64ui に要るモジュールだけを最終形の構造で立ち上げ、最も単純な policy で rv64ui を golden と trace 一致させる。cfg_w4 は elaborate でき、rv64ui のサブセットが通る状態を M1b から保つ。FP の FU、`tlb`/`ptw`、`atomic_unit`、`io_unit`、rv64ui が要らない CSR と割込みの経路は M2 で入れる。

組み立て順 (各段で、そのモジュールの `chk_*` と `o_perf` の event を同時に入れる):

| 段 | モジュール | この段で動かすもの |
|---|---|---|
| a | `core_cfg`/`cfg_w2`/`cfg_w4`、`core_types`、`tag_pkg`、`tree_pkg`、`opclass_pkg`、`exc_pkg`、`fu_pkg`、`pma_pkg`、`xlate_pkg`、`lane_queue`、`stage_reg` | 型とタグ helper の unit test、§3.5 の拒否 |
| b | `rob`、`commit`、`trap_unit` (rv64ui の環境が使う同期例外と xRET)、`flush_ctrl` (`BRU_N` 本の resolve から最古を選ぶ木)、csr の接続 | 合成した dispatch 列で retire record、部分 kill と walk、full kill、T8 backstop (§C.0 の M1b 列) |
| c | `icache` (`v14_icache` を凍結してから CPU 側を作り直す。P5a)、`islot_arb`、`ftq`、`bpu` (`bp_btb` と `bp_ras`)、`ifu` (Bare の翻訳)、`extract` | fetch から DQ まで。`chk_fetch_stream` (§F.11 の M1b 列) |
| d | `decode`、`rename`、`free_list`、`dispatch` | rq、`rn_` 段、walk による回復 (`NUM_CKPT=0`、§R.7) |
| e | `iq`、`busy_table` (`prf_ready` のみ)、`wb_resv`、`prf`、`exec_port`、`fu_alu`、`fu_bru`、`fu_sys` (`fu_mul`、`fu_div` は入れてもよい) | 最初の端から端までの rv64ui (ALU、分岐、CSR)。ここで golden との trace diff を回し始める |
| f | `mem_pipe` (Bare の翻訳)、`lq`、`sq`、`sb`、`mem_port_arb`、`dcache_port_adapter`、`pmp_check` の各 instance | load/store、PA キーの forward、FENCE/FENCE.I と `ld_barrier`、line 内と line 跨ぎの misaligned (§L.18、§M.1 の M1b 列) |
| g | `heliodor_core::<CFG>`、`heliodor_core_w2`/`_w4`、SoC の `CORE=W2/W4` 枝、`gen_core_tests.py` と `test/gates/m1.list` | W2 の rv64ui 54 本の lockstep、W4 の elaborate と rv64ui のサブセット |

【決定】(M1b、cold-reader gate) M1b の build が実行する範囲 (served ISA) を次のとおりとし、それ以外は黙って通さず、決まった例外にする:

| 区分 | M1b で実行する | M1b での扱い (M2 以降で外す) |
|---|---|---|
| 命令 | RV64I、M、C (extract が展開)、`fu_alu` が持つ Zba/Zbb/Zbs/Zicond/Zimop、Zicsr (存在表にある CSR)、FENCE/FENCE.I、ECALL/EBREAK、MRET/SRET、WFI (NOP) | F/D、A (LR/SC、AMO、amocas)、CBO、H (HLV/HSV、HFENCE/HINVAL、H と VS の CSR)、V の CSR と vector 命令は decode で不正命令 (§R.2) |
| データアクセス | cacheable な PA への 1/2/4/8 byte の整数 load/store。line 内と line 跨ぎの misaligned を含む (領域が `misaligned_ok` のとき) | hole、PMP の拒否、非 cacheable な PA、`misaligned_ok` の無い領域への misaligned は m1 でアクセス fault (§L.18) |
| fetch | PMA が `executable` で PMP の X が許す block | instruction access fault (§F.5。PMP は granule ごと) |
| 翻訳 | Bare (PA = VA) | `tlb`/`ptw` は M2 |
| 割込み | 受け付けない | M2 (§C.0) |

理由: M1b のゲートは rv64ui だけなので、unit の無い機能を通しても検査されず、黙って誤った値で retire するか wedge する。決まった例外にしておけば、trace の上で golden との差としてすぐ見え、unit を入れるときに外す場所も decode と `mem_pipe` の 1 か所ずつに限られる。cfg_w4 は p4/p5 の FU を持たずに 6 本の issue ポートを保つ (§X.2 の M1b の【決定】)。

段 b を front end より先に置くのは、retire record と kill の消費経路 (再利用 index のバグ類の主戦場) を、他のモジュールが揃う前から checker 付きで動かすためである。各段は前の段の上に積み、段 e 以降は毎コミット G0 を回す。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2) | G0 + GL-A: rv64ui 54 本が golden の trace と一致する。 |
| 機能 (W4) | G0: elaborate でき、rv64ui のサブセット (最低でも ALU・分岐・load/store 群、目標は 54 本全部) が pass する。 |
| 構造 | M1b で取り込んだ新規モジュールが cold-reader gate を通過。knob 0 個。`VERYL_AOT_C_DIAG=1` で whole-comb fallback 0 (GS)。kill と WB の invariant checker がすべてのテストで 0。GF を記録。 |
| V14 | 梯子 1-5 が緑で、dhrystone/coremark がビット一致。 |

M1b で決める事項: U8 (`RESP_LAT`。段 f で `RESP_LAT = 2` に確定、§5.9 MP1、§M.2.6)。加えて、§M.2 の行 7/8 (過渡的な stall の HOLD) の再 issue が有界であることの確認と、riscv-tests の env が書く mnstatus の扱い (検証計画付録 B の B48、W2 の rv64ui lockstep より前に要る)。

#### M1b の完了 (2026-10-15)

M1b は `e46cee8` (cold-reader のヘッダ修正の merge `7f425c7` を含む) で master に入った。機能の出口は満たした: W2 は rv64ui 54 本が golden の trace と lockstep で一致し、W4 は rv64ui 54 本が pass/fail で通る。kill と WB の checker は `o_pass` に畳み込まれており、すべてのテストで 0 である。riscv-tests の env が書く mnstatus (検証計画付録 B の B48) は、tracer が 0x744 の Zicsr op を `N` 行に正規化して吸収した (`TRACER_VER = 2`)。cold-reader gate の 2 回目の判定で FAIL だった 10 モジュールの指摘には、ヘッダの修正で答えた (`aef7db2`、`a541bed`、`107784a`、`11f936a` など)。構造の出口のうち次の 2 つは満たしておらず、M2 に持ち越す:

- GS: W2 は設計のコードの fallback が 0 (残るのは tb の `$display` 5 文だけ)。W4 は Clock event の 2 つの大きな `If` の木が、どのテストでも AOT-C の 1 文の上限を超えて decline される。W4 の cy/s は W2 の約 1/8-1/12 (検証計画 §6.2)。
- GF: 評価できなかった。`heliodor_soc_smp` と tb が `o_perf` を tie off しており、`perf_acc`、`P` 行、`test/gates/fire_matrix.txt`、`fire_check.py` がまだ無い (検証計画 §5.2)。

### M2: スカラ ISA 全体

目標: スカラの ISA 全体 (検証計画 §7.1 の機能表) を W2 で揃え、arch suite、ACT4、5.15 N=1 boot を golden と lockstep させる。

作業の順序:

1. 推定段階の旧コアのバグを golden 上の directed test で確かめ、allow-list のタグに結び付ける (U17、D4)。M2 の lockstep より前に行う。対象は付録 B の probe 列と、§C.9・§F.12・§L の推定行。
2. 割込み経路の実装と発火: `commit` の `irq_q`、`irq_take`、token の抑止 (§5.13)、csr の割込み cause と委譲、Sstc、LCOFI、debug 入力による schedule replay (§C.0 の M2 列、検証計画 §4.2)。
3. メモリ系 (§L.18、§M.1 の M2 列): `tlb`/`ptw` (I と D、`tb/test_mmu.veryl` を載せ替えた unit test)、`atomic_unit` (AMO/LR/SC/amocas/Zabha、D8 の方式 B、watch、reservation、§5.13.1 の started latch)、`io_unit` (IO/NC、DRAM 上の Svpbmt と CMO clean)、Sv39 の TLB miss の park (PARK(XLATE)) と D-PTW、Svadu (AD クラスは STORE_WT)、cbo.*、PMA/PMP の fault、misaligned の fault、CoRR scan。ACT4 の misaligned granule を 64 に下げる (MP5)。
4. decode の合法性の M2 行 (§C.8: counteren、FS=Off、TVM/TSR、WFI、CBO、Sstc、予約符号化、動的丸めの予約値、不正な OP-V)。
5. csr の仕様修正 (§C.9 の「csr 修正」行)。最初の非追加の修正の前に `v14_csr` を凍結する (第 0 部 §4.4)。
6. FP の FU (`fu_fma`、`fp_misc` + `fu_fmisc`、`fu_fdiv`。M1b で入れていなければ `fu_mul`、`fu_blocking_shell` + `fu_div` も) を最終構造で入れ、正しさを確定させる (rv64um/uf/ud、ACT4 M/F/D/Zfa/Zfhmin。FMA は `STAGE3=0`)。amocas.q の形を決める (U24)。
7. 新規 directed test (検証計画 §7.4) をゲートに入れる。

実装する範囲: §C.0、§L.18、§M.1 の各 M2 列と、M1b から移した FP の FU (§X.12)。§F と §R は M1b の構造のまま、正しさを arch suite で確定させる。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2) | G0 + GL-A: スカラ arch 全部 (lockstep 対象は検証計画 §4.6) + smode_plic + 新規 directed。GA と GL-C: ACT4 全スカラ suite。GL-B: 5.15 N=1 boot の lockstep (checkpoint 一致、割込み assert 0)。GB1: 6.6、7.1 (FP、ADUE)。GV: N=1 boot。 |
| 機能 (W4) | G0: rv64ui 全部。 |
| 構造 | 推定段階の旧コアバグが directed test で確認済み (D4)。発火行列 (GF) で M2 までの機構がすべて 0 より大きい。GS を記録。 |

M2 で決める事項 (すべて決定済み): U13 (割込み replay は allow で足りる)、U15 (ACT4 の commit の方針。H/V の directed は M5)、U17 (M2 の前に probe で確認)、U24 (amocas.q の形)、U28 (DRAM 内の Svpbmt NC/IO の基本線)。加えて、検証計画 §4.7 の EXCLUDE 窓と `MTIME_SRC=EXTERNAL` は不要 (§4.7)、§L.12 と付録 B の B06 の lockstep での SC の扱いは何もしない (§L.12)、§C.9 の WARL 正規化の範囲 (M2 統合で決定済み)。

#### M2 の完了 (2026-10-16)

M2 は統合ブランチ `phase15/m2-int` を master の `4fec4e4` に merge して閉じた。ゲートごとの数値は検証計画 §1.4 にある。

機能の出口はすべて満たした:

- G0 + GL-A: 既定 `veryl test` 850 passed。W2 はスカラ arch 全部と新規 directed のうち golden の checkpoint を持つものが lockstep で一致し、残り (misa で制御フローが分かれる rv64mi の csr/ma_fetch、割込みの位置に依存する illegal、Sv39 の v 環境、Svpbmt、Svadu、IO 系、付録 B の probe 27 本など) は pass/fail で通る。smode_plic は W2/W4 で pass。W4 は W2 と同じリスト全部が pass/fail で通る (出口条件の「rv64ui 全部」を超える)。
- GA と GL-C: ACT4 の 696 本が W2 で pass し、GL-C の対象 690 本の最終 hash が golden と一致 (Zicntr 2 本と B56 の 4 本は GA だけ)。
- GL-B: 5.15 N=1 boot が golden と lockstep で一致 (16.36M サイクル、checkpoint 158 個、割込み 30 回の replay で assert 0)。新コアの修正は要らなかった。
- GB1: 6.6 (21.94M サイクル) と 7.1 (FP、ADUE=1、20.69M サイクル) が W2 で pass。
- GV: Verilator の W2 5.15 N=1 boot が native と cycles・instret・record・trace hash まで一致。

構造の出口: 推定段階の旧コアバグは golden 上の probe で確かめ、付録 B に結び付けた (U17)。GF は matrix 40 行のうち走らせた 38 行がすべて 0 より大きい (残る 2 行は SMP で M4)。GS を記録した。V14 は梯子 1-5 が緑で、dhrystone/coremark が M1a の値とビット一致。

M2 の後半で入れたもの:

- 観測と lockstep: SoC の `MTIME_SRC`/`MTIME_DIV` と hart ごとのデバッグ入力 (§S.5)、`irq_replay`、tracer の MASK 規則 SC_PA (全特権)、AMO_X0_DATA (B55)、MISA の taint (B43)、`TRACER_VER = 3` と全成果物の再生成 (検証計画 §4.8)。§4.7 の EXCLUDE 窓は不要と決まった (golden boot のカーネルの page fault は 0)。
- ACT4 の入口: `test/gates/m2_act.list`、`run_act.py`、`run_golden.py` の ACT4 final (検証計画 §3.6)。
- Svadu (§L.16、§M.8.4) と、adapter の STORE_EXCL の拒否を RETRY(BANK_CONFLICT) にする修正 (§M.2.3。FILL_BUSY のままだと kernel の spinlock が hang した)。
- SoC の `i_ext_irq_src`、`o_io_obs`、`UART_WRCNT`、新コアの UART の byte lane (§S.5)、tb の `chk_io_mon` (検証計画 §8)、smode_plic と IO 系 directed、`ld_replay`、`supm_vm`、`sc_wperm` (検証計画 §7.4)。
- GF の配線 (`o_core_perf`、`perf_acc`、`fire_matrix.txt`、`fire_check.py`、検証計画 §5.2) と GV のラッパ `sim/verilator/tb_soc_linux_boot_w2.sv`。`veryl build` (define 無し) で `atomic_unit`/`io_unit` の `o_chk` ポートが消えて Verilator が PINNOTFOUND になる不具合を、`#[ifndef]` で 0 を出すことで直した。
- veryl の修正 (clone の `local/heliodor-fixes`): AOT-C の event が幅の広い引数の `$display` で decline しない、hoist した let を読む always_ff の分岐で評価する、別の pid 名前空間で死んだ持ち主の AOT-C lock を年齢で外す、dataflow の粗粒度化の上限、大きな event の block を別の AOT-C 関数に切り出す。

M2 から繰り越すもの (期限の書いていないものは M3):

- W4 のシミュレーション速度: W4 は W2 の約 1/15 の cy/s だった。Clock event の 2 つの大きな `If` の木 (`prf.veryl` の書き込みループで、`tree_pkg` の `tree_onehot_mux` がエントリごと・ビットごとに展開されたもの) が AOT-C の 1 文の上限を超えて decline していた。veryl 側の切り出しで decline は 0 になり 2.2k から 3.4k cy/s に上がったが、W2 との差はまだ約 10 倍ある。残りは comb の settle で、同じ bit 転置の `tree_*` helper が comb にもあるためと推定する。M3 の最初の作業として、`tree_onehot_mux`/`tree_enc` を語幅の AND-OR に書き換える (検証計画 §6.2)。W4 で sweep を回す M3 の前提である。
- GF: matrix に無い事象の「どのゲートでも 0」を失敗とするか (検証計画 §5.2 の【M3 で決定】)。
- 未作成の directed: walk 中の full kill による epoch 破棄、PAUSE が drain しないこと。PLIC claim の競合は M4。
- 検証計画 §7.1 の未充足の行 (Zkt のレビュー、Zihpm の event 5、ACT4 の misaligned granule を 64 に下げる MP5、Smpmp の Verilator 確認、CSR の存在表と B31 の照合)。
- 失敗する SC も D を立てる件 (§L.16、未決)。A/D の書き込みを owned RMW にするのは M4 (§5.9)。U28 の残り (他 hart の dirty コピーの recall、DRAM からの uncached fetch が自 hart の dirty line を見ない) も M4。
- 付録 B の B30 の case 4 を、直した語で golden 上で再確認すること。

### M3: 幅とポート


目標: cfg_w4 を支援構成として完成させ、各軸の sweep で構造的な伸びしろを確かめる。dcache の CPU 側を 2 ポートに再構築する。新コアの SMP は M4 から存在するので、M3 のゲートはすべて N=1 である (第 0 部 §2.5)。

作業の順序:

1. D7 の調査を最初に行う (検証計画 §6.3): V14 で、同じ木・同じマシン・`VERYL_AOT_C_ASYNC=0` で N=1/2/4 を直列に matched 測定し、段差の所在を切り分け、veryl に原因があれば clone 側で直す。結果から N=4 boot ゲートの回し方 (U1) と Verilator を N=4 の判定に使うか (U2) を決め、M4 から適用する。新コアの N=4 boot はまだ無いので、W2/W4 の値は V14 の N=4 boot と N=1 boot の cy/s の比から見積もる。
2. cfg_w4 を adapter の上のまま、両構成の N=1 の梯子に通す (§M.6.1 の手順 1)。
3. 旧コアのブランチで N2.2a の livelock の原因を確かめる (§M.6.1 の手順 2。旧コアの N=4 boot で判定し、master には残さない)。
4. dcache CPU 側の再構築 (§M.6): `v14_dcache` を凍結し、data の bank 化、ポートごとの tag lookup、`fill_id = {index, 世代}` の MSHR file の構造、hit-under-fill、beat 単位の drain 調停を入れる。支援する `MSHR_N`/`N_FILL` は 1 のまま、N=1 のゲートで検査する。DTLB の 2 lookup ポートを実働させる。
5. MEM_W=2 の実働 (§L.18 の M3 列): port ごとの forward と scan、複数 lane の store retire。
6. 回復と発行の拡張: checkpoint pool (§R.7)、BRU 2 本の resolve 木と kill の段数 (§C.0)、cfg_w4 の FU トポロジ表 (§X.12)。
7. sweep: 1 軸ずつ増やし、他を固定する (第 0 部 §2.5 の判定)。構造サイズ (§3.3、§F.2、§L.17)、`NB`、IQ と PRF ポート、`ENTRIES` と ptw キュー深さ。IPC が期待方向に動かない軸は原因を特定して §3.4 に登録する。

実装する範囲: §F.11、§R.7、§X.12、§L.18、§M.1 の各 M3 列と §C.0 の M3 列。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2, W4) | 両構成で N=1 の梯子を通る: G0 (W2 と W4 で同一リスト)、GA/GL-C、GL-B、GB1、GX (決定的なテスト全部)、GV (N=1)。 |
| 構造 | 各軸の sweep で IPC が期待方向に動くか、動かない原因が §3.4 に登録されている。dcache の CPU 側は 2 ポート (bank、ポートごとの tag、MSHR file の構造)、DTLB は lookup 2 ポート。cy/s を記録 (GS)。N=4 boot ゲートの方針 (D7) が決まっている。 |

M3 で決める事項: U1 と U2 (N=4 boot の回し方、M4 から適用)、U18 (cfg_w4 の BRU ポート数)、U19 (dcache の bank 数)、U20 (PRF ポート数と `PORT_FU`)、U21 (構造サイズの最終値)、U22 (`NUM_CKPT`)、U23 (walk 中に古い kill を受け入れるか)、U25 (FMA の `STAGE3`)、U26 (投機的な load-hit wakeup)、U27 (D-PTW の L2 直結)、U29 (NC load の投機発行)。各章が M3 に送った事項 (STA/STD 分離、`LD_LAT` の圧縮、line 跨ぎ load の投機、予測器の構成と L0 段、2 block からの取り出し、IQ のポート割り当て方針、trap 段の要否、HPM の event 8 など) も、この sweep と CP 分解の中で閉じる。


#### M3 の進捗 (手順 1-7、2026-10-18)

手順 1-6 は master に入った (`ebae877` から `e7b9419`、merge は `eb75808`、`d658df4`、`3d913d7`、`13241df`)。手順 7 の sweep の採用値は `7c4bebf` で、M3 の末の U26 は `797e61f` で master に入った。ゲートごとの数値は検証計画 §1.5 にある。

1. D7 (検証計画 §6.3): 段差の原因はホストの L2 のコード容量で、veryl のバグではない (第 0 部の D7 の注、R1 の経過)。U1 と U2 を決めた。
2. W4 の N=1 の梯子 (`eb75808`): G0 850 passed、W4 の lockstep 187/187、GA/GL-C 696/696 と hash 690/690、GL-B は golden と一致 (13,387,428 サイクル)、GB1 の 5.15/6.6/7.1、GV、GX、GF を通った。commit の retire record の fflags を `effect.fflags` で gate する修正を 1 件入れた (dispatch で完了する op が ROB slot の前の住人の fflags を出していた。CSR 側は gate 済みで、trace だけの誤り)。
3. N2.2a の原因を旧コアのブランチで特定した (§M.6.4)。結果は master に残さない。
4. dcache の CPU 側の再構築 (`d658df4`): `v14_dcache` を凍結し (V14 の dhrystone/coremark はビット一致)、§M.6 の構造を `src/core/mem/dcache{,_mshr,_tags,_data,_bank}.veryl` と `chk_dcache` に入れた。adapter と旧 `src/cache/dcache.veryl` は削除した。`MSHR_N = 1`、`DC_NB` は W2 2 / W4 4 (U19)。DTLB の 2 lookup を実働させた (`dtlb.lk2`)。バグ 2 件: install で PLRU を更新しないことによる追い出し合いの livelock (§M.6.7) と、満杯の SQ での forward 候補の比較 (§L.5)。2 ポートの dcache で 5.15 boot は W2 16,433,955 → 15,790,000、W4 13,424,873 → 12,660,000 サイクルになった。V14 の梯子 (litmus4、N=2、hvlinux、N=4) は緑。
5. MEM_W=2 の実働 (`3d913d7`): port ごとの forward と scan、複数 lane の store retire は M1b から `MEM_W` で generic に書いてあり、手順 4 で初めて 2 本が並走した。RTL の新しい機構は要らず、検証、event、checker、満杯リングの比較の監査と、SB の push 先の修正だけを入れた (§L.18 の M3 列)。drain ポートは 1 本のまま。
6. 回復と発行の拡張 (`13241df`): checkpoint pool を 1 group 1 個で入れ (§R.3.5)、`NUM_CKPT` を W2 4 / W4 8 に決めた (U22)。BRU は W4 で 2 本 (U18)、walk 中の古い kill は受け入れず (U23)、kill の段は足さない (§C.4)。cfg_w4 の FU トポロジは §X.2 の表のまま (使用率は §X.2)。`CorePerf.iss` を足した。GL-B は W2 15,593,486 (−0.76 %)、W4 12,442,044 (−1.58 %) サイクルで、hash は golden と一致。
7. sweep (`7c4bebf`): 新コアの bench ラッパ `test_cbench_w{2,4}_{dhrystone,coremark,fpmm,spmv}` と、5.15 boot を単独で走らせる `test_cboot_w{2,4}` を足し (検証計画 §1.5)、1 軸ずつ動かした (§3.3 の測り方)。採用値は `SB_N` W2 8 / W4 16、`FTQ_N` W2 32、`DTLB_N` 両構成 32 で、他は据え置き (U21、§3.3)。`PORT_FU` と PRF のポート数は §X.2 の表どおり (U20)。FMA の `STAGE3` は使わない (U25、§5.6)、D-PTW の L2 直結は評価しない (U27、§5.9)、NC load は head 発行で確定 (U29、§5.14)、line 跨ぎ load の投機はしない (§L.15)、`REISSUE_W` = 1 (§L.7)、`PTW_D_QN` = 4 (§M.8.1)、HPM の event 8 は予約のまま (§C.7)、IQ のポート割り当ては最小占有のまま (§X.3)。期待方向に動かなかった 4 つの軸 (front end の供給、SQ と drain、深い FTQ と mispredict、深い IQ と coremark) を §3.4 に登録した。採用値で 5.15 boot (GL-B) は W2 15,593,486 → 14,871,928 (−4.6 %)、W4 12,442,044 → 12,108,086 (−2.7 %)。test_lsu の W4 の urgent drain は、SB_N=16 では harness の乱数 program が発火させないので、SB_N だけを 8 にした tb 用の構成 `cfg_w4_sb8` で覆った (検証計画 §2.4)。

手順 6 から送った事項のうち、SB の満杯と store 予算による group の切断は `SB_N` の増加で減った (W2 の `sb.full` 435k → 42k)。§R.3.4 の has_rd=0 の walk 枠を詰めるかは M3 では測っていない。GS の W4 の boot と ACT4 の fallback は記録だけで、原因は見ていない (検証計画 §6.2)。

#### M3 の完了 (2026-10-18)

M3 の末に U26 (V 段からの非投機の早期 wake、§5.7) を `087a7d1` で入れ、master の `797e61f` で閉じた。ゲートは `087a7d1` の W2/W4 N=1 で回した。数値は検証計画 §1.5。

| 区分 | 条件 | 状態 |
|---|---|---|
| 機能 (W2, W4) | G0 (W2 と W4 で同一リスト) | 852 passed、0 failed、44 ignored。W2/W4 の lockstep arch を含む |
| 機能 | GA/GL-C | W2 と W4 で 696/696、hash 690/690 |
| 機能 | GL-B | W2 14,398,090、W4 11,763,601 サイクル。record 10,417,776 と最終 hash `74d4b7982390260f` が golden と一致、不一致 0 |
| 機能 | GB1 | W2 14,469,209 / 20,653,378 / 19,267,105、W4 11,770,173 / 17,211,050 / 16,530,632 (5.15 / 6.6 / 7.1)。checker はすべて 0 |
| 機能 | GX (決定的なテスト全部) | 既定ログの W2/W4 の同名テスト 286 対の最終 hash を比べ、284 対が一致。違う 2 対は説明済み (検証計画 §1.5) |
| 機能 | GV (N=1) | Verilator で両構成が PASSED。cycles、instret、record、trace hash が native と一致。`veryl build` が `cfg_w4_sb8` で panic する veryl の不具合を一時的に避けて走らせた (検証計画 §1.5) |
| 構造 | 各軸の sweep で IPC が期待方向に動くか、原因が §3.4 に登録されている | 済み (手順 7、§3.3 と §3.4 の 4 行) |
| 構造 | dcache の CPU 側は 2 ポート (bank、ポートごとの tag、MSHR file の構造)、DTLB は lookup 2 ポート | 済み (手順 4) |
| 構造 | cy/s を記録 (GS) | 記録した (検証計画 §6.2) |
| 構造 | N=4 boot ゲートの方針 (D7) | 決めた (手順 1、U1/U2) |

GF は `fire_check.py` が exit 0 で、matrix の行に 0 は無い (default、act、boot、bootls)。V14 は共有モジュールを変えていないので梯子を省いた (M3 の末の変更は `src/core/{common,lsu,mem}` と `heliodor_core` だけで、V14 はこれらを使わない)。

計画に残すもの (【計画】。大きい設計変更で、上限だけを測るか推定した):

- 予測器 (`bp_dir` の TAGE/bht、`bp_hist` と history の定義、`bp_ind`、L0 段と override、§F.4): 5.15 boot の refetch は W2 約 3.6M サイクル (boot の約 23 %)、W4 約 3.4M サイクルで、これが上限の目安であり、最大の伸びしろである (§3.4)。
- 2 block からの取り出し (§F.7): `cut_block_end` は W2 2.39M、W4 3.46M サイクル (boot の 15 % / 28 %)。上限は未測定で、oracle 実験が要る。
- STA/STD の分離 (§L.4): 必要な census (STA が可能で data だけを待つ store の滞在サイクル) の event が無い。IQ mem の sweep で boot が ±0.2 % なので優先度は低い。
- trap 段 (§C.3)、kill の配布段 (モジュールをまたぐ経路、§C.4)、rename の段 (§R.1): CP の分解の対象だが、core 全体の synth が dynamic range select に対応しておらず走らないので判定できていない。

M3 の末に見つかった veryl の不具合 (`cfg_w4_sb8` を引き金に `veryl build` が panic) は veryl 側で直し、master で SV を出せる (検証計画 §1.5)。

### M4: SMP

目標: 新コアで SMP を通す。メモリ系のコミットはすべて N=4 boot をゲートとする運用に入る。

作業の順序:

1. 新コアの N=2 boot と litmus N=2/N=4 を通す。続けて N=4 boot を通す。M3 で決めた N=4 boot の方針 (D7、U1、U2) をここから適用する。
2. コヒーレンス下の検証 (§L.18 の M4 列): CoRR、reservation、watch、drain の飢餓の確認、`wt_fires` の directed test、PLIC claim の競合 (検証計画 §7.2、§8)。
3. AD クラスを owned RMW (LOAD_EXCL + STORE_EXCL) に変える (§5.9、§M.8.4)。7.1 の ADUE=1 で必要になる。
4. 新コアの N=4 boot ができた後に限り、`MSHR_N` (必要なら `N_FILL`) を 1 より大きくする (§M.6.1 の手順 5)。そのコミットはすべて GB4 をゲートとする (第 0 部 §2.5)。`SPH > 2` に要る mem_ctrl の修正 (§M.4) もこの順序に従う。
5. ASQ と victim 除外のブランチ実験 (§L.11、§L.12) と、N=4 での SB の占有の測定 (§L.17)。
6. Debug Mode の入場の設計を commit/trap で確定する (§D.4、§D.5、§D.16)。RTL は MD で入れる (DEAD scaffolding を作らない)。確定するもの: outcome DEBUG と `RedirKind::DEBUG`、非同期の入場 `dm_take` を割込みと同じ受付点に置き token の抑止を共通の項にすること、retire 制限を lockstep・step・icount の合成 1 項にすること、`ExcRec` の `dm`/`trig`/`trig_hit` と `exc_prio` での trigger の位置、xRET 種別の 2 bit 化。M4 の手順 1-5 で足す取り消せない操作 (ASQ を採るならそれ) が §5.13.1 の表に載り、`head_started_q` の有界性と `ordering_empty` の意味 (queued atomic を含む) を保つことを、この確定のレビューで確かめる。
7. SBA (MD) の前提として、U28 の残り (DRAM の uncached 読みの前に他 hart の dirty コピーを recall する) を入れる (§5.11、§D.11)。

進捗 (2026-10-25): 手順 1 から 7 はすべて完了し、マイルストーン末のゲートも通った (結果は検証計画 §1.6)。W4 の native の GB4 と W4 の 6.6/7.1 の SMP boot は M6 に繰り延べた (下の完了の項)。積み重ねた先端 (手順 1-3、7 と mtime firmware、`MSHR_N = 1`) での W2 の GB4 は 24,922,839 サイクルで pass、`MSHR_N = 2` では 24,808,238 で pass (checker はすべて 0)。

- 手順 1 (`ab66e89`、`50f5dde`、`tb/test_core_smp.veryl`): `boot_soc_harness` を `N_HARTS` で一般化した (既定 1。N=1 の DUT と hart 0 の観測は不変)。hart ごとに `retire_mon`、`rvfi_tracer`、perf_acc を持ち、pass は hart 0 (x3=0xAA か tohost==1)、fail はいずれかの hart の chk か tohost の異常。RTL の変更はなく、立ち上げで RTL のバグは 1 件も出なかった (chk 全 0)。結果 (cycles):

| ゲート | W2 | W4 |
|---|---|---|
| GB2 (5.15 N=2) | 19,207,353 (V14 16.42M 比 +17 %。N=1 W2 は 14.47M で V14 比 +2 %) | 未実行 |
| GT2 full (ITER=1000) | 4,021,722 | 3,955,649 |
| GT2 short (ITER=200、G0) | 985,091 | 971,035 |
| GT4 | 5,031,303 (V14 約 5.6M。4 hart とも chk 0) | 未判定 (約 140 cy/s で 10 時間級、2 時間で 1M cy に届かず中止) |
| GB4 (旧 4-hart firmware、`50f5dde`) | 43,479,101 (chk 全 0) | 未実行 |

  SMP で V14 との差が開く原因 (atomic の head 直列化、token 待ち。`iq[0].tok_wait` は N=2 で 10.1M、N=1 で 0.85M) は手順 2-5 の測定対象で、tok_wait の多くは hart 1 の idle と思われるが未分解である。ITER=1000 の N=2 litmus は負荷の高い箱で W2 約 35 分、W4 約 2 時間かかるので G0 に入れられない。【決定】(ユーザ承認) G0 は短い像 (`litmus_n2_short.hex`、ITER=200。AMO/LOCK は 1000/500 のまま) を持ち、ITER=1000 の像は `#[ignore]` の `_litmus_full_` テストに残す (検証計画 §1.2)。新コアの litmus の経路は MAP_ARCH (ROM なし、4 MiB)、tohost は `retire_mon` が retire record の store から見る (DRAM の配列は読まない)。histogram の dump は無い (検証計画 §2.4)。
- 手順 2 (`f9a5d11`、`tb/test_smp_coh.veryl`、`test/coh/coh.S`): CoRR、LR/SC の reservation、AMO の watch、drain の飢餓の上限、`wt_fires`、PLIC claim の競合を directed に確認する。G0 で N=2 は W2 132,938、W4 128,288 cy。N=4 は `#[ignore]`。穴: hart ごとの `chk_io_mon` が無く (PLIC の read 回数は間接的な検査)、CoRR の発火は間接で、B05 の `SC_REPLAY` の probe は未作成。
- 手順 3 (`eb67415`、`1bcb1a2`): §5.9、§M.8.4、`ptw` のポート表に書いた。A/D は owned RMW (LOAD_EXCL + STORE_EXCL)。directed test `test/coh/ad.S` は変更前の RTL では失敗する。7.1 の boot は HW の A/D 更新を一度も通らないので、この directed test が唯一の検査である。exclusive な読みは dcache の line を最大 64 サイクル pin する (性能項目)。
- 手順 7 (`0aca8fa`、`7cb1bb4`): U28 解決 (§5.11、§S.3、§D.11)。`test_{w2,w4}_smp_unc_2hart` は G0 に入っている (W2 6,128、W4 6,155 cy)。SBA の DRAM 読みは `i_hunc=1` の 1 beat の経路が使える。SBA の書き込み側の recall は未検証。
- 新コア専用の firmware の像 (`964905c`): 4-hart 用の firmware の HSM `HART_START` の busy delay (約 1.05M 命令) は、新コアでは 1 回の start で約 8M cy かかる (ROM の fetch が uncached の single beat で 1 反復約 16 cy)。new-core だけの像 `test/hex/linux_boot_fw_4hart_mt.hex` を `test/linux/fw/patch_hsm_mtime_wait.sh` で作った (待ちを mtime で 102,400 tick に抑える)。`tb/test_core_smp.veryl` の N=4 boot はこの像を使い、V14 は旧 hex のまま使う。この hex は `linux_boot_fw.S` から再現できない (source が hex から乖離している)。
- 手順 6 (設計のみ、RTL なし): Debug Mode の入場を commit/trap で確定した (§D.4 の M4-1 から M4-7、§D.5)。M0 の文から 2 点を直した: `!debug_mode` は `dm_take` ではなく `dm_req` に掛ける (Debug Mode の間も haltreq が保持されると token が止まり ROM が進まない)、step と icount の pending の後も `lim_ok` が retire を止める (部分 kill のサイクルに `dm_take` が遅れて 2 record 目が retire する窓を閉じる)。RTL に `exc_prio` という関数は無く、3 つの発生源の優先 chain の先頭に trigger を入れる形にした。レビュー (§5.13.1 の【M4 で確認】): M4 は started の発生源を足しておらず (RTL の `STARTED_N = 4`)、A/D の owned RMW、`i_hunc` の recall、`MSHR_N = 2` はどれも開始後の手順に token や他 op の retire への依存を足さないので `head_started_q` は有界、`ordering_empty` は ASQ が無い間は `sb` の空と一致する。hartreset の quiesce に `ptw` の idle を足した (U32)。MD に送った事項は U50 (line 跨ぎの lo の fault と hi の trigger) と U51 (ASQ を採ったときの `ordering_empty` の分割)。
- 手順 5 (census、perf のみ。ブランチ `phase15/m4-census` の `07a0e71`、master には入れない。ログは `/tmp/claude-4004/m4c/`、名前付き perf は `boot4_perf.txt`): W2 の N=4 boot (24,808,238 cy、4 hart 合計 99.2M hart-cy) で測った。
  - (a) ASQ は採らない (§L.11)。ASQ クラス (rd=x0 の RMW。aq を数えないので上限) の atomic は 3,801 個で、head を握った時間は 102,652 hart-cy (0.10 %、1 個あたり 27 cy)。boot の利得の上限は 0.41 %。全 atomic が head を握る時間は 5.68M hart-cy (5.7 %) だが大半は rd!=0 で ASQ は取れない。`ordering_empty` の待ちは 38.9k (0.04 %)。【決定】ASQ の on/off を N=4 で比べる代わりに、母集団の上限で決めた (当初の計画の読み替え。母集団の上限が小さければ比較は不要と判断)。U51 は不要として閉じる。§5.13.1 は不変 (`STARTED_N = 4`)。litmus N=2 の `asq_head` 7.6 % は敵対的な test の値で代表的ではない。
  - (b) victim 除外は採らない (§L.12)。`dc.vic_pin` は N=4 boot (launch 112k)、litmus N=2 の W2/W4、N=4 coh のすべてで 0。boot では `rsv_coh`/`rsv_ev` と EXCL_FAIL が 0、`sc_nores` が 174。litmus の reservation の喪失は 2.7k 回で `vic_pin` は 0。基準「0 でなければ採る」に照らして採らない。測定は W2 のみ (W4 の N=4 は 10 時間超)。`rsv_lost_evict` は `dc.vic_pin` と `at.rsv_ev` に置き換えた。SC の最大連続失敗は測っていない。
  - (c) §L.17 の SB 占有 (N=4、W2、`SB_N = 8`、hart-cycle あたり): 非空 5.62 %、1 超 1.65 %、2 超 0.97 %、4 超 0.44 %、6 超 (urgent) 0.21 %、満杯 0.144 % (142,859)。M3 の N=1 の満杯は 0.29 % だった。drain の head の ack 待ちは 16 cy 以上が 1.53M、64 cy 以上が 24,061、256 cy 以上が 0 で、drain の飢餓は無い。
- 手順 4 (`90f6f8e`、`6eb785a`、`b7b852d`): `MSHR_N = 2` を `cfg_w2`/`cfg_w4` に採った (§M.6.4)。`CFG_ERR` bit 6 を `MSHR_N == 0` の拒否に緩めた。`DcachePerf` に `mshr_live2` と `alloc_ovl` を足した (検証計画の matrix の boot の行)。`N_FILL` は 1 のままなので §M.4 の mem_ctrl の修正は要らない。
- firmware の修正の効果: W2 の GB4 は旧 4-hart firmware の像で 43,479,101 サイクル、新コア専用の mtime の像で 24,922,839 サイクルになった。以前の N=4 SMP の遅さは core ではなく firmware の delay によるものだった。
- 未決・持ち越し: (a) 新コアの uncached の ROM fetch が遅い (性能、優先度は低い)。(b) firmware の source と hex の乖離 (source の整合、または patch script を正本に決める)。(c) W4 の GT4 を GB4 と同じ「マイルストーンの末だけ」にするか (提案、ユーザ判断。検証計画 §1.2 は W4 の GT4 を毎回回す表のまま)。(d) 失敗する SC も D を立てる件 (§L.16)。

実装する範囲: §L.18 と §M.1 の各 M4 列、§D.16 の M4 行。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2, W4) | G0 に litmus N=2 を追加。GT4、GB2 (5.15、マイルストーン末は 6.6/7.1 の SMP も)。GB4 は M3 の決定に従う。GV: litmus4、N=2、N=4。 |
| 構造 | メモリ系を変えたコミットはすべて GB4 を通っている。`MSHR_N > 1` を出荷する場合は、各コミットが GB4 を通っている。`MSHR_N = 2` の出荷分は W2 の GB4 を通した。W4 の N=4 boot は Verilator で通した (native は M6 へ)。 |

【M4 の出口条件の判定】(2026-10-25) 充足。W2/W4 の GB2、GT4、GV (litmus4、N=2、N=4) と、W2 の 6.6/7.1 の SMP N=2 boot が通り、checker は 0。Verilator の cycles は W2 (5.15 N=2 19,082,790、litmus N=4 5,029,995、5.15 N=4 24,808,238) と W4 の N=2 (16,159,839) と litmus N=4 (5,028,286) で native と一致した。W4 の 5.15 N=4 boot は Verilator で 22,546,887 cy で PASSED。繰り延べ (ユーザ承認): W4 の native の 5.15 N=4 boot (約 130 cy/s で約 48 時間) と W4 の 6.6/7.1 の SMP boot は M6 の既定切替のゲートで走らせる。2026-10-25 にユーザが M4 の完了を承認した。

M4 で決める事項: 未決事項の一覧には M4 期限の項目は無い。各章が M4 に送った事項: ASQ クラスを入れるか (§L.11、手順 5 で採らないと決定)、fill の victim 選択から pin 中の line を除外するか (§L.12、手順 5 で採らないと決定)、`MSHR_N` の値 (§M.6.4、手順 4 で 2 に決定)。加えて、手順 6 の Debug Mode の入場の設計の確定 (§D.16、完了)。

### MM: 外部メモリインタフェース

目標: SoC top の DRAM 側を遅延耐性のある AXI4 の master にし、メモリ側のタイミングを slave の性質にする (D11、§MM)。固定遅延の設定で、MM の前の cycles に近い値を再現する。V14 の数値は動かさない。

M4 の後、MD の前に置く理由: M4 の手順 4 が mem_ctrl の outstanding (`MSHR_N`、`SPH`) を決め、MD の SBA は mem_ctrl に乗る。MM を M4 の後に置くと ID と buffer の本数が最終値から導出でき、MD の SBA を最初から AXI の上に作れる。M4 の手順 4-6 が残っていても MM の設計は着手できるが、MM の出荷は手順 4 の値が決まった後である。

作業の順序:

1. tb の AXI4 slave model と protocol checker を、単体テストで作る (検証計画 §10.1、§10.3)。固定遅延、乱数遅延、乱数の backpressure の各設定。
2. U45 を決め、`axi4_if` と SoC の AXI4 ポートを足す。新コアの枝の DRAM 側を固定遅延の slave につなぎ、旧ポートの経路と同じ結果 (G0 と GL-B の hash) を出す。
3. `mem_ctrl` の read path を AR/R に替える (MM.2)。ID と buffer の確保 (MM.3)、固定サイクルの仮定の撤去。
4. write path を write buffer と AW/W/B に替える (MM.4)。I1 の hazard の規則と directed test。
5. uncached の 1 beat (`ST_UNC`、`i_hunc`) と、U43 の IO store、U44 の ROM の経路。
6. 乱数遅延と backpressure で、既存のゲートを再走する (検証計画 §10.4)。seed を増やし、失敗した seed を回帰に固定する。
7. (U47 を採るなら) AXI4-to-SRAM の例の wrapper と、Verilator の GV での使用。
8. §S.3 の外側の説明と §3.4 の上限を更新する。

実装する範囲: §MM.9 の MM 行と §S.8 の MM 行。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2, W4) | G0 (固定遅延) が全 pass。GL-B の record 数と最終 hash が、固定遅延と乱数遅延の複数の seed のすべてで MM の前と一致する (cycles は変わってよい)。GT2 (short)、GT4 が乱数遅延で通る。GB2 が乱数遅延で通る。GB4 (W2) が乱数遅延で通る (W4 は末に)。GV: Verilator の litmus4、N=2、N=4 の boot が乱数遅延で通る。AXI の protocol checker の違反が全ゲートで 0。 |
| 固定遅延 | 固定遅延の設定の W2/W4 の GL-B と bench の cycles が MM の前に近い (許容は検証計画 §10.2)。 |
| 構造 | `mem_ctrl` に固定サイクルの仮定が残らない (slave の遅延を変えても機能が変わらない)。AXI の新規モジュールが cold-reader gate を通過。knob 0 個。メモリ系の変更なので、全コミットが GB4 (W2) を通っている。GS を記録。 |
| V14 | 共有モジュール (SoC、mem_ctrl) に触れたので、梯子 1-5 が緑で dhrystone/coremark がビット一致。 |

MM で決める事項: U41 (幅と属性)、U42 (ID、outstanding、`WB_N`)、U43 (IO store の完了)、U44 (ROM)、U45 (V14 との共存、MM の開始時)、U46 (error 応答)、U47 (例の wrapper、MM の末)。U48 (FPGA の controller) と U49 (CDC) は MM では決めず、記録だけを残す。

【MM の出口条件の判定】(2026-10-27) 充足。2026-10-27 にユーザが MM の完了を承認した。結果は検証計画 §10.5、§10.6。GL-B は W2 14,570,718 (MM の前 14,316,714、+1.77 %)、W4 12,262,946 (MM の前 11,681,911、+4.97 %) で、record 数と hash は FIXED と乱数遅延のすべての seed で MM の前と一致した。GB2 W2 19,380,793、Verilator の GB4 W2 24,989,451 (FIXED)、乱数遅延の GT2/GT4/GB2/GB4 と GV が pass、protocol checker の違反は 0。cold-reader のレビューの指摘は `6f40944b`/`7d729a87` で解消した (I-read の I4 は FENCE.I の abort で守られる、§MM.5)。W4 の +4.97 % は W2 より大きく、§10.2 の許容は未決のまま記録だけ残す。繰り延べ (ユーザ承認): `axi4_sram` を boot の harness で使う形は FPGA の実機の作業 (U48) に送る。

### MD: デバッグ

目標: RISC-V Debug Specification 1.0 の Sdext、Sdtrig、Debug Module、SBA を新コアと統合 SoC に入れ、OpenOCD と GDB から N=1 と N=4 の SoC をデバッグできるようにする (D9、§D)。DMI が idle のとき、M4 までのゲートの結果を 1 つも変えない。

作業の順序:

1. ツールと参照 (U36): OpenOCD、riscv64 の GDB、spike を pin して `toolchain/` から取れるようにし、riscv-tests の debug suite (`gdbserver.py`) を spike に対して走らせて、参照の pass の集合を記録する (検証計画 §9.2)。
2. SoC の骨格: `dmi_apb`、`dm` (dmcontrol、dmstatus、hartinfo、haltreq/resumereq、hart の選択)、`dm_mem` (ROM、flag)、`DM_BASE` と DM の PMA 領域 (U38)、`i_dm_rst` と APB のポート。全 harness の APB を idle に接続する。tb の DMI script の player (検証計画 §9.1) をここで作る。
3. core の入場と dret (§D.4): csr の dcsr/dpc/dscratch と `debug_mode`、commit の outcome DEBUG と `dm_take`、`trap_unit` の Debug Mode の飛び先、`flush_ctrl` の `DEBUG`、decode の DRET/ebreak/debug CSR、DM 領域の PMA/PMP の規則 (§D.8)、`o_retire_dm`。この段で halt/resume が N=1 で通る。直後に DMI idle のビット一致 (検証計画 §9.3) を取る。
4. step (§D.5)、stopcount、stoptime と CLINT の `i_time_stop` (§D.9)。
5. abstract command と progbuf (§D.7): Access Register の生成、autoexec、cmderr、例外の入口。
6. Sdtrig (§D.6): `trig_unit`、execute の block 照合、load/store の照合、icount、action 0/1、tcontrol。§C.8 の「0 を読む trigger CSR」を §D.14 の存在表に置き換える。rv64mi の breakpoint の判定を pass/fail に移す。
7. SBA (§D.11、U33): mem_ctrl の接続、coherent な読み書き、エラー。
8. SMP (§D.12): hasel/hawindow、haltsum0、halt group と resume group。N=4 の directed (GD4)。
9. reset (§D.13): ndmreset、hartreset の quiesce と core ドメインの reset (U32)、havereset、resethaltreq。
10. Verilator のラッパと tb の JTAG DTM (remote_bitbang)、OpenOCD の構成、`gdbserver.py` の heliodor の target を作り、GG を回す。除外表を確定する (U37)。

実装する範囲: §D.16 の MD 行と §S.8 の MD 行。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2, W4) | G0 に GD (N=1 の debug directed、検証計画 §9.1) を追加。GD4 (N=4 の debug directed)。GG: W2 の N=1 で `gdbserver.py` が、spike で通るテストのうち除外表 (U37) に無いものをすべて通る。N=4 は SMP のテスト (hart の切替、halt group) を通る。W4 は N=1 の GG をマイルストーンの末に回す。M4 の出口のゲート (G0、GA/GL-C、GL-B、GB1、GT4、GB2、GB4 の方針、GX、GV) が緑。 |
| idle 等価 | DMI が idle のとき、W2/W4 の GL-B の cycles、record 数、最終 hash と、新コアの bench 4 本の cycles と instret が、MD の直前の master とビット一致する (検証計画 §9.3)。 |
| 構造 | `trig_unit`、`dmi_apb`、`dm`、`dm_abs`、`dm_mem`、`dm_sba` が cold-reader gate を通過。knob 0 個。`chk_debug` と `chk_dm` がすべてのテストで 0。§D.15 の事象が GF で 0 より大きい (`dbg`、`gdb` の列、検証計画 §5.2)。GS を記録。 |
| V14 | 共有モジュール (CLINT、mem_ctrl、memory_bus、SoC) に触れたので、梯子 1-5 が緑で dhrystone/coremark がビット一致。 |

MD で決める事項: U32 (hartreset のドメイン)、U33 (SBA の接続形)、U34 (`TRIG_N` と照合機能の範囲)、U35 (cbo.* と tval)、U36 (ツールの版と DTM の transport、MD の開始時)、U37 (gdbserver の除外表、MD の末)、U38 (`DM_BASE` と debug memory の配置、ROM)。

【MD の出口条件の判定】(2026-11-01) 充足。2026-11-01 にユーザが MD の完了を承認した。結果は下の「MD の出口条件の状況」と検証計画 §9.5。DMI が idle のとき、GL-B (W2 14,570,718 / W4 12,262,946、record 数と hash)、GB1、bench、V14 の梯子は MD の前の master とビット一致した。GD/GD4 と GG は pass (GG の除外は U37 の表)。cold-reader のレビューは 6 モジュールで通過し、knob は 0。途中で直した既存の不具合: LR の retire の paddr、B43 (mip/sip の読みに pin を含める、golden との既知の差)、dscratch0/1 への Access Register (cmderr 2 で拒否)。sim の速度の低下は Veryl の dataflow planner が W2 の module 全体を decline していたことが原因で、Veryl 側で直した (`c66bf8ab` に切り替えた後も全ゲートの数値は同一)。

#### MD の進捗

- 手順 2 (SoC の骨格): `src/peripheral/dm/` に `dmi_apb`、`dm` (dmcontrol の dmactive、haltreq、resumereq、hartsel、dmstatus、hartinfo)、`dm_mem` (状態を持たない debug memory の slave)、`dm_pkg`、位置独立な debug ROM (`dm_rom.S`、`gen_dm_rom.py` が `dm_rom_pkg` を生成) を入れた。`pma_pkg::Target` に `DEBUG` を足し、`MAP_ARCH`/`MAP_BOOT` に DM の 2 領域 (`tb_platform_pkg::DM_BASE` = 0x4000) を入れた。SoC は `DM_BASE`、`i_dm_rst`、APB4 のポートと `o_dm_obs` を持ち、全 harness が APB を idle に接続する。tb は DMI script の player `dm_seq`、`chk_dm`、`test/debug` の `dmi_asm.py` と Makefile、gate list `test/gates/md_dbg.list` (`dmi=` の項目) と生成された `tb/test_w{2,4}_dbg.veryl` (GD の最初の 1 本 `dbg/dmi_selftest`)、`test_dmi_seq_bad`、`test_dm_handshake` (hart の模型で halt/resume の handshake)、`test_dm_mem_rom`、`test_dm_pma_map`。決めたことは §D.3、§D.7 の【MD 手順 2 で決定】と U38、検証計画 §9.1。手順 3 が引き継ぐもの: core の `i_dm_haltreq` (今は `o_dm_obs.haltreq` だけが読む)、`i_dm_halt_pc = DM_BASE`、`i_dm_exc_pc = DM_BASE + 4`、D.8 の規則 (それまで DM の 2 領域は Debug Mode の外からも通常の uncached 領域に見える)、`chk_io_mon` と retire_mon が DM data 領域 (io_ordered) の Debug Mode のアクセスを IO として数えないこと、新コアで初めて使う I slot の非 DRAM single beat (bus の read channel) の経路。
- 手順 3 (core の入場と dret): `exc_pkg::ExcRec.dm`、`RedirKind::DEBUG`、`XretKind` (`DecOp`/`RobEnt` の `xret`)、`CsrCm` の `dret`/`dm_enter`/`dm_cause`。csr に `debug_mode`、dcsr、dpc、dscratch0/1、入場と dret、mprven による MPRV の制限。commit に `dm_q`、`dm_req`/`dm_take`/`acc_hold` (D.4 M4-3 の式どおり)、outcome DEBUG と `dbg_fire`、`RedirKind::DEBUG` の flush、`arch_pc_q := i_dm_halt_pc`、`o_rsv_clr`、`o_retire_dm`、`CmPerf` の dm_* 事象。`trap_unit` は Debug Mode で `o_trap.fire` を落とし飛び先を `i_dm_exc_pc` に、`o_dret_pc` = dpc。decode に DRET、debug CSR (`csr_pkg::csr_dm_only`)、EBREAK の `dm` (`DecCsr.dm`/`ebreak`)。`ifu`/`mem_pipe` に D.8。core と wrapper に `i_dm_haltreq`、`i_dm_halt_pc`、`i_dm_exc_pc`、`o_retire_dm`。SoC は dm の haltreq を各 core に、`DM_BASE`/`DM_BASE + 4` を静的入力に配り、`o_retire_dm` を出し、`MTIME_SRC = INSTRET` の tick から印の付いた record を外す。tb: retire_mon (`i_retire_dm`、`DM_OK`)、rvfi_tracer (`i_retire_dm`)、chk_io_mon (target DEBUG を外す)、全 harness の `o_retire_dm`。GD に `dbg/halt_resume` (`prog/halt_resume.S`、`dmi/halt_resume.dmi`): Debug Mode の外の dcsr/dpc/dscratch0/1/DRET の不正命令、DM の data/code 領域の load/store/fetch の access fault、ebreakm = 0 の breakpoint を確かめた後、counting loop の間に haltreq → allhalted、haltreq を保持したまま halted が続く、resumereq → allresumeack、RESUME が落ちて再び再開しない、を 2 回行い、loop の不変条件 (resume の pc と s0-s2) を program が確かめて tohost = 1。DM ROM の fetch (I slot の非 DRAM single beat を bus の read channel で読む経路) と DM data 領域の IO load/store はこのテストで初めて動き、そのまま通った。`dbg/dmi_selftest` の MARK 2 は haltreq/resumereq を存在しない hart 1 に向けるよう変えた (hart 0 に haltreq を出すと実際に止まるため。running の hart への resumereq は `halt_resume` に移した)。DMI のテストの合否に tohost == 1 を足した (検証計画 §9.1 の【MD 手順 3 で決定】)。決めたことは §D.4 と §D.8 の【MD 手順 3 で決定】。結果: G0 882 passed、0 failed (W2/W4 の `dbg/halt_resume` と `dbg/dmi_selftest` を含む)。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 (cycles/instret) で、すべて手順 2 と同一。W2 N=2 boot 19,380,793 cy pass。手順 4 に残すもの: step (`step_q`/`step_n_q`、`step_ok`、`lim_hold`、stepie)、dcsr の step/stepie/stopcount/stoptime を書けるようにすること、stopcount (Debug Mode の record で minstret/mcycle を止める)、stoptime と CLINT の `i_time_stop`、`chk_debug` の残りの項 (D.15 の (2)-(6)。手順 3 で入れたのは (1) の flush の一意性だけ)。
- 手順 4 (step、stopcount、stoptime): commit に `step_q`/`step_n_q`、`step_done`、`step_ok` と `ls_ok` の合成 `lim_ok`、`lim_hold`、`irq_ok` の stepie の項、cause 4 (§D.5 の【MD 手順 4 で決定】)。csr の dcsr に step、stepie、stopcount、stoptime、stopcount による mcycle/minstret/mhpmcounter の停止、`o_dcsr_step`、`o_dcsr_stepie`、`o_dm_stoptime`。core と wrapper の `o_dm_stoptime`、SoC の全 hart の AND (`time_stop`) と CLINT の `i_time_stop`、`mt_acc_q` の停止 (§D.9 の【MD 手順 4 で決定】)。`chk_debug` (D.15 の (2)、(3)、(4)、(6)。(5) は手順 6、§D.15 の【MD 手順 4 で決定】)。tb: `test_step` (commit 単体の step と counter の directed、W2/W4)、`test_chk_debug`、`test_clint` に `i_time_stop`。GD の `dm_step` と `dm_counters` は dcsr を DMI から書けるようになる手順 5 に送った (§D.5 の【MD 手順 4 で決定】)。結果: G0 884 passed、0 failed (`test_step`、`test_chk_debug` を含む)。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で、すべて手順 3 と同一。W2 N=2 boot 19,380,793 cy pass。`veryl check` の警告は種類別の数が手順 3 と同じ。手順 5 に残すもの: GD の `dm_step` と `dm_counters` (W2、W4。dcsr の step、stepie、stopcount、stoptime を Access Register で書く。WFI、CSR 書き込み、IO store の step と N=1 の mtime の停止もここで)、`chk_debug` の (5) は手順 6。
- 手順 5 (abstract command と progbuf): `dm` に data0/data1、progbuf0-7、command、abstractauto (autoexecdata 2 bit、autoexecprogbuf 8 bit)、abstractcs (cmderr、busy、`datacount = 2`、`progbufsize = 8`) と command の進行 (`busy_q`、GO、`run_q`、`cmdh_q`、`mprven_q`)、`dmstatus.impebreak = 1`。生成コードは新しい `dm_abs` (Access Register を 12 語の命令列に変換)、command の検査は `dm_pkg::cmd_err`。`dm_mem` は ABS/progbuf/impebreak の語、data0/data1、GO の flag を読み、hart の書き込みを `dm_pkg::HartWr` (HALTED、GOING、RESUMING、EXCEPTION) と data の byte strobe に decode する。SoC は書き込みの strobe を `dm_mem` に渡し、`o_dm_obs.cmd` を出す。ROM の GOING は mprven の bit を運ぶ (72 語)。決めたことは §D.7 と §D.15 の【MD 手順 5 で決定】と U38、検証計画 §9.1 の【MD 手順 5 で決定】。tb: `dm_seq` の `RDS`/`RDEQ`/`RDNE` と深さ 1024、`dmi_asm.py` の Access Register のマクロ、`RESHALT`、`SYMS`/`@symbol`、`chk_dm` の bit 4 (busy の間 command の hart が halted)、harness の command と cmderr の数の印字、`test_dm_mem_rom` に ABS/data の読み。GD に `dbg/dm_abs`、`dbg/dm_progbuf`、`dbg/dm_step`、`dbg/dm_counters` (W2、W4) を足し、`dbg/dmi_selftest` に abstract command のレジスタを足した。`dm_step` は ALU の group から 1 record ずつ、trap する op (dpc はハンドラ、mcause/mepc)、CLINT の timer 割込みが pending のときの stepie = 0 (受け付けない) と 1 (dpc はハンドラ、mepc は次の命令)、beq/jal/jalr、WFI、CSR 書き込み、IO store と IO load、ebreakm の ebreak (cause 1) を step し、dcsr.cause と dpc を Access Register で読む。`dm_counters` は stopcount 0/1 で mcycle と minstret が進む/止まること、stoptime 0/1 で CSR の time と CLINT の mtime (progbuf の IO load) が進む/止まること (N = 1 で SoC の AND が初めて 1 になる経路) と、resume の後に mtime が再び進むことを確かめる。変異の確認: probe を nop にすると `dm_abs` が例外の後の s0/s1 で fail し、GOING を待たずに HALTED で完了させると `dm_progbuf` が fail する。結果: G0 892 passed、0 failed (W2/W4 の GD 6 本を含む)。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で、すべて手順 4 と同一。W2 N=2 boot 19,380,793 cy pass。手順 6 (Sdtrig) に引き継ぐもの: `ExcRec` の `trig`/`trig_hit` (M4-4 の順、§D.4 の【MD 手順 3 で決定】)、`trig_unit` と csr の 0x7A0-0x7A5 の振り分け、`chk_debug` の (5)、rv64mi の breakpoint を pass/fail に移すこと (検証計画 §9.3)。GD の `dm_trig_*` と `dm_icount` は Access Register で tselect/tdata1/tdata2 を書いて作れる (dmode = 1 の trigger は Debug Mode でしか書けないので、Access Register の CSR 書き込みがそのまま経路になる)。icount の lane 0 制限は `lim_ok` の `icnt_ok` と `lim_hold` の `icnt_pend` (D.5 の合成) に入れ、`dm_req` の `icnt_dm` も同じ手順で足す。`CmdObs` の事象数は harness の印字にあるだけで、GF の `dbg` 列への集計は手順 10 までに整える。
- 手順 6 (Sdtrig): `exc_pkg::ExcRec` に `trig`/`trig_hit` (`TRIG_MAX = 4`、M4-4 の順)、`core_cfg::TRIG_N` (W2 2、W4 4、`CFG_ERR` bit 19、`cfg_bad_b` に `TRIG_N = 5`)。新しい `trig_unit` (`src/core/debug/`): tselect、tdata1 (mcontrol6、icount、disabled)、tdata2、tdata3 (0)、tinfo (0x01008048)、tcontrol (mte/mpte と M への trap、MRET)、dmode の書き込み規則、icount の count/pending と発火、hit、`TrigCfg`。csr は 0x7A0-0x7A5 で `trig_unit` の読みを返し (`i_trig_rd`)、`csr_pkg::csr_exists` に 0x7A3 と 0x7A4 を足した (§D.14)。`ifu` に block 単位の execute の照合 (`FetchId.tr_hit`/`tr_dm`)、`extract` に op への `ExcRec` の付与 (fetch の fault より上、carry の op を含む)、`mem_pipe` の m1 にアクセス全体の byte 範囲の load/store の照合 (最上位、一致した pass は DTLB も walk も使わない)。commit に `icnt_ok`/`icnt_pnd` (D.5 の合成)、`dm_req` の `icnt_dm`、icount の breakpoint の受付 `bp_take` (trap record)、cause 2 の入場 (address trigger と icount)、`o_trig_hit`、`o_icnt_cnt`/`o_icnt_take`、`CmPerf` の trig_*/icnt_*。`trap_unit` に `i_bp_take` と trigger の tval。`chk_debug` の (5) (bit 5)。`FrontPerf.trig`、`MemPipePerf.trig`。LR の record の paddr の既存の誤り (`LqSnap.lr`) を直した。決めたことは §D.6、§D.14、§D.15 の【MD 手順 6 で決定】【MD 手順 6 で確認】と U34、U35、U50 (閉じた)、検証計画 §9.1 と §9.3 の【MD 手順 6 で決定】【MD 手順 6 で確認】。tb: `dmi_asm.py` に trigger の CSR 名、GD に `dbg/dm_trig_exec`、`dbg/dm_trig_ldst`、`dbg/dm_icount`、`dbg/dm_trig_step`、`dbg/dm_trig_m` (W2、W4)、`test_chk_debug` に bit 5 の注入。rv64mi の breakpoint を `m2_csr.list` (lockstep) から `m2_csr_pf.list` (`rv64mip/breakpoint`、pass/fail) へ移した。ACT4: 回している 696 本 (`test/gates/m2_act.list`) に Sdtrig の suite は無く、trigger の CSR を触る ACT4 の生成器 (SsstrictS、Smstateen) はリストの外なので、存在表の変更で GA の対象は変わらない。結果: G0 902 passed、0 failed (GD 16 本を含む)。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で、すべて手順 5 と同一。W2 N=2 boot 19,380,793 cy pass。`veryl check` の警告は種類別の数が手順 5 と同じ。手順 7 (SBA) に引き継ぐもの: `dm_sba` (sbcs、sbaddress0/1、sbdata0/1、sbaccess 8-64、autoincrement、readonaddr、readondata、sbbusyerror、sberror 2/3/4)、mem_ctrl への接続形 (U33) と DRAM の書き込み側の recall と sharer の invalidate (§D.11、未検証)、非 DRAM の memory_bus の経路、`chk_dm` の SBA の未完了の項、`o_dm_obs` の SBA の事象、GD の `dm_sba` と `dm_sba_code` (SBA で命令を書き換え、resume の `fence.i` で実行する)。trigger について残るもの: S-mode の mode bit と Sv39 の下の VA の照合は GD で覆っていない (手順 10 の GG で見る)、U34 の gdbserver と synth での確認、U35 の spike との tval の突き合わせ、§D.15 の trigger の事象の GF の `dbg` 列への集計 (手順 10 まで)。
- 手順 7 (SBA): 新しい `dm_sba` (`src/peripheral/dm/`: sbcs (sbversion 1、sbasize 56、sbaccess 8-64、sbreadonaddr、sbreadondata、sbautoincrement、sbbusy、sbbusyerror、sberror)、sbaddress0/1、sbdata0/1、アクセスの開始と完了、`dm_pkg::SbaReq`/`SbaObs`)。`dm` に `o_active`。`mem_ctrl` に SBA 専用の slot (`SBA_S`、`i_sba_wr`/`o_sba_wok`/`i_w_sba`、`lk_sba`、`SLOT_W`)、`l2cache` に `i_w_nohart`。SoC は SBA の要求を PMA で decode し (DRAM と ROM の読みは slot、DRAM の書き込みは slot で line を保持してから write channel、IO は device のポート、それ以外は sberror 2)、memory_bus の出力を `bus_o_*` に改名して SBA の mux を通し、`AXI_ID_W` を `$clog2(2 × N_HARTS + 1)` にした。`o_dm_obs.sba`。決めたことは §D.11 と §D.15 の【MD 手順 7 で決定】。tb: `chk_dm` の bit 5 (SBA の未完了は高々 1)、`arch_soc_harness` と `boot_soc_harness` の AXI ID 幅と `MAX_RD` (SBA の slot の分)、`boot_soc_harness` に `DMI_EN`/`DMI_FILE` (N=2 で DMI の script を回す)、harness の SBA の数の印字。GD に `dbg/dm_sba` (全 size の読み書き、hart が dirty に持つ line の読みと書き込み (recall)、autoincrement、readonaddr、readondata、hole と DM の 2 領域と sbaddress1 の番地の sberror 2、alignment の 3、128 bit と予約値の 4、sberror/sbbusyerror の間に何も始まらないこと、busy 中のアクセスの sbbusyerror と W1C、CLINT の mtime、mtimecmp、msip、spin している hart の counter と flag) と `dbg/dm_sba_code` (halt 中に SBA で func を書き換えて ebreak を置き、resume の `fence.i` で新しい func を実行して ebreak で止まり、ebreak を戻して再開する) を W2 と W4 で足した。N=2 の directed `test_w{2,4}_sba_coh_2hart` (`test/debug/prog/sba_coh2.S`、`dmi/sba_coh2.dmi`、`tb/test_core_smp.veryl`): 2 つの L1 が共有する line への SBA の書き込みで両方が新しい値を見ること、他 hart が dirty に持つ line の SBA の読み (値が進む) と書き込み (他 hart が flag を見て抜ける)。検証計画 §9.1 の `dm_smp_sba_coh` (N=4) の中身を N=2 で先に入れたもので、GD4 の `dm_smp_sba_coh` は手順 8 でこれを N=4 に広げればよい。変異の確認: SBA の書き込みで書き手の hart の sharer を残すと `sba_coh_2hart` が timeout し、書き込みの recall を省くと `dm_sba` の dst の読み返しが古い値で fail する。結果: G0 908 passed、0 failed (GD 26 本、`test_axi_*` 8 本、`sba_coh_2hart` 2 本を含む)。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash で手順 6 と同一。新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で手順 6 と同一。W2 N=2 boot 19,380,793 cy pass。Verilator の W2 N=4 boot (FIXED) 24,989,451 cy pass (MM の値と同一)。`veryl check` の警告は種類別の数が手順 6 と同じ。手順 8 (SMP) に引き継ぐもの: hasel/hawindowsel/hawindow、haltsum0、halt group と resume group (dmcs2)、anynonexistent の集合での集計、GD4 (`dm_smp_select`、`dm_smp_group`、`dm_smp_sba_coh` は `sba_coh2` を N=4 に広げる、`dm_smp_stoptime`)。`boot_soc_harness` の `DMI_EN` がそのまま N=4 の土台になる。SBA について残るもの: ROM の SBA の読みは `MAP_ARCH` に ROM が無いので GD で覆っていない (DRAM と同じ slot の経路で `i_hrom` だけが違う)、UART と PLIC の SBA は覆っていない、SBA の要求中の SoC の reset (ndmreset) は手順 9、GF の `dbg` 列への SBA の事象の集計は手順 10 まで。
- 手順 8 (SMP): `dm` に hasel、hawindow (`N_HARTS` bit)、hawindowsel (0 だけ)、haltsum0、dmcs2 (grouptype、hart ごとの halt group と resume group、`$clog2(N_HARTS + 1)` bit)、選択の集合 `sel_m` での haltreq/resumereq と dmstatus の any*/all* の集計、halt group の伝播 (`ghreq_q`、core への haltreq は `haltreq_q | ghreq_q`)、resume group の RESUME。`dm_pkg::HartObs` と `o_dm_obs.hart`、`chk_dm` の bit 6-8。決めたことは §D.12 と §D.15 の【MD 手順 8 で決定】と検証計画 §9.1 の【MD 手順 8 で決定】。havereset、unavail、ackhavereset は手順 9 に送った (§D.12 の【MD 手順 8 で決定】)。tb: gate list の `harts=<n>` と `gen_core_tests.py` の `boot_soc_harness` の wrapper、`test/gates/md_dbg4.list` から生成した `tb/test_w{2,4}_dbg4.veryl` (GD4 の `dbg4/dm_smp_select`、`dm_smp_group`、`dm_smp_stoptime`、`dm_smp_sba_coh`、`--ignored`)、hart の program `prog/dm_smp.S` と `prog/sba_coh4.S`、`dbg/dmi_selftest` の MARK 5 (N = 1 の hasel、存在しない hartsel と mask の組、dmcs2 の WARL)、`boot_soc_harness` の command と group の事象の印字。GD4 は W2、W4 の 8 本がすべて pass (group の haltreq 3、resume 2)。変異の確認: dmcontrol の書き込みの選択から hawindow を外すと `dm_smp_select` が、halt group の伝播を消すと `dm_smp_group` が `chk_dm` bit 6 で、resume group を消すと同じく bit 8 で、mtime の停止を hart 0 の stoptime だけで決めると `dm_smp_stoptime` が、SBA の書き込みで hart 2 と 3 の L1 を invalidate しないと `dm_smp_sba_coh` が fail する (最後のものは N = 2 の `sba_coh_2hart` では見えない)。結果: G0 908 passed、0 failed。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で、すべて手順 7 と同一。W2 N=2 boot 19,380,793 cy pass。Verilator の W2 N=4 boot (FIXED) 24,989,451 cy pass (手順 7 と同一)。`veryl check` の警告は種類が手順 7 と同じで、数は missing_port だけが 136 増えた。増えた分はすべて `boot_soc_harness` の既存の `dut` の未接続ポート (`o_axi_*cache` など) で、`boot_soc_harness` を instantiate する GD4 の wrapper 8 本の分だけ同じ警告が繰り返されたものである (他のファイルの警告は行番号のずれを除いて同一)。観察: N = 4 では、resumereq から再開した hart が最初の命令を retire するまでに 300 サイクルを超えることがあった (N = 1 の同じ列では 300 サイクル以内に loop に入る)。GD4 の script は stop の前に 3000 サイクル待つ。性能の問題であり機能は正しいが、手順 10 の GG の timeout を決めるときの参考になる。手順 9 (reset) に引き継ぐもの: hart ごとの havereset (`sel_m` で ackhavereset から下ろし、anyhavereset/allhavereset は halted と同じ式)、unavail (reset 中の hart、anyunavail/allunavail)、hartreset と setresethaltreq/clrresethaltreq を `sel_m` の全 hart に効かせること、ndmreset。dmactive = 0 で消える状態の一覧に手順 8 の register (hasel、hawindow、grouptype、group、`ghreq_q`) が入っている。
- 手順 9 (reset): `dm` に dmcontrol の ndmreset (`ndm_q`、要求 `ndp_q`、platform の reset `nd_rst_q`)、hart ごとの hartreset (`hrl_q`、要求 `hrp_q`、core ドメインの reset `hr_rst_q`)、havereset (`haverst_q`、ackhavereset)、resethaltreq (`rhr_q`、set/clr、reset の後の haltreq `rhreq_q`)、dmstatus の anyunavail/allunavail、anyhavereset/allhavereset、hasresethaltreq、reset の hart の command の cmderr 4、`o_drain`/`o_ndmreset`/`o_hartreset`/`o_hart_rst` と `o_robs`。`mem_ctrl` に `i_drain` (新しい AR を止める) と `o_axi_idle`。SoC は `sys_rst` (DM のドメイン以外) と hart ごとの `core_rst` を作り、drain の間 write grant と SBA の write を止め、platform が reset の間 SBA の要求を隠す。core は `i_dc_rst` (dcache だけ)、`i_dm_hartreset`、`o_dm_quiet` を持ち、commit に `hr_q`/`hold_q`/`hr_take` と `o_dm_quiet` (dcache、`islot_arb`、D/I の `ptw` の新しい `o_idle` を読む)、`CmPerf.dm_hreset`。`dm_pkg::RstObs` と `o_dm_obs.rst`、`chk_dm` の bit 9-12。決めたことは §D.13 と §D.15 の【MD 手順 9 で決定】、U32、検証計画 §9.1 の【MD 手順 9 で決定】。tb: retire_mon の `i_restart` (reset で order が 0 に戻る)、harness の ndmreset と hartreset の回数の印字、`chk_dm` の幅 13、GD の `dbg/dm_reset` (W2、W4、`prog/dm_reset.S`) と GD4 の `dbg4/dm_smp_reset` (`prog/dm_smp_reset.S`)、dmstatus を完全一致で読む既存の 5 本の script (`selftest`、`halt_resume`、`dm_unit`、`dm_smp_select`、`dm_smp_group`) を hasresethaltreq と power-on の havereset に合わせて直した。変異の確認 (W2): ndmreset が AXI の idle を待たないと `dm_reset` が (`chk_dm` bit 9 と DRAM の値で)、reset で havereset を立てないと、resethaltreq の haltreq を出さないと、SBA の要求を reset の間隠さないと (CLINT の mtimecmp への書き込みが reset に食われる)、hartreset を quiet を待たずに下げると、hartreset の 1 サイクルのパルスを latch しないと (program が毎回 miss を出すので quiesce がパルスより長い)、それぞれ `dm_reset` が fail する。hartreset で dcache も reset すると `dm_reset` (2 回続けた hartreset の後の boots) と `dm_smp_reset` (共有の値と各 hart の line の和) の両方が、ackhavereset が mask を無視すると、unavail を集計しないと `dm_smp_reset` が fail する。結果: G0 910 passed、0 failed (GD 28 本を含む。この後 `dm_reset` の program と script を直し、W2 と W4 の `dm_reset` を再び走らせて pass)。GD4 は W2、W4 の 10 本がすべて pass。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で、手順 8 と同一。W2 N=2 boot 19,380,793 cy pass。Verilator の W2 N=4 boot (FIXED、build の dir を消してから `-O1 -j 2`) 24,989,451 cy pass (手順 8 と同一)。V14 の N=2 boot (SoC の reset の木を共有するので確認) は pass。`veryl check` の警告は、別々の新しい worktree で数えると種類別の数が手順 8 (HEAD) と同一 (missing_port 5,975、missing_reset_statement 70、mismatch_assignment 23、unused_variable 8、unassign_variable 4)。共有の木の cache では数がずれる (同じ木で missing_port 5,898 など) ので、比較は新しい worktree で行った。手順 10 に引き継ぐもの: Verilator のラッパと tb の JTAG DTM (remote_bitbang)、OpenOCD の構成、`gdbserver.py` の heliodor の target、GG、除外表 (U37)、GF の `dbg` 列 (`CmPerf.dm_hreset` と `o_dm_obs.rst` の事象を含む)、U34/U35 の spike との突き合わせ。reset について残るもの: GB4 相当の負荷と litmus 型の検査の下での hartreset (U32 の測るもの)、ROM、UART、PLIC への SBA の ndmreset をまたぐ動作、乱数遅延の AXI (GM) の下での drain、OpenOCD の `reset halt` (ndmreset と resethaltreq) と `reset run` は GG で確かめる。

- 手順 10 (Verilator と GG): tb に `gdb_soc_harness` (統合 SoC、`MAP_BOOT`、APB のポートを外に出す)、`sim/verilator/` に 1 本のラッパ `tb_soc_dm.sv` (`-GN_HARTS`、`-GW4`)、SV の JTAG DTM `jtag_dtm.sv` と DPI の remote_bitbang の server `rbb_dpi.c`。`test/debug/` に OpenOCD の構成 3 本 (`openocd/heliodor-1.cfg`、`heliodor-4.cfg`、`heliodor-4-hwthread.cfg`)、`gdbserver.py` の target 4 つ (`targets/heliodor/` の `w2_n1`、`w4_n1`、`w2_n4`、`w2_n4_smp`)、`run_gg.sh` と判定の `gg_compare.py`、除外表 `heliodor_excludes.yaml` (U37)、OpenOCD の Tcl を流す `run_ocd.sh` と reset の検査 `openocd/reset_check.tcl`、spike との突き合わせ `xcheck/` (U35)。GF: `dm_perf_acc` (`o_dm_obs` の発火を core 1 として印字)、`fire_check.py` と `fire_matrix.txt` の `dbg`/`gdb` 列、DMI の run の dump を script の END まで待つこと、`dm_resume_lat` (resume の遅れを印字)。GD に `dbg/dm_ebreak` と `dbg/dm_pmp_lock` (W2、W4) を足し、`dbg/halt_resume` の loop に IO load を足した。決めたことは §D.3、§D.6、§D.13、§D.15 の【MD 手順 10 で決定】【MD 手順 10 で確認】と U34、U35、U37、検証計画 §5.2、§9.1、§9.2 の【MD 手順 10 で決定】。
  - GG (検証計画 §9.2 の記録): w2_n1 は spike64 で pass する 63 本のうち pass 52 (DownloadTest は timeout を 600 秒にした 1 本の run で 2 時間 45 分)、除外 10 本、FAIL は InterruptTest。w4_n1 は pass 49、除外 13、FAIL は InterruptTest。w2_n4 は 7 本の抜粋で pass 6、除外 1、w2_n4_smp は 5 本の抜粋ですべて pass (spike64-2-hwthread で not_applicable の SmpSimultaneousRunHalt も pass)。全 122 回の run で checker は 0。InterruptTest の原因は付録 B の B43 (mip の読み値が pin 由来の MTIP を含まない) で、debug の経路ではないが spec と違うので除外しない。
  - reset: OpenOCD の `reset halt`/`reset run` と DMI からの hartreset、resethaltreq (§D.13 の【MD 手順 10 で確認】) が W2 N=1、W4 N=1、W2 N=4 で通った。
  - U35: spike と 23 ケースを比べ、違いは予約の無い SC の照合と、load/store/CBO の tval (spike は最初に一致した byte、heliodor はアクセスの VA) の 2 つ (§D.6 の【MD 手順 10 で確認】)。
  - resume の遅れ (手順 8 の観察): RESUME の flag が立ってから最初の Debug Mode の外の record まで、N=1 の GD で平均 206、最大 296 サイクル、N=4 の GD4 で 183 から 294 サイクルで、N=4 に固有の遅れは無い。内訳 (`dbg/halt_resume` の retire の列): ROM の待ちの loop が 1 周 約 80 サイクル (HALTED の IO store、flag の IO load 2 回、mprven を落として戻す dcsr の書き込みごとの直列化と uncached の再 fetch) で、RESUME を見つけるまでに 0 から 1 周、RESUMING の書き込みまで 約 120 サイクル、`fence.i` と dret までが 約 30 サイクル、dret の後に `fence.i` で空になった icache が DRAM から line を取るまでが 約 45 サイクル。どれも有界で、実機の JTAG の 1 回の DMI アクセス (数千 core サイクル) より短いので、問題ではない。縮めるなら ROM の loop で 1 回の flag の load から GO と RESUME の両方を見ることと、mprven の上げ下げを loop の外に出すこと (ROM の変更で、この手順では行っていない)。
  - 結果: G0 910 passed (dm_ebreak/dm_pmp_lock を足す前) と、足した 4 本 (W2/W4 の `dm_ebreak`、`dm_pmp_lock`) が pass。GD4 は W2、W4 の 10 本がすべて pass。DMI idle のビット一致 (検証計画 §9.3): W2 GL-B 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W4 GL-B 12,262,946 cy、同じ record 数と hash、新コアの bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201 で手順 9 と同一。W2 N=2 boot 19,380,793 cy pass (手順 9 と同一。コード同一の一時 worktree で回した)。Verilator の W2 N=4 boot (FIXED、build の dir を消してから `-O1 -j 2`) 24,989,451 cy pass。`veryl check` の警告 (別々の新しい worktree): HEAD (手順 9) は missing_port 5,975、missing_reset_statement 70、mismatch_assignment 23、unused_variable 8、unassign_variable 4、この手順は missing_port 6,043 (+68)、mismatch_assignment 25 (+2) で他は同じ。増えた分はどれも `gdb_soc_harness` が SoC を 1 つ instantiate したことによる: missing_port の 68 は `boot_soc_harness` の `dut` と同じく繋いでいない SoC の出力 (`o_axi_*lock/cache/prot/qos`、`o_dbg_*` など)、mismatch_assignment の 2 は SoC の instance ごとに出る既存の 2 行 (`heliodor_soc_smp.veryl` の 270 行と 1106 行) である。GF: `dbg` の 33 行 (GD と GD4 の W2/W4 のログ) と `gdb` の 20 行 (GG の 122 回のログ) がすべて 0 より大。
  - 残るもの (手順 10 の時点): InterruptTest (B43 を直すか、golden との差として扱うかの判断)、U35 の tval を spike に合わせるかの判断、U34 の照合器の synth、N=4 の GG の全 test (抜粋だけを回した)、出口条件の表の残り (下の「MD の出口条件の状況」)。

- B43 と U35 (手順 10 の後): 【MD で決定】B43 を新コアで直した。csr の mip と sip の読み値が CLINT と PLIC の pin (MSIP、MTIP、MEIP、SEIP) を含み、CSRRS/CSRRC の書き込み値は新しい `o_rmw_data` (mip.SEIP はソフトウェアの bit だけ) から `fu_sys` が作る (§C.9 の【MD で決定】)。golden との差は tracer の MASK:IRQ_PIN (検証計画付録 B の B43) で吸収し、TRACER_VER と golden の成果物は変えない (tracer の self-test の checkpoint は、その合成 record の mip の値に IRQ_PIN の bit を足して作り直した)。U35 はいまの振る舞いを【MD で決定】として記録した (§D.6、RTL の変更なし)。
  - GG: 直した build で InterruptTest は mip の検査を通り、壁時間に依存する後半 (20 秒で割込み 1000 回超) で落ちる (w2_n1 は 159 回、w4_n1 は 50 回)。InterruptTest を理由付きで除外表の `all` に載せ (U37)、`gg_compare.py` は w2_n1 (pass 52、除外 11) と w4_n1 (pass 49、除外 14) で FAIL 0 になった (検証計画 §9.2)。
  - 結果: G0 914 passed (W2/W4 の rv64mi/si を含む。tracer の self-test は checkpoint を作り直した後に単独で再実行)。ACT4 (W2) は pass 696/696、hash 690/690 (ACT4 の trap の処理は mip を読む)。GD4 は W2、W4 の 10 本が pass。W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy、record 10,417,776、hash 74d4b7982390260f、bench (W2) spmv 41,171/37,656、dhrystone 268,712/264,835、coremark 381,237/374,358、fpmm 1,044,664/1,517,201、W2 N=2 boot 19,380,793 cy pass で、すべて手順 10 と同一 (読み値だけの変更でタイミングは変わらない)。

#### MD の出口条件の状況 (B43 の修正の時点)

| 区分 | 条件 | 状況 |
|---|---|---|
| 機能 | G0 に GD | 済: GD は W2、W4 の 16 本ずつ (手順 2-10)。G0 914 本が pass (B43 の修正の時点) |
| 機能 | GD4 | 済: W2、W4 の 5 本ずつが pass |
| 機能 | GG: W2 の N=1 で、spike で通り除外表に無いものがすべて通る | 済: B43 を直し、mip の検査は通る。InterruptTest の残り (壁時間に依存) は理由付きで除外。52 本 pass、11 本は理由付きで除外、FAIL 0 |
| 機能 | GG: N=4 で SMP のテスト (hart の切替、halt group) | 済 (抜粋): w2_n4 の MulticoreRegTest、InstantHaltTest など 6 本と w2_n4_smp の 5 本 (MulticoreRtosSwitchActiveHartTest、StepThread2Test、SmpSimultaneousRunHalt を含む) が pass。halt group の伝播は GD4 の `dm_smp_group` と、OpenOCD の SMP 構成が使う group の haltreq (`hart.ghalt` が `gdb` 列で 0 より大) |
| 機能 | GG: W4 の N=1 | 済: 49 本 pass、14 本は理由付きで除外 (InterruptTest を含む)、FAIL 0 |
| 機能 | M4 の出口のゲート (G0、GA/GL-C、GL-B、GB1、GT4、GB2、GB4 の方針、GX、GV) | 済 (`2b34717c`、検証計画 §9.5): G0 914 passed、GA/GL-C は W2/W4 とも 696/696 と hash 690/690、GL-B は W2 14,570,718 と W4 12,262,946 (record と hash は golden と一致)、GB1 は W2/W4 の 5.15/6.6/7.1 が MD の直前の master (`9016b4c3`) とサイクル・record・hash まで一致、GT4 (W2 native) 5,029,779、GB4 (W2 native) 24,989,451、GV は W2 の 4 本と W4 の 4 本が PASSED (W2 は native と cycles 一致)。W4 の GB4 native は M4 の決定のとおり M6 へ繰延。GX の差と GS は下の行 |
| 機能 | GX (W2 対 W4、既定ログの同名 307 対) | 287 対が一致。違う 20 対は説明つき: 2 対は M3 から既知 (`probe_b13_csrrd`、`probe_b05_sc`)、5 対は SMP の timing 依存 (`smp_ad_2hart`、`smp_coh_2hart`、`smp_unc_2hart`、`sba_coh_2hart`、`litmus_2hart`)、13 対は `dbg_*` の GD (DMI script を cycle で駆動するので、構成ごとの timing の差で retire 数が 1-2 本動く)。debug の 13 対は 1 本ずつ追っていない (記録のみ) |
| idle 等価 | W2/W4 の GL-B と bench 4 本がビット一致 | 済 (手順 2-10 と B43 の修正のすべてで同一) |
| 構造 | 6 モジュールの cold-reader gate、knob 0 個 | 済: `dm_abs` と `dm` は指摘を直して通過 (`dm_abs`: dscratch0/1 への Access Register の書き込みが s0/s1 を壊していたので、`cmd_err` が dscratch0/1 の読み書きを cmderr 2 にする。`dm`: ヘッダ)。`trig_unit`、`dmi_apb`、`dm_mem`、`dm_sba` は pass (ヘッダの細部だけ直した)。knob 0 個 |
| 構造 | `chk_debug` と `chk_dm` がすべてのテストで 0 | 済: G0、GD4、GG の 122 回の run |
| 構造 | §D.15 の事象が GF で 0 より大 (`dbg`、`gdb`) | 済: `dbg` 33 行、`gdb` 20 行 |
| 構造 | GS の記録 | 済 (記録のみ、検証計画 §6.2 の MD の行): W2 の GL-B (lockstep) を `VERYL_AOT_C_ASYNC=0`、1 コア固定で master と対にして走らせた。whole-comb と event の fallback は MD も master も 0。sim 時間は master 2,338 s (6.2k cy/s) に対し MD 4,664 s (3.1k cy/s) で約 2.0 倍遅い (コアを入れ替えた再測定でも同じ)。MD の追加 (debug の状態と DM) が settle を重くした。cycles は同一で、速度は極端に悪化していない (feedback の方針どおり最適化はしない) が、M6 までの課題として記録する |
| V14 | 梯子 1-5 が緑、dhrystone/coremark がビット一致 | 済: 既定 (G0) 914 passed、litmus4 0x3b0d30、N=2 boot 0x0fa8ca0、N=4 boot 0x1803760、hvlinux 0x1549380 が pass。litmus4、N=2、hvlinux は master と同一で、V14 の dhrystone 235,804 (instret 264,834) と coremark 394,546 (374,357) も master と同一。新コアの bench 8 本 (W2/W4) も master とビット一致 (idle 等価の行)。V14 の N=4 boot は master を走らせていない (CLAUDE.md の 25.2M と一致) |
| veryl | binary を `c66bf8ab` に切替えた後の再確認 | 済 (検証計画 §9.5): G0 914 passed、GD4 10/10、GL-B (W2/W4)、bench 8 本、V14 の N=2 boot・dhrystone・coremark、Verilator の W2 N=1 がすべて記録と同一。W2 N=2 boot 19,380,793 cy pass (延期していた出口のゲート)。sim は GL-B (W2) で約 9 倍速い |
### M5: H と V

目標: H 拡張 (二段翻訳) と VU を新コアに統合し、hvlinux と vector テスト群を通す。

【M5 の出口条件の判定】(2026-11-06) 充足。2026-11-06 にユーザが M5 の完了を承認した。結果は下の進捗と検証計画 §9.6。G0 1032 passed、GH (W2 18,622,469 / W4 16,172,701)、GB1 の 7.1v、GB4 (W2、Verilator 24,989,451)、GX、GV、GD4、GG が pass し、V14 の梯子と dhrystone/coremark はビット一致した。H の決定 5 件 (tinst の `implicit`、V=1 の TLB の同居、guest の Svadu、U39、GEILEN = 0) と N=2 の vector ゲートを足さないことはユーザが承認した。旧コアの hvlinux は hv のファームウェアの spec 違反を直したので 20,380,000 cy が新しい基準である。未実装の ISA は MI で扱う。

作業の順序:

1. VU の作業 (§V.11 の順): `MEM_PIPE=0` の arm の再検証、VU 関係の推定バグの golden 上の directed test (U17 の VU 分)、`v14_vector_unit` の凍結と VM1-VM4、`vu_adapter`/`vu_mem_adapter`/`sb.i_vu_push`/mem_pipe 0 の VU client、`busy_table` の `prf_done` (VU の scalar オペランドが最初の消費者、§5.7)、VU 専用の PRF 読出ポート (int 2、fp 1)、commit の VEC 規則と csr への追加。
2. H 拡張: `tlb`/`ptw` の V=1 と二段 walk (§M.12)、`trap_unit` の VS への委譲・htval/mtval2・GVA・tinst (§C.0 の M5 列)、decode の M5 行 (§C.8)、guest 外部割込み。デバッグとの相互作用 (§D.16 の M5 行): 入場で dcsr.v と dcsr.prv に V と特権を保存し dret で戻す、dcsr.ebreakvs/ebreakvu、mcontrol6 の vs/vu、HLV/HSV の照合、Debug Mode での MPRV と MPV (mprven)、VU の要素アクセスの trigger (U39)。
3. G13 の一覧を directed test で確かめ直し、README の「complete RVA23」の記述を直す (§V.9、U16)。

実装する範囲: §C.0、§M.1、§V.11 の各 M5 列と §L.18 の M5 列 (VU の接続、HLV/HSV)。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2, W4) | G0 に H 17 本、V 20 本、test_vmspre を追加。GH (hvlinux)。GB1 に 7.1v。GB4 (memory pipe と `sb` を変えるので必須、§V.11)。GX に H/V。GV に hvlinux。`chk_vu` がすべてのテストで 0。GD に debug と H/V の directed (VS/VU からの入場と dret、vs/vu の trigger、vector の watchpoint) を追加し、GG を再び通す (検証計画 §9.4)。 |
| 構造 | VU の上限を修正するか宣言する。§3.4 の VU 由来の行を消し、残す上限は §V.10 に移す。 |

M5 で決める事項: U30 (VU の IO アクセス)、U39 (VU の要素アクセスの trigger)。各章が M5 に送った事項: tinst のための `ExcRec.implicit` (§5.8、§C.3)、`fpu_wrap` の二重を解消するか (§X.8)、vset/vstart の csr への渡し方 (§C.5)、N=2 の vector ゲートを足すか (§V.11)。U16 (ISA の目標) は M5 の後にユーザが判断する。

進捗:

- 手順 2 (H 拡張) 【M5 手順 2 で実装】: `xlate_pkg` に guest の文脈 (`XlateCtx` の V/vsatp/hgatp/vsstatus/hstatus.SPVP の field、op ごとの regime を解く `xeff`、段ごとの `stage_perm` と合成エントリの `perm_x`、`noncanon`/`gpa_big`、HFENCE の `inv_hit`) を足し、`tlb` は `{virt, vmid, s1_on}` と G-stage の権限 bit を持つ同居のエントリにした。`ptw` は 1 つの cursor で VS-stage と Sv39x4 の G-stage を歩き (状態 RES、G-stage の walk の目的 `w_fin_q`)、G-stage の A/D を owned RMW で立てる。`mem_pipe` と `ifu` は op の regime (V=1、HLV/HSV) で翻訳し、PMP は実効特権で検査する。`decode` は §C.8 の M5 行 (cause 22) と HLV/HSV (`MemOp.hlv/hlvx`、offset 0)、HINVAL、HFENCE の種類 (`opclass_pkg::sys_inv_kind`) を、`fu_sys` は VMID を、`trap_unit` は VS への委譲、htval/mtval2、GVA、htinst/mtinst を、csr は H_EN = 1 (misa の H)、hstatus/hideleg/hedeleg/henvcfg/hgatp/vsatp の WARL、V=1 の FS/VS の vsstatus への dirty、VSINH/VUINH、`o_data_virt`、dcsr の v/ebreakvs/ebreakvu を持つ。`trig_unit` は vs/vu と HLV/HSV の regime を、`commit` は vector の要素の trigger による Debug Mode の入場で vstart を書く。決めたこと: tinst の `ExcRec.implicit` (§C.3)、TLB の同居と guest の Svadu (§M.12)、GEILEN = 0 (§S.5)、U39。テスト: G0 に `m5_h.list` (H 17 本、W2/W4)、`m5_hprobe.list` (付録 B の B11、B23、B25、B40 の probe と `h_gad`)、GD に `m5_dbgh.list` (`dbgh/dm_h`)、GH に `test_w2_hvlinux`/`test_w4_hvlinux`。旧コアの H の directed 11 本と hypervisor (`test/hv`) は旧コアの逸脱に依存していたところを直した (検証計画 §7.3)。新コアの directed のうち misa の H を「無い」と確かめていた `test/priv` と、H を unserved としていた `test_decode` の 1 vector (VS の HLV.W を cause 22 に)、HFENCE の種類と VMID を知らなかった `test_sched` の reference を直した。結果: G0 は 1002 passed、4 failed (上の 3 本の修正前の `test_w{2,4}_privd_priv`、`test_sched`、`test_decode`)、85 ignored で、修正後にその 4 本が pass (合わせて 1006 passed、0 failed)。GL-B (W2) は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で M5 手順 1 と同一 (V=0 の挙動は変わらない)。GH は W2 18,622,469 cy (instret 11,394,753)、W4 16,172,701 cy (instret 11,382,596) で pass (旧コアは 22.32M)。
- 手順 3 (G 一覧の確認と README) 【M5 手順 3 で実装】: `m5_vprobe.list` に V の directed を 11 本足した (W2/W4、pass/fail): `v_vs_off` (G2)、`v_vs_virt` (G3)、`v_vs_dirty` (G4)、`v_vill` (G5)、`v_vstart` (G6)、`v_vld_mask` (G8)、`v_vmisalign` (G9)、`v_vpmp` と `v_vgpf` (G10)、`v_vpm` (G11)、`v_opv_sweep` (G12 と G13: OP-V の全 funct6、unary 群の sub-op、load/store の各形の 624 行を 1 つずつ実行し、実装済みは trap しないこと、予約と未実装は illegal で trap することを見る)。見つかって直したもの: (1) funct6 以外の field が予約されている vector の encoding 17 種を trap せずに実行していた (`decode` の `vec_rsv`)、(2) vector CSR への CSR 書込が VS を Dirty にしていなかった (`effect.vs_dirty`)、(3) 途中の要素で trap した load が、そのレジスタで読み終えた要素を書いていなかった (`vector_unit` の `mem_trim_wr`)。宣言した上限: G7 (vstart を無視した再開) と segment の fault 時の vstart (§V.10)。G13 の一覧は過不足なく確定した (§V.9)。README の「complete RVA23」は、V の未実装 encoding と Zvbb/Zvfhmin/Zvkt を明記する記述に直した。二段翻訳の乱数テスト `tb/test_ptw2.veryl` (`test_ptw2`、`test_tlb_h_unit`) を現在の `ptw` に移植した (memory port は `test_ptw` と同じ STORE_EXCL と coherence の退出、VS-stage は Svade、requester は key の無い VA を送らない、fence には full kill が続く)。これが `ptw` のバグを 1 つ見つけた: V = 0 の walk が A=0 の leaf で、権限の無い access のためにも A を立てに行き、PTE のページが書込不可だと page fault ではなく access fault を返していた。A を立てるのは許された access だけにした (`leaf_bad`)。結果: G0 は 1030 passed (手順 2 の 1006 + vprobe 22 + `test_ptw2`、`test_tlb_h_unit`)、0 failed、85 ignored。7.1+V の N=1 boot (W2) は 20,778,460 cy、hash 4716d470177c4bdf で手順 1 と同一。
- M5 の末の構造ゲート (2026-11-06): cold-reader gate: M5 で新しく入れた `vu_adapter`、`vu_mem_adapter`、`chk_vu` を、ヘッダと §V だけを手がかりに読んだ。3 本とも通過し、ヘッダの細部を直した (`2924c8ac`): `vu_adapter` は部分 kill を無視してよい理由 (token を持つ head の op は最古で、部分 kill に選ばれない)、`o_done.side` の `vrf_wcnt`/`vrf_hash` が retire record のためだけの観測であること、`WAKE_LEAD` の古くなる数値と計画の記号への参照を消した。`vu_mem_adapter` は `MEM_PIPE = 0` の意味 (要素ごとに 1 回の handshake)、古い verdict が来ない理由 (要素を落とす kill は pipe の pass も落とし、chk bit 1 が見張る)、IO 要素の fault の cause (load 5、store 7) と理由。`chk_vu` は bit 0 の理由を計画の記号でなく文で書いた。`vector_unit` は再利用モジュール、`v14_vector_unit` は旧コアの凍結コピーで、第 0 部 §2.1 P5 によりゲートの対象外 (`vector_unit` のヘッダには、新コアが使わない CDB の wakeup の説明が残っている)。knob は 0 個。GF: VU の 15 行 (手順 1) と、H の 14 行を `fire_matrix.txt` に足した (`62ea1364`)。H の事象は新しく足した `TrapPerf` (`trap_unit` の `o_perf`、`CorePerf.tr`: VS に入る同期 trap `vs`、V = 1 から HS か M に入る同期 trap `virt_hs`、VS に入る割込みの `irq_vss`/`irq_vst`/`irq_vse`、VS レベルの割込みを HS か M が取る `irq_vhs`)、`MemPipePerf.hlv` (m1 の HLV/HLVX/HSV の pass)、`CmPerf.dm_virt` (V = 1 からの Debug Mode の入場) と、手順 2 からある `ptw_d`/`ptw_i` の `two`、`g_rd`、`gfault` である。hvip で注入した VS の外部割込みと timer 割込みを VS で受ける経路はどのテストも通っていなかったので、directed `hprobe/h_hvip` (`test/directed/h_hvip.S`、W2/W4) を足した。結果は検証計画 §5.2 の【M5 の末で記録】で、新しい 29 行はすべて 0 より大。GS: 検証計画 §6.2 の M5 の行。同じ veryl で MD の完了 (`950e991f`) と対にすると、W2 の GL-B の sim 時間は約 3.6 % 長く、whole-comb と event の fallback は 0 である。perf の配線だけの変更なので、W2 の GL-B は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f、W2/W4 の hvlinux は 18,622,469 / 16,172,701 cy で、どれも前と同一。G0 は 1032 passed (1030 + `h_hvip` の 2 本)、0 failed、85 ignored。`veryl check` の警告は種類別の数が `594a2354` と同じ。

### MI: ISA の補完

【MI の出口条件の判定】(2026-11-08) 充足。2026-11-08 にユーザが MI の完了を承認した。以下は判定の候補として書いた記録と、その後の追記である。機能と構造の出口条件は cold-reader gate を除いて満たした。結果は下の「MI の出口条件の状況」と検証計画 §9.8。G0 1,064 passed、GA W2 3,744 / W4 3,743 (3,749 本中、GL-C 720/720、残りの fail は理由付き)、`v_opv_sweep` の未実装 0 行、RVA23.1 の directed、GB1 7.1v、GH、GB4 (W2、Verilator)、GX、GV、GD/GD4、GG、GF (MI の 9 行)、GS が通り、V14 の dhrystone/coremark はビット一致した。出口のゲートの途中で、GA の「未解決の不具合」としていた VS の timer 割込みの 6 本の真因 (VSTIP が hvip.VSTIP を OR していない、vsie が委譲された hie の別名でない) を直した。残り: cold-reader gate (ユーザが別に行う)。判断が要るもの: SdtrigSm `mcontrol6_napot_allones` を直すか残すか、GF の MI より前の行 `dc.nf_busy` の扱い、README の書き方 (下の進捗の末)。繰り延べの候補: W4 の GB4 (M4 の決定どおり M6)、`nf_busy` の directed または削除 (M6 の前)。【追記】(2026-11-08) cold-reader gate を `1d03436f` で済ませた (`vu_grp_chk` の外部参照の除去、`vector_unit` のヘッダの書き直し、`heliodor_core`、`fu_sys`)。3 つの判断はユーザが推奨案を承認した: (1) テストが引く Sdtrig の規則 (norm:Sdtrig_mcontrol6_match_napot_mask) に従い、match が NAPOT で tdata2 の bit 62:0 が all ones の書き込みは bit 62 を 0 にした (`1973140f`)。SdtrigSm は W2 61/61、W4 60/61 (残りは既知の `tselect_trigs`)。GA は W2 3,745、W4 3,744。(2) `dc.nf_busy` を発火させる directed `test_axi_dc_nf_busy` を足した (`d34f8c4d`)。slot を保持するのは io_unit が NC/IO の DRAM アクセスの前に出す CMO だけで、dirty な line の clean が AXI の write buffer の満杯で grant を待つときに後続の要求が slot に当たる。G0 は 1,065 passed、0 failed、GF の `dc.nf_busy` は 2。(3) README の書き方はそのまま。

【決定】(2026-11-05、ユーザ) M5 の後に、M5 で illegal にした未実装分を実装するマイルストーンを置く (U16)。

目標: 新コアで RVA23 (RVA23U64 と RVA23S64) の必須をすべて満たし、RVA23.1 の optional のうち 4 つを足す。ACT4 を最新に上げて機械的に確かめる。

M6 との順序: 【決定】(2026-11-06、ユーザ) MI を M6 の前に置く。理由: M6 を既定コアの切替と旧コアの削除だけに保てる (§2.5)。README と book を ISA の揃った状態で一度だけ書ける。MI は新コアだけを変え、V14 には触れないので、M6 の前に置いても V14 の梯子の負担は増えない。

範囲 (2026-11-06 の調査で確定。【決定】の行はユーザの判断):

| 群 | 内容 | 規模の見込み |
|---|---|---|
| ACT4 | 【決定】(ユーザ) act4 の tip を commit で pin する (H と Sh*、Sscofpmf、Sstc、Ssnpm、Zicc* のテストが入る)。suite の名前がほぼ全部変わり、Sail は 0.16 に上がる。config (`heliodor.yaml`、`sail.json`、`rvmodel_macros.h`、`link.ld`) を作り直し、`Za128rs` の宣言を `Za64rs` に直す | M |
| RVA23 の必須の不足 | Ssstateen と Smstateen (mstateen0-3、sstateen0-3、hstateen0-3。SE0 と ENVCFG とこのマイルストーンで足す拡張の bit を実装し、残りは 0 固定) | S〜M |
| 小さな修正 | misa の B、hcounteren の上位 32 bit、vstvec の WARL、Zawrs の WRS.NTO の TW=1 での trap (reservation が有効なときだけ)、`heliodor_core` の古いヘッダ | XS 各 |
| RVA23.1 | 【決定】(ユーザ) Svrsw60t59b、Ssqosid、Ssdbltrp、Ssccfg (Smcdeleg と Sscsrind/Smcsrind を含む)。Ssctr は入れない (L、Sail にも ACT にも無い) | XS、S、S〜M、M |
| V | G14 (VU の変換を `fp_cvt` へ移し、frm の無視と rod の近似も直す)、SEW=16 の整数と FP の幅変換 (基本 V、G13 の一覧から漏れていた)、Zvfhmin、G13 の整数 6 群 (vmv.s.x、vmv<nr>r.v、vmacc 系、vwmacc 系、vadc/vsbc/vmadc/vmsbc、vzext/vsext)、Zvbb (Zvkb を含む)、strided/indexed/ff の segment と EMUL>1 の segment、Zvkt の監査と宣言 | VU と decoder で +800〜1200 行 |

作業の順序:

1. ACT4 を上げ、今通っている suite がすべて通り続けることを確かめる。新しく入った suite の fail は、既存の不具合か MI の範囲かに振り分けて記録する。V の suite は pass/fail だけで判定する (golden の V は G 系の誤りを持つので lockstep から外す)。
2. Ssstateen/Smstateen と小さな修正。
3. RVA23.1: Svrsw60t59b、Ssqosid、Sscsrind/Smcsrind、Ssccfg/Smcdeleg、Ssdbltrp の順。ACT のテストが無いものは directed を自作し、Sail がモデルを持つもの (Ssdbltrp、Sscsrind、Ssqosid、Svrsw60t59b) は Sail と比べる。
4. V: G14、SEW=16 の変換、Zvfhmin、G13 の整数群、Zvbb、segment の順。最後の segment が最も危ない (vstart の扱いと `vu_mem_adapter` の例外が絡む)。Zvkt は VU の該当命令に値で決まる早期終了が無いことを確かめて宣言する。
5. README の ISA の記述を直す (「most of RVA23」を外せるかは出口で判断する)。

出口条件:

| 区分 | 条件 |
|---|---|
| 機能 (W2, W4) | G0。GA: ACT4 tip の該当 suite (V、Zvbb、Zvfhmin、H と Sh*、stateen、Zawrs を含む) がすべて pass、または fail を理由付きで宣言する。`v_opv_sweep` で、未実装として illegal にする encoding が 0 行になる (予約の encoding は illegal のまま)。RVA23.1 の各拡張の directed。GB1 7.1v、GH、GB4 (segment で VU のメモリ経路を変えるので必須)、GX、GV。 |
| 構造 | GS、GF (新しい機構の行)、新しいモジュールの cold-reader gate。V14 は触れないので、V14 の dhrystone/coremark のビット一致だけを確かめる。 |

MI の進捗:

- 手順 1 (ACT4 の更新) 【MI 手順 1 で実装】: act4 を `8b9ddedcd44a2721dd9153efb4c64fc812090148` (2026-11-05) で pin し、Sail を 0.16、uv を 0.13.6 (framework の `.mise.toml` の版) に上げた (`toolchain/versions.env`。framework は Python 3.15 を uv で `toolchain/.uv-python` に入れ、UDB の gem は solver を `toolchain/.cache` に落とす)。config は framework の `sail-RVA23S64` から作り直した: `heliodor.yaml` は新コアが実装するものだけを宣言する (V と Zve*/Zvl128b、H と Sh* 6 つ (Sha は Ssstateen を含むので宣言しない)、S/Sm 1.13、Zabha/Zacas/Zawrs、Za64rs (UDB が Za128rs を同時に要求する)、Zic64b と Zicc*、Zkt、Sscofpmf、Sstc、Ssnpm/Smnpm/Smmpm/Supm、Svadu、Sdtrig。B、Zvbb/Zvkb、Zvfhmin、Zvkt、Ssstateen/Smstateen は MI の後の手順で宣言する)。パラメータ: GEILEN 0、tinst は常に 0、PLIC の source が tb の pin なので `MEI_INTR_IMPL` は false、vector の misaligned は例外、mcountinhibit は 0 を読む、LR/SC の reservation は正確な番地。`sail.json` は RAM 4 MiB、Sdtrig は `Use_tcontrol` で trigger 2 個 (W2)、HPM の event 5 (memory port) を `EV_FENCE` に割り当てる。ACT が要求する simple interrupt generator は heliodor の hole (0x0D00_0000) に置く。`link.ld` は framework のものに `.tohost` を 0x80001000 に固定する。suite 名はほぼすべて変わった (ZfaF/ZfaD → Zfa、ZcbM など → Zcb、Misalign* → Zicclsm、PMP* → PMP、ExceptionsSv* → Exceptions と Sv)。vector の特権の suite (ExceptionsV*、MisalignV) は framework の別の生成器 (`make vector-tests`) が作るので `test/act/Makefile` で回す。tip の framework の `elfs` は最初の失敗で止まるので `act --keep-going` を直接呼ぶ。選ばれる 3,642 本のうち SdtrigS/SdtrigU の `mcontrol6_match_napot` 2 本は 4.3 MiB で 4 MiB の harness DRAM に入らず link しない (harness の DRAM を広げるかは未決)。ゲートリストは `test/gates/mi_act.list` (3,640 本、`gen_suite.py --list` が生成) に替え、`m2_act.list` を消した。`run_act.py` は suite 単位で 400 本以下の batch に分けて走らせる (1 つの `veryl test` は走らせたテストを 1 本あたり約 90 MB 抱え続け、3,640 本を 1 回で走らせると box のメモリを使い切った)。budget は全テスト 2M サイクル (要素直列の vdiv/vred と H の FP の文脈切替で最大 1.6M)。
- 手順 1 の結果: GA は W2、W4 とも 2,421/3,640。旧 pin の suite に対応するテストは W2 と W4 ですべて pass する。58 suite (956 本) が両構成で全 pass。fail の内訳 (suite ごとの表は `test/act/README.md`): MI で実装するもの (G13 の Vx 145 本、segment の Vls 850 本、SEW 16 の変換と G14 の Vf 8 本、hcounteren の上位 32 bit と vstvec の WARL、Zawrs の WRS が戻らない 2 本)、宣言済みの上限 G7 (vstart≠0 の算術を要素 0 からやり直す。ExceptionsV* 43 本)、未解決の新コアの不具合 (EEW が SEW と違う strided/indexed の非 segment アクセス 84 本、VS の timer 割込み `trigger_vsti_sstc` 4 本、Sstc の `vstip` 2 本、SdtrigSm の `vector_mask` と `napot_allones`、CLINT の mtime が書けない 1 本)、決定が要るもの (下)、構成と tb (W4 の trigger 4 個と ELF の 2 個の差、Zkt の W2 の 1 サイクルのゆらぎ 2 本)。
- 手順 1 で直した新コアの不具合 (CSR と VU の局所修正、directed は `test/gates/mi_probe.list` の `mi_csr_warl`、`mi_vshift_vi`、`mi_vperm_frac`、W2/W4): mstatus/sstatus/vsstatus の書き込みを実装したフィールドだけにした (XS と未実装拡張のフィールドは 0)。mie は実装した割込みだけを書き、hie と hip を mie と mip の VS の bit の view にした (mip.VSSIP は hvip.VSSIP の alias)。medeleg と mseccfg は実装した bit だけを書く。vsepc の bit 0 は 0。vstart は 7 bit。menvcfg の STCE/PBMTE が 0 の間 henvcfg のそれは 0 を読む。vsie は LCOFIE を持たない。M の scountovf は mcounteren を見ない。vstimecmp も M 未満では mcounteren.TM と menvcfg.STCE を要る (`decode`)。MXR が効いている間 pointer masking を外す (`xlate_ctx`)。VU の .vi のシフトは imm5 を uimm5 として使う (SEW 64 で 6 bit のシフト量に符号が入っていた)。VU の vrgather と vslidedown の範囲を分数 LMUL の VLMAX で切る。確認: G0 は 1038 passed、0 failed (W2/W4 の `mi_probe` 6 本を含む)。W2 の GL-B は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で M5 と同一。GH (W2) は 18,622,469 cy で pass (M5 と同じ)。
- 手順 1 で決定が要るもの: (1) Sdtrig の breakpoint の再入: 新コアは tcontrol (mte/mpte) を持つが medeleg[3] を書ける。UDB と Sail は `Use_tcontrol` を medeleg[3] = 0 固定と組にしているので、breakpoint を S に委譲する ACT のテスト (Exceptions 11 本、S/U 4 本、SdtrigS/U 48 本、Sm 2 本) が Sail と食い違う。medeleg[3] を 0 に固定すると riscv-tests の rv64si sbreak (G0 の lockstep) と Linux の S への breakpoint の委譲が変わる。(2) H の下の Svadu: M5 で VS-stage を Svade に決めた (henvcfg.ADUE は 0) ので、Svadu を宣言すると Svadu_H の 2 本が fail する。(3) harness の DRAM を 4 MiB から広げて napot の 2 本を入れるか。
- 【決定】(2026-11-06、ユーザ) (1) breakpoint の再入の防止を `Use_interrupt_enables` に替える: trigger は M では mstatus.MIE、S (HS) では sstatus.SIE、VS では vsstatus.SIE が 0 の間は発火しない。medeleg[3] は書けるまま残す。理由: tcontrol が守るのは M への trap だけで、S と VS に委譲した breakpoint を守れない。Sail が `Use_tcontrol` を medeleg[3] = 0 と組にするのはそのためで、xIE による方式なら委譲と両立し、Linux の委譲と rv64si sbreak も変わらない。手順 2 で `trig_unit` と `sail.json` を変える。(2) henvcfg.ADUE を書けるようにし、VS-stage でも A/D をハードウェアで更新する (M5 の VS-stage Svade の決定を改める)。手順 2 で実装する。(3) harness の DRAM は 4 MiB のまま残し、napot の 2 本は理由を付けて除外する。理由: 広げると全 arch テストの MAP_ARCH が変わる。(4) vstart≠0 の vector の算術は illegal-instruction にする (仕様が許す)。G7 の上限は「やり直し」から「trap」に変わる。V の手順で実装する。
- GL-C: 旧 pin の final (`test/golden/act/*.final`) は suite 名と中身が変わったので消した (同じ名前の `act_i` でも別のテストになっている)。golden が走れないテスト (V、H と Sh*、Sdtrig、Sm/S/U/Exceptions/Interrupts/Sv* の中の H と V のテスト) は `mi_act.list` で `lockstep=0` にした (`gen_suite.py` の `GOLDEN_OFF_*`)。残る 1,004 本の final は golden の worktree で `test/golden/run_golden.py test/gates/mi_act.list` を走らせて作る (この手順の worktree の外なので未実施)。それまでは GA を `run_act.py --pass-fail` で判定する。
- 手順 2 (Ssstateen/Smstateen、小さな修正、決定 (1)-(3)) 【MI 手順 2 で実装】: (a) Smstateen/Ssstateen: mstateen0 は SE0 と ENVCFG、mstateen1-3 は SE を持ち、hstateen0-3 は同じ bit を持って mstateen との AND を読む (mstateen が 0 の bit は書けない)。sstateen0-3 と、それ以外の bit (CONTEXT、JVT、AIA、IMSIC、CSRIND、SRMCFG、FCSR、C) は持つ状態が無いので 0 固定 (CSRIND と SRMCFG は手順 3 の拡張で足す)。decode は M 未満の hstateenN/sstateenN を mstateenN.SE で、senvcfg/henvcfg を mstateen0.ENVCFG で不正命令にし、V=1 で mstateen の bit が 1 で hstateen の bit が 0 なら仮想命令にする (§C.8 の stateen の行、Sail の `stateen_allows_CSR_access` と同じ)。mstateen0 の reset 値は 0 なので、S が senvcfg/henvcfg を触る firmware は mstateen0 を立てる必要がある: hypervisor の firmware (`test/hv/hvfw.S`、mstateen0 と hstateen0 の SE0/ENVCFG) と Linux の firmware の RVA23 版 (`test/linux/fw/linux_boot_fw.S` の `RVA23_MENVCFG`、7.1 と 7.1v の hex を同じ定義 (DTB 0x80300000、hart_lottery は既存の hex から読んだ値) で作り直した。変更前の source が既存の hex と末尾の詰め物以外一致することを確かめた) を直した。5.15 と 6.6 は senvcfg を触らないので firmware は変えない (GL-B の image の固定も変わらない)。`heliodor.yaml` に Smstateen、Ssstateen と Sha を宣言した。(b) 小さな修正: misa に B (Zba/Zbb/Zbs は ACT で全 pass)、hcounteren は 32 bit、vstvec (VS の stvec の alias を含む) は stvec と同じく予約の mode の書き込みを無視、hedeleg に bit 18/19 (medeleg と同じく委譲できる)、`heliodor_core` のヘッダ (H、V、Sdtrig、stateen を持つことを書く)。Zawrs: M 未満で mstatus.TW = 1 か、V=1 で hstatus.VTW = 1 の WRS.NTO を SYS の op にし、`fu_sys` が oldest で LR の reservation (`atomic_unit.o_rsv`) が有効なら即座に待ちを打ち切って不正命令 (TW) か仮想命令 (VTW) を `WbPacket.exc` で返す (rob の例外の源に SYS の port を足した)。reservation が無ければ NOP。ACT で WRS が戻らなかった 2 本はこの trap で終わる。(c) 決定 (1): §D.6 の【MI 手順 2 で改訂】のとおり、trigger の再入防止を `Use_interrupt_enables` に替えて tcontrol を削除した (`sail.json` の `breakpoint_reentrancy`、`heliodor.yaml` の `TCONTROL_IMPLEMENTED: false` と MEDELEG_DELEGATABLE の bit 3)。GD の `dbg/dm_trig_m` は tcontrol の代わりに mstatus.MIE で再入の規則を確かめるように直し、GG の target の misa を B を含む値にした。(d) 決定 (2): §M.12 の【MI 手順 2 で改訂】のとおり henvcfg.ADUE と VS-stage の A/D 更新 (暗黙の書き込みの G-stage の検査と D、tinst `0x3020`)。directed `miprobe/mi_vs_adue` (W2、W4)、`test_ptw2` の参照の拡張。(e) 決定 (3): napot の 2 本は `gen_suite.py` の `EXCLUDED` に理由付きで載せ、`mi_act.list` に `# excluded:` 行として残す。
- 手順 2 の GL-C: golden の worktree (`.golden`、branch `golden/b0f4668-obs`) で run_golden の生成物 (`tb/golden_runs_act_*.veryl`) を作り直して commit し (`4db557ab`)、ACT の hex を golden の worktree に写して 1,004 本の候補を走らせた。golden は 729 本を受理し、275 本は golden 自身が self-check に失敗する (旧コアの逸脱: mstatus/sstatus の書き込み、PMP と割込みの cause、pointer masking、FCVT の端、Sv の trap の status 語、Zkt の 2 回の計時の 1 サイクルの差、Zawrs の WRS.NTO の timeout の loop が終わらない) ので `test/act/golden_off.list` で `lockstep=0` にした。受理した 729 本のうち 9 本は retire の流れにコア間で違う時刻や counter の値を持つ (Zkt、InterruptsS、Sstc、Sscofpmf の 2 本) ので、`gen_suite.py` の `SUITE_OPTS`/`TEST_OPTS` で `lockstep=0` にした。残る 720 本の final を `test/golden/act/*.final` に置き、GA を lockstep (`--pass-fail` なし) に戻した。
- 手順 2 の結果 (ACT は全 3,650 本: 非 V の 1,358 本を lockstep で、V の 2,292 本を pass/fail で): GA は W2 2,505/3,650、W4 2,504/3,650 (手順 1 は両方 2,421/3,640)。GL-C は W2、W4 とも 720/720。suite ごとの変化 (W2 / W4): Exceptions 16 → 27/27、S と U 15 → 17/17、Sm 44 → 49/50、H 42 → 45/45、Shcounterenw 0 → 1/1、SdtrigS 29/28 → 53/52 (54)、SdtrigU 19 → 41 (42)、Svadu 4 → 6/6、Zawrs 1 → 3/3、新しい Smstateen 5/5 と Ssstateen 5/5。V の suite は手順 1 と同じ数 (1,160/2,292)。残る fail: G13 の vmv.s.x を使う SdtrigS/U/Sm の `vector_mask` 3 本 (V の手順で解消)、既知の新コアの不具合 (VS の timer 割込み `trigger_vsti_sstc` 4 本、Sstc の `vstip` 2 本、SdtrigSm の `napot_allones`、CLINT の mtime が書けない Sm の `mcsr_cntr`)、W2 の Zkt の 1 サイクルのゆらぎ 2 本、W4 の trigger 数の `tselect_trigs` 2 本、W4 の InterruptsS の `wfi_VS` (新しい ELF で、`RVMODEL_TIMER_INT_SOON_DELAY` = 100 の timer 割込みが、T-SBI の往復の間に、テストが trap の数を読む前に入ってしまう。W2 は pass。config の delay を広げれば直るが ELF の作り直しが要るので記録だけにした)。ゲート: G0 は 1,040 passed、0 failed、85 ignored (手順 1 の 1,038 に `mi_vs_adue` の W2/W4 を足した)。GL-B (W2) は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で手順 1 と同一。GH (W2) は 18,611,543 cy (instret 11,395,261) で pass (手順 1 は 18,622,469 cy。firmware が mstateen0/hstateen0 を書くようになり時刻がずれた。変更前の firmware では hypervisor の henvcfg の書き込みが不正命令になり起動しない)。GG は w2_n1 の trigger、step、misa などの 16 本 (CheckMisa、Hwbp1/2、Mcontrol6Test、IcountTest、TriggerExecute/LoadAddress/StoreAddressInstant、TooManyHwbp、ProgramHwWatchpoint、EbreakTest、PrivChange、StepTest、UserInterrupt、Sv39Test、JumpHbreak) をすべて pass (OpenOCD の M の trigger は action 1 なので再入の規則に掛からない)。GG の全体と W4 は回していない。GD4 は W2/W4 の 10/10 pass。W2 の N=2 SMP boot は 19,380,793 cy で pass (MD 以来の記録と同一)。GB1 (W2) は作り直した firmware で 7.1 が 19,240,001 cy、7.1v が 20,710,928 cy で pass (firmware の命令が増えたので以前の数とは比べない)。
- 手順 3 (RVA23.1 の optional) 【MI 手順 3 で実装】: Svrsw60t59b、Ssqosid、Smcsrind/Sscsrind、Smcdeleg/Ssccfg、Ssdbltrp を実装した (§M.8.5、§C.3、§C.5、§C.7、§C.8 の【MI 手順 3 で決定】)。Sail 0.16 がモデルを持つ Svrsw60t59b、Ssqosid、Ssdbltrp は Sail (`vmem_pte.sail`、`ssqosid.sail`、`stateen_access_checks.sail`、`sys_control.sail`、`sys_regs.sail`、`base_insts.sail`) に合わせた。Sail は Smcsrind/Sscsrind と Smcdeleg/Ssccfg を持たないので仕様 (`smcsrind.adoc`、`smcdeleg.adoc`) に従った。Smdbltrp は Sail が Ssdbltrp に求めない (`validate_config.sail` は S だけを要求する) ので入れない。【MI 手順 3 で決定】(a) Ssqosid の RCID と MCID はどちらも 12 bit (最大) にした。理由: Sail は srmcfg の 2 つの field の位置を仕様と逆に置いている (Sail は RCID を 27:16、仕様は 11:0) が、幅が等しければ観測できる違いが無い。費用は 24 個の FF だけである。(b) miselect、siselect、vsiselect は 12 bit (0-0xFFF、仕様の siselect と vsiselect の最小) を持ち、書き込みの上位 bit は捨てる。miselect の値は 1 つも実装しないが、siselect と同じ幅にそろえた。(c) scountinhibit は mcountinhibit の委譲された bit の別名なので、0 を読む mcountinhibit (手順 1 の構成) に合わせて 0 を読む。mcountinhibit を書けるようにするかは別の判断とし、この手順では変えない。(d) firmware は menvcfg.DTE/CDE も mstateen0 の CSRIND/SRMCFG も立てない。理由: reset 値の 0 では Ssdbltrp と counter 委譲は働かず、Linux (5.15、6.6、7.1、7.1v) と hypervisor の挙動は変わらない。7.1 と 7.1v の DT は `riscv,isa-extensions` にこれらの拡張を載せないので、Linux が使おうとすることもない。ACT: `heliodor.yaml` に 5 つ (Smcsrind/Sscsrind と Smcdeleg/Ssccfg は対で) を宣言し (CSRIND は mstateen0/hstateen0 とも rw、RCID/MCID 12 bit)、`sail.json` で Svrsw60t59b、Ssqosid (12/12、mstateen0.SRMCFG を書ける)、Ssdbltrp を有効にした。この pin には 5 つの拡張の suite は無い (testplan の `SscfgH`、`SscrindH`、`SsdbltrpH` に生成器が無い) ので、選ばれるテストは 3,652 本のままである。宣言で既存のテストに場合が増える: Sm の `mcsr_walk` (menvcfg.DTE の下の mstatus.SDT)、Sm の `mcause` (cause 16)、Smstateen (各モードからの srmcfg。CSRIND の bit は比較から外される)、H の `vscsr_ro` (CDE = 0 の scountinhibit)、Sv の `nleaf_pte_reserved` (non-leaf の bit 60:59)。Ssdbltrp を宣言すると framework の共通の H の trap ハンドラが vsstatus.SDT を消す命令を持つので、全部の image が変わった。GL-C の final 720 本は golden の worktree の写し (golden は `4db557ab` のまま。`tb/golden_runs_act_*` は lockstep の 720 本の分だけ生成し直したので commit 済みのものの部分集合であり、model は変わらない) で作り直し、golden は 720 本すべてを受理した。directed (W2、W4、`mi_probe.list`): `mi_svrsw` (S-stage、VS-stage、G-stage の leaf と non-leaf の bit 60:59 を無視し、bit 58 は fault のまま)、`mi_dbltrp` (DTE = 0 の SDT と henvcfg.DTE、SDT の書き込みで SIE が 0、S への trap と SRET、S と VS の double trap の mcause/mtval/mepc/mtval2、MRET の SDT の消去、henvcfg.DTE = 0 の VS)、`mi_csrind` (*iselect の幅、sireg/sireg2 の窓と MINH、不正命令の組合せ、HS と VS と VU の CSRIND と仮想命令、scountinhibit と scountovf、srmcfg の幅と SRMCFG と V=1)。`mi_svrsw` と `mi_dbltrp` は、ptw の検査を戻したものと double trap を外したもので fail することを確かめた。
- 手順 3 の結果: G0 は 1,046 passed、0 failed、85 ignored (手順 2 の 1,040 に新しい directed の W2/W4 の 6 本を足した)。GA は W2 2,504/3,650、W4 2,503/3,650 (手順 2 は 2,505、2,504)、GL-C は W2、W4 とも 720/720。手順 2 から変わったのは H の `vucsr_00` が W2、W4 とも fail になったことだけで、理由は Sail 0.16 が Sscsrind を持たないこと: framework の setup が mstateen0.CSRIND を立てるので、VU からの siselect、sireg、vsiselect、vsireg は Sscsrind では仮想命令だが、Sail の signature は不正命令を期待する (VU の srmcfg は Sail も仮想命令で一致する)。残りの fail は手順 2 と同じである。GL-B (W2) は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で手順 2 と同一。GH (W2) は 18,611,543 cy で pass (手順 2 と同一)。W2 の N=2 SMP boot は 19,380,793 cy で pass (手順 2 と同一)。GB1 (W2) は 7.1 が 19,240,001 cy、7.1v が 20,710,928 cy で pass (手順 2 と同一)。GD4 は W2/W4 の 10/10 pass。
- 【決定】(2026-11-07、ユーザ) (1) mcountinhibit は 0 を読むまま据え置き、scountinhibit も 0 を読む。書けるようにするには Sail の設定、ACT の ELF、GL-C の final の作り直しが要るので、必要になったときに別の手順で扱う。(2) H の `vucsr_00` は除外せず、理由付きの fail (Sail 0.16 が Sscsrind を持たない) として残す。Sail が Sscsrind を持った時点で見直す。
- 手順 4 は 3 つに分ける: 4a (EEW の不具合、vstart、G14、SEW=16 の変換、Zvfhmin、G13 の整数群)、4b (Zvbb と Zvkb、Zvkt の監査)、4c (strided/indexed/ff の segment と EMUL>1 の segment)。
- 手順 4a 【MI 手順 4a で実装】: (a) EEW が SEW と違う strided/indexed の非 segment アクセス 84 本の真因は、VU が inst[24:20] を mop に関係なく lumop/sumop として読んでいたことである。whole-register (01000)、mask (01011)、fault-only-first (10000) の判定が strided の rs2 と indexed の vs2 にも当たり、rs2/vs2 が x8/v8、x11/v11、x16/v16 の op は要素数と mask を whole-register や mask の転送として扱うか、要素 0 以外の fault で vl を切り詰めていた。手順 1 の「tail と要素の幾何が SEW に従う」という見立ては誤りで、EEW と SEW の違いとの相関は ACT が選んだ register 番号によるものだった。3 つの判定を mop = 00 に限った。directed `mi_vls_rs2` (rs2 = x8、x11、x16 の vlse32/vsse32、vs2 = v8 の vluxei32)。(b) vstart (ユーザ決定 (4)): §V.9 の G7 の【MI 手順 4a で改訂】のとおり。`VuHead` に `vstart_max` を足し、`vu_adapter` が `vstart > vstart_max` を illegal にする。`v_vstart` から算術の検査 (vadd、vmv.x.s、vfadd) を外し、`mi_vstart` (5 種の算術と scalar move の trap と vstart の保持、vle32/vse32/vl1re32 の再開、vstart ≥ vl の空の完了、vstart = VLMAX の trap) に移した。(c) G14: §V.9 の G14 の【MI 手順 4a で実装】のとおり。`mi_vcvt`。(d) SEW=16 の変換 (基本 V): vfwcvt.f.x[u].v は 16 bit の整数を 32 bit に符号拡張/0 拡張して FCVT.S.W[U]、vfncvt[.rtz].x[u].f.w は FCVT.W[U].S の結果を 16 bit に飽和させ、範囲外なら fflags を NV だけにする (Sail の `riscv_f32ToI16` と同じ)。vfncvt の 2*SEW の source と vfwcvt の 2*SEW の dest の幾何を、SEW 32 の固定 (1 register に 2 要素) から EEW の一般形に直した。§V.3 の VA7 の【MI 手順 4a で改訂】のとおり `VuHead.is_fp` を `sews` に替え、2*SEW の側を持つ FP op と整数 op の SEW = 64 (EEW 128) を illegal にした (以前は実行していた)。`mi_vcvt16`。(e) Zvfhmin: vfwcvt.f.f.v (FCVT.S.H) と vfncvt.f.f.w (FCVT.H.S) を SEW 16 で合法にした。`heliodor.yaml` と `sail.json` に宣言し、`make -C test/act EXT=Zvfhmin` で Zvfhmin の suite (2 本) を作って `mi_act.list` を作り直した (3,652 本)。`gen_suite.py` の `GOLDEN_OFF_SUITE` に `zv*` を足した。`mi_zvfhmin`。(f) G13 の整数群: vmv.s.x (vfmv.s.f の経路を共有し、OPMVX なら x[rs1] を SEW で切る)、vmv<nr>r.v (NREG 個の register を丸ごと写す。vl に依らない)、vmadd/vnmsub/vmacc/vnmsac (積は 1 つの乗算器で作る)、vwmaccu/vwmacc/vwmaccus/vwmaccsu (widening の積に古い vd を足す。vwmaccsu は vwmulsu の積の operand を入れ替える)、vadc/vsbc (body の要素をすべて書く) と vmadc/vmsbc (compare の経路で carry/borrow を mask に書く)、vzext/vsext (dest の register group ごとに source register の 1/f の切片を読む)。`mi_vint`。`v_opv_sweep` は NI の 41 行を EX (39 行) と TR (vzext.vf8/vsext.vf8 は SEW 32 で元の EEW が 4 になり予約、2 行) に直した。残る NI は segment の 14 行 (手順 4c)。`b39_opv_ill` の「実装していない encoding」は vmv.s.x から vclmul.vv (Zvbc、実装しない) に替えた。新しい directed (W2/W4) は、手順 3 の終わり (`62238e9a`) のコアですべて fail することを確かめた (`mi_vls_rs2` と `mi_vstart` は検査 2、`mi_vcvt` は rod の検査 6、`mi_vcvt16`、`mi_zvfhmin`、`mi_vint` は最初の検査の命令が illegal で trap して tohost 0xE0FF)。
- 【MI 手順 4a で決定】(1) 新しい vector の encoding は `decoder` ではなく `decode` の `vec_more` で受ける。理由: `decoder` は凍結した旧コアの `v14_decode` と共有で、変えると旧コアの VU が実装していない op を実行してしまう。予約の field (vmv.s.x の vm = 0 と vs2 ≠ 0、vmv<nr>r.v の vm = 0、nr が 1/2/4/8 以外、vd/vs2 が nr の倍数でない、vadc/vsbc の vm = 1 と vd = v0) は `vec_rsv` で illegal にする。(2) vector FP (OPFVV、OPFVF) は frm が予約値 (101-111) の間 illegal にする (Sail の `valid_fp_op`。scalar FP の DYN と同じ規則で、decode が frm を読む)。(3) vzext/vsext の元の EEW < 8 は `sews` で illegal にする。元の EMUL < 1/8 は合法な vtype では起きない (SEW ≤ LMUL*ELEN から LMUL/f ≥ 1/8)。(4) 宣言しない範囲: register group の揃い (vd、vs1、vs2 が EMUL の倍数) と重なりの規則、widening/narrowing の LMUL = 8 (EMUL 16) はこれまでどおり検査しない (VU 全体の既存の穴で、ACT のこの pin では fail を生まない)。【MI 手順 4c で解消】V.9 の G15。
- 手順 4a の結果: G0 は 1,058 passed、0 failed、85 ignored (手順 3 の 1,046 に directed 6 本の W2/W4 を足した)。GA は W2 2,788/3,652、W4 2,787/3,652 (手順 3 は 2,504/3,650、2,503/3,650。Zvfhmin の 2 本が増えた)、GL-C は W2、W4 とも 720/720。手順 3 で pass したテストはすべて pass のままで、新しく pass したのは両構成とも同じ 284 本: Vls 84 (390/1,240。残りは segment の 850)、Vx 145 (831/831)、ExceptionsVx 40 (43/43)、ExceptionsVf32/Vf64 各 1、Vf16 6 (6/6)、Vf32 2 (101/101、vfncvt.f.f.w と rod)、SdtrigS/SdtrigU/SdtrigSm の `vector_mask` 3、Zvfhmin 2 (2/2)。残る V の fail は segment だけ: Vls の 850 本、ExceptionsVls (vlseg2e8 の `cp_vstart`: segment は要素 0 からやり直す)、MisalignV 2 本 (indexed segment)。非 V の fail は手順 3 と同じ。GL-B (W2) は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で手順 3 と同一。GB1 (W2) は 7.1 が 19,240,001 cy、7.1v が 20,710,928 cy (instret 12,357,203) で pass (手順 3 と同一)。GH (W2) は 18,611,543 cy で pass (手順 3 と同一)。GV (Verilator 5.050、`-O1`): W2 と W4 を 1 つの model に置き、同じ hex を読ませて、`mi_vls_rs2`、`mi_vstart`、`mi_vcvt`、`mi_vcvt16`、`mi_zvfhmin`、`mi_vint`、`v_opv_sweep`、`b39_opv_ill`、`v_vstart` をすべて pass (tohost 1)。
- 手順 4b 【MI 手順 4b で実装】: (a) Zvbb (Zvkb を含む): vandn.vv/vx (vs2 & ~op)、vrol.vv/vx と vror.vv/vx/vi (量は SEW の log2 bit で切る。vror.vi は 6 bit の uimm で、bit 5 が funct6[0] に入るので OPIVI の funct6 010101 も vror として扱う)、VXUNARY0 (OPMVV 010010) の vs1 = 01xxx の vbrev8/vrev8/vbrev/vclz/vctz/vcpop.v、vwsll.vv/vx/vi (2*SEW に 0 拡張して、2*SEW の log2 bit の量で左 shift)。どれも VALU の 1 群 1 サイクルの経路で計算する (vwsll は widening の幾何を共有する)。`decode` の `vec_more` で受け、VXUNARY0 の vs1 = 01011/01111 と OPIVI の funct6 000001 は illegal のまま。vzext/vsext の判定 (`h_is_vext`) は vs1[4:3] = 00 に限った。directed `mi_zvbb` (W2/W4): masking、vror.vi の uimm bit 5、LMUL 2 の vwsll、vwsll の 2*SEW の量の mask と 0 拡張、clz/ctz の 0 入力、予約の encoding と SEW 64 の vwsll、vstart≠0 の trap。手順 4a の終わり (`6ad2925c`) のコアでは W2/W4 とも最初の命令 (vandn.vv) が illegal で trap して tohost 0xE0FF。`v_opv_sweep` は Zvbb の 11 行を TR から EX に直し、VXUNARY0 の vs1 = 8-15 の 8 行 (EX 6、TR 2) を足した (632 行)。`b39_opv_ill` の vclmul.vv (Zvbc) はそのまま illegal。(b) Zvkt の監査: Zvkt の一覧 (Zvbb、Zvbc、Zvk*、と V の add/sub、adc/sbc、compare、copy (vmv.s.x、vmv.x.s、vmv.v.*、vmv<nr>r.v)、extend、logical (mask の logical を含む)、multiply、multiply-add、merge、vrgather[ei16]、shift (vnsr*.w を含む)、slide (vfslide1 を含む)、widening add/sub/multiply/multiply-add) が VU のどの経路で動くかを確かめた。VALU の群 (`va_run`) は `va_nregs` (LMUL と op だけで決まる) の register 群を 1 群ずつ歩き、VALU_PIPE の FETCH も群ごとに固定である。値で止まる経路は vdiv/vrem の要素直列 (`dv_op`、int_divider の早期終了) だけで、divide は一覧に無い。permute (`pm_state`) は vl 個の要素を 1 個ずつ (VINT_PIPE の FETCH を含めて) 歩き、vrgather の index と slide の rs1 の値で歩数は変わらない (どちらも一覧で control として除外されている)。vcompress は mask で書込位置だけが変わり、一覧にも無い。mask の logical、vmv.x.s、vmv.s.x は 1 サイクル (`h_is_1cyc`)。reduction、FP、load/store は一覧に無い。VU の開始は token と scalar の done、完了は CDB/hole fill の空きだけで決まり、operand の値は関わらない。値で latency が変わる経路は一覧の命令に無いので、Zvkt を宣言した。
- 【MI 手順 4b で決定】(1) Zvbb の encoding も `decode` の `vec_more` で受ける (手順 4a の決定 (1) と同じ理由)。(2) vclz/vctz/vcpop.v は直列の走査にせず、log 段の suffix OR (vctz は bit を反転してから) と `fpu_pkg::popcount64` の木で数える (§5.15 の直列リデュースの規則)。(3) vwsll は widening の幾何と `sews` の 2*SEW 側の規則 (SEW 64 は EEW 128 で illegal) を使う。register group の重なりの検査は手順 4a の決定 (4) と同じく宣言しない。(4) Zvkt は上の監査で宣言する。今後 VU に値で latency が変わる経路を足すときは、その op が Zvkt の一覧に無いことを確かめる。(5) `gen_suite.py` の `GOLDEN_OFF_SUITE` の `zv*` に数字の接尾辞を許した (Zvbb8 などを golden の比較から外す。旧コアは Zvbb を持たない)。
- 手順 4b の結果: G0 は 1,060 passed、0 failed、85 ignored (手順 4a の 1,058 に `mi_zvbb` の W2/W4 を足した)。GA は W2 2,885/3,749、W4 2,884/3,749 (手順 4a は 2,788/3,652、2,787/3,652)、GL-C は W2、W4 とも 720/720。Zvbb と Zvkb の suite の 97 本 (Zvbb8/16/32 各 16、Zvbb64 13、Zvkb8/16/32/64 各 9) が増え、両構成ともすべて pass。fail の集合は両構成とも手順 4a と同一。GL-B (W2) は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で手順 4a と同一。GB1 (W2) は 7.1 が 19,240,001 cy、7.1v が 20,710,928 cy で pass (手順 4a と同一)。GH (W2) は 18,611,543 cy で pass (手順 4a と同一)。GV (Verilator、`-O1`、W2 と W4 を 1 つの model に置く): `mi_zvbb`、`v_opv_sweep`、`b39_opv_ill`、`mi_vint` をすべて pass (tohost 1)。
- 【決定】(2026-11-07、ユーザ) widening/narrowing の LMUL=8 (EMUL 16) の trap と、register group の揃いと重なりの検査は、手順 4c で segment の EMUL を扱うのと同時に `VuHead` の EMUL の検査として入れる。手順 4a の決定 (4) の「宣言しない範囲」は 4c で解消する。
- 手順 4c 【MI 手順 4c で実装】: (a) segment の形: §V.9 の G13 の【MI 手順 4c で実装】のとおり、strided、indexed、fault-only-first の segment と EMUL>1 の segment を足した。`vector_unit` の segment は「nf > 0 で whole-register でない load/store」になり、field f の要素 i の番地は要素の番地 (unit-stride は base + i*NF*EEW、strided は base + i*stride、indexed は base + vs2[i]) に f*EEW を足したもの、register は vd + f*EMUL + i/(VLEN/EEW)。(b) 順序と vstart: §V.9 の G7 の【MI 手順 4c で実装】のとおり、要素を外側、field を内側に回し、vstart の segment から始める。mask で外れた segment は 1 サイクルで飛ばす。segment の load は field ごとにその要素の bit だけを書く read-modify-write にした (`seg_ld_wr`。register 単位の `vacc` 蓄積と部分書込 `mem_trim_wr` は segment 以外のまま)。`vu_mem_adapter` と memory pipe 0 には手を入れていない: 要素は 1 つずつ同じ契約で出る。(c) EMUL の検査: §V.9 の G15 のとおり `vu_grp_chk` を足した。directed: `mi_vseg` (strided/indexed/ff の segment、LMUL 2 と EEW≠SEW の EMUL 2 の segment、segment の途中の fault と vstart からの再開、W2/W4) と `mi_vemul` (EMUL の検査の 20 の予約の場合と 4 の合法な場合、W2/W4)。手順 4b の終わり (`cce14c37`) のコアでは `mi_vseg` は最初の strided segment が illegal で trap して tohost 0xE0FF、`mi_vemul` は検査 2 (LMUL 8 の vwadd.vv が trap しない) で fail する。前のコアに既にある形だけで fail を確かめるため、`mi_vseg` の検査を飛ばした版でも確かめた: LMUL 2 の vlseg2e32 (検査 7)、segment 1 の field 1 の fault の vstart (11)、vstart 1 からの load (12)、store の fault (13)、vstart 1 からの store (14) はそれぞれ fail する。`mi_vemul` の予約の場合は、前のコアで 20 のうち 19 が trap しない (残る 1 つは未実装だった indexed segment)。
- 【MI 手順 4c で決定】(1) segment の load は field を届いた時点で register に書く (要素ごとの read-modify-write)。理由: 要素を外側に回すと連続する要素アクセスが別の register に行くので、register 単位の蓄積は使えない。VRF の読出は組合せ、書込は登録なので、同じ register への次の書込は前の書込を読む。fault した segment のうち fault より前の field は書かれたまま残る (RVV 1.0 は実装に任せ、Sail も同じ)。(2) EMUL の検査は `VuHead` の struct を変えず、`vu_adapter` の中の `vu_grp_chk` が `VuHead.insn` と csr の vtype から組合せで行う。理由: 検査は命令の符号化と vtype だけで決まり、VU の decode (`h_is_*`) は op の実行のための緩い分類なので、Sail の命令の分類を符号化から直接書く方が読める。(3) 規則は Sail 0.16 の各命令の検査に合わせる。仕様が reserved とし Sail が trap するものは trap し、Sail が検査しないもの (vrgatherei16 の index の EMUL の範囲、widening reduction の EMUL、compare の vd と source の重なり) は trap しない。(4) vtype に依らない規則のうち `decode` が既に検査するものは重ねず、whole-register の vd の揃いだけは `vu_grp_chk` に入れた (`decode` が持っていなかった)。
- 手順 4c の結果: G0 は 1,064 passed、0 failed、85 ignored (手順 4b の 1,060 に `mi_vseg` と `mi_vemul` の W2/W4 を足した)。GA は W2 3,738/3,749、W4 3,737/3,749 (手順 4b は 2,885、2,884)、GL-C は W2、W4 とも 720/720。手順 4b で pass したテストはすべて pass のままで、新しく pass したのは両構成とも同じ 853 本: Vls 850 (1,240/1,240)、ExceptionsVls 1、MisalignV 2。V の suite の fail は 0 になった。ExceptionsVls はすべての load/store の形を LMUL 8 まで要素ごとに回すので W2 で 3,291,410 cy、W4 で 3,238,732 cy かかり、2M の budget を超える。`gen_suite.py` の `TEST_OPTS` でこのテストだけ budget を 5M にした (`1fdd6e0a`。全体の GA は 2M の list で走らせ、このテストは 5M で別に走らせて pass を確かめた)。残る fail は手順 3 と同じ非 V の W2 11 本、W4 12 本。GL-B (W2) は 14,570,718 cy、record 10,417,776、hash 74d4b7982390260f で手順 4b と同一。GB1 (W2) は 7.1v が 20,710,928 cy、7.1 が 19,240,001 cy で pass (手順 4b と同一)。GH (W2) は 18,611,543 cy で pass (手順 4b と同一)。GV (Verilator 5.050、`-O1`、W2 と W4 を 1 つの model に置き同じ hex を読ませる): `mi_vseg`、`mi_vemul`、`v_opv_sweep`、MI の vector の probe 9 本、M5 の vector の probe 13 本、20 本の V テスト (計 45 本) がすべて W2、W4 とも pass (tohost 1)。GB4 (W2、M5 と同じく Verilator `-O1`、FIXED): 24,989,451 cy (instret 14,805,212) で pass、4 hart の checker はすべて 0 (M5、MD と同一)。

- MI の末 (出口のゲート、2026-11-07/08) 【MI の末で実装】: (a) GA の残りの fail のうち「未解決の新コアの不具合」とした 6 本の真因を直した (`6f0839fd`)。Sstc の `vstip` 2 本は、henvcfg.STCE が 1 の間 VSTIP が vstimecmp の比較だけを見て hvip.VSTIP を捨てていたこと (仕様は両者の OR)。InterruptsS/Sm の `trigger_vsti_sstc` 4 本は、vsie が独立したレジスタで、hideleg で委譲された hie の bit の別名になっていなかったこと (hie.VSTIE を立てても VS の STIE が 0 のままで、VS の timer 割込みが VS に届かない)。vsie は記憶を持たない view (`(mie >> 1) & (hideleg の VS の bit >> 1)`) にし、vsie と V=1 の sie の書き込みは委譲された mie の bit を書く。旧コアの値に依存していた directed `mi_csr_warl` の検査 11 を、hideleg が 0 なら vsie は 0、委譲すれば 0x222 で hie と同じ bit、に直した。hypervisor の firmware は hvip を書かず、hideleg に 0x444 を書いてから guest が sie を書くので、GH の数は変わらない (下)。(b) GF の新しい機構の行のために perf の event を 9 本足した (`95b46137`、検証計画 §5.2 の【MI の末で記録】): `TrapPerf.dbl`、`RobPerf.sys_exc`、`PtwPerf.vs_ad`/`vsw`、`VuPerf.ill_grp`/`ill_vst`、新しい `VsegPerf` (`vector_unit` の `o_perf`、`CorePerf.vseg`: `ld_wr`、`st`、`skip`)。配線だけで、GL-B/GH/GB1/GB2 のサイクルは変わらない。(c) README の ISA の記述を直した (`d8c327ac`、手順 5): RVA23U64/RVA23S64 の必須の拡張をすべて実装したと書き、RVA23.1 の 5 つ、Smstateen/Ssstateen、Sha、VS-stage の Svadu、Sdtrig、V の全 encoding と Zvbb/Zvfhmin/Zvkt を足し、宣言した上限 (vstart≠0 の vector の算術の trap、vector の misaligned の trap、mcountinhibit/scountinhibit が 0 を読む、CLINT の mtime が read-only、GEILEN 0、tinst は VS-stage の walk の暗黙のアクセスの guest-page fault の外では 0) と ACT の残りの fail の性質を書いた。ISA は新コアのものであり、凍結した旧コア (`src/v14/`) は MI の追加を持たないことも書いた。`test/act/README.md` に MI の出口の節を足した (`02d90a17`)。
- MI の末のゲートの結果 (検証計画 §9.8): G0 は 1,064 passed、0 failed、85 ignored (`mi_csr_warl` の直しを含む)。GA は W2 3,744/3,749、W4 3,743/3,749 (手順 4c は 3,738、3,737)、GL-C は W2、W4 とも 720/720。手順 4c で pass したものはすべて pass のままで、新しく pass したのは両構成とも上の 6 本。残る fail は W2 5 本 (H `vucsr_00`: Sail 0.16 が Sscsrind を持たない、SdtrigSm `mcontrol6_napot_allones`: 未解決、Sm `mcsr_cntr`: CLINT の mtime が書けない、Zkt 2 本: W2 の 1 サイクルのゆらぎ)、W4 6 本 (Zkt の 2 本が無く、`tselect_trigs` 2 本と InterruptsS `wfi_VS` が加わる。どれも構成の差)。GL-B は W2 14,570,718 / W4 12,262,946 cy、record 10,417,776、hash `74d4b7982390260f` で M5 と同一。GH は W2 18,611,543 cy (手順 2 以来同一)、W4 16,187,826 cy (M5 の 16,172,701 から +15,125。手順 2 の firmware の mstateen0/hstateen0 の書き込みによるもので、W2 の手順 2 の変化と同じ理由。W4 の GH は MI では初めて走らせた)。GB1 は W2 の 7.1 19,240,001 / 7.1v 20,710,928 cy (手順 4c と同一)、W4 の 7.1 16,694,742 / 7.1v 17,827,384 cy (W4 は手順 2 の firmware の作り直しの後で初めて走らせたので新しい基準)。5.15 と 6.6 の pass/fail (W2) は 14,617,653 / 21,394,340 cy で MD 以来同一。GB2 (W2) 19,380,793 cy、GT4 (W2) 5,029,779 cy で同一。GB4 (W2、Verilator) は MI の末の RTL で 24,989,451 cy (instret 14,805,212、hart ごとの chk 0) で手順 4c と同一。GD4 は W2/W4 の 5 本ずつが pass。GX、GV、GG、GS、GF は検証計画 §9.8。V14 の dhrystone 235,804 cy (instret 264,834)、coremark 394,546 cy (374,357) は M5 の記録とビット一致 (MI は `src/v14/` を変えていない)。新コアの bench 8 本 (W2 の spmv 41,171、dhrystone 268,712、coremark 381,237、fpmm 1,044,664、W4 の 32,162 / 204,902 / 315,613 / 861,034) も MD 以来同一。`veryl check` の警告の種類は `fb24d944` と同じ (missing_port、missing_reset_statement 70、mismatch_assignment 25、unused_variable 10、unassign_variable 4。missing_port の数は check の cache の状態で変わる)。

#### MI の出口条件の状況 (`d8c327ac` の時点)

| 区分 | 条件 | 状況 |
|---|---|---|
| 機能 | G0 | 済: 1,064 passed、0 failed、85 ignored |
| 機能 | GA: ACT4 tip の該当 suite がすべて pass、または fail を理由付きで宣言 | 済: W2 3,744/3,749、W4 3,743/3,749、GL-C 720/720。V、Zvbb/Zvkb、Zvfhmin、H と Sh*、stateen、Zawrs の suite はすべて pass。fail は 5 本 (W2) と 6 本 (W4) で、`test/act/README.md` の MI の出口の節に理由を書いた。`mcontrol6_napot_allones` だけが新コアの未解決の差 (下の判断事項) |
| 機能 | `v_opv_sweep` で未実装として illegal にする encoding が 0 行 | 済 (手順 4c): NI は 0 行。予約の encoding は illegal のまま |
| 機能 | RVA23.1 の各拡張の directed | 済 (手順 3): `mi_svrsw`、`mi_dbltrp`、`mi_csrind` (W2/W4) |
| 機能 | GB1 7.1v、GH、GB4 | 済: GB1 は W2/W4 の 7.1 と 7.1v、GH は W2/W4、GB4 は W2 (Verilator、GV) |
| 機能 | GX | 済 (検証計画 §9.8): 381 対のうち 359 対が一致。違う 22 対は M5 と同じ説明済みのもの。MI の directed `mi_probe` の 16 対はすべて一致 |
| 機能 | GV | 済 (検証計画 §9.8): W2 の hvlinux 18,611,543、N=1 14,617,653、N=2 19,380,793、litmus N=4 5,029,779、N=4 24,989,451 (GB4)、W4 の hvlinux 16,187,826、N=1 12,286,458、N=2 16,811,410、litmus N=4 5,028,524、N=4 22,640,641 がすべて PASSED で、native と M5 の記録とサイクルが一致 |
| 機能 | GD、GG | 済: GD は G0 の中で W2/W4 の 16 本ずつ、GD4 は W2/W4 の 5 本ずつ pass。GG は w2_n1 pass 52 (MemorySampleSingle/Mixed は負荷の高い間に壁時間の窓で sample が集まらず、負荷が下がってから走らせ直して pass)、w4_n1 pass 49、w2_n4 pass 6、w2_n4_smp pass 5 で、`gg_compare.py` の FAIL は 0 |
| 構造 | GS | 済 (検証計画 §6.2 の MI の行): M5 の完了と対にして sim 時間が約 4.6 % 長い。fallback 0 |
| 構造 | GF (新しい機構の行) | 済: MI の 9 行はすべて 0 より大。matrix 全体では MI より前の行 `dc.nf_busy` だけがどのログでも 0 (下の判断事項) |
| 構造 | 新しいモジュールの cold-reader gate | 未: ユーザが別に行う。対象は下 |
| 構造 | V14 の dhrystone/coremark のビット一致 | 済: 235,804 / 394,546 cy で M5 と同一 |

- cold-reader gate の対象: MI で新しく足したモジュールは `src/core/vec/vu_grp_chk.veryl` の 1 本。ヘッダを MI で書き換えた、または MI の変更でヘッダの記述が古くなりうる再利用・既存のモジュール: `csr` (stateen、Ssqosid、Smcsrind/Sscsrind、Smcdeleg/Ssccfg、Ssdbltrp、vsie の view と VSTIP の OR の修正をヘッダの修正一覧に足した)、`decode` (`vec_more`、`vec_rsv`、stateen の不正命令と仮想命令、WRS.NTO の SYS の op)、`vector_unit` (MI で segment、Zvbb、G13 の整数群、SEW 16 の変換、`o_perf` を足したがヘッダは Phase 12 のままで、新コアが使わない CDB の wakeup の説明も残っている)、`vu_adapter` (`sews`、`vstart_max`、`vu_grp_chk`)、`trig_unit` (再入の防止を xIE に替えた)、`ptw` (VS-stage の A/D と `w_vsw_q`、Svrsw60t59b)、`trap_unit` (Ssdbltrp)、`fu_sys` と `rob` (SYS port の例外)、`atomic_unit` (`o_rsv`)、`xlate_ctx` (MXR の間の pointer masking)、`heliodor_core` (手順 2 でヘッダを直した)。
- MI の出口で判断が要るもの (候補): (1) SdtrigSm `mcontrol6_napot_allones`: NAPOT の match で tdata2 の bit maskmax6-1:0 に all ones を書いたとき、Sail は bit maskmax6-1 を 0 にするが heliodor は書いた値を保つ。Sdtrig は RVA23 の必須ではない。`trig_unit` の tdata2 の書き込みに 1 つの条件を足せば直るが、規則の根拠を仕様の文で確かめていないので MI では直していない。直すか、理由付きの fail として残すか。(2) GF の `dc.nf_busy`: MI のどのログでも 0。MI の前からの行で、M2 の旧 ACT では発火していた。M6 の前に directed を足すか、構造的に起こりえないことを確かめて行と event を消すか。(3) README の「every mandatory extension of RVA23」: 上の (1) は optional の拡張の差、ほかの fail は参照モデル、構成、platform の mtime によるもので、必須の拡張に未解決の差は無いので「most of」を外した。この書き方でよいか。

### M6: 既定コアの切替

- 目標: 既定コアを新コアに切り替え、旧コアを使わなくする。【決定】(2026-11-07、ユーザ、D13) `.veryl` のファイルは消さない。
- 作業: SoC と harness の `CORE` の既定値を変更し、SoC と harness の V14 枝、V14 専用の印字と `o_dbg_*` を削除する。`src/v14/` (凍結コピーを含む) と V14 用の tb のファイルは残して `sources` に置いたままにし、V14 専用の `#[test]` を `#[ignore]` にする。README の数値と構成を新コアで更新する。
- 出口条件: 新コアが既定で、検証計画 §1.2 の M6 列のゲート (G0、GA/GL-C、GL-B、GB1、GT4、GB2、GB4、GH、GX、GV、GD、GG をすべて) を両構成で通る。M6 のコミットの変更は、V14 を外すことと既定値の変更だけである (第 0 部 §2.5、D13)。残した V14 のファイルを含めて `veryl check` が通る。
- 【決定】(2026-11-12、ユーザ) 既定の構成は W2。理由: シミュレーションが速く、梯子の時間が今と同程度に収まる。W4 は全ゲートで明示して回し続ける。
- 【決定】(2026-11-12、ユーザ) N=4 の判定 (GB4、梯子 4) は W2、W4 とも Verilator (`-O1`) を正とする。理由: 新コアの N=4 は native が約 600 cy/s 以下 (W2 で 11-16 時間、W4 で約 48 時間) で、Verilator (W2 で約 3.5 時間) より数倍遅い。原因はホストの L2 の生成コードの容量 (D7 の注)。両者のサイクル数は一致している。native の W4 の N=4 boot は M4 の繰り延べ (検証計画 §1.6) のとおり M6 の出口で 1 回だけ回し、以後は必須にしない。native の速度は別途改善し、Verilator より速くなったら見直す。検証計画 §6.3 の 6. の「Verilator は N=4 の判定に使わない」はこれで置き換える。【改訂】(2026-11-12、ユーザ) 同日、native を sandbox の外で `VERYL_AOT_C_ASYNC=0` として測り直すと、W4 の N=4 boot が 22,640,641 cycles を約 5 時間 (約 1.26k cy/s) で通り、Verilator (約 7 時間) より速かった。上の約 600 cy/s 以下という値は sandbox の中で cc backend の `.so` ができずに遅い経路へ落ちた測定と見られる。N=4 の判定 (GB4、梯子 4、litmus N=4) は native に戻し、Verilator は NBA の相互確認とする (検証計画 §6.3 の 6.)。
- 【決定】(2026-11-12、ユーザ) N=8 は SoC の宣言上の上限 (`N_HARTS` の選択肢) として残すが、新コアでは未検証とする。8hart の `_mt` firmware (HSM `HART_START` の busy delay を mtime の待ちに替えた像。4hart は `linux_boot_fw_4hart_mt.hex`、M4 の進捗を参照) はまだ作っていない。`test_soc_smp_linux_boot_8hart` と `tb_soc_smp_linux_boot_8hart.sv` は残すが、M6 の出口のゲートに含めない。README と CLAUDE.md は N=8 を「宣言済み、新コアでは未検証」と書く。
- 作業の順序 (2026-11-12、V14 の依存の棚卸しから):
  1. 【済 `62cf0c38`】SoC: `heliodor_soc_smp` の `g_v14`、`g_mc14`、`CoreSel::V14`、V14 専用のポート (旧 DRAM ポート `o_dmem_*`、旧コアの調査用の `o_dbg_*` 約 65 本) と `AXI`、`UART_LANE` の V14 側の分岐を消し、`CORE` の既定を W2 にする。`tb_core_sel` の既定も W2 にする。`src/v14/` は SoC から instantiate されなくなるが、`veryl check` は解析し続ける。
  2. 【済 `62cf0c38`、wrapper は `fcad6d03`】harness: `test_arch_common` と `test_soc_linux_boot` の V14 の枝 (`v14_arch_bare`、`v14_soc_linux_boot` の呼び出しと census の出力) を消す。SoC を CORE 無指定で instantiate して旧 DRAM ポートを駆動する旧 harness 6 ファイル (litmus、N=1 の 6.6/7.1/7.1v、hvlinux、SMP boot) は中身を新コアの harness (`boot_soc_harness` など) に載せ替え、テスト名を保つ (CLAUDE.md の梯子のコマンドが変わらない)。新コアに未対応だった 8hart の boot、6.6/7.1 の SMP N=4、litmus N=8 は新コアの初めてのゲートになる。`sim/verilator/` の V14 の wrapper 8 本も載せ替える。
  3. 【済 `32314de1`。G0 は 829 passed、0 failed、321 ignored】テスト: 新コアの `test_w2_*` と中身が重なるもの (arch 229 本、fp_smoke、lrsc_reorder など) と、v14 の unit テスト (alu、icache、dcache、dcache_inv、cache_edge)、V14 の bench 5 本を `#[ignore]` にする (D13)。`test_sched` の参照モデル `v14_alu` はそのまま使う。
  4. 【済 `55ebe011`】文書: CLAUDE.md の梯子 (コマンド、サイクル数、梯子 4 は Verilator)、README の構成と数値、検証計画の「M6 で `src/v14/` を削除」の記述を直す。
  5. 【済、検証計画 §9.9、§9.10】出口のゲート: 検証計画 §1.2 の M6 列を両構成で回す。native の N=4 boot は 2026-11-12 に W4 が 22,640,641 cycles (sim 17,929 s)、W2 が 24,989,451 cycles (instret 14,805,212、sim 9,360 s、約 2.7k cy/s) で通り、どちらも MI と一致した (`fell_back` 0)。受入条件は、新コアの数値 (GL-B の record 列と hash、各ゲートのサイクル数) が MI の完了 (`cf1c973b`) とビット一致すること。M4 の繰り延べ (W4 の native の N=4 boot、W4 の 6.6/7.1 の SMP boot) を回す。
- 【M6 の出口条件の判定】(2026-11-14) 充足。2026-11-14 にユーザが M6 の完了を承認した。出口のゲートは W4 の 7.1 の SMP N=2 boot を除いて MI とビット一致した (検証計画 §9.9)。その boot は 28.3M cycles で hang し、真因は LQ が ROB の head の load にも coherence の poison を立て、remote の LR の RFO と replay を繰り返す livelock だった。head の load には coherence の poison を立てないようにした (`52de079e`)。修正の後は 36,935,818 cycles で通り、N=2/N=4 の boot、GT4、GH、G0 も通った (§9.10、N=4 の boot は W2/W4 とも約 3 % 減)。`veryl check` は error 0 で、終了コードが 1 なのは warning があるため (warning は MI より減った)。繰り延べ (2026-11-14、ユーザ): W2 の 6.6 の SMP N=4 boot の budget の余り (2.4 %) と、W4 の 6.6/7.1 の SMP N=4 の `#[test]` が無いことは後に回す。
- M6 の後: misa の F/D/C の扱い (§C.9) をユーザが判断する。RVA23 の不足分と G13 は MI で扱う (U16)。

### MV: 検証環境の拡充

- 目標: 旧コアの golden に頼らずに、新コアの全 ISA を命令単位で照合できるようにする (D14)。M6 の後、MS の前に置く。
- 作業の順序 (2026-11-14、手順 0 の試作の結果から具体化):
  0. 【済 `bf731ce1`、ブランチ `phase15/mv-spike`】試作: spike (`b86c9bb`) の libriscv を C++ の shim で包んだ component `heliodor_cosim` (`cosim/spike/`) を作り、W2 の arch harness の retire lane と `IrqEvent` を階層参照でつないで、record ごとに pc、priv、trap、cause、tval、insn、next_pc、int/FP の rd の値、store の byte を照合した。shim は `sim_t` を使わず、平らな DRAM (0x8000_0000) だけを持つ `simif_t` と `processor_t` 1 個で、tb と同じ hex を spike のメモリに読む。riscv-tests 18 本 (ui/um/ua/mi/si/uf/ud/uc/uzbb、Sv39 の `_v`)、dhrystone、coremark が不一致 0 で通り、故意に入れた不一致は検出した。照合の代金は sim 時間で約 6-7 % である。分かったこと: (a) tb が `$comp` を参照すると、spike の無い環境で `veryl check` が通らない。(b) 試作は mie を隠して DUT の `IrqEvent` のときだけ割込みを取らせた。【訂正】spike には `state.mip` の `backdoor_write_with_mask()` があり、MMIO の読み値は自前の `simif_t::mmio_load` が返せるので、外から与える口は公開 API にある。(c) spike と heliodor の実装定義の差 (misa の書き込み、Sv39 の `max_vaddr_bits`、misaligned、WFI、counter) は shim の設定で吸収できた。(d) 利用者の `LD_LIBRARY_PATH` に別の libriscv があると取り違えるので、DT_RPATH で link する。
  1. V1 RVFI: `RetireRec` に rs1/rs2 の番号と読み値、CSR の読み値と WARL 後の書き値、割込みの印 (`intr`) を足し、riscv-formal の `rvfi_*` (NRET = commit 幅) を出す adapter を tb の側に置く。H/V と vector は名前を決めた拡張にする。tracer の hash の入力は変えない。受入条件: GL-B の record 列と hash、G0、GT4 が V1 の前と一致する。
     - 【済 `06f331b1`】record の末尾に `intr`、`rs1..rs3_{kind,addr,rdata}`、`csr_read`、`csr_rdata`、`csr_new` を足した。すべて `HELIODOR_CHK` の下でだけ値を持ち、無いときは定数 0 で状態を残さない。読み値は dispatch が op の読むレジスタ (decode の `used` を SYSTEM の funct3 0 と vector の形式で絞ったもの) と物理番号を `rob` の観測用配列 (`src_q`、エントリあたり 3 × (2 + 5 + PREG_W) bit) に置き、retire のサイクルに PRF の観測用読み出しポート (int と fp に 3 × COMMIT_W 本) で読む。物理レジスタはより若い書き手の retire まで解放されないので、retire 時の値は op が読んだ値である。CSR の読み値は SYS op の完了値 (`obs`)、`csr_new` は record が見えるサイクルに csr と trig_unit の観測用読みポートで読む (WARL 後の値)。`intr` は commit の 1 bit (trap、割込み、icount breakpoint の後、Debug Mode の外の最初の record)。FP のソースは `rs*_kind = FP` で表し、adapter では `rvfi_frs1..3` の拡張に出す。adapter は `tb/rvfi_adapter.veryl` (NRET = commit 幅、標準の `rvfi_*` と名前付き CSR 8 個、拡張 `rvfi_csr_*` (汎用)、`rvfi_frs*`/`rvfi_frd*`/`rvfi_fflags`、`rvfi_rd2_*`、`rvfi_mem_paddr`/`_io`/`_hi`、`rvfi_virt`、`rvfi_dm`、`rvfi_v_*`) で、arch、boot、gdb の harness に置いた。検査は `rvfi_adapter_chk` (arch harness の `RVFI_CHK`、影のレジスタファイルとの照合と intr の規則) と spike cosim (ソースの値と CSR の読み値を step 前の spike の状態と、`csr_new` を step 後と照合)。結果: G0 834 passed、0 failed。W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy、どちらも record 10,417,776、hash 74d4b7982390260f。litmus N=4 W2 5,022,440 cy、W4 5,023,457 cy。cosim 20 本 pass (dhrystone 268,712 cy、coremark 381,237 cy)。cosim で見つかった実装定義の差 (mstatus の FS の reset 値、mideleg.SGEI、medeleg bit 0) は比較から外し、手順 2 (a) の構成表で扱う。
  2. V2 GC (N=1): 試作を本番の形にする。(a) spike と DUT の構成 (ISA 文字列、misa、PMP の数と粒度、misaligned、counter) を 1 か所の表から作る。(b) 非決定の入力を spike に与える: 割込みは `intr` の record で spike に trap を起こさせ、mtime、MMIO と IO の load は DUT の読み値で spike のレジスタを上書きする。公開 API で足りないものだけ、`toolchain/` に置く最小のパッチで足す (下の決定)。(c) vector は shim で `vrf_hash_step` と同じ fold を spike の VRF から計算して比べ、H は virt、V=1 の cause、tval、htval、htinst を比べる。(d) tohost に書いたら照合を止める。HTIF の syscall を使う program は対象にしない。(e) 照合の tb は arch suite、directed、N=1 の Linux boot (5.15、6.6、7.1、7.1v)、hvlinux、ACT4 の harness に足す。
     - 【済】(a) 構成表は ACT4 の UDB 構成 `test/act/config/heliodor/heliodor.yaml` を 1 か所の表とし、component がそれを読んで spike の ISA 文字列 (拡張の一覧から。Sm、Sdtrig、Sv39、Svrsw60t59b は除く)、priv、misa (起動時に spike の値と照合)、PMP の数と粒度、trigger の数、GEILEN、VLEN を作る。表に無い reset 値 (mstatus.FS = Initial、stimecmp/vstimecmp = 全 1、どちらも仕様は不定) は `cosim/spike/src/platform.rs` に置く。medeleg と mideleg の比較から外す bit は、表と spike の書込み可能 mask の差から起動時に求める (medeleg bit 0 と 18、mideleg bit 12)。mideleg.SGEI は GEILEN = 0 なら heliodor の read-only 0 が正しい (H 仕様で read-only 1 なのは GEILEN が非 0 のとき。spike は GEILEN 31 を前提に常に 1)。(b) 公開 API だけで組んだ: 割込みは DUT の `IrqEvent` を handler の最初の record の V で VS か HS/M かを決めてから、`mip->backdoor_write_with_mask()` で注入して step させる。DUT が取っていない保留中の割込みは、その step だけ命令が触らない側 (mie か mip/hvip/mvip) を隠して取らせない (試作の mie 隠しは mie を触る命令で壊れた)。trap の判定は minstret をやめ、commit log の CSR 書込み (同じ level の cause と epc の両方を書くのは trap だけ) で行う。timer CSR の再 step は spike の serialize の手順そのもので残した。IO の load は自前の `simif_t::mmio_load` が DUT の読み値を返し、IO の store は照合する。counter、HPM event、mip の各 view、tinfo は DUT の読み値を spike の rd に写す。spike の公開 API で埋まらない穴は patch を当てずに報告し、該当テストを `run_gc.py`/`run_act.py` の SPIKE_GAPS で理由を出して外した (Svrsw60t59b、Smepmp 無しの mseccfg、Smcdeleg の sireg、vstart ≥ VLMAX と RVV の予約符号化、VU からの不正/仮想の優先、scontext/mcontext/hcontext、icount の自己書込み)。(c) vector は `RetireRec` に `vrf_wmask` と書き順に依らない `vrf_xhash` (書かれたレジスタの最後の値の `vrf_hash_step(0, vd, data)` の XOR、`HELIODOR_CHK` の下だけ) を足し、shim が spike の VRF から同じ値を計算する (VU は 1 本のレジスタを要素ごとに何度も書くので、書き順の fold は spike から作れない)。H は virt、trap の level ごとの cause と tval、`RetireRec` に足した `tval2`/`tinst` (htval/mtval2、htinst/mtinst) を比べる。(d) tohost への store の後で照合を止める。(e) `gen_core_tests.py --cosim` が `test_gc_<core>_*` を作り、`run_gc.py` が arch と directed の list (dmi と SMP の項目を除く 359 本) を、`run_act.py --cosim` が ACT4 を回す。boot と hvlinux は `tb/test_cosim_spike.veryl` の `test_cosim_spike_w2_*`。結果: arch と directed 354/354 (5 本は SPIKE_GAPS)、ACT4 3,735/3,738 (11 本は SPIKE_GAPS、fail の 3 本は照合の不一致は無く既知の DUT の GA fail)、5.15/6.6/7.1/7.1v と hvlinux はすべて不一致 0 で pass (cycle 数は変わらず)。照合の代金は hvlinux の sim 時間で +16 %。cosim で見つかった DUT の逸脱: hgatp に未対応の MODE を書くと書込み全体を無視していた (H 仕様では無視せず各 field を WARL に扱う。MODE を保ち他の field を書くように直した)。また DUT は FP の状態を書かない FP 命令 (fflags を立てない fcvt.w.s など) でも mstatus.FS を Dirty にする。特権仕様は Dirty を控えめに立てることを許すので照合では受け入れるが、構成表の `HW_MSTATUS_FS_DIRTY_UPDATE: precise` とは合わない (未修正、記録のみ)。
     - 【済】(2026-11-14、ユーザ承認) FS dirty の宣言の食い違い: DUT は FP の FU の全 op、FP の load、FP CSR の書込みで FS を Dirty にし (§ 不具合表の 10 の決定)、VS は retire か trap した vector op で Dirty にするので、`heliodor.yaml` の `HW_MSTATUS_FS_DIRTY_UPDATE` と `HW_MSTATUS_VS_DIRTY_UPDATE` を `precise` から `imprecise` に直した。この param を読むのは UDB の検証と生成される `rvtest_config.h` の macro (`UDB_HW_MSTATUS_*_DIRTY_UPDATE_*`) だけで、pin した framework の test も test の選択も参照しないので、ELF と gate list は変わらない。Sail の `fflags_dirty_policy` は `Fflags_Dirty_Precise` のまま (DUT は flag を立て得ない op でも Dirty にするので Sail のどの policy とも一致せず、どの ACT の signature もこの差を観測しない)。
  3. V2 GC (SMP): hart ごとの `processor_t` が 1 つのメモリを共有し、retire の順で進める。他の hart の store の見え方は spike で再現しないので、load、LR、AMO の読み値は DUT の値を正として spike のレジスタに入れ、store の値と番地を照合する。N=2/N=4 の SMP boot と litmus で回す。
     - 【済】component `spike_cosim_smp` (`cosim/spike`) を足した。port は `rec` (全 hart の retire lane を連結、hart t の lane l が要素 t × lane 数 + l) と `irq` (hart ごとの `IrqEvent` を連結、その幅で hart 数が決まる) の 2 本で、N=1 の `spike_cosim` はそのまま残し、照合の本体は共有する。shim は 1 つの `simif_t` (DRAM と device の窓) の上に hart ごとの `processor_t` (id = hart 番号 = mhartid) を作る。(a) 順序: サイクルの順、同じサイクルの中は hart 番号の順、hart の中は `order` の順に step する。spike のメモリは retire 順で最後の store を持つが、これは DUT のコヒーレンス順ではない。(b) 他の hart と競合し得る読み: load と LR は record の読み値 (`mem_rdata`)、AMO は rd に返った旧値 (rd = x0 なら add と xor は store の値と rs2 から逆算) を step の前に spike のメモリへ書き、spike にそのまま実行させ、その step が store しなかった byte を step の後で元に戻す。このため rd の値 (符号拡張、NaN-boxing を含む) と AMO の store の値は N=1 と同じ強さで照合され、レジスタを DUT の値で上書きすることは無い。rd = x0 の and、or、min、max は旧値が決まらないので、spike の store が DUT と違うときだけ、DUT の値がその演算で作れる値であることを確かめて DUT の値を採る。上書きしないもの: vector の load (5.15 と litmus は使わない)、page をまたぐ misaligned load の 2 ページ目、ページ表の walk と命令の fetch (retire 順のメモリを読む)。(c) SC: DUT が失敗させた SC は spike の予約を先に捨てる (N=1 と同じ)。DUT が成功させた SC で spike が予約を持っていなければ不一致になる。spike の予約は他の hart の store では消えないが、消えるべき場面では DUT の SC が失敗するので揃う。(d) CLINT と PLIC の読みは hart ごとに DUT の読み値を返し (`mmio_load`)、IPI の msip と timer の書込みは device store として照合する。割込みは hart ごとの `IrqEvent` で N=1 と同じに注入する。SBI HSM の hart start は firmware の命令としてそのまま照合し、特別な扱いはない。(e) どの hart の tohost への store でも全体の照合を止める。boot は SBI shutdown まで照合する。公開 API で埋まらない穴は無かった。`gen_core_tests.py --cosim` は harts > 1 の項目を `spike_cosim_smp` で作る (dmi の項目は引き続き除く。今の list の SMP の項目は `md_dbg4` の dmi だけなので、`run_gc.py` の既定の対象は 354 本のまま)。結果 (W2、すべて不一致 0、cycle 数は cosim 無しと一致): litmus N=2 短縮 982,716 cy、N=2 4,010,267 cy (sim 時間 +17 %)、N=4 5,022,440 cy、coh N=2/N=4、ad、unc、tkt の SMP directed 5 本、N=2 SMP boot 19,382,092 cy (18,649,903 record、割込み 160、sim 時間 +12 %、wall +18 %)、N=4 SMP boot 24,190,865 cy (34,838,627 record、割込み 334、sim 7,938 s = 約 3.0k cy/s)。DUT の読み値を spike のメモリへ書いた読みは N=2 boot で 23 回、litmus N=4 で 127,128 回。hart 1 の spike のレジスタを故意に壊すと hart 1 の record で検出した。`run_gc.py` (354/354) と N=1 の cosim 20 本は分割後も pass、`veryl test` は SPIKE_HOME 無しで 834 pass、cosim の tb は `component type not found` で fail する。
  4. V3 乱数命令列 (GR): riscv-dv の Python 版か自作の生成器で、scalar、FP、V、CSR、特権の遷移、ページ表を混ぜた命令列を作り、GC で判定する。固定 seed の集合をマイルストーンの末に回す。
     - 【決定】(2026-11-15、ユーザ) 生成器は自作の Python (`test/gr/`) にする。調べた既存の生成器はどれも RVV 1.0 と H を乱数の命令列で出せない: riscv-dv (SV 版は Verilator で動くようになったが V は v0.9 の草案で H が無い、Python 版は 2022 年から実質止まっている)、FORCE-RISCV (V 1.0 はあるが H と B が無く 2023-10 から更新が無い)、RiESCUE (RVA23 と H を持つが命令列は乱数で作らない)、AAPG と riscv-torture (V と H が無い)。正誤は GC の spike が判定するので期待値は作らず、合法で決定的な命令列を出すことだけを担う。riscv-dv (Apache-2.0) の trap handler、ページ表、命令列の混ぜ方を参考にする。分け方: 4a scalar (I/M/A/C、F/D/Zfh/Zfa、Zb*、Zicond) と M の trap handler、4b CSR の乱数書込みと特権の遷移 (M/S/U) と Sv39、4c RVV 1.0、4d H (VS/VU と G-stage)。spike と DUT の実装定義の差で偽の不一致が出やすいので、生成器に除外の表を持たせ、RVFI の trace から命令×特権×vtype の網羅を数えて穴を見る (V4 と共有)。
     - 【済 `e69e40a4`、`4ec49ed6`、`0e22c8bc`】4a: `test/gr/gen.py` が seed と長さだけから M-mode の `.S` を作り、pin した elf gcc で arch test と同じ形の hex (DRAM 0x8000_0000、tohost 0x8000_1000) にする。命令は I/M/A (LR/SC、AMO、Zabha、Zacas)、C (Zcb、Zcmop)、F/D、Zfhmin、Zfa、Zba/Zbb/Zbs、Zicond、Zimop、Zicbom/Zicboz/Zicbop、Zihintntl/Zihintpause、全幅の load/store (8 KiB の私有の data 領域、misaligned とページ跨ぎを含む)、前方分岐、上限付きの loop、直接と間接の jump、葉関数の呼び出し、少数のレジスタと 64 byte の窓に絞った依存の密な区間、静的と動的の丸めモード (fcsr の書込み) を混ぜる。x と f の初期値と data は seed から作り、FP は NaN、inf、subnormal、-0 と NaN-boxing の崩れた値を含む。わざと起こす同期例外 (不正な符号化、ecall、ebreak、穴への load/store/AMO と fetch、misaligned な AMO/LR/SC の access fault) は M の trap handler が cause ごとに数えて次の命令 (fetch fault は記録した再開点) へ戻す。出さないものは生成器の `EXCLUDED` に理由付きで置いた (WFI と WRS、counter の読み、device と DM の窓、DRAM の端を跨ぐ misaligned、2^32 以上の穴、自己書換え、LR/SC の再試行 loop、sp/gp/tp/ra の書込み、32 bit を超える符号化、fcsr 以外の CSR 書込みと特権の遷移、V と H)。`test/gr/run_gr.py` が seed ごとに生成と assemble をし、`gen_core_tests.py --cosim` の形の `#[ignore]` wrapper (`test_gc_<core>_gr_s<seed>`) で GC にかけ、objdump から数えた mnemonic の静的な出現数と `MNEMONICS` のうち出ていないものを出す。結果: 既定の集合 (seed 1-50 を 3,000 命令、1001-1003 を 30,000 命令) を含む W2 の seed 1-1500 と長い 13 本がすべて不一致 0 で pass (約 630 万 record)、W4 は seed 1-100 と長い 3 本が pass。sim 時間は 3,000 命令で W2 約 0.4 s、W4 約 1.8 s、30,000 命令で W2 約 4 s、W4 約 17 s。見つかった DUT の逸脱: 共有の decoder が予約された scalar の符号化を通していた (OP-IMM-32 の shamt[5] と未定義の funct3/funct7、OP-32 の未定義の funct7/funct3、FSQRT と FMV.X.W/D、FCLASS の rs2 ≠ 0 と funct3、FMV.W/D.X と FLI の funct3 ≠ 000 (RV32 専用の fmvh.x.d と fmvp.d.x を含む)、H と Q の FMA、BRANCH の funct3 01x、JALR の funct3 ≠ 000、MISC-MEM の funct3 > 010、rd か rs1 が 0 でない ECALL/EBREAK/xRET/WFI)。旧コアと共有の decoder は触らず、新コアの `decode` の合法性に `scalar_rsv` を足して不正命令にした (修正前は 50 seed 中 45 本がこの類で落ちた)。照合側: amocas.q は rd+1 をその場で書くので、rs1 が rd+1 のとき retire 時に読むソースの値は書いた値になる。cosim はその場合だけ rd2 の値と比べる。spike と DUT の実装定義の差による偽の不一致は無かった。修正後: G0 834 passed、W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy (どちらも record 10,417,776、hash 74d4b7982390260f)、litmus N=4 5,022,440 cy で変わらず。
     - 【済 `6d6832d6`、`89227bc5`、`4748b5f4`、`f1ab5a45`、`fcbcdbd9`、`3780d057`】4b: 4a の decoder 修正の回帰として directed の `mv_scalar_rsv` (`test/gates/mv_probe.list`、W2/W4 の `test_*_mvprobe_*`) を足した。予約された各類の代表 22 語 (OP-IMM-32、OP-32、FSQRT/FMV.X/FCLASS、FMV.W.X/FLI、H と Q の FMA、BRANCH 01x、JALR、MISC-MEM、rd か rs1 が 0 でない ECALL/EBREAK/MRET/SRET/WFI、fmvh.x.d) を実行し、cause 2、mtval = 命令、mepc を確かめる。`e69e40a4^` では W2/W4 とも 22 件すべて落ち (tohost 0x3fffff42)、HEAD で pass する。生成器は `gen.py --priv` (`test/gr/priv.py`、`gr_priv.ld`、`run_gr.py --priv` の `test_gc_<core>_grp_s<seed>`) で、M/S/U を区間ごとに移る命令列を作る。S と U は 2-4 個のアドレス空間 (root と ASID が別、時に ASID を共有) の Sv39 か Bare で走る。code は全空間で恒等写像 (S と handler は `.text`、U は `.utext`) で書き換えない。各 mode は gp/sp に 8 KiB の私有の home を持ち、4a の scalar の混合はそこで回す。data の窓は 4 KiB、NAPOT 64 KiB、2 MiB、1 GiB の VA slot で、空間ごとに乱数の R/W/X/U、A/D、予約 bit、misaligned superpage、行き先を持つか無効である。命令列は窓への全幅の load/store/AMO/LR/SC/CBO、PTE の書換えとそれを覆う fence (sfence.vma の 4 形と Svinval の 3 命令)、satp の切替、SUM/MXR、M からの MPRV、窓の page 上の PMP (OFF/TOR/NA4/NAPOT、entry 15 が全域)、M と S の WARL CSR の乱数の読み書き (mtvec/stvec/xscratch は書いて読んで戻す、satp は不正な MODE だけ)、乱数の medeleg (U と S の ecall は同時に委譲しない)、mret/sret/ecall による遷移を混ぜる。M と S の handler は同じ形で、ecall の後の語が 0 なら次へ、それ以外は `gr_desc` の遷移先 (pc、mode、satp、fence) へ移り、fetch fault は再開点へ、窓の load/store page fault は `gr_rtab` の満権限 PTE を書いて fence して再実行する (表が許し、同じ pc の直後でないとき) か飛ばす。menvcfg.ADUE は program ごとに固定、PTE は読まない (Svadu は A の投機的な set を許す)。割込みは入れていない: cosim は DUT が取った割込みを決定的に注入するが、取られる位置が pipeline で決まるので program が seed の関数でなくなる。出さないものは `PRIV_EXCLUDED` に理由付きで置いた (割込みと Sstc、PTE の読み、ADUE の変更、TVM/TSR/TW/MPRV/MDT/SDT/MPV/GVA の乱数書込み、PBMT ≠ 0 と bit 60:59、pointer masking、PMP の L と mseccfg、fence で覆わない PTE 書換え、窓の境界を跨ぐ misaligned、trigger、V と H)。cosim に足した受け入れの差は無い (不一致の報告に DUT の cause と tval を足しただけ)。生成器の誤りで出た偽の不一致が 2 件あった: U の Bare で PTE の store だけが通り fence が不正命令で飛んだ (PTE 書換えを S と M に限った)、ASID を共有する空間に、直前でない空間から切り替えて古い entry が残った (共有された ASID への切替では必ず fence する)。見つかった DUT の逸脱は 2 件: (1) cbo.clean/flush/inval の page 権限が R か W で、MXR の下の実行専用 page を読める page と見ていなかった (Zicbom は load か store が許される page を許す。`xlate_pkg::stage_perm` の CBO を `rd_ok || w` にし、`test_ptw`/`test_ptw2` の参照モデルも直した。directed `mv_cbo_perm`)。(2) pmpcfg に予約の R = 0、W = 1 を書くとそのまま残した (spike と同じく W を落とす `legal_pmpcfg` を足した。directed `mv_pmpcfg_rw`)。結果 (すべて不一致 0): W2 は既定の集合 (seed 1-300 を 3,000 命令、1001-1005 を 30,000 命令) を含む seed 1-1000 と長い 10 本 (約 1,640 万 record)、W4 は seed 1-100 と長い 2 本 (約 173 万 record)。sim 時間は 3,000 命令で W2 約 1.4 s、W4 約 6 s、30,000 命令で W2 約 11 s、W4 約 53 s。4a の既定の集合は修正後も 53/53 pass。修正後: G0 840 passed (834 と directed 3 本 × W2/W4)、W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy (どちらも record 10,417,776、hash 74d4b7982390260f)、litmus N=4 5,022,440 cy、hvlinux 18,611,543 cy で変わらず。残り: 4c RVV 1.0、4d H (VS/VU と G-stage。二段の CBO の権限もそこで見る)。割込み (SSIP の自己 IPI、Sstc) を seed の関数のまま入れる方法は未定。
     - 【済】4c: `gen.py --vec` (`test/gr/vec.py`、`run_gr.py --vec` の `test_gc_<core>_grv_s<seed>`) が RVV 1.0 (構成表の Zve64d、VLEN 128、Zvbb/Zvkb、Zvfhmin、Zvkt) を 4a の scalar の混合に混ぜ、`--vec --priv` (`grvp`) が 4b の M/S/U と Sv39 の命令列に混ぜる。生成器は vtype、vl (fault-only-first の後は不明)、mstatus.VS を追い、追った vtype の下で合法な register group だけを出す (故意の trap を除く)。分岐と loop の本体が vector の状態を変えたら、入口の状態 (vl を確定させてから) に戻す vset で閉じ、VS の変更は分岐と loop の外だけ、葉関数は vector を持たない。命令: vsetvl/vsetvli/vsetivli (SEW 8-64、合法な分数を含む LMUL、ta/tu、ma/mu、AVL の 0、VLMAX 未満、VLMAX、VLMAX と 2*VLMAX の間、2*VLMAX、巨大値、x0 の各形、VLMAX を変える `vsetvli x0, x0` と予約の vtype による vill)、整数、固定小数点 (vxrm の書込みと vxsat の読み)、FP (widening、narrowing、変換、reduction、frm は動的)、mask、permute (slide、vrgather[ei16]、vcompress)、Zvbb/Zvkb、Zvfhmin の変換、load/store の unit-stride、strided (負と 0 の stride を含む)、ordered/unordered の indexed (index は index の EEW と同じ VLMAX の vtype の下で vid/vxor/vsll で作るので値が分かり、互いに重ならない)、segment (規則が許す全 NFIELDS)、whole-register、mask、fault-only-first。M の命令列では一部の access を DRAM の上端に置き、途中の要素の access fault (fault-only-first では vl の切り詰め) を起こす。misaligned の要素は trap する。load/store の直前に要素数未満の vstart を書いて途中から始める。特権の命令列では paged の窓への access が後ろの要素で page fault を起こすと、handler が PTE を直して vstart から再開する (同じ pc と tval が続いたときだけ飛ばす)。MPRV の区間にも vector の access を入れる。どちらの handler も命令を飛ばすときは VS が on なら vstart を読んでから 0 に戻す。故意の trap は、vstart ≠ 0 の算術、SEW 8/16 の vector FP と Zvfh が要る変換、SEW 64 か LMUL 8 の widening、spike も trap する register group の揃いと重なり、mask 付きで v0 を書く op、予約の frm、segment の範囲、読出し専用の vector CSR への書込み、予約の OPIVV/OPIVI/OPMVV の funct6、vill の後の vtype 依存の op、misaligned な index、VS = Off の vector op と vector CSR。VS は Off/Initial/Clean/Dirty の間を移り、特権の命令列の mstatus/sstatus の乱数書込みは VS を変えない。終わりに vector の store が書き得る領域を vl8re64 で読み直す。`run_gr.py` の objdump の数えでは実装した集合の vector の mnemonic (`vec.VEC_MNEMONICS`、643 個) で出ないものは無い。出さないものは `VEC_EXCLUDED` に理由付きで置いた (要素数以上の vstart の load/store、spike が実行する予約の register group: mask 付きの op の v0 を含む source と store の data、vwmacc 系の vd と source の重なり、mask 付き reduction の v0、vill の間の vmv<nr>r.v、source group の最下位でないレジスタに mask を書く op、Zvfh の FP16 算術、重なる unordered indexed store、device 窓への vector access、葉関数の vector と分岐内の VS 変更、load/store の直前以外の vstart 書込み、unit-stride の lumop/sumop と mew の予約符号化、最初の vset より前の vector 命令、mask 付き vfredusum/vfwredusum、access の途中に PMP の境界がある access)。意図して出さない mnemonic は Zvfh の FP16 算術と、実装していない vector crypto (Zvbc、Zvkg、Zvkned、Zvknh、Zvksed、Zvksh) だけである。spike と DUT の実装定義の差 (cosim の受け入れには足さず、生成器の除外にした): reset 時の vtype (DUT は 0、spike は vill)、有効な要素の無い vfredusum (spike は加法の単位元を足して NaN の vs1[0] を canonical にし、DUT は vs1[0] を写す。構成表の `VFREDUSUM_NAN: no_change`)、source group の最下位でないレジスタを vd にする mask 生成 op (spike は illegal、DUT は実行)。見つかった DUT の逸脱は 3 件: (1) vector op の FP scalar f[rs1] を SEW 32 で NaN-boxing の検査なしに下位 32 bit で使っていた (vfmv.v.f、.vf 算術と比較、vfmerge、vfmv.s.f、vfslide1up/down、widening の .vf。`vector_unit` の `fs_val` で上位 32 bit が全 1 でなければ canonical NaN にした。directed `mv_vnanbox`)。(2) VLMAX を変える `vsetvli x0, x0` で vill を立てていなかった (構成表の `RESERVED_VSET_X0X0_VILL_SET: always` に反する。vill の vtype からの x0, x0 も含めて vill にした。directed `mv_vsetx0`)。どちらも修正前は W2/W4 とも fail し (mask 0x1f と 0x5)、修正後に pass する。(3) 未修正: data 側の PMP の検査 (`pmp_check`) は access の先頭の 4 byte の語しか見ないので、access の一部だけに一致する entry があっても fault しない (特権仕様は、一致する entry が access の全 byte に一致しなければ権限に依らず失敗とする。spike はそうする)。directed `test/directed/mv_pmp_span.S` (M-mode の ld/sd/vle64/vse64 が NA4 の entry に後半だけ一致) は W2/W4 とも sub-case 1-4 で fail するので gate list に入れていない。直すには misaligned の分割と CBO を含めた PMP の検査の形を決める必要があり、scalar の LSU の経路に入るので報告に留めた。特権の vector の命令列は PMP の境界を 64 byte に揃えて (NA4 なし) これを避ける。生成器の誤りによる偽の不一致: `PrivGen.g_vmem` の名前の衝突 (vector の access を scalar の窓の access の代わりに呼んだ)、VS を KEEP の bit として 0 に書いていた mstatus/sstatus の乱数書込み (追った VS を書くようにし、葉関数では status を書かない)、vill の間の trapping op が実行される vset を出していた。結果 (すべて不一致 0): W2 は既定の集合 grv (seed 1-500 を 3,000 命令、1001-1005 を 30,000 命令、約 259 万 record、sim 534 s) と grvp (同じ seed、約 969 万 record、sim 1,738 s)、W4 は grv の seed 1-100 と 1001-1002 (約 56 万 record、sim 405 s)、grvp の seed 1-50 と 1001 (約 101 万 record、sim 660 s)。sim 時間は 3,000 命令で W2 grv 約 1.0 s、grvp 約 3.3 s、30,000 命令で約 6 s と約 15 s。4a と 4b の既定の集合は 53/53、305/305 pass。修正後のゲート: G0 844 passed (840 と directed 2 本 × W2/W4)、W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy (どちらも record 10,417,776、hash 74d4b7982390260f)、litmus N=4 5,022,440 cy、W2 の 7.1v boot 20,710,928 cy で変わらず、ACT の vector の suite (vf、vls、vx、zvbb、zvkb、zvfhmin、ExceptionsV*、MisalignV) は W2/W4 とも 2,391/2,391 pass。残り (4d): H (VS/VU と G-stage)、VS/VU での vector と vsstatus.VS、上の PMP の逸脱の修正、割込み。
     - 【済 `8fe34bc0`、`c672029b`】4c の (3) の修正: data 側の PMP を access の全 byte で検査する。`pmp_range_check` (`src/mmu/pmp_check.veryl`) は access の両端 [lo, hi] (同じ 64 B の block の中) を各 entry と比べ、どれかの byte に一致する最も若い entry が全 byte に一致しなければ、特権と権限に依らず失敗とする。NA4 と block より小さい NAPOT は block 内の語 offset でも比べるので、比較器は両端の分だけ増え、優先の選択 (`mvec & -mvec`) は変えていない。単一語の `pmp_check` はその lo = hi の包みにして旧コアの使い方を残した。`mem_pipe` は pass の byte を渡す: 普通の access と AMO/LR/SC/amocas.q はその全 byte、line を跨ぐ access は pass ごとに自分の line の部分 (特権仕様が許す分割で、page 内で line 境界に PMP の境界がある misaligned の access は spike (page で分割) と結果が違いうる)、CBO は cache block 全体 (CMO 仕様どおり。spike は rs1 の 1 byte しか見ない)、vector は要素ごとの pass なので要素の byte。`ptw` の PTE の読み書きは 8 byte で検査する。walk の最終 PA の検査は先頭の語のままだが、それが拒否なら全 byte の検査も拒否なので、成功した walk の後の再発行の pass が全 byte で判定する。fetch は 4 B の granule ごとの検査で、granule の中に PMP の境界は無く、跨ぐ命令は両方の granule を見るので、同じ欠陥は無い。directed `mv_pmp_span` に amoadd.d、lr.d、cbo.zero、cbo.clean を足して `mv_probe.list` に入れた。修正前は W2/W4 とも mask 0x1ef (sub-case 1-4、6-9) で fail し、修正後は pass する。GR: `priv.py` は窓の M か Bare の access の一部を 4 B の PMP 境界を跨ぐ整列した dword に置き、窓の CBO は 512 B ごとの先頭の line に置いて、PMP の境界をその line の中に置かない (`PRIV_EXCLUDED`)。`vec.py` の 64 B 揃えの `t_pmp` と `VEC_EXCLUDED` の行は消した。ゲート: G0 846 passed (844 と W2/W4 の `mv_pmp_span`)、ACT の pmp/sv/sm/s/u/exceptions/zicbom/zicboz/h は W2/W4 とも 351/353 (落ちるのは既知の act_h/vucsr_00 と act_sm/mcsr_cntr_00)、hash 124/124、vector の suite は W2/W4 とも 2,391/2,391、W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy (どちらも record 10,417,776、hash 74d4b7982390260f)、litmus N=4 5,022,440 cy、hvlinux W2 18,611,543 cy、W4 16,187,826 cy で、サイクル数はすべて変わらない。GR (W2、不一致 0): 4a 53/53、4b 305/305 (約 515 万 record)、grv 505/505 (約 259 万 record)、grvp 505/505 (約 979 万 record)。生成器の乱数列が変わったので grvp の既定の集合では vsoxseg8ei16.v が出なくなった (grv では出る)。
     - 【済 `1c857ea7`、`cb64e8d1`、`42f04cd3`、`38b7d499`、`6b6a61b3`、`b923317d`、`7ba0ae58`】4d: `gen.py --hyp` (`test/gr/hyp.py`、`run_gr.py --hyp` の `test_gc_<core>_grh_s<seed>`、`--vec` と組み合わせて `grvh`) が 4b の M/HS/U の命令列に VS と VU を足す。guest は VM の中で走る: VM は G-stage の空間 (hgatp Sv39x4、16 KiB の root と VMID、VMID は時に共有) か hgatp Bare で、VM ごとに 1-2 個の guest 空間 (vsatp Sv39、root は guest 物理の上) を持つか vsatp Bare で走る。G-stage は code と data/表/pool の領域を恒等に写し、窓の page には乱数の権限 (時に別の窓 page) を与え、4 GiB より上 (root index 4-2047) に 1 GiB、2 MiB、4 KiB、NAPOT の leaf の領域を置いて窓に写す。guest の level 0 の leaf は窓、その高い領域、G-stage が写さない GPA、2^41 以上の GPA のどれかを指す。VM の guest 表の page の一部は G-stage の leaf を制限し (無効、R のみ、U なし、A なし)、VS-stage の walk の暗黙の access に guest-page fault を起こす。handler は M、HS、VS の 3 つで 4b と同じ形 (ecall の後の語が gr_desc の遷移先 (pc、mode、V、satp、vsatp、hgatp、fence) を指す、fetch fault は guest-page fault も含めて再開点へ戻る)。page fault は trap が GVA を報告すれば vsatp、さもなければ satp を鍵に gr_rtab から直し (U 版か S 版かは MPV/MPP か hstatus.SPVP で選ぶ)、guest-page fault は htval/mtval2 の GPA と hgatp を鍵に gr_gtab から直して hfence.gvma する。medeleg は乱数だが U、HS、VS の ecall を全部は委譲せず M に戻れるようにし、hedeleg も乱数。命令列に足したもの: HS、M、U (hstatus.HU) での hlv/hlvx/hsv (SPVP、SUM、MXR は乱数、hlvx は code と窓)、G-stage PTE の書換えと hfence.gvma の 4 形か hinval.gvma の列、hfence.vvma と hinval.vvma、M からの MPRV+MPV (vector の access を含む)、H と VS の CSR の乱数の読み書き (hstatus、hedeleg、hideleg、hvip、hcounteren、henvcfg、hstateen0、htval、htinst、mtval2、mtinst、vsstatus、vsepc、vscause、vstval、vsip、書いて戻す vstvec、vsscratch、hgatp、vsatp)、x0 への counter の読み (mcounteren、scounteren、hcounteren による illegal と virtual)、mstatus.TVM/TSR/TW を立てた HS の窓と hstatus.VTVM/VTW/VTSR を立てた VS の窓 (その bit が trap させる命令だけを置く)、VS/VU の CBO (henvcfg と senvcfg)、xRET と WFI の trap (U、VU、窓)、mstatus と vsstatus の FS の変更、`--vec` では mstatus.VS と vsstatus.VS の両方の追跡 (VS handler は mstatus.VS を読めないので M/HS が gr_vsm に書く)。割込みは software で立てる保留 bit (M の mip.SSIP、HS の sip.SSIP と hvip.VSSIP/VSTIP/VSEIP、VS の vsip.SSIP) だけを使う: 全体の enable を立てた短い窓で取らせるか、enable と保留を残して次に下位の mode に入ったところで取らせ、handler が保留 bit と enable を消して割り込まれた命令に戻る。どこで取られても handler は透過なので program は seed の関数のままで、cosim は DUT が取った位置で spike に取らせる。そのため mstatus.MIE/SIE/MPIE/SPIE と vsstatus.SIE/SPIE は乱数の書込みでは 0 に保つ (遷移の列の途中で取られると xepc を上書きする)。cosim は 1 行の coverage (trap を元の mode、取る level、cause 別に、割込み、mode の遷移) を出し、`run_gr.py` が seed で合計し、`--hyp` では H の cause (10、20、21、22、23) と 16 通りの mode 遷移で届かないものを出す。出さないものは `HYP_EXCLUDED` に理由付きで置いた (x0 以外への counter の読み、software 以外の割込み、上の enable の乱数書込み、窓の外の hie/vsie 書込みと VS に委譲した VSTI/VSEI、窓の外の VTVM/VTW/VTSR/TVM/TSR/TW、hgeie と VGEIN (GEILEN 0、spike は 31)、henvcfg.STCE/PMM/DTE と HUPMM と vstimecmp、ADUE の変更、PTE の読み、VS と handler 以外での guest PTE の書換え (hfence.vvma は hgatp の VMID しか覆わない)、trap しない WFI、葉関数の xRET と H の状態変更、hcontext)。見つかった DUT の逸脱は 5 件で、どれも directed を `mv_probe.list` に足し、修正前は W2/W4 とも fail、修正後は pass する: (1) vsip.SSIP の書込み (HS/M からの vsip、VS からの sip) が hideleg.VSSI に依らず hvip.VSSIP を書いていた (`csr`、`mv_vsip_dlg`、修正前 0x742)。(2) vfslide1up/down.vf を permute の unit で実行し、vector FP として SEW 8/16 で illegal にしていなかった (`vector_unit` の `fp_op`、`mv_vfslide_ill`、修正前 0x342)。(3) guest の TLB entry は二つの leaf の小さい方の level なので、G-stage の 4 KiB の leaf の上の VS の superpage は 4 KiB の片に分かれて入るが、VS の SFENCE.VMA (HFENCE.VVMA) の VA 指定は entry の level で比べていたので、rs1 の page 以外の片が残った (`TlbFill` に第一段の leaf の level `slvl` を足し、guest entry はそれで比べる。hit と miss は変わらない。`mv_vvma_split`、修正前 0x142)。(4) HLVX は PMP (と PMA) の read と execute の両方を要する (H 仕様) が、DUT は read だけを見ていた (`mem_pipe` に execute の検査を足した。`mv_hlvx_pmp`、修正前 mask 0x6)。(5) MPRV+MPV の vector access の misaligned の要素で trap しても mstatus.GVA を立てていなかった (VU の memory adapter が自分で作る record。`mv_vmis_gva`、修正前 mask 0x3)。生成器の誤りによる偽の不一致は、M からも呼ばれる葉関数に置いた mret が M で実行された件 (葉関数では xRET を出さない) だけだった。cosim に足した受け入れの差は無い。結果 (すべて不一致 0): W2 は既定の集合 grh (seed 1-400 を 3,000 命令、1001-1005 を 30,000 命令) 405/405 (約 1,127 万 record、sim 2,272 s) と grvh (同じ seed) 405/405 (約 1,214 万 record、sim 2,762 s)、W4 は grh の seed 1-100 と 1001-1002 で 102/102 (約 292 万 record、sim 1,251 s)、grvh の seed 1-50 と 1001 で 51/51 (約 167 万 record、sim 1,030 s)。既定の集合では H の命令 (hlv/hlvx/hsv の 13 個、hfence.vvma/gvma、hinval.vvma/gvma) と H の cause (grh で 10 が 1,028 回、20 が 359、21 が 1,636、22 が 23,905、23 が 2,556) と 16 通りの mode 遷移がすべて出て、割込みは M 287、HS 209、VS 175 回取られた。4a/4b/4c の既定の集合は修正後も 53/53、305/305、505/505、505/505 pass (gen/priv/vec の出力は byte 単位で変わらない)。修正後のゲート: G0 856 passed (846 と directed 5 本 × W2/W4)、W2 GL-B 14,570,718 cy、W4 GL-B 12,262,946 cy (どちらも record 10,417,776、hash 74d4b7982390260f)、litmus N=4 5,022,440 cy、hvlinux W2 18,611,543 cy、W4 16,187,826 cy でサイクル数はすべて変わらない。ACT の h/sv/s/sm/u/exceptions/pmp/zicbom/zicboz は W2/W4 とも 351/353 (落ちるのは既知の act_h/vucsr_00 と act_sm/mcsr_cntr_00)、hash 124/124、VU を触ったので vector の suite も回して W2/W4 とも 2,391/2,391。残り: timer、Sstc、PLIC、guest 外部割込みのように DUT の pipeline が取る位置を決める割込みは入れていない (cosim は注入できるが、program が seed の関数でなくなる。入れるには handler を完全に透過にした上で、割込みの到着を DUT の外から決める仕組みか、取った位置に依らない検査が要る)。GEILEN 0 と spike の 31 の差、hcontext は spike の公開 API で合わせられないので出さない。
  5. V4 カバレッジ (GCV): RVFI の trace から命令×特権、trap の cause、CSR、vtype の格子などを集計し、GV の構成で Verilator の line/toggle カバレッジを取る。記録のみ。
     - 【済 `65074b97`、`4177f8e6`、`53f3ae0f`、`e3d39182`、`0ae31433`】機能カバレッジは spike cosim の component が `HELIODOR_COV_DIR` のあるときだけ照合した record の key (命令語 × mode × trap、vector の命令語 × vtype × vl の類、memory access の類 × 実効 mode × 第一段と G-stage の MODE × misaligned/page 跨ぎ、SC の成否、trap の cause × 元の mode × level) を数えて JSON に書き、`test/gates/cov_report.py` が集めて命令名を pin した objdump で付ける。代金は N=1 boot の sim 時間で揺れの中 (+0.9 % から -6.3 %)。集合は W2 の gc (arch と directed、366 本)、ACT4 の全 suite (3,738 本)、GR の既定の集合 6 種、N=1 の 5.15/6.6/7.1/7.1v boot で、計約 1.65 億 record、すべて不一致 0。宇宙は GR の表と実装済みで生成しない命令 (982 個)、`csr_exists` (217 個)、構成の委譲の規則から作った例外 147 組と割込み 69 組、類ごとの合法な SEW × LMUL (316 cell)、memory の類 × mode × 翻訳 (138 組)。結果: 命令 981/982 (残りは dret)、命令の類 × mode の穴 0、例外 147/147、割込み 69/69、CSR 217/217 に access (書込み/set/clear の無いもの 19 個)、vtype 316/316 (ta/ma と vl の類もすべて)、memory 138/138。穴は 2 本の directed で埋めた: `mv_csr_rmw` (pmpcfg/pmpaddr/tselect/srmcfg/scountinhibit の set と clear)、`mv_mei_modes` (M 外部割込みを 5 つの mode から、VSEI を VU から VS へ。`irq=0x3e`)。宣言したもの: dret と dcsr/dpc/dscratch (Debug Mode の gate は cosim の外、native の G0 と GD4)、Smcsrind の間接 CSR の書込み (`mi_csrind` は spike-gap、native の G0)、segment の mnemonic の一部 × VS/VU (標本の偏り、類 × mode と類 × 翻訳は埋まっている)、leaf の page の大きさ (spike の API が出さない、GR が構造として作る)。構造カバレッジは `sim/verilator/run_cov.py` (Verilator 5.050、`-O1`、line と toggle) で、arch の top に `run_gc.py` の list の 365 本と ACT の各 suite の 1/12 (372 本、計 737 本、38.1M cycles、2,833 s) と、5.15 N=1 boot (14,617,653 cycles、5,420 s) を回し、line 91.4 %、toggle 74.5 % (tb と V14 を除く)。低い module の理由は、VU だけが使う `fpu_wrap` の scalar 専用の op、Verilator が関数の case の `return` を数えない分、64 bit の CSR と address の上位 bit、N=1 の bus の他 hart 側、Debug Module (DMI の gate は集合の外)。RTL の不具合は見つからなかった。`mv_pmp_span` は cosim で spike の CBO の PMP の検査と違うので `run_gc.py` の SPIKE_GAPS に足した。G0 860 passed、0 failed。報告は `.build/cov/` と `.build/cov_rtl/` (gitignore)、再現は `cov_report.py run` と `run_cov.py`。表と穴の一覧は検証計画 §9.11。
  6. V5 公式 litmus (GLT): RISC-V の litmus テスト群を bare-metal にし、N=2/N=4 の W2/W4 で回して herd のモデルが許す結果と照合する。
     - 【済 `927bd152`、`e3db6356`】litmus-tests-riscv (`08728edc`) と herdtools7 7.58 (`1ca343e1`) の herd7 を `toolchain/fetch.sh glt` で取得、build する (pin は `versions.env`、clone と binary は gitignore)。許す結果は pin した herd7 の `riscv.cat` が出す最終状態の列で、suite が持つ herd の結果と hash が同じ 3,384 本で一致した。`test/glt/conv.py` が 20 本ずつの test を 1 本の bare-metal program にし (全 hart が M-mode、反復ごとに hart 0 が location を戻し、sense 反転の barrier、hart ごとの LFSR の遅延、thread の命令をそのまま実行、観測するレジスタと最終のメモリ値を hart 0 が許す状態の key の表で数え、表に無い key を禁止された結果として数えて最初の値を残す、終わりに UART に表を出して tohost)、`test/glt/run_glt.py` が `#[ignore]` の wrapper (`test_<core>_glt<N>_c<i>`、gitignore) を作って 1 回の `veryl test` で走らせ、herd の状態に戻して照合する。1-2 thread の test は N=2、3-4 thread は N=4 で回す。除外 (理由付き): Zalasr の `lw.aq`/`sw.rl` を使う 3,406 本 (未実装)、64 bit の mixed-size 9 本 (herd の `-variant mixed` が値を 32 bit で持つ)、配列の location と herd が拒否する misaligned 16 本、filter 節 8 本、herd の構文 2 本と unrolling 上限 1 本、観測なし 1 本、重複 455 本。Ztso と Zacas の test は suite に無い。陰性の対照 (許す集合から状態を抜いた program) は禁止として検出して fail した。結果は禁止された結果 0、trap 0: 既定の集合 (小さい family と手書きを全部、大きい生成 family を 16 本に 1 本、N=2 460 本、N=4 173 本、100 回) は W2 N=2 wall 307 s、W2 N=4 960 s、W4 N=2 1,259 s、W4 N=4 2,232 s。full (N=2 1,794 本を 100 回、N=4 2,247 本を 50 回) は W2 N=2 966 s、W2 N=4 2,698 s、W4 N=2 3,397 s、W4 N=4 6,785 s (4 構成で約 3.8 h)。許すが未観測の状態は記録のみ (W2 full で N=2 11,165 状態中 5,969、N=4 43,436 状態中 25,343)。BASIC_2_THREAD の古典 6 本で出る弱い結果は SB だけである。表と再現の手順は検証計画 §9.12。
- 【決定】(2026-11-14、ユーザ) 照合の tb は本体の tb に置き、component の manifest を commit して、spike の無い環境でも `veryl check` と `veryl build` が通るようにする。spike が要るのは照合の tb を走らせるときだけである。(手順 2 の最初に確認、`eab30a25`) veryl は component の crate に置いた `veryl.manifest.json` を読むので、spike も build 済みの成果物も無い環境で `veryl check` の解析は通り、`veryl test` は照合の tb を除いて通る (component の build の失敗は `[ERROR]` の行を出すだけで、照合の tb は `component type not found` で fail する)。shim の port や parameter を変えたら manifest を作り直して commit する。
- 【決定】(2026-11-14、ユーザ、同日改訂) spike への入力は、まず公開 API (`mip` の backdoor 書込み、自前の `simif_t` の `mmio_load`、`wfi_as_nop` などの設定) だけで組む。それでも埋まらない穴 (例: trap で retire しない step を minstret で判定する回避) が残ったときに限り、`toolchain/` に置く最小のパッチで足し、`fetch.sh` が pin した commit に当ててから build する。改訂の理由: 試作の後で、外から与える口が公開 API にあると分かった (手順 0 の (b) の訂正)。
- MS の後: riscv-formal を V1 の RVFI につなぐ (V6)。【決定】(2026-11-24、ユーザ) Phase 15 では行わず、後に回す。
- 【MS へ引き継ぎ (2026-11-19)】cbo.clean/flush/inval を no-op にした決定 (§5.5、§5.9、§L.3) の前提「プラットフォームは完全に coherent」を撤回した。GC (spike) は CMO をメモリの no-op として照合するので、MV のゲートはこの穴を見ない。記録と設計案は §MS。
- 出口条件: 上の表の MV の行。
- 【MV の出口条件の判定】(2026-11-19) 充足。2026-11-20 にユーザが MV の完了を承認した。出口の gate を最終の RTL で W2/W4 について回した。表と数値は検証計画 §9.13。
  - GC (機能、必須): arch と directed は W2/W4 とも 366/366、ACT4 の全 suite は W2 3,735/3,738、W4 3,734/3,738 (fail は既知の DUT の GA の fail で、照合の不一致は無い)、N=1 の 5.15/6.6/7.1/7.1v と hvlinux は W2/W4 とも pass。不一致はすべて 0 で、cycle 数は native と一致した。W4 の boot、hvlinux、SMP の照合の tb は `tb/test_cosim_spike_w4.veryl` に足した (`7caeedd5`)。SMP (litmus N=2/N=4、coh/ad/unc/tkt、5.15 の N=2/N=4) も W2/W4 とも不一致 0 (W4 の N=4 boot は 32,586,697 record)。充足。
  - GR の固定 seed の集合 (機能、必須): `test/gr/fixed.list` (生成器 `7ba0ae58`、手順 4a-4d の既定の集合と W4 の部分集合、12 行 2,689 本、record の合計を記録) と `run_gr.py --fixed` を足した (`22868792`)。全行が不一致 0 で pass し、約 4,961 万 record。充足。
  - GLT (機能、必須): 手順 6 で禁止された結果 0 (§9.12)。充足。
  - M6 の gate が MV の前と一致 (機能、必須): G0 862 passed (860 と RVFI の検査 2 本)、GL-B は W2 14,570,718、W4 12,262,946 cy で record 10,417,776 と hash `74d4b7982390260f` まで一致、GB1 (W2/W4 の 4 本)、GB2 (5.15)、GT4、GH、GA/GL-C、bench、GB2 (7.1)、GB4 (W2 24,190,865、W4 21,837,182) は §9.9/§9.10 と同一。GB2 (6.6) は W2 46,950,222、W4 61,051,721 で §9.9 (46,941,211 / 61,047,678) と違うが、§9.9 の値は M6 の LQ の修正 (`52de079e`) の前のもので、M6 の完了 (`1e1cf1b0`) を回し直すと両 hart の hash まで同じだった。MV の RTL の変更 (scalar_rsv から GVA まで) はどの gate の cycle 数も record 列も変えなかった。充足。
  - RVFI (構造): riscv-formal (`c992aa61`) の定義と信号ごとに比べた。標準の信号は一致した。FP の提案の `rvfi_frs*_rvalid`/`rvfi_frd_wvalid` と `rvfi_csr_fcsr_*`、仮想記憶の提案の `rvfi_csr_satp_*` を足し、`rvfi_adapter_chk` は record も source も見なかった run を fail にするようにした (`e9c64cdb`)。差として宣言するもの: 名前付き CSR の port は op 自身の Zicsr access だけを出し、trap の入口、xRET、FP の flag の累積、別の view からの更新を出さないので、riscv-formal の CSR の一貫性の検査はそのままでは使えない (riscv-formal をつなぐ V6 で扱う)。PTE と `rvfi_pc_paddr` は出さない。充足 (宣言付き)。
  - cold-reader gate (構造): 新しい module と component、生成器、runner を読み、コメントの誤り (pmp_check のヘッダと全 OFF の記述、platform.rs の Svrsw60t59b の記述など) と em-dash を直した (`ece68b61`、コメントだけ)。充足。
  - GCV (構造): 手順 5 で記録済み (§9.11)。充足。
  - PMP の全 entry が OFF のとき S/U の access を通す逸脱 (cold-reader gate の途中で `mv_pmp_off` が見つけた、旧コアからの `pmp_check` の差): 2026-11-19 のユーザの決定で直した (一致しない S/U の access は常に fault、reset 値は 0 のまま、S/U に降りる firmware と test が全域の entry を書く。`f145cfb5`)。gate と cycle 数は検証計画 §9.14。
  - 推奨: MV の出口条件は、必須の 4 項目と構造の 3 項目を満たす。PMP の全 OFF の逸脱は上のとおり直した。

### MS: 合成可能性

- 目標: 新コアと SoC のすべての配列を、実在する記憶素子 (SRAM マクロ、FF で作るレジスタファイル、FF) に対応する形にし、FPGA と ASIC の合成が通ることを機械的に確かめる。M6 の後に置く (D12)。D14 で MV を間に入れたので、MV の後になる。
- 作業の順序:
  1. 棚卸し: 新コアと SoC の全配列について、容量、読みと書きのポート数、読みが同期か組合せか、リセットの有無を一覧にする。旧コアの `doc/sram_inventory.md` の分類を出発点にする。
  2. 分類の規則を決める: SRAM マクロ (1RW か 1R1W、同期読み、リセット無し)、レジスタファイル (多ポートの小さい配列。FF と書き込み decoder で作る、§5.15)、FF。閾値 (どの容量から SRAM でなければならないか) はここで決める。
  3. 規則に合わないものを直す。既知のもの: L2 のデータ配列 (P3.b の `L2_READ_1R1W` の完成と、merge の組合せ読みと RMW の読みの撤去)、mem_ctrl の書き込みバッファ (非同期リセット付きの配列)、rename のチェックポイントの配列。
  4. ゲートを足す: Vivado の out-of-context 合成 (N=1 W2 の SoC、L2 を含む) の完走と、使用量と RAM の推論結果の記録。Design Compiler で SRAM をブラックボックスにした合成を足すかは手順 2 で決める (【決定】(2026-11-20、ユーザ) 足す)。周波数は参考値として記録し、出口条件にしない。
- 出口条件: 上の表の MS の行。
- 【MS の出口条件の判定】(2026-11-23) 充足。2026-11-23 にユーザが MS の完了を承認した。判定は `fdecbf9f` で行い、表と数値は検証計画 §9.22。
  - M6 の全ゲート (機能): W2 と W4 で G0、GL-B、GB1 (4 本)、GT4、GB2 (5.15、6.6、7.1)、GB4、GH、GA/GL-C、bench を回し、すべて pass。GL-B は W2/W4 とも record 10,417,784、hash `60e504ab77211f61` で MS の前と一致。cycle が変わったのは PMP の修正、CBO、BTB、L2 の作り直しの 4 つだけで、理由は §9.22 の梯子の表。充足。
  - 棚卸し (構造): `doc/phase15_ms_inventory.md` §1 を `fdecbf9f` のソースから取り直し、全行が規則に合うことを確かめた (§3.1)。照合で見つけた 2 つ (`dcache_bank` の bit の mask の RMW、LQ/SQ/SB の payload のリセット付きの書き) は直した (`89b9114a`、`fdecbf9f`、cycle は不変)。充足。
  - Vivado (構造): L2 込みの N=1 W2 SoC (`soc_w2_l2`) が 33 分で完走。S の配列は L2 のデータと tag、L1I のデータ、BTB が block RAM (BTB の tail は URAM)、`dcache_bank` が分散 RAM (深さ 64 で行が広いので Vivado が選んだ。記録した例外)。閾値を超える配列の FF への展開と推論の失敗は 0。充足。
  - 大きさ: W2 SoC (L2 を black box) は MS の前から LUT −27.3 %、FF −25.0 %、W4 core は LUT −25.0 %、FF −24.8 % (`doc/phase15_ms_logic.md` §8.15)。
  - Design Compiler の合成は出口条件に含めない (ユーザが同意)。S2 は測定の結果入れない (2026-11-23、ユーザ)。C1 の残りと L は入れない。I は繰り延べ、J と W1 は保留、D-5 は調査だけ。
- 記録: Vivado は sandbox の中ではライセンスの取得で abort するので、sandbox の外で走らせる。veryl が出す `core_types` は tb の構成パッケージ (`cfg_bad`、`cfg_w4_sb8`) も参照するので、合成のファイル一覧にそれらを含める。

- 【手順 1、2 の成果物 (2026-11-20)】棚卸しと分類規則の案は `doc/phase15_ms_inventory.md`。要点: 記憶の配列は 263 個 (`v14` を除く)。規則案は S (SRAM マクロ: 1RW/1R1W、同期読み、リセット無し、リセットの無い `always_ff` で書く)、R (FF のレジスタファイル: payload はリセットしない)、F (FF) の 3 区分で、閾値は T_S = 16 Kbit (これ以上で深さ 64 以上は S が必須)、T_R = 4 Kbit (S を推奨する帯)。違反は V1-V9: L2 のデータ配列 (V1)、L2 の tag と 4 組の複製 (V2、C/L 読みで T_S を超える。MS で最大の変更)、BTB の valid (V3、16/20 Kbit の F)、icache のデータの way 選択 (V4)、rename の checkpoint (V5)、mem_ctrl の書き込みバッファ (V6)、ROB の payload (V7) と dcache の tag 複製 (V8) のリセット付きプロセスでの書き込み、PRF と VRF の payload のリセット (V9)。新しい発見は、新しいフロントエンドの BTB (W4 で 1.22 Mbit) が L2 のデータ (1 Mbit) より大きいこと (旧コアの棚卸しには無い)。Vivado 2021.2 と Design Compiler X-2025.06-SP2 はどちらも sandbox の外で使える。
- 【決定】(2026-11-20、ユーザ) 判断待ちだった項目は、すべて推奨どおりに決めた (棚卸しの各節にも記録した):
  1. 閾値と単位: T_S = 16 Kbit (深さ 64 以上) は S が必須。4-16 Kbit は S にすべきで、R に残すなら理由を棚卸しに記録する。単位は配列 1 個 (index 空間が 1 つで口の組が 1 つ)。
  2. 出力がレジスタにしか入らない組合せ読み (`C/R`) は同期読みとして数える。
  3. L2 の tag (V2): 案 a。L2 の tag の lookup をパイプラインにし、tag と directory を way ごとの 1RW の SRAM 1 個にまとめる。
  4. VRF (V9): リセットを消す。ゲートで初期状態の差が出たら tb から初期化する。
  5. F 区分の LQ/SQ/SB の payload の書きも、リセット付きのプロセスの外に移す。
  6. 手順 4 のゲートに Design Compiler の合成 (S 区分の配列を black box にする) を足す。
  7. CBO: 下の案 A を採り、L2 の作り直しより前に入れて、CBO のテストを L2 の作り直しのゲートにする。V1-V9 は CBO の後に着手する。

#### CBO (cbo.clean/flush/inval) の実装【案 A で決定し実装 (2026-11-20)】

- 前提の撤回 (2026-11-19、ユーザ決定): cbo.clean/flush/inval を「翻訳と権限検査だけの no-op」にした決定 (§5.5 の OpClass 表、§5.9、§L.3) は、「プラットフォームは完全に coherent」を前提にしていた。この前提は成り立たない。AXI の先の DRAM を直接読む観測者 (利用者のデバッガのメモリダンプ。SBA を通らない) は coherence の外にいて、store の後に cbo.flush しても、line が dcache に dirty のまま残るので古い値を見る。DMA 機器を AXI の先に置く場合も同じである。ユーザは MS の中で直すと決めた。
- 再現 (`tb/test_cbo_vis.veryl`、`test/cmo/cbo_vis.S`、`#[ignore]`。修正が入るまでゲートの一覧に入れない): tb が AXI の slave model の配列を直接書き、読む (`boot_soc_harness` の `BD_OPS`)。hart 0 が A に store して cbo.clean、B に store して cbo.flush し、N = 2 では hart 1 が D と E に store して (hart 1 の L1 で dirty)、hart 0 が D を cbo.flush、E を cbo.clean する。tb は 30,000 サイクル目に DRAM を読む (program は 25,000 サイクル目以降に結果を tohost に書き終えている)。結果 (W2 と W4、N = 1 と N = 2 の 4 本): A、B、D、E はすべて元の値のまま (`MISMATCH`)。inval の側は、hart 0 (N = 2 では hart 1 も) が line C、F、G を clean な copy として持った後に tb が DRAM を書き換え、hart 0 が C に cbo.inval、F に cbo.flush、G に cbo.inval をしてから読む。結果: C と F は 4 本とも古い値を読み (N = 1 の tohost = 0xd)、N = 2 では hart 1 が G の古い値を読んだ (tohost = 0x1d)。no-op なので、clean な copy が L1 にも L2 にも残る。どの run も checker は 0、`fell_back: 0`。
- SBA の確認: N = 2 の 2 本は、tb の DRAM 検査の後に DMI の script (`test/debug/dmi/cbo_vis_sba.dmi`) が SBA で A、B、D、E を 64 bit で読む。W2 と W4 のどちらも、4 つとも store した値を返した (`dmi: done fail=0`、`sba_rd=4`)。SBA の読みは §D.11 どおり coherent で、別の一貫性のバグは見つからなかった。SBA の読みは owner の L1 から line を recall し、write-through の L2 を通して DRAM にも書くので、副作用として DRAM が新しくなる (tb の DRAM 検査を SBA の前に置いたのはこのため)。
- 要求する意味 (Zicbom。【要確認】の付いた項目は下の【仕様の確認】で確かめた):
  - clean: line の dirty なデータを、coherence の外の agent が見る点 (この SoC では AXI の先) まで書き戻す。対象はすべての hart の L1 と L2 の copy。line を cache に残すかは実装の自由【要確認】。
  - flush: clean に加えて、すべての coherent な cache から line を解放する。
  - inval: すべての coherent な cache から line を解放する。dirty なデータは捨ててよい。S/U では menvcfg.CBIE (U は senvcfg.CBIE、V = 1 では henvcfg.CBIE も) が 01 なら flush として、11 なら invalidate として実行する。不正命令と仮想命令の判定は decode の既存の検査 (§C.8) が持つ。
  - 順序: CMO は FENCE に対して store と同じに扱われる。この SoC で「外から見える」は、書き戻しの AXI の書き込みが B を受けたことである。§MM.4 は write grant (home が受理した) と DRAM への到達を区別しているので、CMO の完了は B まで待つ。
- 提案する構造 (案 A、推奨):
  1. 発行点: CMO は IO の op と同じく ROB の head で、`o_ordering_empty` (SB が drain 済みで atomic の queue が空、§L.8) を待ってから `io_unit` が出す (§L.13)。retire は CMO の完了 (`wt_done` と同じ形の完了印) を待つ。理由: CMO は稀な op で、head で直列化しても性能に効かない。SB の write-combining (merge は間に別の line があっても古いエントリに入る、§L.8) と CMO の順序を合わせる仕組みが要らない。古い store はすべて dcache に入っており、古い load は完了している。
  2. 自分の L1: `io_unit` はすでに `MemCls::CMO` (自分の copy を落とし、dirty なら writeback buffer に入れ、line が配列にも writeback buffer にも無くなるまで nf slot を持つ。NC アクセスの前置き、§L.13) を出す仕組みを持つ。これを clean/flush/inval の共通の第 1 段に使う (clean も line を落とす。【要確認】が否なら clean だけ line を残す)。dcache は CMO の間、その line の新しい MSHR の割り当てを RETRY(FILL_BUSY) にし、走っている fill があれば終わるまで CMO を待たせる。line を落とすときに dcache の evict event が出るので、§L.6 の CoRR line scan が、その line を先に読んでいた若い load を poison する (inval の前の値を早すぎる load が読んでも replay で読み直す)。
  3. 他の hart と L2 (home): 第 2 段として、D 側の read slot に新しい要求 (`CMO_HOME`、line と種類) を出す。dcache は UNC_READ と同じく PENDING(id) で答え、完了は event で返す。mem_ctrl は SBA の書きと同じ流れで扱う: LOOKUP で、line を所有する L1 (他の hart。自分の copy は第 1 段で落ちている) を recall engine が probe して dirty な copy を WB で持ち帰る (L2 は write-through なので、WB は AXI の書き込みバッファに入る)。flush と inval は残りの sharer をすべて invalidate し、L2 の line を無効にする (sharer を先に落とすので inclusion は保たれる)。最後に、その line に一致する書き込みバッファのエントリがすべて B を受けるまで待ってから grant する。slot は SBA の書きと同じく line を握るので (per-line の直列化)、途中で他の L1 が line を取り直すことは無い。
  4. 完了: home の grant (UNC_DONE に相当する event) で `io_unit` が完了印を立て、CMO が retire する。
  - 案 B (不採用): dcache だけで行い、他の hart の copy は放置する。仕様は coherent な cache の全体に対する操作を要求するので不可。再現の D と E がまさにこの場合である。
  - 案 C (不採用の候補): CMO を SB のエントリとして入れ、drain の順に処理する。commit を止めないが、SB の merge 規則、drain の ack の意味、dcache の drain ポートの全部に変更が広がる。CMO は稀なので得るものが無い。
- inval の意味と CBIE: 推奨は、inval を常に flush として実行する (dirty は書き戻す) こと。理由: 他の hart や他の context の古いデータを露出しない、実装が 1 本で済み CBIE の 01 と 11 を区別しなくてよい、ソフトウェアは invalidate で dirty が捨てられることに依存できない。仕様が invalidate の代わりに書き戻すことを許すかは【要確認】で、許さない場合は inval だけ第 1 段と第 3 段で dirty を捨てる (WB を出さずに落とす) 枝を足す。
- MSHR と coherence protocol との相互作用:
  - MSHR: 上の 2. のとおり、CMO の間はその line の新しい割り当てを止め、走っている fill の完了を待つ。fill の途中で line を落とすことはしない (dcache は fill の victim を launch で落とし、fill 中の way は hit-safe でないため)。
  - recall と write grant の veto: `CMO_HOME` の slot は line を ST_UNCD で握るので、その間の他 hart の RFO や read は accept されない。M4 で MSHR ALLOC が N = 4 boot を livelock させた前例 (`95753c8`) があるので、`CMO_HOME` は 1 hart に 1 本だけとし、前進の論拠 (line を握った slot は recall と B 待ちが有限で終わるので必ず完了する) をモジュールヘッダに書く。
  - SBA: 同じ slot の状態を使うので、SBA と CMO の同時実行は per-line の直列化で順序がつく。
  - LR/SC: line を落とすと自分の reservation が消えうる (evict と同じ)。SC が失敗するだけで、前進は SC の側の規則 (§L.12) が持つ。
- ゲート: (1) G0。`test_w{2,4}_cbo_vis_{1,2}hart` の `#[ignore]` を外してゲートの一覧に入れる。既存の `rv64mzicbo`、`test/cmo/cmo_test.S`、NC アクセスの前置きの CMO (`test_axi_dc_nf_busy`) も通ること。(2) §MM.5 の AXI directed を CMO にも広げる: WR_LAG (B が遅い) で B 待ちの窓を開き、STALL と REORDER でも回す。(3) litmus N = 4。(4) N = 1、N = 2、N = 4 の boot (メモリ系の変更なので N = 4 は必須) と hvlinux。(5) GL-B: 5.15 の DT は Zicbom を広告しないので、record 列と hash は変わらないはずである。6.6/7.1 の DT は広告するが、非 coherent な DMA 機器が無ければ kernel は CMO を実行しない見込み (サイクル数で確かめる)。(6) GC (spike の cosim) は CMO をメモリの no-op として照合するので影響しない。(7) 新しい checker: CMO の完了時に、その line がどの L1 にも dirty で無く、書き込みバッファにも無い (flush と inval ではどの L1 と L2 にも無い) ことを sticky flag で検査する。
- 作業の範囲とリスク: `io_unit` (CMO の 2 段の発行と完了)、`dcache` (nf slot の保持を 2 段に広げ、MSHR の割り当てを止める)、D 側の read slot の新しい要求の種類、`memory_bus`、`mem_ctrl` (新しい slot の要求と B 待ち)、`l2cache` (line を無効にする口。V1/V2 の L2 の作り直しと同時に入れるのが自然)。最大のリスクは mem_ctrl の slot 状態機械で、SMP の livelock の前歴があるので N = 4 boot を毎回の判定にする。
- 【決定】(2026-11-20、ユーザ) 案 A を採る。L2 の作り直し (V1、V2) より前に入れ、CBO のテストを L2 の作り直しのゲートにする。
- 【仕様の確認 (2026-11-20)】上の【要確認】を riscv-isa-manual (`src/unpriv/cmo.adoc`、`src/priv/machine.adoc`、`supervisor.adoc`、`hypervisor.adoc`。2026-11-20 の main) の本文で確かめた。案 A と矛盾する点は無かった。
  - inval を flush として実行してよいか: よい。どのモードでも、CSR の設定によらない。cbo.inval の節の注: "When executing a cbo.inval instruction, an implementation may instead perform a flush operation, since the result of that operation is indistinguishable from the sequence of performing a write transfer to memory just before performing an invalidate operation." CSR の側は flush を強制するだけで、invalidate を強制する設定は無い (menvcfg: "`0b01` -- The instruction is executed and performs a flush operation, even if configured by a mode less privileged than M to perform an invalidate operation." と "`0b11` -- The instruction is executed and performs an invalidate operation, unless configured by a mode less privileged than M to perform a flush operation."。senvcfg と henvcfg も同じ形)。仕様が注で挙げる危険 ("Until a modified cache block has updated memory, a cbo.inval instruction may expose stale data values in memory if the CSRs are programmed to perform an invalidate operation.") も flush では起きない。
  - clean が line を解放してよいか: よい。cbo.clean の節の注: "When executing a cbo.clean instruction, an implementation may instead perform a flush operation, since the result of that operation is indistinguishable from the sequence of performing a clean operation just before deallocating all cached copies in the set of coherent caches." 一般則も "A coherent cache is permitted to allocate and deallocate copies of a cache block and perform read and write transfers" である。
  - 残る制約: clean と flush の後は、次の store まで coherent な cache は memory に書き戻してはならない ("after which no coherent cache is responsible (or permitted) to perform a write transfer to memory until the next store operation has modified the data in the cache block")。flush はすべての cache から line を消すので、古い copy が後から書き戻されることは無い。
  - CBIE: 3 つの envcfg の CBIE は WARL で、"The encoding `0b10` is reserved."。`00` の扱いは cmo.adoc の擬似コードのとおり: `((priv_mode != M) && (menvcfg.CBIE == 00)) || ((priv_mode == U) && (S-mode supported) && (senvcfg.CBIE == 00))` が不正命令、そうでなく `((priv_mode == VS) && (henvcfg.CBIE == 00)) || ((priv_mode == VU) && ((henvcfg.CBIE == 00) || (senvcfg.CBIE == 00)))` が仮想命令例外。hypervisor.adoc: "When V=1, if the CBO.INVAL instruction is not HS-qualified, it raises an illegal-instruction exception. If the instruction is HS-qualified and the `CBIE` field is set to `0b01` or `0b11`, the instruction is enabled for execution; otherwise, it raises a virtual-instruction exception." decode の既存の検査 (`rename/decode.veryl` の `cbo_ill` と `cbo_vill`、不正命令が優先) はこの擬似コードと一致し、`legal_envcfg` は `0b10` の書きで古い値を残す。`01` と `11` の違い (flush か invalidate か) は、すべてを flush で実行するので区別しない。RTL の変更は要らなかった。
- 【MS で実装 (2026-11-20)】構造は案 A のとおりで、3 つの命令はどれも flush を行う。
  1. 発行と retire: `sq` は cbo.clean/flush/inval のエントリを、address と data が揃い例外が無ければ head で `io_unit` に渡す (NC の store と同じ offer。page の属性で cacheable でない CBO も CMO として扱う。修正の前は、Svpbmt の NC/IO の page の CBO が NC の store と見なされ、`io_unit` が STORE_WT を出しえた)。`io_unit` は ROB の head で `ordering_empty` と atomic の空を待ち、`MemCls::CMO` (自分の copy) の後に `MemCls::CMO_HOME` (home) を出す。`CMO_HOME` を出した時点で op は started になる (§5.13.1。以後 kill されず、割込みと Debug Mode の入場は完了を待つ)。完了 (UNC_DONE) を `sq` に返し (`retire_ok` は CBO の完了を要する)、CBO は retire する。
  2. 第 1 段 (dcache の nf slot の `CMO`): MSHR のエントリがその line を持つ間 (走っている fill) は待ち、その後で自分の copy を落とす。dirty なら writeback buffer に入れ、書き込み channel が受理するまで slot を持つ。SB は発行の条件で空である。
  3. 第 2 段 (`CMO_HOME`): dcache は UNC_READ と同じく nf slot を持って PENDING で答え、read channel を取って D の slot に単発の要求を出す (`o_memr_cmo`、SoC の `mc_cmo`、mem_ctrl の `i_hcmo`)。mem_ctrl の slot は LOOKUP で、line が owned なら recall engine で持ち主 (自分の hart でもよい) を probe し、dirty な copy は WB として書き込み buffer に入る。owned でなくなり、そのサイクルにその line への書き込みが無く、listed な sharer がいれば inv の口が取れたサイクルに、listed な sharer をすべて invalidate し、L2 の line を directory ごと無効にし (`l2cache.i_cinv_v`、c-port の line)、その line の書き込み buffer のエントリ (そのサイクルに B を受けるものを除く) を記録して ST_UNCD に移る。記録したエントリがすべて B を受けたら 1 サイクル grant し、dcache が UNC_DONE を出す。slot が line を持つ間は per-line の直列化で他の slot はその line を accept できないので、どの cache も grant の前に line を取り直さない。
  4. MSHR: nf slot が `CMO` か `CMO_HOME` を持つ間、その line の miss は MSHR を確保せず、新しい理由の RETRY(CMO_BUSY) で答える (要求者は待たずに再発行する)。案 A の「RETRY(FILL_BUSY)」は使えなかった: FILL_BUSY を受けた LQ、ptw、atomic_unit は fill の終わりの event を待って止まる (`ParkWhy::BUSY`) が、CMO の間は fill が走っていないので起こす event が来ない。最初の実装はこれで ACT4 の `exceptions/Zicbo{S,Sm,U}_00` を hang させた (store、CBO、同じ line の load の並びで、若い load が CBO の間に BUSY で止まったまま)。2 つの段の間の数サイクル (`io_unit` が HEAD の slot を取り直す間) は止めていない。その窓で若い load が line を取り直しても、directory に載るので第 2 段がその copy も invalidate し、invalidate の coherence event がその load を poison する (§L.6 の CoRR の scan)。
  5. 前進の論拠 (mem_ctrl のヘッダ): `CMO_HOME` は 1 hart に 1 本 (D の slot と nf slot が 1 本ずつ)。recall と inv の口の待ちは uncached 読みと RFO の待ちと同じく有限で、記録した書き込みは FIFO の順に B を受ける。再試行の環は無く、新しい調停も足していない (inv の口の要求は RFO の lookup と同じ最下位の優先度を使う)。
  6. checker: dcache の `CHK_DC_W` の bit 9 (`CMO_HOME` の完了のサイクルに自分の配列か writeback buffer にその line がある)、mem_ctrl の `o_chk` (line を invalidate してから grant までに、他の slot がその line で動いた、L2 に install された、directory に足された。SoC は hart 0 の `o_core_chk` の最上位の bit に入れる)。`test_cbo_vis` は、hart 0 が CBO を retire したサイクルにその line の DRAM の値を検査する (`BdOp.cbo`)。B を待たずに grant する変異はこの検査で WR_LAG の下で落ちることを確かめた。
  7. 観測: `IoPerf.cbo` (CBO の完了)、`McPerf.cmo` (`CMO_HOME` の grant)。
- I-cache: I-cache の copy は directory に載らない (I-read は sharer を足さない) ので CBO の対象にしない。命令の書き換えは FENCE.I が持つ (§F.10)。
- spike の cosim (GC) が見られないもの: component は CBO をメモリの no-op として照合する (record に store が無い)。spike のメモリは DUT の coherent な値と同じなので、CBO の後の load の値で照合は崩れない。照合で見えないのは coherence の外の観測者から見た結果 (CBO の完了の時点で DRAM が更新されたか、L1 と L2 から line が消えたか) で、それは `test_*_cbo_vis_*` の backdoor の検査が持つ。

#### L2 の作り直し (V1、V2、C、V6)【実装 (2026-11-21)】

棚卸し (`doc/phase15_ms_inventory.md`) の V1 と V2 (案 a、2026-11-20 のユーザ決定)、sizing (`doc/phase15_ms_sizing.md`) の C (D-6 で V2 と同時)、V6 を一緒に入れた。

- 配列 (すべて 1R1W、同期読み、リセット無し、リセットの無い `always_ff` で書く):
  - データ: way ごとの `l2_data_bank` (512 行 × 512 bit)。書きは byte enable (64 本) で、merge は書き込みの byte enable が行い、古い行を読まない。install は全 byte。読みは 4 way を同じ index で並列に読み、次のサイクルに hit した way を選ぶ。読みは read-old で、同じサイクルに同じ行へ書かれた読みの値は使わない (下の 2)。
  - tag と directory: way ごとの `l2_tag_bank` (512 語 × {own, shr[N], tag})。tag は PA[55:15] の 41 bit で、`$bits(pma_pkg::Pa) - 15` から導く (C。PA の幅を構成値にする D-2 で自動的に縮む)。語は N = 1 で 43 bit、N = 4 で 46 bit。読みは同じサイクルの書きを返す (配列の外のレジスタと選択器による前方転送で、配列そのものは read-old)。
  - line の valid (`lv`、512 × 4 bit) と PLRU (512 × 3 bit) はリセット付きの F に残した (S3 の「リセットの要るビットは S の外の F に置く」)。valid は実行のサイクルに登録済みの index で読むので、tag の語と同じ時間関係になる。valid を語に入れてリセット後に 512 サイクルで掃き出す版を最初に作ったが、リセットから最初の命令の fetch までが 512 サイクル延び、DMI の script を固定のサイクルで流す debug の directed (`test_w2_dbg_dm_abs` など 5 本) が落ちた。script を直すより、リセットの時間関係を変えない F の方を採った。tag の語は valid が立つ間だけ意味を持ち、install が語の全体を書く。
  - 消えたもの: tag の複製 4 組 (`u_l2tag_e/c/w/nxt`)、install 用の tag 配列、`lv`/`own`/`shr` の FF 配列、死んだ scaffold (`L2_SYNC_READ`、`L2_PORTS_1R1W`、`L2_READ_1R1W`、`w_old_line`、`w_merged_line`、spec-read の FSM、SoC の `l2_w_spec_hold`)、merge と install の同じ way での衝突の保留 (`o_inst_port_busy`)、misaligned の hi 側の経路 (`i_wstrb_hi`、`o_w_*_hi`、mem_ctrl の `i_w_hi`/`i_w_shr_hi`、2 本目の invalidate の口)。hi 側の経路は新 SoC で常に 0 に結ばれていた。core の `i_inv2_*` は 0 に結んだ。
- tag port の op (mem_ctrl のヘッダに要約): directory を読むすべての判断は、L2 の 1 本の tag port の op になった。op は発行のサイクルに line を出し (tag の語とデータの行を 4 way 読む)、次のサイクル (実行) に L2 の判定 (hit、sharer、owner、データ、install の victim) を受けて、その line に高々 1 つの動作をする (tag の語 1 つとデータの行 1 つを書く)。

  | op | 出す者 | 実行のサイクルにすること |
  |---|---|---|
  | LK | LOOKUP の slot (最小の番号) | hit の判定、sharer の追加 (grant)、RFO と CMO_HOME の invalidate、owned なら recall の要求、miss なら AR へ |
  | IN | INSTALL の slot (最後の R beat のサイクルに先に出す) | victim の選択、back-invalidate、owned な victim の recall の要求、install |
  | WR | SoC が選んだ DRAM の書き込み (grant の前) | veto の判定、grant (`o_wt_ok` の時だけ)、directory の更新と merge、書き込みの invalidate、c2c |
  | EC | recall engine (clean ack のサイクル) | 持ち主を directory から外す。recall を頼んだ lookup がまだ待っていれば、その lookup を同じ op で行う |

  調停: EC が最優先 (recall 1 回につき 1 回)。LK、IN、WR は round robin (最後に出したクラスを最後に回す)。slot、書き込みの channel、engine はそれぞれ op を 1 つしか走らせない (同じ要求者が続けて出さない)。uncached の ROM 読みは lookup をしない (ROM は書かれないので、どの cache にも新しい copy は無い)。
- 時間関係の変化:
  - L2 hit: 変わらない。HIT_WAIT がすでに隠していたデータの 1 サイクルを、tag の読みが使う。
  - L2 miss: AR が 1 サイクル遅い (hit の判定が 1 サイクル後)。
  - install: IN op を最後の R beat のサイクルに出すので、port が空いていれば変わらない。
  - DRAM の書き込み: WR op の実行のサイクルにしか grant しないので 1 サイクル遅い。
  - recall: lookup の判定が 1 サイクル後なので recall の開始が 1 サイクル遅い。clean ack の後は EC がその lookup を兼ねるので、ack から grant までは旧と同じ 1 サイクル (EC を別の op にした最初の版は 2 サイクル余計にかかり、N = 1 で self-recall が多い fpmm が +3.6 % になった)。
  - 旧は lookup、install、書き込みの grant が別々の口を持ち、同じサイクルに進めた。今は 1 サイクルに 1 つ。
- 一貫性と前進の論拠:
  1. directory の更新の順序: op は 1 サイクルに 1 つだけ実行され、tag の読みはそのサイクルの書きを前方転送するので、各 op は直前の op の結果を見て決め、自分の結果を書く。旧の「同じサイクルの同じ line の書きと lookup の衝突」による directory の競合と、invalidate の口の取り合い (2 本の口の優先順位、口を待つ RFO の lookup と install) は無くなった。実行中の op がそのサイクルの invalidate の口を持つ。
  2. データ: lookup のデータはその op の発行のサイクルに読む。そのサイクルに同じ line への書きが grant されたときだけ古いので、その lookup はやり直す (`lk_cf`、旧の `conflict` によるやり直しと同じ役)。install は動いている transaction の line を追い出さない (per-line の直列化) ので、install の書きが lookup の line の way を変えることは無い。
  3. 書き込み: 選ばれた DRAM の書きは、その line の WR op の実行のサイクルにしか grant されず、veto もそのサイクルの判定である。SoC の書き込みの rotation (`memory_bus.i_wadv`) は、選ばれた DRAM の書きに WR op が実行されるまで動かず、実行のたびに次の hart へ進む。WR op は line について判断するので、実行のサイクルに同じ line の別の書きが選ばれていても、その判定で grant してよい。
  4. 前進: 進めない op (owned な line、veto された書き、塞がれた install) は何も変えずにまた出る。待つ相手は recall の終わり (EC、または owner の WB = WR op) か B (op は要らない) である。EC は最優先、他のクラスは 3 サイクル以内に順番が来る。veto された書きが待つ WB も WR だが、rotation が WR op の実行ごとに次の hart へ進むので、WB を持つ hart にも順番が回る。同じ line の順序は per-line の直列化が持つ (変えていない)。CMO_HOME の論拠 (recall と B 待ちは有限) も変わらない。
- 検査: mem_ctrl の `o_chk` に「DRAM の書きが、自分の line の WR op の実行の外で grant された」を足した。
- V6: `mem_ctrl.wb_data`/`wb_strb` の書きをリセットの無い `always_ff` に移した。読むのは AXI の W channel だけで、`o_wvalid` (書き込み buffer のエントリがある) の間だけ意味を持つ。
- 結果は `doc/phase15_ms_logic.md` §8.10 (合成) と `doc/phase15_verification_plan.md` §9.18 (ゲート)。
- 【決定】(2026-11-22、ユーザ) N=4 boot の +5.3 % (W2) / +3.9 % (W4) を含めて代金を受け入れた。N=4 の差は kernel の時刻待ち (1 tick = 40 万サイクル) の境界をまたいだ 2-3 tick 分で、正味は 0.2-0.4 % と見積もる。litmus N=4 W4 の +3.55 % は tag port の取り合いの代金。繰り延べたレバー (後の phase): miss と uncached の経路を tag の判定の前に投機的に出す (miss の AR の +1 を取り戻す)。

#### 物理アドレスの幅 (D-2: sizing の B、N、I)【実装 (2026-11-22)】

sizing (`doc/phase15_ms_sizing.md`) の D-2 (2026-11-20、ユーザ決定)。56 bit 固定だった物理アドレス (PA) の幅を構成値 `pma_pkg::PALEN` にし、既定を 40 bit にした。

- 構成値: `pma_pkg` の const 1 つ。`Pa = logic<PALEN>`、`Line = logic<PALEN - 6>` (line のアドレス)、`PPN_W = PALEN - 12`。他の幅はすべてここから導く。56 に戻しても build と test が通る (`doc/phase15_verification_plan.md` §9.20)。前提は 33 <= PALEN <= 56 (SBA の `sbaddress1` が PA[PALEN-1:32] を持ち、Sv39 の PPN は 44 bit)。
- 縮めたもの: `pma_pkg::Pa` と PMA の表、dcache/icache/L2 の tag (L2 は C で `$bits(Pa) - 15` から導いてあった)、dcache の MSHR、LQ/SQ/SB の line と比較 (LQ の `e_poison` の CoRR の比較を含む)、atomic の予約、PTW の PTE アドレス、TLB の ppn (`TlbEntry`/`TlbFill`)、`satp`/`hgatp` の root、PMP の matcher (`pmp_pkg::AW = PALEN - 2`)、mem_ctrl の slot/write buffer/engine の line と L2 の busy line、AXI の `ARADDR`/`AWADDR`、DM の SBA (`sbasize` = PALEN)、tb の memory map (`tb_platform_pkg`) と harness。
- 仕様で決まる挙動 (privileged spec、Sail 0.16 と spike `b86c9bba` の実装で確かめた):
  - `pmpaddr`: PA[PALEN-1:2] を持つ WARL。上の bit は 0 に読む (spec は「pmpaddr は実装した物理アドレスの bit だけを持つ WARL」。Sail は `pmpWriteAddr` で `physaddr_bits - 3` から上を捨て、spike は `paddr_bits() - 2` bit で切る)。
  - `satp.PPN` と `hgatp.PPN`: 根の表は物理メモリにあるので PPN の PALEN - 12 bit から上は 0 に読む WARL (Sail の `legalize_satp` と `legalize_hgatp` と同じ。spike も `paddr_bits()` で切る)。`vsatp.PPN` は GPA を指すので 44 bit のまま (Sail は vsatp を切らないと明記している)。
  - PTE の PPN が PALEN を超える: PPN の bit は予約 bit ではないので page fault にはしない。PA はそのまま (切り捨てて別の PA に alias させない) で、そこには何も無い (PMA の hole) ので access fault になる。Sail は `pt_walk` で 44 bit の PPN をそのまま使い、PTE の読みも最終のアクセスも PMA の領域に入らないので access fault (原因は元のアクセスの種類) になる。spike も PPN を切らず、その PA にメモリが無いので access fault になる。順序も Sail と spike に合わせた: leaf の権限の page fault が先で、A/D の更新は walk の中で行い、最終の PA の access fault はその後。tval は VA のまま。
  - Bare (M モードと satp = Bare): VA[63:PALEN] が 0 でなければ hole で access fault。tval は VA そのまま (Sail の `invalid_physical_address` = None と同じ)。
- 実装 (PTW): PTE のアドレスが PALEN を超える (`w_big_q`: 非 leaf の PPN、G-stage の Bare の GPA、G-stage の leaf の HPA) なら PTE を読まずに access fault。最終の PA が超える (`f_big`) なら access fault にして TLB には入れない (TLB の ppn は PPN_W bit で、超えた PA は表せない)。coalesce した待ち手は event の後にまた walk し、自分の walk の応答で fault する。VS-stage の leaf からの最終 GPA は PTE の 44 bit の PPN から作る (`pte_pa`。TLB の entry を経由すると GPA が PPN_W bit に切れる)。
- 検証側: Sail の `physaddr_bits` と UDB の `PHYS_ADDR_WIDTH` を 40 にし、ACT4 の ELF を作り直した。spike の `paddr_bits()` は 56 固定で構成できない (`processor.h`) ので、cosim は `pmpaddr0-15`、`satp`、`hgatp` の PALEN を超える bit を DUT の値で spike に写す (`CsrKind::Unspecified`。幅は `heliodor.yaml` の `PHYS_ADDR_WIDTH` から読む)。PTE の PPN が超える場合は spike も access fault なので何もしていない。`tb/test_ptw` の reference に PALEN を超える leaf と非 leaf の PTE (切り捨てると DRAM の表と page に alias する値) を足した。
- 繰り延べ (I、pc と VA の幅を PCW = max(PALEN, 41) + 1 bit にする): 入れない。理由: (1) Sv39 で不正な VA (正規形でない VA への jump、load と store) の xepc と xtval を、spike も Sail も 64 bit の VA のまま報告する。PCW bit の pc は「別の不正なアドレス」(spec が許す) しか持てず、ACT4 (Sail の期待値) と spike の cosim の両方で値が食い違う。Sail には VA の不正アドレスを置き換える設定が無い (`invalid_physical_address` は Bare の PA だけ)。(2) pc の型は FTQ、RAS、FBQ、DQ、LQ/SQ の VA、BTB の target、commit の pc の連鎖、trap の組み立てまで広がり、PA の幅とは独立の大きな変更になる。節約は sizing の見積もりで W2 4,576 / W4 6,160 bit (PALEN の分の約 2-3 %) で、合わせて行う理由が無い。
- 結果は `doc/phase15_ms_logic.md` §8.12 (合成) と `doc/phase15_verification_plan.md` §9.20 (ゲート)。

### MDOC: ユーザ向けドキュメント

目標: heliodor を使う人 (SoC に組み込む人、シミュレーションや Linux boot を試す人、コアに手を入れる人) 向けの文書を mdBook の book として整える (D10)。内容は M6 の後の最終形 (新コアが既定) を書く。内部の日本語設計書 (`doc/` の phase15 系) は設計の根拠の記録であり、book の原本ではない。README.md は短い入口として残し、book へのリンクを置く。

場所と構成 (Veryl の `veryl-lang/doc` の `book/` に倣う):

- `book/book.toml`、`book/src/SUMMARY.md`、`book/src/**.md` (英語が原本)、`book/po/ja.po` (日本語の翻訳)、必要なら `book/po/messages.pot`。
- `book.toml` に `[preprocessor.gettext]` を置き、日本語版は `MDBOOK_BOOK__LANGUAGE=ja mdbook build -d book/ja` で出す。英語版は `mdbook build`。po の更新は `MDBOOK_OUTPUT='{"xgettext": {}}' mdbook build -d po` で `messages.pot` を作り、`msgmerge --update po/ja.po po/messages.pot` で行う (mdbook-i18n-helpers の標準の手順)。
- mdbook と mdbook-i18n-helpers の版は pin し、`toolchain/` の pin と同じ方針で取る (U40)。生成物 (`book/book`、`book/ja`) は gitignore する。

章立て (案):

| 章 | 内容 |
|---|---|
| Introduction | 特徴、対応する ISA と拡張、状態、制約 (§3.4 の宣言された上限) |
| Getting started | toolchain の取得 (`toolchain/fetch.sh`、`env.sh`)、Veryl の build、`veryl test`、Verilator での実行 |
| Architecture | 新コアのブロック図と段構成、1 概念 = 1 モジュールの対応表、ディレクトリ配置 |
| Configuration | `cfg_w2`/`cfg_w4` と CFG proto、5 軸と導出値、上限と非支援値の拒否 (§3) |
| SoC integration | `heliodor_soc_smp` のポート、AXI4 のメモリポートの使い方と slave への要件、メモリマップと PMA、`mem_ctrl` の slot 契約、割込み (CLINT、PLIC)、APB の DMI ポートと、JTAG DTM を外に足して OpenOCD と GDB をつなぐ手順 (§S、§MM、§D) |
| Running Linux | boot image の build (`test/linux/`)、N=1/2/4 の boot、hvlinux |
| Verification | 回帰の梯子の実行方法、ゲートの意味、ACT4 と riscv-tests、litmus |
| Performance | bench の数値と測り方 (README の数値は book に移し、README は参照にする) |
| Contributing | 開発の流れ、規約、コメントと commit の様式、cold-reader gate |

先に下書きしてよいもの: 内容が M4 (SMP と SoC のポート)、MD (DMI と debug の手順)、M5 (H/V と hvlinux) の末で確定する章は、そのマイルストーンの末に英語で下書きしてよい。ただし book の所有は MDOC で、章立て、用語、翻訳、検証は MDOC で通して整える。下書きは MDOC までコマンドが動く保証を持たない。

作業の順序:

1. `book/` の骨格と pin、英語版と日本語版の build の仕組み、CI で使うスクリプト (`book/build.sh`)。
2. 章の執筆 (英語)。本文のコマンドはその場で実行して確かめる。数値は測り直して書く。
3. po の抽出と日本語訳。`ja.po` の fuzzy と未翻訳を 0 にする。
4. README.md を入口に縮め、book へリンクする。

出口条件:

| 区分 | 条件 |
|---|---|
| build | 英語版と日本語版の `mdbook build` が警告なしで通る。リンク検査 (`mdbook-linkcheck` か `lychee` のうち軽い方) が通る。 |
| 内容 | 上の章がすべて存在する。book の中のコマンド (build、test、boot、debug の接続) をすべて新コアの既定で実行して動くことを確かめた。 |
| 翻訳 | `msgfmt --check` と `msgattrib --fuzzy --untranslated` で `ja.po` に fuzzy と未翻訳が 0。 |
| 他 | コードを変えない。ゲートの結果に影響しない。M6 の後の判断 (RVA23 の不足分など) の結果が出ていれば、その状態を書く。 |

MDOC で決める事項: U40 (公開の場と版)。推奨は、build までを出口にし、公開 (ホスティング、push) はユーザが行うこと。

【MDOC 進捗】(2026-11-06、ブランチ `phase15/mdoc`) 手順 1 を済ませ、手順 2 の英語の下書きを置いた。`book/` (book.toml、build.sh、SUMMARY と各章、空の `po/ja.po`)、`toolchain/` の pin (mdbook v0.4.52 は sha256 を pin した prebuilt、mdbook-i18n-helpers 0.3.6 は prebuilt が無いので crates.io のソースを sha256 で pin して `fetch.sh book` が build する、U40 の版)。Introduction の ISA 一覧、Verification、Performance は stub。M6 と MI の後に決まる記述 (既定コア、`CORE` の既定値、テスト名) は M6 後の形で書いてあり、M6 の後に確かめ直す。 Architecture、SoC integration、Configuration の 3 章はソースと照合した。手順 3 を前倒しし、`ja.po` を全訳した (fuzzy と未翻訳 0)。構成図 2 枚は SVG (`book/src/img/`、生成元 `book/diagrams.py`、日本語版は `*.ja.svg`) にした。(2026-11-06、ユーザ) この時点の内容でよいとされた。残り: Introduction の ISA 一覧、Verification、Performance、M6 後のコマンド確認、README の縮小。

【MDOC 進捗 2】(2026-11-23、ブランチ `phase15/mdoc`) `phase15/mdoc` を master (`0de7aabd`、MS 完了) に rebase し (競合は `.gitignore` と `toolchain/{fetch.sh,versions.env}` の両取り)、全章を master の状態に合わせて直し、stub を埋めた。
- 章ごとの変更: Introduction は ISA の表 (README の記述と `heliodor.yaml` の宣言から)、準拠と現状、ソフトウェアに見える上限 (vstart≠0、mcountinhibit、PA 40 bit、PMP の一致しない S/U access が fault) を書いた。Getting started は spike の入手 (`Veryl.toml` の `cosim/spike` のため `veryl build` に必須)、`veryl check` の警告の内訳、Verilator の define、riscv-tests の clone と `make all` を足した。Architecture は CBO (`io_unit` と `mem_ctrl` の CMO_HOME)、L2 の tag port、`HELIODOR_OBS`/`HELIODOR_CHK`、ディレクトリ表 (`cosim/`、`synth/`、`src/mmu`) を更新。Configuration は PALEN を足した。SoC integration は AXI のアドレス幅 (40 bit)、観測出力と `HELIODOR_OBS`、ファームウェアの要件 (PMP、mstateen0、menvcfg、mcounteren)、合成の節 (Vivado のフロー、define なし、PALEN、メモリ) を足した。Running Linux は 4 hart の firmware (`_4hart_mt`)、起動の出力、hvlinux の手順を直した。Verification (層、梯子と現在のサイクル数、riscv-tests、ACT4 の結果と失敗の内訳、litmus と GLT、spike cosim、GR、debug、Verilator、カバレッジ) と Performance (cbench 8 本を測り直し、起動のサイクル数は CLAUDE.md と検証計画 §9.22) を新設。Contributing は梯子と観測専用ロジックの規則を直した。README は入口 (状況、ベンチ、クイックスタート、book への表) に縮め、長い内容は book に移した。CLAUDE.md の梯子の数値は master のままで、spike の要件と Verilator の define を足した。
- 見つけて直したもの (book 側。コードは変えていない): (1) `veryl build`/`veryl test` は `toolchain/spike` (または `SPIKE_HOME`) が無いと `libriscv.so not found` で止まる。(2) Verilator の wrapper は `+define+HELIODOR_CHK+HELIODOR_OBS` を付けないと retire record が無く、`instret` が 0 のまま pass しない (CLAUDE.md と旧 book の build の例が書いていなかった)。(3) `make -C test/riscv-arch-test` は既定の目標が `rv64ui` だけで、全部は `make all`。riscv-tests の clone (`upstream/`) も要る。(4) `run_gc.py`、`run_gr.py`、`cov_report.py`、`fire_check.py`、`run_cov.py` は実行権限が無いので `python3` で呼ぶ。(5) 再ビルドした riscv-tests の hex は 229 本中 162 本がコミット済みの hex と違う (コンパイラの版)。dhrystone、fpmm、spmv の hex は一致し、coremark は違う。(6) 旧 book の見出しへのリンクは日本語版で anchor が壊れていた (翻訳した見出しの id が変わる)。リンク先の見出しに `{#id}` を付けて直した。(7) `toolchain/README.md` などの binutils の版 (2.43) を実物の 2.46 に直した。
- build と検査: 英語版と日本語版の `book/build.sh all` は警告 0。`book/build.sh check` を足した (mdbook-linkcheck 0.7.7 を `toolchain/fetch.sh book` が crates.io のソースから sha256 pin で build する。fragment は linkcheck が見ないので `book/check_anchors.py` が build 後の HTML で検査する)。`ja.po` は xgettext、msgmerge で更新し、新規と fuzzy の 333 件を訳した。`msgfmt --check` は通り、fuzzy と未翻訳は 0。
- 実行して確かめたコマンド: `veryl build` (spike あり)、`veryl check`、`veryl test --test test_w2_rv64ui_add` (4 passed、33 s)、cbench 8 本 (8 passed、約 3.5 分)、`test_cosim_spike_rv64ui_add`、`run_gr.py --core w2 --seeds 1-3 --long 1001-1001` (4/4)、Verilator の `tb_soc_linux_boot_w2` と `tb_soc_dm` の build と起動 (define ありで instret が進むこと、define なしで 0 のままなことも確認)、riscv-tests と test/c の `make`、`fetch.sh book`/`linkcheck`、mdbook の build。残りの長いコマンド (Linux の起動、N=2/N=4、hvlinux の build、OpenOCD と GDB の接続、ACT4 の生成と実行、GLT、Vivado の合成、spike と OpenOCD の source build) は別に確かめる (一覧は MDOC の報告)。
- 【決定】(2026-11-23、ユーザ) 確認の範囲は最小限とし、長いコマンドは回さない。(a) MS の出口 (検証計画 §9.22) で同じ RTL について回したゲートと同一のコマンドは確認済みとして扱う: native の Linux 起動 N=1/2/4 (6.6、7.1、7.1v と W4 を含む)、hvlinux のテスト自体、ACT4 の `run_act.py`、`run_gc.py`、GR の固定 seed の集合、native の litmus、Vivado の `run.sh soc_w2_l2`。(b) 現行コアで一度も回していないもの (Verilator での起動、litmus、hvlinux の完走、OpenOCD と GDB の接続と `run_ocd.sh`/`run_gg.sh`、6.6 と 7.1 の 4 hart の起動、hvlinux のゲストイメージと `hv_dram.hex` のソースからの build、GLT のセットアップと実行、toolchain と kernel のゼロからの build) は未確認として、この記録にだけ残す。(2026-11-24、ユーザ) 確認の状態は時点の話で、長く保守する book には書かない。いったん book に入れた「現行のリリースでは再確認していない」の注記は消し、4 hart の 6.6/7.1 のテスト名も元に戻した。`ja.po` の fuzzy と未翻訳は 0、`msgfmt --check` は通り、`book/build.sh all` は警告 0、`book/build.sh check` は壊れたリンク 0。
- 出口条件の判定: 出口条件を満たした (確認範囲はユーザの決定による最小限)。2026-11-24 にユーザが MDOC の完了を承認した。

---

## 付録: 旧コアの経緯と防ぐバグ類

本付録は、本文の規則が防ぐ旧コアのバグ類と、規則を選んだ経緯を、本文の章ごとにまとめる。本文は設計だけを書き、旧コアの事例 (commit の hash と行番号) はここに置く。規則の正本は本文の節であり、本付録は規則を定めない。行番号は凍結コミット `b0f4668` のもので、無印の `:N` は `src/core/heliodor_core.veryl` を指す。「推定」の項目は、M2 の前に golden 上の directed test で確かめる (D4、U17)。

### 付録 §5 横断契約

| 節 | 防ぐバグ類 (旧コアの事例と根拠) |
|---|---|
| §5.1 | 旧コアの `rob_size <= 8'd30`、`walk_rob_q: logic<5>`、`is_full == 6'd32`、`{3'b000, age}` など、2-wide かつ 32 エントリ前提のリテラル。CLINT の `N_HARTS as 3` が N=8 のときにだけ 0 へ切り捨てられた事例 (42da658)。 |
| §5.2 | `(idx - head)` を ROB_IDX_W 幅で再計算する箇所が 47 行・6 ファイルにあったこと、SV の文脈幅による誤評価 (`rob.veryl:1739-1744`)、手で展開された pick 木が 3 種類あったこと、op が stage を進むたびに live sideband が別の op を指した 5 件 (c82f24b, bb93235, dbae223, a5e29de, be117a7)。 |
| §5.3 | タイミングの bubble に依存した正しさ。旧コアでは、Block T (LSR の back-to-back 受理) と L1 (L1 store queue) という 2 つの性能改善が、同じ窓を別々の扉から開けてしまった。また、段を挿入するたびに live sideband が 1 サイクルずれた。 |
| §5.4 | VU の FIFO が部分 squash を無視して deadlock した件 (a1b992f)、wrong-path の結果が再利用された rob_idx に書き込まれた件 (f89f0c6)、wrong-path の PTW fault が再利用 index に帰属した件、反復 FU の owner latch が commit flush でしか消えず ABA を起こしうること (推定)、ROB の完了が index だけで無条件に書かれること (`rob.veryl:1474-1480`)。 |
| §5.5 | commit_redirect が redirect の FF の arm を写しそこね、`commit_csrw_frm` が欠けていた件 (`heliodor_core.veryl:8451`。head+1 の op が二重実行されうる、推定)、rename と commit で lane 1 の可否リストが逆だったこと、c_serial が dead だった件 (21a6dd2)、不正な OP-V が wedge する件 (`heliodor_core.veryl:5971,6075`)、CSR の読み出しでも書き込み経路が動いていた件 (`heliodor_core.veryl:7000`、P9.1 の N=4 livelock の起点)。 |
| §5.6 | EX-pipe の sideband 5 件、owner 一致の判定を誤った件 (19fa9db)、FP div/sqrt と s2 が同時に WB して結果が失われうる件 (推定)、`iq_fp` の select/解放規則と blocking FU が噛み合わなかった件 (be117a7)。 |
| §5.7 | lane 0 の 6-way 固定優先 mux と、それをなぞる sideband (FP-SMP の wedge 1f17551)、ホールドバッファが開けた窓 (eh_wrongpath)、WB の調停結果を同じサイクルの issue に戻したことで生じた comb loop。 |
| §5.8 | 割込みの epc を投機的な fetch ポインタから取った件 (cc50446)、lane 1 の load が持つ G-stage/gpa の sideband が lane 0 の別の勝者に付きうる件 (`heliodor_core.veryl:6546-6547`、推定)、trap する AMO が rd を commit しうる件 (推定)。 |
| §5.9 | 「駆動者 ≠ 持ち主」の 5 件、共有バスを無条件に捕捉していたこと (`m_pa_q`)、要求者を区別しない gate による wedge、投機要求が共有の FSM を占有し続けた件 (c358684)。MSHR file のイベントをエントリの latch 値だけから作る規則は、旧コアの MSHR ALLOC 実験 (N2.2a、95753c8 で撤回) で起きた livelock の原因 (`o_miss_offset` が live なポートの値を拾い、同じ line の別の dword の load が owner になったこと、`dcache.veryl:2907`。M3 で確認、§M.6.4) を構造的に排除する。 |
| §5.10 | walker が live な文脈を読んでいた件、投機 b2b 要求が TS_DONE を握り続けてゲスト Linux を 2 か月 deadlock させた件 (c358684)、satp_shadow が古い satp を latch していた件 (`heliodor_core.veryl:7181`)。 |
| §5.11 | MMIO load が cache された件 (73e4ac4)、DRAM PA への uncached 読み出しが accept サイクルのゴミを返した件 (3d5130e)、窓の中に置いた litmus のデータが cacheable な atomic を一度も通らなかった件 (72e08ff)。 |
| §5.12 | 旧コアには「retire した」の定義が少なくとも 7 種類あったこと (`o_dbg_retire_v_a` は lane 0 だけで、`:7887`)、minstret が保持中のサイクルを数え slot 1 を数えなかった件 (`:7420`)、ack=0 のまま trap しうる件、poison された SC が二重に retire する件 (`:6402`)、副作用の gate が valid と ack で混在していた件。 |
| §5.13 | 旧コアは ROB が空になってから受け付けていたため、受付の retire 順位が「pending の立ち上がり + 実行中の op 数」というタイミング依存の値になっていた (`heliodor_core.veryl:7144`)。commit と割込みが同じサイクルに起きて再実行を招いた件 (03c9f6d)。 |
| §5.13.1 | 防ぐ欠陥の類: 開始後の再試行が live の token に依存したことによる割込みとのデッドロック、token の照合と要求の到着の間の割込みによる二重実行、kill された owner の D ビット書き込み。 |
| §5.14 | 旧コアの MMIO load が wrong path で発行されていた件、poison による replay で再読み出しされていた件、blocked になった M-stage が読み捨ての読み出しを繰り返していた件、IO の store データが IO の load に forward されていた件 (UART の THR/RBR は同じ offset 0)、IO store の後に IO load が追い越していた件 (いずれも推定。根拠は `heliodor_core.veryl:9450, 10705-10714, 11124-11127, 11940` と検証計画付録 B の B41)。 |
| §5.15 | 陳腐化したコメントを事実と取り違えた件 (「single-cycle なので live で正しい」「bare-only today」)、DEAD の D-cone が synth の最長経路になった件 (d0c2be9)、reset edge でだけ起こる挙動 (addb749)、census が 0 を読むことを根拠に仮説を立てかけた件、port 1 だけ規則が欠けていた件 (b3266ab)。 |

### 付録 §F フロントエンド

| 節 | 防ぐバグ類 (旧コアの事例と根拠): 本文で防ぐ仕組み |
|---|---|
| §F.4、§F.7 | mid-dword re-entry と decode-alignment aliasing (48b8a7c、PRED_BLK_REENT): `start_pc` による index と V1-V6 で防ぐ。 |
| §F.7 | FIFO の幾何 (head+1/head+2) を identity の代わりに使ったこと (42c7868 の SMP hang、7523761): carry の identity 検査と X2 で防ぐ。 |
| §F.7 | 命令の飛ばし (10ca81f、a_eff_next、slot-1 の take の gate): X1 と X2 で防ぐ。 |
| §F.3 | 段の挿入で予測と bundle がずれたこと (a49626b の hold drift、FTB の学習が 1 bundle ずれた件): 予測と meta を FTQ のエントリで運ぶことで防ぐ。 |
| §F.4 | 投機 history の構成が committed twin と食い違っていたこと: ckpt で戻し、ckpt で学習することで防ぐ。 |
| §F.5 | WORD FIFO の溢れ (78355eb): credit に in-flight を数えることで防ぐ。 |
| §F.5 | redirect のサイクルの偽の walk: owner を落とすことと tag への帰属で防ぐ。 |
| §F.10 | FENCE.I が redirect しなかったこと (9538dbb): §5.5 の NEXT_PC flush で防ぐ。旧コアは invalidate だけで redirect しなかったため、rv64ui の fence_i test 2 に失敗した。 |
| §F.1、§F.9 | 割込みの epc を front end から取ったこと (cc50446): F-P4 で防ぐ。 |
| §F.2、§F.6 | 1 つの const を 2 つのファイルに重複させたこと (`ICACHE_SYNC_READ`、`*_SYNC_READ` と Stage-B の整列): 公表レイテンシと elaborate 時の検査で防ぐ。 |
| §F.6、§M.5 | I read slot の旧調停で、途中の redirect が beat を別の dword に向けた件と、途中で要求が落ちた fill が beat を失った件: `islot_arb` が受理時に owner と PTE 読みのアドレスを latch し、beat の受け取りを要求信号で gate しないことで防ぐ。 |

### 付録 §R decode・rename・dispatch

| 節 | 防ぐバグ類 (旧コアの事例と根拠): 本文で防ぐ仕組み |
|---|---|
| §R.5.2 | rename、ROB、commit で lane の可否リストが食い違った件。rename は control を通して load を拒み、ROB の c2_simple はその逆だった (`heliodor_core.veryl:4800-4810` と `rob.veryl:593-601`)。可否は OpClass と credit だけで決まる。 |
| §R.3.3 | 割り当てが優先順位で黙って捨てられる形 (`rat.veryl` の restore > recovery > rename)。kill と walk のサイクルは take=0 にして構造的に防ぐ。 |
| §R.4 | free list の n_inflight の更新漏れ (同じサイクルの push の引き忘れ、二重 NBA)。 |
| §R.5.3 | 同じ group の前の lane が割り当てた pdst について、前の持ち主の ready を読んでしまう件 (`iq_int.veryl:677-688`)。 |
| §R.3.1 | x0 の pdst 0 への書き込みと ready のクリア (98f2c45, c6ef53f)。 |
| §R.5.3、§5.1 | 幅を前提としたリテラル (`rob_size <= 8'd30`、`head[4:0]`) と、満杯を検査しない LQ。 |

### 付録 §X スケジューラと実行

| 節 | 防ぐバグ類 (旧コアの事例と根拠): 本文で防ぐ仕組み |
|---|---|
| §X.7、§5.6 | live な sideband が、段を挿入するたびに別の op を指した 5 件 (c82f24b, bb93235, dbae223, a5e29de, be117a7)。FU が書けるのは packet だけで、タグは受理時の入力のコピーである。 |
| §X.8.1 | 最小 index の select と「提示中のエントリを ack する」規則のせいで、blocking FU が別のエントリを retire させた件 (be117a7) と、owner の照合を誤った件 (19fa9db)。エントリは受理で解放し、完了は shell が latch したタグに帰属させる。 |
| §X.8.1 | 早期 squash が反復 FU の owner latch に届かず、再利用された ROB index に古い商が書き込まれうる件 (推定、`heliodor_core.veryl:5475-5520`、`fpu_wrap.veryl:572-808`)。shell は kill を消費する。 |
| §X.5 | FP の div/sqrt と s2 が同じサイクルに WB して結果が失われうる件 (推定、`fpu_wrap.veryl:601-613`)。WB は予約で一意になる。 |
| §X.7 | DIV が slot 0 の front register を約 35 サイクル塞ぎ、その間 slot 0 にしか行けない仕事がすべて止まった件。blocking FU は自分の o_ready だけを落とし、issue ポートは塞がない。 |
| §X.6 | `cdb_dest_is_fp` のミラー mux が優先順位からずれた件 (1f17551)。宛先クラスは packet が運ぶ。 |
| §X.5 | WB 調停の結果を同じサイクルの issue に戻して生じた comb loop。予約と HOLE_FILL の grant は登録済み状態から計算する。 |
| §X.8.1 | 保持バッファが、元の設計に無かった窓を開けた件 (eh_wrongpath)。保持しているのは shell だけで、shell は kill を消費する。 |

### 付録 §C ROB・commit・トラップ・CSR

| 節 | 経緯 |
|---|---|
| §C.2.3 | 旧コアの `arch_next_pc_q` (`:7550-7581`) は slot 1 が control op を持たない前提で 2 候補から選んでいた。lane ごとの resolve record によりこの前提は不要になる。 |
| §C.4 | full kill の `Redirect.pc` に fetch 側のポインタを使わない規則は、割込みの epc を投機的な fetch ポインタから取った件 (cc50446) の類を防ぐ。 |

commit・trap・CSR の範囲の旧コアの仕様逸脱は、本文 §C.9 と検証計画付録 B の許容差異表にある。

### 付録 §L LSU・LSQ・アトミック・I/O

| 節 | 防ぐバグ類と経緯 |
|---|---|
| §L.3 | 旧 LQ は kill の後の生存数を popcount で数えていた (`load_queue.veryl:271-286`)。 |
| §L.11 | 旧方式の形 (AMO は head で読み retire 時に書く、FAIL や watch の poison は REPLAY) は、commit と replay の境界のバグ (poison された SC が retire してから再実行される、`heliodor_core.veryl:6402`) を抱えやすいので採らなかった (D8)。 |
| §L 全体 | 「駆動者 ≠ 持ち主」の 5 件 (fill を slot と `fill_id` に帰属させることで解消)。drain の skew による N=2 の oops と wedge (`726b5a3`、`dff8b91`)。port 1 にだけ免除が欠けていた件 (`b3266ab`。scan も forward も 1 つの generate 本体で書くので起こらない)。CoRR が Sv39 で健全でなかった件。満杯検査の無い LQ。IO の読み出しが wrong path、replay、forward、再駆動によって重複しうる件 (§5.14 の根拠と同じ)。aq を無視した queued atomic と、VU が queued atomic を見なかった件 (H1-H3)。poison された SC が 2 回 retire した件。AMO の W/D 権限の検査漏れ。page を跨ぐ misaligned を 1 回しか翻訳しなかった件。misaligned の hi 側の strobe が共有の書込チャネルに漏れた件 (`5f60630`。1 つの packet に 1 line だけを入れることで解消)。 |

アルゴリズムの移植元 (旧コアの位置) は、移植に要るので本文 §L.19 に置く。

### 付録 §M dcache/MMU の CPU 側・TLB・PTW・PMP/PMA

| 節 | 防ぐバグ類 (旧コアの事例と根拠): 本文で防ぐ仕組み |
|---|---|
| §M.2、§M.6.4 | driver ≠ owner (`DCACHE_SYNC_READ` 以後の 5 件、f004101, 0c0ef65): fill の帰属は E1 またはエントリの latch 値だけで、応答の帰属は tag だけで決める。 |
| §M.6.1、§M.6.4 | grant 前確保の実験の livelock (N2.2a, 95753c8): M3 の旧コアのブランチで、原因は launch がエントリの line と live なポートの offset (`o_miss_offset = f_offset`) を組にしたことと確かめた。同じ line の別の dword を読む load が owner になって critical dword を受け取り、誤った値の後に spin した (hart 1、サイクル 15,982,893)。offset をエントリから取る 1 行の修正で N=4 boot が通った (24.01M サイクル)。あわせて、ALLOC の launch が victim の退出に evict イベントを出していなかった (boot 1 回で 38 回)。N=1 のビット一致と litmus N=4 はどちらも見逃す。M.6.1 の順序とゲート、M.6.4 の waiter の束縛と launch の evict イベントで構造的に除く。 |
| §M.8.1、§M.8.2 | walker が live な文脈や VA に依存した事故 (TLB poisoning 9d7bad3、DONE 状態の古い leaf PPN 7e92bb7、孤児 walk の fault 65be7fd/2177c89): 文脈の latch、tag 付きの応答、kill によるキューの掃除。 |
| §M.8.1 | 結果保持状態による deadlock (c358684): 完了は COMPLETE の 1 サイクルだけ。 |
| §M.8.3 | PMP 拒否の PTE 読みが完了しない (54c7d87): 読みを出す前に検査する。 |
| §M.2.3、§M.6.7 | uncached 読みのデバイス副作用の重複: adapter と再構築版が、grant の翌サイクルに要求を落とす。 |
| §M.7、§5.9 | 「ポートに空きサイクルがある」前提の相乗り (SQ_RETRY): メモリポートの要求者は `mem_port_arb` を通る valid/ready の client だけであり、lookup は副作用を持たない。 |
| §M.10 | AMO の書き込み権限が commit で落ちうる件 (推定): AMO は execute で store の権限 (W と、Svade なら D) を検査し、結果を op と一緒に運ぶ。 |
| §M.9 | 旧コアは SFENCE で front end を redirect しなかった (`heliodor_core.veryl:8451`)。 |

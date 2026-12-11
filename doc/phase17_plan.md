# Phase 17 計画: 割込み、I/O、RAS

## 1. 目的

Heliodor を SoC に組み込むときに求められる周辺の機構を、一般的なアプリケーションコアの水準まで揃える。Phase 17 は次の 5 段階からなる (2026-12-05、ユーザ決定。M4 と M5 は 2026-12-08 に追加)。

| 段階 | 内容 |
|---|---|
| M1 AIA | Smaia/Ssaia、IMSIC (ゲスト用のファイルを含む)、APLIC、外部 MMIO ポート、バスエラーの報告 |
| M2 I/O 経路と IOMMU | I/O coherent ポート、検証用の DMA エンジン、RISC-V IOMMU (必要なら CBQRI) |
| M3 RAS | パリティと SECDED、毒の伝搬、RERI のエラー記録、Smrnmi、Smdbltrp/Ssdbltrp |
| M4 軽い拡張 | Smepmp、Zkr、Zbkb、Zbkx、Zknh、書ける `mcountinhibit` (2026-12-08 追加、§8) |
| M5 標準ブート | OpenSBI (と U-Boot か EDK2) からの Linux の起動 (2026-12-08 追加、§9) |

Phase 15 の原則 (パラメータ化、1 概念 1 モジュール、DEAD scaffolding を持たない、RAM の分類規則) はそのまま守る。

【決定】(2026-12-05、ユーザ) 各機構は構成定数で入れ、開発中の既定は今の挙動とする。各段階の完了時に既定を on にし、サイクル数の基準とドキュメントを取り直す (Phase 16 の L1D 8-way と同じ)。M3 の ECC を既定にする時期は、合成と配置の作業と合わせる。

【完了】(2026-12-12、ユーザ) Phase 17 を終えた。M1〜M5 は全て完了 (master `7e4555d1`)。持ち越すもの: `ECC_EN` の既定 (Phase 18、合成を見て)、IOMMU の複数の walker と hit-under-miss (§6.1)、`ECC_EN` 1 で RERI の記録が空であることの確認と I/O の観測に IMSIC と APLIC を含めること (§7)、`gdb_soc_harness`、`spec_soc_harness`、hvlinux のファームウェアの `RNMI_EN` 0、N=4 の Verilator の照合、`/init` の文字列 `71s init:` (次のカーネルの更新で直す)。

## 2. 現状 (2026-12-05、master `1d856365`)

- 周辺は CLINT (`0x0200_0000`)、PLIC (`0x0C00_0000`、31 ソース、hart あたり M と S の 2 context)、UART (`0x1000_0000`)、Debug Module だけで、どれも SoC の中にある。SoC から外へ出るのは DRAM と ROM 向けの AXI4 マスタ 1 本で、外部の周辺へ出る MMIO ポートも、外部からメモリへ入るポートも無い。
- 外部割込みの入力は PLIC に足す `i_ext_irq_src` だけである。
- H 拡張は GEILEN = 0 である (M5 の決定)。hgeie、hgeip、hstatus.VGEIN は 0 固定で、ゲストへの外部割込みは hypervisor が hvip.VSEIP で注入する。
- Smaia/Ssaia の CSR は無い。mstateen0 の AIA、IMSIC ビットは 0 固定で、CSRIND (Sscsrind) は実装済みである (Smcdeleg の sireg/sireg2 で使っている)。
- AXI の RRESP/BRESP が OKAY でないとき、`mem_ctrl` は SoC の端子に sticky のビットを立てるだけで、コアには知らせない。
- 参照モデル: spike (`toolchain/versions.env` の `b86c9bba`) は IMSIC (M、S、VS のファイル、GEILEN) と APLIC を持ち、番地は QEMU virt と同じ (IMSIC M `0x2400_0000`、S `0x2800_0000`、APLIC M `0x0C00_0000`、S `0x0D00_0000`)。IMSIC の番号の数は 2047 で固定である。Sail は AIA を持たず、ACT には AIA のテストが無い (テスト計画の文書 `docs/ctp/src/aia.adoc` だけ)。
- Linux: AIA のドライバ (`irq-riscv-imsic`、`irq-riscv-aplic`) は 6.10 で入った。手元の 7.1 の設定は `RISCV_APLIC`、`RISCV_APLIC_MSI`、`RISCV_IMSIC` を有効にしている。5.15 と 6.6 は AIA を使えない。hypervisor のゲスト (`test/hv/Image`) は 7.1 である。

## 3. 段階と完了条件

### M1 AIA

1. 外部 MMIO ポートとバスエラー (§4.7、§4.8)。AIA と独立に入れられるので先に行う。
2. コア側の CSR と IMSIC (§4.3〜§4.5)。GEILEN = 0 で S と M のファイルだけを先に動かす。
3. APLIC (§4.6) とファームウェア、DTB (§4.9)。7.1 の N=1、N=2 boot が AIA で通ることを確かめる。
4. ゲスト用のファイル (GEILEN ≥ 1)。hypervisor のテストに guest file 経由の割込みを足す。
5. 既定を AIA にし、5.15 と 6.6 のゲートを PLIC 構成に固定する (§4.10)。

完了条件: §5 のゲートを全て通し、AIA を既定にした構成で基準を取り直す。

【完了】(2026-12-06、ユーザ) 手順 1〜5 を終えた。既定は AIA (`64ad3675`)。default 880 件通過。AIA の boot の基準は次のとおり (W2 / W4)。PLIC のゲート (5.15、hvlinux) の基準は変わらない。

| boot | W2 | W4 |
|---|---|---|
| 7.1 AIA N=1 | 15,007,052 | 12,938,067 |
| 7.1 AIA N=2 | 26,537,727 | 32,605,075 |
| hvlinux AIA | 14,821,653 | 12,656,678 |

### M2 I/O 経路と IOMMU

§6。I/O coherent ポートと DMA エンジンを先に作り、IOMMU は性能を測る手段と一緒に入れる。

【完了】(2026-12-08、ユーザ) 手順 1〜6 を終えた。既定は I/O 経路、DMA エンジン、IOMMU (Bare でリセット) が on (`52161854`)。default 892 件通過。I/O 経路が idle なゲートの基準は変わらない。新しい基準は次のとおり (W2 / W4)。IOMMU の複数の walker と hit-under-miss は先送り (§6.1 手順 5)。

| boot | W2 | W4 |
|---|---|---|
| 7.1 IOMMU + dmatest N=1 | 22,068,705 | 19,444,965 |
| 7.1 IOMMU + dmatest N=2 | 29,656,064 | 35,935,283 |
| 5.15 N=4 DMA 負荷 | 20,691,749 | |
| litmus N=4 DMA 負荷 | 4,419,879 | |

### M3 RAS

§7。

【完了】(2026-12-09、ユーザ) 手順 1〜6 を終えた。既定は RNMI と RERI が on、ECC_EN は 0 (§7.1、Phase 18 で決める) (`3be427f4`)。default 904 件通過。節目のゲートは手順 6 の値と全て一致した (lockstep 10,244,837 で hash 60e504ab77211f61、N=1 10,244,783、N=2 13,793,079、W4 N=4 16,862,517、litmus 4,340,781、W4 litmus 4,299,521、hvlinux 14,186,311、hvlinux_aia 14,821,653)。N=4、N=4 の DMA 負荷、71a と 71io、ECC_EN=1 の値は手順 6 の測定 (§7.1) を使う。ECC_EN=1 で RERI に記録が残らないことの確認と、I/O の観測に IMSIC と APLIC を含めることは、完了の後に行う。

### M4 軽い拡張

§8。

【完了】(2026-12-11、ユーザ) 手順 1〜5 を終えた。既定で Smepmp、Zkr (エントロピー源ポート)、Zbkb、Zbkx、Zknh と書き込める mcountinhibit が入る。ACT4 は 3,790/3,800 (W2/W4)。default 931 件通過。節目のゲートは M3 の値と全て一致した (§8.1)。続けて strfix (front の straddle フラグの修正) の全ゲートも一致した。

### M5 標準ブート

§9。

【完了】(2026-12-12、ユーザ) 手順 1〜12 を終えた。Linux の起動は OpenSBI v1.9 `fw_dynamic` から V ありの Linux 7.1 (AIA) の 1 系統になり、5.15、PLIC の Linux、Linux の lockstep を外した。試験は `test_<core>_<target>_n<harts>` に改名した。節目のゲートは全て合格 (§9「手順 12 の結果」): linux N=1 24,352,729 / 20,722,734、N=2 32,042,121 / 28,651,740 (W2 / W4、native、spike の cosim (mismatch 0)、N=2 の Verilator が一致)、N=4 38,158,622、hvlinux 15,319,190 / 13,759,455。W4 の N=4 はゲートから外した。N=4 の Verilator は完了を止めない (結果は後で native と照らす)。

## 4. M1 AIA の設計

### 4.1 構成定数

| 定数 | 値 | 既定 (開発中 → 完了時) | 意味 |
|---|---|---|---|
| `IRQ_ARCH` | PLIC、AIA | PLIC → AIA | 外部割込みの方式。SoC の構成 |
| `IMSIC_IDS` | 63、127、…、2047 (64 の倍数 − 1) | 255 | 割込みファイル 1 つの番号の数 |
| `GEILEN` | 0〜63 | 0 → 1 | hart あたりのゲスト用ファイルの数 (§4.4) |
| `APLIC_SRCS` | 1〜1023 | 31 | APLIC の割込みソースの数 (今の PLIC と同じ) |
| `EXT_MMIO_*` | 番地と大きさ | 無し → 有り | 外部 MMIO の窓 (§4.7) |

コア側の CSR は `IRQ_ARCH` が AIA のときだけ存在し、PLIC 構成では今と同じく不正命令になる。

### 4.2 メモリマップ

spike と QEMU virt の番地に合わせる。cosim の参照と DTB をそのまま共有できる。

| 装置 | 番地 | 大きさ |
|---|---|---|
| APLIC M ドメイン | `0x0C00_0000` | 32 KiB (PLIC 構成では PLIC がここに入る) |
| APLIC S ドメイン | `0x0D00_0000` | 32 KiB |
| IMSIC M ファイル | `0x2400_0000` + 4 KiB × hart | hart あたり 4 KiB |
| IMSIC S とゲストのファイル | `0x2800_0000` + (1 + GEILEN) × 4 KiB × hart (2 のべき乗に切り上げ) | hart あたり (1 + GEILEN) × 4 KiB |

### 4.3 IMSIC の置き場所と書き込みの経路

- 割込みファイルは hart ごとに持ち、コアの中 (`heliodor_core` の下の 1 モジュール) に置く。CSR (`*ireg`、`*topei`) からの読み書きを短い経路で済ませるためである。
- MMIO から見える IMSIC のレジスタは `seteipnum_le` (offset 0) だけで、書き込み専用である (`seteipnum_be` は持たない、読みは 0)。SoC の MMIO の復号で IMSIC の窓を hart と file の番号に分け、該当するコアへ 1 本の書き込みを届ける。今の MMIO は単一の DRAM 許可で直列化されている (`heliodor_soc_smp` のヘッダ) ので、同じサイクルに 2 つの書き込みが届くことは無い。
- 送り手は 3 種類ある。他の hart の store (Linux の IPI)、APLIC の MSI、M2 以降の DMA と IOMMU。M2 で I/O 側から来る MSI も同じ入口に入れる。
- 番号の範囲外 (`IMSIC_IDS` より大きい、または 0) の書き込みは捨てる。

### 4.4 CSR

Smaia/Ssaia の CSR を全て持つ。値の範囲を絞るもの:

- 主要割込みの優先度 (`iprio0`〜`iprio15`、`*iselect` 0x30〜0x3F) と `hviprio1/2` は read-only zero (仕様が許す)。優先度は既定の順になる。
- `mvien`/`mvip` は SSIP (1)、SEIP (9)、LCOFI (13) を持つ。13 番より上の局所割込みは無い。
- `hvien`/`hvip` の 13 番より上と `hvictl` は仕様の必須の範囲で持つ。`hvictl.IID` が 9 以外を表せるかは実装定義で、今回は最小の範囲にとどめる。
- `hstatus.VGEIN`、`hgeie`、`hgeip` は GEILEN ビットを持つ。SGEIP (12) が立つようになる。
- 【決定】(2026-12-05、ユーザ) GEILEN の既定は 1 (構成で 63 まで)。ゲスト用のファイルが足りないとき、Linux の KVM はソフトウェアで IMSIC を模倣する (auto モード) ので、1 つで機能は揃う。数を増やすと、1 hart で複数の VM を時分割するときの退避と復元が減る。ファイル 1 つは `IMSIC_IDS` = 255 で約 510 ビットのフロップと優先度エンコーダになる。
- `*iselect` 0x70 (`eidelivery`)、0x72 (`eithreshold`)、0x80〜0xBF (`eip`)、0xC0〜0xFF (`eie`) は該当するファイルを読み書きする。RV64 では奇数番の `eip`/`eie` は存在しない。`IMSIC_IDS` を超える部分は read-only zero。
- `vsiselect`/`vsireg`/`vstopei` は hstatus.VGEIN で選んだゲスト用のファイルを指す。VGEIN が無効なら仕様どおり不正命令か仮想命令になる。
- mstateen0 の AIA (59)、IMSIC (58) ビットと hstateen0 の同じビットが意味を持つようになる。

### 4.5 topei の計算

`*topei` は pending かつ enable の番号のうち最小のもの (eithreshold 未満に限る) である。`IMSIC_IDS` = 255 で 1 ファイル 255 ビットの優先度エンコーダになる。逐次の反復で書くと CP を握るので、64 ビットの語ごとの先頭検出を木で組み、語の間をもう一段の木で選ぶ。

【決定】(2026-12-05、ユーザ) topei はレジスタに置く (1 サイクル遅れ)。`fu_sys` は CSR 命令を最古になってから実行し、CSR の書き込みは retire 時に行ってその後 flush するので、claim (`csrrw stopei`) の後に次の CSR 命令が topei を読むまでには必ず flush と再フェッチが挟まり、遅れは CSR 命令から見えない。残る影響は MSI の到着から割込みが pending になるまでの 1 サイクルで、割込みはもともと非同期なのでソフトウェアから区別できない。優先度エンコーダの後ろで経路が切れる。

### 4.6 APLIC

- M ドメイン (root) と S ドメインの 2 つ。PLIC と同じく SoC に 1 つ置く。
- 配送は MSI モードだけを実装する (IMSIC がある構成では仕様が直接配送を必須にしない)。
- 【決定】(2026-12-06、ユーザ) direct モードは持たない。IMSIC を持たない小さな構成は PLIC 構成が受け持ち、ゲスト用ファイルと IOMMU の MSI 変換は IMSIC を前提にする。必要になれば APLIC に経路を足して後から入れられる。target レジスタの hart、guest、EIID から IMSIC への MSI 書き込みを作り、§4.3 の入口へ送る。
- ソースのモードは Inactive、Detached、Edge1/0、Level1/0 を持つ。`genmsi` を持つ。
- `mmsiaddrcfg`/`smsiaddrcfg` は M ドメインからだけ書ける。ファームウェアが設定して lock する。

### 4.7 外部 MMIO ポート

- PMA の device 領域の一部を SoC の外へ出す AXI4 マスタを足す (DRAM のポートとは別)。uncached で、1 回の転送は 8 バイト以下。
- 【決定】(2026-12-05、ユーザ) 窓の番地と大きさは構成定数とし、既定は `0x4000_0000`〜`0x7FFF_FFFF` (1 GiB) とする。32 ビットのアドレスしか出せない周辺からも見え、QEMU virt の PCIe 32 ビット窓と同じ位置である。DRAM より上の高位の窓は構成で足せるようにする (PCIe の 64 ビット BAR を持つ SoC 向け)。PMA の属性は IO。内蔵の UART はテストに使うので残す。
- 外部の割込みは APLIC (PLIC 構成では PLIC) のソースへ入れる。

### 4.8 バスエラー

- 読み: DRAM のラインフィルと uncached の読みで RRESP が OKAY でなければ、要求した load や fetch を access fault にする。ラインフィルなら、そのラインはキャッシュに入れない。投機的な load は、例外の情報を LQ に載せて retire 時に上げる (今の page fault と同じ経路)。
- 書き込み: SB と L2 の書き戻し、uncached の store の BRESP エラーは命令に結べないので、APLIC (PLIC) の専用ソースに割込みとして出す。記録のレジスタは M3 の RERI でまとめて作り、M1 では sticky ビットを MMIO から読めるようにするだけにとどめる。

### 4.8.1 手順 1 の設計 (2026-12-06)

調べた現状:

- 内蔵の装置 (CLINT、UART、PLIC、debug memory) の読みは、hart の D slot の単発の要求が memory_bus の読みの許可を得たサイクルに、装置が組合せで値を返す (mem_ctrl はこの許可をそのまま `o_hgrant` として通す)。書きは memory_bus の書きの許可のサイクルに装置に入る。外部の装置は応答に何サイクルもかかるので、この形に乗らない。
- 非キャッシュの load と store は `io_unit` が head で 1 つずつ実行する。load は先行する store がすべて見えて (`i_ordering_empty`) から出る。store の完了は「メモリ側が受け付けた」時点 (書きの許可) である。
- mem_ctrl の書き込みバッファは AWID 0 の FIFO で、B が順に返る前提で作られている。2 本目の AXI ポートを中に入れると、この前提が崩れる。

設計:

- PMA の `Target` に `EXT` を足す (`logic<2>` → `logic<3>`、`PMA_ATTR_W` 13 → 14)。外部 MMIO の窓は PMA 表に `EXT` の領域として載せ、SoC は番地ではなく PMA で判定する。既定の表には載せない (開発中の既定は今の挙動)。
- SoC に AXI4 マスタのモジュール `mmio_axi` を足す。DRAM のポートとも mem_ctrl とも独立で、転送は全体で同時に 1 本 (64 ビット、ARLEN/AWLEN 0、ID 0) とする。MMIO の性能は問わない。
  - 読み: hart の D slot の単発の要求で、PMA が `EXT` のものは memory_bus へ出さず、`mmio_axi` が受ける (hart 間はラウンドロビン)。R が来たサイクルに、その hart の D slot の許可とデータを `mmio_axi` が出す。
  - 書き: memory_bus の書きの許可のサイクルに `mmio_axi` が取り込む。`mmio_axi` が転送中なら、`EXT` への書きの許可を止める (今の「書き込みバッファが満杯なら止める」と同じ位置)。B を待ってから次の転送を受ける。
  - 順序: 転送が全体で 1 本なので、`EXT` への書きの後の `EXT` からの読みは、書きの B の後に出る。
- エラー:
  - 読み: RRESP が OKAY でなければ、D slot の許可と一緒にエラーをコアへ返す。dcache は `UNC_DONE` の事象にエラーのビットを載せ、`io_unit` は load を load access fault (cause 5、tval は VA) で完了させる。`IoOp` に VA を足す。mem_ctrl の DRAM と ROM の非キャッシュの単発の読み (`ST_UNCD`) も同じ経路でエラーを返す。
  - 書き: store は受け付けた時点で完了しているので、BRESP のエラーは sticky のビット (`o_mmio_err`) にする。割込みのソースへの接続は APLIC と一緒に行う (§4.6)。
  - キャッシュのラインフィル (dcache、icache、PTW) の読みのエラーは、MSHR と fill の経路に手が入るので手順 1 の後半に分ける。
- 検証: テストベンチに外部 MMIO の AXI スレーブのモデル (遅延と、番地で選ぶ SLVERR/DECERR) を置き、bare-metal の directed テストで、読み書き、書きの後の読みの順序、読みのエラーによる access fault、書きのエラーの sticky ビットを確かめる。既存のゲートは PMA 表に `EXT` が無いので、サイクル数が変わらないことを確かめる。

### 4.8.2 手順 1 後半の設計: ラインフィルの読みエラー (2026-12-06)

調べた現状:

- mem_ctrl は L2 ミスのラインを AXI のバースト 1 本で読み、全ビートが揃ってから L2 に install (IN op) し、L1 へ流す。D のラインは揃う前のビートを L1 へ先に渡す。I のラインは L2 に入れずに流す。今は R のエラーを sticky の `o_axi_err` に記録するだけで、データはそのまま使っている。
- 既に「install しない」経路がある: ライン読みの最中に同じラインへの書きが許可されると `iok` が落ち、IN op は L2 に入れずに要求元へ無効化を出す。L1 の MSHR はその無効化で fill を abort し、待っていた要求は FILL_ABORT で起きて要求し直す。
- 待ち手は fill id で fill に結び付いている: LQ の load (PARK FILL)、PTW の PTE 読みと A/D 更新の読み、atomic_unit (LR、AMO)、VU の load 要素。store の drain は fill id を持たず、毎サイクル出し直す。

設計:

- mem_ctrl: ライン読みのビートが OKAY 以外なら、そのスロットの `uerr` を立て、`iok` を落とす。L2 には入らず、要求元は既存の無効化で外れる (ディレクトリにも載らない)。`uerr` は要求元へ流すビートと一緒に `o_herr` で出る。最後のビートでは必ず全ビートの結果を含む。
- dcache の MSHR: 受けたビートに `i_mem_err` が付いていれば、その entry をエラーにする。エラーの fill は install せず (abort と同じ)、critical dword も渡さず、最後の事象を新しい `EvKind::FILL_ERR` にする。エラーより前に渡した critical dword は OKAY のビートなのでそのまま正しい。
- 待ち手は自分の fill id の FILL_ERR で precise な例外にする。要求し直すと同じエラーを繰り返すだけなので、要求し直さない。
  - LQ: entry に load access fault (cause 5) を記録し、次の再発行がそれを持って完了する (walk の fault と同じ経路)。tval は VA。
  - PTW: walk を access fault で終える (元のアクセスの種類の access fault、PTE の PMA/PMP 違反と同じ)。
  - atomic_unit: LR は cause 5、AMO と amocas は cause 7。
  - VU: load 要素の access fault (cause 5)。
  - 他の fill の FILL_ERR で起きた待ち手 (FILL_BUSY で待っていたもの) は、今と同じく要求し直す。
- store の drain: commit 済みの store なので precise にできない。drain の読み (RFO) がエラーで終わったら、dcache はそのラインを 1 つ覚え、次に来たそのラインの部分的な drain を書かずに受け取る (捨てる)。エラーは mem_ctrl の sticky (`o_axi_err`) に残っている。書きのエラーを sticky にする手順 1 の方針と同じ扱いである。ライン全体の drain は今と同じく write-through する。
- icache: フィルのビートか、uncached の命令読みのビートにエラーが付いたら、ラインを install せず、uncached のバッファも使わず、事象を新しい `IcEvKind::ERR` にする。IFU はそのラインを 1 つ覚え、次にそのラインを取りに行くときに f0 で instruction access fault (cause 1) にする (walk の fault を覚えるのと同じ形)。覚えたラインは flush で消える。
- prefetch のフィルのエラーは誰も待っていないので、install しないだけになる。

検証: `test_axi_err` の DECERR の領域 (スレーブの無い DRAM) で、キャッシュ可能な load、PTE の読み、AMO、命令フェッチ、部分的な store がそれぞれ想定の例外になる (store は例外なしで sticky が立つ) ことを directed テストで確かめる。既存のゲートはエラーが起きないので、サイクル数が変わらないことを確かめる。

### 4.8.3 手順 2 の設計: CSR と IMSIC (2026-12-06)

参照は AIA 仕様 (riscv-aia の `MSLevel.adoc`、`VSLevel.adoc`、`IMSIC.adoc`) と spike `b86c9bba` の実装 (`riscv/csrs.cc`、`riscv/imsic.cc`)。仕様が選択を許すところは spike と同じ選択にして、cosim でそのまま比べられるようにする。§4.4 の案から次の点を変える。

- `mvien` は SSIP (1) と SEIP (9) だけが書ける (LCOFI は read-only zero)。spike と同じで、仕様が強く勧める SEIP を含む。
- `hvien` と `hviprio1/2` は read-only zero。`hvictl` は全フィールド (VTI、IID 12 ビット、DPR、IPRIOM、IPRIO) を持ち、VS へ届ける割込みは `vstopi` の計算で決める (spike と同じ)。

構成:

- コアの引数 `AIA_EN` (既定 0) と `IMSIC_IDS` (既定 255)。0 のときは今と同じで、AIA の CSR は不正命令になる。SoC は `IRQ_ARCH` から渡す。
- `imsic_file` (`src/core/imsic_file.veryl`): 割込みファイル 1 つ。eip と eie (`IMSIC_IDS` + 1 ビット、番号 0 は 0 固定)、eidelivery (1 ビット、0 と 1)、eithreshold (番号を表せる幅)、topei のレジスタ (§4.5)。入口は 3 つ: MSI の set (番号の範囲外は捨てる)、CSR の間接読み (`*iselect` の値で組み合わせ回路で読む)、retire 時の CSR 書き込み。出力は topei と割込み信号 (eidelivery かつ topei ≠ 0)。手順 2 では M と S の 2 つを `heliodor_core` に置く。

CSR (Smaia/Ssaia、RV64):

- 新しい CSR: `mtopei`、`mtopi`、`mvien`、`mvip`、`stopei`、`stopi`、`hvien`、`hvictl`、`hviprio1/2`、`vstopei`、`vstopi`。`mireg` (0x351) を存在させる。`mireg2-6` は今と同じく無い。
- `*iselect` の実装値: 0x30〜0x3F の偶数 (`iprio`、read-only zero)、0x70 (`eidelivery`)、0x72 (`eithreshold`)、0x80〜0xBF と 0xC0〜0xFF の偶数 (`eip`、`eie`)。それ以外の値の `mireg`、`sireg` は不正命令 (VS からは仮想命令)。S から 0x70〜0xFF は `mstateen0`.IMSIC、0x30〜0x3F は `mstateen0`.AIA が要り、`mvien`.SEIP = 1 のときは 0x70〜0xFF と `stopei` が不正命令になる。合法性は今の `sireg` と同じくデコードで決める (`miselect` を `DecCsr` に足す)。
- GEILEN = 0 の間は `vsireg` の 0x30〜0xFF と `vstopei` は実装値が無い扱い (spike と同じく不正命令、VS からは仮想命令)。
- `sip`、`sie` は `mideleg` = 0 かつ `mvien` = 1 のビットで `mvip` と独立の `sie` ビットを見る。その S の割込みは `mideleg` で委譲されたものと同じく S へ取る。`mvien`.SEIP = 1 のとき `mip`.SEIP はソフトウェアの書いたビットを含まない。
- `mtopi`、`stopi` は既定の優先度順で選び、IPRIO は 1 (iprio が全て read-only zero のときの簡略形)。`vstopi` は `hvictl` を含めて仕様どおりに計算する。
- `mip`.MEIP と SEIP は、AIA 構成では M と S の割込みファイルの割込み信号になる (PLIC の入力の代わり)。

`*topei` の claim と `eip` の書き込みは、CSR 命令の読みと書きを 1 つの操作として扱う必要がある。今の CSR 命令は最古になった時点で読み、retire で書くので、その間に MSI が届くと、

- `csrrw rd, stopei, x0` が読んだ番号と別の番号 (後から届いた小さい番号) を claim してしまう。
- `csrs sireg` で `eip` を書くと、間に届いた MSI の pending ビットを読んだ時点の値で上書きして失う。

そこで retire 時の CSR 書き込みに、実行時に読んだ値を付ける (`SysPending` に `csr_rdata` を足す。最古の SYS op 1 つ分なので 64 ビット 1 本)。`*topei` の書き込みは読んだ値の番号を claim する。`eip` の書き込みは読んだ値から変えたビットだけを今の値に当てる (立てたビットを立て、落としたビットを落とす)。間に届いた MSI は命令の後に届いたのと同じ結果になる。

検証:

- `imsic_file` の単体テスト (番号の範囲、threshold、claim と MSI の同時、topei)。
- directed (M と S のファイル、cosim 付き): 自分と他の hart のファイルへの MSI で割込みを受けて `*topei` で claim する、eidelivery と eithreshold、`mvien`/`mvip` による S への仮想割込み、`*iselect` の範囲外と奇数番、stateen。spike の cosim には、DUT のファイルが受けた MSI を spike の同じファイルにも pend させる口を足す。
- AIA_EN = 0 の既存のゲートはサイクル数が変わらないこと。

### 4.8.4 手順 3 の設計: APLIC、ファームウェア、DTB (2026-12-06)

参照は AIA 仕様の `AdvPLIC.adoc`。§4.6 から次の点を具体化する。

- MSI の宛先番地は APLIC に固定で持つ。`mmsiaddrcfg`/`mmsiaddrcfgh`/`smsiaddrcfg`/`smsiaddrcfgh` はリセット時から L = 1 で、§4.2 の番地 (Base PPN、LHXW = hart 番号の幅、LHXS = 0) を読める read-only の値にする。仕様が勧める形 (ソフトウェアに MSI の宛先を変えさせない) で、ファームウェアの設定は要らない。S の Linux はこのレジスタを書かず、IMSIC の DTB から同じ値を計算する。
- 番地を作らず、target の hart 番号と M/S をそのまま §4.3 の MSI の入口へ送る。番地の式は固定値で恒等になるので、計算する回路を持たない。
- ドメインは M (root、`0x0C00_0000`) と S (`0x0D00_0000`) の 2 つで、各 16 KiB (IDC は持たない)。S は M の唯一の子 (Child Index は 0 だけ)。S は葉なので D = 1 の書き込みはレジスタ全体を 0 にする。
- `domaincfg`.DM は read-only 1、BE は read-only 0。`genmsi` は各ドメインに 1 つ。
- SM は Inactive、Detached、Edge1/0、Level1/0 を持ち、予約値 (2、3) の書き込みは Inactive にする。pending の set と clear は仕様の「Precise effects」の MSI モードの規則どおり。
- 1 つのソースはどちらか 1 つのドメインでだけ有効なので、pending、enable、target の配列はソースごとに 1 組とし、M の D ビットで持ち主のドメインを決める。持ち主でないドメインからは 0 が読める。
- 送る MSI は 1 段のレジスタに積む。選ぶ順は M の `genmsi`、S の `genmsi`、番号の小さいソース。レジスタに積んだ時点でソースの pending を落とす (仕様の「MSI を送ったら落とす」)。SoC はコアの store による IMSIC への書き込みを優先し、その間は APLIC の MSI を待たせる。
- `APLIC_SRCS` は 31 (今の PLIC と同じソース番号、UART は 10)。EIID の幅は IMSIC の番号の幅。

SoC (`IRQ_ARCH` = AIA): PLIC を置かず APLIC を置く (§4.10 の決定を手順 3 で先に入れる。PLIC 構成は変わらない)。外部割込みのソースは PLIC と同じ線を APLIC に入れる。

ファームウェアと DTB:

- `linux_boot_fw.S` に `-DAIA` を足す。全 hart で `mstateen0` の AIA (59)、IMSIC (58)、CSRIND (60) を立てる。hart 0 は APLIC の M ドメインで全ソースを S へ委譲する (`sourcecfg[i]` = 0x400)。SBI の IPI と HSM は今の CLINT のまま。
- 7.1 の AIA 版の DTS (`heliodor_71a*.dts`): CPU の ISA に `smaia`、`ssaia` を足し、IMSIC の S ファイル (`riscv,imsics`、`riscv,num-ids` = 255) と APLIC の S ドメイン (`riscv,aplic`、`msi-parent`) のノードを置き、PLIC のノードを外す。UART の割込みは APLIC の 10 番 (level high)。
- カーネルの設定に IMSIC と APLIC (MSI) のドライバを足す。PLIC 版の 7.1 の hex は変えず、AIA 版を別の variant (`71a`) として作る。Linux 7.1 は IMSIC があると IPI に IMSIC を使うので、N=2 boot で hart 間の MSI が動く。

検証:

- `aplic` の単体テスト: 委譲と S の sourcecfg の消え方、edge と level と detached の pending の規則、setip/clrip/setie/clrie (番号版を含む)、IE、`genmsi` の Busy、target から作る MSI、MSI を待たされたときの保持。
- directed (`test/aia/aplic.S`、AIA 構成の SoC): 外部割込みの線 (`EXT_IRQ_SRC` の代わりにテストから動かせるソース) を S ドメインへ委譲し、IMSIC の S ファイルで受けて claim する。M ドメインのソースは M ファイルへ届く。`genmsi`。
- 7.1 の AIA 版の N=1、N=2 boot (W2)。PLIC 構成の既存ゲートはサイクル数が変わらないこと。

### 4.8.5 手順 4 の設計: ゲスト用の割込みファイル (2026-12-06)

参照は §4.8.3 と同じく AIA 仕様と spike `b86c9bba` (`csrs.cc` の `hstatus`、`hgeip`、`vstopi`、`aia_ireg_proxy_csr_t`、`vstopei_csr_t`)。

構成:

- コアの引数 `GEILEN` (既定 0、`AIA_EN` のときだけ効く)。SoC の引数 `GEILEN` (既定 1) を AIA 構成でコアへ渡す。
- ゲスト用ファイル 1〜GEILEN を `imsic_file` で作る。読み書きの選択は `vsiselect`。`hstatus.VGEIN` で選んだファイルが `vsireg`/`vstopei` (VS からは `sireg`/`stopei`) になる。

CSR (spike と同じ選択):

- `hstatus.VGEIN` は WLRL。GEILEN を超える値の書き込みは前の値を残す。
- `hgeip` のビット g はファイル g の割込み信号 (eidelivery かつ topei ≠ 0)。`hgeie` はビット 1〜GEILEN が書ける。`mip`/`hip`.SGEIP は `hgeip & hgeie` の OR で、`mideleg`.SGEIP は read-only 1、`mie`/`hie`.SGEIE は書ける。SGEI は HS で取り、既定の優先度は STI の次、VS の割込みの前。
- VSEIP は `hvip.VSEIP` と、VGEIN が選んだファイルの割込み信号の OR (`hgeie` に依らない)。`vstopi` で VGEIN ≠ 0 の VS 外部割込みの IPRIO は 255。
- 合法性 (デコード): `vsireg` (HS/M) と VS の `sireg` は、VGEIN がファイルを指し、`vsiselect` が 0x70、0x72、0x80〜0xFF の偶数のときだけ届く。VS からは `hstateen0`.IMSIC も要る。`vstopei` (HS/M) と VS の `stopei` は VGEIN がファイルを指すときだけ。外れは HS/M で不正命令、VS で仮想命令。`vsireg2-6` は今と同じく無い。
- retire 時の書き込み番地の変換 (`sireg` の 0x40〜0x5F をカウンタへ写す) は V = 0 のときだけにする。VS の `sireg` が retire するようになり、HS の `siselect` で HS のカウンタを書き換えてしまうのを防ぐ。

MSI の経路:

- IMSIC の S の窓は hart あたり 2^⌈log2(1 + GEILEN)⌉ ページで、ページ (h << GW) + g が hart h の S ファイル (g = 0) かゲスト用ファイル g。GEILEN = 1 で hart あたり 2 ページ。M の窓は変えない。
- APLIC: S ドメインの `target` が guest index (0〜GEILEN、超える値は 0) を持ち、MSI に載せる。M ドメインと `genmsi` は 0。`mmsiaddrcfgh`.LHXS = ⌈log2(1 + GEILEN)⌉。
- ホストの 7.1 の DT の IMSIC に `riscv,guest-index-bits` = <1> と 2 ページ/hart の大きさを書く (Linux は S ファイルの番地をこれで計算する)。

cosim: AIA の map では spike の GEILEN を 1 にする。spike は processor の構築時に既定の GEILEN (31) で IMSIC を作るので、shim で GEILEN を設定した後に IMSIC を作り直す。ゲスト用ページへの store は spike のゲスト用ファイルを pend させる。

検証:

- `aplic` の単体テストに S の target の guest index と LHXS を足す。
- directed `test/aia/guest.S` (1 hart、cosim 付き): hgeie の幅、mideleg.SGEIP、VGEIN の WLRL、VGEIN = 0 の vstopei、vsireg による eidelivery と eie、ゲスト用ページへの MSI で hgeip、hip.VSEIP、vstopei、HS で取る SGEI、VS へ届く外部割込みと stopei の claim、VS からの sireg、VGEIN = 0 や hstateen0.IMSIC = 0 での仮想命令と不正命令。
- hvlinux の AIA 版 (`test_soc_hvlinux_aia`、`make -C test/hv aia GUEST=Image`): hypervisor を `-DAIA` で作り、VGEIN = 1 にしてゲストの IMSIC のページ (ゲスト物理 0x2800_0000) を hart 0 のゲスト用ファイル 1 へ G-stage で写す。ゲストの DT に `ssaia` と IMSIC を置く。ファームウェアは mstateen0 と hstateen0 の AIA、IMSIC、CSRIND を立てる。
- 7.1 の AIA 版 N=1、N=2 boot を新しい DT で取り直す。PLIC 構成の既存ゲートはサイクル数が変わらないこと。

### 4.9 ファームウェアと DTB

- `test/linux/fw/linux_boot_fw.S` に AIA の初期化を足す: mstateen0 の AIA、IMSIC、CSRIND を立てる、APLIC M ドメインで全ソースを S ドメインへ委譲し `smsiaddrcfg` を設定して lock する。IPI は今の SBI (CLINT の msip) のまま動く。Linux 7.1 は IMSIC があると IPI に IMSIC を使う。
- 7.1 の DTB に IMSIC (`riscv,imsics`) と APLIC (`riscv,aplic`) のノードを足した AIA 版を作る。5.15 と 6.6 の DTB は変えない。
- hypervisor (`test/hv/hv.c`) は、ゲスト用ファイルのページをゲストの G-stage に写し、hstatus.VGEIN を設定する。ゲストの DTB に IMSIC のノードを足す。

### 4.10 既定を切り替えた後のゲート

【決定】(2026-12-05、ユーザ、案 (b)) 既定の SoC は AIA にして PLIC を置かない。Linux 5.15 のゲート (N=1、2、4 boot、golden lockstep) は PLIC 構成に固定する。6.6 も AIA のドライバを持たないので同じく PLIC 構成に固定する。AIA の動作は 7.1 の boot ゲートで確かめる。lockstep の golden (旧コア、5.15) はそのまま使える。

#### 4.10.1 手順 5 の設計 (2026-12-06)

- `heliodor_soc_smp` の `IRQ_ARCH` の既定を AIA にする。SoC を組み込む側が何も指定しなければ AIA の構成になる。
- ベアメタルのプログラムを走らせる harness (`arch_soc_harness`、`axi_dir_harness`、`spec_soc_harness`) は SoC の既定に従う。`arch_soc_harness` は `IRQ_ARCH` を引数に持ち、PMA の表は常に `MAP_AIA` を使う。PLIC 構成では AIA の窓に装置が無く、触れればバスエラーになるが、PLIC を前提とするテストはそこを触らない。表を構成ごとに分けないのは、表の大きさが違う配列の引数を構成で選べないためである。
- 次のテストは PLIC で走らせる。harness の `IRQ_ARCH` の既定値がこの規則を持つので、生成済みのテストは作り直さない。
  - golden lockstep (`CK_EN`): golden は AIA を持たない旧コアである。AIA で GEILEN ≥ 1 だと `mideleg`.SGEIP が read-only 1 になり、trace に載る CSR の書き込み後の値が golden と違う (rv64si の env が `mideleg` を書く)。
  - PLIC のソースに割込みを入れるもの (`EXT_IRQ_SRC`、`IRQ_SRC`)。
  - AIA を持たないコアの CSR を確かめる probe (`mi_csr_warl`、`mi_csrind`)。gate list の `plic=1` で指定する。
- ビルド済みのイメージを走らせる harness (`boot_soc_harness`、`gdb_soc_harness`) は既定を PLIC のままにする。イメージの DTB が割込みコントローラを決めており、5.15、6.6、7.1 の各イメージは PLIC を記述している。AIA のイメージ (7.1 AIA、hvlinux の AIA 版) は今どおり `IRQ_ARCH: AIA` と `MAP_BOOT_AIA` を渡す。
- 回帰の手順に 7.1 AIA の N=2 boot と hvlinux の AIA 版を足す。5.15 のゲートと hvlinux (PLIC) の基準は変わらない。

## 5. M1 の検証

- 単体: IMSIC と APLIC のモジュールテスト (番号の範囲、threshold、claim、edge と level、委譲、MSI の生成)。
- directed: M、S、VS の各ファイルで外部割込みを受けて claim する bare-metal のテスト。stateen、VGEIN の不正値、`*iselect` の範囲外を含む。
- spike cosim: spike は IMSIC と APLIC を持つので、DUT の IMSIC が受けた MSI を spike の対応するファイルにも pend させる shim を足す (`cosim/spike/src/shim.cc`)。DTB の番号の数は `IMSIC_IDS` に合わせ、ソフトウェアは範囲外を触らない。
- Linux: 7.1 の N=1、N=2 boot (W2、W4) を AIA 構成で通す。N=2 で IMSIC の IPI と hart 間の MMIO 書き込みが動く。hvlinux はゲスト用ファイルを使う版を足す。
- 既存のゲートは開発中は今の既定 (PLIC) で回し、サイクル数は変わらないこと (CSR を足しただけでは retire の列は変わらない) を確かめる。
- ACT には AIA のテストが無いので、`heliodor.yaml` に Smaia/Ssaia を宣言しても機械検証は増えない。

## 6. M2 I/O 経路と IOMMU (概要)

- I/O coherent なスレーブポート (AXI4) を L2 に入れる。I/O 側はキャッシュを持たないので、L2 ディレクトリは大きくならない。書き込みは L1 のコピーを無効化してから L2 に入れる。メモリ系の変更なので、各段階で N=4 boot を回す。
- 検証用の DMA エンジン: ディスクリプタで連続、ストライド、ランダムのアクセスを作り、帯域と遅延を数える。SoC の部品として合成できる形にする。
- 【決定】(2026-12-05、ユーザ) 同じ独自エンジンを 2 通りに使う。性能測定と IOMMU の機能の検証は bare-metal (テストのファームウェアが IOMMU の表を組む)。Linux の IOMMU 経路の検証は、エンジンを dmaengine の提供側として扱う小さなドライバを `test/linux` に置き、`dmatest` で負荷をかける。既存 IP (DesignWare AXI DMAC など) との互換は作らない。virtio-mmio のデバイスをテスト環境に置く案は、実際のデバイスに近い検証として M2 の後に必要なら考える。
- IOMMU: RISC-V IOMMU 仕様に従う。デバイスコンテキスト (DDT) と プロセスコンテキスト (PDT) の表引き、2 段の変換、IOTLB、コマンドキューと fault キュー、MSI の変換 (IMSIC へ)、性能カウンタ (`iohpmcycles`、`iohpmctr`)。ATS と page request は持たない。
- 【決定】(2026-12-05、ユーザ) リセット時のモードは Bare (素通し) とし、IOMMU のドライバを持たないソフトウェアでも DMA が動くようにする。
- 性能: 2 段変換のミスは入れ子の表引きで最大 15 回ほどの読みになる。最初は機能と性能カウンタを作り、DMA エンジンの負荷で素通しと変換ありを比べてから、page walk cache、ミス中のヒット、複数のウォーカーなどを足す。資源量の調整はしない (Phase 16 と同じ方針)。
- Linux の RISC-V IOMMU のドライバは 7.1 にある。7.1 の設定は今 `IOMMU_SUPPORT` を無効にしている。

### 6.1 M2 の設計 (2026-12-06)

#### 構成定数

| 定数 | 値 | 既定 (開発中 → 完了時) | 意味 |
|---|---|---|---|
| `IO_SLOTS` | 0〜8 | 0 → 4 | I/O 側の同時に進む line 操作の数。0 なら I/O 経路を作らない |
| `IO_SLV` | 0、1 | 0 → 1 | SoC の外から来る DMA を受ける AXI4 スレーブポート |
| `DMA_EN` | 0、1 | 0 → 1 | SoC 内の DMA エンジン |
| `IOMMU_EN` | 0、1 | 0 → 1 | I/O 経路の IOMMU。0 なら素通し |
| `IOTLB_N` | 4〜64 | 16 | IOTLB の entry 数 (fully associative) |
| `DID_W` | 1〜24 | 8 | device_id の幅 (AxUSER で運ぶ) |

`IO_SLOTS` が 0 の構成は今の SoC と同じ回路になる (mem_ctrl のスロットも生成しない)。

#### I/O コヒーレントな経路 (`io_home`)

- mem_ctrl に I/O 用のスロットを `IO_SLOTS` 個足す。今ある SBA のスロットと同じく hart に属さないスロットで、SBA の 1 本は I/O スロットとは別に残す。
- 読み: line 単位のコヒーレントな読み。I-cache の fill (`i_iread`) と同じく、所有されている line は recall engine で持ち主から戻し、L2 に当たればそこから、外れれば DRAM から 8 beat を読む。sharer を足さず、L2 に install しない (I/O 側はキャッシュを持たないので、ディレクトリは大きくならない)。
- 書き: line 単位で strobe 付き。SBA の書き込みと同じく、所有されている line を戻すまで LOOKUP で待ち、スロットで line を押さえたまま SoC の書き込み channel を取る。書き込みは全ての sharer を無効化し、L2 に当たれば merge し、write buffer から DRAM へ出る (`i_w_nohart`)。書き込みの完了 (AXI の B) は write buffer が受け付けた時点とする。後から来るどの読みも write buffer を追い越さない (mem_ctrl の今の規則)。
- 同じ line の操作は今の per-line serialization で順序が付く。I/O スロットどうしの順序は下の AXI スレーブが付ける。
- 公平性: I/O スロットは accept の優先順位で hart のスロットの後に置き、書き込み channel のローテーションに 1 つの席として加わる。hart の進行を止めないことを N=4 の負荷試験で確かめる。

#### AXI4 スレーブ (`io_axi_slv`)

- 64 ビットのデータ、40 ビットのアドレス。INCR と WRAP を受け、FIXED は SLVERR を返す。AxSIZE は 8 バイト以下。
- burst を line ごとの操作に分けて I/O スロットへ渡し、結果をつなげて返す。読みの戻りは AXI の規則どおり同じ ID の中で順序を守る (並べ直しの buffer を持ち、ID ごとの順を保つ)。異なる ID の間は追い越してよい。
- 同じ line への読みは AR の順にデータを取る。先の読みが mem_ctrl に受け付けられるまで、同じ line の後の読みを出さない (2026-12-07、DMA エンジンのコヒーレンスの試験で、同じ line への読みが並んで出ると後の読みが古い値を返すことが見つかった)。
- 宛先の復号: DRAM は上の経路。IMSIC の窓への 4 バイトの書き込みは MSI として §4.3 の入口へ送る (APLIC、hart の store と同じ arbiter に 3 つ目の送り手として入る)。それ以外の番地 (ROM、他の MMIO、何も無い番地) は DECERR を返す。
- exclusive access は持たない (EXOKAY を返さないので、仕様どおり失敗として見える)。
- AxUSER で `{pv, pid[7:0], did[DID_W-1:0]}` を運ぶ。IOMMU が無い構成では使わない。
- SoC 内の DMA エンジンと IOMMU の表引きと、外部のスレーブポートの 3 つが、IOMMU の後ろで 1 本の I/O 経路に合流する。

#### DMA エンジン (`dma_engine`)

- SoC の MMIO に 4 KiB のレジスタ窓を持つ (`0x1001_0000`)。チャネルは 2 本 (一方に負荷、他方で遅延を測る使い方ができる)。
- ディスクリプタはメモリ上の連結リストで、エンジン自身が I/O 経路で読む。1 つのディスクリプタが 1 つの操作を表す。
  - copy: src から dst へ len バイト。
  - fill: dst に 64 ビットの値を len バイト書く。
  - stride: src (または dst) を elem バイトずつ stride おきに count 回。
  - random: LFSR が作る line 番地へ、指定した窓の中で count 回の読み (または書き)。帯域と遅延の測定用で、データは捨てる。
- 同時に出す要求の数をチャネルごとに設定できる (1〜`IO_SLOTS`)。
- 数えるもの: 転送バイト数、経過サイクル、要求ごとの遅延の和と最大値、IOMMU の変換を待ったサイクル。
- 完了の通知: APLIC の割込みソース 1 本 (ワイヤ) と、MSI (アドレスとデータのレジスタを持ち、完了時に書く)。MSI は IOMMU の MSI 変換の検証に使う。
- device_id はチャネルごとのレジスタ (既定はチャネル番号)、PASID もチャネルごとのレジスタで持つ。実際のデバイスは device_id を自分で選べないが、IOMMU の検証で複数の device context を引くために書けるようにする。M ドメインからだけ書けるように、レジスタ窓の後半を M 専用の別ページに置く (`0x1001_1000`、PMP で S から隠す)。
- 番地はエンジンから見た IOVA (IOMMU が無い、または Bare なら PA)。エラー (DECERR、SLVERR、IOMMU の fault) はチャネルを止め、状態レジスタに残す。

##### レジスタとディスクリプタ (手順 2 で実装、2026-12-07)

S のページ (`0x1001_0000`) と M のページ (`0x1001_1000`) のどちらも、チャネル c の組は `0x100 * c` に置く。レジスタは全て 64 ビットで、バイトの strobe が効く。予約の番地は 0 を読む。

| オフセット | 名前 | 種類 | 意味 |
|---|---|---|---|
| S `0x00` | `CTRL` | RW | [0] START (idle のときに 1 を書くと STATUS とカウンタを消して `DESC` から走る。読むと 0)、[1] IE (ワイヤの割込み)、[2] MSIE (止まったときに MSI) |
| S `0x08` | `STATUS` | R/W1C | [0] BUSY、[1] DONE (W1C)、[2] ERR (W1C)、[5:4] エラーの AXI 応答、[10:8] エラーの場所 (0 ディスクリプタの読み、1 読み、2 書き、3 MSI、4 不正なディスクリプタ) |
| S `0x10` | `DESC` | RW | 最初のディスクリプタ (64 バイト境界)。走っている間は今のディスクリプタを読む |
| S `0x18` | `MAXOUT` | RW | 同時に出す要求の数。0 は 1、`IO_SLOTS` を超える値は `IO_SLOTS` として扱う。リセット値は `IO_SLOTS` |
| S `0x20` | `MSIADDR` | RW | MSI の番地 |
| S `0x28` | `MSIDATA` | RW | [31:0] MSI のデータ |
| S `0x30` | `ERRADDR` | R | 失敗したアクセスの番地 (不正なディスクリプタならその番地) |
| S `0x40` | `BYTES` | R | 転送したバイト数 (要求が終わった時点で足す) |
| S `0x48` | `CYCLES` | R | 走っていたサイクル数 |
| S `0x50` | `REQS` | R | 終わった要求の数 |
| S `0x58` | `LATSUM` | R | 要求ごとの遅延の和 |
| S `0x60` | `LATMAX` | R | 遅延の最大値 |
| S `0x68` | `XWAIT` | R | 変換を待ったサイクル数 (IOMMU が無い間は 0) |
| M `0x00` | `DEVID` | RW | device_id (`DID_W` ビット、リセット値はチャネル番号) |
| M `0x08` | `PASID` | RW | [7:0] PASID、[8] PV |

`DEVID` と `PASID` は AxUSER の `{pv, pid, did}` に載る。

- ディスクリプタは 64 バイト境界の 1 line で、8 つの dword: `NEXT` (0 で終わり)、`CTRL`、`SRC`、`DST`、`LEN`、`STRIDE`、`PATTERN`、`SEED`。`CTRL` は [1:0] 操作、[4] DIR、[9:8] log2(ELEM / 8) (ELEM は 8〜64 バイト)、[21:16] WIN、[63:32] COUNT。
- copy は `SRC`、`DST`、`LEN` が 8 の倍数。fill は `DST` と `LEN` が 8 の倍数。stride は `SRC`、`DST`、`STRIDE` が ELEM の倍数で、DIR 0 が src 側、DIR 1 が dst 側に stride をかける。random は DIR 0 が `SRC` からの読み (データは捨てる)、DIR 1 が `DST` への `PATTERN` の書きで、窓は 2^WIN line、LFSR は 32 ビット (`SEED` が 0 なら 1)。規則に合わないディスクリプタは場所 4 のエラーで止まる。
- 要求は line の中に収まる 1 つの burst (copy と stride は読みと書きの組)。copy は両側の line 境界で切る。チャネルごとに AXI の ID を 1 つ使い、要求は順に出て順に終わる。次のディスクリプタは今のディスクリプタの要求が全て終わってから読む。遅延は最初のアドレスの handshake から最後の応答 (読みの最後の R、書きの B) まで。
- 止まるとき (リストの終わり、または最初のエラー応答の後に飛んでいる要求を待ち終えたとき)、MSIE なら `MSIDATA` を `MSIADDR` に 4 バイトで書き (先の書き込みが全て終わってから)、その後 DONE (エラーなし) か ERR を立てる。ワイヤの割込みは IE && (DONE || ERR) のレベル。
- APLIC のソース番号: チャネル 0 が 12、チャネル 1 が 13 (`soc_pkg::DMA_SRC`)。
- SoC の中では `io_axi_mux` が外部のスレーブポート (ソース 0) と DMA エンジン (ソース 1) を `io_axi_slv` の前で合流させる。スレーブ側の ID は `{ソース, ID}` で 1 ビット広がる。AR と AW はラウンドロビンで、出した要求は受け付けられるまで替えない。W は受け付けた AW の順に通す。
- テスト: `test/dma` (`dma_ops.S`、`dma_coh.S`、`dma_bw.S`) と `tb/test_dma.veryl`。PMA の表は `tb_platform_pkg::MAP_AIA_DMA`。

#### IOMMU (`iommu`)

- RISC-V IOMMU 仕様 1.0 に従う。レジスタ窓は 4 KiB で QEMU virt と同じ `0x0301_0000` に置く。
- capabilities: Sv39 と Sv39x4、MSI_FLAT、PD8 (8 ビットの PASID)、HPM。持たないもの: Sv48 以上、MSI_MRIF、ATS、page request、AMO_HWAD (A/D は表に立っている必要があり、無ければ fault)、ビッグエンディアン。
- 割込みの出し方 (IGS) は WSI。cq、fq、pmu の 3 本を APLIC のソースにつなぐ。
- 構造: 要求は IOTLB を引き、外れたら 1 つのウォーカーが DDT (1、2、3 段)、PDT、1 段目と G 段の表を入れ子で引く。表引きとキューの読み書きは I/O 経路を通るので、hart のキャッシュとコヒーレントになる。device context と process context はそれぞれ小さなキャッシュ (DDTC、PDTC) に持つ。
- IOTLB の tag は `{GSCID, PSCID, IOVA の page 番号, 段の種類}`。2 段の結果は合成した 1 entry として持つ。
- 外れている間、同じ device の後ろの要求は待つ (最初はミス中のヒットを持たない)。
- コマンドキュー: IOTINVAL.VMA、IOTINVAL.GVMA、IODIR.INVAL_DDT、IODIR.INVAL_PDT、IOFENCE.C (AV と WSI を含む)。それ以外は不正命令として cqcsr に記録する。
- fault キュー: 仕様の fault record を書き、fqcsr と ipsr を立てる。
- MSI 変換: device context の `msiptp` が flat モードのとき、IMSIC の窓に当たる GPA の書き込みを MSI の page table で変換する。
- HPM: `iohpmcycles` と `iohpmctr` 1〜7。事象は仕様の番号 (untranslated 要求、IOTLB ミス、DDT walk、PDT walk、1 段目と G 段の walk)。
- リセット時の `ddtp.iommu_mode` は Bare (§6 の決定)。Off にした後の要求は全て fault になる。

##### IOMMU の実装 (手順 3、2026-12-07)

- モジュールは `src/peripheral/iommu.veryl`。SoC の `IOMMU_EN` (既定 0) で `io_axi_mux` と `io_axi_slv` の間に入る。`IOTLB_N` (既定 16) は SoC の定数、DDTC と PDTC は 4 entry ずつ (モジュールの定数)。レジスタは `soc_pkg::IOMMU_BASE` (`0x0301_0000`) の 4 KiB。PMA の表は `tb_platform_pkg::MAP_AIA_IOMMU` (`MAP_AIA_DMA` にこのページを足したもの)。
- I/O 経路: IOMMU の中に `io_axi_mux` をもう 1 つ置き、変換した burst (ソース 0、ID は上流の ID) と IOMMU 自身の読み書き (ソース 1、ID 0) を合流させる。`io_axi_slv` の ID はさらに 1 ビット広がる。W、R、B は上流と素通しでつなぐ。変換は 1 本ずつ (AR と AW はラウンドロビン)、burst ごとに 1 回で、変換中は後ろの要求を受け付けない。
- fault になった burst は FIXED burst として `io_axi_slv` へ送る。`io_axi_slv` は FIXED に全ての beat で SLVERR を返し、書き込みの W も受け取るので、エラーの応答は同じマスタの他の応答の中で順序を保つ。fault record は burst を送る前に書く。
- capabilities は `0x0000_0068_5042_0210` (version 1.0、Sv39、Sv39x4、MSI_FLAT、IGS = WSI、HPM、PAS 40、PD8)。fctl は WSI = 1 の読み出し専用。pq 系のレジスタ、`msi_cfg_tbl`、`tr_req_*` は 0 を読む。
- 割込み: icvec のベクタ 0〜2 を 3 本のワイヤにし、APLIC のソース `soc_pkg::IOMMU_SRC` + v (14、15、16) につなぐ。icvec のリセット値は civ 0、fiv 1、pmiv 2 (cq 14、fq 15、pmu 16)。各フィールドは 2 ビットで、3 以上の書き込みはそのフィールドを変えない。piv は 0 固定。
- キャッシュ: DDTC は DC の必要な部分 (tc の DTF、PDTV、DPE と iohgatp、PSCID、fsc、msiptp、MSI の mask と pattern)、PDTC は {device_id, process_id} を tag にした PC。IOTLB は 4 KiB の entry で、tag は {1 段目あり, G 段あり, GSCID, PSCID, IOVA の page}、中身は合成した PPN と読み書きの許可 (手順 5 で大きいページの entry、walk の cache、G 段の TLB、先読みを足した。下の「性能」)。許可の無いヒットは walk をやり直してその entry を上書きする。MSI の変換は IOTLB に入れない。
- ウォーカーは 1 つで、G 段の変換をサブルーチンとして 1 段目の PTE の番地、PDT の番地、最後の GPA に使う。Svnapot の 64 KiB の page は両方の段で扱う (Linux 7.1 の page table が常に使う)。A が無い、書き込みで D が無い leaf は page fault (AMO_HWAD なし)。
- HPM: `iohpmcycles` と `iohpmctr1`〜`7`。事象 1 (burst ごと)、4 (IOTLB ミス)、5 (DDT walk)、6 (PDT walk)、7 (1 段目の walk)、8 (G 段の walk、暗黙の変換も 1 回ずつ数える) と、仕様の ID のフィルタ (DMASK を含む)。それ以外の eventID の書き込みは 0 になる。`iocountinh` のリセット値は 0。
- DMA エンジンの `XWAIT` は、そのチャネルの burst が IOMMU の中で walk か fault record の書き込みを待つサイクル数 (DDTC、PDTC、IOTLB に当たるときの数サイクルも含む。Bare では 0)。

仕様の範囲内で選んだこと:

- `ddtp.busy` は常に 0。`cqcsr.busy` と `fqcsr.busy` は queue が on と off の間を移る間だけ 1。ddtp への書き込みは DDTC と PDTC を消す (仕様では残してもよい)。
- コマンドは、変換中の要求が無いときに実行する (実行中は新しい要求を受け付けない)。IOTINVAL.GVMA は address を見ず、GSCID の entry を全て消す。IOTINVAL.VMA は global の印を持たないので、PSCID の指定で global の mapping も消す。IOFENCE.C の PR と PW は、送り出した burst の応答が全て戻るまで待つ。予約ビットが立ったコマンド (NL と S の拡張も含む) は不正命令。
- 要求は全て untranslated で、特権は U として扱う (AxUSER に特権が無いので、PC の ENS と SUM は効かない)。
- PALEN を超える PTE や表の番地は access fault (表ごとの load access fault)、queue の番地が超えれば cqmf と fqmf。
- DTF は DC が見つかった後の fault の記録を全て止める (仕様で DTF でも記録するのは 256〜259 などの DC を探す段階の fault)。
- `iohgatp` が Bare で `msiptp` が Off でない DC は misconfigured (仕様の推奨)。

テスト: `test/iommu/iommu.c` (ファームウェアは表を組むので C で書いた。`start.S`、`iommu.ld`、`Makefile`、`iommu.hex`) と `tb/test_iommu.veryl`。DMA エンジンのチャネル 0 を要求元にし、DEVID と PASID を M のページで変える。`test_iommu_ops` (Bare、Off、1LVL の 1 段、HPM の数、DDTC と IOTLB のヒット、Svnapot と 2 MiB page、1 段目の fault、無効な DC、misconfigured な DC、DTF、PDTV の無い PASID、IOTINVAL.VMA、2LVL の 2 段、G 段の fault (暗黙の walk を含む)、PD8、無効な PC、IODIR.INVAL_PDT、IODIR.INVAL_DDT、IOTINVAL.GVMA、IOFENCE.C の AV と WSI、MSI の flat 変換で hart が割込みを受けること、無効な MSI PTE、HPM の overflow 割込み、inhibit、fault queue の割込み、3LVL、不正命令)、同じものを止まる DRAM で回す `test_iommu_ops_bp`、Bare で DMA のテストを回す `test_iommu_dma_ops_bare`、`test_iommu_dma_ops_slv_bare`、`test_iommu_dma_coh_2hart_bare`。いずれも `#[ignore]` なしで、10 万サイクル以下。

#### Linux

- `test/linux` の 7.1 に `CONFIG_RISCV_IOMMU` と `CONFIG_DMATEST` を入れ、DTB に IOMMU (`riscv,iommu`) と DMA エンジンのノード (`iommus = <&iommu 0>`) を足した AIA 構成のイメージを作る。
- DMA エンジンのドライバ (dmaengine の提供側、memcpy だけ) を `test/linux` に置く。ベンダの compatible は `heliodor,dma`。
- boot の中で dmatest を短く走らせ、結果を数えて pass/fail を決める。N=1 と N=2 で回す。

##### Linux (手順 4、2026-12-07)

- イメージ: `test/linux/build.sh 71io`。71v の設定から V を外し、`configs/heliodor_kernel_71io.frag` (`RISCV_IOMMU`、`IOMMU_DEFAULT_DMA_STRICT`、`DMATEST`、`HELIODOR_DMA`、dmatest の引数を入れた強制のコマンドライン) を足す。1 回の build で `linux_dram_71io.hex` と `linux_dram_71io_2hart.hex` を作る。既存の 71a のイメージとゲートは変えていない。
- カーネルへのパッチ `test/linux/patches/71io-dma.patch` (build.sh が当てる。既に当たっていれば何もしない):
  - ドライバの Kconfig と Makefile の entry (ドライバ本体 `test/linux/drivers/heliodor-dma.c` は build.sh が tree にコピーする)。
  - `IOMMU_DMA` を `RISCV && RISCV_IOMMU` でも有効にする。7.1 は ARM64、x86、s390 でしか有効にしておらず、無いと DMA API の既定の domain は identity になり、IOMMU は DDT を引くだけで変換しない。
  - dmatest の initcall を `late_initcall_sync` に移す。7.1 の link 順では APLIC が IMSIC より先に probe されて defer し、IOMMU と DMA エンジンもそれに続いて deferred probe (late initcall) で probe される。dmatest の late initcall はそれより先に走り、チャネルを見つけられない。
- ドライバ `heliodor,dma`: virt-dma を使う dmaengine の提供側で memcpy だけ。転送ごとにディスクリプタを 1 つ (dma_pool、64 バイト) 作り、チャネルごとに 1 つずつ走らせ、ワイヤの割込み (ソース 12、13) で完了させる。`copy_align` は 8 バイト。エラーは `tx_result` に読み、書きの失敗として返す。shutdown でチャネルごとの BYTES、CYCLES、XWAIT の合計を出す。
- DTB (`heliodor_71io*.dts`): IOMMU (`riscv,iommu`、`0x0301_0000`、ソース 14〜16、`#iommu-cells = <1>`) と DMA エンジン (`0x1001_0000` の S のページ、ソース 12 と 13、`#dma-cells = <1>`)。どちらも `dma-coherent`。エンジンのチャネル c の要求は device_id c を運ぶので、`iommus = <&iommu 0>, <&iommu 1>` とした (2 つの DC に同じ domain が付く)。
- ファームウェア: `-DAIA -DDMA_M_PAGE=0x10011000`。PMP の entry 0 (NAPOT 4 KiB、権限なし、ロックなし) で M のページを S から隠し、entry 1 で残りを許す。この 32 バイトの塊は元の allow-all の塊と同じ大きさにして、後ろのコードの位置を変えない (位置がずれて HSM の遅延ループが ROM の fetch 境界をまたいだ版では、N=2 の 2 つ目の hart の起動が約 1,000 万サイクル遅くなった)。DEVID と PASID はリセット値のまま。
- `/init` (`linux_init_dmatest.c`): カーネルのログ (syslog) を、両チャネルの summary が出るまで 2 ms おきに読む (`dmatest.wait=1` はスレッドがまだ走っていないと待たずに戻るので、N=1 では /init が先に走る)。riscv-iommu の probe (`using wire-signaled interrupts`)、`Adding to iommu group`、ドライバの `IOMMU DMA domain`、両チャネルの summary が tests > 0、0 failures、(0) のときだけ power off する。そうでなければ眠り続け、テストはサイクルの上限で落ちる。
- riscv-iommu の probe は WSI だけの capabilities で通った。RTL の修正は無い。ドライバは DDT を 3LVL にし (拡張形式の DC)、cq は 8192、fq は 4096 entry を取り、icvec は civ 0、fiv 1、pmiv 0 を読み返す。
- テスト (`tb/test_soc_linux_boot_71io.veryl`、`#[ignore]`、IO_SLOTS 4、DMA_EN、IOMMU_EN、`tb_platform_pkg::MAP_BOOT_AIA_IOMMU`):

| テスト | サイクル | dmatest (ch0 / ch1) | XWAIT / CYCLES (ch0、ch1) |
|---|---|---|---|
| `test_soc_71io_linux_boot` (W2 N=1) | 22,067,321 | 16 tests 0 failures / 16 tests 0 failures | 4,444 / 9,337、4,641 / 9,721 |
| `test_soc_71io_smp_linux_boot_2hart` (W2 N=2) | 29,872,158 | 同上 | 4,698 / 9,770、4,481 / 9,434 |
| `test_w4_71io_linux_boot` (W4 N=1) | 19,448,944 | 同上 | 4,929 / 10,857、5,129 / 11,312 |
| `test_w4_71io_smp_linux_boot_2hart` (W4 N=2) | 36,331,369 | 同上 | 4,733 / 9,775、4,573 / 9,340 |

  - 各チャネル 16 回の copy (最大 2 KiB、strict なので unmap ごとに IOTINVAL.VMA と IOFENCE.C)。チャネルが busy だったサイクルの約半分が変換待ち (XWAIT) で、DMA の要求が IOMMU の walk を通ったことを示す。
- 繰延: IOMMU の HPM は Linux 7.1 に perf のドライバが無いので boot では読んでいない。dmatest の負荷は小さく、性能の比較は手順 5 で bare-metal の負荷で行う。`build.sh` の 71 と 71a は今の toolchain では /init の `-march=rv64imac_zicsr -mabi=lp64d` が通らない (71io は `rv64imafdc_zicsr`)。

##### 性能 (手順 5、2026-12-07)

測定: `test/iommu/iommu_bw.c` (`make -C test/iommu`) と `tb/test_iommu.veryl` の `test_iommu_bw` (`#[ignore]`、PMA は DRAM 32 MiB の `tb_platform_pkg::MAP_AIA_IOMMU_32M`)。hart 0 が表を組み、DMA のチャネル 0 を 1 本だけ走らせる。各ケースの前に IOTLB、DDTC、PDTC、walk の cache を全て無効化する。`test_iommu_bw_none` は同じ Bare のケースを IOMMU の無い SoC で回す (`-DNO_IOMMU` の `iommu_bw_bare.hex`)。

- モード: N (IOMMU なし)、B (Bare)、1 (1 段、Sv39、4 KiB page)、2 (1 段、2 MiB page)、3 (2 段、Sv39 と Sv39x4 のどちらも 4 KiB)、4 (2 段、どちらも 2 MiB)。変換ありの IOVA は SPA − 0x4000_0000 (2 段では GPA = IOVA)。
- ケース: S は 256 KiB の順の copy (MAXOUT 4、読み 64 page と書き 64 page で IOTLB の 16 entry を超える)、R は 4 MiB の窓への 512 回の line のランダムな読み (MAXOUT 4)、L は同じ窓への 256 回 (MAXOUT 1、遅延)。
- 数えるもの: DMA の BYTES、CYCLES、遅延 (LATSUM / REQS、LATMAX)、XWAIT と、IOMMU の HPM (IOTLB ミス、DDT walk、1 段目の walk、G 段の walk)。内訳のために仕様の custom の範囲に cycle を数える事象を 3 つ足した: 16384 (translator が page table を読んでいる)、16385 (DDT か PDT を読んでいる)、16386 (要求が他の要求の変換の後ろで待っている)。ID のフィルタは効かない。

改善前の内訳 (B/cy は BYTES / CYCLES):

| ケース | B/cy | 遅延 平均/最大 | XWAIT / CYCLES | IOTLB ミス | 1 段目 walk | G 段 walk | page table を読む cycle | 後ろで待つ cycle |
|---|---|---|---|---|---|---|---|---|
| NS | 4.52 | 53.5 / 70 | - | - | - | - | - | - |
| BS | 4.20 | 57.9 / 63 | 0 % | 0 | 0 | 0 | 0 | 3 |
| 1S | 3.22 | 75.0 / 224 | 41 % | 129 | 129 | 0 | 8,174 | 8,604 |
| 1R | 0.76 | 125.5 / 142 | 96 % | 512 | 512 | 0 | 37,660 | 42,128 |
| 1L | 0.63 | 97.8 / 115 | 53 % | 257 | 257 | 0 | 11,763 | 0 |
| 2S | 3.35 | 72.5 / 171 | 39 % | 129 | 129 | 0 | 5,114 | 6,067 |
| 2R | 1.05 | 101.9 / 106 | 95 % | 512 | 512 | 0 | 26,062 | 30,071 |
| 3S | 2.32 | 99.9 / 707 | 57 % | 129 | 129 | 516 | 39,062 | 34,495 |
| 3R | 0.19 | 369.3 / 374 | 99 % | 512 | 512 | 2,048 | 160,720 | 166,752 |
| 3L | 0.18 | 344.0 / 344 | 86 % | 257 | 257 | 1,028 | 74,016 | 0 |
| 4R | 0.47 | 175.7 / 180 | 98 % | 512 | 512 | 1,536 | 62,416 | 67,812 |

- DDT walk は各ケース 1 回 (最初の要求) で、DDTC と PDTC のミスは無視できる。
- ランダム (R、L): XWAIT の 87〜96 % が page table の読み。1 回の walk は 1 段で 3 回、2 段で 15 回の読み (3R で 1 ミス 314 cycle)。MAXOUT 4 の R では、後ろの要求がその walk を待つ cycle が全体の 95 % を超える。
- 順 (S): 1S の XWAIT 33,417 cycle のうち page table の読みは 8,174 (24 %) で、残りはヒットした burst ごとに translator が DC、PC、TLB の 3 状態を回る時間 (8,193 burst × 3 cycle)。2 MiB の page (2S) でも IOTLB の entry が 4 KiB なので 4 KiB ごとにミスした。
- 判断: 表引きが支配的なので【決定】の順に page walk cache、G 段の TLB、大きいページの IOTLB entry を入れた。順では次にヒットの経路が支配的だったので、ヒットを 1 cycle で通す経路を入れ、残ったミスに順の先読みを入れた。

入れたもの (全て既定で有効、構成定数はモジュールの param):

1. page walk cache (`PWC_N` = 8): 両方の段の non-leaf の PTE を持つ fully associative の表。entry は {段、2 段の下の 1 段目か、GSCID、PSCID、level 1 か 2、VPN の上位 20 ビット、次の表の PPN 44 ビット} で 104 ビット。1 段目の entry は PTE に書かれた次の表の番地 (G 段の下では GPA) を持つので G 段に依存しない。walk は最も深いヒットから始まり、多くは leaf だけを読む。IOTINVAL.VMA は GSCID、PSCID と、AV のときは番地を覆う entry (level 1 と 2 の両方) を消す (仕様は leaf だけを求めるが、表を外す Linux の無効化でも正しくなる側に倒した)。IOTINVAL.GVMA は GSCID の G 段の entry と、その GSCID の下の 1 段目の entry を消す。
2. G 段の TLB (`GTLB_N` = 8): G 段の leaf の変換を page の大きさごと持つ。entry は {GSCID、GPA の page 29 ビット、大きさ、SPA の page 28 ビット、R、W} で 78 ビット。1 段目の PTE と PDT の番地、最後の GPA の変換に使う。許可の無いヒットは walk をやり直してその entry を上書きする。IOTINVAL.GVMA で消す。HPM の事象 8 は G 段の TLB に外れて表を引くときだけ数える (`test_iommu_ops` の 2 段の G 段 walk の数は 10 から 3 になった)。
3. 大きいページの IOTLB entry: entry に大きさ (2 ビット) を足し、2 つの段の leaf の小さい方の大きさで持つ。MSI の page table を持つ device context では 4 KiB に限る (大きな entry が MSI の GPA を覆わないように)。IOTINVAL.VMA の番地は entry の大きさで比べる。4 KiB に割った entry だと、2 MiB の page の中の別の番地への IOTINVAL.VMA がその entry を残してしまうので、これは正しさの修正でもある。
4. ヒットを 1 cycle で通す経路: T_START で DDTC、PDTC、IOTLB を続けて引き、全てヒットすれば次の cycle に出す (以前は DC、PC、TLB の 3 状態)。前の要求を出す cycle に次の要求を受け付ける。Bare は受け付けた次の cycle に出す。
5. 順の変換の先読み: 1 段だけの context で、page の最初の line へのミス、または先読みした entry への最初のヒットのとき、同じ level 0 の表にある次の page の leaf PTE を読んで IOTLB に入れる (entry に先読みの印 1 ビット、状態は番地 64、VPN 28、PSCID 20 ビット)。translator はその間も他の要求を通す。読みの間にコマンドが効いたら結果を捨てる。全てのミスで先読みする版は、ランダムで先読みが walk の読みを待たせ、1R が 1.32 から 0.92 B/cy に落ちたので、page の最初の line に限った。

帯域 (B/cy) の推移:

| ケース | 改善前 | + PWC | + G 段 TLB、大きい page | + 1 cycle のヒット | + Bare の短縮、先読み |
|---|---|---|---|---|---|
| NS / NR / NL | 4.52 / 5.64 / 1.42 | | | | |
| BS | 4.20 | 4.20 | 4.20 | 4.20 | 4.38 |
| BR | 5.40 | 5.40 | 5.40 | 5.40 | 5.52 |
| BL | 1.36 | 1.36 | 1.36 | 1.36 | 1.39 |
| 1S | 3.22 | 3.39 | 3.39 | 3.84 | 4.01 |
| 1R | 0.76 | 1.32 | 1.32 | 1.32 | 1.31 |
| 1L | 0.63 | 0.85 | 0.85 | 0.85 | 0.85 |
| 2S | 3.35 | 3.42 | 3.58 | 4.09 | 4.09 |
| 2R | 1.05 | 1.33 | 5.00 | 5.31 | 5.31 |
| 2L | 0.82 | 0.98 | 1.27 | 1.35 | 1.35 |
| 3S | 2.32 | 3.27 | 3.32 | 3.75 | 3.75 |
| 3R | 0.19 | 0.87 | 0.99 | 0.99 | 0.99 |
| 3L | 0.18 | 0.69 | 0.77 | 0.77 | 0.77 |
| 4S | 2.98 | 3.28 | 3.58 | 4.08 | 4.08 |
| 4R | 0.47 | 0.87 | 4.96 | 5.26 | 5.26 |
| 4L | 0.42 | 0.70 | 1.26 | 1.34 | 1.34 |

改善後の内訳:

| ケース | B/cy | 遅延 平均/最大 | XWAIT / CYCLES | IOTLB ミス | 1 段目 walk | G 段 walk | page table を読む cycle | 後ろで待つ cycle |
|---|---|---|---|---|---|---|---|---|
| 1S | 4.01 | 60.5 / 179 | 1 % | 22 | 22 | 0 | 809 | 649 |
| 1R | 1.31 | 90.8 / 130 | 96 % | 512 | 512 | 0 | 20,906 | 23,891 |
| 1L | 0.85 | 71.9 / 89 | 37 % | 257 | 257 | 0 | 5,643 | 0 |
| 2S | 4.09 | 59.5 / 122 | 0 % | 3 | 3 | 0 | 59 | 18 |
| 2R | 5.31 | 44.3 / 82 | 2 % | 3 | 3 | 0 | 68 | 41 |
| 3S | 3.75 | 64.1 / 267 | 9 % | 129 | 129 | 164 | 5,324 | 4,579 |
| 3R | 0.99 | 105.9 / 180 | 97 % | 512 | 512 | 636 | 27,731 | 31,629 |
| 3L | 0.77 | 79.5 / 141 | 43 % | 257 | 257 | 325 | 7,161 | 0 |
| 4S | 4.08 | 59.5 / 137 | 0 % | 3 | 3 | 3 | 106 | 32 |
| 4R | 5.26 | 44.3 / 95 | 3 % | 3 | 3 | 3 | 115 | 68 |

(「後ろで待つ cycle」は改善前は translator が idle でない間、改善後は受け付けられない間に入力に要求がある cycle。)

残り:

- 2 MiB の page (2、4) は Bare とほぼ同じ (順 7 %、ランダム 4 % 以内)。順の差は、変換ありの burst が Bare より 1 cycle 長く translator に居ること (受け付けた cycle に引く形にすればなくなるが、入力から 3 つの表を続けて引く経路になるので入れていない)。
- 4 KiB の順 (1S) は Bare より 8 % 遅い。2 段 (3S) は先読みが 1 段だけの context に限られるので 14 % 遅い。
- 4 KiB のランダムで全ての要求がミスする場合 (1R、3R) は Bare の 1/4 ほど。1 回の walk は 1 段で leaf の 1 回 (約 41 cycle)、2 段で 2 回ほどの読みになったが、1 つのウォーカーが順に処理するので、後ろの要求が待つ時間が全体の 95 % を占める。これを縮めるのは【決定】の複数のウォーカー (と、ミス中のヒット) で、メモリ engine を複数の読みが飛ぶ形にし、ウォーカーごとの状態と表の参照口を持つ大きな変更になる。今回は入れない。
  【決定】(2026-12-07、ユーザ) 複数のウォーカーとミス中のヒットは繰り延べる。全ての要求がミスする 4 KiB のランダムは最悪の場合で、Linux の dmatest の変換待ちは 1 割強まで下がった。実際の負荷で問題になったときに入れる。手順 6 へ進む。
  MAXOUT 1 の遅延 (1L) は leaf を 1 回読む分 (Bare の 43 に対して 72 cycle) で、ウォーカーを増やしても縮まない。
- 2 段の先読み、AW の後の 1〜2 cycle の隙間、hart の負荷の下での W channel の取り合いは見ていない。

Linux (`test_soc_71io_linux_boot`、W2 N=1): 22,068,705 cycles (前は 22,067,321)、dmatest は両チャネル 16 tests 0 failures。XWAIT / CYCLES は ch0 1,131 / 8,980、ch1 1,247 / 10,003 (前は 4,444 / 9,337 と 4,641 / 9,721) で、busy の約半分から 1 割強になった。

テスト: `test_iommu_ops` に段 15 を足した (iommu.c の見出し)。1 段目の level 1 の PTE が cache に残って後のミスに使われ、IOTINVAL.VMA (PSCID の指定、または下の番地の指定) で消えること、G 段の level 1 の PTE と G 段の TLB が IOTINVAL.GVMA で消えること、2 MiB の page の中の別の 4 KiB への IOTINVAL.VMA がその page の IOTLB entry を消すこと、ミスが次の page の変換を先読みし、その page への IOTINVAL.VMA で消えること。2 段の G 段 walk の数の期待値は 10 から 3 にした。

#### 手順

1. I/O 経路: mem_ctrl の I/O スロットと AXI スレーブ。tb 側の AXI マスタのモデル (Veryl のテストベンチ) から、hart の書き込みと読みに混ぜて DMA の読み書きを当てるテストを作る。IO_SLOTS = 0 の構成でサイクル数が変わらないこと、N=4 boot を確かめる。
2. DMA エンジン: ベアメタルのテストで各操作の値を確かめ、帯域と遅延を数える。hart が同じ line を書きながら DMA が読む、DMA が書いた line を hart が flag で待って読む、の 2 つのコヒーレンスの試験を N=2、N=4 で回す。
3. IOMMU の機能: レジスタ、DDT と PDT、2 段の表引き、IOTLB、キュー、MSI 変換、HPM。ベアメタルのテストのファームウェアが表を組む (Bare、1 段、2 段、fault、無効化の各場合)。
4. Linux: ドライバ、IOMMU 付きの 7.1 AIA イメージ、dmatest。N=1、N=2 (W2、W4)。
5. 性能: DMA エンジンの負荷で Bare と変換ありを比べ、遅延の内訳を見てから、page walk cache、ミス中のヒット、複数のウォーカーなどを足すかを決める (§6 の方針)。
   【決定】(2026-12-06、ユーザ) 見るのは HPM (IOTLB ミス、段ごとの walk) と DMA エンジンの変換待ちのサイクル。表引きが支配的なら page walk cache、G 段の TLB、大きいページの IOTLB entry を先に入れる。ミス中の待ちが支配的ならミス中のヒットと複数のウォーカー。順アクセスでミスが残るなら変換の先読み。ATS とデバイス側の ATC は SoC 内の DMA には見合わないので入れない。IOTLB は burst ごとに 1 回引く (AXI の burst は 4 KiB をまたがない) のを最初の実装から行う。
6. 既定を on にし、基準を取り直す。

各手順で、既定の構成 (I/O 経路なし) の default、lockstep、N=2 の値が変わらないことを確かめる。mem_ctrl を変える手順 1 と既定を切り替える手順 6 では N=4 boot も回す。I/O 経路を on にした構成では、DMA の負荷をかけたまま N=4 の litmus と boot が通ることを確かめる。

#### 手順 6 の設計と結果 (2026-12-07)

- 既定の切り替え: `heliodor_soc_smp` の `IO_SLOTS` (`soc_pkg::IO_SLOTS` = 4)、`IO_SLV`、`DMA_EN`、`IOMMU_EN` を on にした。IOMMU は Bare でリセットされるので、IOMMU を知らないソフトウェアの DMA はそのまま通る。`boot_soc_harness` も同じ既定にした。外部のスレーブポートの入力は既定値 0 (idle) のまま。
- DRAM ポートの AXI ID の幅は I/O スロットの分だけ広がる。SoC を直接置く harness (`arch_soc_harness`、`spec_soc_harness`、`gdb_soc_harness`) は ID の幅を slot の数から自分で計算していたので、`soc_pkg::IO_SLOTS` を足した。hart の slot の番号は変わらない (I/O スロットは SBA の後ろ)。
- PMA: 既存のテストの表は変えていない。DMA エンジンと IOMMU のページが表に無ければ hart からは穴に見えるだけで、I/O 経路の復号 (DRAM と IMSIC) は表の DRAM を使うので影響しない。PLIC 構成でも DMA と IOMMU の割込み (ソース 12〜16) は PLIC のソースに OR され、使わなければ何も起きない。
- 構成を固定したテスト: `test_io_slv` は I/O スレーブ単体のテストなので `DMA_EN`、`IOMMU_EN` を 0 に固定した (DMA と IOMMU を前に置いた形は `test_dma`、`test_iommu` が見る)。`test_dma` の harness は外部ポートを使わない場合 `IO_SLV` 0 のまま (従来どおり)。
- `boot_soc_harness` の `IO_SLV` は、従来「ポートを作る」と「スクリプトのマスタで駆動する」を兼ねていた。前者を SoC の `IO_SLV`、後者を新しい `IO_SCRIPT` に分け、さらに `IO_LOAD` (下の負荷) を足した。合格には、どちらかのマスタを使うときだけその完了を要る。
- 既存のゲートの値: default の `veryl test` は 892 / 0 で、切り替え前 (HEAD `8cb83527`) と全 892 テストの出力のうちサイクル数、instret、trace の hash を含む行 (836 テストが出す) が全て一致した。期待値を変えたテストは無い。I/O 経路は idle なら hart の動きに関わらない (書き込みのローテーションの席は I/O の書き込みが待っているときだけ数え、mem_ctrl の受け付けの優先順位は hart の後ろ、hart の slot の ARID も変わらない)。長いゲート (boot、lockstep) も同じ理由で一致するはずで、基準の取り直しとして回す。
- Verilator: `veryl build` の後、1 hart (`tb_soc_linux_boot`) と 4 hart (`tb_litmus_4hart`) の wrapper が `--lint-only` でエラーなく elaborate した (wrapper は harness の port を変えないので修正は不要)。
- DMA の負荷 (`tb/io_load_master.veryl`、新規): 書き込み領域 (64 KiB) を full line の書き込みで埋めた後、hart 0 が終わるまで AR と AW の各チャネルが半分のサイクルで発行し、それぞれ最大 4 本を飛ばす。バーストは INCR (1〜16 beat、4 KiB で切る) と WRAP (2、4、8、16 beat)、AxSIZE 3、ID はランダム。読みの宛先は書き込み領域 (1/4、検査する)、ソフトウェアが共有する小さな窓 (1/4)、ソフトウェアのメモリ全体 (1/2)。書きは書き込み領域だけで、データと strobe はランダム。W beat を送るときにシャドウへ反映し (io_axi_slv は同じ line の書きを AW 順に適用する)、書き込み領域の読みは、その line に飛んでいる書きが無いときだけ出し、書きはその line に飛んでいる検査付きの読みが無いときだけ出すので、読みはシャドウと一致しなければならない。hart 0 の終了後、全ての応答を待ってから書き込み領域を全て読み戻して照合する。応答は全て OKAY、ID と RLAST も検査する。
- 領域: litmus は `litmus.ld` の範囲 (`0x8000_0000`〜`0x8000_7fff`) の外の `0x8020_0000` に書き込み領域、窓は `.result`〜`.vars` (`0x8000_4000`、16 KiB) と DRAM の下半分 (2 MiB)。5.15 N=4 boot は DTB のメモリノードが `0x8000_0000`〜`0x81ff_dfff`、その上 8 KiB はファームウェアが使うので、DRAM を 64 MiB にした PMA 表 `MAP_BOOT_64M` (DRAM モデルも 64 MiB) の上半分 `0x8200_0000` に書き込み領域を置いた。窓はカーネルのデータと bss (`0x8080_0000`、4 MiB、`hart_lottery` を含む) と下の 32 MiB 全体。64 MiB の DRAM の配列 (32 ビット × 16M) のため `Veryl.toml` の `evaluate_size_limit` を 16M にした。
- 新しいゲート (`#[ignore]`): `test_litmus_4hart_ioload` と `test_soc_smp_linux_boot_4hart_ioload`。
- 結果: `test_litmus_4hart_ioload` は合格、4,419,879 サイクル (負荷なしは 4,340,781、+1.8 %)。マスタは 180,307 本の読み、295,601 本の書きを出し、書き込み領域の読み 362,312 beat を照合して不一致なし。
- 長いゲート (`52161854`、全て合格、`fell_back` 0): 既定の構成で I/O 経路が idle なゲートは全て切り替え前と一致した (lockstep 10,244,837 で hash 60e504ab77211f61、N=1 10,244,783、N=2 13,793,079 で hash 780611303bce6149、N=4 18,883,732、W4 N=4 16,862,517、litmus 4,340,781、W4 litmus 4,299,521、hvlinux 14,186,311、hvlinux_aia 14,821,653、71a N=2 26,537,727)。71io は W2 N=1 22,068,705 (手順 5 と同じ)、W2 N=2 29,656,064 (手順 4 の 29,872,158 から −0.7 %)、W4 N=1 19,444,965 (19,448,944)、W4 N=2 35,935,283 (36,331,369 から −1.1 %)。`test_soc_smp_linux_boot_4hart_ioload` は 20,691,749 サイクル (負荷なしの N=4 から +9.6 %)。マスタは 822,846 本の読み、1,380,010 本の書きを出し、1,622,877 beat を照合して不一致なし。
- 途中で見つけた tb の誤り: 最初の版は、同じサイクルに生成した検査付きの読みと、その line への書きを互いに見逃していた (それぞれ既に飛んでいるものとしか比べていなかった)。2.83M サイクルで読みが新しい書きのデータを返し、不一致になった (RTL の動作は AXI として正しい)。同じサイクルの読みの候補とも比べるようにして直した。検査が実際に効くことの確認にもなった。

## 7. M3 RAS (概要)

- 保護の方式: L1I、ITLB、DTLB、STLB、BTB はパリティ (誤りなら無効化して取り直す)。L1D のタグは複製が 6 つあるのでパリティ。L1D のデータと L2 (タグ、データ、ディレクトリ) は SECDED。訂正は普段の読みの経路に入れず、誤りを見つけたときだけ再実行する。
- 毒: 訂正できない dirty なデータに毒を付け、使った命令だけを precise な例外にする。dcache、L2、MSHR、LSU、DMA の経路に伝える。
- RERI: hart、L2、メモリ制御にエラー記録のバンクを置き、訂正できた誤りは APLIC、訂正できない誤りは RNMI で知らせる。誤りの注入レジスタを持つ。
- Smrnmi (`mnscratch`、`mnepc`、`mncause`、`mnstatus`、`mnret`) と Smdbltrp/Ssdbltrp。
- 面積の見積もり (未測定): コアの SRAM が 1 割弱増え、L2 のデータが 12.5 % 増える。SRAM の幅が変わるので、合成と配置の作業と時期を合わせる。

上の概要は §7.1 の決定で改めた (保護は SRAM だけ、L2 のデータはパリティ、毒はコアの中だけ)。

### 7.1 M3 の設計 (2026-12-08)

#### 現状の調査

- L2 は DRAM へ write-through で、L2 のデータは常に clean (`l2cache.veryl` の冒頭)。唯一の写しになりうるのは L1D のデータ、dcache の書き戻しバッファ、SB、mem_ctrl の write buffer、I/O スレーブの書きデータで、後の 4 つはフロップ。
- SRAM (`sram_1r1w`、`sram_1r1w_wm`) は L1D のデータ (64 ビットの sub-bank、バイトの書き込み許可)、L1I のデータ (256 ビット、64 ビット単位の許可)、STLB (102 ビット)、L2 の tag と directory (`{own, shr, tag}`)、L2 のデータ (512 ビット、バイトの許可)、BTB と TAGE。L1D と L1I の tag、TLB、MSHR、SB、PRF、VRF はフロップ。
- NMI の入力は無い。Ssdbltrp (menvcfg.DTE、mstatus.SDT、cause 16) は実装済み、Smdbltrp (MDT) と Smrnmi は無い。`XretKind` に空きが 1 つ、`RetryReason` に空きが 2 つある。
- バスエラーの sticky ビット (`o_axi_err`、`o_mmio_err`) は SoC の端子に出ているだけで、割込みにつながっていない。
- spike (`b86c9bba`) は Smrnmi (CSR と MNRET) と Smdbltrp を持つが、RNMI の発生源は持たない。RERI は無い。Linux 7.1 に RISC-V の RAS ドライバ (RERI、SSE、APEI) は無く、誤りの処理は M-mode のファームウェアに置く。

#### 決定 (2026-12-08、ユーザ)

- 保護するのは正しさに関わる SRAM だけ: L1D のデータ、L1I のデータ、STLB、L2 の tag と directory、L2 のデータ。BTB と TAGE (壊れても予測を外すだけ) とフロップの配列 (tag の複製、TLB、SB、PRF など) は保護しない。一般的なコアも保護は SRAM のマクロに置く。
- 符号: L1D のデータと L2 の tag と directory は SECDED (64 ビットあたり 8 ビット)。L2 のデータ、L1I のデータ、STLB はパリティ (64 ビットあたり 1 ビット、STLB は行あたり 1 ビット) で、誤りなら無効にして読み直す。L2 のデータの増分は 12.5 % でなく約 1.6 %。
- 毒はコアの中だけ: 訂正できない dirty な L1D のデータは line に毒の印を付け、それを読んだ load は precise な例外 (cause 19、hardware error) になる。毒の line が書き戻しや snoop でコアの外へ出るときは封じ込められないので、RERI に記録して RNMI を上げる。L2、mem_ctrl、DMA、AXI に毒のビットは足さない。

#### 構成定数

| 定数 | 既定 (開発中 → 完了時) | 意味 |
|---|---|---|
| `RNMI_EN` | 0 → 1 | Smrnmi と Smdbltrp、RNMI の入力 |
| `RERI_EN` | 0 → 1 | SoC のエラー記録のバンク |
| `ECC_EN` | 0 → 合成と合わせて決める | 上の SRAM の検査ビット |

ゲートの扱い: golden lockstep の旧コアは Smrnmi を持たないので、lockstep と 5.15 のゲートは AIA と同じく `RNMI_EN` 0 に固定する見込み (手順 1 で確かめる)。`ECC_EN` は誤りが無ければ動きを変えない (検査は並行して行い、誤りのときだけ再実行する) ので、サイクル数は変わらないはず。SRAM の幅が変わるので、`ECC_EN` を既定にする時期は §1 の決定どおり合成と配置の作業と合わせる。

#### 手順

1. **Smrnmi と Smdbltrp。** CSR `mnscratch`、`mnepc`、`mncause`、`mnstatus` (0x740〜0x744)、MNRET (`XretKind` の空き)、mstatus.MDT。コアに RNMI の入力と、SoC の定数で RNMI の割込みと例外の vector を足す。Smdbltrp の二重 trap は RNMI へ入る。cosim は spike の ISA 文字列に `smrnmi_smdbltrp` を足し、RNMI への入りは shim が spike へ注入する。ファームウェアは起動時に NMIE を立て、RNMI の処理 (記録して止まる) を持つ。
2. **RERI。** SoC に RERI 1.0 のエラー記録のバンクを MMIO で置く: hart ごとに 1 つ (コアの SRAM と毒)、メモリ系に 1 つ (L2、mem_ctrl のバスエラー、I/O)。訂正できた誤りは APLIC の新しいソース (17)、訂正できない誤りは RNMI で知らせる。誤りの注入は RERI の `control_i.eid`。既存の sticky のバスエラーもこのバンクへ記録する (端子はそのまま)。
3. **パリティの SRAM (clean なもの)。** L1I のデータ: 誤りなら MISS を返し、line を無効にして取り直す (既存の MISS の経路)。STLB: 誤りなら miss として walk し直し、行を無効にする。L2 のデータ: 誤りなら mem_ctrl が DRAM から読み直す (line の directory は保つ)。いずれも RERI に訂正済み (CE) として記録する。
4. **L2 の tag と directory の SECDED。** 検査は x 段で並行に行い、誤りなら mem_ctrl の「完了できない操作は何も変えずに出し直す」規則で再実行し、その間に訂正した語を書き戻す。訂正できなければ RNMI (directory を失うと一貫性を保証できない)。
5. **L1D のデータの SECDED と毒。** 検査は V 段で並行に行う。訂正できる誤りは新しい `RetryReason` (ECC) で load を返し、訂正した語を書き戻してから再発行する。64 ビットに満たない store は SB のドレインで読み、合わせ、検査ビットを作って書く (read-modify-write)。訂正できない誤りは line に毒を付け、load は cause 19、書き戻しと snoop は RNMI。
6. **既定と検証。** `RNMI_EN`、`RERI_EN` を on にし、基準とドキュメントを取り直す。`ECC_EN` は合成と配置の結果を見て決める。

#### 検証

- 誤りの注入: 実際の配列のビットを反転させる仕組みが要る。M-mode の custom CSR (0x7C0 台) で「次に書く語の指定したビットを反転する」を配列ごとに指定し、C のテスト (test/ras) が各配列の訂正、再読み込み、毒、RNMI を確かめる。RERI の `eid` は記録の経路の試験に使う。
- 長いゲート: 手順 3〜5 はメモリ系の作り変えが続くので、N=4 boot は手順 5 の後に 1 回だけ回す (2026-12-08、ユーザ)。手順ごとのゲートは既定の試験、lockstep、hvlinux_aia、N=2 で、別々の worktree で並行に回す。N=1 (`test_soc_linux_boot`) は lockstep と同じ 5.15 N=1 の image なので節目だけに回す。`ECC_EN` を on にした構成でも全ゲートを回し、サイクル数が変わらないことを確かめる。

#### 手順 1 の設計と結果 (2026-12-08)

構成と端子:

- `soc_pkg::RNMI_EN` (0) を `heliodor_soc_smp` の `RNMI_EN` の既定にし、コアの `RNMI_EN` へ渡す。RNMI の vector は SoC の引数 `RNMI_IRQ_VEC`、`RNMI_EXC_VEC` で、既定はリセット PC に `soc_pkg::RNMI_IRQ_OFF` (0x3f00)、`RNMI_EXC_OFF` (0x3f80) を足した番地 (ブートの ROM の終わり、ベアメタルでは DRAM の先頭のページ)。コアには `i_rnmi_irq_pc`、`i_rnmi_exc_pc` (静的) として入る。
- SoC の入力 `i_rnmi` (hart ごと、level) をそのまま各コアの `i_rnmi` に入れる (手順 2 の RERI はここに OR する)。SoC の出力 `o_crit_err` (hart ごと) は Smdbltrp の critical-error の状態。

コア (`RNMI_EN` が 0 なら定数で畳まれ、回路は変わらない):

- CSR (`csr.veryl`): `mnscratch`、`mnepc` (bit 0 は 0)、`mncause`、`mnstatus` (NMIE、MNPV、MNPP。Zicfilp が無いので MNPELP は無い)。NMIE はリセットで 0、書き込みで立てられるが落とせない。MNPP の予約値 2 は U になる。`mncause` は RNMI に入るときだけ書かれ、ソフトウェアの書き込みは無視する (spike は定数の CSR で、書き込みは無視される)。存在の判定は `csr_pkg::csr_rnmi` と `DecCsr.rnmi`。
- mstatus.MDT (bit 42): リセットで 1。MDT を 1 にする書き込みは MIE を 0 にする (結果の MDT が 1 なら MIE を落とす。sstatus の書き込みも同じ `legal_mstatus` を通る。spike と同じ)。RNMI 以外の M への trap で 1、MRET と M での SRET で 0、MNRET は M 以外へ戻るときに 0 (MPRV も 0、U か V = 1 へ戻るなら SDT も、VU へなら vsstatus.SDT も 0)。
- NMIE が 0 の間は割込みを一切受けず (`o_irq_pending`)、MPRV も効かない (`o_data_priv`)。RNMI は NMIE が 1 で `i_rnmi` が立っているときの最優先の割込みとして既存の割込みの経路 (`IrqReq.nmi`、commit の受け付け) を通る。cause は割込みで番号 0 (`mncause` = 1 << 63)。
- `trap_unit`: RNMI、または MDT が 1 で NMIE が 1 のときの M への trap (unexpected trap) は RNMI の handler (`RNMI_IRQ_VEC`) へ入る (`CsrTrap.nmi`)。csr は `mnepc`、`mncause` (unexpected trap なら mcause に書くはずの値)、`mnstatus` (MNPP、MNPV、NMIE = 0) だけを書き、M、V = 0 にする。mstatus、mepc、mcause、mtval は変えない。NMIE が 0 で MDT が 0 の M への trap は普段の M の trap と同じ CSR の更新で `RNMI_EXC_VEC` へ入る (MDT は 1 になる)。
- critical error: NMIE が 0 で MDT が 1 の M への例外は、commit が trap にせず head に留める (`trap_unit.o_crit`、`commit.o_crit`)。何も retire せず、割込みも受けない (NMIE が 0)。Debug Mode の停止要求だけは受ける。記録 (retire record) も出ない。この条件は head の例外だけから計算し、`i_trap_fire` を経由する組合せのループを作らない。icount の breakpoint が critical error になる場合は扱わない (MDT が 1 の M で icount を使う場合だけ)。
- MNRET (0x70200073) は decoder で xRET として decode し (`XretKind::MNRET`、空いていた 4 つめ)、M 以外と `RNMI_EN` が 0 のときは illegal instruction (cause 2、tval は命令。従来の未定義の SYSTEM の扱いと同じ)。commit の xRET の飛び先は `mnepc`。
- 観測: `IrqEvent` に `nmi` を足した (valid の次、幅 136)。`rvfi_tracer` の hash は {nmi, cause} を吸うので、nmi が 0 なら従来と同じ値。

spike の cosim:

- `spike_cosim` と `spike_cosim_smp` の引数 `RNMI` が 0 でなければ、ISA 文字列に `_smrnmi_smdbltrp` を足し、vector をリセット PC と `platform::RNMI_IRQ_OFF`、`RNMI_EXC_OFF` から作る。
- spike (`b86c9bba`) は RNMI の発生源を持たず、`mncause` は定数、`mnstatus` は NMIE を落とせない。shim は hart ごとにこの 2 つを自前の CSR (`hc_mncause_t`、`hc_mnstatus_t`、ソフトウェアから見た動作は spike と同じで、shim だけが値を入れられる) に差し替える。
- DUT が RNMI を受けたとき (`IrqEvent.nmi`): `hc_rnmi` が spike の pc を `mnepc` に、1 << 63 を `mncause` に、今の特権と V を MNPP、MNPV に書き、NMIE を落として M、V = 0、`RNMI_IRQ_VEC` へ移す。spike の pc が DUT の epc と違えば不一致。
- spike は NMIE が 0 の M への trap を RNMI の例外 vector 0 へ飛ばす (処理系定義で、spike は 0 を選んでいる)。shim はその step の後に pc を `RNMI_EXC_VEC` に直す。
- spike は unexpected trap (MDT が 1、NMIE が 1) を RNMI に入れず、普段の M の trap として扱う (「RNMI is not modeled」)。shim は step の前に mstatus、mepc、mcause、mtval、mtval2、mtinst、tcontrol を保存し、step が M の trap だったら spike が書いた mepc と mcause を `mnepc`、`mncause` に移してから保存した値を戻し、RNMI に入れる。trap の記録の比較 (cause、tval、tval2、tinst) は spike の普段の値と行う。割込みが unexpected trap になる場合も同じ。
- critical error では spike の `take_trap` は何も書かずに Debug Mode に入り、trap として記録されない。DUT も記録を出さないので、比較はそこで止まる (失敗にはならない)。

ゲート:

- 既存のソフトウェアは Smrnmi を知らない。`RNMI_EN` が 1 だとリセットで NMIE が 0、MDT が 1 なので、割込みは入らず、最初の M への trap が critical error になる (riscv-tests の env は M の ecall で終わる)。golden lockstep の旧コアも Smrnmi を持たない (MDT が mstatus の読みに出る)。そこで `arch_soc_harness` と `boot_soc_harness` に `RNMI_EN` を足し、既定を 0 に固定した (SoC の既定が手順 6 で 1 になっても、この 2 つは 0 のまま)。lockstep、5.15 の boot、riscv-tests、directed の probe、ACT はこの 2 つを通るので、どれも 0 で走る。`gdb_soc_harness` と `spec_soc_harness` は SoC の既定に従う (手順 6 で決める)。
- `boot_soc_harness` に `RNMI_PA` (その番地への store の下位 N_HARTS ビットを RNMI の入力にする tb の doorbell) と `CRIT_EXP` (hart 0 が tohost = 1 の後に critical error に入ったら合格。それ以外で critical error に入った hart は失敗) を足した。

ファームウェア: `linux_boot_fw.S` に `-DRNMI` を足した。全 hart が最初に MDT を落として NMIE を立て、ROM の 0x3f00 と 0x3f80 に RNMI の handler と例外の handler を置く (x9、x11、x12 に記録し、x3 に 0xEC と 0xED を書いて止まる)。`.org` で置くので、`-DRNMI` のときだけ linker relaxation を止める。`-DRNMI` 無しの出力は、変更前の .S と同じ flag (無し、RVA23、71io の組) で byte 単位で一致した。`-DRNMI` の版は vector が 0x3f00、0x3f80 に来ることを確かめたが、Linux の boot はまだ回していない (手順 6 で回す)。

directed テスト (`test/ras/rnmi.S`、`tb/test_ras.veryl`、boot_soc_harness、`RNMI_EN` 1):
リセット値と CSR の WARL、MDT と MIE、NMIE が 0 の間の割込みの保留と NMIE を立てた後の受け付け、MNRET (S へは MDT を落とし M へは保つ)、doorbell からの RNMI を M、S、U、VS で (mncause、mnepc の範囲、MNPP と MNPV、MDT を変えないこと、元のモードへの復帰)、RNMI の handler の中の例外が RNMI の例外 vector へ入り MDT を立てること、NMIE が 0 の間 MPRV が効かないこと (S と U から隠したページを MPP = U、MPRV で読めて、NMIE を立てると access fault)、MDT が 1 の M の illegal instruction が RNMI に入ること (mncause 2、mnepc、mcause と MDT は変わらない)、最後に tohost = 1 の後で RNMI の handler の中で MDT を立てて例外を起こし critical error で止まること。

- `test_rnmi_w2`、`test_rnmi_w4` (既定の suite): 合格、6,559 / 6,265 サイクル。
- `test_cosim_spike_rnmi_w2`、`_w4` (`#[ignore]`、spike と lockstep): 合格。1,406 記録、割込み 7 (うち RNMI 6)、critical error の前の tohost の store で比較を終える。

仕様の解釈 (spike に合わせたもの):

- Smdbltrp の本文は「NMIE が 0 の M で起きた trap も unexpected trap」とし、NMIE が 0 なので critical error になる。spike は MDT が 1 のときだけ unexpected とし、MDT が 0 なら RNMI の例外 vector へ入れる。cosim を合わせるため spike に従った (directed テストの RNMI の handler の中の例外はこの動作を確かめている)。本文どおりにするなら、M で NMIE が 0 の trap を常に critical error にすればよく、RNMI の例外 vector は U や S から NMIE が 0 のまま来た場合だけに使われる。
- 本文は「MIE を 1 にできるのは MDT が既に 0 のときだけ」とする。spike (と DUT) は書き込みの結果の MDT が 1 なら MIE を 0 にするので、MDT を 0 にして MIE を 1 にする 1 回の書き込みでは MIE が 1 になる。
- `mncause` は書き込みを無視する (spike の定数の CSR と同じ)。

既存のゲートの値 (`RNMI_EN` 0): default の `veryl test` は 894 / 0 (新しい 2 本を除く 892 本は変更前の `bb7a11d3` と出力の全行が一致、`fell_back` 0)。`veryl check` は警告ゼロ。長いゲートも一致した: lockstep 10,244,837 (hash 60e504ab77211f61)、N=1 10,244,783、hvlinux_aia 14,821,653。

残したこと: `-DRNMI` のファームウェアで Linux を boot すること、`gdb_soc_harness` と `spec_soc_harness` の `RNMI_EN` (手順 6)、仕様の本文どおりの unexpected trap (上) を構成で選べるようにするかどうか。

#### 手順 2 の設計と結果 (2026-12-08)

参照は RERI 1.0.0 (`riscv-non-isa/riscv-ras-eri` の `reri_err_reporting.adoc`、`b1573c8c`、2026-11-01)。仕様の本文を取得して確かめた。

構成とメモリマップ:

- `soc_pkg::RERI_EN` (0) を `heliodor_soc_smp` の `RERI_EN` の既定にした。`boot_soc_harness` も同じ既定で SoC へ渡す。0 なら復号の窓も割込みのソースも RNMI への OR も無く、今の回路と同じになる。
- 窓は `soc_pkg::RERI_BASE` = `0x0304_0000` から 64 KiB (16 ページ)。バンク 1 つに 4 KiB のページを 1 つ当てる (仕様の注が勧める形で、加算器なしで復号できる)。ページ 0 がメモリ系のバンク、ページ 1 + h が hart h のバンク。実装していないページと予約の番地は 0 を読み、書き込みを無視する。IOMMU (`0x0301_0000`) の後ろで、QEMU virt でも使われていない範囲 (PCIe PIO と IOMMU の後、`0x0400_0000` の手前) にある。UART の復号 (`paddr[31:28] == 1`) とも重ならない。
- PMA の表は `tb_platform_pkg::MAP_RAS` (`MAP_AIA` に RERI の窓と `MAP_EXT` の外部 MMIO の窓を足したもの)。既存の表には載せないので、既存のテストからは穴のまま。
- 記録の数は定数 `RERI_HART_RECS` = 2 (0 が L1I と STLB、1 が L1D) と `RERI_MEM_RECS` = 3 (0 が L2、1 が DRAM のポート、2 が外部 MMIO のポートと I/O 経路)。後の手順の誤りの発生源ごとに記録を分け、別の部品の誤りが互いを上書きしないようにした。

`reri_bank` (`src/peripheral/reri_bank.veryl`):

- 見出し: `vendor_n_imp_id` は 0 (非商用)。`bank_info` は version 1、layout 0、`n_err_recs` が記録の数、`inst_id` がページの番号 (メモリ系 0、hart h が 1 + h)。`valid_summary` は sv = 1 と各記録の v。
- 記録は仕様の 6 つのレジスタを全て持つ。64 ビットのレジスタでバイトの strobe が効き、4 バイトのアクセスはその半分だけを読み書きする (仕様どおり、8 バイトのアクセスを 2 つの 4 バイトに分けても意味が変わらない)。
- `control_i`: else (リセット 1)、cece、ces、ueds、uecs (リセット 0) と eid を持つ。sinv と srdp は書いたときだけ働き、0 を読む。srdp を先に適用するので、両方を立てると rdip を立てて v を落とす。
- `status_i`: v と rdip 以外の定義済みのフィールドは全て書ける (注入の記録を組むため)。書き込みは v が 0 のときだけ受け付ける。`addr_info_i`、`info_i`、`suppl_info_i`、`timestamp_i` も同じく v が 0 のときだけ書ける。同じサイクルに hardware の報告が記録されれば、ソフトウェアの書き込みは捨てる (仕様の「hardware が先に書いたら受け付けない」)。
- 記録の規則は仕様の擬似コードそのまま: v が 1 なら、重い誤りが上書きして mo を落とし、同じ重さなら mo を立てて pri が高いときだけ上書きする。どちらでも rdip を落とし、クラスのビットは sticky。v が 0 なら新しく記録して rdip を立てる。上書きでは pri、c、tt、ait、iv、siv (0)、tsv (1)、scrub (0)、ec と `addr_info_i`、`info_i`、`timestamp_i` (mtime) を書く。
- CE の数え: cece が 1 なら CE ごとに cec を足し、溢れたら ceco を立てる。v が 0 でも数える。UED と UEC は cec と ceco を変えない。cece が 1 の CE はそれ自体では知らせず、ceco が 0 から 1 になるときに ces の信号を出す。else が 0 の記録は記録も数えも知らせもしない。
- 注入: eid に 0 でない値を書くと 1 サイクルに 1 ずつ減り、0 になったときに記録が無効なら v と rdip を立て、`status_i` に置いたクラスの信号を出す。既に有効なら何もしない (仕様の「v の 0 から 1 への遷移が信号を作る」)。数えている途中に eid を書き直すとその値から数え直し、0 を書くと止まる。
- 信号: 信号の要求は記録ごとに選択の値 (1 低、2 高、3 platform) ごとに 1 ビットに保持し、ソフトウェアが記録を片付ける (sinv で v を落とす、または `status_i` の書き込みが受け付けられる) まで保つ。バンクの出力はその OR のレベル。

信号の割り当て (仕様の符号化 0〜3 に対応させる):

| 選択の値 | 意味 (仕様) | heliodor |
|---|---|---|
| 0 | 知らせない | — |
| 1 | 低優先度の RAS 信号 | APLIC (PLIC) のソース 17 (`RERI_LO_SRC`)、全バンクの OR |
| 2 | 高優先度の RAS 信号 | `RNMI_EN` なら RNMI: hart h のバンクは hart h、メモリ系のバンクは hart 0。`RNMI_EN` が 0 ならソース 18 (`RERI_HI_SRC`) |
| 3 | platform 固有の RAS 信号 | ソース 18 (RNMI の有無によらない配線の割込み) |

RNMI は `i_rnmi` (SoC の入力) と OR して各コアの RNMI の入力に入る。レベルなので、RNMI の handler は MNRET の前に記録を片付ける (sinv) 必要がある。ソース 17 と 18 は他の装置 (UART 10、DMA 12〜13、IOMMU 14〜16) と重ならない。

接続した誤りの発生源 (メモリ系のバンク):

- 記録 1 (DRAM のポート): mem_ctrl に `o_ras_*` を足した (sticky の `o_axi_err` はそのまま)。R は 1 つの読み (ライン、または単発) の最初のエラーのビートだけを報告する (8 ビートのラインが全てエラーでも mo を立てない)。番地はそのビートの PA (ラインの読みはラインの先頭から順に来るので、最初のビートならラインの先頭)。B は write buffer の先頭の entry の最初の dword の PA。protocol の誤り (`o_axi_err[2]`) は番地なし。
- 記録 2 (外部 MMIO のポート): `mmio_axi` に `o_ras*` を足した (`o_err` はそのまま)。番地は転送の PA。
- 分類: 読みのエラーは、その読みを要求したアクセスを precise な access fault にするか (§4.8.2)、誰も待たない prefetch なので、UED (deferred) とした。書きのエラーは命令に結べず、データが失われるので UEC。ec は 22 (Protocol Error - illegal input/output)、protocol の誤りは 23 (illegal/unexpected state、UEC)。tt は読み 4、書き 5 (明示的な読み書き)、ait 1 (SPA)、`info_i` の [1:0] は AXI の応答 (2 SLVERR、3 DECERR)。同じサイクルに同じ記録へ 2 つ来たら重いもの (protocol、B、R の順) だけを記録する (仕様が許す)。
- ラインフィルの読みのエラー (§4.8.2) は mem_ctrl の R のエラーそのものなので、記録 1 に入る。コア側に別の hook は足していない。どのアクセス (load、PTW、AMO、fetch、prefetch、drain の RFO) かは mem_ctrl から見えないので、記録には区別が無い。drain の RFO のエラーは store を捨てるので、本来は UEC が正しいが、今は UED として記録される (後の手順で drain の側から報告する余地がある)。
- 後の手順の入口: 各バンクの各記録に `soc_pkg::RasErr` (valid、sev = CE/UED/UEC、pri、c、ec、tt、av と addr、iv と info) の報告の入力がある。hart のバンクの 2 つとメモリ系の記録 0 (L2) は今は 0 につないでいる。

テスト:

- `tb/test_reri_bank.veryl` (`test_reri_bank`、既定の suite): バンク単体に報告を直接入れ、上書きの規則 (同じクラスで pri が高いと上書きして mo、低いと mo だけ、重いクラスが上書きして mo を落とし下のクラスを sticky に残す)、cec の数えと溢れ (ceco と ces の信号、cece の CE は知らせない)、v が 1 の間の `status_i` の書き込みの拒否、rdip の無い sinv が効かないこと、srdp と sinv、`status_i` の書き込み、2 つの記録の独立と `valid_summary`、uecs = 2 の信号と記録を片付けたときの解放、timestamp を確かめる。
- `test/ras/reri.c` (`reri_start.S`、`reri.ld`、`Makefile`、`reri.hex`) と `tb/test_ras.veryl` の `reri_harness` (boot_soc_harness、AIA、`MAP_RAS`、DRAM のスレーブは 2 MiB で `0x8020_0000` から上は DECERR、外部 MMIO のスレーブのモデル、`AXI_ERR_EXP`、`MMIO_ERR_EXP` 2'b11)。プログラムは Smrnmi の有無を mnstatus の読みで調べる。手順は reri.c の冒頭のとおり: 見出しとリセット値と 4 バイトの読み、WARL、eid による CE の注入とソース 17、UED の注入と RNMI (無ければソース 18)、メモリ系のバンクへの UEC の注入 (uecs = 3 でソース 18、uecs = 2 で hart 0 の RNMI)、eid の数え下げと取り消し、有効な記録への注入と else = 0 の注入が知らせないこと、外部 MMIO のポートの本物のエラー (読みの SLVERR が load access fault と UED、2 つ目で mo、書きの SLVERR が UEC で上書き、その後の UED は上書きしない、rdip の無い sinv、書きのエラーで RNMI、読みのエラーでソース 17)、DRAM のポートの本物のエラー (スレーブの無い DRAM へのキャッシュ可能な load と、Svpbmt NC の alias を MPRV で通した store の DECERR、UEC をソース 17 で)。
- `test_reri_w2`、`test_reri_w4` (`RNMI_EN` 1)、`test_reri_nornmi_w2` (`RNMI_EN` 0): 既定の suite。合格、40,016 / 38,913 / 39,769 サイクル。`test_reri_bank` も合格。

cosim:

- spike は RERI を持たない。既存の装置の扱い (DMA と IOMMU は cosim のテストが無く、IMSIC は窓を device の領域にして、hart の MSI の store だけを spike へ渡す) に合わせ、cosim の地図 `ras` (`arch` に RERI の窓を device の領域として足したもの) を足した。device の読みは DUT の値を spike に返すので、レジスタの値は比べない (比べるのは命令の結果の流れ)。RNMI は手順 1 の shim がそのまま spike に入れる。
- APLIC の MSI は spike から見えず (`test_aplic` も cosim が無い)、バスエラーは spike のメモリでは起きないので、cosim には `-DCOSIM` で APLIC とバスエラーの手順を除いた `reri_cosim.hex` を使う。`test_cosim_spike_reri_w2`、`_w4` (`#[ignore]`): 合格。4,282 記録、割込み 2 (どちらも RNMI)、device の値 36、tohost の store で比較を終える。

仕様の曖昧な点と選んだこと:

- 注入の信号と cece: 注入は「`status_i` に置いたクラスの信号」を出すと書かれ、cece の規則 (CE の記録は信号を出さない) との関係は書かれていない。注入は数える誤りではないので cece によらず信号を出すことにした。
- else が 0 のときの注入: 本文は else が 0 なら新しい誤りを記録も信号もしないとする。注入は誤りの検出ではないので v は立てるが、信号は else が 1 のときだけ出す。
- 同じクラスで pri が低い誤り (上書きしない) も「記録を書いた」(mo と rdip を変える) ので、そのクラスの信号を出す。
- `status_i` 以外の記録のレジスタの書き込みの条件は書かれていない。注入のためだけに書ける必要があるので、`status_i` と同じく v が 0 のときだけ受け付ける。
- rdip を直接書けるかは書かれていない。srdp があるので書けない (WARL) とした。
- 信号の形 (レベルかパルスか、いつ落ちるか) は仕様の外。RNMI はレベルの入力なので、記録を片付けるまで保つレベルにした。
- 本文の `n_err_recs` の説明の「最後の記録は offset (64 + 63 * n_err_recs)」は (64 + 64 * (n_err_recs − 1)) の誤記と読んだ (レイアウトの表と一致する方)。
- リセット値は仕様では未規定。else は 1 (リセット直後のバスエラーも記録に残る)、信号の選択は 0 (注が勧める)、他は 0。リセットは `sys_rst` (ndmreset でも消える)。

既存のゲートの値 (`RERI_EN` 0): 既定の試験は 898 通過、0 失敗 (新しい試験 4 つを除く 894 件は出力が基準と 1 行も違わない。メモリを積み上げるので test_w2_、test_w4_、残りを分けて順に回した)。lockstep 10,244,837 (hash 60e504ab77211f61)、N=1 `test_soc_linux_boot` 10,244,783、`test_soc_hvlinux_aia` 14,821,653、N=2 13,793,079 (hash 780611303bce6149) で、すべて基準と同じ。いずれも fell_back 0。N=4 は `af19829e` で 18,883,732、I/O 負荷つきの N=4 は 20,691,749 で、どちらも基準と同じ (fell_back 0)。

#### 手順 3 の設計と結果 (2026-12-08)

構成:

- `soc_pkg::ECC_EN` (0) を `heliodor_soc_smp` の `ECC_EN` の既定にし、コア (`icache`、2 つの `ptw` の `stlb`)、`l2cache`、`mem_ctrl` へ渡す。`boot_soc_harness` も同じ既定で SoC へ渡す。0 なら配列の幅も検査も無く、検査と注入の回路は generate の中にあって定数で畳まれる (SRAM の幅は今と同じ)。
- 符号は偶数のパリティ (検査ビット = データの XOR)。SRAM は論理的な形のまま幅だけを足した: L1I のデータは 1 行 4 dword を 65 ビット単位にした 260 ビット (書き込み許可も 65 ビット単位)、STLB は 1 行 102 → 103 ビット、L2 のデータは 512 ビットの上に 8 ビット (dword ごとの検査ビット) を足した 520 ビットで、バイトの書き込み許可は 65 本 (検査ビットのバイトはデータを書くたびに書く)。

L1I (`icache_array`、`icache`):

- 検査は応答のサイクルに、応答する FETCH_BYTES のチャンクの dword だけで行う (書かれていない dword を含む行も、ストリーミング中の行も、応答する dword は書かれている)。HIT の応答に誤りがあれば応答を MISS に変え、同じサイクルにその行を無効にし (ヒットした way と set をレジスタで持つ)、ラインフィルを要求する (fill も要求も無いとき。あれば、その完了のイベントで要求元が再試行し、今度はミスして取りに行く)。ストリーミング中の行から読んだ dword の誤りは、その fill を中止する (FILL_ABORT)。要求元は今の MISS の規則のまま (イベントを待って再試行) で、ifu は変えていない。
- 一般的なコアと同じく、データは clean なので訂正せず無効にして取り直す。検査は応答から ifu の f1 の取り消し (r_miss) への組合せの経路に XOR の木と選択が入る。合成で長ければ (Phase 18)、1 サイクル遅らせて redirect で取り直す形にする余地がある。

STLB (`stlb`、`ptw`):

- 引きのサイクルの次 (答えのサイクル) に、引いた set の有効な way (同じサイクルに書かれた way を除く) の検査ビットを全て調べる。誤りの way はヒットせず、そのサイクルに無効にする (同じ set への書き込みと同じサイクルなら、書き込みの更新に無効化を含める)。ヒットしなければ walker は今どおりメモリを walk し、引き終わると STLB を書き直す (無効にした way が最初の空きの way になる)。
- 答えのサイクルは i_rd の次のサイクルだけにした (rows は読みを保持するので、それ以外のサイクルに数えると同じ誤りを何度も報告する)。

L2 (`l2cache`、`mem_ctrl`):

- 検査は x 段 (verdict のサイクル) に、ヒットした way の行の 8 dword 全てで行う (`o_x_perr`)。誤りを使うのは行を読む LK だけ (D の line 読み、I-read、I/O の読み)。CMO_HOME、uncached の読み、書きは L2 のデータを読まないので見ない。
- `mem_ctrl`: 誤りのある LK のヒットは、ディレクトリの操作と許可の状態はヒットと全く同じに行い (sharer の追加、RFO の他の sharer の無効化、excl)、データだけを DRAM から読む: スロットは ST_AR に入り (`fix_q`)、miss と同じく GATHER、INSTALL を通る。INSTALL の IN op は `o_l2_inst_fix` を付け、L2 はヒットした way のデータの行だけを書き、tag の語 (ディレクトリ) は書かない。I-read と I/O の読みも、この場合は INSTALL を通って L2 を書き直す。許可の状態は LK で決めたものを保つ (IN op で上書きしない)。
- 理由: miss と同じ道 (IN op での設置) を使うとディレクトリを設置の規則で作り直すことになり、RFO で他の sharer を無効にしない、N > 1 の READ を S で許したのに設置で own になる、などの穴がある。ヒットのディレクトリの規則をそのまま使い、データの経路だけを miss のものにした。DRAM を読む間に同じ line への書き込みがあれば、miss と同じく iok が落ちて書き直さず、要求元は書き込み自身の無効化 (LK で sharer に載っているか、fwd_inv) と IN op の無効化で無効になる。I-read の要求元は D の写しを持たないので、IN op の無効化は送らない。fix の line はスロットが busy で L2 から追い出されないので、IN op は必ずヒットし、victim の recall も back-invalidate も起きない (念のため fix のときは victim の経路を止めた)。
- 部分書き込み (バイトの strobe) の検査ビットは、触った dword について 古いビット ^ 古いバイトのパリティ ^ 新しいバイトのパリティ で作る (全バイトを書く dword は新しいデータのパリティ)。こうすると上書きしていないバイトの誤りが残り、後の読みで見つかる。古い行は x の読みに前のサイクルのデータの書き込みを重ねたもの (SRAM の読みは前のサイクルの書き込みを見ないので、1 段の forward を置いた)。
- LK の読みのサイクルに同じ line への書き込みがあれば mem_ctrl は LK をやり直すので (lk_cf)、古い読みで誤りを判定することはない。データと検査ビットは同じ行に同時に書くので、古い読みでも行の中では一致している。

報告 (RERI):

- コアの出力 `o_ras` (`soc_pkg::RasErr`) を hart のバンクの記録 0 に、`mem_ctrl` の `o_ras_l2` をメモリ系のバンクの記録 0 につないだ。どれも CE (訂正済み)、pri 0。
  - L1I: ec 3 (cache block data error)、tt 6 (implicit read、命令の取り込み)、ait 1 で line の PA。
  - STLB: ec 9 (TLB/page-walk cache data error)、tt 6 (walk)、番地なし。D と I の walker の区別は記録に無い。
  - L2: ec 3、tt 4 (手順 2 の DRAM のポートの読みに合わせた)、ait 1 で line の PA。
- 同じサイクルに L1I と STLB の両方が見つけたら L1I だけを記録する (STLB は D の walker を先に)。同じ誤りを 2 回報告することがある: 無効にするサイクルに同じ line を引いた要求が誤りの dword を含めば、もう一度 MISS にして報告する。2 回目は同じクラスなので mo が立つだけ。

誤りの注入 (`soc_pkg::EccInj`、tb の hook):

- 計画の「検証」の custom CSR はやめ、tb の hook にした (2026-12-08、指示により選択)。SoC の入力 `i_ecc_inj` {l1i, stlb, l2, addr} (既定 0、実チップでは 0 につなぐ) を各コアと L2 に配る。1 サイクルの要求で各配列が 1 回だけの注入を構え、次にその対象を書くときに検査ビットを反転する: L1I は PA の dword (fill の拍)、STLB は VA のページの entry (両方の walker)、L2 は PA の line の書き込み (設置、書き直し、書き込み) で dword addr[5:3] のビット。
- `boot_soc_harness` の `ECC_INJ_PA`: その番地への store (retire の記録で見る) の値 `a | sel` が要求になる (sel の bit 0 L1I、1 STLB、2 L2)。RNMI_PA と同じ形。ソフトウェアから実際の配列に誤りを入れる手段 (CSR) は、実チップの試験で要るなら手順 5 か後で足す。

テスト (`test/ras/ecc.c`、`reri.ld` と `reri_start.S` を共用、`tb/test_ras.veryl` の `ecc_harness`: boot_soc_harness、`MAP_RAS`、`RERI_EN`、`ECC_EN`、`ECC_INJ_PA` 0x8001_8000):

1. L1I: 関数の先頭の dword に注入し、fence.i の後に呼ぶ。戻り値が正しく、hart の記録 0 が CE、ec 3、tt 6、line の PA。2 回目の呼び出しは報告しない。
2. STLB: Sv39 の表 (4 KiB のページ) を作り、MPRV で読む。ページ PG に注入して読み、80 ページを読んで DTLB (64、round-robin) から追い出し、もう一度 PG を読む。値が正しく、記録 0 が CE、ec 9、tt 6、番地なし。もう一度追い出して読むと報告しない。PG の 2 回目の walk は追い出す前にも起きうる (先に見つかることがある) ので、追い出す前の「報告なし」は確かめない。
3. L2 (D の読み): line に値を書いて cbo.flush で DRAM へ出し、注入して読む (設置で誤りが入る)。64 KiB を読んで L1D から追い出し、読み直す。値が正しく、メモリ系の記録 0 が CE、ec 3、tt 4、line の PA。
4. L2 (I-read): 関数の line を cbo.flush し、注入して data として読み (設置)、fence.i の後に呼ぶ。I-read の LK が誤りを見つけ、DRAM から読み、L2 を書き直す。戻り値が正しく、記録 0 が CE。もう一度 fence.i して呼ぶと報告しない (書き直しの確認)。

- `test_ecc_w2`、`test_ecc_w4` (既定の suite): 合格、27,885 / 26,913 サイクル。

既存のゲートの値 (`ECC_EN` 0): 既定の試験は 900 通過、0 失敗 (新しい試験 2 つを除く 898 件は出力が基準の `5c08b7bb` と 1 行も違わない。メモリを積み上げるので test_w2_、test_w4_、残りを分けて順に回した)。`veryl check` は警告ゼロ。lockstep 10,244,837 (hash 60e504ab77211f61)、`test_soc_hvlinux_aia` 14,821,653、N=2 13,793,079 (hash 780611303bce6149) で、すべて基準と同じ。いずれも fell_back 0。N=4 は手順 5 の後に回す。

`ECC_EN` 1 の確認: `soc_pkg::ECC_EN` を一時的に 1 にした (commit しない) 木で、lockstep 10,244,837 (hash 60e504ab77211f61)、hvlinux_aia 14,821,653、N=2 13,793,079 (hash 780611303bce6149) を回し、どれも `ECC_EN` 0 と同じだった (fell_back 0)。偽の誤りがあれば取り直しで cycle 数が変わるので、通常の動作で誤りを報告しないことの確認にもなる。サイクル数が変わらないという §7.1 の見込みのとおり。

残したこと: N=4 は手順 5 の後に回す。ソフトウェアからの注入 (CSR)、D と I の STLB の区別の記録、L1I の検査を応答の後ろの段に移すかどうか (Phase 18 の合成を見て)。

#### 手順 4 の設計と結果 (2026-12-08)

構成:

- 手順 3 の `ECC_EN` をそのまま使う。0 なら tag の語の幅も検査も無く、検査、訂正、注入の回路は generate の中にあって定数で畳まれる (tag の SRAM の幅と書き込みは今と同じ、mem_ctrl の判定は `ECC_EN && i_x_terr` で畳まれる)。
- 符号は拡張 Hamming の SECDED: tag の語 `{own, shr, tag}` (WORD_W ビット) に Hamming の検査ビット R と全体のパリティ 1 ビットを足す。R は 2^R ≥ WORD_W + R + 1 の最小で、PALEN 40、512 KB (tag 23 ビット) では N=1 と N=2 が 25 / 26 ビットに 6 ビット (R = 5)、N=4 が 28 ビットに 7 ビット (R = 6)。§7.1 の「64 ビットあたり 8 ビット」は 64 ビットの語の値で、短い語は必要な数だけ足した。SRAM は論理的な形 (1 way 1 語) のまま幅だけを足した。各ビットの列は 3 から上の 2 のべきでない整数 (1 ビットの誤りの syndrome がそのビットを指す)。

検査と訂正 (`l2cache`):

- x 段 (verdict のサイクル) に、4 つの way のうち有効な way の tag の語を全て、tag の比較と並行して調べる。無効な way の語は意味を持たない (リセットしない) ので見ない。
- どれかの語に誤りがあれば verdict (ヒット、way、directory、追い出す way) は信用できないので、`o_x_terr` で mem_ctrl に知らせ、同じサイクルに誤りのある way を書き直す: 1 ビットの誤り (全体のパリティが奇数で、syndrome が 0、1 つの検査ビット、またはデータのビットの列に一致) は訂正した語を検査ビットを作り直して書き、2 ビットの誤り (パリティが偶数で syndrome が 0 でない) と、パリティが奇数でも syndrome がどの列にも当たらないもの (3 ビット以上) は訂正できないので、その way を無効にする。書き直しは tag の bank の forward を通るので、次のサイクルの読みは直った語を見る。
- 検査は port の読みごとに行い、op が実行されないサイクルの読みでも直して報告する (op の無いサイクルも mem_ctrl はどこかの line を出している)。

再実行 (`mem_ctrl`):

- 計画どおり「完了できない操作は何も変えずに出し直す」規則を使う。`i_x_terr` のサイクルは実行中の op (LK、IN、WR、EC、EC に乗った LK) を全て実行しなかったことにする: `x_lk`、`x_in`、`x_wr`、`x_ec` を `x_ok` (= `x_v_q && !(ECC_EN && i_x_terr)`) から作るので、L2 への操作 (PLRU、sharer の追加、cinv、設置、EC、書き込みの許可 `o_wt_ok`)、無効化の port、recall の要求、slot の状態遷移、SoC の書き込みの veto と順番の前進が全て止まる。
- 発行の側 (`mine`、`wr_want`、`ec_want`) は誤りを見ずに今どおり x の op を見る (`x_wr_f`、`x_ec_f`)。落とした op は次のサイクルに出し直され、その読みは直った語を見る。誤りの判定が発行の選択と tag の読みの番地 (`o_t_addr`) に入らないようにするためで、代わりに出し直しは 1 サイクル遅れる (誤りのときだけ)。

訂正できない誤り:

- §7.1 は「訂正できなければ RNMI (directory を失うと一貫性を保証できない)」とだけ決めている。誤りの語のまま op を止め続けると、その set を使う要求が全て止まり、RNMI の handler も進めなくなるおそれがある。そこで一般的なコアと同じく、その場で封じ込めず (UEC として報告して) 動き続ける形にした: way を無効にする。L2 は write-through なので line のデータは DRAM にあり失われないが、directory の記録 (どの L1 が持つか、誰が所有するか) は失われ、L1 が持つ写しとの一貫性は保証されない。これを UEC として報告し、RNMI にするかはソフトウェアが RERI の uecs で選ぶ (2 なら hart 0 の RNMI、手順 2 の配線)。
- 報告 (メモリ系のバンクの記録 0、`l2cache` の `o_ras_t`): 1 サイクルに 1 つで、訂正できない way を先に、なければ番号の小さい way。CE は ec 5 (cache address/control state、tag のビット、検査ビット、パリティのビット) か ec 7 (snoop-filter/directory address/control state、own か shr のビット)、ait 1 で直した語の line の PA。UEC は ec 7 (失うのは directory)、番地なし。どちらも tt 6 (implicit read: 要求のデータでなく、hardware が自分で読む tag の配列)、iv 1 で `info_i` = {set, way}。ec と tt の値は RERI 1.0 の表で確かめた。tag の誤りは op を落とすので、同じサイクルに手順 3 のデータのパリティの報告 (LK の実行が要る) は来ない。念のため SoC は tag の報告を優先する。

誤りの注入:

- `soc_pkg::EccInj` に `l2t` を足した。`boot_soc_harness` の `ECC_INJ_PA` への store の値の bit 63 が `l2t` (bit 0〜2 は手順 3 のまま、番地は bit 62:3)。`l2t` は line `a` の tag の語を構え、次にその line を有効のまま残す操作 (設置など) が書く語のビットを反転する: `a[4]` が 0 なら tag の bit 0、1 なら own のビット、`a[3]` が 1 ならその隣 (tag の bit 1、shr の最上位) も。検査ビットは反転の前の語で作るので、1 ビットなら CE、2 ビットなら UE になる。

テスト (`test/ras/ecctag.c`、`reri.ld` と `reri_start.S` を共用、`ecc_harness` に `DRAM_HEX` と `RNMI_EN` を足し、`RNMI_EN` 1):

各手順は line に値を書いて cbo.flush で DRAM へ出し、注入し、読み (設置で誤りが入る)、もう一度 cbo.flush する (遅くともその CMO_HOME の LK が見つける)。その後 line を全て読み直して値を確かめる。

1. tag のビット 1 つ: 訂正。メモリ系の記録 0 が CE、ec 5、tt 6、line の PA、`info_i` の set。
2. own のビット 1 つ: 訂正。CE、ec 7。
3. tag のビット 2 つ: way を無効にし、UEC、ec 7、番地なし。uecs = 2 で hart 0 の RNMI (handler が記録を片付ける)。
4. own と shr のビット 2 つ: 同じ。
5. 4 つの line の値、記録 0 と hart の記録 0 に報告が残っていないこと、RNMI が 2 回だったこと。

- `test_ecc_tag_w2`、`test_ecc_tag_w4` (既定の suite): 合格、3,555 / 3,179 サイクル。手順 3 の `test_ecc_w2`、`_w4` も同じサイクル数 (27,885 / 26,913) で合格。
- このテストは検出、訂正、無効化、報告を確かめる。op を落とすこと自体は、tag の誤りで偽のミスや偽のヒットを起こしても値が変わらない場面 (L2 は clean) が多く、directed test の値では見えにくい。

timing:

- syndrome の XOR の木 (28 + 7 ビット) は tag の比較 (23 ビットの一致) と並行で、比較の経路には入らない (直す前の語で比較し、誤りのときは結果を捨てる)。足したのは、mem_ctrl の x の op の実行条件への AND 1 つ (L2 の操作、無効化の port、slot の遷移の enable の終わりに入る) と、tag の SRAM の書き込みデータと書き込み許可への選択 (way ごとに、直した語か操作の語か) で、どちらもサイクルの終わりの側。ただし x の判定 → mem_ctrl の操作 → L2 の書き込みの経路はもともと長いので、合成で `i_x_terr` の AND がこの経路を延ばすなら (Phase 18)、誤りを 1 サイクル遅れて判定し、op を落とす代わりに次の op を止めて直す形 (検査を x の後ろの段に移す) にする余地がある。

既存のゲートの値 (`ECC_EN` 0、`57c089eb`): 既定の試験は 902 通過、0 失敗 (新しい試験 2 つを除く 900 件は出力が基準の `9cad86ee` と 1 行も違わない。veryl は `fcd647a2` に替わったが出力は同じ。test_w2_、test_w4_、残りを分けて順に回した)。`veryl check` は警告ゼロ。lockstep 10,244,837 (hash 60e504ab77211f61)、`test_soc_hvlinux_aia` 14,821,653、N=2 13,793,079 (hash 780611303bce6149) で、すべて基準と同じ。いずれも fell_back 0。N=4 は手順 5 の後に回す。`ECC_EN` 1 での長いゲートは手順 6 (M3 の節目) に回す (2026-12-08、ユーザ)。

残したこと: N=4 は手順 5 の後に回す。`ECC_EN` 1 の長いゲート (手順 6)。op を落とすことを直接に確かめるテスト (tag の誤りで偽のヒットを起こす配置)、tag の検査を x の後ろの段に移すかどうか (Phase 18 の合成を見て)。

#### 手順 5 の設計と結果 (2026-12-08)

構成:

- 手順 3 の `ECC_EN` をそのまま使う。0 なら data の行は今の 64 ビット、検査、訂正、毒、merge buffer、修理の書き込み、ECC action の回路は `dcache` の generate (`g_ecc`) と `dcache_data`、`dcache_tags` の generate の中にあって定数で畳まれる (tag の読み手、clr の port の数も `ECC_EN` のときだけ 1 つ増える)。`dcache` の外へ出る線は、0 のときは今の値をそのまま通すか定数 0。
- 符号は SECDED (72, 64) (`ecc_pkg`): dword ごとに Hamming の検査ビット 7 つと全体のパリティ 1 ビット。各データビットの列は手順 4 と同じく 3 から上の 2 のべきでない整数 (3〜71)。data の SRAM は論理的な形 (64 ビットの sub-bank を回転して置く形) のまま、行を 72 ビットにした。書き込み許可は 9 バイト (検査のバイトは dword を書くたびに書く)。
- `ECC_EN` が 1 のとき、配列への書き込みは全て dword 単位 (8 バイト全てと検査のバイト) になる。fill の拍と dword を全部書く store はそのまま、dword の一部だけを書く store (drain の merge、STORE_EXCL、STORE_WT の hit) は read-modify-write になる (下)。

load の検査 (V 段):

- port の読みは V 段で、応答の選択と並行に、要求の使う dword (1 つか 2 つ) を復号する。HIT になるはずの応答に誤りがあれば、応答を RETRY に変える (新しい `RetryReason::ECC`)。`o_vhit` (mem_pipe の推測の wake を V で確かめる線) は検査を待たない。誤りのときは mem_pipe が R で wake を取り消す (`o_cancel` に、V で確かめた wake の応答が R で ECC か POISON の RETRY だったときの項を足した)。復号の XOR の木は `resp_q` (フロップ) の前に入るだけで、`o_vhit` と load の値の経路には入らない。
- 訂正できる誤り: 直した dword を修理の書き込みの register に入れ (空いていれば、1 つ)、次のサイクルから、その bank を fill の拍が取らないサイクルに書く。他の書き込み (STORE_WT、STORE_EXCL、drain の merge) はその bank を避ける。V 段かそれ以降にその way へ書き込みや無効化があれば修理はやめる (古い語で上書きしない)。load は再発行で直った語を読む。修理が間に合わなければもう一度 RETRY(ECC) になる。CE (ec 3、tt 4、line の PA) を報告する。
- 訂正できない誤り: line と tt を ECC action の register に入れ、次のサイクルに専用の tag の読み手 (`TC_E`) でその line を引き直して動く。clean (dirty でない) なら line を落とし (clr、clean な victim と同じ departure を ev1 に出す)、CE (ec 3、取り直しで回復したので訂正済み、手順 3 のパリティと同じ扱い) を報告する。再発行はミスして取り直す。dirty なら line に毒の印を付け (`dcache_tags` の way ごとのフロップ `pz`、設置と clr で消える)、UED (ec 3) を報告する。line が無ければ何もしない。ev1 を launch か drain の write-through が使うサイクルは待つ。action のある line への merge と STORE_EXCL はそのサイクル待たせる (clean の判定と dirty にする書き込みが重ならないように)。dirty かどうかを A 段の読みで決めず、action のサイクルに引き直すのは、A と V の間に merge が line を dirty にしうるからである。
- 毒の line への hit は RETRY(`RetryReason::POISON`) になる (`pz` は A 段の tag の読みと一緒に読んで V で使うので、フロップから)。毒は line 単位 (§7.1 の決定どおり、line の他の dword を読んでも毒)。

毒を受け取る側 (precise な例外、cause 19):

- 通常の load: mem_pipe は POISON の応答を verdict の `hwerr` にし、lq はその entry の `xexc` に cause 19 の例外を入れる。再発行は lookup の代わりにそれを取る (§4.8.2 のバスエラーの access fault と同じ仕組み)。mtval は access fault と同じく VA (TvSel::VAL)。
- ベクタの load (VU の pass): `VuMemKind::FAULT` で cause 19。
- AMO と LR (atomic_unit の LOAD_EXCL): バスエラーと同じく書く前に op を終え、cause 19。
- ページの walk (ptw の PTE の読み、A/D の読み): walk を ACCESS で終え、原因を cause 19 にする (`w_hwe_q`)。命令の取り込みの walk なら命令の hardware error になる。

コアの外へ出るとき (writeback の capture):

- 書き戻しの capture (victim、probe、cbo.clean と cbo.flush、DMA や他の hart への供給はどれも probe か victim の capture を通る) は、A + 1 の 8 dword を復号して直してから書き戻しの buffer に入れる。訂正できれば CE (ec 3、tt 6)。訂正できない dword があるか、line に毒の印があれば、封じ込められないので UEC (ec 26「deferred error pass-through not supported」、tt 7 implicit write、line の PA) を報告する。RNMI は手順 2、4 と同じく RERI の uecs = 2 で選ぶ (hart のバンクなので、その hart の RNMI)。データはそのまま (直せない dword は読んだ値のまま) 書き戻す。L2、mem_ctrl、DMA、AXI に毒のビットは足していない。
- 毒の line が全部を書く drain (cbo.zero など) で write-through されて落ちるときは、毒のデータは外へ出ないので報告しない。

部分書き込みの read-modify-write (merge buffer):

- 計画は「64 ビットに満たない store は SB のドレインで読み、合わせ、検査ビットを作って書く」。drain だけでなく STORE_EXCL (SC、AMO の書き) と STORE_WT の hit (A/D の書き、I/O の store) も部分書き込みなので、3 つに共通の merge buffer を 1 つ置いた: 1 つの line (set と way) の 8 dword の写しと、dword ごとの訂正できない誤りの印。
- 部分書き込みは、その way が buffer に無ければ待ち (drain と STORE_WT は保持、STORE_EXCL は RETRY(BANK_CONFLICT) で再試行)、buffer に line を読む要求を出す (STORE_EXCL、STORE_WT、drain の順)。読みは capture と同じく全ての bank をそのサイクル取り (port の読みは PREEMPTED)、A + 1 に復号して直した値を入れる。書き込みの側は A + 2 から buffer の値と合わせ、検査ビットを作って dword を書く。
- buffer はその way への全ての書き込み (merge、dword を全部書く store、修理) を同じサイクルに取り込んで配列と同じ値を保つので、同じ line への続く store は読み直さない。way が落ちるか fill が書けば無効にする。読みの要求は 15 サイクル buffer を予約し、その間は他の line の読みで置き換えない (書き込みに使われたら予約を解く)。drain が続けて他の line を読んで STORE_EXCL を飢えさせないためである。
- 読んだ line に訂正できる誤りがあれば buffer には直した値が入り、CE (ec 3、tt 5) を報告する。訂正できない誤りは load と同じく ECC action へ送る (tt 5)。action が使用中なら buffer を有効にしない (書き込みはまた読みを要求する)。clean な line は action が落とし、書き込みは RFO からやり直す。dirty な line は毒になり、訂正できない dword に一部だけ書くと、その dword は毒のまま (`ecc_pkg::POISON`: 検査ビットのうち Hamming の 2 つを反転した、必ず訂正できない誤りに読める形) で書く。dword を全部書けば普通の語になる (line の毒の印は残る)。
- 代金 (`ECC_EN` が 1 のときだけ): 部分書き込みの line ごとに 1 回の全 bank の読み (port の読みを 1 サイクル止める) と 2 サイクルの遅れ。手順 3、4 の `test_ecc_w2` / `_w4` は ECC_EN 1 なので、27,885 → 27,887、26,913 → 26,899 サイクルになった。手順 3 では `ECC_EN` 1 でもサイクル数が変わらないと見込んだが、L1D の部分書き込みはこの読みの分だけ変わる。

報告 (RERI): コアの出力 `o_ras_d` (registered、1 サイクルに 1 つ) を hart のバンクの記録 1 につないだ。重い順に、capture の UEC、毒の UED、capture の CE、clean な line を落とした CE、load の CE、buffer の読みの CE。毒を読んだ load (ec 2「corrupted data access」) は報告しない: V 段の読みは推測の load も含むので、間違った道の load が記録を作ってしまう (最初の試作で、記録を片付ける store より先に推測で走った load が記録を作るのを確かめた)。命令に結ぶ報告は例外 (cause 19) そのものとした。

誤りの注入: `soc_pkg::EccInj` に `l1d` と `dbl` を足した。`boot_soc_harness` の `ECC_INJ_PA` への store の値の bit 62 が `l1d`、bit 61 が `dbl` (番地は bit 60:3)。L1D は PA の dword を構え、次にその dword を書く書き込み (fill の拍、drain の merge、STORE_EXCL、STORE_WT) がデータの bit 0 (`dbl` なら bit 0 と 1) を反転して書く。検査ビットは反転の前の値で作るので、1 ビットなら CE、2 ビットなら UE になる。注入が merge buffer の way に当たれば buffer を無効にする (写しが配列と違わないように)。

テスト (`test/ras/eccl1d.c`、`reri.ld` と `reri_start.S` を共用、`ecc_harness`、`RNMI_EN` 1、報告は全て hart のバンクの記録 1):

1. dirty な line の 1 ビット、load: 正しい値、CE (ec 3、tt 4、line の PA)。もう一度読んでも報告しない (修理が書けた)。
2. dirty な line の 1 ビット、cbo.flush: 書き戻しで訂正、CE (tt 6)、DRAM から読み直した値が正しい。
3. clean な line の 2 ビット (fill の拍に注入)、load: line を落として取り直し、正しい値、CE (tt 4)。
4. dirty な line の 2 ビット、load: 毒、UED (ec 3、tt 4)。その load、同じ line の別の dword の load、AMO が cause 19 (mtval は番地)、追加の報告なし。
5. 毒の line を cbo.clean: UEC (ec 26、tt 7、line の PA)、uecs = 2 で RNMI、handler が記録を片付ける。
6. 1 ビットの dword に byte の store: buffer の読みが訂正 (CE、tt 5)、merge した値が正しい。
7. 2 ビットの dword に byte の store: buffer の読みが見つけ、毒 (UED、tt 5)、その dword の load が cause 19。
8. 誤りの無い buffer に byte、half、word の store を重ね、flush し、書き直す: 値が正しく、hart の記録 0 と 1、メモリ系の記録 0 に報告が無い。RNMI は 1 回。

- `test_ecc_l1d_w2`、`test_ecc_l1d_w4` (既定の suite): 合格、7,311 / 6,481 サイクル。手順 4 の `test_ecc_tag_w2`、`_w4` は同じサイクル数 (3,555 / 3,179)。

`ECC_EN` 1 の確かめ (commit しない木で `soc_pkg::ECC_EN` を 1 にした): `test_w2_rv64ua`、`test_w4_rv64ua`、`test_w2_rv64ui`、`test_w2_litmus_2hart`、CBO の可視性のテスト 10 本が全て合格 (fell_back 0)。CoreMark (W2) は 240,835 → 240,808 サイクル (10 回版 2,113,159 → 2,112,329、-O3 版 223,717 → 224,073): 部分書き込みの読みの代金は CoreMark では見えない程度。

timing と Phase 18 への申し送り:

- load の値の経路 (LD_LAT 3) には何も足していない: 復号は V 段で応答の選択と並行に行い、終点は `resp_q` の種類 (フロップ)。`o_vhit` は検査を待たない。代わりに mem_pipe の `o_cancel` (今までは registered) に、R の応答 (dcache の `resp_q`) と R の段のフロップから作る数ゲートが入る。合成で取り消しの経路 (busy table と IQ) が長ければ、R で ECC の応答を見る取り消しを 1 サイクル遅らせる (消費者を 1 つ深く取り消す) 必要がある。
- V 段: 72 ビット × 2 の syndrome (7 段ほどの XOR) と訂正 (修理の register の前)、ECC action の register の前。どちらも終点はフロップ。
- 書き込みの経路: fill の拍の符号化 (64 → 8 の XOR) がメモリの読みのデータ → SRAM の書きデータの間に入る。drain の merge は drain のデータと buffer の値の選択、符号化、bank の書き込みの選択が直列 (SRAM の書きデータと許可の setup)。STORE_EXCL も A 段で同じ。長ければ符号化を書き込みの手前の段に移す。
- capture: A + 1 の復号と訂正が書き戻しの buffer (フロップ) の前に直列に入る。長ければ訂正を buffer の後ろ (書き出しの前) に移せる (書き出しは少なくとも 1 サイクル後)。
- 面積: data の SRAM が 12.5 % 増える (64 → 72 ビット)。merge buffer 512 + 8 ビット、修理の register 約 80 ビット、ECC action の register、`pz` のフロップ (set × way、32 KiB 8 way で 512 ビット)、tag の読み手 1 つ (tag の SRAM の写しが 1 つ増える: `dcache_tags` は読み手ごとに写しを持つ)。tag の写しを足さずに済ませるなら、ECC action を drain の読み手 (`TC_W`) か victim の読み手に相乗りさせる形がある。

既存のゲートの値 (`ECC_EN` 0、`1c2757b0`): 既定の試験は 904 通過、0 失敗 (新しい試験 `test_ecc_l1d_w2`、`_w4` を除く 902 件のうち 900 件は出力が手順 4 の `57c089eb` と 1 行も違わない。違う 2 件は `ECC_EN` 1 の `test_ecc_w2` / `_w4` で、上の部分書き込みの読みの分だけサイクル数が変わり、retire の hash は同じ。test_w2_、test_w4_、残りを分けて順に回した)。`veryl check` は警告ゼロ。lockstep 10,244,837 (hash 60e504ab77211f61)、`test_soc_hvlinux_aia` 14,821,653、N=2 13,793,079 (hash 780611303bce6149) で、すべて基準と同じ。いずれも fell_back 0。N=4 (`test_soc_smp_linux_boot_4hart`) と N=4 ioload (`test_soc_smp_linux_boot_4hart_ioload`) は手順 3〜5 をまとめて確かめるもので、`1c2757b0` で 18,883,732 と 20,691,749。どちらも基準と同じ (fell_back 0)。

仕様と計画の曖昧な点と選んだこと:

- 計画は「訂正した語を書き戻してから再発行」。load は RETRY(ECC) で返し、修理は独立に書く。再発行が修理より先に来れば同じ語をもう一度直す (記録には mo が立つだけ)。
- clean な line の訂正できない誤り (取り直しで回復) は CE とした (手順 3 のパリティで取り直す誤りと同じ)。毒にした誤りは UED、外へ出る毒は UEC。
- 毒を読んだ命令の報告 (ec 2) はしない (上)。毒を読んだ load の mtval は VA (tval を 0 にする選択もある)。
- 毒の line の書き戻しはデータを捨てずにそのまま書く (L2 と DRAM は毒を持てないので、どちらでも壊れたデータが残る。書けば protocol の流れを変えずに済む)。
- RNMI は RERI の uecs の設定で選ぶ (手順 4 と同じ)。RERI の設定によらず RNMI を上げる形にはしていない。
- PTW が毒を読んだときの例外も cause 19 にした。

残したこと: `ECC_EN` 1 の長いゲート (手順 6)。merge buffer の読みのコストの性能の測定 (`ECC_EN` 1 の SPEC)、ECC action の tag の読み手を既存の読み手と共用するかどうか、取り消しの経路と符号化の段 (Phase 18 の合成を見て)。

#### 手順 6 の設計と結果 (2026-12-09)

既定:

- `soc_pkg::RNMI_EN` と `soc_pkg::RERI_EN` を 1 にした。`ECC_EN` は 0 のまま (§1 の決定どおり、合成と配置の結果を見て Phase 18 で決める)。
- `arch_soc_harness` と `boot_soc_harness` は手順 1 の決定どおり `RNMI_EN` 0 のまま。`RERI_EN` はどちらも SoC の既定に従うので、lockstep、5.15、hvlinux を含む全てのゲートに RERI のバンクが入る。誤りが無ければ動きは変わらない (下の値)。
- `gdb_soc_harness`: `RNMI_EN` を 0 に固定した。riscv-tests の debug suite のプログラムは Smrnmi を知らず、NMIE が 0 のままだと割込みが入らず、M への trap が mtvec に行かない。`IRQ_ARCH` を PLIC に固定しているのと同じ扱い。
- `spec_soc_harness`: `RNMI_EN` を 0 に固定した。checkpoint の replay loader (`test/spec/ckpt/entry.S`) は NMIE を立てないので、プロセスの ecall や fault が mtvec でなく RNMI の例外の vector に行く。loader を直すと、local で共有している checkpoint の ELF を作り直すことになり、比較の基準も変わる。RNMI は誤りの無い区間のサイクル数を変えないので、測る値の意味は変わらない。
- SoC の既定の構成で Linux を動かすゲートは 71a と 71io (AIA)。その試験 (W2 と W4 の N=1、N=2) に `RNMI_EN` 1 を足し、ファームウェアを `-DRNMI` で作り直した (`build.sh` の 71a と 71io の fwdef に `-DRNMI`)。カーネルの image と DRAM の hex は変えていない。hart_lottery の PA は今の hex の命令から読んだ (71a 0x801ca520、71io 0x801d6ba0)。この PA で `-DRNMI` 無しに作った出力は、今の hex と byte 単位で一致した。
- hvlinux_aia の hypervisor のファームウェア (`test/hv`) は Smrnmi を知らないので、`boot_soc_harness` の既定どおり `RNMI_EN` 0 で走る。

ファームウェアの直し: 最初の `-DRNMI` 版では 71a N=2 が 36,967,780 サイクル (+39 %) だった。HSM の hart_start は secondary を起こしたあと遅延のループ (0x80000 回、addi と bnez で 6 バイト) を回す。`-DRNMI` で前のコードがずれ、ループが 0x4de から始まって 8 バイトの fetch の block を跨いだ。boot ROM は uncached なので 1 反復ごとに ROM を 2 回読み、hart 0 の probe では 1 反復が約 20 から約 40 サイクルになって、ループが約 10M から約 20M サイクルに延びていた。`-DRNMI` のときだけループの前に `.p2align 3, , 4` を置き、跨ぐときだけ詰めて 1 つの block に収めた。relax する版では linker が上限を無視して常に詰めるので置かない (今の版のループは block の中にある)。`-DRNMI` 無しの出力は変わらない。

`-DRNMI` の 7.1 の boot (`a52f0301`、全て合格、fell_back 0)。基準は手順 5 の `a6d4ac2b` (W2 の 71a N=1、N=2、71io N=1、W4 の 71a N=1、71io N=1 は `a6d4ac2b` で回し直し、記録と同じ値。他は M1 と M2 の記録):

| boot | W2 | W4 |
|---|---|---|
| 7.1 AIA N=1 | 15,007,052 → 15,024,978 (+0.12 %) | 12,938,067 → 12,825,694 (−0.87 %) |
| 7.1 AIA N=2 | 26,537,727 → 26,576,393 (+0.15 %) | 32,605,075 → 32,604,449 (−0.002 %) |
| 71io N=1 | 22,068,705 → 22,448,648 (+1.7 %) | 19,444,965 → 18,532,323 (−4.7 %) |
| 71io N=2 | 29,656,064 → 29,716,715 (+0.2 %) | 35,935,283 → 35,952,954 (+0.05 %) |

差の出所: SBI の処理 (earlycon の 1 文字ごとの呼び出しを含む) は uncached の ROM から走る。`-DRNMI` は先頭の命令、`.option norelax`、末尾の handler でコードの配置を変えるので、fetch の block の跨ぎ方が変わる。W4 の 71a N=1 では hart 0 の retire の進みが boot の最初の 1M サイクルから先行し、差は boot 全体に広がっている。71io N=1 は dmatest の完了が timer の tick (HZ 250 で 400,000 サイクル) に量子化される: W2 の +379,943 は約 1 tick で、kernel の出力の時刻は dmatest の終わりまで probe の粒度で一致した。W4 の −912,642 は SBI の配置の分 (約 0.2M) と、dmatest が約 2 tick 早く終わった分 (instret 21,996,143 → 20,977,045)。

`ECC_EN` 1 の長いゲート (`soc_pkg::ECC_EN` を一時的に 1 にした commit しない木、`dafd32ed`、全て合格、fell_back 0):

| ゲート | `ECC_EN` 0 | `ECC_EN` 1 |
|---|---|---|
| lockstep | 10,244,837 | 10,278,654 (+0.33 %)、hash 60e504ab77211f61 は同じ |
| hvlinux_aia | 14,821,653 | 14,984,975 (+1.1 %) |
| N=2 | 13,793,079 | 13,825,178 (+0.23 %) |

手順 3 と 4 の時点では `ECC_EN` 1 でも同じサイクル数だったので、差は手順 5 の L1D の部分書き込み (dword に満たない store の line ごとに全 bank を読み、2 サイクル遅れる) の代金と見る。lockstep は retire の流れ (hash) が同じで、毒や例外は起きていない。hvlinux_aia と N=2 は時間で動きが変わるので命令数も変わる。RERI に誤りが記録されていないことは直接は見ていない。

既存のゲートの値 (`dafd32ed`。N=4 は `d46a0f03`。`a52f0301` との違いはファームウェアの .S と 71a、71io の hex、コメントだけ): 既定の試験は 904 通過、0 失敗で、全ての試験の出力が手順 5 と 1 行も違わない (test_w2_、test_w4_、残りを分けて順に回した)。CoreMark (W2) も同じ。`veryl check` は警告ゼロ。lockstep 10,244,837 (hash 60e504ab77211f61)、`test_soc_hvlinux_aia` 14,821,653、N=2 13,793,079 (hash 780611303bce6149)、N=4 18,883,732、N=4 ioload 20,691,749 で、すべて基準と同じ。いずれも fell_back 0。

文書: book の SoC の章に `RNMI_EN`、`RERI_EN`、`ECC_EN` の引数、`i_rnmi` と `o_crit_err`、RERI の窓と割込みのソース 17、18、「Errors and RNMI」の節、ファームウェアの要件 (MDT と NMIE) を足した。性能と検証の章、CLAUDE.md の 71a と 71io の値を上の新しい値にした。

残したこと: `ECC_EN` の既定 (Phase 18)。`gdb_soc_harness`、`spec_soc_harness`、hvlinux のファームウェアの `RNMI_EN` 0 (それぞれのソフトウェアが Smrnmi に対応したら外せる)。71 と 71v の hex は `-DRNMI` 無しのまま。`ECC_EN` 1 で RERI の記録が空であることの確認。

## 8. M4 軽い拡張 (概要)

【決定】(2026-12-08、ユーザ) M3 の後に、実装の軽い拡張をまとめて入れ、既定で on にする。

- Smepmp: `mseccfg` (MML、MMWP、RLB) と、MML のときの PMP の許可の表。OpenSBI が M-mode の領域を守るのに使う。
- Zkr: `seed` CSR と、エントロピー源の入力ポート (乱数源そのものは SoC が用意する)。`mseccfg` の SSEED、USEED。cosim では `seed` の値を spike に合わせる。
- Zbkb、Zbkx、Zknh: pack 系、xperm、SHA-2 の σ/Σ。
- 書ける `mcountinhibit`: 0 を読む据え置き (2026-11-07 の決定) をやめ、`mcycle`、`minstret`、`mhpmcounter` の増分を止める。`scountinhibit` は委譲された bit の別名。OpenSBI の SBI PMU がカウンタの開始と停止に使う。
- Sail の設定、ACT の ELF、GL-C の final の作り直しは、これらをまとめて 1 回で行う。

入れないもの (別に判断する): Zbkc/Zbc (次点)、AES (Zkne/Zknd)、ベクタの暗号 (Zvbc、Zvkned、Zvknhb)、CFI (Zicfilp/Zicfiss)、Smctr/Ssctr (Linux の perf と参照モデルが対応してから)、命令トレース (E-Trace、実チップに向かう段階で)。

### 8.1 M4 の設計 (2026-12-09)

#### 現状の調査

- ALU (`fu_alu`) は RV64I、Zba、Zbb、Zbs、Zicond を持つ。Zbkb のうち ror/rol/rori/rorw/rolw/roriw、andn/orn/xnor、rev8 は Zbb と同じ符号で既にある。無いのは pack、packh、packw、brev8 (zip/unzip は RV32 だけ)。zext.h (RV64) は packw の rs2 = x0 の符号なので、decoder の zext.h は packw に一般化できる。Zbkx (xperm4、xperm8) と Zknh (sha256sig0/1、sha256sum0/1、sha512sig0/1、sha512sum0/1) は無い。
- `alu_pkg::AluOp` は 6 ビットで 64 個を使い切っている。uop は `opclass_pkg::UOP_W` = 7 ビットなので、AluOp を 7 ビットにすれば uop の幅は変わらない (`exec_port` の `uop[5:0]` の切り出しを 7 ビットに直す)。
- `mseccfg` (0x747) は Smmpm の PMM (33:32) だけが書ける。`mcountinhibit` (0x320) と `scountinhibit` (0x120、Smcdeleg) は 0 を読む。`mcycle`、`minstret`、`mhpmcounter` の増分を止めるのは Debug Mode の stopcount (`cnt_stop`) と、hpm の mhpmevent の xINH だけ。
- PMP の判定は `pmp_pkg::fault(PmpRes, acc, priv)` の 1 か所で、新コアでは `ifu` (取り込み)、`mem_pipe` (load/store/AMO/CBO と prefetch の可否)、`ptw` (PTE の読み書きと walk の終わりの判定) の 5 か所から呼ぶ。PMP の CSR の書き込みは他の CSR の書き込みと同じく nonspec で、後ろを NEXT_PC で流し直す。TLB は PMP の結果を持たない。旧コアの `pmp_check`/`pmp_range_check` は `tb/test_mmu` だけが使う。
- `seed` (0x015) は無い (decode が illegal にする)。コアにエントロピーの入力は無い。
- spike (`b86c9bba`): PMP があれば常に Smepmp の MML、MMWP、RLB を実装している (今は `mi_csr_warl` が `mseccfg` に ~0 を書いて違いが出るので run_gc の SPIKE_GAPS に入れてある)。`seed` は ISA に Zkr があれば実装し、値は `/dev/urandom` から読む。`mcountinhibit` は TM 以外が書け、CY と IR で mcycle、minstret を止める。`scountinhibit` は `mcountinhibit & mcounteren` を読むが、書き込みは `mcountinhibit = mcounteren & val` で、委譲していない bit を 0 にしてしまう (仕様は委譲していない bit を変えない)。
- テスト: riscv-tests に `rv64uzbkb`、`rv64uzbkx` がある (今は作っていない)。ACT (pin `8b9ddedc`) には Zbkb、Zbkx、Zknh、Zkr (priv) の suite があり、Sm の suite は `mcountinhibit` の CY/TM/IR を読み書きする。Smepmp の test は無い (生成器は Sail 0.16 が MML を持たないので MML/MMWP/RLB を 0 にしている)。golden lockstep の旧コアはどれも持たない。

#### 決定と選んだこと

- 構成定数は足さない。§1 の決定 (構成定数で入れ、開発中の既定は今の挙動) は M1〜M3 の機構のためで、M4 は §8 の決定どおり最初から既定で on にする。B や Zicond と同じく ISA の一部として常に入れる。既存のソフトウェアはどれも使わないので、ゲートのサイクル数は変わらない見込み (各手順で確かめる)。
- エントロピー源は SoC に 1 本の入力 (`i_es_valid`、`i_es_data` 16 ビット、`o_es_ready`) とし、SoC の中で空いている hart の buffer へ round-robin で配る。各 hart は 16 ビットの buffer を 1 つ持つ。入力をつながなければ `seed` は常に WAIT を返す。BIST と DEAD は返さない (源の健全性検査は SoC 側の責任とし、状態の入力は足さない)。
- `seed` の読みは `csrrw` の issue のとき (CSR の op は nonspec なので ROB の先頭) に buffer を見て、有効なら {ES16, 値}、空なら {WAIT, 0}。commit の書き込みで buffer を空にする (WAIT を読んだ後に buffer が埋まっていても空にする。同じ値を 2 度返さないことを優先し、1 語を捨てうる)。
- Linux の DTB とファームウェアは M4 では変えない (ISA 文字列に新しい拡張を足さず、`mseccfg.SSEED` も立てない)。Linux 7.1 は DT に Zkr があると KASLR の種に `seed` を読む。【決定】(2026-12-09、ユーザ) Zkr を DTB に出さないのは M5 までのつなぎで、最終の形ではない。M5 で OpenSBI 経由の 7.1 AIA の boot の DTB に Zkr を足し (OpenSBI が `mseccfg.SSEED` を立てる)、その boot の harness に決まった列を出すエントロピー源 (LFSR など) を置いてサイクル数を再現できるようにする。5.15 の段 (lockstep など) は golden に結びつくので Zkr を出さない。

#### 手順

1. **Zbkb、Zbkx、Zknh。** AluOp を 7 ビットにし、PACK、PACKH、PACKW、BREV8、XPERM4、XPERM8、SHA256SIG0/1、SHA256SUM0/1、SHA512SIG0/1、SHA512SUM0/1 を足す (ZEXT_H は PACKW に畳む)。どれも 1 サイクルの ALU の op で、データに依らない時間 (Zkt) を保つ。decoder の OP (funct7 0000100、0010100)、OP-32 (packw)、OP-IMM (funct3 001 の funct7 0001000、funct3 101 の brev8) を足す。
2. **書ける `mcountinhibit` と `scountinhibit`。** CY、IR、HPM3〜31 を書けるようにし (TM は 0)、立っている bit のカウンタは増えない。Sscofpmf の overflow は増分のときだけなので、止めている間は起きない。`scountinhibit` は menvcfg.CDE のとき、`mcounteren` の立っている bit だけが `mcountinhibit` の別名で、他は 0 を読み、書き込みは委譲した bit だけを変える (仕様どおり。spike は委譲していない bit を落とすので、そこを試すテストは GC の SPIKE_GAPS に入れる)。
3. **Smepmp。** `mseccfg` の MML (bit 0)、MMWP (1) は 1 だけ書ける (リセットまで)。RLB (2) は「どれかの pmpcfg に L が立っていて RLB が 0」の間は 0 から変えられない。RLB が 1 の間は L の立った pmpcfg と pmpaddr も書ける。MML が 1 で RLB が 0 のとき、L が立ち X が立つか RW = 01 の (RWX = 111 を除く) pmpcfg のバイトの書き込みは無視する。MML のときは RW = 01 を落とさない。`pmp_pkg::fault` に MML と MMWP を渡し、Smepmp の許可の表 (spike の `access_ok` と同じ) と、一致しないときの規則 (M だけが許され、MMWP なら M も拒否、MML なら M の実行も拒否) にする。コアの `o_pmp` の隣に 2 ビットを足して 5 か所の呼び手へ配る。`mi_csr_warl` の `mseccfg` の確かめを直し、SPIKE_GAPS から外す。
4. **Zkr。** `seed` (0x015) を `csr_exists` に足し、decode で読みだけの命令 (csrrs/csrrc で rs1 = x0、csrrsi/csrrci で uimm = 0) は illegal、S は SSEED、U は USEED が無ければ illegal、V = 1 は SSEED があり書く命令なら virtual instruction、他は illegal (spike と同じ)。`mseccfg` の USEED (bit 8)、SSEED (bit 9) を書けるようにする。コアに `i_es_valid`、`i_es_data`、`o_es_ready`、SoC に上の round-robin の配り手を足す。`arch_soc_harness` と `boot_soc_harness` に決まった列を出す LFSR の源を置く (他の harness は源なし、WAIT)。cosim は 0x015 の読みを DUT の値にする (`CsrKind::DutValued`)。
5. **ACT と仕上げ。** `heliodor.yaml` (拡張の宣言、`COUNTINHIBIT_EN`) と `sail.json` (Zbkb、Zbkx、Zknh、Zkr、mcountinhibit) をまとめて直し、ACT の ELF を作り直し、GA を W2/W4 で回す。旧コアが持たない suite と test は `lockstep=0` (`GOLDEN_OFF_*` か `golden_off.list`) にし、GL-C の final を取り直す。`heliodor.yaml` の拡張の宣言は cosim の spike の ISA 文字列にもなるので、手順 1〜4 で宣言だけを先に足す (ELF は手順 5 で 1 回だけ作る)。README、book (ISA の一覧、SoC の端子) を直し、節目のゲートを全部回す。

#### 検証

- 手順 1: riscv-tests の `rv64uzbkb`、`rv64uzbkx` を作って `m2_scalar.list` に足す (旧コアが持たないので lockstep=0)。directed の `m4_zkn.S` (Zknh の 8 つ、brev8、xperm4/8 の範囲外の index、pack 系の符号拡張、zext.h が packw と同じ値) の期待値は Python の参照実装で作る。
- 手順 2: directed の `m4_cntinh.S`: 各 bit を立てて mcycle、minstret、hpm (命令の event) が止まり、落とすと動くこと、TM が 0、CSR の書き込みと inhibit の組、CDE と mcounteren を変えたときの `scountinhibit` の読み書きと VS からの virtual instruction。
- 手順 3: directed の `m4_smepmp*.S`: MML と MMWP はリセットまで落とせないので、RLB と lock の規則 → MML の表 (16 通りの LRWX × M と S/U × R/W/X) と一致しないときの規則 → MMWP の順に 1 本に並べるか、分けた image にする。pmpcfg の書き込みの制限、HLVX、PTW の PTE の読みも確かめる。
- 手順 4: directed の `m4_seed.S`: M、S、U、VS、VU と SSEED/USEED の組の trap、OPST、続けて読んだ値が違うこと、源の無い harness で WAIT になること。
- どの手順も、新しい directed test と riscv-tests は spike との cosim (`run_gc.py`) でも回す。ゲートは §7.1 と同じ手順ごとの組 (既定の試験を test_w2_、test_w4_、残りに分けて、lockstep、hvlinux_aia、N=2)。手順 5 の後に節目のゲートを全部回す。

#### 手順 1 の設計と結果 (2026-12-09)

- `alu_pkg::AluOp` を 7 ビットにし、`exec_port` の切り出しを uop 全体に直した。ZEXT_H を PACKW に畳み (zext.h は rs2 = x0 の packw)、PACK、PACKH、BREV8、XPERM4、XPERM8 と Zknh の 8 つを足した。どれも `fu_alu` の 1 サイクルの組合せで、分岐もデータに依る待ちも無い (Zkt)。sha256 の 4 つは 32 ビットの結果を符号拡張する。xperm8 は index の上位 5 ビットが 0 でなければ 0、xperm4 は 16 個の nibble の表引きなので範囲外が無い。
- decoder: OP-IMM funct3 001 の funct7 0001000 で rs2[4:3] = 0 が Zknh (rs2[2:0] で 8 つ、他の rs2 は illegal)、funct3 101 の imm `0110100_00111` が brev8。OP の funct7 0000100 (funct3 100 pack、111 packh) と 0010100 (funct3 010 xperm4、100 xperm8) を足した。OP-32 の funct7 0000100 funct3 100 を packw にした (rs2 = x0 は従来の zext.h と同じ値)。
- テスト: riscv-tests の `rv64uzbkb` (brev8、pack、packh、packw)、`rv64uzbkx` (xperm4、xperm8) を `test/riscv-arch-test/Makefile` に足して hex を作った。設計では `m2_scalar.list` に足すとしたが、M4 の試験は新しい `test/gates/m4.list` にまとめた (W2/W4 の wrapper は `tb/test_{w2,w4}_{rv64uzbkb,rv64uzbkx,m4probe}.veryl`、全て lockstep=0)。directed の `m4_zkn.S` (Zknh の 8 つ、brev8、xperm4/8 の範囲外、pack 系の符号拡張、zext.h が packw と同じ値、rs2 = 8 の Zknh の符号が illegal) の期待値は Python の参照実装で作った。`heliodor.yaml` に Zbkb、Zbkx、Zknh を宣言し、cosim の spike の ISA 文字列にも入る。`run_gc.py` の既定の list に m4 を足した。
- 結果: 新しい試験は W2/W4 で合格、spike との cosim (m4.list) は 7/7。lockstep 10,244,837 (hash 60e504ab77211f61)、hvlinux_aia 14,821,653、N=2 13,793,079 (hash 780611303bce6149) はどれも変わらない (`fell_back` 0)。既定の suite は 918 / 0 (W2 412、W4 406、残り 100) で、新しい 14 本を除く 904 本は変更前の `a52f0301` と出力の全行が一致した (`fell_back` 0)。

#### 手順 2 の設計と結果 (2026-12-09)

- `csr.veryl` に 32 ビットの `cnt_inh` (リセット 0) を足した。`mcountinhibit` の書き込みは bit 1 (TM) を落とす。`mcycle`、`minstret`、`mhpmcounterN` の増分を `cnt_inh` の bit 0、2、N で止める (CSR の書き込みは止めない)。Sscofpmf の overflow は増分のときだけ立つので、止めている間は起きない。
- `scountinhibit` (menvcfg.CDE と `mcounteren` の判定は既存の Smcdeleg の decode のまま) は `cnt_inh & mcounteren` を読み、書き込みは `mcounteren` の立っている bit だけを変える。
- `heliodor.yaml` の `COUNTINHIBIT_EN` を TM 以外 true にした。cosim の `inhibit_skip` は yaml と spike の差から作るので 0 になり、`mcountinhibit` も比べるようになった。
- テスト: `m4_cntinh.S` (全部止めて mcycle、minstret、hpm3 (event 5、メモリポートの受け付け) が動かない、止めたままの minstret の書き込みは入る、落とすと動く、IR だけ止める、`scountinhibit` の読みと書き)。`m4_scntinh.S` は委譲していない bit を `scountinhibit` の書き込みが変えないこと (仕様どおり) を確かめる。spike は落とすので run_gc の SPIKE_GAPS に入れた。既存の `mi_csrind.S` は `scountinhibit` に ~0 を書いて 0 を読むことを期待していたので、仕様の値 0xfffffffd に直し、後で `mcountinhibit` を 0 に戻す。設計で挙げた VS からの virtual instruction は既存の Smcdeleg の decode のままで、新しい試験は足していない。
- 結果: cosim は m4.list 8/8 (m4_scntinh を除く)、miprobe 11/11。3 つの boot のサイクル数と hash は手順 1 と同じ (`fell_back` 0)。既定の suite は手順 4 の後にまとめて回した (手順 4 を見よ)。

#### 手順 3 の設計と結果 (2026-12-09)

- `pmp_pkg` に `PmpSec {mml, mmwp}` を足し、`fault(r, acc, priv, sec)` にした。MML が 0 なら従来の判定のまま。MML が 1 なら、LRWX = 1111 は全モードの読みだけを許す。RW = 01 の共有の組 (L と X で 4 通り) は Smepmp の表のとおり、他は「L が立つ entry は M だけ、L の無い entry は S/U だけ」に RWX を当てる。一致する entry が無いときは、M だけが許され、MMWP なら M も拒否し、MML なら M の実行も拒否する。spike の `access_ok` と同じ規則。`pmp_range_check` (旧コアの tb 用) は 0 を渡す。
- `csr.veryl` は `o_pmp_sec` を出し、`heliodor_core` が `ifu`、`mem_pipe` (4 か所)、`ptw` (5 か所) の `i_pmp_sec` へ配る。`mseccfg` の書き込みは `legal_mseccfg` に集めた。PMM は従来どおり。MML と MMWP は 1 だけ書け、RLB はどれかの pmpcfg に L があり RLB が 0 なら 0 のまま。L のある entry の判定は 16 ビットのベクタの OR で取り、順に舐めるアキュムレータにはしない。RLB が 1 の間は L のある pmpcfg と pmpaddr も書ける。MML が 1 で RLB が 0 なら、L があり X が立つか RW = 01 の (RWX = 111 を除く) pmpcfg のバイトを書かない (`pmpcfg_denied`)。MML のときは `legal_pmpcfg` が RW = 01 を残す。
- テスト: `m4_smepmp.S` は RLB → MML の表 (LRWX の 16 通り × M と S × R/W/X、期待値は Python の参照から) → 一致しない番地 (MML、M の R/W は許され X と S は拒否) → RLB を落とした後の RLB と pmpcfg の書き込みの規則 → MMWP の順に 1 本に並べた。`mi_csr_warl.S` の `mseccfg` に ~0 を書く確かめは MML と MMWP を除いた値を期待し、spike と一致したので SPIKE_GAPS から外した。`heliodor.yaml` に Smepmp を宣言した (spike は PMP があれば常に MML などを持つが、ISA 文字列もそろえる)。既存の PMP の試験 (`mv_hlvx_pmp`、`mv_pmp_off`、`mv_pmp_span`、`mv_pmpcfg_rw`、b21、b35、`rv64mi/pmpaddr`、`v_vpmp`、`dm_pmp_lock`) は W2/W4 で合格した。HLVX と PTW の PTE の読みを MML の下で見る専用の試験は作っていない (判定は 1 つの `fault` を通る)。
- 結果: cosim は m4.list (W2/W4) と miprobe が全て合格。3 つの boot のサイクル数と hash は手順 1 と同じ (`fell_back` 0)。既定の suite は手順 4 の後にまとめて回した。

#### 手順 4 の設計と結果 (2026-12-09)

- decode (`rename/decode.veryl`): `seed` を `csr_exists` に足した。`csrrw` 以外で書かない形 (rs1 = x0、uimm = 0) は illegal。V = 0 の S は `mseccfg.SSEED`、U は USEED が無ければ illegal。V = 1 は SSEED があれば virtual instruction、無ければ illegal (書かない形は V に依らず illegal)。`DecCsr.seed` に {SSEED, USEED} を足した。
- csr: `mseccfg` の bit 8、9 を書けるようにした (`MSECCFG_WMASK`)。16 ビットの buffer (`es_v`、`es_buf`) は、空のときに `i_es_valid` の語を取る (`o_es_ready` = 空)。`seed` の読みは buffer が有効なら {ES16, 語}、空なら WAIT (0x4000_0000)。commit の `seed` の書き込みで buffer を空にする。BIST と DEAD は返さない。
- SoC: 入力 `i_es_valid`、`i_es_data`、出力 `o_es_ready` を足した (つながなければ valid が 0 で、`seed` は常に WAIT)。配り手は round-robin の指し先 1 つで、指した hart が取るか満ちていれば次の hart へ進む。コアの端子は `heliodor_core_w2/w4` を通す。
- harness: `tb/es_lfsr.veryl` (16 ビットの Galois LFSR、x^16 + x^14 + x^13 + x^11 + 1、リセット値 0xACE1、取られるたびに進む) を `arch_soc_harness` と `boot_soc_harness` に置いた。`gdb_soc_harness` と `spec_soc_harness` は源なし。boot の harness に源があっても、5.15 の段のソフトウェアは `seed` を読まず (`mseccfg.SSEED` も立てない)、LFSR は 1 語目を buffer に入れた後は止まるので、サイクル数は変わらない。
- cosim: 0x015 の読みは DUT の値を spike に入れる (`CsrKind::DutValued`)。trap の判定は spike が自分で行うので、legality は比べられる。`heliodor.yaml` に Zkr を宣言した。
- テスト: `m4_seed.S` は M の `csrrw` が 64 回以内に ES16 を返し、どの読みも WAIT か ES16 で他の bit が 0、続く 2 語が違うこと。M の `csrr` が illegal。SSEED/USEED が 0 の S、VS、U が illegal。両方を立てると `mseccfg` に読め、S と U は ecall まで進み、VS は virtual instruction、S の `csrr` は illegal。`mi_csr_warl.S` の `mseccfg` の期待値に SSEED と USEED を足した (0x300000304)。源の無い harness で WAIT になることは directed では見ていない (`gdb_soc_harness` の上に試験が無い)。
- 結果: `m4probe` (5 本) と `mi_csr_warl` は W2/W4 で合格。cosim は m4.list が W2/W4 とも 10/10 (m4_scntinh を除く)、miprobe 12/12。lockstep 10,244,837 (hash 60e504ab77211f61)、hvlinux_aia 14,821,653、N=2 13,793,079 (hash 780611303bce6149) は変わらない (`fell_back` 0)。既定の suite (手順 2〜4 をまとめて) は 926 / 0 (`fell_back` 0)。変更前の `a52f0301` と共通の 904 本のうち、出力が違うのは期待値を直した `mi_csr_warl` と `mi_csrind` (W2/W4) の 4 本だけで、どれも合格。`veryl check` は警告ゼロ。

#### 手順 5 の設計と結果 (2026-12-10)

- ACT の設定: `sail.json` に Zbkb、Zbkx、Zknh、Zkr を足し、`mcountinhibit` の書ける bit を TM 以外 (0xFFFFFFFD) にした。`heliodor.yaml` の `SSEED_READ_ONLY_ZERO` と `USEED_READ_ONLY_ZERO` を false にした (UDB の検証が Zkr の宣言に要求する)。`gen_suite.py` の `GOLDEN_OFF_SUITE` に `zbk[bx]`、`zknh`、`zkr` を足し (旧コアが持たない)、suite は 3,749 本から 3,800 本になった (新しい 51 本は全て lockstep=0)。
- ACT の作り直しで分かったこと: 共有の `toolchain/sail` は 0.12 で、pin の生成器は 0.16 を要る (`versions.env` の更新はコーディネータ側で行う)。UDB のキャッシュを NFS に置くと、読み取り専用の fd への `flock(LOCK_EX)` が EBADF で落ちるので、`XDG_CACHE_HOME` をローカルディスクに向けて作った。
- GEILEN: M1 から DUT は GEILEN = 1 だが、ACT の宣言は 0 のままで、`hgeie` などを 0 と期待する Sm/H の試験が落ちていた (`a52f0301` で Sm の suite は 42/50)。【決定】(2026-12-09、ユーザ、案 (a)) ACT の側を GEILEN = 1 にする。`heliodor.yaml` の `NUM_EXTERNAL_GUEST_INTERRUPTS` を 1、`MIDELEG_DELEGATABLE` の bit 12 (SGEI) を true、`sail.json` の `geilen` を 1 にした。GEILEN > 0 では `check_defines.h` が `RVMODEL_SET_GUEST_EXT_INT` と `RVMODEL_CLR_GUEST_EXT_INT` を要るので、`rvmodel_macros.h` に IMSIC のゲスト用ファイルへの MSI で作った (SET は hstatus.VGEIN を指定の番号にして vsiselect で eidelivery と eie の bit 1 を立て、ゲスト用ファイルの seteipnum_le へ 1 を書く。CLR は vstopei を書いて claim する)。pin の試験はこれらを呼ばず、Sail も IMSIC を持たないので、`m4_sgei.S` (`m4probe`、lockstep=0) で直接確かめた。この試験の cosim は、run_gc の arch の map が spike に IMSIC を与えず hstatus.VGEIN が 0 のままなので、SPIKE_GAPS に入れた。
- 全ての image が変わったので、GL-C の final (47 個、714 行) を golden (`4db557ab`) で取り直し、golden は 714/714 を受理した。
- 結果 (GA、3,800 本):

| | W2 | W4 |
|---|---|---|
| GEILEN = 0 (M4 の変更のみ) | 3,782 (GL-C 714/714) | (回さない) |
| GEILEN = 1 | 3,790 (GL-C 714/714) | 3,790 |

  GEILEN = 1 で通った 8 本は Sm/H の CSR の読み書き (`hcsr_access`、`hcsr_walk`、`mcsr_access`、`mcsr_walk`、`shadow`) である。残る fail は M4 と関係が無い。W2/W4 共通の 7 本は Sail 0.16 が判定できないもので、Sscsrind の `vucsr_00`、VU からの `hvictl`、`stopi`、`vstopi` (AIA では virtual instruction、Sail は illegal を期待) の `vucsr_02/04/05`、`mstateen0`/`hstateen0` の AIA と IMSIC の bit (58、59) を立てる `smstateen/01、02`、`ssstateen/02`。他に `mtime` を書く `mcsr_cntr_00`、W2 は Zkt の timing の 2 本、W4 は trigger の数を 2 と期待する Sdtrig の 2 本。book と README の数字を直した (前の 3,745/3,749 は M1 の AIA より前の値だった)。
- cosim: `heliodor.yaml` の GEILEN を 1 にしたので、run_gc の AIA 以外の map (arch、boot、ras) でも spike が GEILEN 1 になり、PLIC 構成の試験 (`io_plic`、`mi_csr_warl`、`mv_mei_modes`) で `mideleg` の bit 12 (SGEI、GEILEN > 0 で読み 1) が食い違った。DUT は IMSIC の無い構成で GEILEN が 0 なので、cosim は AIA の map のときだけ GEILEN を持つようにした (`f0aa3018`)。DEFAULT_LISTS の cosim は W2/W4 とも 378/378。
- 節目のゲート (`e67dacf8`、cosim の直しは RTL に関係しない。全て合格、`fell_back` 0): 既定の suite は 931 / 0 (`f3e2c3ec` の 907 と M4 の 24)。値は全て M3 手順 6 (§7.1) と同じ。lockstep 10,244,837 (hash 60e504ab77211f61)、N=1 10,244,783、N=2 13,793,079 (hash 780611303bce6149)、N=4 18,883,732、N=4 ioload 20,691,749、litmus 4,340,781、litmus ioload 4,419,879、hvlinux 14,186,311、hvlinux_aia 14,821,653、71a N=1 15,024,978、71a N=2 26,576,393、71io N=1 22,448,648、71io N=2 29,716,715。W4: N=2 12,171,147、N=4 16,862,517、litmus 4,299,521、hvlinux 12,167,835、hvlinux_aia 12,656,678、71a N=1 12,825,694、71a N=2 32,604,449、71io N=1 18,532,323、71io N=2 35,952,954。

## 9. M5 標準ブート (概要)

【決定】(2026-12-08、ユーザ) M4 の直後、周波数を上げるフェーズの前に行う。理由: M4 の Smepmp と `mcountinhibit` は OpenSBI が使う機能で、使う側で確かめると検証が閉じる。M4 の後は ISA が増えないのでやり直しが無い。周波数のフェーズでパイプラインを組み替える前に、自作のファームウェアが通らない経路 (PMP の設定、HSM の停止と再開、SBI PMU、ドメイン) をゲートに持っておける。

- ゲートにするもの: OpenSBI の generic platform (`fw_dynamic` か `fw_jump`) から Linux 7.1 (AIA の構成) を N=1 と N=2 で起動する。DTB は今の 7.1 AIA のものをもとにする。
- 一度だけ確かめるもの: U-Boot か EDK2 を挟んだ起動 (初期化の cycle 数が多い見込みなので常設のゲートにはしない。測ってから決める)。
- Zkr (2026-12-09、ユーザ、§8.1): OpenSBI 経由の 7.1 AIA の boot の DTB に Zkr を足し、OpenSBI が `mseccfg.SSEED` を立てて Linux が KASLR の種に `seed` を読む。その boot の harness には決まった列のエントロピー源を置き、サイクル数を再現できるようにする。5.15 の段は Zkr を出さない。
- 確かめること: Smepmp の検出と使い方、SBI PMU を使った `perf stat`、HSM の hart の停止と再開、RNMI と RERI の扱い (OpenSBI に RAS のドライバが無ければそのことを記録する。M3 の自作ファームウェアの処理を移すかもここで決める)。
- ゲートの入れ替え (2026-12-08、ユーザ): 5.15 の段 (lockstep、N=1、N=2、N=4、hvlinux) は入れ替えない。lockstep の golden はファームウェアを含む image に結びつき、cycle 数は長い履歴を持つ比較の基準だから。既定の SoC 構成に対応する 7.1 AIA の boot (`test_soc_71a_*` の N=1、N=2) は OpenSBI 版に置き換え、ゲートの本数は増やさない。71io と hvlinux_aia を OpenSBI 版にするかは M5 の中で決める。OpenSBI で増える cycle 数を先に測り、大きければ N=1 だけを OpenSBI 版にするなどで調整する。
- 5.15 の段の置き換え (2026-12-08、ユーザ、上の「入れ替えない」を改める): spike との cosim を 7.1 AIA (OpenSBI) の起動の全体に広げ (デバイスの読み値の合わせ込みと長い起動の速度が課題)、それを Linux の起動の照合にできたら、主の段 (N=1、N=2、N=4、hvlinux) を 7.1 AIA と OpenSBI に移し、5.15 の段、golden lockstep の 5.15 の image、5.15 のための PLIC と `RNMI_EN` 0 の固定を外す。理由: 5.15 は既定の SoC 構成を通らず、ファームウェアの hex は今の `.S` から作れない (古い toolchain の image にバイナリパッチを当てたもの) ので M5 の変更を入れられない。5.15 を残す理由は Linux の起動を命令単位で照合する唯一のゲートであることなので、代わりの照合ができるまでは残す。Phase 18 で cycle 数の基準はどのみち変わるので、その前に移せば基準の取り直しが 1 回で済む。
- 6.6 (2026-12-08、ユーザ): 照合にも既定の構成にも関わらないので外す (試験、hex、performance の表)。M3 手順 2 の後に行う。
- M5 の後半 (2026-12-10、ユーザ): M5 は標準ブートへの移行なので、5.15 の段を外すこと、重複した試験の整理、71v の 71s への統合も M5 の最後に行う。基準の取り直しは M5 の節目の 1 回で済ませる。手順は次のとおり。
  1. 手順 5: 71a のゲートを 71s に置き換える。71a の試験 (W2/W4 の N=1、N=2)、hex、DTS、`build.sh` の分岐を外し、W4 の 71s の試験を足す。71a の対照の測り直しはしない (手順 1 の値を記録に残す)。W2 の 7.1 の重複した試験 (`test_w2_linux_boot_71`、`_71v`、`test_w2_smp_linux_boot_71_2hart`、`test_soc_71*` と同じ中身) も外す。
  2. 手順 6: U-Boot を挟んだ起動 (`71u`) を一度だけ確かめる。
  3. 手順 7: 71io と hvlinux_aia を OpenSBI に移すかを決める。決定 (2026-12-10、ユーザ): 71io は OpenSBI に移す (DMA エンジンの M のページは OpenSBI のドメインの設定で S から隠す)。手順 10 で自作の Linux 用ファームウェア (`linux_boot_fw.S` とその hex への patch のスクリプト) を外せる。hvlinux_aia は自作のファームウェア (`hvfw`、`hv`) のままにする (確かめたいのは 2 段の MMU とゲスト用の割込みファイルで、起動の経路に関わらない)。手順 10 で PLIC の `hvlinux` を `hvlinux_aia` に一本化する。
  - 手順 8 の PMP (2026-12-10、ユーザ): heliodor は PMP の CSR を 16 本だけ持ち、`pmpaddr16..63` と `pmpcfg4..15` は trap する。priv 1.12 は 0、16、64 本のどれも許し、ACT の Sail の設定 (count 16) とも合うので RTL は変えない。64 本を持つ spike との差は cosim の側で吸収する。
  4. 手順 8: spike との cosim を 71s の起動の全体に広げ、5.15 の golden lockstep に代わる命令単位の照合にする。最初に見込みを調べる (spike の AIA、デバイスと `seed`、RERI の読み値の合わせ込み、長い起動の速度)。見込みが無ければ、照合なしで 5.15 を外すか、照合のために 5.15 だけ残すかをその時点で決める。
  5. 手順 9: 主のゲート (N=1、N=2、N=4、hvlinux) を 71s に移す。hvlinux のゲストは 71s のカーネルにする。
     手順 10 の下調べ (2026-12-11) で、外す前に受け皿が要るものが分かった。手順 9 で次を作る。
     - 5.15 の N=4 と、その DMA 負荷版: 71s の 4 hart の DTS と `test_soc_71s_smp_linux_boot_4hart` (W4 も)、その上の DMA 負荷版 (Linux が使わない DRAM の範囲に書く)。着手済み (`phase17/n4s`)。
     - hvlinux のゲスト: 今は 71 の Image で、71 を外すと作れない。71s のカーネルに移し、ゲスト用の `/init` を別に置く (hotplug、PMU、RERI の検査はゲストでは動かない)。ゲストの CBO の回数と hvlinux のサイクル数は変わる。
     - Verilator の照合: 5.15 のラッパーを外すと SMP の起動の NBA 照合が無くなるので、71s の N=2 と N=4 のラッパーを作る。
     - `boot_soc_harness` の既定のイメージ (5.15、PLIC、`RNMI_EN` 0) に頼る試験 (`test_soc_linux_boot_harness`、`test_cboot_w2/_w4`、`test_axi_gm` の gm_lockstep) を、明示の指定に直すか外す。
     - `fire_matrix.txt` で 5.15 の起動だけで発火するイベント (28 件以上) が、71s の起動で発火するかを確かめる。
     `boot_soc_harness` の既定値 (2026-12-11、ユーザ): 手順 10 で既定のイメージ (`FW_HEX`、`DRAM_HEX`) を空にし、ROM を使うのにイメージの指定が無い試験は elaboration で止める。`IRQ_ARCH` PLIC、PMA の `MAP_BOOT`、`RNMI_EN` 0 の既定は、イメージを使わない試験 (litmus など約 50 本) の基盤として残す。既定を SoC と同じ AIA に揃えるなら手順 11 の改名と一緒に行う。
     手順 10 で決めたとおり、golden lockstep (5.15 N=1) は手順 8 の 71s の spike cosim に置き換え、71v は 71s に統合する (V ありのカーネルと vector の自己試験を `/init` に入れる)。
  6. 手順 10: 5.15 の段 (試験、golden lockstep の image、PLIC と `RNMI_EN` 0 に固定した試験、5.15 の重複した試験)、71 の系統を外し、71v を 71s に統合する (V ありのカーネルと vector の自己試験を `/init` に入れる)。
  7. 手順 11 (2026-12-10、ユーザ): 命名の整理。手順 10 の後、基準と文書を書く前に行い、最終の名前で 1 回だけ書く。対象: イメージと系統 (`71s`、`71io`、`71u` から、カーネルの版を名前から外す)、試験 (`test_soc_*`、`test_w2_*`、`test_w4_*` の混在と語順を 1 つの規則に揃える)、hex、DTS、`/init`、kernel の fragment、harness と地図と定数 (`boot_soc_harness`、`test_soc_linux_boot_harness`、`MAP_BOOT_AIA_RAS` など、5.15 の段のためだけの parameter)、Verilator のラッパー、`test/gates` のリストと生成器。最初に命名規則の案 (対応表) を作ってユーザが決め、置き換えは機械的に行い、動きは変えない。既定の試験と名前を変えた長い試験のサイクル数が手順 10 と一致することで確かめる (手順 12 の全ゲートと兼ねる)。
     命名の決定 (2026-12-11、ユーザ): 試験は `test_<core>_<対象>[_<変種>]_n<hart 数>` (core は `w2`/`w4` を必ず書き、`test_soc_` はやめる。hart 数は 1 でも `n1`)。系統はカーネルの版を名前から外し、`linux` (今の 71s)、`io` (71io)、`uboot` (71u)、`guest` (hv のゲスト) とする。cosim は `test_cosim_<core>_...` (`spike_` を外す)。ファイルは系統名と hart 数で付け、DTS と config の `heliodor_` を外す。対応表の案は手順 10 の結果で直してから適用する。
     カーネルの版を上げる時期: フェーズの途中では上げず、フェーズの区切り (基準をどのみち取り直す時) に、その時点の最新の安定版へ上げる。RISC-V の対応は新しい版ほど進んでいるため、LTS ではなく最新を選ぶ (2026-12-11 ユーザ)。
     カーネルの版を上げるとき: 名前は変えない。版は `build.sh` の 1 か所 (`KERNEL_TAG`) にだけ書き、book の running-linux に記す。手順は、(1) `KERNEL_TAG` を上げ、土台の snapshot (`kernel_base.config`) を新しい版で olddefconfig して作り直す、(2) fragment を当てた結果を `build.sh` の設定の検査 (必須の CONFIG の一覧) で確かめる、(3) heliodor 用のカーネルの patch (`linux-reri.patch`、`linux-dma.patch`) を新しい版に当て直す。`build.sh` の `VDSO_GETRANDOM` を切る書き換えは、外してビルドが通るかを確かめる。通らなければ、カーネル設定を `-O2` (`CC_OPTIMIZE_FOR_PERFORMANCE`) に変えて書き換えをなくすことを、基準の取り直しと合わせて検討する (2026-12-11 ユーザ)。V の位置の揃っていないアクセスの速さの測定を止めている設定 (`CONFIG_RISCV_SLOW_VECTOR_UNALIGNED_ACCESS`、測定の関数が `__init` のまま kthread で走る不具合 CVE-2026-80688 の回避) は、修正の入った版なら外して測定を戻す、(4) 全イメージを作り直し、全ゲートで `/init` の検査が通ることを確かめて、サイクル数の基準を取り直す。新旧の版を比べたいときは、`KERNEL_TAG` を指定して別の build ディレクトリに一時的に作り、試験としては残さない。
  8. 手順 12: 全てのゲートを回して基準を取り直し、book、CLAUDE.md、README を直す。
  ゲートの回し方 (2026-12-11、ユーザ): 手順 5〜9 の branch を `phase17/m5` にまとめ、手順 10 の直前に軽い確認 (suite、lockstep と N=2 の hash) を 1 回だけ回す (旧来の基準が使える最後の機会)。手順 10 と 11 の途中ではゲートを回さず、手順 12 の全ゲート 1 回で確かめて新しい基準を取る。文書は手順 12 で 1 回だけ書く。71s の N=4 の DMA 負荷版と W4 N=4 は、V ありのカーネルが入ってから流す。

#### 手順 1 の設計と結果 (先行、2026-12-10)

branch `phase17/m5` (`f3e2c3ec` から、worktree `.wt/p17m5`)。既存のゲートは置き換えていない。

構成:

- OpenSBI は v1.9 (`cbf9f673`、着手時点の最新リリース) に pin した。`build.sh` の `OPENSBI_TAG` に書き、`test/linux/src/opensbi/` (gitignore) に clone する。generic platform の既定の defconfig で `FW_DYNAMIC=y FW_TEXT_START=0x80000000`、linux-gnu の toolchain (GCC 16) で作る。
- `build.sh 71s`: ROM は前段 (`test/linux/fw/opensbi_prestage.S`、全 hart が走る) だけにした。前段は MDT を下ろして NMIE を立て、`a0` = hartid、`a1` = DTB、`a2` = ROM の中の `fw_dynamic_info` (次の段 0x80200000、S、boot_hart 0) で OpenSBI に飛ぶ。RNMI と RNMI 例外のベクタは 0x3f00 と 0x3f80 に置き、71a と同じく記録して x3 = 0xEC/0xED で止まる。DRAM は OpenSBI 0x80000000、カーネル 0x80200000 (Image の text_offset)、DTB 0x80600000 (カーネルの image_size 0x201000 の後ろ、OpenSBI が DTB をその場で広げる余地を残す)。
- カーネルは 71a の Image を `linux_dram_71a.hex` から取り出して使う。比較をファームウェアの差だけにするため。この Image は古い toolchain (elf GCC 14.2、binutils 2.43) で作られ、今の `build.sh` では同じものにならない (IKCONFIG の塊も入っていない)。`KERNEL_IMAGE` で別の Image を渡せる。
- DTB (`heliodor_71s.dts`、`_2hart`): 71a のものに APLIC の M ドメイン (0x0C000000、`riscv,children` と `riscv,delegation = <&aplic 1 31>`、`msi-parent` は M の IMSIC) と IMSIC の M ファイル (0x24000000、`interrupts-extended` は 11) を足した。OpenSBI は M の節を `status = "disabled"` にしてから渡し、APLIC の委譲も DTB どおりに行った。msiaddrcfg は lock を読むので OpenSBI は書かない。メモリは 71a と同じ 32 MiB − 8 KiB。
- 終了の検出: OpenSBI の SRST は syscon-poweroff (DTB の `syscon@81ffe000`、offset 8、value 1) で 0x81FFE008 に 1 を書く。試験は `PASS_BY_X3` 0、`TOHOST_PA` 0x81FFE008 で、この store を tohost として合格にする。N=2 では SRST を呼んだ hart がこの store をするので、`boot_soc_harness` に `PASS_ANY` (どの hart の合格でも終わる) を足した。既定は 0 で、既存の試験の出力は変わらない。
- 試験: `test_soc_71s_linux_boot` (N=1) と `test_soc_71s_smp_linux_boot_2hart` (N=2)、どちらも `#[ignore]`、W2、`RNMI_EN` 1、`MAP_BOOT_AIA`。

見つかった問題:

1. フロントエンドの予測の訂正の抜け (RTL、未修正)。`HELIODOR_CHK` ありでは、71s の boot は全て (W2 N=1、N=2 の hart 1、W4 N=1、バナー無し) "Run /init as init process" の console の書き込みの中で `chk_fetch_stream` の bit 1 (block の連鎖) が立って止まる。W2 N=1 は 21,016,817 サイクル、Verilator でも同じサイクルと同じ chk で再現した。VCD の窓 (21,010,000 から 21,017,500) で見た経過:
   - OpenSBI の `nputs` の block [0x80002010, 0x80002020) の最後の halfword 0x8000201e は 16 ビットの `c.beqz a5, 0x80002082`。
   - この block の予測は exit_foff 7、kind JAL_CALL、target 0x80003044、str 1 で、別の block の古い (alias した) 予測と見られる。
   - extract の検査は exit_ok を通す (`!(e_str && !p.str)` は 16 ビットの exit で真)。V3 で target を 0x80002082 に直して redirect するが、`cp.str` は 1 のまま残る。
   - checker は `c_pred.str` を見て次の block を b_base + FB (0x80002020) と期待し、実際の次の block 0x80002082 と食い違う。

   命令の流れは正しい。`HELIODOR_CHK` を外すと 4 つの boot は全て最後まで走る。ただし訂正後の予測 (`o_pdw.pred`) には誤った str が残り、FTQ と BPU の学習に入る。V4 の逆 (str の予測があるのに exit が最後の halfword の 32 ビットの命令でない) を訂正で外す (`cp.str = e_str` など) のが筋に見える。71a では同じ alias がたまたま起きない。直すまで 71s の試験は既定の定義では合格しない。
2. OpenSBI の HTIF のリセット (DTB で番地を与える `ucb,htif0`) は GCC 16 で壊れる。`htif_system_reset` の無限ループの中の store が volatile でないポインタを通るので、コンパイラが store を消し、`lbu htif_custom; bnez self` の空回りになる。最初の版はこれで "reboot: Power down" の後に止まった。syscon-poweroff に替えて避けた。OpenSBI 側の不具合で、上流に報告できる。
3. OpenSBI の起動は遅い (下の表)。カーネルに入るまで 10,068,918 命令を retire し、W2 で約 6.26M サイクル (IPC 約 1.6) かかる。全命令の retire trace から関数ごとの包含の命令数を取った (Verilator):

| 関数 | 命令数 | 割合 |
|---|---|---|
| `fdt_driver_init_all` | 6,295,950 | 62.5 % |
| `sbi_irqchip_init` | 4,358,757 | 43.3 % |
| `irqchip_aplic_cold_init` | 3,318,412 | 33.0 % |
| `fdt_parent_offset` | 3,168,377 | 31.5 % |
| `generic_final_init` (`fdt_fixups` 19.0 %) | 2,169,991 | 21.6 % |
| `generic_early_init` | 1,333,598 | 13.2 % |
| `sbi_timer_init` | 749,280 | 7.4 % |
| `_bss_zero` | 381,525 | 3.8 % |

libfdt の線形な走査 (`fdt_next_tag` が包含で 80.7 %) が支配的。`fdt_get_node_addr_size` は呼ぶたびに `fdt_parent_offset` で根から辿り直す。APLIC の節を 2 つ解析するだけで 3.3M 命令かかる。DTB 自体は小さい (1 hart で約 2.5 KiB)。次の 2 つは一度だけ測った (いずれも `HELIODOR_CHK` 無し、カーネルに入るまで、16,384 サイクル刻みの probe)。
- バナーと起動時の表示を消す (`fw_dynamic_info` の options の bit 0) と約 0.33M サイクル短い (HTIF の DTB の版で測った)。
- ドライバを使うもの (APLIC、IMSIC、MSWI、mtimer、uart8250) だけに絞った defconfig は約 0.39M サイクル短い。ただし syscon が無いので終われない。

削れるのは数 % で、残りは OpenSBI の generic のコードそのもの。

サイクル数 (`HELIODOR_CHK` 無し。対照の 71a N=1 は `HELIODOR_CHK` 無しでも 15,024,978 で、checker はサイクル数を変えない。fell_back 0):

| boot | 71a | 71s (OpenSBI) |
|---|---|---|
| W2 N=1 | 15,024,978 (instret 12,433,596) | 21,943,343 (+46.0 %、instret 23,608,907) |
| W2 N=2 | 26,576,393 | 24,692,382 (−7.1 %、hart 0 が SRST) |
| W4 N=1 | 12,825,694 | 17,293,210 (+34.8 %) |

W2 N=1 の差 +6.92M サイクルの内訳 (16,384 サイクル刻みの PC の sample):

- OpenSBI の起動からカーネルに入るまで: 約 6.26M。最初にカーネルの PC になる sample は 6,258,688。
- 残り: 約 0.66M。カーネルに入った後の時間は 15.68M で、71a の 15.02M より長い。うち約 0.31M (19 sample) は OpenSBI の中で、earlycon の DBCN、M に残った trap (OpenSBI は illegal instruction と misaligned を委譲せず M で扱う) などの SBI の処理。カーネル側の命令は約 1.1M 増えている (23.61M − 10.07M = 13.54M と 12.43M の比較)。

N=2 が速いのは、71a のファームウェアの HSM の hart_start が uncached の ROM で約 10M サイクルの待ちのループを回す (§7 手順 6) のに対し、OpenSBI は IPI で secondary を起こし、待たないから。hart 1 がカーネルに入るのは 15M サイクル前後 (1M 刻みの probe)。

OpenSBI が見た hart (起動時の表示): priv v1.12、PMP 16 本 (粒度 4 バイト、アドレス 38 ビット)、MHPM 29 本 (0xfffffff8)、debug trigger 2 本。拡張の検出は smaia、smstateen、sscofpmf、sstc、zicntr、zihpm、zicboz、zicbom、svpbmt、sdtrig、svadu、ssstateen。sscofpmf は DTB に書いていないが `scountovf` の probe で見つかった。MIDELEG 0x3666 (LCOFI を含む)、MEDELEG 0xf4b509。SBI の拡張は time、rfnc、ipi、base、hsm、srst、pmu、dbcn、fwft、legacy、dbtr、sse。PMU device は無し (`riscv,pmu` の節が無い)。`Platform HART Protection` は pmp (DTB に smepmp が無く、この branch には M4 の Smepmp も無い)。

調べたこと (v1.9 のソース、実装はしない):

- Smepmp: DTB の isa の文字列 (`smepmp`) でだけ検出し、CSR の probe はしない。検出すると最後の段で、RLB を立てる → M 専用の領域を lock 付きで置く → MML を立てる → 共有と S/U の領域を置く、の順に設定する。MMWP は立てず、RLB は立てたまま。入る時点で MML が 1 だと起動を拒む。PMP は entry 0 を予約し、firmware の text と RW、domain の領域ごとに 1 本使う。16 本あれば足りる。M4 の後に DTB へ `smepmp` を足すだけで使われる。
- SBI PMU: `riscv,pmu` の節の `riscv,event-to-mhpmevent`、`riscv,event-to-mhpmcounters`、`riscv,raw-event-to-mhpmcounters` を読む。節が無いと cycle と instret だけで、汎用のイベントは対応が無く失敗する。カウンタは `mhpmcounter3..31` を読み書きの probe で数える。`mcountinhibit` は初期化で 0xfffffff8 を書き、開始と停止に使う。Sscofpmf は `scountovf` の probe で検出し、LCOFI を mideleg に入れる。Linux に渡す前に `riscv,*` のイベントの property を消す。手順 2 で節を足し、M4 の書ける `mcountinhibit` が要る。
- Zkr: DTB の `zkr` だけで検出する。検出すると `mseccfg.SSEED` を立て `USEED` を下ろし、stack protector の guard を `seed` から作る (ES16 を最大 1,000 回待つ。DEAD で諦める)。BIST や WAIT を返し続けると 1,000 回空回りする。手順 3 で決定的なエントロピー源と合わせる。
- Smrnmi: v1.9 は DTB の `smrnmi` で検出し、platform の `smrnmi_handlers_init` でベクタを設定させてから NMIE を立てる。この hook を持つ platform は無く、generic で `smrnmi` を書くと panic する。ベクタが ROM に固定の heliodor では、hook が何も書かない実装か、ROM のベクタから RAM の handler に飛ぶ仕組みが要る。`fw_base.S` は MDT を無条件に下ろすので Smdbltrp の MDT は OpenSBI が扱う (Smdbltrp の検出は無い)。今回は前段で NMIE を立て、DTB に `smrnmi` を書かない形で動いた。
- RAS と RERI: SSE は実装済みで、RAS のイベント ID (局所と全体、高と低の優先度) は定義されている。ただし登録されているのは double trap と PMU の overflow だけで、RAS のイベントを上げるドライバ、RERI のドライバ、RAS agent (MPXY/RPMI) は無い。M3 の処理を移すなら、RERI の bank を DTB か platform で見つけ、domain の MMIO 領域に入れ、RNMI (高い優先度) から `sbi_sse_inject_event` で SSE の RAS イベントを上げる platform の部分を書くことになる。低い優先度の RAS の割込みは S の APLIC へ直接送るのが簡単。手順 4 で決める。

残したこと: 予測の訂正の抜けの修正 (RTL、ユーザ判断)。HTIF の不具合の上流への報告。71s の試験を `HELIODOR_CHK` ありで通すこと。OpenSBI の起動の短縮 (defconfig を絞る、バナーを消す、OpenSBI に手を入れる、のどれを取るか) は、置き換えの段 (手順 5) の前に決める。

#### 手順 2、3 の準備 (2026-12-10)

branch `phase17/m5` を `phase17/strfix` (`a63e708f`、M4 と 6.6 の削除と予測の訂正の抜けの修正を含む) の上へ移した。`build.sh` の衝突は 6.6 を除いた形で解いた。編集だけで、カーネルの build と起動はまだしていない。

- DTB (`heliodor_71s*.dts`): isa に `zkr`、`smepmp`、`sscofpmf` を足した。Sscofpmf は RTL にある (`csr.veryl`: `scountovf`、mhpmevent の OF と MINH、SINH、UINH、VSINH、VUINH、LCOFI の 13 番)。`smrnmi` は書かない (v1.9 は platform の hook が無いと panic する)。
- `riscv,pmu` の節: コアの HPM イベントのバス (`heliodor_core.veryl` の `hpm_ev`、mhpmevent の選択子 n がバスのビット n − 1 を数える) のうち、SBI の汎用イベントに意味が合うものだけを対応させた: BRANCH_MISSES (6) を選択子 1 (retire した予測外れの制御命令)、STALLED_CYCLES_FRONTEND (8) を 3 (dispatch が空)、STALLED_CYCLES_BACKEND (9) を 4 (資源待ちの dispatch の停止)。CPU_CYCLES (1) と INSTRUCTIONS (2) は選択子 8 (毎サイクル) と 9 (そのサイクルに retire した命令数) に対応させた。v1.9 は Smcntrpmf の無い hart では固定の mcycle と minstret に落とさないため。選択子 8 と 9 はバスに無く `csr.veryl` で数え、9 は 1 サイクルに 2 以上増えることがあるので overflow は 64 ビット加算の桁上がりで見る。どれも `mhpmcounter3..31` のどれでも数えられる。選択子 0..9 は raw イベントとして通す。CACHE_* などはコアに対応するイベントが無いので書かない。
- `syscon-reboot` の節: reboot で tohost に 3 を書く (harness は 0、1 以外を失敗とする)。`/init` が失敗のときに reboot して、起動はすぐに失敗で終わる。
- カーネル: `build.sh 71s` が `heliodor_kernel_71v.config` に `configs/heliodor_kernel_71s.frag` (V を外す、`HOTPLUG_CPU`、`SYSFS`、`PERF_EVENTS`、`RISCV_PMU_SBI`、legacy PMU は外す) を重ね、GCC 16 で build してから OpenSBI と DRAM の hex を作る。71a の hex から Image を取り出す経路と `KERNEL_IMAGE` は外した。4 つの config が `=y` でなければ止める。`JOBS` で make の並列度を絞れる。71io と同じ作り方なので、71a の対照もこのカーネルで測り直せる (71a の `/init` は `linux_init.c` のままでよい)。
- `/init` (`linux_init_71s.c`): sysfs を mount し、cpu1 があれば `online` に 0 と 1 を書いて SBI HSM の停止と再開を確かめる (`/sys/devices/system/cpu/online` が `0`、次に `0-1`)。N=1 では飛ばす。次に `perf_event_open` で cycles、instructions、branch-misses を user だけで数え、LFSR で分岐する 20,000 回のループを回す。どれかが 0 か、instructions がループの下限より小さければ reboot する。
- Smepmp と Zkr (`boot_soc_harness` の `SEC_EXP`、71s の 2 つの試験で 1): retire の記録の CSR の書き込みから、`mseccfg` (0x747) に MML (bit 0) と SSEED (bit 9) が立ったこと、S-mode の `seed` (0x015) の読みが ES16 (OPST = 2'b10) を返したことを確かめ、どれかが無ければ合格にしない。OpenSBI のバナーは UART にしか出ず harness では見ないので、hardware の側で見る形にした。カーネルは `arch_get_random_seed_longs` で Zkr を使う (`random_init_early`)。エントロピー源は M4 で `boot_soc_harness` に入れた `es_lfsr` (16 ビットの LFSR、常に valid) をそのまま使う。
- 試験の cycle の上限は変えていない (N=1 は 51M、N=2 は 100M)。新しいカーネルで足りなければ測ってから決める。

起動の前に確かめること: カーネルの `image_size` が DTB (0x80600000) の手前で終わること (DRAM の hex を作るときに assert する)。hotplug で cpu1 を落とすとき、IMSIC と APLIC の割込みが cpu0 へ移ること。

#### 手順 4 の設計: OpenSBI v1.9 での RNMI と RERI (2026-12-10)

前提:

- RERI の記録は、ソフトウェアが記録ごとの `control_i` で知らせ方 (ces、ueds、uecs) を選ぶまで何も知らせない。リセット値では誤りは記録に残るだけで、割込みも RNMI も起きない。RNMI は uecs (または ueds) = 2 のときだけで、hardware が勝手に RNMI を上げる経路は無い (§7.1 手順 2、4、5)。
- heliodor の RNMI のベクタは ROM の 0x3f00 と 0x3f80 に固定 (`soc_pkg::RNMI_IRQ_OFF`、`RNMI_EXC_OFF`)。今の 71s は前段が NMIE を立て、ROM のベクタは x3 に 0xEC か 0xED を書いて止まる。
- OpenSBI v1.9 には `smrnmi_handlers_init` (ベクタを hardware に書かせる) と `rnmi_handler` (C の処理) の platform の hook があるが、実装している platform は無い。`_trap_rnmi_handler` は入口で `mnscratch` と tp を入れ替えるので、全てのレジスタを保ったまま入る必要がある。ROM の固定のベクタから DRAM の handler へは、レジスタを 1 本も壊さずに飛べない (`jal` は ±1 MiB で DRAM に届かず、scratch の空きを借りる案は OpenSBI の scratch の配置に依存して脆い)。
- SSE: OpenSBI は RAS のイベント ID を持つが上げるドライバが無い。Linux 7.1 には SSE の client (`SBI_EXT_SSE`) が無い。RERI のドライバも Linux 7.1 と OpenSBI v1.9 の両方に無い。
- 71s の地図 `MAP_BOOT_AIA` は RERI の窓 (`0x0304_0000`) を含まない (`MAP_RAS` だけが含む)。どの案でも、RERI を使うなら 71s の地図と DTB に窓を足す。

| 案 | 内容 | 代金 | 危険 |
|---|---|---|---|
| A. 今のまま | 前段が NMIE を立て、DTB に `smrnmi` を書かない。RERI は誰も設定せず、誤りは記録に残るだけ。RNMI が来れば ROM のベクタで止まる | 0 | 誤りが黙って残る。M3 の処理 (記録の読み、片付け、RNMI) は自作ファームウェアの試験 (`test/ras`) でしか確かめない |
| B. 書けるベクタと OpenSBI の platform | RNMI のベクタを hart ごとに書ける形にする (M の custom CSR か MMIO、リセット値は今の ROM の番地)。OpenSBI に heliodor の platform override (`platform/generic/heliodor/`、DTB の compatible で選ぶ) を足し、`smrnmi_handlers_init` でベクタを書き、`rnmi_handler` で RERI の記録を読んで表示し、片付ける。RERI の uecs を 2 にして訂正できない誤りを RNMI で受ける。DTB に `smrnmi` を書く | RTL は小さい (CSR 1 つ、cosim の spike のベクタも合わせる)。OpenSBI の patch を `test/linux/patches/` に持ち、tag を上げるたびに当て直す。試験は RERI の `eid` の注入を `/init` か OpenSBI から行う | RTL の変更が全てのゲートの基準に入る (動きは変わらない見込み)。OpenSBI の patch の保守。上流に出すなら heliodor の SoC として出すことになる |
| C. B に SSE を足す | B の `rnmi_handler` と、M の APLIC で受けた低い優先度の RAS の割込みから `sbi_sse_inject_event` で RAS のイベントを S に上げる | B に加えて Linux 側の SSE の client と RAS の処理 (7.1 に無いので、上流の patch を持ち込むか自作) | Linux の patch が大きく、上流で形が決まっていない。M5 の範囲を超える |
| D. RERI を S に任せる | RNMI は使わない (A と同じ前段)。RERI の窓を S に見せ、heliodor の Linux ドライバ (`drivers/heliodor-reri.c`、71io の DMA ドライバと同じ持ち方) が記録の知らせ方を低い優先度の割込み (ソース 17、S の APLIC へ委譲済み) にして、割込みで記録を読み、表示し、片付ける。`/init` は `eid` で CE と UE を注入し、ドライバが数えたことを確かめる | ドライバ 1 本 (200 行程度)、DTB の節、71s の地図に窓を足す。RTL と OpenSBI は変えない | 訂正できない誤りも S の割込みで遅れて知る (封じ込めはもともと無く、毒の load は cause 19 の precise な例外なので実害は小さい)。M の処理を通らないので、RAS のファームウェアの経路 (RNMI) は Linux の起動では使われない |

推奨: **D、その後に必要なら B**。理由: RTL と OpenSBI に手を入れずに、M3 の RERI を Linux の起動の中で常に動かせる (今は `test/ras` の自作ファームウェアでしか動いていない)。RNMI は A のまま前段が NMIE を立てて ROM で止まるので、RNMI の経路の確かめは `test/ras` に残る。B は OpenSBI の patch を抱えることになり、上流の platform の作法 (SoC の compatible、ベクタの書き方) を決める必要があるので、OpenSBI に RAS の枠組み (RERI のドライバか RAS agent) が入るのを待つか、Phase 18 以降に回すのがよい。C は Linux の SSE が上流に入るまで見送る。

決定 (2026-12-10、ユーザ): **D** を取る。RTL と OpenSBI は変えない。B は見送る (後で要れば改めて決める)。

D の実装 (編集のみ、カーネルの build と起動はまだ):

- ドライバ `test/linux/drivers/heliodor-reri.c` (`compatible = "heliodor,reri"`、`CONFIG_HELIODOR_RERI`)。`build.sh 71s` が `drivers/misc/` へ写し、`patches/71s-reri.patch` が Kconfig と Makefile に足す (71io の DMA ドライバと同じ持ち方)。
  - probe: 窓の 4 KiB のページを先頭から見て、`bank_info` の version が 0 のページで止める (ページ 0 がメモリ系、1 + h が hart h)。全ての記録の `control_i` を else = 1、ces = ueds = uecs = 1 (低い優先度の信号) にする。RNMI (2) は選ばない。リセットの値では記録は残っても信号が出ないので、probe の最後に 1 度全ての記録を見て片付ける。
  - 割込み (ソース 17、level): 各バンクの `valid_summary` から有効な記録を見つけ、status、addr、info を表示し (CE と UE で分けて数える)、sinv で無効にする。読む間に新しい報告で rdip が落ちて sinv が効かなければ、srdp で読み直す。無効にすると信号が落ちる。
  - sysfs (`/sys/bus/platform/devices/3040000.ras/`): `ce_count`、`ue_count`、`inject` (`<bank> <record> <ce|ued|uec>`: 無効な記録の status_i に class と ec 1 を書き、`control_i.eid` を 1 にする)。
- DTB (`heliodor_71s*.dts`): `ras@3040000` (64 KiB、`interrupts = <17 4>`、親は S の APLIC。M の APLIC は 1..31 を S へ委譲している)。
- 地図: `tb_platform_pkg::MAP_BOOT_AIA_RAS` (`MAP_BOOT_AIA` に RERI の窓を足したもの) を 71s の 2 つの試験で使う。harness の `RERI_EN` は既定の 1。
- `/init`: hotplug と PMU の後に、起動中に記録が 0 件であることを確かめてから、メモリ系のバンクの記録 0 に CE、hart 0 のバンクの記録 1 に UED を注入し、それぞれ `ce_count`、`ue_count` が 1 になるのを待つ (sysfs の読みを最大 1,000 回)。来なければ reboot して失敗にする。
- カーネルの config: `CONFIG_HELIODOR_RERI=y` を 71s の fragment に足し、`build.sh` の `=y` の確認にも入れた。

起動の前に確かめること: ドライバはまだコンパイルしていない (カーネルの build で初めて通る)。

#### 手順 6 の準備: OpenSBI → U-Boot → Linux の 1 回だけの起動 (2026-12-10)

§9 の「一度だけ確かめるもの」(U-Boot を挟んだ起動) の image を作った。起動はまだしていない。常設のゲートにはしない。

- 作り方: `build.sh 71u`。`build.sh 71s` のカーネルの Image (`build/71s/kbuild`) を使うので、先に 71s を build しておく。DTB は `heliodor_71s.dts` をそのまま使い (できた DTB は 71s のものとバイト単位で同じ)、`/init` も 71s と同じなので、確かめる内容 (hotplug、SBI PMU、RERI、`SEC_EXP`) は 71s と同じ。OpenSBI は 71s と同じ v1.9 の `fw_dynamic` (同じバイナリ)。`build_opensbi` を 71s と共用の関数に切り出した。
- U-Boot: v2026.10 (この時点の最新の release、`UBOOT_TAG`、`src/u-boot/` に clone)。`qemu-riscv64_smode_defconfig` に `configs/heliodor_uboot_71u.frag` を重ねる。bootdelay 0、boot の命令は `booti 0x80200000 - ${fdtcontroladdr}` (DRAM に置いた Image と、OpenSBI から a1 で受けた DTB をそのまま渡す)。外したもの: PCI、USB、video、flash、MTD、AHCI、UFS、RTC、RNG (Zkr の `seed` を S で読むのをカーネルだけにするため)、EFI、FIT、distro/bootstd の走査、preboot、環境の保存 (`ENV_IS_NOWHERE`)、HTIF と SiFive の console、SMP、unit test。qemu-riscv の board の環境 (`include/configs/qemu-riscv.h` の distro boot) は NVMe、SCSI、virtio、DHCP が無いとコンパイルできないので、これらは残した (DTB に該当する節が無く、boot の命令が booti なので、走査も probe もしない)。gnutls と OpenSSL を使う host tool は外した。
- DTB の節: U-Boot 用の追加は要らない。ns16550 と simple-bus の driver は relocation 前に bind する印を driver 側に持つので、`bootph-all` が無くても relocation 前から console が出る。console は `chosen/stdout-path` の ns16550 (0x10000000)。`clock-frequency = <1>` から divisor が 0 になり、U-Boot は DLAB を立てて 0 を書く。heliodor の UART は DLAB を持たないので、console に NUL が 1 文字出る (OpenSBI と同じ扱い)。
- メモリの配置 (DRAM の hex を作るときに assert する): OpenSBI 0x80000000 (277,880 バイト)、カーネル 0x80200000 (Image 2,147,328 バイト、image_size 0x243000、booti は text_offset の位置にあるのでそのまま使う)、DTB 0x80600000 (3,137 バイト、OpenSBI がその場で広げる)、U-Boot 0x80800000〜0x8084ee18 (u-boot.bin 323,096 バイト)。U-Boot の relocation 前の stack は 0x80800000 から下で、その下に early malloc (0x4000) と gd を取る。assert は、カーネルの image_size が DTB の手前で終わること、DTB + 64 KiB が early malloc の 64 KiB 下に収まること、U-Boot が TEXT_BASE に link されていること、U-Boot の image が memory node の上 8 MiB (relocation の行き先) に掛からないこと、各部分が重ならず memory node (0x1FFE000) に収まること。malloc は 2 MiB (既定の 8 MiB は 32 MiB の DRAM には大きい)。initramfs はカーネルに埋め込み。DRAM の hex は 2,177,926 語。
- 試験: `tb/test_soc_linux_boot_71u.veryl` の `test_soc_71u_linux_boot` (N=1、`#[ignore]`、71s の N=1 と同じ harness、地図 `MAP_BOOT_AIA_RAS`、`SEC_EXP`)。cycle の上限は 100M で仮のもの (U-Boot の分を測ってから決める)。まだ走らせていない。

#### 手順 7 の設計と結果: 71io を OpenSBI に移す (2026-12-11)

branch `phase17/io7` (`e9121e8d` から、worktree `.wt/io7`)。RTL は変えていない。

旧ファームウェア (`linux_boot_fw.S` の `-DAIA -DDMA_M_PAGE -DRNMI`) が 71io のためにしていたこと:

- PMP の entry 0 (NAPOT 4 KiB、権限なし、lock なし) で DMA エンジンの M のページ (0x10011000) を S と U から隠し、entry 1 で残りの全空間を許す。M のページ (チャネルごとの device_id と PASID) にファームウェアは何も書かない。device_id はリセット値のチャネル番号、PASID は 0 のまま使う。IOMMU も DMA エンジンも M-mode の設定は要らない (IOMMU は S のドライバが全て設定する)。
- 他は 71a と同じ AIA の初期化 (mstateen0、menvcfg、APLIC の委譲、NMIE、hart_lottery の消去、自作の SBI)。どれも OpenSBI と前段が代わりに行う (71s と同じ)。

したがってファームウェアの特別な処理は M のページを隠すことだけで、OpenSBI のドメインの DT の記述で置き換えられる。自作のコードは足していない。

構成:

- DTB (`heliodor_71io*.dts`): 71s の DTB の M の割込み制御器 (APLIC の M ドメインと IMSIC の M ファイル)、`syscon-poweroff` と `syscon-reboot` を足した。71s の Smepmp、Sscofpmf、Zkr、PMU の節、RERI は足していない (71io で確かめるのは I/O の経路なので)。`/chosen` に `opensbi,domain,config` を置き、その下に:
  - `opensbi,domain,memregion` を 2 つ: M のページ (`base` 0x10011000、`order` 12、`mmio`) と全空間 (`base` 0、`order` 64)。
  - `opensbi,domain,instance` の `linux`: `possible-harts` は全ての cpu、`regions = <&dma_mpage 0x0>, <&allmem 0x3f>` (M のページは M も S/U も権限 0、残りは全て許す)、`boot-hart` は cpu0、`system-reset-allowed` (無いと SRST の shutdown が拒まれる)。
  - 各 cpu の節に `opensbi-domain = <&linux_domain>`。boot hart のドメインなので、`next-addr`、`next-mode`、`next-arg1` は書かずに `fw_dynamic_info` の値 (0x80200000、S) と DTB の番地がそのまま使われる。
  - OpenSBI はドメインの領域を順序 (小さい順) に並べ、root から M 専用の領域 (ファームウェア、ACLINT、APLIC と IMSIC の M) を引き継いで PMP に書く。権限 0 の領域は pmpcfg 0x18 (NAPOT、RWX なし、lock なし) になる。Linux に渡す前に `opensbi-domain` の property と `opensbi,domain,config` の節を消す。
- `/init` (`linux_init_dmatest.c`): 確かめる内容は同じ。失敗のときに眠り続けて cycle の上限で落ちる代わりに reboot し、syscon-reboot が tohost に 3 を書いてすぐに失敗で終わる。
- カーネル: `heliodor_kernel_71io.frag` に `HVC_RISCV_SBI`、`CMDLINE ""`、`CMDLINE_FORCE` なしを足し、dmatest の引数を DT の `bootargs` (`console=hvc0` も) に移した。71io は `SYSFS` を立てていないので `LEGACY_PTYS` はそのまま。
- `build.sh`: 71s の OpenSBI の段を `build_sbi_boot <variant> <Image> <dts>:<name>...` に一般化し、71s と 71io で共用した。71io は `IOMMU_SUPPORT`、`RISCV_IOMMU`、`HELIODOR_DMA`、`DMATEST`、`HVC_RISCV_SBI` が `=y` でなければ止める。前段の hex (`linux_boot_fw_71io.hex`) は 71s のものとバイト単位で同じ。DRAM の配置も 71s と同じ (OpenSBI 0x80000000、カーネル 0x80200000、DTB 0x80600000)。旧ファームウェアの経路の `extra_dts` は 71io だけが使っていたので外した。`linux_boot_fw.S` の `-DDMA_M_PAGE` は使う系統が無くなったが、ファームウェアごと手順 10 で外す。
- 試験 (`tb/test_soc_linux_boot_71io.veryl` の 4 つ、名前は変えていない): `PASS_BY_X3` 0、`TOHOST_PA` 0x81FFE008、N=2 は `PASS_ANY`。地図は `MAP_BOOT_AIA_IOMMU` のまま (M の APLIC と IMSIC を既に含む)。
- `boot_soc_harness` に `PMP_HIDE_PA` を足した (既定 0、他の試験の出力は変わらない)。retire した CSR の書き込みから各 PMP entry の最後の pmpaddr と pmpcfg の byte を追い、`PMP_HIDE_PA` の NAPOT 4 KiB の符号 ((PA >> 2) | 0x1ff) と cfg 0x18 を持つ entry が無ければ合格にしない。71io の 4 つの試験で 0x10011000。ドメインの記述を誤って M のページが S に見えると、この確認で落ちる (dmatest は M のページに触れないので、起動だけでは分からない)。

結果 (全て合格、fell_back 0、dmatest は両チャネル 16 tests 0 failures、`dmatest-init: PASS`、M のページは PMP の entry 8):

| boot | 旧ファームウェア | OpenSBI |
|---|---|---|
| W2 N=1 | 22,448,648 | 30,456,102 (+35.7 %、instret 33,225,906) |
| W2 N=2 | 29,716,715 | 28,685,839 (−3.5 %) |
| W4 N=1 | 18,532,323 | 23,885,993 (+28.9 %) |
| W4 N=2 | (記録なし) | 23,320,120 |

N=1 の増分は 71s の手順 1 と同じく OpenSBI の起動 (DT の線形な走査) とカーネルの差。N=2 が速いのは 71a と同じ理由 (旧ファームウェアの HSM の待ちのループが無い)。`veryl check` は警告 0。手順ごとのゲート (suite、lockstep、hvlinux_aia、N=2) は、手順 5 から 9 の branch をまとめた後に 1 回回す (2026-12-11、ユーザ)。

カーネルの build: 共有の `test/linux/src/v7.1` には 71io の patch と driver が入っていないので、worktree の `test/linux/src/v7.1` に `git clone --shared` した木で build した (共有の木は変えていない)。

#### 手順 10 の結果 (2026-12-11)

外したもの:

- 5.15 の段: 試験 (`tb/test_soc_linux_boot.veryl` と `tb/test_soc_smp_linux_boot.veryl` の全体、`test_soc_linux_boot_harness` を含む。`tb/test_core_smp.veryl` の W2/W4 の SMP 起動 4 本)、cosim (`test_cosim_spike_w2/_w4_linux_boot`、`_smp_linux_boot_2hart/_4hart`)、image (`linux_boot_fw*.hex`、`linux_dram_real*.hex`、どこからも参照の無い `heliodor_dtb.hex`、`linux_dram_real_3hart_test.hex`、`linux_dram_real_v4_patched.hex`)、DTS (`heliodor.dts`、`_2hart`、`_4hart`、`_8hart`)、config (`heliodor_kernel.frag`、`_2hart.config`、`_8hart.config`)、`linux_init.c`、Verilator のラッパー (`tb_soc_linux_boot*.sv`、`tb_soc_smp_linux_boot_{2,4,8}hart*.sv`)。
- 71 と 71v の系統: 試験 (`tb/test_soc_linux_boot_71.veryl`、`tb/test_soc_smp_linux_boot_71.veryl`、`test_w4_smp_linux_boot_71_2hart`、cosim の 4 本)、hex、DTS、`linux_init_vec.c`、`heliodor_kernel_71_smp.frag`。
- 自作の Linux 用ファームウェア: `linux_boot_fw.S`、`.ld`、`patch_*.sh`。`build.sh` は 71s、71io、71g、71u だけになり、旧ファームウェアの経路 (defconfig と fragment、hart_lottery、ファームウェアの hex、カーネルと DTB だけの DRAM の hex) を外した。config は全ての系統で土台の snapshot と系統の fragment になる。
- PLIC の hvlinux: `test_soc_hvlinux`、`test_w2/_w4_hvlinux`、cosim の 2 本、`hvfw.hex`、`guest.dts`、Verilator のラッパー 3 本、Makefile の PLIC の target。裸のゲスト (`guest_bare.S`、`.ld`) は PLIC の `hv_dram.hex` の既定のゲストとしてだけ使われていたので外した。`make -C test/hv` は `aia` と同じになる。`hv.c` と `hvfw.S` の `#ifdef AIA` は残した (動きは変わらない)。
- 5.15 の golden lockstep: `test/golden/boot/`、MANIFEST の `[boot/linux515_n1]` (ck.hex の形式の説明は見出しに移した)、`test_axi_gm.veryl` の `gm_lockstep_harness`、`gm_smp2_harness` と 8 本の試験。GM は N=2 の litmus の 6 本になる。
- cosim の `boot` の地図: 残る試験に使うものが無いので外した (`arch`、`aia`、`ras`、`boot_aia_ras` が残る)。
- `fire_matrix.txt`: `boot` は W2 の 71s の N=1 の起動の意味に改め、`bootls` を外した。`cm.cut_limit` の行は外した。この事象は retire の上限 (lockstep)、デバッグの single step、icount で立つが、M6 の GF では dbg のログで 0 で、発火したのは bootls だけだった。`test_commit` の単体試験が cov[15] で確かめている。

変えたもの:

- `boot_soc_harness`: `FW_HEX` と `DRAM_HEX` の既定を空にし、`DRAM_HEX` が空、または `ROM_EN` で `FW_HEX` が空なら時刻 0 で `$assert` で止める。Veryl には elaboration で止める手段が無い (未定義のモジュールの instance は generate の条件によらず失敗する) ので、生成ブロックの `initial` にした。ROM を使うのに `FW_HEX` の無い仮の試験で止まることを確かめた (試験は消した)。`IRQ_ARCH` PLIC、`MAP_BOOT`、`RNMI_EN` 0 の既定は残し、コメントを裸の試験の既定と書き直した。残る全ての instance が `DRAM_HEX` を指定し、`FW_HEX` の無いものは全て `ROM_EN` 0。
- `test_cboot_w2/_w4`: 71s の N=1 の image に向け、`test_soc_71s_linux_boot` と同じ parameter にした。
- `run_cov.py` の boot は `tb_soc_71s_smp_linux_boot_2hart_w2` (N=2) にした。N=1 の 71s のラッパーは無い。`cov_report.py` の `boot` は `test_cosim_spike_w2_linux_boot_71s`。

残したもの:

- `heliodor_kernel_71v.config`: 71s、71io、71g の土台 (改名は手順 11)。
- `MAP_BOOT_64M` と `tb/test_ioload.veryl` の 5.15 の ioload 試験: `phase17/n4s` が置き換えるので触れていない。その試験は消した hex を読むので、n4s を merge するまで走らない。
- `boot_soc_harness` の `REPLAY_EN`、`IRQ_FILE`、`CK_EN`、`CK_FILE` (golden lockstep 用): 使う試験は無くなったが、harness の機能として残した。

確かめたこと: `veryl check` は警告 0 (rc 0)。`test_soc_71s_linux_boot` 24,453,209 cycles (変わらず)、`test_soc_hvlinux_aia` 15,319,190 cycles (変わらず)、`test_w2_litmus_2hart` pass (822,328 cycles)、`test_w2_rv64ui` 108 本 pass。どれも fell_back 0。worktree に写した `hv_dram_aia.hex` は 71 のゲストの古いもので (14,821,653 cycles になる)、手順 9 の 71g の Image から新しい Makefile の `make -C test/hv aia` で作り直して測った (`hvfw_aia.hex` はバイト単位で変わらない)。

#### 手順 11 の結果 (2026-12-11)

命名の規則 (2026-12-11 ユーザ決定): 試験は `test_<core>_<対象>[_<変種>]_n<hart 数>` (core は `w2` か `w4` を必ず書く、`n1` も書く。対象は `linux`、`hvlinux`、`litmus`、変種は `io`、`uboot`、`ioload`、`full`、`axi`)。cosim は `test_cosim_<core>_...` (`spike_` を外す)。image の系統からカーネルの版を外し、版は `test/linux/build.sh` の `KERNEL_TAG` (v7.1) にだけ書く。挙動は変えていない (RTL は無変更、hex はバイト単位で同じ)。

試験 (W4 は w2 を w4 に置き換えたもの):

| 前 | 後 |
|---|---|
| test_soc_71s_linux_boot / _smp_linux_boot_2hart / _4hart | test_w2_linux_n1 / _n2 / _n4 |
| test_w4_71s_linux_boot / _smp_linux_boot_2hart / _4hart | test_w4_linux_n1 / _n2 / _n4 |
| test_soc_71s_smp_linux_boot_4hart_ioload | test_w2_linux_ioload_n4 |
| test_soc_71io_linux_boot / _smp_linux_boot_2hart | test_w2_linux_io_n1 / _n2 |
| test_w4_71io_linux_boot / _smp_linux_boot_2hart | test_w4_linux_io_n1 / _n2 |
| test_soc_71u_linux_boot | test_w2_linux_uboot_n1 |
| (新規) | test_w2_linux_axi_n1 (linux N=1 を AXI の REORDER、seed 1 で、合否のみ) |
| test_soc_hvlinux_aia / test_w4_hvlinux_aia | test_w2_hvlinux_n1 / test_w4_hvlinux_n1 |
| test_w2_litmus_2hart / test_w4_litmus_2hart (既定の suite、short) | test_w2_litmus_n2 / test_w4_litmus_n2 |
| test_w2_litmus_full_2hart / test_w4_litmus_full_2hart | test_w2_litmus_full_n2 / test_w4_litmus_full_n2 |
| test_w2_litmus_4hart / test_w4_litmus_4hart | test_w2_litmus_n4 / test_w4_litmus_n4 |
| test_litmus_2hart | 外した (test_w2_litmus_full_n2 と parameter も image も同じ) |
| test_litmus_4hart | 外した (test_w2_litmus_n4 と同じ) |
| test_litmus_8hart | test_w2_litmus_n8 |
| test_litmus_4hart_ioload | test_w2_litmus_ioload_n4 |
| test_cboot_w2 / _w4 | 外した (test_w2_linux_n1 / test_w4_linux_n1 と同じで、その名前は今は `--test` で単独に選べる) |
| test_cosim_spike_w2_linux_boot_71s / _smp_linux_boot_71s_2hart | test_cosim_w2_linux_n1 / _n2 (W4 も同様) |
| test_cosim_spike_w2_litmus_2hart_short / _2hart / _4hart | test_cosim_w2_litmus_n2 / _full_n2 / _n4 (W4 も同様) |
| test_cosim_spike_w2_smp_{coh,ad,unc,tkt}_*hart | test_cosim_w2_smp_{coh,ad,unc,tkt}_*hart (対応する directed の名前に合わせ `spike_` だけ外す、W4 も同様) |
| test_cosim_spike_rv64*、_bench_* | test_cosim_w2_rv64*、test_cosim_w2_bench_* |
| test_cosim_spike_aia_imsic / _aia_guest | test_cosim_w2_aia_imsic / _aia_guest |
| test_cosim_spike_rnmi_w2 / _w4、_reri_w2 / _w4 | test_cosim_w2_rnmi / test_cosim_w4_rnmi、test_cosim_w2_reri / test_cosim_w4_reri |

W2 の試験で既定の core に頼っていたもの (linux、io、uboot、hvlinux、ioload、litmus n8) には `CORE: CORE_W2` を明示した (今の既定は W2 なので挙動は同じ)。試験の file は `tb/test_linux.veryl`、`test_linux_io.veryl`、`test_linux_uboot.veryl`、`test_hvlinux.veryl` に改名し、`tb/test_litmus.veryl` には n8 だけが残る。directed の `test_aia_*`、`test_rnmi_w2` 等、`test_gm_*`、`test_gc_*` は触っていない。

hex (`test/hex/`): `linux_boot_fw_71s.hex` → `linux_rom.hex`、`linux_boot_fw_71io.hex` は同じ内容なので外して `linux_rom.hex` を共用、`linux_dram_71s{,_2hart,_4hart}.hex` → `linux_n{1,2,4}.hex`、`linux_dram_71io{,_2hart}.hex` → `linux_io_n{1,2}.hex`、`linux_boot_fw_71u.hex` → `linux_uboot_rom.hex`、`linux_dram_71u.hex` → `linux_uboot_n1.hex`。

`test/hv/`: `hvfw_aia.hex` → `hvfw.hex`、`hv_dram_aia.hex` → `hv_dram.hex` (gitignore)、`guest_aia.dts` → `guest.dts`。Makefile は `all` が `hvfw.hex hv_dram.hex` を作り (`aia` target は無い)、`GUEST_AIA` → `GUEST` (既定 `../linux/build/guest/.../Image`)。`hv.c` と `hvfw.S` の `#ifdef AIA` を外して常に有効にした (作り直した `hvfw.hex` と hv の bin がバイト単位で同じことを確かめた)。

`test/linux/`: `dts/heliodor_71s{,_2hart,_4hart}.dts` → `dts/linux_n{1,2,4}.dts`、`heliodor_71io{,_2hart}.dts` → `linux_io_n{1,2}.dts`、`init/linux_init_71s.c` → `init/init.c` (hv のゲストも `-DGUEST` で)、`linux_init_dmatest.c` → `init/init_io.c`、`configs/heliodor_kernel_71v.config` → `kernel_base.config`、`heliodor_kernel_71s.frag` → `kernel.frag`、`heliodor_kernel_71io.frag` → `kernel_io.frag`、`heliodor_uboot_71u.frag` → `uboot.frag`、`heliodor_opensbi_defconfig` → `opensbi_defconfig`、`patches/71s-reri.patch` → `linux-reri.patch`、`71io-dma.patch` → `linux-dma.patch`。`build.sh` の変種は `linux`、`io`、`guest`、`uboot` (build の dir も同じ名前)。patch、driver、fragment は変種ごとに明示した (linux と guest は reri、io は dma)。`KERNEL_TAG=v7.1` を入れた。`init.c` の出力の文字列 (`71s init: ...`) は image に入っているので変えていない (変えると source と image がずれる)。

PMA の地図: `MAP_BOOT_AIA_RAS` → `MAP_LINUX` (linux、uboot、cosim の linux)、`MAP_BOOT_AIA_RAS_64M` → `MAP_LINUX_64M` (linux の ioload)、`MAP_BOOT_AIA_IOMMU` → `MAP_LINUX_IO` (io)、`MAP_BOOT_AIA` → `MAP_HV` (hvlinux だけ)。表の想定どおり。cosim の地図の名前 `boot_aia_ras` も `linux` にした。`ioload_pkg::BOOT_71S` → `ioload_pkg::LINUX`。

Verilator のラッパー: `tb_soc_71s_smp_linux_boot_2hart_w2/_w4.sv` → `tb_w2_linux_n2.sv` / `tb_w4_linux_n2.sv`、`tb_litmus_4hart_w2/_w4.sv` → `tb_w2_litmus_n4.sv` / `tb_w4_litmus_n4.sv`、無印の `tb_litmus_4hart.sv` は外した、`tb_w2_linux_n4.sv` / `tb_w4_linux_n4.sv` を新規 (`-O1 -j 2`、build と実行はしていない)。

gates: `fire_matrix.txt` の gate の label `boot` → `linux`、`hv` → `hvlinux`。`cov_report.py` の set `boot` → `linux` (`test_cosim_w2_linux_n1`)。`run_cov.py` の boot は `tb_w2_linux_n2`。

`boot_soc_harness`: `REPLAY_EN`、`IRQ_FILE`、`CK_EN`、`CK_FILE` と、それだけが使っていた `irq_replay` (`tb/irq_replay.veryl` ごと)、`rp_*`、SoC の `i_dbg_*` への接続 (既定 0)、hash mismatch の配線、monitor の chk の replay の bit (`MON_CHK_W` は 1 減る) を外した。`CK_PRINT` と `TRACE_*` は残した。riscv-tests の lockstep (`arch_soc_harness`) は変えていない。

確かめたこと: `veryl check` は警告 0 (rc 0)、`veryl build` は成功。`test_w2_linux_n1` 24,352,729 cycles (手順 10 の 24,453,209 は `9ed87f8c` で作り直す前の image のもの)、`test_w2_hvlinux_n1` 15,319,190 cycles (変わらず)、`test_w2_linux_axi_n1` pass (25,884,904 cycles)、`test_w2_litmus_n2` pass (822,328 cycles、`--test test_w2_litmus` で選ばれるのはこの 1 本)、`test_w2_rv64ui` 108 本 pass。どれも fell_back 0。

#### 手順 12 の結果 (2026-12-11)

全ゲートを新しい名前で回し、基準を取り直した。どれも fell_back 0。

| 試験 | cycles |
|---|---|
| test_w2_linux_n1 | 24,352,729 (spike の cosim `test_cosim_w2_linux_n1` は mismatch 0、同じ cycles) |
| test_w2_linux_n2 | 32,042,121 (cosim の W2 N=2 は mismatch 0、同じ cycles) |
| test_w2_linux_n4 | 38,158,622 |
| test_w2_linux_ioload_n4 | 40,506,129 |
| test_w4_linux_n1 | 20,722,734 |
| test_w4_linux_n2 | 28,651,740 |
| test_w4_linux_n4 | 34,923,746 (参考値、ゲートではない、約 15 時間) |
| test_w2_linux_axi_n1 (AXI の REORDER) | 25,884,904 |
| test_w2_linux_uboot_n1 (OpenSBI → U-Boot 2026.10 → Linux、1 回だけ、ゲートではない) | 31,398,871 |
| test_w2_hvlinux_n1 / test_w4_hvlinux_n1 | 15,319,190 (ゲストの CBO は 2,048 回) / 13,759,455 |
| test_w2_litmus_n4 / test_w4_litmus_n4 | 4,340,781 / 4,299,521 |
| test_w2_litmus_ioload_n4 | 4,419,879 |
| linux_io (IOMMU と dmatest、OpenSBI 経由) | W2 N=1 30,456,102、W2 N=2 28,685,839、W4 N=1 23,885,993、W4 N=2 23,320,120 |

既定の suite は約 930 本 (ignore でないもの)。Verilator のラッパーは `sim/verilator/tb_w{2,4}_linux_n{2,4}.sv` と `tb_w{2,4}_litmus_n4.sv` で、N=4 は `-O1 -j 2`。cycle 数は native と同じで、NBA の照合でありゲートではない。

決定:

- N=4 の Verilator の実行は M5 の完了を止めない。native の N=4 との cycle 数の一致は後で確かめる (2026-12-11 ユーザ)。
- `test/linux/init/init.c` の `/init` の出力の文字列 `71s init:` は旧名のまま残す。変えると image が変わるため。次にカーネルの版を上げるときに直す。
- `boot_soc_harness` のイメージの確認 (`$assert`) は Verilator が受け付けないので `#[ifndef(VERILATOR)]` で外した (`8ba334dd`)。
- U-Boot の image は V ありのカーネルで作り直した (`74dffad8`)。
- W4 の N=4 (`test_w4_linux_n4`) はゲートから外す。W4 のコアは W4 の N=1・N=2 と `test_w4_litmus_n4` で、N=4 のメモリ系は W2 の N=4 で見る。W4 と多 hart の相互作用は N=2 で出る (過去の W4 7.1 N=2 の livelock)。今回は 1 本が 30 時間を超える (W4 は同じ cycles で W2 の約 3 倍遅い)。試験は残す (2026-12-12 ユーザ)。
- 回帰の頻度を見直した。手順ごとは suite、`test_w2_litmus_n4`、`test_cosim_w2_linux_n1`、`test_w2_linux_n2`、`test_w2_hvlinux_n1` (並列で数時間) に、W4 で違いうる変更なら W4 の同じ組、mem_ctrl や I/O の変更なら I/O の段を足す。節目は全部 (cosim の N=2、`test_w2_linux_n4`、`test_w2_linux_ioload_n4`、N=2 の Verilator を含む)。cosim は native と同じ cycles を出すので、cosim を回す所では native を省く。N=4 の Verilator (1 日かかる) は Veryl の更新時と sim のバグを疑うときだけ (2026-12-12 ユーザ)。
- 今回の所要時間 (全 CPU を HT の兄弟まで埋めた状態): suite 約 3.3 時間 (4 CPU)、W2 の N=1 36 分 / N=2 2.5 時間 / N=4 12.7 時間 (ioload と並走)、W4 の N=1 2.1 時間 / N=2 6.8 時間、cosim は W2 の N=1 46 分 / N=2 3.2 時間、W4 の N=1 1.9 時間 / N=2 8.0 時間、Verilator の N=2 は build 1.5 時間と実行 10〜12 時間。

文書: book (`running-linux`、`verification`、`performance`、`soc-integration`、`contributing`、`getting-started`、`introduction`) を新しい試験、image、地図、ラッパーの名前に書き直し、5.15、PLIC の起動、golden lockstep の起動の記述を外した。`book/po/ja.po` は変わった 137 の msgid を訳し直した。CLAUDE.md の回帰の手順 (suite、litmus N=4、linux N=1/N=2 と spike の cosim、linux N=4、hvlinux、I/O) と Verilator の表、README を直した。`book/build.sh check` は警告なし、リンク切れ 0。

## 10. 未決

無し (2026-12-05 に §4.5、§4.7、§4.4 の GEILEN、§6 の DMA エンジンを決定)。

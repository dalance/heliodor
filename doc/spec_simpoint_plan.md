# SPEC CPU2006 を SimPoint で測る計画

branch `spec/simpoint` (2026-11-29 開始、`phase16/perf` から分岐)。

## 1. 目的と方針

- SPEC CPU2006 v1.2 の ref 入力に対する heliodor の IPC を、SimPoint で選んだ代表区間の RTL シミュレーションから推定する (ユーザ決定)。
- RTL のシミュレーションは約 2 万サイクル/秒なので、ref を全部流すことはできない (1 本あたり数千億から数兆命令)。test 入力を全部流す方式は、重いベンチが時間に収まらず、軽いベンチも ref の性能を表さないので採らない。
- SPEC のソースと入力はライセンス上 commit しない。`/storage/public/Standard/SPEC/CPU2006/` から、gitignore した `test/spec/cpu2006/` へインストールする。リポジトリに入れるのは設定、スクリプト、ローダ、ハーネスだけにする。

## 2. 流れ

| 段 | 道具 | 出力 |
|---|---|---|
| ビルド | `runspec` (ホスト)、`riscv64-unknown-linux-gnu` GCC 16、静的リンク、rv64gc | ベンチごとの ELF |
| 機能の確認 | `runspec` の `submit` から QEMU user mode で test、train、ref を実行し、`specdiff` で照合 | 照合結果、ワークロードごとの命令数 |
| 区間の頻度 | QEMU の `bbv` plugin (区間長 L 命令) | ワークロードごとの BBV |
| 区間の選択 | SimPoint 3.2 (`toolchain/fetch.sh simpoint`、既定のランダム射影 15 次元、k-means、BIC 閾値 0.9、maxK 30) | 区間番号と重み |
| チェックポイント | 自作の QEMU plugin | 区間の開始 (warmup の前) のレジスタ、触ったページ、区間内の syscall の結果 |
| RTL | heliodor の bare-metal ハーネスとローダ | 区間ごとのサイクル数と命令数 |
| 集計 | スクリプト | ワークロードごとの重み付き CPI、ベンチごとの値 |

## 3. 決めること

### 3.1 チェックポイントの中身

- 整数とFP のレジスタ、`fcsr`、`pc`。
- メモリは、warmup と測定区間の間に触るページだけを持つ (メモリのコールバックで集める)。区間内で新しく mmap されるページはゼロで置く。こうすれば、ref で 1 GB 以上使う mcf でも、イメージは触るページの分で済む。
- 区間内の syscall は、QEMU で記録した戻り値と、カーネルが書き込んだメモリ (read の中身など) を順に再生する。

### 3.2 heliodor 側の復元

- M-mode のローダが Sv39 のページテーブルを作り、チェックポイントの仮想アドレスを DRAM の連続した物理ページへ割り当てる。プロセスは U-mode で動かすので、TLB と PTW の影響は Linux 上と同じ形で入る。
- U-mode の `ecall` は M-mode のハンドラが受け、記録した syscall の結果を再生する。
- 区間の終わりは、ハーネスが retire 数で判定する。warmup の W 命令を過ぎた時点のサイクル数と、W + L 命令に達した時点のサイクル数の差を区間のサイクル数とする。

### 3.3 区間長と warmup

- RTL では、1 区間 1,000 万命令でおよそ 7 分、1 億命令でおよそ 1 時間 10 分かかる。
- 区間長 L と warmup W は、1 本目のベンチで誤差と所要時間を見てから決める。L = 1,000 万から 1 億、W は L と同程度を候補とする。

## 4. 進め方

1. SPEC のインストール、`runspec` の設定、全ベンチのクロスビルド。
2. QEMU で test、train、ref を流し、照合する。ワークロードごとの命令数を表にする。
3. BBV と SimPoint の手順。
4. チェックポイントの plugin。QEMU 上でチェックポイントから区間を再実行し、レジスタとメモリが一致することを確かめる。
5. heliodor のローダとハーネス。最初は軽いベンチ 1 本で、区間長と warmup を決める。
6. 全ベンチへ展開し、集計する。
7. 日常セット (§5.5) を全体で 1 回回し、所要時間と基準値を取る。正式セットとの差を確かめる。
8. ドキュメントを書く。
   - `test/spec/README.md`: 前提 (SPEC のインストール元、toolchain、QEMU、spike、SimPoint)、データの再構築手順 (ビルド、BBV、SimPoint、日常セットの選択、チェックポイント、spike での検証、RTL テストの生成と実行、集計)、各段の所要時間と出力の置き場所、`test/spec/out/` の構成、外に出してはいけないもの (§5.4)。QEMU のゲスト条件 (§5.1) を変えると命令数が変わり、BBV から作り直しになることも書く。
   - book: verification か performance の章に、測り方の要約と日常セットの使い方 (最適化の前後比較、`report.py --base`) を書く。数値を載せる場合は SimPoint 区間による推定値と明記する。
   - CLAUDE.md: 日常セットの実行コマンドを Microbenchmarks の項に足す。
   - 2026-12-03 に書いた。book は performance 章に「SPEC CPU2006」の節。数値は日常セットの値を、正式セットではない簡略な抜粋と明記して載せる (ユーザ指示)。
9. master へマージする (ユーザ判断)。

## 5. 決定事項と経過

### 5.1 QEMU のゲスト条件 (`test/spec/qemu-run.sh`)

プロファイルとチェックポイント取得で命令列を一致させ、別のホストやリポジトリの置き場所でも同じ命令列を再現し、heliodor 上の Linux と同じ経路を通すため、全実行を次の条件で起動する。

| 条件 | 理由 |
|---|---|
| `env -i` | 環境変数はスタックの内容と位置を変え、命令数がずれる |
| `-seed 1` | AT_RANDOM を固定する (スタックカナリアがレジスタに乗る) |
| `-R 0x4000000000` | ゲストのアドレス空間を Sv39 のユーザ半分 (256 GiB) に収める。無いとホストの ASLR でアドレスが 47 ビットになり、実行ごとに命令数も変わる |
| `-cpu rv64` | 既定の `max` は拡張を広く報告する |
| `libguest.so`: `riscv_hwprobe` | ENOSYS にする (Linux 6.4 より前と同じ)。QEMU は misaligned FAST を返すので、glibc が非整列アクセス前提の `__memcpy_noalignment` を選んでしまう |
| `libguest.so`: `readlinkat("/proc/self/exe")` | ENOENT にする。静的 glibc が起動時に読むので、実行ディレクトリの絶対パスの長さで命令数がずれる (mcf test で 11 命令) |
| `libguest.so`: `fstat`、`newfstatat` | `st_blksize` を 4096 に固定する。stdio がバッファの大きさと read の単位に使うので、ホストのファイルシステムで命令列が変わる。他の plugin の戻りのコールバックより先に値を確定させるため、フィルタの中でホストの `fstat` を呼んで答える。`statx` は ENOSYS |
| `libguest.so`: 時刻と sleep | `clock_gettime`、`gettimeofday`、`times`、`getrusage` は固定の時刻から 1 回 1 ms 進む仮想時計を返し、`nanosleep` は眠らずに仮想時計を進める。test 入力を 2 回流すと、perlbench と leslie3d の BBV が実時刻で変わっていた |
| 標準出力を通常ファイルへ | `/dev/null` などの文字デバイスでは stdio の動きが変わる。runspec は常にファイルへ出す |

この条件で 29 本全部の test 入力が照合を通る。ref の BBV はこの条件で取り直した。

### 5.2 チェックポイントの検証 (spike)

- `test/spec/ckpt/replay.sh <dir>`: `mkimage.py` がページテーブル、ページ、syscall 記録を 1 つのイメージにまとめ、M-mode のローダ (`entry.S`, `replay.c`) が U-mode でプロセスを再開する。ecall は記録の戻り値と書き込みを再生する。
- spike では icount トリガ (U-mode のみ数える) で窓の命令数だけ走らせ、`end.regs` と全レジスタを比べる。mcf test の 3 窓 (起動直後の syscall 25 個を含む窓を含む) で一致した。
- heliodor の icount トリガは、張っている間 retire を lane 0 に絞るので性能測定には使わない。heliodor ではハーネスが retire 数で区間を切る。
- QEMU の block コールバックでは pc レジスタが同期されていないので、窓の pc はブロックの先頭アドレスを使う。
- 正式セット 1,061 窓の spike 検証では 2 窓が一致しなかった (2026-12-03 に原因を特定)。
  - perlbench_1_40712: 窓の中で mremap が、既に取り込んだページに別の領域の中身を移していた。ページは最初に触れた時点で 1 度だけ取り込むので、再生では古い中身が残り、それをポインタとして読んで記録のないページで fault した。mremap と mmap の後、取り込み済みのページの新しい中身を syscall の出力として記録するように直し、この窓を取り直して一致した。
  - gamess_2_119232: QEMU の命令数が 20M 命令の窓で 4 命令少なかった。同じ開始点から長さを刻んだ窓を取り、12,925,000 から 12,928,125 命令の間 (syscall なし) で数え漏れが起きることまで絞った。spike に 4 命令多く走らせると全レジスタが一致するので、記録した中身は正しい。heliodor のハーネスは自分で retire 数を数えるので、この窓はそのまま測定に使う。数え漏れの機構は追っていない。
  - 窓の再現には runspec と同じ起動が要る。runspec 外から直接起動すると、開いている fd の番号やスタックの中身が変わって命令列がずれる。

### 5.3 heliodor での実行

- `test/spec/gen_rtl.py` がチェックポイントごとにローダの ELF (`-DNO_TRIG`) を作り、`tb/test_spec_gen.veryl` (gitignore) に `#[test]` モジュールを書く。`veryl test --ignored --test test_spec_` で走らせる。
- ハーネス `tb/spec_soc_harness.veryl` は U-mode の retire 記録 (ecall のトラップ記録を含む) を数え、最初の WARMUP 個の後の LEN 個を測定区間とする。区間のサイクル数を出し、perf カウンタは区間だけ有効にする。
- DRAM は Rust のコンポーネント `comp/dram` (ページ単位の疎な配列、ELF を物理アドレスへ直接ロード) に置く。`axi4_slave_model` の `MEM_COMP` でプロトコルとタイミングはそのまま、バイトだけをコンポーネントへ出す。コンポーネントは test モジュールにしか置けないので、要求 (`axi4_tb_pkg::MemReq`) と読み出しデータをポートで通す。hex 版と同じサイクル数になることを確かめた (mcf test の窓、測定 100 万命令で 727,244 サイクル)。
- 区間の後もプロセスは走り続け、チェックポイントに無いページで失敗するので、fail は区間の終わりで固定する。

### 5.4 データの扱い

- 生成物は `test/spec/out/` (gitignore) に置く (ユーザ決定)。チェックポイントとローダ ELF は SPEC のバイナリと入力を含むので、外へ出さない。
- BBV は SimPoint のやり直しにだけ使う。区間数は `<n>.intervals` に書き出すので、集計に BBV は要らない。
- SimPoint の区間で測った値は SPEC の run rules に沿った結果ではない。公開するときは SimPoint 区間による推定値と明記する。

### 5.5 warmup と日常セット

- mcf の重みの大きい 3 区間 (L = 1,000 万) で、W = 1,000 万と 3,000 万の CPI の差は 0.2 % 以内 (CPI 2.17、10.3、7.25)。正式な測定は W = 1,000 万とする。
- 最適化の前後比較には、全区間でなく小さな固定セットを使う (ユーザ承認)。SimPoint を maxK 2 でやり直し (`MAXK=2`、BBV は共有)、ワークロードごとに 2 区間、計 110 区間。`test/spec/pick.py` で選び、`test/spec/report.py` で重み付き CPI と前後の IPC 変化を出す。mcf の同じ 3 区間で W = 100 万は W = 1,000 万との差が 0.35 % 以内 (L = 1,000 万) だったので、日常セットは W = 100 万、L = 100 万とする。
- 日常セットの初回 (master `4c422f34`、W2): チェックポイント 110 個は spike で全部一致。RTL は 110/110 pass、`fell_back` 0、4 コアで 61 分。SimPoint 区間による推定で、IPC の geomean は CINT 0.773、CFP 0.640、全体 0.692。低いのは bwaves (CPI 9.9)、mcf (6.0)、lbm (2.7)、zeusmp (2.6)。

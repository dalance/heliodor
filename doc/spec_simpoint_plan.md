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

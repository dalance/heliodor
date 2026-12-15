# Linux カーネルの更新 (7.1 → 7.3) 計画

2026-12-15 作成。branch `kernel/7.3`。フェーズは設けない (2026-12-15、ユーザ)。

## 1. 目的

試験に使う Linux カーネルを 7.1 から 7.3 の安定版 (v7.3.9) に上げる。設計 (RTL) は変えない。カーネルの更新で全ブートのサイクル数が動くので、基準を 1 回取り直す。

veryl は先に `98a8aa43` へ更新し、全ゲートのサイクル数が旧 veryl と一致することを確かめた (2026-12-15)。カーネルの更新で動くサイクル数は、カーネルとイメージの変更だけによる。

## 2. 決めたこと (2026-12-15、ユーザ)

- 版は 7.3 (v7.3.9)。7.4 (rc7) は待たない。7.3→7.4 の RISC-V の変更は IMSIC とコンテキストスイッチの小さな変更で、heliodor に効く変化はほぼ 7.1→7.3 の側にある (§3)。
- フェーズは設けない。
- OpenSBI は v1.9 (最新) のまま。U-Boot は v2026.10 のまま (v2027.01 はまだ rc)。

## 3. 7.1→7.3 で heliodor に関わる変更

RTL の新しい経路を使うもの (ゲートで確かめる):

- `update_mmu_cache` が ASID 指定の flush を使い、Svinval があれば `sinval.vma` 系を使う (7.3)。ブートで初めて Svinval の経路を通る。
- IOMMU のコマンドキューにロックが入り、書き込みと tail の更新を直列にした (7.3)。I/O のブートで確かめる。
- IMSIC の hart ごとの設定にゲストファイルの数 (`nr_guest_files`) が入った。
- PMU のドライバの修正 (オーバーフロー割り込みでのポインタの確認、カウンタのマスク)。Sscofpmf のオーバーフローの経路。
- vmalloc 領域のページフォールトで、Svvptc があっても必ず `sfence.vma` を出す (7.2)。
- ISA 拡張の検出が増えた: Zicclsm、Ziccamoa、Ziccif、Ziccrse、Za64rs (RVA23 の項目)、Ssccfg、Smcdeleg、Smcsrind/Sscsrind、Smcntrpmf、Ssqosid (7.3)。RVA23 の 5 つは DT に書き足す。残りは heliodor が持つかを確かめてから決める。

今の回避策に関わるもの:

- V の位置の揃っていないアクセスの速さの測定が同期処理になり、kthread で走らなくなった (7.3)。回避策 `CONFIG_RISCV_SLOW_VECTOR_UNALIGNED_ACCESS=y` は外せる見込み。
- getrandom vDSO で予約フィールドを 0 にする処理が `memset` を呼ばないようになった (7.3)。これは LLVM で起きた問題への修正で、heliodor の問題 (GCC の -Os で位置の揃っていない `memcpy` が関数呼び出しになる) が解けたとは限らない。書き換えを外して確かめる。

## 4. 手順

Phase 17 で決めた手順 (`doc/phase17_plan.md` の「カーネルの版を上げるとき」) に従う。

1. `build.sh` の `KERNEL_TAG` を `v7.3.9` にし (ソースは stable の tree から `test/linux/src/v7.3.9` へ)、土台の snapshot (`configs/kernel_base.config`) を新しい版の olddefconfig で作り直す。fragment (`kernel.frag`、`kernel_io.frag`) を当てた結果を、`build.sh` の必須の CONFIG の検査で確かめる。
2. heliodor 用のカーネルの patch (`linux-reri.patch`、`linux-dma.patch`) を新しい版に当て直す。
3. `build.sh` で `VDSO_GETRANDOM` を切っている書き換えを外し、ビルドが通るかを確かめる。通らなければ、`-O2` (`CC_OPTIMIZE_FOR_PERFORMANCE`) に変えて書き換えをなくすかを検討する。
4. `CONFIG_RISCV_SLOW_VECTOR_UNALIGNED_ACCESS=y` の回避策を外し、測定を戻す。
5. `/init` (`test/linux/init/init.c`) の出力の接頭辞 `71s init:` をカーネルの版によらない名前に変える (使っているのは `init.c` だけ)。
6. DT に RVA23 の拡張 (§3) を書き足す。
7. 全イメージ (`linux`、`io`、`guest`、`uboot`) を作り直し、hex を commit する。
8. ゲートを回す (§5)。

## 5. ゲートと基準

- 全ゲート: suite、litmus N=4 (W2/W4)、cosim N=1/N=2 (W2/W4)、N=4、hvlinux (W2/W4)、AXI N=1、U-Boot N=1、I/O N=1/N=2 (W2/W4)、`litmus_ioload_n4`、`linux_ioload_n4`。
- `/init` の検査 (V の自己試験、hotplug、cpuidle の電源断、PMU、RERI) と harness の検査 (Smepmp、Zkr) が全て通ること。
- 新しいサイクル数を CLAUDE.md、book (performance、verification)、README の基準にする。「Linux 7.1」の記述 (README、CLAUDE.md、book の introduction、performance、running-linux、soc-integration、verification) を 7.3 にし、book の日本語訳も合わせる。
- Verilator の N=2 と N=4 を最後に 1 回回す (veryl の更新分の確認も兼ねる)。

## 6. 危険

- 新しいカーネルが今まで通らなかった RTL の経路 (§3) を使い、不具合が見つかる可能性がある。その場合は RTL の修正として扱い、カーネル側で避けない。
- cosim (spike) が、カーネルの使う命令や CSR に未対応で不一致を出す可能性がある。

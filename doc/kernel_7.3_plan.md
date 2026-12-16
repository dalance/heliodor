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

## 7. 結果 (2026-12-16)

§4 からの変更:

- 手順 3: 書き換えを外すとビルドが通らない (GCC の -Os の問題は 7.3 でも残る)。書き換えを残す (ユーザ、案 A)。7.3 で `select VDSO_GETRANDOM` の行が変わったので、`build.sh` の置換を行の形によらないものにした。
- 手順 4: 測定は 7.3 で正しく動くが、W2 で hart あたり約 572 万サイクル (N=1 のブートの約 18 %) かかり、結果はいつも「遅い」。`CONFIG_RISCV_SLOW_VECTOR_UNALIGNED_ACCESS=y` を、理由を「結果の決まった測定を省く」に変えて残した (2026-12-16、ユーザ)。`io` は V なしの構成なので関係しない。
- 手順 6: DT には書き足さなかった。DT の `riscv,isa-extensions` は今も選んだ拡張だけを書いており、§3 の 5 つは検出されてもカーネルの動作を変えない (hwprobe と `/proc/cpuinfo` に出るだけ)。次にブートのイメージを作り直すとき (おそらく 7.4 への更新) に書き足す (2026-12-16、ユーザ)。
- `linux-reri.patch` は `drivers/misc` の IBM_ASM がなくなったため、IBMVMC の位置に付け直した。
- U-Boot のイメージは Phase 19 の前 (`74dffad8`) から作り直していなかった。今回の作り直しで Phase 19 の OpenSBI (HSM ドライバ) と DT (cpuidle) が初めて入り、サイクル数が増えた。カーネルによる増加ではない (7.1 のイメージで 31,525,563、電源断 0 回)。

ゲートは全て通った。cosim は全て不一致 0、`/init` と harness の検査も全て通った。RTL と litmus の hex は変えていないので、suite と litmus は回していない。

| 試験 | 7.1 | 7.3 | 差 |
|---|---|---|---|
| W2 N=1 (cosim) | 26,789,335 | 26,586,926 | −0.8 % |
| W2 N=2 (cosim) | 33,317,676 | 34,234,647 | +2.8 % |
| W2 N=4 | 42,086,521 | 40,451,015 | −3.9 % |
| W2 AXI N=1 | 28,657,249 | 27,989,561 | −2.3 % |
| W2 U-Boot N=1 | 31,525,563 | 33,829,356 | (上記) |
| W2 hvlinux | 15,464,547 | 15,180,247 | −1.8 % |
| W2 I/O N=1 | 31,984,721 | 31,435,217 | −1.7 % |
| W2 I/O N=2 | 32,531,549 | 32,708,941 | +0.5 % |
| W2 `linux_ioload_n4` | 41,803,214 | 40,938,739 | −2.1 % |
| W4 N=1 (cosim) | 22,999,583 | 22,998,338 | 0.0 % |
| W4 N=2 (cosim) | 29,175,620 | 29,121,550 | −0.2 % |
| W4 hvlinux | 13,969,124 | 14,104,554 | +1.0 % |
| W4 I/O N=1 | 25,461,642 | 25,322,050 | −0.5 % |
| W4 I/O N=2 | 26,458,682 | 26,941,261 | +1.8 % |

Verilator はカーネル更新のゲートにしない。veryl の更新の確認として、この後に別に回す。

# Machine-mode entry and trap vector of the checkpoint replay. The user
# context lives in frame (struct frame in replay.c): every trap saves it, calls
# trap() and resumes the user process from it.
#define REG(i) (8 * (i))
#define FREG(i) (8 * (32 + (i)))
#define FCSR (8 * 64)

	.option arch, +d
	.section .text.init
	.globl _start
_start:
	li t0, 0x6000
	csrs mstatus, t0
	la sp, stack_top
	la t0, trap_vector
	csrw mtvec, t0
	call boot
	j resume

	.align 2
trap_vector:
	csrrw t6, mscratch, t6
	.irp i, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30
	sd x\i, REG(\i)(t6)
	.endr
	csrr t5, mscratch
	sd t5, REG(31)(t6)
	.irp i, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
	fsd f\i, FREG(\i)(t6)
	.endr
	frcsr t5
	sd t5, FCSR(t6)
	la sp, stack_top
	mv a0, t6
	call trap

resume:
	la t6, frame
	csrw mscratch, t6
	.irp i, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
	fld f\i, FREG(\i)(t6)
	.endr
	ld t5, FCSR(t6)
	fscsr t5
	.irp i, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30
	ld x\i, REG(\i)(t6)
	.endr
	ld t6, REG(31)(t6)
	mret

	.section .image, "a"
	.globl image
image:
	.incbin IMAGE

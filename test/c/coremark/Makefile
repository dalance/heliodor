CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
SIZE    = riscv64-unknown-elf-size

PERFORMANCE_RUN = 1

# Two builds, each run for 1 and 10 iterations; the difference of the pair
# is the steady-state cost of 9 iterations (test/gates/perf_report.py):
#   coremark*     -O2, rv64imafdc (no B): the long-standing bench build
#   coremark_o3*  -O3, rv64gc with the B extension (Zba, Zbb, Zbs), closer to
#                 the conditions of published CoreMark/MHz figures
BASE_ARCH = -march=rv64imafdc -O2
PUB_ARCH  = -march=rv64gc_zba_zbb_zbs -O3

VARIANTS = coremark coremark10 coremark_o3 coremark_o3_10
coremark_FLAGS       = $(BASE_ARCH) -DITERATIONS=1
coremark10_FLAGS     = $(BASE_ARCH) -DITERATIONS=10
coremark_o3_FLAGS    = $(PUB_ARCH) -DITERATIONS=1
coremark_o3_10_FLAGS = $(PUB_ARCH) -DITERATIONS=10

CFLAGS = -mabi=lp64d -mcmodel=medany \
         -nostdlib -nostartfiles -ffreestanding -fno-builtin -fno-common \
         -Wno-implicit-function-declaration -Wno-implicit-int -Wno-unused-result \
         -I. -DPERFORMANCE_RUN=$(PERFORMANCE_RUN)
LDFLAGS = -T link.ld -nostdlib

HEX_DIR = ../../hex
ELF2HEX = python3 ../bin2hex.py

SRCS = start.S core_portme.c core_main.c core_list_join.c core_matrix.c core_state.c core_util.c

all: $(VARIANTS:%=$(HEX_DIR)/%.hex)

$(HEX_DIR)/%.hex: build/%/coremark.elf
	$(SIZE) $<
	$(OBJCOPY) -O binary $< build/$*/coremark.bin
	$(ELF2HEX) build/$*/coremark.bin $@ 0x80000000

OBJS = $(addsuffix .o,$(basename $(SRCS)))

define variant
build/$(1)/coremark.elf: $(addprefix build/$(1)/,$(OBJS))
	$$(CC) $$(LDFLAGS) -o $$@ $$^

build/$(1)/%.o: %.c
	@mkdir -p $$(dir $$@)
	$$(CC) $$(CFLAGS) $$($(1)_FLAGS) -c -o $$@ $$<

build/$(1)/%.o: %.S
	@mkdir -p $$(dir $$@)
	$$(CC) $$(CFLAGS) $$($(1)_FLAGS) -c -o $$@ $$<
endef
$(foreach v,$(VARIANTS),$(eval $(call variant,$(v))))

clean:
	rm -rf build $(VARIANTS:%=$(HEX_DIR)/%.hex)

.PHONY: all clean
.PRECIOUS: build/%/coremark.elf

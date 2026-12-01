# Builds pmu_compute-mode{0,1,2}.elf (arm-none-eabi-gcc).
CFLAGS = -mcpu=cortex-a9 -marm -O2 -ffreestanding -nostdlib -g
all: pmu_compute-mode0.elf pmu_compute-mode1.elf pmu_compute-mode2.elf
pmu_compute-mode%.elf: main.c link.ld
	arm-none-eabi-gcc $(CFLAGS) -DMODE=$* -T link.ld -o $@ main.c
clean:
	rm -f *.elf

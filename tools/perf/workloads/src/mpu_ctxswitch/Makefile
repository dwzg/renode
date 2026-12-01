# Builds mpu_ctxswitch-mode0.elf and mpu_ctxswitch-mode1.elf (arm-none-eabi-gcc).
CFLAGS = -mcpu=cortex-m4 -mthumb -O2 -ffreestanding -nostdlib -g
all: mpu_ctxswitch-mode0.elf mpu_ctxswitch-mode1.elf
mpu_ctxswitch-mode%.elf: main.c link.ld
	arm-none-eabi-gcc $(CFLAGS) -DMODE=$* -T link.ld -o $@ main.c
clean:
	rm -f *.elf

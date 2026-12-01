MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 1M }
ENTRY(_start)
SECTIONS {
    .text : { KEEP(*(.start)) *(.text*) *(.rodata*) } > RAM
    .bss (NOLOAD) : { _sbss = .; *(.bss*) *(COMMON) _ebss = .; } > RAM
    _estack = ORIGIN(RAM) + LENGTH(RAM);
}

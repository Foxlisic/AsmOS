/* AsmOS — сценарий компоновки программ на Си (шаг 29).
 * ld -m i386pe собирает из объектов ELF (gcc -m32) файл PE32 в том виде,
 * какой принимает загрузчик ядра (kernel/exec.inc.asm, pe_check):
 * база 0x40000000, три секции с границ страниц — .text (код и константы,
 * только чтение), .data, .bss; без релокаций и импорта; подсистема NATIVE
 * (ключи — в Makefile). Всё лишнее (.comment, .eh_frame...) — выбросить. */
OUTPUT_FORMAT(pei-i386)
ENTRY(_start)
SECTIONS
{
  . = 0x40001000;
  .text : {
    *crt0.o(.text)                      /* точка входа — первой */
    *(.text .text.*)
    *(.rodata .rodata.*)
  }
  .data ALIGN(0x1000) : { *(.data .data.*) }
  .bss ALIGN(0x1000) : { *(.bss .bss.*) *(COMMON) }
  /DISCARD/ : {
    *(.comment) *(.eh_frame*) *(.note*) *(.idata*) *(.reloc) *(.debug*)
  }
}

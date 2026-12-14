/* AsmOS — сценарий компоновки программ на Си (шаг 29).
 * ld -m i386pe собирает из объектов ELF (gcc -m32) файл PE32 в том виде,
 * какой принимает загрузчик ядра (kernel/exec.inc.asm, pe_check):
 * база 0x40000000, секции с границ страниц — .text (код), .rdata
 * (константы; обе — только чтение), .data, .bss; без релокаций и импорта;
 * подсистема NATIVE (ключи — в Makefile). Константы — отдельно от кода
 * (шаг 30): иначе проверка «команд новее 386» дизассемблирует таблицы
 * как код. Всё лишнее (.comment, .eh_frame...) — выбросить. */
OUTPUT_FORMAT(pei-i386)
ENTRY(_start)
SECTIONS
{
  . = 0x40001000;
  .text : {
    *crt0.o(.text)                      /* точка входа — первой */
    *(.text .text.*)
  }
  .rdata ALIGN(0x1000) : { *(.rodata .rodata.*) }
  .data ALIGN(0x1000) : { *(.data .data.*) }
  .bss ALIGN(0x1000) : { *(.bss .bss.*) *(COMMON) }
  /DISCARD/ : {
    *(.comment) *(.eh_frame*) *(.note*) *(.idata*) *(.reloc) *(.debug*)
  }
}

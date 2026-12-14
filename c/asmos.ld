/* AsmOS — сценарий компоновки программ на Си (шаг 29).
 * ld -m i386pe собирает из объектов ELF (gcc -m32) файл PE32 в том виде,
 * какой принимает загрузчик ядра (kernel/exec.inc.asm, pe_check):
 * база 0x40000000, секции с границ страниц — .text (код), .rdata
 * (константы; обе — только чтение), .data, .idata (импорт из LIBC.DLL,
 * шаг 32), .bss; без релокаций;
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
  /* Таблица импорта (шаг 32) — порядок частей, как в сценарии ld для PE:
     описатели, нулевой описатель, списки имён (ILT), IAT, имена */
  .idata ALIGN(0x1000) : {
    KEEP (SORT(*)(.idata$2))
    KEEP (SORT(*)(.idata$3))
    LONG (0); LONG (0); LONG (0); LONG (0); LONG (0);
    KEEP (SORT(*)(.idata$4))
    KEEP (SORT(*)(.idata$5))
    KEEP (SORT(*)(.idata$6))
    KEEP (SORT(*)(.idata$7))
  }
  .bss ALIGN(0x1000) : { *(.bss .bss.*) *(COMMON) }
  /DISCARD/ : {
    *(.comment) *(.eh_frame*) *(.note*) *(.reloc) *(.debug*)
  }
}

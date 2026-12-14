/* AsmOS — сценарий компоновки DLL на Си (шаг 32: /LIBC.DLL).
 * Как c/asmos.ld, но для --dll: база — из командной строки, а таблицы
 * экспорта (.edata) и релокаций (.reloc) ld строит сам — им тоже нужны
 * места. Все константы gcc (.rodata, .rodata.str1.1, ...) — в одну
 * секцию .rdata: иначе каждая заняла бы свою страницу. */
OUTPUT_FORMAT(pei-i386)
SECTIONS
{
  .text __image_base__ + __section_alignment__ : { *(.text .text.*) }
  .rdata ALIGN(0x1000) : { *(.rodata .rodata.*) }
  .data ALIGN(0x1000) : { *(.data .data.*) }
  .edata ALIGN(0x1000) : { *(.edata) }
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
  .reloc ALIGN(0x1000) : { *(.reloc) }
  /DISCARD/ : {
    *(.comment) *(.eh_frame*) *(.note*) *(.debug*)
  }
}

/* AsmOS — /SRC/second.c: вторая DLL (шаг 31). У TCC обе DLL получают
 * одну базу (0x90000000): вторую загрузчик ставит в другое место и
 * поправляет её адреса по релокациям (.reloc). */
static int factor = 3;                  /* адрес в коде — нужна релокация */

__attribute__((dllexport)) int second_mul(int x)
{
    return x * factor;
}

__attribute__((dllexport)) int *second_factor(void)
{
    return &factor;                     /* адрес данных DLL — после сдвига */
}

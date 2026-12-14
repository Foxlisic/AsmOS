/* AsmOS — /SRC/bad.c: ошибка компиляции (шаг 30, самопроверка ядра):
 * tcc должен сообщить об ошибке и вернуть ненулевой код. */
int main(void)
{
    return undefined_variable + ;
}

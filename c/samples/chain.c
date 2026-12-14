/* AsmOS — /SRC/chain.c: DLL, которой нужна другая DLL (шаг 32):
 *   > run tcc -shared -o chain.dll chain.c second.def
 * dlopen("chain.dll") загружает и second.dll; dlclose — выгружает обе. */
__attribute__((dllimport)) int second_mul(int x);

__attribute__((dllexport)) int chain_mul(int x)
{
    return second_mul(x) + 1;           /* x * 3 + 1 */
}

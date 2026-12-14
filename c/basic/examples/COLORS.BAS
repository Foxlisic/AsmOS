' SCREEN 0: 40 x 12, 16 colors
CLS
FOR c = 0 TO 15
    COLOR 15 - c, c
    LOCATE c MOD 12 + 1, (c \ 12) * 20 + 1
    PRINT " COLOR"; c; " ";
NEXT c
COLOR 14, 1
LOCATE 12, 22
PRINT " AsmOS Basic ";
COLOR 7, 0

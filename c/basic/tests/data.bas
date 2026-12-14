' DATA / READ / RESTORE
READ a, b$, c
PRINT a; b$; c
READ s$, t$
PRINT "["; s$; "]["; t$; "]"
RESTORE second
READ x, y
PRINT x + y
RESTORE
READ a
PRINT a
DIM m(3)
RESTORE second
FOR i = 0 TO 3: READ m(i): NEXT
PRINT m(0); m(1); m(2); m(3)
READ z
PRINT z
DATA 10, "hello, world", -2.5
DATA  plain text , ""
second:
DATA 1, 2
DATA &H10, 1E2

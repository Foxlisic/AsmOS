' Multiplication table and squares
CLS
COLOR 11
PRINT "  n   n^2  SQR(n)"
COLOR 7
FOR n = 1 TO 10
    PRINT TAB(2); n; TAB(7); n ^ 2; TAB(13); SQR(n)
NEXT n

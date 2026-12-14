' Towers of Hanoi: recursive SUB, SHARED counter
DECLARE SUB Move (n%, from$, to$, via$)
DIM SHARED moves%
INPUT "Disks (1-5)"; d%
IF d% < 1 OR d% > 5 THEN d% = 3
Move d%, "A", "C", "B"
PRINT
COLOR 14: PRINT "Moves:"; moves%

SUB Move (n%, from$, to$, via$)
    IF n% = 0 THEN EXIT SUB
    Move n% - 1, from$, via$, to$
    moves% = moves% + 1
    PRINT from$; "->"; to$; " ";
    Move n% - 1, via$, to$, from$
END SUB

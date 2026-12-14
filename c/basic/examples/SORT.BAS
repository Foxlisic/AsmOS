' Sorting: DATA -> array -> SUB, the array is passed as a()
DECLARE SUB SortNames (a$(), n%)
DECLARE SUB ShowAll (a$(), n%)
READ n%
DIM names$(1 TO n%)
FOR i% = 1 TO n%: READ names$(i%): NEXT
COLOR 14: PRINT "Before:": COLOR 7
ShowAll names$(), n%
SortNames names$(), n%
COLOR 14: PRINT "After:": COLOR 7
ShowAll names$(), n%
DATA 7
DATA Pascal, Basic, Fortran, Ada, Cobol, Lisp, Algol

' Bubble sort: a$(1..n%)
SUB SortNames (a$(), n%)
    FOR i% = 1 TO n% - 1
        FOR j% = 1 TO n% - i%
            IF a$(j%) > a$(j% + 1) THEN SWAP a$(j%), a$(j% + 1)
        NEXT
    NEXT
END SUB

SUB ShowAll (a$(), n%)
    FOR i% = LBOUND(a$) TO n%
        PRINT a$(i%); " ";
    NEXT
    PRINT
END SUB

' Scope: CONST visible, DEFINT, STATIC var, GOSUB inside SUB, nested calls
DEFINT A-Z
CONST LIMIT = 3
a = 7 / 2
PRINT a
Walk 1
PRINT Depth(5)
FOR i = 1 TO 2: Tick: NEXT
END

SUB Walk (n)
    IF n > LIMIT THEN EXIT SUB
    PRINT "walk"; n
    GOSUB more
    Walk n + 1
    EXIT SUB
more:
    PRINT "more"; n
    RETURN
END SUB

FUNCTION Depth (n)
    IF n = 0 THEN Depth = 0 ELSE Depth = 1 + Depth(n - 1)
END FUNCTION

SUB Tick
    STATIC calls
    calls = calls + 1
    FOR j = 1 TO calls
        PRINT "*";
    NEXT
    PRINT
END SUB

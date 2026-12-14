' SUB: CALL, implicit call, by reference, by value, locals, SHARED
DECLARE SUB Swap2 (a, b)
DECLARE SUB Show (s$, n%)
DIM SHARED total
x = 1: y = 2
CALL Swap2(x, y)
PRINT x; y
Swap2 x, y
PRINT x; y
Swap2 (x), y
PRINT x; y
Show "count", 3
CALL Inc: Inc: Inc
PRINT total
k = 5
Local
PRINT k
DIM arr(3)
Fill arr()
PRINT arr(0); arr(3)
v = 10
Twice arr(2)
PRINT arr(2)
CALL Counter: Counter: Counter
PRINT "end"
END

SUB Swap2 (a, b)
    t = a: a = b: b = t
END SUB

SUB Show (s$, n%)
    FOR i% = 1 TO n%
        PRINT s$; i%;
    NEXT
    PRINT
END SUB

SUB Inc
    total = total + 1
END SUB

SUB Local
    k = 99                  ' local, module k unchanged
    IF k = 99 THEN EXIT SUB
    PRINT "not here"
END SUB

SUB Fill (a())
    FOR i = LBOUND(a) TO UBOUND(a)
        a(i) = i + 100
    NEXT
END SUB

SUB Twice (n)
    n = n * 2
END SUB

SUB Counter STATIC
    c = c + 1
    PRINT "call"; c
END SUB

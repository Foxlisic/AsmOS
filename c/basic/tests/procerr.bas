' Errors of arrays and procedures; '@@ separates independent programs
DIM a(3)
a(4) = 1
'@@
DIM b(2)
DIM b(5)
'@@
DIM c(2, 2)
PRINT c(1)
'@@
x% = 1
Need x%
SUB Need (v!)
END SUB
'@@
Need 1, 2
SUB Need (v)
END SUB
'@@
CALL Missing(1)
'@@
PRINT "ok"
SUB Open
PRINT "no end"
'@@
PRINT Deep(1)
FUNCTION Deep (n)
    Deep = Deep(n + 1)
END FUNCTION
'@@
CONST K = 5
K = 6
'@@
PRINT "flow"
SUB Body
    PRINT "skipped"
END SUB
PRINT "after SUB"
EXIT SUB
'@@
GOTO inside
SUB S
inside:
END SUB
'@@
SUB T
    RETURN
END SUB
CALL T
'@@
x = Twice(2, 3)
FUNCTION Twice (n)
    Twice = n * 2
END FUNCTION
'@@
FOR i = 1 TO 2
    Bad
NEXT
SUB Bad
    NEXT
END SUB

' Control flow
FOR i = 1 TO 3: PRINT i;: NEXT i: PRINT
FOR i = 10 TO 1 STEP -4: PRINT i;: NEXT: PRINT
FOR i = 1 TO 0: PRINT "never": NEXT
FOR i = 1 TO 3
    FOR j = 1 TO 2
        PRINT i * 10 + j;
    NEXT j
NEXT i
PRINT
FOR i = 1 TO 10
    IF i = 4 THEN EXIT FOR
NEXT
PRINT "exit at"; i
x = 5
IF x > 3 THEN PRINT "big" ELSE PRINT "small"
IF x > 9 THEN PRINT "huge" ELSE PRINT "not huge"
IF x = 1 THEN
    PRINT "one"
ELSEIF x = 5 THEN
    PRINT "five"
    IF x > 0 THEN
        PRINT "positive"
    END IF
ELSE
    PRINT "other"
END IF
n = 0
WHILE n < 3
    n = n + 1
WEND
PRINT "while"; n
DO
    n = n - 1
LOOP UNTIL n = 0
PRINT "until"; n
DO WHILE n < 2
    n = n + 1
LOOP
PRINT "do while"; n
DO
    n = n + 1
    IF n = 5 THEN EXIT DO
LOOP
PRINT "exit do"; n
GOSUB sub1
GOTO 100
PRINT "skipped"
100 PRINT "line 100"
k = 0
again:
k = k + 1
IF k < 3 THEN GOTO again
PRINT "k ="; k
IF k = 3 THEN 200
PRINT "skipped too"
200 PRINT "done"
END
sub1:
PRINT "in sub"
RETURN

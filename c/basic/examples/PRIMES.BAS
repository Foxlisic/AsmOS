' Primes up to 200: FUNCTION IsPrime
DECLARE FUNCTION IsPrime% (n&)
CLS
COLOR 11: PRINT "Primes up to 200": COLOR 7
count = 0
FOR k& = 2 TO 200
    IF IsPrime%(k&) THEN PRINT RIGHT$("   " + STR$(k&), 4); : count = count + 1
NEXT
PRINT
COLOR 10: PRINT "Total:"; count

FUNCTION IsPrime% (n&)
    IsPrime% = 0
    IF n& < 2 THEN EXIT FUNCTION
    FOR d& = 2 TO SQR(n&)
        IF n& MOD d& = 0 THEN EXIT FUNCTION
    NEXT
    IsPrime% = -1
END FUNCTION

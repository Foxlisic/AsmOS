' FUNCTION: result, recursion, types, nesting
DECLARE FUNCTION Fact& (n%)
DECLARE FUNCTION Fib (n)
PRINT Fact&(10)
PRINT Fact(12)
PRINT Fib(15)
PRINT Max(3, 7) + Max(-1, -5)
PRINT Greet$("Bob")
PRINT Twice(Twice(3))
x = 4
PRINT Sq(x); x
PRINT Pi2
PRINT Sum(5)
PRINT Cnt(4)

FUNCTION Fact& (n%)
    IF n% <= 1 THEN Fact& = 1 ELSE Fact& = n% * Fact&(n% - 1)
END FUNCTION

FUNCTION Fib (n)
    IF n < 2 THEN
        Fib = n
        EXIT FUNCTION
    END IF
    Fib = Fib(n - 1) + Fib(n - 2)
END FUNCTION

FUNCTION Max (a, b)
    Max = a
    IF b > a THEN Max = b
END FUNCTION

FUNCTION Greet$ (who$)
    Greet$ = "Hi, " + who$ + "!"
END FUNCTION

FUNCTION Twice (v)
    Twice = v * 2
END FUNCTION

FUNCTION Sq (v)
    v = v * v                ' by reference: changes x
    Sq = v
END FUNCTION

FUNCTION Pi2
    Pi2 = 3.14159 * 2
END FUNCTION

FUNCTION Sum (n)
    FOR i = 1 TO n
        Sum = Sum + i        ' own name without () — current value
    NEXT
END FUNCTION

' EXIT FUNCTION on the line of the call: the caller continues mid-expression
FUNCTION Cnt (n)
    IF n < 1 THEN EXIT FUNCTION ELSE Cnt = Cnt(n - 1) + 1
END FUNCTION

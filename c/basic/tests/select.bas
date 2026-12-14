' SELECT CASE: values, lists, TO, IS, ELSE, strings, nesting, no match
FOR i = 1 TO 6
    SELECT CASE i
    CASE 1
        PRINT "one"
    CASE 2, 3
        PRINT "two or three"
    CASE 4 TO 5: PRINT "four..five"
    CASE ELSE
        PRINT "other"; i
    END SELECT
NEXT
s$ = "kiwi"
SELECT CASE s$
CASE IS < "b": PRINT "a-word"
CASE "kiwi", "lime"
    SELECT CASE LEN(s$)
    CASE IS >= 4: PRINT "long fruit"
    END SELECT
    PRINT "fruit"
CASE ELSE: PRINT "?"
END SELECT
SELECT CASE 10
CASE 1
    PRINT "no"
END SELECT
PRINT Grade$(95); Grade$(72); Grade$(10)
END

FUNCTION Grade$ (n)
    SELECT CASE n
    CASE IS >= 90: Grade$ = "A"
    CASE 70 TO 89: Grade$ = "B"
    CASE ELSE: Grade$ = "F"
    END SELECT
END FUNCTION
'@@
SELECT CASE 1
CASE 1
    PRINT "x"
'@@
SELECT CASE "a"
CASE 1
END SELECT

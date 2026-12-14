' INPUT inside a FUNCTION called from an expression
DECLARE FUNCTION AskNum (prompt$)
PRINT "Sum:"; AskNum("First") + AskNum("Second")
PRINT "Busy:"; Spin(2000000)

FUNCTION AskNum (prompt$)
    PRINT prompt$;
    INPUT n
    AskNum = n
END FUNCTION

' A long FUNCTION: Ctrl+Break stops it
FUNCTION Spin (n&)
    FOR i& = 1 TO n&
        s& = s& + 1
    NEXT
    Spin = s&
END FUNCTION

' AsmOS Basic: syntax highlighting demo
REM Keywords, numbers, strings, labels and comments
DECLARE SUB Box (x%, y%, w%, h%)
CONST PI = 3.14159
DIM names$(10), total&

CLS
PRINT "Hello from AsmOS Basic!"
FOR i% = 1 TO 10 STEP 2
    total& = total& + i% * &HFF     ' hex number
    IF total& > 1E+3 THEN EXIT FOR
NEXT i%
PRINT "Total ="; total&; LEFT$("Basic", 3)

again:
INPUT "Your name"; name$
IF LEN(name$) = 0 THEN GOTO again
PRINT "Hi, "; UCASE$(name$)
10 END

SUB Box (x%, y%, w%, h%)
    LINE (x%, y%)-(x% + w%, y% + h%), 14, B
END SUB

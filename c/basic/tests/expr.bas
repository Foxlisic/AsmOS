' Expressions and functions
PRINT 2 + 3 * 4; (2 + 3) * 4; 2 ^ 3 ^ 2; -2 ^ 2
PRINT 7 \ 2; -7 \ 2; 7 MOD 3; -7 MOD 3; 10 / 4
PRINT 5 > 3; 5 < 3; 5 = 5; 5 <> 5; 3 <= 3; 4 >= 5
PRINT NOT 0; 5 AND 3; 5 OR 3; 5 XOR 3
PRINT "ab" + "cd"; "ab" < "b"; LEN("hello")
PRINT LEFT$("BASIC", 3); RIGHT$("BASIC", 2); MID$("BASIC", 2, 3); MID$("BASIC", 4)
PRINT INSTR("hello world", "o"); INSTR(6, "hello world", "o"); INSTR("abc", "z")
PRINT ASC("A"); CHR$(66); UCASE$("mixed Case"); LCASE$("ABC")
PRINT "["; LTRIM$("  x  "); "]["; RTRIM$("  x  "); "]"
PRINT STR$(42); STR$(-3); VAL("12.5"); VAL("  7xyz"); VAL("&HFF")
PRINT ABS(-4); SGN(-2); SGN(0); INT(-2.5); FIX(-2.5); INT(2.7)
PRINT SQR(16); CINT(2.5); CINT(3.5); CLNG(-1.5)
PRINT HEX$(255); HEX$(-1); OCT$(8); SPACE$(2); "|"; STRING$(3, "*"); STRING$(2, 65)
PRINT &HFF; &H10 + 1; &O17
PRINT INT(SIN(0) * 1000); INT(COS(0)); INT(EXP(1) * 1000); INT(LOG(100) * 1000)

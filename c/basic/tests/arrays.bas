' Arrays: DIM, bounds, multi-dim, auto-dim, ERASE, REDIM
DIM a(5), b%(1 TO 3, 2), n$(2)
FOR i = 0 TO 5: a(i) = i * i: NEXT
PRINT a(0); a(3); a(5)
PRINT LBOUND(b%, 1); UBOUND(b%, 1); LBOUND(b%, 2); UBOUND(b%, 2)
FOR i = 1 TO 3: FOR j = 0 TO 2: b%(i, j) = i * 10 + j: NEXT j, i
PRINT b%(1, 0); b%(2, 1); b%(3, 2)
n$(0) = "zero": n$(2) = "two"
PRINT n$(0); "|"; n$(1); "|"; n$(2)
c(7) = 42
PRINT c(7); UBOUND(c)
x = 3: a(x - 1) = a(x) + 1
PRINT a(2)
ERASE a
PRINT a(1)
REDIM d&(10 TO 12)
d&(11) = 100000
REDIM d&(-2 TO 2)
PRINT d&(0); LBOUND(d&); UBOUND(d&)
DIM w AS STRING, k(3) AS INTEGER
w = "typed": k(1) = 2.5: k(2) = 3.5
PRINT w; k(1); k(2)
SWAP n$(0), n$(2)
PRINT n$(0); n$(2)

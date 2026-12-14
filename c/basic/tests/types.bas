' Types: INTEGER, LONG, SINGLE, DOUBLE, STRING
a% = 32767
b& = a% + 1
PRINT a%; b&
c% = 2.5: d% = 3.5: e% = -2.5
PRINT c%; d%; e%
f! = 1 / 3: g# = 1 / 3#
PRINT f!; g#
h = 10 / 4
PRINT h
DIM count AS INTEGER, title AS STRING
count = 7.6
title = "dim"
PRINT count; count%; title
CONST limit = 100
PRINT limit
x$ = "left": y$ = "right"
SWAP x$, y$
PRINT x$; " "; y$
p = 1: q = 2
SWAP p, q
PRINT p; q
z& = 100000 * 3
PRINT z&
PRINT 100000 * 300; -2147483647; STR$(70000& * 1000)

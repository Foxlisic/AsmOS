' PRINT USING and SELECT CASE: a small invoice
DECLARE FUNCTION Discount (qty%)
CLS
COLOR 14: PRINT "Item        Qty   Price": COLOR 7
total = 0
FOR i = 1 TO 4
    READ item$, qty%, price
    sum = qty% * price * (1 - Discount(qty%))
    total = total + sum
    PRINT USING "\         \ ### $$##.##"; item$; qty%; sum
NEXT
PRINT STRING$(24, "-")
COLOR 10: PRINT USING "Total:        **$#,###.##"; total
DATA Pencil, 12, 0.35, Notebook, 3, 2.5
DATA Disk 3.5in, 50, 0.9, Mouse, 1, 15

FUNCTION Discount (qty%)
    SELECT CASE qty%
    CASE IS >= 50: Discount = .2
    CASE 10 TO 49: Discount = .1
    CASE ELSE: Discount = 0
    END SELECT
END FUNCTION

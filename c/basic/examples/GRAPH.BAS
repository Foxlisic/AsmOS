' SCREEN 13: 320 x 200, colors 0..255 (shown as the nearest of 16)
SCREEN 13
FOR i = 0 TO 15                       ' color bars
    LINE (i * 20, 0)-(i * 20 + 19, 15), i, BF
NEXT
LINE (10, 30)-(150, 120), 15, B       ' a house
LINE (10, 30)-(80, 5), 12
LINE -(150, 30), 12
LINE (60, 80)-(95, 120), 6, BF
CIRCLE (120, 60), 12, 14
PAINT (120, 60), 14, 14
FOR r = 10 TO 60 STEP 10              ' rings
    CIRCLE (240, 110), r, 9 + r \ 10
NEXT
CIRCLE (240, 110), 70, 10, 0, 3.14159
FOR x = 0 TO 319                      ' sine wave
    PSET (x, 165 + SIN(x / 20) * 20), 11
NEXT
COLOR 14
LOCATE 12, 1: PRINT "SCREEN 13 in AsmOS Basic";

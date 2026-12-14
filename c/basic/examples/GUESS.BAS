' Guess the number (1..100)
RANDOMIZE TIMER
secret = INT(RND * 100) + 1
tries = 0
COLOR 14: PRINT "Guess my number (1-100)"
COLOR 7
DO
    INPUT "Your guess"; g
    tries = tries + 1
    IF g < secret THEN
        PRINT "Too small"
    ELSEIF g > secret THEN
        PRINT "Too big"
    END IF
LOOP UNTIL g = secret
COLOR 10: PRINT "Right! Tries:"; tries

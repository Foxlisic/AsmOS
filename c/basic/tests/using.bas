' PRINT USING: numbers, signs, $$, **, commas, ^^^^, strings, literal text
PRINT USING "###.##"; 3.14159
PRINT USING "###.##"; -3.146
PRINT USING "##.##"; 123.4
PRINT USING "#,###.##"; 1234.5
PRINT USING "$$###.##"; 12.5
PRINT USING "**###"; 42
PRINT USING "**$#,###.##"; 1234.567
PRINT USING "+##.#"; 3
PRINT USING "+##.#"; -3
PRINT USING "##.#-"; -3
PRINT USING "##.#+"; 3
PRINT USING "##.##^^^^"; 234.56
PRINT USING "#.##"; .5
PRINT USING ".##"; .5
PRINT USING "###"; 2.5; 3.5
PRINT USING "!|"; "hello"
PRINT USING "&|"; "hello"
PRINT USING "\  \|"; "hello"
PRINT USING "\ \|"; "hi"
PRINT USING "## "; 1; 2; 3
PRINT USING "Total: ###"; 42
PRINT USING "_###"; 5
PRINT USING "x ## y ## z"; 1
a$ = "Item"
PRINT USING "& costs $$##.##"; a$; 9.5
PRINT USING "##"; 7;
PRINT "|"
'@@
PRINT USING "no fields"; 1
'@@
PRINT USING "##"; "text"

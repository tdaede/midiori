# set has060x and hlkx environment vars as appropriate
./srcconv.py ptplayer.asm > ptplayer_conv.asm
run68 $has060x -o MP.o main.asm
run68 $hlkx MP.o

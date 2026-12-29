# set has060x and hlkx environment vars as appropriate
run68 $has060x -i../include -w2 -o PCM8PP.o pcm8pp.asm && run68 $hlkx pcm8pp.o

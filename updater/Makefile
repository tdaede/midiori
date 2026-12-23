# naming taken from the XC Manual
CC = cc
CFLAGS = /Fc /O

AS = as
ASFLAGS =

# can't figure out how to link libc with lk so just use cc
LC = cc
LFLAGS = /Y

OBJS = updater.o flash.o
CINC = flash.h

BIN = updater.X

$(BIN): $(OBJS)
	$(LC) $(LFLAGS) /Fx$@ $(OBJS) $(LIB)

%.o: %.c $(CINC)
	$(CC) $(CFLAGS) $<

%.o: %.s
	$(AS) $(AFLAGS) $<

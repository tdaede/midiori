# naming taken from the XC Manual
CC = cc
CFLAGS = /Fc /O

AS = as
ASFLAGS =

# can't figure out how to link libc with lk so just use cc
LC = cc
LFLAGS = /Y

COMMON_OBJS = util.o flash.o
CINC = flash.h util.h

updater.X: updater.o $(COMMON_OBJS)
	$(LC) $(LFLAGS) /Fx$@ updater.o $(COMMON_OBJS)

# Do not use this one if you are just trying to update!
danger.X: danger.o $(COMMON_OBJS)
	$(LC) $(LFLAGS) /Fx$@ danger.o $(COMMON_OBJS)

%.o: %.c $(CINC)
	$(CC) $(CFLAGS) $<

%.o: %.s
	$(AS) $(AFLAGS) $<

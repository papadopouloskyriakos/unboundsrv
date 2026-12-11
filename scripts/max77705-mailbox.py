#!/usr/bin/env python3
"""Talk to the MAX77705 USB-C/PD block from the running phone (run as root ON THE PHONE).

  max77705-mailbox.py status            dump the status registers
  max77705-mailbox.py op <hex bytes>    send one opcode + data through the mailbox, print reply

Examples: `op 05` reads the D+/D- switch, `op 30` the PD source
caps, `op 48 09 01 80 00 ff` sends Discover Identity, `op 48 09 04 81 01 ff` enters DP alt mode.
Uses I2C_SLAVE_FORCE next to the kernel driver: fine for a look, do not run it in a loop.
"""
import fcntl, os, sys, time
I2C_SLAVE_FORCE = 0x0706
fd = os.open("/dev/i2c-1", os.O_RDWR)
fcntl.ioctl(fd, I2C_SLAVE_FORCE, 0x25)
def rd(reg, n=1):
    os.write(fd, bytes([reg])); return os.read(fd, n)
def wr(reg, *data):
    os.write(fd, bytes([reg, *data]))
def op(opcode, *data, n=32):
    wr(0x21, opcode, *data)
    wr(0x41, 0x00)
    time.sleep(0.3)
    return rd(0x51, n).hex()
if sys.argv[1] == "status":
    for r in (0x00,0x01,0x06,0x07,0x08,0x09,0x0a,0x0b,0x0c,0x0d):
        print("reg %02x = %s" % (r, rd(r).hex()))
elif sys.argv[1] == "op":
    a = [int(x,16) for x in sys.argv[2:]]
    print("op", sys.argv[2:], "->", op(*a))

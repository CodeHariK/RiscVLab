# The disk lesson 31 reads: 4 sectors of 512 bytes (2 KiB), which xv6
# would see as 2 blocks of 1024 bytes. Not a program: only data. The
# Makefile copies the .data section out byte for byte into
# build/lessons/disks/31_virtio_disk.img, so the first byte here is the
# first byte of sector 0.

    .data
block0:                         # sectors 0 and 1
    .ascii "This is block 0 (sectors 0 and 1). Lesson 31 reads block 1.\n"
    .balign 1024, 0
block1:                         # sectors 2 and 3: what the lesson reads
    .asciz "Hello from the disk!\n"
    .balign 1024, 0

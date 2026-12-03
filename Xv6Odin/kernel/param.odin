package kernel

// Limits, as in xv6's kernel/param.h. More come with the parts that use
// them.

NCPU :: 8 // most harts the kernel can run on (entry.S has a stack for each)
NPROC :: 64 // most processes
ROOTDEV :: 1 // device number of the file system's disk
MAXOPBLOCKS :: 10 // most blocks one file system operation writes
LOGBLOCKS :: MAXOPBLOCKS * 3 // most data blocks in the on-disk log
NBUF :: MAXOPBLOCKS * 3 // blocks the buffer cache holds
MAXARG :: 32 // most exec arguments
MAXPATH :: 128 // longest path name

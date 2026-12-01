package kernel

// Limits, as in xv6's kernel/param.h. More come with the parts that use
// them.

NCPU :: 8 // most harts the kernel can run on (entry.S has a stack for each)
NPROC :: 64 // most processes

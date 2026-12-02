        # Reading and writing control and status registers, and the few
        # other instructions Odin can't write itself: xv6's kernel/riscv.h
        # does these with inline assembly; here each is a tiny function
        # (riscv.odin declares them). r_x returns CSR x in a0; w_x writes
        # a0 to it.
        #
        # A CSR instruction names its register in its encoding, so each
        # register needs its own function: there is no "read CSR number n".

        .section .text
        .macro csr_reader name, csr
        .global r_\name
r_\name:
        csrr a0, \csr
        ret
        .endm

        .macro csr_writer name, csr
        .global w_\name
w_\name:
        csrw \csr, a0
        ret
        .endm

        # Machine mode (start.odin).
        csr_reader mhartid, mhartid
        csr_reader mstatus, mstatus
        csr_writer mstatus, mstatus
        csr_writer mepc, mepc
        csr_writer medeleg, medeleg
        csr_writer mideleg, mideleg
        csr_writer pmpaddr0, pmpaddr0
        csr_writer pmpcfg0, pmpcfg0
        csr_reader menvcfg, menvcfg
        csr_writer menvcfg, menvcfg
        csr_reader mcounteren, mcounteren
        csr_writer mcounteren, mcounteren

        # Supervisor mode.
        csr_reader sstatus, sstatus
        csr_writer sstatus, sstatus
        csr_reader sie, sie
        csr_writer sie, sie
        csr_writer satp, satp
        csr_reader satp, satp
        csr_writer stvec, stvec
        csr_reader sepc, sepc
        csr_writer sepc, sepc
        csr_reader scause, scause
        csr_reader stval, stval
        csr_writer stimecmp, stimecmp
        csr_reader time, time

        # Read sstatus and clear the bits given in a0, in one instruction
        # (csrrc): push_off turns interrupts off and learns whether they
        # were on, with nothing able to happen in between.
        .global rc_sstatus
rc_sstatus:
        csrrc a0, sstatus, a0
        ret

        # Supervisor interrupts on and off: sstatus.SIE (bit 1).
        .global intr_on
intr_on:
        csrsi sstatus, 2
        ret
        .global intr_off
intr_off:
        csrci sstatus, 2
        ret

        # Flush the TLB: all remembered translations (rs1 = rs2 = zero).
        .global sfence_vma
sfence_vma:
        sfence.vma zero, zero
        ret

        # Order memory-mapped device accesses (and memory the device reads
        # or writes, as the virtio queues) against each other.
        .global io_fence
io_fence:
        fence iorw, iorw
        ret

        # Wait for an interrupt (the hart may sleep until one is pending).
        .global wfi
wfi:
        wfi
        ret

        # tp holds the hart's number (cpuid): set once by start.
        .global r_tp
r_tp:
        mv a0, tp
        ret
        .global w_tp
w_tp:
        mv tp, a0
        ret

        # Return from machine mode to the mode in mstatus.MPP, at mepc.
        .global mret
mret:
        mret

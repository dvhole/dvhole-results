// reqproof suggested test for lowRISC Ibex: what the compliance suite never reaches.
// Runs on reqproof_suggested_top.sv. Self-checking: each check writes its number to the
// control device on failure; the whole program ends with PASS (1). Expected values come
// from the requirements (see the README), the RISC-V privileged
// specification and Ibex's documentation, not from running the design.
//
// Register use: s0 = control device, s10 = data area; s7, s8, s11 belong to the trap and
// debug handlers; s9 and a7 to the check macros. The main program uses the rest.

#define CTL      0x30000
#define DATA     0x8000
// data area offsets
#define REC_COUNT   0
#define REC_EPC     4
#define REC_CAUSE   8
#define REC_TVAL    12
#define REC_STATUS  16
#define REC_VEC     20
#define RESUME      24
#define NMI_TEST    28
#define NMI_INNER   32
#define D_COUNT     40
#define D_DPC       44
#define D_DCSR      48
#define D_MODE      52
#define D_EXC       56
#define D_INNER     60
#define D_STEP_DPC  64
#define D_STEP_DCSR 68
#define D_EXCTEST   72
#define D_IRQTEST   76
#define D_SETEBM    80
#define HI_SEEN     84
// CSRs by number
#define MSTATUS   0x300
#define MISA      0x301
#define MIE       0x304
#define MTVEC     0x305
#define MCOUNTINH 0x320
#define MSCRATCH  0x340
#define MEPC      0x341
#define MCAUSE    0x342
#define MTVAL     0x343
#define MIP       0x344
#define DCSR      0x7b0
#define DPC       0x7b1
#define MCYCLE    0xb00
#define MINSTRET  0xb02
#define MHARTID   0xf14
#define DRET      .word 0x7b200073
#define WRITE_RO_CSR .word 0xc0001073   /* csrrw x0, cycle, x0: write to a read-only CSR */

.macro EXPECT reg, val, code
  li s9, \val
  beq \reg, s9, 9f
  li a7, \code
  j fail
9:
.endm
.macro EXPECT_REG ra, rb, code
  beq \ra, \rb, 9f
  li a7, \code
  j fail
9:
.endm
.macro STEP n
  li a7, \n
  sw a7, 12(s0)
.endm
.macro NOPS n
  .rept \n
  nop
  .endr
.endm
// A reserved 16-bit encoding must raise an illegal instruction exception with mtval the
// encoding itself (Ibex documentation: compressed instructions are not expanded in mtval).
// A c.nop follows it, so that the handler's mepc + 4 continues after both.
.macro C_ILLEGAL enc, code
  .balign 4
  lw s1, REC_COUNT(s10)
1:
  .half \enc
  .half 0x0001
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, \code
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 2, \code+1
  lw a0, REC_EPC(s10)
  la a1, 1b
  EXPECT_REG a0, a1, \code+2
  lw a0, REC_TVAL(s10)
  EXPECT a0, \enc, \code+3
.endm

  .option norvc
  .text
  .globl reset

// ---------------- vector table at mtvec base 0 (vectored mode) ----------------
  .org 0x0
  j exc_handler            // 0: exceptions
  .rept 2
  j bad_vector
  .endr
  j vec_sw                 // 3: machine software interrupt, base + 0x0C
  .rept 3
  j bad_vector
  .endr
  j vec_timer              // 7: machine timer interrupt, base + 0x1C
  .rept 3
  j bad_vector
  .endr
  j vec_ext                // 11: machine external interrupt, base + 0x2C
  .rept 19
  j bad_vector
  .endr
  j vec_nmi                // 31: NMI, base + 0x7C
  .org 0x80
reset:                     // RST-001: the first fetch is boot address 0 with low byte 0x80
  j start

vec_sw:    li s11, 3
           j irq_common
vec_timer: li s11, 7
           j irq_common
vec_ext:   li s11, 11
           j irq_common
vec_nmi:   li s11, 31
           j irq_common
bad_vector:
  li a7, 99
  j fail

exc_handler:
  sw zero, REC_VEC(s10)
  csrr s8, MEPC
  sw s8, REC_EPC(s10)
  csrr s8, MCAUSE
  sw s8, REC_CAUSE(s10)
  csrr s8, MTVAL
  sw s8, REC_TVAL(s10)
  csrr s8, MSTATUS
  sw s8, REC_STATUS(s10)
  lw s8, REC_COUNT(s10)
  addi s8, s8, 1
  sw s8, REC_COUNT(s10)
  csrr s8, MEPC            // every trapping instruction here is 4 bytes long
  addi s8, s8, 4
  csrw MEPC, s8
  mret

irq_common:
  sw s11, REC_VEC(s10)
  csrr s8, MEPC
  sw s8, REC_EPC(s10)
  csrr s8, MCAUSE
  sw s8, REC_CAUSE(s10)
  csrr s8, MTVAL
  sw s8, REC_TVAL(s10)
  csrr s8, MSTATUS
  sw s8, REC_STATUS(s10)
  lw s8, REC_COUNT(s10)
  addi s8, s8, 1
  sw s8, REC_COUNT(s10)
  li s8, CTL
  sw zero, 4(s8)           // drop every interrupt line
  NOPS 4
  li s8, 31
  bne s11, s8, 2f
  lw s8, NMI_TEST(s10)
  beqz s8, 2f
  // IRQ-005: inside the NMI handler, an enabled pending timer interrupt must wait for MRET
  sw zero, NMI_TEST(s10)
  li s8, CTL
  li s11, 2
  sw s11, 4(s8)
  li s8, 0x80
  csrs MIE, s8
  li s8, 8
  csrs MSTATUS, s8
  NOPS 12
  lw s8, REC_COUNT(s10)
  sw s8, NMI_INNER(s10)
2:
  lw s8, RESUME(s10)       // return to M-mode at RESUME instead of mepc
  beqz s8, 3f
  csrw MEPC, s8
  sw zero, RESUME(s10)
  li s8, 0x1800
  csrs MSTATUS, s8
3:
  mret

// ---------------- a second mtvec base, for TRP-004 with a base other than 0 ----------------
  .org 0x800
hi_base:
  li s11, 1
  sw s11, HI_SEEN(s10)
  j exc_handler

// ---------------- debug mode: DmHaltAddr 0x1000, DmExceptionAddr 0x1100 ----------------
  .org 0x1000
dbg_entry:
  j dbg_body

  .org 0x1100
dbg_exc:
  li s7, 1
  sw s7, D_EXC(s10)
  j dbg_after_exc

dbg_body:
  lw s8, D_COUNT(s10)
  addi s8, s8, 1
  sw s8, D_COUNT(s10)
  csrr s8, DCSR
  srli s11, s8, 6
  andi s11, s11, 7
  li s7, 4
  bne s11, s7, 1f
  // entry after a single step
  sw s8, D_STEP_DCSR(s10)
  csrr s7, DPC
  sw s7, D_STEP_DPC(s10)
  andi s8, s8, -5          // step off
  li s7, 0x8000
  not s7, s7
  and s8, s8, s7           // ebreakm off
  csrw DCSR, s8
  NOPS 4
  DRET
1:
  sw s8, D_DCSR(s10)
  csrr s7, DPC
  sw s7, D_DPC(s10)
  li s7, CTL
  sw zero, 4(s7)           // drop debug_req
  NOPS 4
  lw s7, D_MODE(s10)
  li s11, 1
  beq s7, s11, dbg_ebreak
  li s11, 2
  beq s7, s11, dbg_step
  // halt request
  lw s7, D_EXCTEST(s10)
  beqz s7, dbg_after_exc
  sw zero, D_EXCTEST(s10)
  WRITE_RO_CSR             // DBG-003: an exception in debug mode goes to DmExceptionAddr
dbg_after_exc:
  lw s7, D_IRQTEST(s10)
  beqz s7, 3f
  // IRQ-005: no interrupt is taken in debug mode
  sw zero, D_IRQTEST(s10)
  li s7, CTL
  li s11, 2
  sw s11, 4(s7)
  li s7, 0x80
  csrs MIE, s7
  li s7, 8
  csrs MSTATUS, s7
  NOPS 12
  lw s7, REC_COUNT(s10)
  sw s7, D_INNER(s10)
3:
  lw s7, D_SETEBM(s10)
  beqz s7, 4f
  sw zero, D_SETEBM(s10)
  li s7, 0x8000
  or s8, s8, s7            // dcsr.ebreakm: EBREAK enters debug mode
  csrw DCSR, s8
4:
  NOPS 4
  DRET
dbg_ebreak:
  csrr s7, DPC
  addi s7, s7, 4
  csrw DPC, s7
  NOPS 4
  DRET
dbg_step:
  csrr s7, DPC
  addi s7, s7, 4
  csrw DPC, s7
  ori s8, s8, 4            // dcsr.step
  csrw DCSR, s8
  NOPS 4
  DRET

// ---------------- main program ----------------
  .org 0x1400
start:
  li s10, DATA
  li s0, CTL
  mv t0, s10
  li t1, 128
1:
  sw zero, 0(t0)
  addi t0, t0, 4
  addi t1, t1, -1
  bnez t1, 1b

  // CSR-003 mtvec: reset value is the boot address with MODE vectored; bits 7:2 read 0
  STEP 1
  csrr a0, MTVEC
  EXPECT a0, 0x00000001, 101
  li a1, 0x00000400
  csrw MTVEC, a1
  csrr a0, MTVEC
  EXPECT a0, 0x00000401, 102
  li a1, 0x000004FC
  csrw MTVEC, a1
  csrr a0, MTVEC
  EXPECT a0, 0x00000401, 103
  csrw MTVEC, zero
  csrr a0, MTVEC
  EXPECT a0, 0x00000001, 104

  // CSR-001 misa: MXL 1 and I, M, C, U set; writes change nothing
  STEP 2
  csrr a0, MISA
  li a1, 0xC0101104
  and a2, a0, a1
  EXPECT a2, 0x40101104, 111
  li a1, -1
  csrw MISA, a1
  csrr a3, MISA
  EXPECT_REG a3, a0, 112
  csrw MISA, zero
  csrr a3, MISA
  EXPECT_REG a3, a0, 113
  // CSR-002 mhartid reads hart_id_i (5 in this top-level)
  csrr a0, MHARTID
  EXPECT a0, 5, 121
  // CSR-004 mscratch
  li a1, 0x5A5AA5A5
  csrw MSCRATCH, a1
  csrr a0, MSCRATCH
  EXPECT_REG a0, a1, 131

  // CNT-002 mcountinhibit keeps bits 0 and 2 only (no MHPM counters)
  STEP 3
  li a1, -1
  csrw MCOUNTINH, a1
  csrr a0, MCOUNTINH
  EXPECT a0, 5, 141
  csrr a2, MCYCLE
  csrr a3, MINSTRET
  NOPS 10
  csrr a4, MCYCLE
  csrr a5, MINSTRET
  EXPECT_REG a2, a4, 142   // CNT-001: inhibited counters stand still
  EXPECT_REG a3, a5, 143
  csrw MCOUNTINH, zero
  csrr a0, MCOUNTINH
  EXPECT a0, 0, 144
  // CNT-001: minstret counts the read and ten nops; mcycle at least as many cycles
  csrr a2, MINSTRET
  NOPS 10
  csrr a3, MINSTRET
  sub a4, a3, a2
  EXPECT a4, 11, 151
  csrr a2, MCYCLE
  NOPS 10
  csrr a3, MCYCLE
  sub a4, a3, a2
  sltiu a5, a4, 11
  EXPECT a5, 0, 152

  // EXC-001, TRP-001, TRP-002, TRP-004: illegal instruction, taken with MIE set
  STEP 4
  csrw MIE, zero
  li a1, 8
  csrs MSTATUS, a1
  lw s1, REC_COUNT(s10)
L_ill1:
  WRITE_RO_CSR
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 161
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 2, 162
  lw a0, REC_EPC(s10)
  la a1, L_ill1
  EXPECT_REG a0, a1, 163
  lw a0, REC_TVAL(s10)
  EXPECT a0, 0xc0001073, 164   // mtval: the faulting instruction (Ibex documentation)
  lw a0, REC_VEC(s10)
  EXPECT a0, 0, 165            // exceptions go to the mtvec base
  lw a0, REC_STATUS(s10)
  andi a1, a0, 0x88
  EXPECT a1, 0x80, 166         // in the handler: MIE 0, MPIE 1 (the old MIE)
  li a1, 0x1800
  and a1, a0, a1
  EXPECT a1, 0x1800, 167       // MPP: machine mode
  csrr a0, MSTATUS
  andi a1, a0, 0x88
  EXPECT a1, 0x88, 168         // TRP-003: after MRET MIE = old MPIE = 1, MPIE = 1
  // the same with MIE clear before the trap
  li a1, 8
  csrc MSTATUS, a1
L_ill2:
  WRITE_RO_CSR
  lw a0, REC_STATUS(s10)
  andi a1, a0, 0x88
  EXPECT a1, 0x00, 171
  csrr a0, MSTATUS
  andi a1, a0, 0x88
  EXPECT a1, 0x80, 172
  // an undefined opcode (custom-0, not implemented)
L_ill3:
  .word 0x0000000b
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 2, 173
  lw a0, REC_EPC(s10)
  la a1, L_ill3
  EXPECT_REG a0, a1, 174

  // EXC-003 ECALL in M-mode, EXC-005 EBREAK with dcsr.ebreakm clear
  STEP 5
L_ecall:
  ecall
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 11, 181
  lw a0, REC_EPC(s10)
  la a1, L_ecall
  EXPECT_REG a0, a1, 182
L_ebreak:
  ebreak
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 3, 183
  lw a0, REC_EPC(s10)
  la a1, L_ebreak
  EXPECT_REG a0, a1, 184
  // EXC-004: bus errors give access faults, mtval the address
  li a2, 0x40000000
L_ld:
  lw a3, 0(a2)
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 5, 191
  lw a0, REC_TVAL(s10)
  EXPECT_REG a0, a2, 192
  lw a0, REC_EPC(s10)
  la a1, L_ld
  EXPECT_REG a0, a1, 193
  addi a2, a2, 4
L_st:
  sw a3, 0(a2)
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 7, 194
  lw a0, REC_TVAL(s10)
  EXPECT_REG a0, a2, 195
  lw a0, REC_EPC(s10)
  la a1, L_st
  EXPECT_REG a0, a1, 196
  // TRP-003: MRET continues at mepc
  la a1, L_mret_target
  csrw MEPC, a1
  li a1, 0x1800
  csrs MSTATUS, a1
  mret
  li a7, 197
  j fail
L_mret_target:
  // DBG-001: DRET outside debug mode is an illegal instruction
L_dret:
  DRET
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 2, 201
  lw a0, REC_EPC(s10)
  la a1, L_dret
  EXPECT_REG a0, a1, 202

  // MEM-004, MEM-006: misaligned accesses complete without an exception
  STEP 6
  lw s1, REC_COUNT(s10)
  li a2, DATA + 0x101
  li a3, 0x44332211
  sw a3, 0(a2)
  lbu a0, 0(a2)
  EXPECT a0, 0x11, 211
  lbu a0, 3(a2)
  EXPECT a0, 0x44, 212
  lbu a0, -1(a2)
  EXPECT a0, 0, 213
  lbu a0, 4(a2)
  EXPECT a0, 0, 214
  lw a0, 0(a2)
  EXPECT_REG a0, a3, 215
  li a2, DATA + 0x113          // halfword at byte offset 3 crosses into the next word
  li a3, 0xBEEF
  sh a3, 0(a2)
  lbu a0, 0(a2)
  EXPECT a0, 0xEF, 216
  lbu a0, 1(a2)
  EXPECT a0, 0xBE, 217
  lbu a0, -1(a2)
  EXPECT a0, 0, 218
  lbu a0, 2(a2)
  EXPECT a0, 0, 219
  lh a0, 0(a2)
  li a1, 0xFFFFBEEF
  EXPECT_REG a0, a1, 220
  lw s2, REC_COUNT(s10)
  EXPECT_REG s2, s1, 221

  // FENC-001: FENCE.I makes a just-written instruction visible. The divide holds the
  // pipeline so that the prefetch buffer already holds the old instruction at L_patch when
  // the store changes it (without FENCE.I the old one runs; checked with FENCE_I_OFF).
  STEP 7
  la a2, L_patch
  li a3, 0x00200513            // addi a0, x0, 2
  li t1, 1000
  li t2, 7
  div t0, t1, t2
  sw a3, 0(a2)
#ifdef FENCE_I_OFF
  nop
#else
  fence.i
#endif
L_patch:
  addi a0, x0, 1
  EXPECT a0, 2, 231

  // IRQ-002 timer interrupt: needs both mstatus.MIE and mie.MTIE; TRP-004 vector 7
  STEP 8
  csrw MIE, zero
  li a1, 8
  csrc MSTATUS, a1
  li a1, 0x80
  csrw MIE, a1
  lw s1, REC_COUNT(s10)
  li a1, 2
  sw a1, 4(s0)
  NOPS 10
  lw s2, REC_COUNT(s10)
  EXPECT_REG s2, s1, 241       // IRQ-001: not taken with MIE clear in M-mode
  li a1, 8
  csrs MSTATUS, a1
  NOPS 10
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 242
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x80000007, 243
  lw a0, REC_VEC(s10)
  EXPECT a0, 7, 244
  csrw MIE, zero
  li a1, 2
  sw a1, 4(s0)
  NOPS 10
  lw s2, REC_COUNT(s10)
  EXPECT_REG s2, s1, 245       // not taken with MTIE clear
  sw zero, 4(s0)
  NOPS 4
  // IRQ-003 external (mcause 0x8000000B, vector 11) and software (0x80000003, vector 3)
  li a1, 0x800
  csrw MIE, a1
  li a1, 4
  sw a1, 4(s0)
  NOPS 10
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 251
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x8000000B, 252
  lw a0, REC_VEC(s10)
  EXPECT a0, 11, 253
  li a1, 0x8
  csrw MIE, a1
  li a1, 1
  sw a1, 4(s0)
  NOPS 10
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 254
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x80000003, 255
  lw a0, REC_VEC(s10)
  EXPECT a0, 3, 256
  csrw MIE, zero
  li a1, 8
  csrc MSTATUS, a1

  // IRQ-001: in U-mode the global enable does not apply
  STEP 9
  li a1, 0x80
  csrw MIE, a1
  la a1, L_after_u
  sw a1, RESUME(s10)
  li a1, 0x1888
  csrc MSTATUS, a1             // MPP = U, MPIE = 0, MIE = 0
  la a1, L_ucode
  csrw MEPC, a1
  lw s1, REC_COUNT(s10)
  mret
L_ucode:
  li a1, 2
  sw a1, 4(s0)
  NOPS 10
  li a7, 261
  j fail
L_after_u:
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 262
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x80000007, 263
  lw a0, REC_STATUS(s10)
  li a1, 0x1800
  and a1, a0, a1
  EXPECT a1, 0, 264            // taken from U-mode
  csrw MIE, zero

  // IRQ-004 NMI regardless of MIE and mie, vector 0x7C; IRQ-005 nothing else during it
  STEP 10
  li a1, 8
  csrc MSTATUS, a1
  li a1, 1
  sw a1, NMI_TEST(s10)
  lw s1, REC_COUNT(s10)
  li a1, 8
  sw a1, 4(s0)
  NOPS 10
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 271
  lw a0, REC_VEC(s10)
  EXPECT a0, 31, 272
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x8000001F, 273
  lw a0, NMI_INNER(s10)
  EXPECT_REG a0, s1, 274       // the timer interrupt waited for MRET
  li a1, 8
  csrs MSTATUS, a1             // the handler left it pending and enabled in mie
  NOPS 10
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 275
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x80000007, 276
  li a1, 8
  csrc MSTATUS, a1
  csrw MIE, zero

  // IRQ-006 WFI resumes when an enabled interrupt is pending
  STEP 11
  li a1, 0x80
  csrw MIE, a1
  li a1, 8
  csrs MSTATUS, a1
  lw s1, REC_COUNT(s10)
  li a1, (100 << 8) | 2
  sw a1, 8(s0)
  wfi
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 281
  li a1, 8
  csrc MSTATUS, a1             // with MIE clear, WFI still resumes, without a trap
  li a1, (100 << 8) | 2
  sw a1, 8(s0)
  wfi
  lw s2, REC_COUNT(s10)
  EXPECT_REG s2, s1, 282
  csrr a0, MIP
  andi a0, a0, 0x80
  EXPECT a0, 0x80, 283
  sw zero, 4(s0)
  csrw MIE, zero
  NOPS 4

  // DBG-002, DBG-003, DBG-001: halt request; dpc where execution stopped, cause 3,
  // entry at DmHaltAddr, DRET continues at dpc (no instruction skipped or repeated)
  STEP 12
  sw zero, D_MODE(s10)
  li a1, 1
  sw a1, D_SETEBM(s10)
  li s3, 0
  li a1, 0x10
  sw a1, 4(s0)
L_win_start:
  .rept 30
  addi s3, s3, 1
  .endr
L_win_end:
  lw a0, D_COUNT(s10)
  EXPECT a0, 1, 291
  lw a0, D_DCSR(s10)
  srli a0, a0, 6
  andi a0, a0, 7
  EXPECT a0, 3, 292
  lw a0, D_DPC(s10)
  la a1, L_win_start
  sltu a2, a0, a1
  EXPECT a2, 0, 293
  la a1, L_win_end
  sltu a2, a0, a1
  EXPECT a2, 1, 294
  EXPECT s3, 30, 295

  // EBREAK with dcsr.ebreakm set enters debug mode (cause 1, dpc = the EBREAK)
  STEP 13
  li a1, 1
  sw a1, D_MODE(s10)
L_dbg_ebreak:
  ebreak
  lw a0, D_COUNT(s10)
  EXPECT a0, 2, 301
  lw a0, D_DCSR(s10)
  srli a0, a0, 6
  andi a0, a0, 7
  EXPECT a0, 1, 302
  lw a0, D_DPC(s10)
  la a1, L_dbg_ebreak
  EXPECT_REG a0, a1, 303
  // single step: one instruction, then debug entry with cause 4
  li a1, 2
  sw a1, D_MODE(s10)
  li s4, 0
L_dbg_ebreak2:
  ebreak
  addi s4, s4, 7
L_step_stop:
  addi s4, s4, 100
  lw a0, D_COUNT(s10)
  EXPECT a0, 4, 311
  lw a0, D_STEP_DCSR(s10)
  srli a0, a0, 6
  andi a0, a0, 7
  EXPECT a0, 4, 312
  lw a0, D_STEP_DPC(s10)
  la a1, L_step_stop
  EXPECT_REG a0, a1, 313
  EXPECT s4, 107, 314

  // DBG-003: an exception in debug mode goes to DmExceptionAddr
  STEP 14
  la s6, L_win_start             // TRP-001: an exception in debug mode leaves mepc and
  csrw MEPC, s6                  // mcause alone (exceptions do not update CSRs in debug mode)
  csrr s5, MCAUSE
  sw zero, D_MODE(s10)
  li a1, 1
  sw a1, D_EXCTEST(s10)
  li a1, 0x10
  sw a1, 4(s0)
  NOPS 10
  lw a0, D_EXC(s10)
  EXPECT a0, 1, 321
  lw a0, D_COUNT(s10)
  EXPECT a0, 5, 322
  csrr a0, MEPC
  EXPECT_REG a0, s6, 323
  csrr a0, MCAUSE
  EXPECT_REG a0, s5, 324
  // IRQ-005: no interrupt in debug mode; the pending one is taken after DRET
  li a1, 1
  sw a1, D_IRQTEST(s10)
  lw s1, REC_COUNT(s10)
  li a1, 0x10
  sw a1, 4(s0)
  NOPS 10
  lw a0, D_INNER(s10)
  EXPECT_REG a0, s1, 331
  lw s2, REC_COUNT(s10)
  addi s1, s1, 1
  EXPECT_REG s2, s1, 332
  lw a0, REC_CAUSE(s10)
  EXPECT a0, 0x80000007, 333
  li a1, 8
  csrc MSTATUS, a1
  csrw MIE, zero

  // JMP-001, JMP-002: the link register gets the address of the next instruction
  // (4 bytes on for JAL and JALR, 2 for the compressed C.JAL and C.JALR)
  STEP 15
  la a1, L_jal_next
  jal t3, L_jal_tgt
L_jal_next:
  li a7, 341
  j fail
L_jal_tgt:
  EXPECT_REG t3, a1, 342
  la a2, L_jalr_tgt - 8
  la a1, L_jalr_next
  jalr t4, 8(a2)
L_jalr_next:
  li a7, 343
  j fail
L_jalr_tgt:
  EXPECT_REG t4, a1, 344
  la t5, L_jalr2_tgt             // rd = rs1: the target uses the old value
  la a1, L_jalr2_next
  jalr t5, 0(t5)
L_jalr2_next:
  li a7, 345
  j fail
L_jalr2_tgt:
  EXPECT_REG t5, a1, 346
  .option rvc
  la a1, L_cjal_next
  c.jal L_cjal_tgt
L_cjal_next:
  .option norvc
  li a7, 347
  j fail
L_cjal_tgt:
  EXPECT_REG ra, a1, 348
  la a2, L_cjalr_tgt
  .option rvc
  la a1, L_cjalr_next
  c.jalr a2
L_cjalr_next:
  .option norvc
  li a7, 349
  j fail
L_cjalr_tgt:
  EXPECT_REG ra, a1, 350

  // EXC-002 reserved quadrant 0 encodings, EXC-006 reserved quadrant 1 and 2 encodings
  // (the ones that exist in this configuration: Zca without Zcb)
  STEP 16
  C_ILLEGAL 0x0014, 351          // c.addi4spn a3 with a zero immediate
  C_ILLEGAL 0x6014, 355          // quadrant 0, funct3 011 (c.flw / c.ld): not in RV32 Zca
  C_ILLEGAL 0x6101, 359          // c.addi16sp with a zero immediate
  C_ILLEGAL 0x6681, 363          // c.lui a3 with a zero immediate
  C_ILLEGAL 0x1682, 367          // c.slli a3 with shamt[5] set: reserved on RV32
  C_ILLEGAL 0x8002, 371          // c.jr with rs1 = x0

  // MEM-004, MEM-006: misaligned halfword and word stores write exactly their bytes,
  // including both parts of an access that crosses a word; neighbours keep their value
  STEP 17
  lw s1, REC_COUNT(s10)
  li a2, DATA + 0x140
  li a3, 0xA5A5A5A5
  li t0, 12
  mv t1, a2
1:
  sw a3, 0(t1)
  addi t1, t1, 4
  addi t0, t0, -1
  bnez t0, 1b
  li a4, 0x8899AABB
  sh a4, 0x01(a2)                // offset 1: bytes 1 and 2
  sh a4, 0x0B(a2)                // offset 3: byte 3, then byte 0 of the next word
  sw a4, 0x11(a2)                // offset 1: bytes 1-3, then byte 0 of the next word
  sw a4, 0x1A(a2)                // offset 2: bytes 2-3, then bytes 0-1
  sw a4, 0x23(a2)                // offset 3: byte 3, then bytes 0-2
  lw a0, 0x00(a2)
  EXPECT a0, 0xA5AABBA5, 381
  lw a0, 0x04(a2)
  EXPECT a0, 0xA5A5A5A5, 382
  lw a0, 0x08(a2)
  EXPECT a0, 0xBBA5A5A5, 383
  lw a0, 0x0C(a2)
  EXPECT a0, 0xA5A5A5AA, 384
  lw a0, 0x10(a2)
  EXPECT a0, 0x99AABBA5, 385
  lw a0, 0x14(a2)
  EXPECT a0, 0xA5A5A588, 386
  lw a0, 0x18(a2)
  EXPECT a0, 0xAABBA5A5, 387
  lw a0, 0x1C(a2)
  EXPECT a0, 0xA5A58899, 388
  lw a0, 0x20(a2)
  EXPECT a0, 0xBBA5A5A5, 389
  lw a0, 0x24(a2)
  EXPECT a0, 0xA58899AA, 390
  lw a0, 0x28(a2)
  EXPECT a0, 0xA5A5A5A5, 391
  lw s2, REC_COUNT(s10)
  EXPECT_REG s2, s1, 392

  // TRP-004: exceptions go to the mtvec base also when the base is not 0
  STEP 18
  li a1, 0x800
  csrw MTVEC, a1
  sw zero, HI_SEEN(s10)
L_ill_hi:
  WRITE_RO_CSR
  lw a0, HI_SEEN(s10)
  EXPECT a0, 1, 401
  lw a0, REC_EPC(s10)
  la a1, L_ill_hi
  EXPECT_REG a0, a1, 402
  csrw MTVEC, zero
  csrr a0, MTVEC
  EXPECT a0, 0x00000001, 403

  // CNT-001: minstret counts instructions, not cycles (a divide takes many cycles);
  // CSR-001: misa does not report the A extension, which Ibex does not have
  STEP 19
  li t1, 1000
  li t2, 7
  csrr a2, MINSTRET
  div t0, t1, t2
  div t0, t1, t2
  csrr a3, MINSTRET
  sub a4, a3, a2
  EXPECT a4, 3, 411
  csrr a0, MISA
  andi a0, a0, 1
  EXPECT a0, 0, 412

  li a1, 1
  sw a1, 0(s0)
1:
  j 1b

fail:
  sw a7, 0(s0)
2:
  j 2b

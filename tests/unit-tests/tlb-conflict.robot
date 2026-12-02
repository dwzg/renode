*** Settings ***
Test Setup                          Create Machine

*** Variables ***
${PLATFORM}                         SEPARATOR=\n
...                                 """
...                                 cpu: CPU.RiscV32 @ sysbus
...                                 ${SPACE*4}cpuType: "rv32gc"
...                                 ${SPACE*4}privilegedArchitecture: PrivilegedArchitecture.Priv1_10
...                                 ${SPACE*4}timeProvider: empty
...
...                                 dram: Memory.MappedMemory @ sysbus 0x80000000
...                                 ${SPACE*4}size: 0x400000
...                                 """

${MACHINE_CODE}                     0x80000000
${TRAP_HANDLER}                     0x80000400
${USER_CODE}                        0x80020000

# Two pages that use the same entry of the TLB (256 entries, pages of 4 KiB):
# an access to one of them evicts the translation of the other one.
${PAGE}                             0x80010000
${CONFLICTING_PAGE}                 0x80110000

${LOAD_ACCESS_FAULT}                5

# PMP: entry 0 covers everything below PAGE, entry 1 covers PAGE, entry 2 everything above (all TOR)
${PMP_ADDRESS_0}                    0x20004000  # PAGE >> 2
${PMP_ADDRESS_1}                    0x20004400  # (PAGE + 0x1000) >> 2
${PMP_ADDRESS_2}                    0xFFFFFFFF
${PMP_CONFIG_PAGE_ACCESSIBLE}       0x000F0F0F
${PMP_CONFIG_PAGE_INACCESSIBLE}     0x000F080F

*** Keywords ***
Create Machine
    Execute Command                 using sysbus
    Execute Command                 mach create
    Execute Command                 machine LoadPlatformDescriptionFromString ${PLATFORM}

    Execute Command                 cpu MTVEC ${TRAP_HANDLER}
    Execute Command                 cpu PC ${MACHINE_CODE}

# Machine mode sets the PMP up, runs the given instructions with S0 and S1 pointing
# to the two pages, and enters user mode at the address in S3.
Assemble Machine Code
    [Arguments]                     ${user_entry}  @{instructions}

    ${prologue}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${PMP_ADDRESS_0}
    ...                             csrw pmpaddr0, t0
    ...                             li t0, ${PMP_ADDRESS_1}
    ...                             csrw pmpaddr1, t0
    ...                             li t0, ${PMP_ADDRESS_2}
    ...                             csrw pmpaddr2, t0
    ...                             li t0, ${PMP_CONFIG_PAGE_ACCESSIBLE}
    ...                             csrw pmpcfg0, t0
    ...                             li s0, ${PAGE}
    ...                             li s1, ${CONFLICTING_PAGE}
    ...                             li s2, 0
    ...                             li s3, ${user_entry}
    ${body}=                        Catenate  SEPARATOR=\n  @{instructions}
    ${epilogue}=                    Catenate  SEPARATOR=\n
    ...                             # Set mstatus.MPP to U-mode
    ...                             li t1, 0x1800
    ...                             csrc mstatus, t1
    ...                             csrw mepc, s3
    ...                             mret
    Execute Command                 cpu AssembleBlock ${MACHINE_CODE} "${prologue}\n${body}\n${epilogue}"

*** Test Cases ***
Should Detect A Write To Code Through A Translation That Was Evicted
    # "li a0, 1; ecall" is stored to PAGE, then the translation used for the stores is evicted
    Assemble Machine Code           ${PAGE}
    ...                             li t0, 0x00100513
    ...                             sw t0, 0(s0)
    ...                             li t0, 0x00000073
    ...                             sw t0, 4(s0)
    ...                             lw t2, 0(s1)

    # The handler of the first ecall replaces the code by "li a0, 2" and runs it again.
    # Its first store, next to the code, brings the evicted translation back, so that
    # the store to the code is one that uses the translation directly.
    ${handler}=                     Catenate  SEPARATOR=\n
    ...                             addi s2, s2, 1
    ...                             li t3, 2
    ...                             beq s2, t3, second
    ...                             mv a1, a0
    ...                             sw zero, 64(s0)
    ...                             li t0, 0x00200513
    ...                             sw t0, 0(s0)
    ...                             csrw mepc, s0
    ...                             mret
    ...                             second:
    ...                             mv a2, a0
    ...                             j .
    Execute Command                 cpu AssembleBlock ${TRAP_HANDLER} "${handler}"

    Execute Command                 emulation RunFor "0.001"

    ${first}=  Execute Command      cpu GetRegister "A1"
    Should Be Equal As Integers     ${first}  1  The code stored first should have been executed first
    ${second}=  Execute Command     cpu GetRegister "A2"
    Should Be Equal As Integers     ${second}  2  The code stored by the trap handler should have been executed after it

Should Not Use An Evicted Translation After Access Rights Changed
    Assemble Machine Code           ${USER_CODE}

    # User mode reads PAGE, evicts its translation, lets machine mode take the access away and reads again
    ${user_assembly}=                   Catenate  SEPARATOR=\n
    ...                             lw a3, 0(s0)
    ...                             lw a4, 0(s1)
    ...                             ecall
    ...                             lw a5, 0(s0)
    ...                             li a6, 1
    ...                             j .
    Execute Command                 cpu AssembleBlock ${USER_CODE} "${user_assembly}"

    ${handler}=                     Catenate  SEPARATOR=\n
    ...                             addi s2, s2, 1
    ...                             li t3, 1
    ...                             bne s2, t3, second
    ...                             li t0, ${PMP_CONFIG_PAGE_INACCESSIBLE}
    ...                             csrw pmpcfg0, t0
    ...                             csrr t0, mepc
    ...                             addi t0, t0, 4
    ...                             csrw mepc, t0
    ...                             mret
    ...                             second:
    ...                             csrr a7, mcause
    ...                             j .
    Execute Command                 cpu AssembleBlock ${TRAP_HANDLER} "${handler}"

    Execute Command                 emulation RunFor "0.001"

    ${finished}=  Execute Command   cpu GetRegister "A6"
    Should Be Equal As Integers     ${finished}  0  The second load should have trapped
    ${cause}=  Execute Command      cpu GetRegister "A7"
    Should Be Equal As Integers     ${cause}  ${LOAD_ACCESS_FAULT}

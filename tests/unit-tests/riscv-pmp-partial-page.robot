*** Settings ***
Test Setup                          Create Machine

*** Variables ***
${PLATFORM}                         SEPARATOR=\n
...                                 """
...                                 cpu: CPU.RiscV64 @ sysbus
...                                 ${SPACE*4}cpuType: "rv64gc"
...                                 ${SPACE*4}privilegedArchitecture: PrivilegedArchitecture.Priv1_10
...                                 ${SPACE*4}timeProvider: empty
...
...                                 dram: Memory.MappedMemory @ sysbus 0x80000000
...                                 ${SPACE*4}size: 0x100000
...                                 """

${MACHINE_CODE}                     0x80000000
${SUPERVISOR_CODE}                  0x80002000
${MTVEC}                            0x80008000

# One PMP entry gives supervisor mode access to everything below the middle of the data page.
# The page is covered only partly, so each access to it has to be checked.
${DATA_PAGE}                        0x80004000
${PMP_REGION_END}                   0x80004800
${PMP_ADDRESS}                      0x20001200  # PMP_REGION_END >> 2
${PMP_CONFIG}                       0x0F  # TOR, X W R

${LOAD_ADDRESS_MISALIGNED}          4
${LOAD_ACCESS_FAULT}                5
${STORE_ADDRESS_MISALIGNED}         6
${STORE_ACCESS_FAULT}               7

*** Keywords ***
Create Machine
    Execute Command                 using sysbus
    Execute Command                 mach create
    Execute Command                 machine LoadPlatformDescriptionFromString ${PLATFORM}

    Execute Command                 cpu MTVEC ${MTVEC}
    Execute Command                 cpu AssembleBlock ${MTVEC} "j ."
    Execute Command                 cpu PC ${MACHINE_CODE}

# Runs the instruction in supervisor mode after a load from the start of the data page,
# with S0 pointing to the data page and S1 to the end of the accessible part of it.
Run After An Access To The Page
    [Arguments]                     ${instruction}

    ${machine_assembly}=            Catenate  SEPARATOR=\n
    ...                             li t0, ${PMP_ADDRESS}
    ...                             csrw pmpaddr0, t0
    ...                             li t0, ${PMP_CONFIG}
    ...                             csrw pmpcfg0, t0
    ...                             # Set mstatus.MPP to S-mode
    ...                             li t1, 0x1800
    ...                             csrc mstatus, t1
    ...                             li t1, 0x800
    ...                             csrs mstatus, t1
    ...                             mret
    ${supervisor_assembly}=         Catenate  SEPARATOR=\n
    ...                             li s0, ${DATA_PAGE}
    ...                             li s1, ${PMP_REGION_END}
    ...                             li a1, 0
    ...                             ld a0, 0(s0)
    ...                             ${instruction}
    ...                             li a1, 1
    ...                             j .
    Execute Command                 cpu AssembleBlock ${MACHINE_CODE} "${machine_assembly}"
    Execute Command                 cpu AssembleBlock ${SUPERVISOR_CODE} "${supervisor_assembly}"
    Execute Command                 cpu MEPC ${SUPERVISOR_CODE}

    Execute Command                 emulation RunFor "0.001"

Should Have Trapped
    [Arguments]                     ${expected_cause}

    ${finished}=  Execute Command   cpu GetRegister "A1"
    Should Be Equal As Integers     ${finished}  0  The instruction should have trapped
    ${pc}=  Execute Command         cpu PC
    Should Be Equal As Integers     ${pc}  ${MTVEC}  The program should have ended in the trap handler
    ${cause}=  Execute Command      cpu MCAUSE
    Should Be Equal As Integers     ${cause}  ${expected_cause}

Should Not Have Trapped
    ${finished}=  Execute Command   cpu GetRegister "A1"
    Should Be Equal As Integers     ${finished}  1  The instruction should not have trapped

*** Test Cases ***
Should Allow Accesses To The Accessible Part Of The Page
    Run After An Access To The Page  ld a2, 8(s0)
    Should Not Have Trapped

Should Fault On A 4-Byte Load From The Inaccessible Part Of The Page
    Execute Command                 cpu AllowUnalignedAccesses true
    Run After An Access To The Page  lw a2, 4(s1)
    Should Have Trapped             ${LOAD_ACCESS_FAULT}

Should Fault On An 8-Byte Load From The Inaccessible Part Of The Page
    Run After An Access To The Page  ld a2, 8(s1)
    Should Have Trapped             ${LOAD_ACCESS_FAULT}

# The address is 4 modulo 8: the bit that marks a TLB entry as "check on every access" is bit 2
Should Fault On An Unaligned 8-Byte Load From The Inaccessible Part Of The Page
    Execute Command                 cpu AllowUnalignedAccesses true
    Run After An Access To The Page  ld a2, 4(s1)
    Should Have Trapped             ${LOAD_ACCESS_FAULT}

Should Fault On An Unaligned 8-Byte Store To The Inaccessible Part Of The Page
    Execute Command                 cpu AllowUnalignedAccesses true
    Run After An Access To The Page  sd a0, 4(s1)
    Should Have Trapped             ${STORE_ACCESS_FAULT}

Should Report An Unaligned 8-Byte Load From The Accessible Part Of The Page
    Run After An Access To The Page  ld a2, 4(s0)
    Should Have Trapped             ${LOAD_ADDRESS_MISALIGNED}

Should Report An Unaligned 8-Byte Store To The Accessible Part Of The Page
    Run After An Access To The Page  sd a0, 4(s0)
    Should Have Trapped             ${STORE_ADDRESS_MISALIGNED}

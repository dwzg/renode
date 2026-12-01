*** Settings ***
Test Setup                          Create Machine

*** Variables ***
${PLATFORM}                         SEPARATOR=\n
...                                 """
...                                 cpu: CPU.RiscV64 @ sysbus
...                                 ${SPACE*4}cpuType: "rv64gc"
...                                 ${SPACE*4}pmpEntryCount: 0
...                                 ${SPACE*4}privilegedArchitecture: PrivilegedArchitecture.Priv1_10
...                                 ${SPACE*4}timeProvider: empty
...
...                                 dram: Memory.MappedMemory @ sysbus 0x80000000
...                                 ${SPACE*4}size: 0x100000
...                                 """

${MACHINE_CODE}                     0x80000000
${SUPERVISOR_CODE}                  0x80002000
${MTVEC}                            0x80008000

# The memory is mapped twice with 1 GiB pages of an Sv39 page table:
# at its physical address for supervisor mode and at 0x40000000 for user mode.
${ROOT_PAGE_TABLE_ENTRY_1}          0x80010008
${ROOT_PAGE_TABLE_ENTRY_2}          0x80010010
${USER_PAGE_ENTRY}                  0x200000D7  # PPN of 0x80000000, D A U W R V
${SUPERVISOR_PAGE_ENTRY}            0x200000CF  # PPN of 0x80000000, D A X W R V
${SATP}                             0x8000000000080010  # Sv39, root page table at 0x80010000

${USER_DATA}                        0x40003000
${USER_DATA_PHYSICAL}               0x80003000
${DATA_VALUE}                       0x1122334455667788
${STORED_VALUE}                     0x55aa55aa

${LOAD_PAGE_FAULT}                  13
${STORE_PAGE_FAULT}                 15
${ECALL_FROM_SUPERVISOR}            9

*** Keywords ***
Create Machine
    Execute Command                 using sysbus
    Execute Command                 mach create
    Execute Command                 machine LoadPlatformDescriptionFromString ${PLATFORM}

    Execute Command                 sysbus WriteQuadWord ${ROOT_PAGE_TABLE_ENTRY_1} ${USER_PAGE_ENTRY}
    Execute Command                 sysbus WriteQuadWord ${ROOT_PAGE_TABLE_ENTRY_2} ${SUPERVISOR_PAGE_ENTRY}
    Execute Command                 sysbus WriteQuadWord ${USER_DATA_PHYSICAL} ${DATA_VALUE}

    Execute Command                 cpu SATP ${SATP}
    Execute Command                 cpu MTVEC ${MTVEC}
    Execute Command                 cpu AssembleBlock ${MTVEC} "j ."
    Execute Command                 cpu PC ${MACHINE_CODE}

Run In Supervisor Mode
    [Arguments]                     ${supervisor_assembly}

    ${machine_assembly}=            Catenate  SEPARATOR=\n
    ...                             # Set mstatus.MPP to S-mode
    ...                             li t1, 0x1800
    ...                             csrc mstatus, t1
    ...                             li t1, 0x800
    ...                             csrs mstatus, t1
    ...                             mret
    Execute Command                 cpu AssembleBlock ${MACHINE_CODE} "${machine_assembly}"
    Execute Command                 cpu AssembleBlock ${SUPERVISOR_CODE} "${supervisor_assembly}"
    Execute Command                 cpu MEPC ${SUPERVISOR_CODE}

    Execute Command                 emulation RunFor "0.001"

Run In Machine Mode
    [Arguments]                     ${machine_assembly}

    Execute Command                 cpu AssembleBlock ${MACHINE_CODE} "${machine_assembly}"

    Execute Command                 emulation RunFor "0.001"

Trap Cause Should Be
    [Arguments]                     ${expected}

    ${pc}=  Execute Command         cpu PC
    Should Be Equal As Integers     ${pc}  ${MTVEC}  The program should have ended in the trap handler
    ${mcause}=  Execute Command     cpu MCAUSE
    Should Be Equal As Integers     ${mcause}  ${expected}

Register Should Hold
    [Arguments]                     ${register}  ${expected}

    ${value}=  Execute Command      cpu GetRegister "${register}"
    Should Be Equal As Integers     ${value}  ${expected}

User Data Should Be
    [Arguments]                     ${expected}

    ${value}=  Execute Command      sysbus ReadQuadWord ${USER_DATA_PHYSICAL}
    Should Be Equal As Integers     ${value}  ${expected}

*** Test Cases ***
Should Not Load User Memory In Supervisor Mode Without SUM
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             ld a0, 0(t0)
    ...                             ecall
    Run In Supervisor Mode          ${assembly}

    Trap Cause Should Be            ${LOAD_PAGE_FAULT}
    Register Should Hold            A0  0

Should Load User Memory In Supervisor Mode With SUM
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             li t1, 0x40000
    ...                             csrs sstatus, t1
    ...                             ld a0, 0(t0)
    ...                             ecall
    Run In Supervisor Mode          ${assembly}

    Trap Cause Should Be            ${ECALL_FROM_SUPERVISOR}
    Register Should Hold            A0  ${DATA_VALUE}

Should Not Load User Memory After Clearing SUM
    # The second load uses an address that the first one left in the TLB
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             li t1, 0x40000
    ...                             csrs sstatus, t1
    ...                             ld a0, 0(t0)
    ...                             csrc sstatus, t1
    ...                             ld a1, 0(t0)
    ...                             ecall
    Run In Supervisor Mode          ${assembly}

    Trap Cause Should Be            ${LOAD_PAGE_FAULT}
    Register Should Hold            A0  ${DATA_VALUE}
    Register Should Hold            A1  0

Should Load User Memory Again After Setting SUM Again
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             li t1, 0x40000
    ...                             csrs sstatus, t1
    ...                             ld a0, 0(t0)
    ...                             csrc sstatus, t1
    ...                             csrs sstatus, t1
    ...                             ld a1, 0(t0)
    ...                             csrc sstatus, t1
    ...                             csrs sstatus, t1
    ...                             ld a2, 0(t0)
    ...                             ecall
    Run In Supervisor Mode          ${assembly}

    Trap Cause Should Be            ${ECALL_FROM_SUPERVISOR}
    Register Should Hold            A0  ${DATA_VALUE}
    Register Should Hold            A1  ${DATA_VALUE}
    Register Should Hold            A2  ${DATA_VALUE}

Should Not Store To User Memory After Clearing SUM
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             li t1, 0x40000
    ...                             li t2, ${STORED_VALUE}
    ...                             csrs sstatus, t1
    ...                             sd t2, 0(t0)
    ...                             csrc sstatus, t1
    ...                             sd zero, 0(t0)
    ...                             ecall
    Run In Supervisor Mode          ${assembly}

    Trap Cause Should Be            ${STORE_PAGE_FAULT}
    User Data Should Be             ${STORED_VALUE}

Should Not Load User Memory In Machine Mode With MPRV After Clearing SUM
    # With MPRV set and MPP pointing to S-mode, the loads of machine mode are translated like the ones of supervisor mode
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             li t1, 0x1800
    ...                             csrc mstatus, t1
    ...                             # MPP = S-mode, MPRV, SUM
    ...                             li t1, 0x60800
    ...                             csrs mstatus, t1
    ...                             ld a0, 0(t0)
    ...                             li t1, 0x40000
    ...                             csrc mstatus, t1
    ...                             ld a1, 0(t0)
    ...                             ecall
    Run In Machine Mode             ${assembly}

    Trap Cause Should Be            ${LOAD_PAGE_FAULT}
    Register Should Hold            A0  ${DATA_VALUE}
    Register Should Hold            A1  0

Should Not Load User Memory In Machine Mode After Changing MPP With MPRV
    # MPP = U-mode: the load is translated like one of user mode, which may read the page. From S-mode without SUM it may not.
    ${assembly}=                    Catenate  SEPARATOR=\n
    ...                             li t0, ${USER_DATA}
    ...                             li t1, 0x1800
    ...                             csrc mstatus, t1
    ...                             li t1, 0x20000
    ...                             csrs mstatus, t1
    ...                             ld a0, 0(t0)
    ...                             li t1, 0x800
    ...                             csrs mstatus, t1
    ...                             ld a1, 0(t0)
    ...                             ecall
    Run In Machine Mode             ${assembly}

    Trap Cause Should Be            ${LOAD_PAGE_FAULT}
    Register Should Hold            A0  ${DATA_VALUE}
    Register Should Hold            A1  0

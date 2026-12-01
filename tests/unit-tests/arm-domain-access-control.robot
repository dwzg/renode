*** Settings ***
Test Setup                          Create Machine

*** Variables ***
${PLATFORM}                         SEPARATOR=\n
...                                 """
...                                 cpu: CPU.ARMv7A @ sysbus
...                                 ${SPACE*4}cpuType: "cortex-a9"
...
...                                 mem: Memory.MappedMemory @ sysbus 0x0
...                                 ${SPACE*4}size: 0x100000
...                                 """

${DATA_ABORT_VECTOR}                0x10
${CODE_ADDRESS}                     0x1000
${TRANSLATION_TABLE}                0x4000

# First-level section descriptors (1 MiB each, all of them map the physical memory at 0):
# - the memory at its own address, domain 0, read/write for privileged modes;
# - at 0x40000000, domain 1, read/write;
# - at 0x40100000, domain 1, read-only.
${IDENTITY_SECTION_ENTRY}           0x4000
${IDENTITY_SECTION}                 0x00000402
${READ_WRITE_SECTION_ENTRY}         0x5000
${READ_WRITE_SECTION}               0x00000C22
${READ_ONLY_SECTION_ENTRY}          0x5004
${READ_ONLY_SECTION}                0x00008422

# Values of the domain access control register. Domain 0 is always "client".
${NO_ACCESS}                        0x1
${CLIENT}                           0x5
${MANAGER}                          0xD

# Instructions that access the two sections of domain 1 (see `Run Accesses`)
${LOAD}                             ldr r1, [r7]
${STORE}                            str r1, [r7]
${LOAD_FROM_READ_ONLY}              ldr r1, [r6]
${STORE_TO_READ_ONLY}               str r1, [r6]

*** Keywords ***
Create Machine
    Execute Command                 using sysbus
    Execute Command                 mach create
    Execute Command                 machine LoadPlatformDescriptionFromString ${PLATFORM}

    Execute Command                 sysbus WriteDoubleWord ${IDENTITY_SECTION_ENTRY} ${IDENTITY_SECTION}
    Execute Command                 sysbus WriteDoubleWord ${READ_WRITE_SECTION_ENTRY} ${READ_WRITE_SECTION}
    Execute Command                 sysbus WriteDoubleWord ${READ_ONLY_SECTION_ENTRY} ${READ_ONLY_SECTION}

    # The handler of data aborts sets the bit of the current access (R8) in R9 and continues after the access
    ${handler}=                     Catenate  SEPARATOR=\n
    ...                             orr r9, r9, r8
    ...                             subs pc, lr, #4
    Execute Command                 cpu AssembleBlock ${DATA_ABORT_VECTOR} "${handler}" triple="armv7a"

# Takes pairs of a value for the domain access control register and an instruction. Writes each value to the
# register and executes the instruction after it. Returns a string with one character per pair:
# "F" if the instruction caused a data abort, "." if it didn't.
Run Accesses
    [Arguments]                     @{accesses}

    ${count}=                       Evaluate  len($accesses) // 2
    Should Be True                  ${count} <= 8

    ${prog}=                        Catenate  SEPARATOR=\n
    ...                             movw r0, #${TRANSLATION_TABLE}
    ...                             mcr p15, 0, r0, c2, c0, 0
    ...                             mov r0, #0
    ...                             mcr p15, 0, r0, c2, c0, 2
    ...                             mov r9, #0
    ...                             mov r10, #0
    ...                             movw r7, #0x2000
    ...                             movt r7, #0x4000
    ...                             movw r6, #0x2000
    ...                             movt r6, #0x4010
    ...                             mov r0, #${accesses}[0]
    ...                             mcr p15, 0, r0, c3, c0, 0
    ...                             mrc p15, 0, r0, c1, c0, 0
    ...                             orr r0, r0, #1
    ...                             mcr p15, 0, r0, c1, c0, 0
    FOR  ${i}  IN RANGE  ${count}
        ${prog}=                        Catenate  SEPARATOR=\n
        ...                             ${prog}
        ...                             mov r0, #${accesses}[${{ 2 * ${i} }}]
        ...                             mcr p15, 0, r0, c3, c0, 0
        ...                             mov r8, #${{ 1 << ${i} }}
        ...                             ${accesses}[${{ 2 * ${i} + 1 }}]
    END
    ${prog}=                        Catenate  SEPARATOR=\n
    ...                             ${prog}
    ...                             mov r10, #1
    ...                             b .

    Execute Command                 cpu AssembleBlock ${CODE_ADDRESS} "${prog}" triple="armv7a"
    Execute Command                 cpu PC ${CODE_ADDRESS}
    Execute Command                 emulation RunFor "0.001"

    ${finished}=                    Execute Command  cpu GetRegister "R10"
    Should Be Equal As Integers     ${finished}  1  msg=The program didn't reach its end
    ${aborts}=                      Execute Command  cpu GetRegister "R9"
    ${result}=                      Evaluate  "".join("F" if (${aborts} >> i) & 1 else "." for i in range(${count}))
    RETURN                          ${result}

*** Test Cases ***
Should Check The Domain Again After Its Access Was Removed
    # The second and the fourth load find an entry in the TLB that was created while the domain was accessible
    ${result}=                      Run Accesses
    ...                             ${CLIENT}     ${LOAD}
    ...                             ${NO_ACCESS}  ${LOAD}
    ...                             ${CLIENT}     ${LOAD}
    ...                             ${NO_ACCESS}  ${LOAD}
    ...                             ${NO_ACCESS}  ${STORE}
    ...                             ${CLIENT}     ${STORE}
    ...                             ${NO_ACCESS}  ${STORE}
    Should Be Equal                 ${result}  .F.FF.F

Should Check Permissions Again After Leaving Manager Mode
    # A manager domain ignores the permissions of the section, a client domain doesn't
    ${result}=                      Run Accesses
    ...                             ${MANAGER}  ${STORE_TO_READ_ONLY}
    ...                             ${CLIENT}   ${STORE_TO_READ_ONLY}
    ...                             ${MANAGER}  ${STORE_TO_READ_ONLY}
    ...                             ${CLIENT}   ${LOAD_FROM_READ_ONLY}
    ...                             ${CLIENT}   ${STORE_TO_READ_ONLY}
    ...                             ${MANAGER}  ${LOAD_FROM_READ_ONLY}
    ...                             ${MANAGER}  ${STORE_TO_READ_ONLY}
    Should Be Equal                 ${result}  .F..F..

Should Handle More Than Two Values In Rotation
    ${result}=                      Run Accesses
    ...                             ${CLIENT}     ${LOAD}
    ...                             ${NO_ACCESS}  ${LOAD}
    ...                             ${MANAGER}    ${STORE_TO_READ_ONLY}
    ...                             ${CLIENT}     ${STORE_TO_READ_ONLY}
    ...                             ${NO_ACCESS}  ${STORE_TO_READ_ONLY}
    ...                             ${MANAGER}    ${LOAD}
    ...                             ${CLIENT}     ${LOAD}
    ...                             ${NO_ACCESS}  ${LOAD}
    Should Be Equal                 ${result}  .F.FF..F

Should Keep Checking When The Same Value Is Written Again
    ${result}=                      Run Accesses
    ...                             ${CLIENT}     ${LOAD}
    ...                             ${CLIENT}     ${STORE_TO_READ_ONLY}
    ...                             ${NO_ACCESS}  ${LOAD}
    ...                             ${NO_ACCESS}  ${LOAD}
    ...                             ${CLIENT}     ${LOAD}
    ...                             ${CLIENT}     ${STORE}
    Should Be Equal                 ${result}  .FFF..

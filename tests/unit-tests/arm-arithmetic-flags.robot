*** Variables ***
${CORTEX_A}=                        SEPARATOR=\n
...                                 """
...                                 cpu: CPU.ARMv7A @ sysbus
...                                 ${SPACE*4}cpuType: "cortex-a9"
...
...                                 mem: Memory.MappedMemory @ sysbus 0x0
...                                 ${SPACE*4}size: 0x10000
...                                 """

${CORTEX_M}=                        SEPARATOR=\n
...                                 """
...                                 nvic: IRQControllers.NVIC @ sysbus 0xe000e000
...                                 ${SPACE*4}-> cpu@0
...
...                                 cpu: CPU.CortexM @ sysbus
...                                 ${SPACE*4}cpuType: "cortex-m4"
...                                 ${SPACE*4}nvic: nvic
...
...                                 mem: Memory.MappedMemory @ sysbus 0x0
...                                 ${SPACE*4}size: 0x10000
...                                 """

${CODE_ADDRESS}                     0x1000

# Operand pairs and the flags (N = 8, Z = 4, C = 2, V = 1) of their sum and of their difference
@{OPERANDS}                         0x00000000  0x00000000    0xFFFFFFFF  0x00000001    0x7FFFFFFF  0x00000001
...                                 0x80000000  0x80000000    0x00000001  0x00000002    0xFFFFFFFF  0xFFFFFFFF
...                                 0x00000000  0x00000001    0x80000000  0x00000001    0x00000001  0x00000000
...                                 0x7FFFFFFF  0xFFFFFFFF    0x00000005  0x00000005    0x12345678  0x87654321
@{FLAGS_OF_SUM}                     4  6  9
...                                 7  0  10
...                                 0  8  0
...                                 2  0  8
@{FLAGS_OF_DIFFERENCE}              6  10  2
...                                 6  8  6
...                                 8  3  2
...                                 9  6  9

*** Keywords ***
Create Machine
    [Arguments]                     ${platform}

    Execute Command                 using sysbus
    Execute Command                 mach create
    Execute Command                 machine LoadPlatformDescriptionFromString ${platform}
    Execute Command                 cpu ExecutionMode SingleStep

Flags Should Be
    [Arguments]                     ${instruction}  ${first}  ${second}  ${expected}  ${status_register}  ${flags_field}  ${triple}

    # All flags are set or all are cleared before the instruction, so that each of them has to be written by it
    FOR  ${initial}  IN  0x0  0xF000
        ${prog}=                        Catenate  SEPARATOR=\n
        ...                             movw r0, #0x${first}[-4:]
        ...                             movt r0, #${first}[:6]
        ...                             movw r1, #0x${second}[-4:]
        ...                             movt r1, #${second}[:6]
        ...                             movw r4, #0
        ...                             movt r4, #${initial}
        ...                             msr ${status_register}_${flags_field}, r4
        ...                             ${instruction}
        ...                             mrs r5, ${status_register}

        Execute Command                 cpu AssembleBlock ${CODE_ADDRESS} "${prog}" triple="${triple}"
        Execute Command                 cpu PC ${CODE_ADDRESS}
        Execute Command                 cpu Step 9

        ${status}=                      Execute Command  cpu GetRegister "R5"
        ${flags}=                       Evaluate  (${status} >> 28) & 0xF
        Should Be Equal As Integers     ${flags}  ${expected}
        ...                             msg=${instruction} with ${first} and ${second}, flags before: ${initial}
    END

Sums And Differences Should Set Flags
    [Arguments]                     ${platform}  ${triple}  ${status_register}  ${flags_field}  ${add}  ${subtract}  ${reverse_subtract}  ${compare}  ${compare_negative}

    Create Machine                  ${platform}

    ${count}=                       Get Length  ${FLAGS_OF_SUM}
    FOR  ${i}  IN RANGE  ${count}
        ${first}=                       Set Variable  ${OPERANDS}[${{ 2 * ${i} }}]
        ${second}=                      Set Variable  ${OPERANDS}[${{ 2 * ${i} + 1 }}]
        ${of_sum}=                      Set Variable  ${FLAGS_OF_SUM}[${i}]
        ${of_difference}=               Set Variable  ${FLAGS_OF_DIFFERENCE}[${i}]

        Flags Should Be                 ${add} r2, r0, r1  ${first}  ${second}  ${of_sum}  ${status_register}  ${flags_field}  ${triple}
        Flags Should Be                 ${compare_negative} r0, r1  ${first}  ${second}  ${of_sum}  ${status_register}  ${flags_field}  ${triple}
        Flags Should Be                 ${subtract} r2, r0, r1  ${first}  ${second}  ${of_difference}  ${status_register}  ${flags_field}  ${triple}
        Flags Should Be                 ${compare} r0, r1  ${first}  ${second}  ${of_difference}  ${status_register}  ${flags_field}  ${triple}
        # Operands the other way round: r1 - r0
        Flags Should Be                 ${reverse_subtract} r2, r1, r0  ${first}  ${second}  ${of_difference}  ${status_register}  ${flags_field}  ${triple}
    END

*** Test Cases ***
Should Set Flags Of Sums And Differences In Arm State
    Sums And Differences Should Set Flags  ${CORTEX_A}  armv7a  cpsr  f  adds  subs  rsbs  cmp  cmn

Should Set Flags Of Sums And Differences In Thumb State With 16-Bit Instructions
    # There is no 16-bit RSBS with two registers, the 32-bit one is used
    Sums And Differences Should Set Flags  ${CORTEX_M}  thumb  apsr  nzcvq  adds  subs  rsbs.w  cmp  cmn

Should Set Flags Of Sums And Differences In Thumb State With 32-Bit Instructions
    Sums And Differences Should Set Flags  ${CORTEX_M}  thumb  apsr  nzcvq  adds.w  subs.w  rsbs.w  cmp.w  cmn.w

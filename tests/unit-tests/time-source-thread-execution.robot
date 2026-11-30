*** Variables ***
${UART}                             sysbus.uart0
${URI}                              @https://dl.antmicro.com/projects/renode
${CENTRAL_BIN}                      ${URI}/nrf52840--zephyr-bluetooth_central_hr.elf-s_3380332-316e27f81dcda3c2b0e7f2c3516001e7b27ad051
${PERIPHERAL_BIN}                   ${URI}/nrf52840--zephyr-bluetooth_peripheral_hr.elf-s_3217940-7b59adc9629f8be90067b131e663a13d2d4bb711

*** Keywords ***
Create BLE Machine
    [Arguments]                     ${name}  ${binary}
    Execute Command                 mach add "${name}"
    Execute Command                 mach set "${name}"
    Execute Command                 machine LoadPlatformDescription @platforms/cpus/nrf52840.repl
    Execute Command                 sysbus LoadELF ${binary}
    Execute Command                 connector Connect sysbus.radio wireless

Create BLE Pair
    [Arguments]                     ${on_time_source_thread}  ${idle_quantum}=0
    Execute Command                 emulation SetSeed 1
    Execute Command                 emulation CreateBLEMedium "wireless"
    Create BLE Machine              central  ${CENTRAL_BIN}
    Create BLE Machine              peripheral  ${PERIPHERAL_BIN}
    Execute Command                 emulation SetGlobalQuantum "0.00001"
    Execute Command                 emulation SetGlobalSerialExecution true
    Execute Command                 emulation SetGlobalSerialExecutionOnTimeSourceThread ${on_time_source_thread}
    Execute Command                 emulation SetGlobalIdleQuantum "${idle_quantum}"

Run BLE Pair And Get State
    [Arguments]                     ${on_time_source_thread}  ${idle_quantum}=0
    Create BLE Pair                 ${on_time_source_thread}  ${idle_quantum}
    Execute Command                 emulation RunFor "3"

    ${state}=                       Set Variable  ${EMPTY}
    FOR  ${machine}  IN  central  peripheral
        Execute Command                 mach set "${machine}"
        ${instructions}=                Execute Command  sysbus.cpu ExecutedInstructions
        ${pc}=                          Execute Command  sysbus.cpu PC
        ${state}=                       Catenate  ${state}  ${machine}  ${instructions.strip()}  ${pc.strip()}
    END
    Reset Emulation
    RETURN                          ${state}

Wait For Heart Rate Notification
    [Arguments]                     ${on_time_source_thread}  ${idle_quantum}=0
    Create BLE Pair                 ${on_time_source_thread}  ${idle_quantum}
    ${cen_uart}=                    Create Terminal Tester  ${UART}  machine=central
    ${per_uart}=                    Create Terminal Tester  ${UART}  machine=peripheral

    Wait For Line On Uart           Connected: C0:00:AA:BB:CC:DD  testerId=${cen_uart}
    Wait For Line On Uart           Connected                     testerId=${per_uart}
    Wait For Line On Uart           [NOTIFICATION]                testerId=${cen_uart}

*** Test Cases ***
Should Connect BLE Devices When Executed On Time Source Thread
    Wait For Heart Rate Notification    true

Should Connect BLE Devices With Idle Quantum
    Wait For Heart Rate Notification    true  0.001

Should Give Same Results On Time Source Thread And With Idle Quantum
    ${on_cpu_threads}=              Run BLE Pair And Get State  false
    ${on_time_source_thread}=       Run BLE Pair And Get State  true
    ${with_idle_quantum}=           Run BLE Pair And Get State  true  0.001
    ${with_long_idle_quantum}=      Run BLE Pair And Get State  true  0.01

    Should Be Equal                 ${on_cpu_threads}  ${on_time_source_thread}
    Should Be Equal                 ${on_cpu_threads}  ${with_idle_quantum}
    Should Be Equal                 ${on_cpu_threads}  ${with_long_idle_quantum}

Should Execute Single Machine On Time Source Thread In Parallel Execution
    Execute Command                 mach create "nrf"
    Execute Command                 machine LoadPlatformDescription @platforms/cpus/nrf52840.repl
    Execute Command                 sysbus LoadELF ${URI}/renode-nrf52840-zephyr_shell_module.elf-gf8d05cf-s_1310072-c00fbffd6b65c6238877c4fe52e8228c2a38bf1f
    Execute Command                 emulation SetGlobalSerialExecutionOnTimeSourceThread true
    Execute Command                 emulation SetGlobalIdleQuantum "0.01"
    Create Terminal Tester          ${UART}

    Wait For Prompt On Uart         uart:~$
    Write Line To Uart              demo ping
    Wait For Line On Uart           pong

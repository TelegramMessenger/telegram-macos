# Runs one program of the `check` target. One that hangs fails the build, with its name, instead of stopping it for ever.
execute_process(COMMAND ${EMULATOR} ${PROGRAM} TIMEOUT ${LIMIT} RESULT_VARIABLE result)
if(NOT result EQUAL 0)
    get_filename_component(name ${PROGRAM} NAME_WE)
    message(FATAL_ERROR "${name} failed: ${result} (limit ${LIMIT} seconds)")
endif()

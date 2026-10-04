#------------------------------------------------------------------------------#
# Returns artifact version.
#
# The name of function must consist of folder name (doxygen) and postfix 
# (_GetArtifactVersion). Otherwise the buildprocess will fail.  
#
# ARTIFACT_VERSION [out]: Version of artifact in format X.Y.Z
#------------------------------------------------------------------------------#
function(doxygen_GetArtifactVersion RET_VERSION)

    # Execute the doxygen command to get its version
    execute_process(
        COMMAND doxygen --version
        OUTPUT_VARIABLE ARTIFACT_VERSION
        OUTPUT_STRIP_TRAILING_WHITESPACE
    )
    
    string(REGEX MATCH "[0-9]+\\.[0-9]+\\.[0-9]+" VERSION "${ARTIFACT_VERSION}")
                    
    set(${RET_VERSION} "${VERSION}" PARENT_SCOPE)

endfunction()


#------------------------------------------------------------------------------#
# Initialize artifact for build.
#
# The name of function must consist of folder name (doxygen) and postfix 
# (_ArtifactInstall). Otherwise the buildprocess will fail.  
#
# ARTIFACT_BIN_PATH_ARG [in]: Path to the binary part of artifact
#------------------------------------------------------------------------------#
function(doxygen_ArtifactInit ARTIFACT_BIN_PATH_ARG)

    # NOTE: Function (and inclusion of this file by artifacts handler) has its
    # own variable scope - only PATH, cache and directory properties survive.
    # Everything else needed for generation is resolved in Doxygen_Generate().

    # Locate the doxygen executable inside the artifact bin folder. The archive
    # layout can differ between OS packages, so search recursively instead of
    # assuming the binary sits directly in ARTIFACT_BIN_PATH_ARG.
    if(${CMAKE_HOST_SYSTEM_NAME} STREQUAL "Windows")
        file(GLOB_RECURSE DOXYGEN_FOUND_FILES "${ARTIFACT_BIN_PATH_ARG}/*doxygen.exe")
    else()
        file(GLOB_RECURSE DOXYGEN_FOUND_FILES "${ARTIFACT_BIN_PATH_ARG}/*doxygen")
    endif()

    set(DOXYGEN_BIN_DIR "")
    set(DOXYGEN_BIN_PATH "")

    foreach(FOUND_FILE IN LISTS DOXYGEN_FOUND_FILES)
        if(NOT IS_DIRECTORY "${FOUND_FILE}")
            get_filename_component(FOUND_FILE_NAME "${FOUND_FILE}" NAME)
            if(FOUND_FILE_NAME STREQUAL "doxygen" OR FOUND_FILE_NAME STREQUAL "doxygen.exe")
                set(DOXYGEN_BIN_PATH "${FOUND_FILE}")
                get_filename_component(DOXYGEN_BIN_DIR "${FOUND_FILE}" DIRECTORY)
                break()
            endif()
        endif()
    endforeach()

    if(NOT DOXYGEN_BIN_PATH)
        message(FATAL_ERROR "Doxygen executable not found in ${ARTIFACT_BIN_PATH_ARG}")
    endif()

    message(STATUS "Doxygen executable found: ${DOXYGEN_BIN_PATH}")

    # Update the PATH environment variable to include the folder actually
    # containing the binary (not necessarily ARTIFACT_BIN_PATH_ARG itself)
    if(${CMAKE_HOST_SYSTEM_NAME} STREQUAL "Windows")
        set(ENV{PATH} "${DOXYGEN_BIN_DIR};$ENV{PATH}")
    else()
        set(ENV{PATH} "${DOXYGEN_BIN_DIR}:$ENV{PATH}")
    endif()

    if(NOT CMAKE_SCRIPT_MODE_FILE)
        # Remove previous definition to avoid warning messages
        remove_definitions(-DDOXYGEN_STATE=OFF)
        add_definitions(-DDOXYGEN_STATE=ON)

        # Point find_package directly at the resolved binary instead of relying
        # purely on a PATH search, and FORCE it so a stale NOTFOUND cached from
        # an earlier failed configure doesn't block it.
        set(DOXYGEN_EXECUTABLE "${DOXYGEN_BIN_PATH}" CACHE FILEPATH "Doxygen executable" FORCE)

    else()
        set(DOXYGEN_STATE ON)
    endif()    

endfunction()

#------------------------------------------------------------------------------#
# Starts doxygen generation.
#
# Generates Doxyfile from all paths registered by Doxygen_AddPath() /
# Doxygen_AddIgnorePath() and creates target "Doxygen". Any DOXYGEN_<TAG>
# variable defined by caller before the call overrides the default value
# (e.g. DOXYGEN_PROJECT_NAME). Main page is MAINPAGE_MDFILE_PATH if defined,
# otherwise ${CMAKE_SOURCE_DIR}/README.md (if exists). Graphviz diagrams are
# enabled if dot is available (graphviz artifact).
#------------------------------------------------------------------------------#
function(Doxygen_Generate)

    # DOXYGEN_EXECUTABLE is cached by artifact initialization, dot is optional
    find_package(Doxygen OPTIONAL_COMPONENTS dot)

    # Check if Doxygen is found
    if(DOXYGEN_FOUND)

        # Enable diagrams if Graphviz dot is available and executable
        if(TARGET Doxygen::dot AND NOT DEFINED DOXYGEN_HAVE_DOT)
            get_target_property(DOXYGEN_DOT_BIN Doxygen::dot IMPORTED_LOCATION)

            execute_process(COMMAND "${DOXYGEN_DOT_BIN}" -V
                            RESULT_VARIABLE DOXYGEN_DOT_RESULT
                            OUTPUT_QUIET
                            ERROR_QUIET)

            if(DOXYGEN_DOT_RESULT EQUAL 0)
                get_filename_component(DOXYGEN_DOT_PATH "${DOXYGEN_DOT_BIN}" DIRECTORY)
                set(DOXYGEN_HAVE_DOT YES)
            else()
                message(WARNING "Graphviz dot ${DOXYGEN_DOT_BIN} can not be executed (${DOXYGEN_DOT_RESULT}) - documentation is generated without diagrams.")
            endif()
        endif()

        # Default Doxygen settings (only values not defined by caller are set)
        include("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/CMakeDoxygenDefaults.cmake")

        # Output directories and configuration for Doxygen
        if(NOT DEFINED DOXYGEN_OUTPUT_DIR)
            set(DOXYGEN_OUTPUT_DIR "${CMAKE_BINARY_DIR}/Doxygen") # Documentation target folder
        endif()
        set(DOXYGEN_CONFIG_FILE     "${CMAKE_BINARY_DIR}/Doxyfile") # Configuration doxyfile path
        set(DOXYGEN_TEMPLATE_CONFIG "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/Doxyfile.in") # Documentation template path

        # Get the input and exclude directories for Doxygen
        get_property(DOXYGEN_INPUT_DIR GLOBAL PROPERTY DOXYGEN_INPUT_DIR)
        get_property(DOXYGEN_EXCLUDE GLOBAL PROPERTY DOXYGEN_EXCLUDE)

        # Main page of documentation
        if(DEFINED MAINPAGE_MDFILE_PATH)
            set(DOXYGEN_USE_MDFILE_AS_MAINPAGE "${MAINPAGE_MDFILE_PATH}")
        elseif(EXISTS "${CMAKE_SOURCE_DIR}/README.md")
            set(DOXYGEN_USE_MDFILE_AS_MAINPAGE "${CMAKE_SOURCE_DIR}/README.md")
        endif()

        if(DOXYGEN_USE_MDFILE_AS_MAINPAGE)
            list(PREPEND DOXYGEN_INPUT_DIR "${DOXYGEN_USE_MDFILE_AS_MAINPAGE}")
        endif()

        # Replace semicolons with spaces for Doxygen compatibility
        string(REPLACE ";" " " DOXYGEN_FILE_PATTERNS "${DOXYGEN_FILE_PATTERNS}")

        # Paths are quoted - they can contain spaces
        list(TRANSFORM DOXYGEN_INPUT_DIR PREPEND "\"")
        list(TRANSFORM DOXYGEN_INPUT_DIR APPEND "\"")
        list(JOIN DOXYGEN_INPUT_DIR " " DOXYGEN_INPUT_DIR)
        list(TRANSFORM DOXYGEN_EXCLUDE PREPEND "\"")
        list(TRANSFORM DOXYGEN_EXCLUDE APPEND "\"")
        list(JOIN DOXYGEN_EXCLUDE " " DOXYGEN_EXCLUDE)

        # Print Doxygen configuration details if verbose mode is enabled
        if(CMAKE_VERBOSE_MAKEFILE)
            message("Doxygen input directories: ${DOXYGEN_INPUT_DIR}")
            message("Doxygen exclude directories: ${DOXYGEN_EXCLUDE}")
            message("Doxygen file patterns: ${DOXYGEN_FILE_PATTERNS}")
            message("Doxygen output directory: ${DOXYGEN_OUTPUT_DIR}")
            message("Doxygen config file: ${DOXYGEN_CONFIG_FILE}")
            message("Doxygen template config: ${DOXYGEN_TEMPLATE_CONFIG}")
        endif()

        # Generate the Doxyfile from the template
        configure_file(
            ${DOXYGEN_TEMPLATE_CONFIG}
            ${DOXYGEN_CONFIG_FILE}
            @ONLY
        )

        # Add a custom target to generate the documentation
        add_custom_target(Doxygen
            COMMAND ${DOXYGEN_EXECUTABLE} ${DOXYGEN_CONFIG_FILE}
            WORKING_DIRECTORY ${CMAKE_BINARY_DIR}
            COMMENT "Generating Doxygen documentation"
            VERBATIM
        )
    else()
        # Print a message if Doxygen is not found
        message(WARNING "Doxygen is required but was not found.")
    endif()

endfunction()

#------------------------------------------------------------------------------#
# Adds path for doxygen generation.
#
# Function adds a path to the Doxygen input directories. This is necessary for
# all files user wants to have in output file.
#------------------------------------------------------------------------------#
function(Doxygen_AddPath DOXY_FILE_PATH_ARG)

    # Add the new path to the input directories (global property is empty at
    # the beginning of every configuration, no stale paths remain in cache)
    set_property(GLOBAL APPEND PROPERTY DOXYGEN_INPUT_DIR "${DOXY_FILE_PATH_ARG}")

    # Print the added path if verbose mode is enabled
    if(CMAKE_VERBOSE_MAKEFILE)
        message("Added Doxygen input directories: ${DOXY_FILE_PATH_ARG}")
    endif()

endfunction()

#------------------------------------------------------------------------------#
# Adds path for doxygen ignore list.
#
# Function adds a path to the Doxygen ignore directories. The user can exclude 
# specific directories and its subdirectories from doxygen documentation 
# generation.
#------------------------------------------------------------------------------#
function(Doxygen_AddIgnorePath DOXY_FILE_PATH_ARG)

    # Add the new path to the exclude directories (global property is empty at
    # the beginning of every configuration, no stale paths remain in cache)
    set_property(GLOBAL APPEND PROPERTY DOXYGEN_EXCLUDE "${DOXY_FILE_PATH_ARG}")

    # Print the added path if verbose mode is enabled
    if(CMAKE_VERBOSE_MAKEFILE)
        message("Added Doxygen exclude directories: ${DOXY_FILE_PATH_ARG}")
    endif()

endfunction()

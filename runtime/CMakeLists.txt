cmake_minimum_required(VERSION 3.20)
project(rivet_runtime LANGUAGES CXX)

add_library(rivet_protocol STATIC
  src/protocol.cpp
  src/chart_batch.cpp
  src/sha256.cpp
  src/device_session.cpp
  src/device_session_host.cpp
  src/discovery_advertisement.cpp
  src/utf8.cpp
  src/x509_spki.cpp
)

target_include_directories(rivet_protocol
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/include
)

target_compile_features(rivet_protocol PUBLIC cxx_std_17)

if(MSVC)
  target_compile_options(rivet_protocol PRIVATE /W4 /permissive-)
else()
  target_compile_options(rivet_protocol PRIVATE -Wall -Wextra -Wpedantic)
endif()

option(RIVET_BUILD_TESTS "Build Rivet native runtime tests" ON)
option(RIVET_BUILD_FUZZERS "Build Rivet native protocol fuzz targets" OFF)

if(RIVET_BUILD_TESTS)
  enable_testing()
  find_package(Threads REQUIRED)

  # The native tests intentionally use C assertions. CMake's Release flags
  # define NDEBUG by default, which would otherwise turn those checks into
  # no-ops and allow a false-green release build.
  function(rivet_enable_test_assertions target)
    if(MSVC)
      target_compile_options(${target} PRIVATE /UNDEBUG)
    else()
      target_compile_options(${target} PRIVATE -UNDEBUG)
    endif()
  endfunction()

  configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/../rivet/tests/protocol-golden.txt
    ${CMAKE_CURRENT_BINARY_DIR}/protocol-golden.txt
    COPYONLY
  )
  configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/../rivet/tests/device-session-golden.txt
    ${CMAKE_CURRENT_BINARY_DIR}/device-session-golden.txt
    COPYONLY
  )
  add_executable(rivet_protocol_test tests/protocol_test.cpp)
  target_link_libraries(rivet_protocol_test PRIVATE rivet_protocol)
  target_compile_features(rivet_protocol_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_protocol_test)
  add_test(NAME rivet_protocol_test COMMAND rivet_protocol_test)

  add_executable(rivet_device_session_test tests/device_session_test.cpp)
  target_link_libraries(rivet_device_session_test PRIVATE rivet_protocol)
  target_compile_features(rivet_device_session_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_device_session_test)
  add_test(NAME rivet_device_session_test COMMAND rivet_device_session_test)

  add_executable(rivet_device_session_host_test tests/device_session_host_test.cpp)
  target_link_libraries(rivet_device_session_host_test PRIVATE rivet_protocol)
  target_compile_features(rivet_device_session_host_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_device_session_host_test)
  add_test(NAME rivet_device_session_host_test COMMAND rivet_device_session_host_test)

  add_executable(rivet_discovery_advertisement_test tests/discovery_advertisement_test.cpp)
  target_link_libraries(rivet_discovery_advertisement_test PRIVATE rivet_protocol)
  target_compile_features(rivet_discovery_advertisement_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_discovery_advertisement_test)
  add_test(NAME rivet_discovery_advertisement_test COMMAND rivet_discovery_advertisement_test)

  add_executable(rivet_x509_spki_test tests/x509_spki_test.cpp)
  target_link_libraries(rivet_x509_spki_test PRIVATE rivet_protocol)
  target_compile_features(rivet_x509_spki_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_x509_spki_test)
  add_test(NAME rivet_x509_spki_test COMMAND rivet_x509_spki_test)

  # WinUI activation buffering is standard-C++ code, so run its Unicode,
  # overflow and explicit-drain contract across all native CI hosts.
  add_executable(rivet_windows_activation_inbox_test
    tests/windows_activation_inbox_test.cpp)
  target_compile_features(rivet_windows_activation_inbox_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_windows_activation_inbox_test)
  add_test(NAME rivet_windows_activation_inbox_test COMMAND rivet_windows_activation_inbox_test)

  # Header-only: the version comparison is compiled into this test directly.
  add_executable(rivet_version_compare_test tests/version_compare_test.cpp)
  target_include_directories(rivet_version_compare_test PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
  target_compile_features(rivet_version_compare_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_version_compare_test)
  add_test(NAME rivet_version_compare_test COMMAND rivet_version_compare_test)

  # Header-only: the persisted window geometry codec runs across every
  # native CI host, not only the two platforms that persist a state file.
  add_executable(rivet_window_state_test tests/window_state_test.cpp)
  target_include_directories(rivet_window_state_test PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
  target_compile_features(rivet_window_state_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_window_state_test)
  add_test(NAME rivet_window_state_test COMMAND rivet_window_state_test)

  # Header-only: the bounded drop inbox that every host template records
  # file drops into, exercised on every native CI host.
  add_executable(rivet_file_drop_test tests/file_drop_test.cpp)
  target_include_directories(rivet_file_drop_test PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
  target_compile_features(rivet_file_drop_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_file_drop_test)
  add_test(NAME rivet_file_drop_test COMMAND rivet_file_drop_test)

  # Header-only: the fonts-directory scan every host template registers
  # from, exercised on every native CI host.
  add_executable(rivet_app_fonts_test tests/app_fonts_test.cpp)
  target_include_directories(rivet_app_fonts_test PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
  target_compile_features(rivet_app_fonts_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_app_fonts_test)
  add_test(NAME rivet_app_fonts_test COMMAND rivet_app_fonts_test)

  add_executable(rivet_protocol_property_test tests/protocol_property_test.cpp)
  target_link_libraries(rivet_protocol_property_test PRIVATE rivet_protocol)
  target_compile_features(rivet_protocol_property_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_protocol_property_test)
  add_test(NAME rivet_protocol_property_test COMMAND rivet_protocol_property_test)

  add_executable(rivet_request_id_allocator_test tests/request_id_allocator_test.cpp)
  target_link_libraries(rivet_request_id_allocator_test PRIVATE rivet_protocol)
  target_compile_features(rivet_request_id_allocator_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_request_id_allocator_test)
  add_test(NAME rivet_request_id_allocator_test COMMAND rivet_request_id_allocator_test)

  add_executable(rivet_pending_request_registry_test tests/pending_request_registry_test.cpp)
  target_link_libraries(rivet_pending_request_registry_test PRIVATE rivet_protocol Threads::Threads)
  target_compile_features(rivet_pending_request_registry_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_pending_request_registry_test)
  add_test(NAME rivet_pending_request_registry_test COMMAND rivet_pending_request_registry_test)
  set_tests_properties(rivet_pending_request_registry_test PROPERTIES TIMEOUT 30)

  add_executable(rivet_backend_completion_registry_test tests/backend_completion_registry_test.cpp)
  target_link_libraries(rivet_backend_completion_registry_test PRIVATE rivet_protocol)
  target_compile_features(rivet_backend_completion_registry_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_backend_completion_registry_test)
  add_test(NAME rivet_backend_completion_registry_test COMMAND rivet_backend_completion_registry_test)

  add_executable(rivet_request_deadline_queue_test tests/request_deadline_queue_test.cpp)
  target_link_libraries(rivet_request_deadline_queue_test PRIVATE rivet_protocol)
  target_compile_features(rivet_request_deadline_queue_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_request_deadline_queue_test)
  add_test(NAME rivet_request_deadline_queue_test COMMAND rivet_request_deadline_queue_test)
  set_tests_properties(rivet_request_deadline_queue_test PROPERTIES TIMEOUT 30)

  add_executable(rivet_state_event_inbox_test tests/state_event_inbox_test.cpp)
  target_link_libraries(rivet_state_event_inbox_test PRIVATE rivet_protocol Threads::Threads)
  rivet_enable_test_assertions(rivet_state_event_inbox_test)
  add_test(NAME rivet_state_event_inbox_test COMMAND rivet_state_event_inbox_test)
  set_tests_properties(rivet_state_event_inbox_test PROPERTIES TIMEOUT 30)

  add_executable(rivet_state_projection_test tests/state_projection_test.cpp)
  target_link_libraries(rivet_state_projection_test PRIVATE rivet_protocol)
  rivet_enable_test_assertions(rivet_state_projection_test)
  add_test(NAME rivet_state_projection_test COMMAND rivet_state_projection_test)

  add_executable(rivet_chart_batch_test tests/chart_batch_test.cpp)
  target_link_libraries(rivet_chart_batch_test PRIVATE rivet_protocol)
  target_compile_features(rivet_chart_batch_test PRIVATE cxx_std_17)
  rivet_enable_test_assertions(rivet_chart_batch_test)
  add_test(NAME rivet_chart_batch_test COMMAND rivet_chart_batch_test)
endif()

if(RIVET_BUILD_FUZZERS)
  if(NOT CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    message(FATAL_ERROR "RIVET_BUILD_FUZZERS requires Clang/libFuzzer")
  endif()

  # Instrument the protocol implementation itself for coverage, ASan, and
  # UBSan while leaving the normal library build untouched when fuzzing is off.
  target_compile_options(rivet_protocol PRIVATE
    -fsanitize=fuzzer-no-link,address,undefined
    -fno-omit-frame-pointer
  )

  add_executable(rivet_protocol_fuzz fuzz/protocol_fuzz.cpp)
  target_link_libraries(rivet_protocol_fuzz PRIVATE rivet_protocol)
  target_compile_features(rivet_protocol_fuzz PRIVATE cxx_std_17)
  target_compile_options(rivet_protocol_fuzz PRIVATE
    -fsanitize=fuzzer-no-link,address,undefined
    -fno-omit-frame-pointer
  )
  target_link_options(rivet_protocol_fuzz PRIVATE
    -fsanitize=fuzzer,address,undefined
  )
endif()
